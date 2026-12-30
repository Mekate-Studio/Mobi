# frozen_string_literal: true

require_relative 'assessment_toolchain_history'
require_relative 'assessment_metro_gate'
require_relative 'assessment_git_ancestry'
require_relative 'assessment_toolchain_notes'
require_relative 'assessment_toolchain_launch_notes'

module Maintenance
  # The dated official inventory fixes the historical scope. Only the exact
  # records and refs in that scope are refreshed by the default rotation.
  class AssessmentToolchainStableHistory
    PUBLICATIONS = AssessmentToolchainPublications
    API = PUBLICATIONS::API
    REPOSITORY = PUBLICATIONS::REPOSITORY
    HISTORY = AssessmentToolchainHistory
    BASELINE = '0.14.1'
    INVENTORY = {
      'release_page' => 'b2f13b5cd2f264796b2a417b238dac8af1592850d312e2c2d031f2dccd439155',
      'tag_advertisement' => '50b0df19813bfb9354c61327dfb62815d3dc03c746c7cc187ab4a431c9d1bf74'
    }.freeze
    NOTE_PATH = %r{\A(?:docs/)?(?:changelog(?:\.md|\.rst|\.txt)?|release[-_ ]notes(?:\.md|\.rst|\.txt|/[a-zA-Z0-9._-]+\.md))\z}i
    RETRYABLE = /\Aprovider_(?:network_failure|rate_limit_backoff|retry_after_active|http_(?:429|5\d\d))\z/
    BUCKET = 256 * 1024
    NOTES_CONTROLS = [%w[v0.1.3 v0.2.0], %w[v0.14.0 v0.14.1]].freeze
    FALLBACK_PAIRS = [%w[v0.1.0 v0.1.1], %w[v0.1.4 v0.2.0]].freeze

    class ProviderInterrupted < Failure; end

    def self.replay_publisher_notes(path)
      file = File.realpath(path)
      directory = File.dirname(file)
      root = File.expand_path('../../..', directory)
      report, _, seal = AssessmentPacket.read(root, file)
      verification = AssessmentPacket.verify(root, file)
      unless verification['state'] == 'packet_verified' && report.dig('toolchain_stable_history', 'publisher_notes_search') &&
             report['assessment_prerequisite_complete'] == false
        raise Failure, 'Historical Toolchain publisher notes require a verified source packet'
      end

      history = AssessmentRotationFixture.new(directory, report.fetch('rotation_fixture')).toolchain_stable_history
      result, ledger = history.replay(report, directory, publisher_parser: AssessmentToolchainNotes::PARSER_REVISION)
      review = { 'schema' => 1, 'state' => result.fetch('state'), 'kind' => 'historical_toolchain_publisher_notes_replay',
        'run_id' => report.fetch('run_id'), 'source_packet_sha256' => seal, 'provider_budget_sha256' => ledger.fetch('sha256'),
        'budget' => ledger.slice('requests', 'charged_bytes', 'request_limit', 'byte_limit', 'deadline_at'),
        'parser_sha256' => Maintenance.file_sha(File.join(__dir__, 'assessment_toolchain_notes.rb')),
        'publisher_notes_search' => result.fetch('publisher_notes_search'), 'releases' => result.fetch('releases'),
        'gaps' => result.fetch('gaps'), 'adoption_authorized' => false, 'pr_creation_authorized' => false }
      review.merge('packet_sha256' => Maintenance.digest(review))
    end

    def initialize(input)
      unless input.is_a?(Hash) && input.except('git_ancestry_fallback', 'publisher_notes_search', 'launch_publisher_notes_search', 'interval_notes_controls').keys.sort == INVENTORY.keys.sort &&
             (!input.key?('git_ancestry_fallback') || input['git_ancestry_fallback'] == true) &&
             (!input.key?('publisher_notes_search') || [true, AssessmentToolchainNotes::PARSER_REVISION].include?(input['publisher_notes_search'])) &&
             (!input.key?('launch_publisher_notes_search') ||
               ([true, 2].include?(input['launch_publisher_notes_search']) && input['publisher_notes_search'] == AssessmentToolchainNotes::PARSER_REVISION)) &&
             (!input.key?('interval_notes_controls') ||
               (input['interval_notes_controls'] == true && input.except('interval_notes_controls').keys.sort == INVENTORY.keys.sort))
        raise Failure, 'Historical Toolchain notes replay requires the retained official catalog inputs'
      end

      @git_ancestry_fallback = input['git_ancestry_fallback']
      @publisher_notes_search = input['publisher_notes_search']
      @launch_publisher_notes_search = input['launch_publisher_notes_search']
      @interval_notes_controls = input['interval_notes_controls']
      raw = INVENTORY.to_h do |name, digest|
        bytes = Base64.strict_decode64(input.fetch(name))
        unless bytes.bytesize.between?(1, BUCKET) && Digest::SHA256.hexdigest(bytes) == digest
          raise Failure, 'Historical Toolchain official catalog input changed'
        end
        [name, bytes]
      end

      records = JSON.parse(raw.fetch('release_page'))
      @official_records = records if @interval_notes_controls
      advertised = AssessmentCatalog.tag_records(raw.fetch('tag_advertisement'))
      @blank_stable = records.select do |record|
        record.values_at('draft', 'prerelease') == [false, false] && record['body'].to_s.strip.empty? &&
          record.fetch('tag_name').match?(/\Av\d+\.\d+\.\d+\z/) &&
          Gem::Version.new(record.fetch('tag_name').delete_prefix('v')) < Gem::Version.new(BASELINE)
      end.sort_by { |record| Gem::Version.new(record.fetch('tag_name').delete_prefix('v')) }
      unmatched = advertised.reject { |row| AssessmentReleaseNames.strict?(row.fetch('name').delete_prefix('v')) }
      unless @blank_stable.size == 6 && unmatched.one? && records.none? { |record| record['tag_name'] == unmatched.first['name'] }
        raise Failure, 'Historical Toolchain official catalog scope changed'
      end

      @unrecognized = unmatched.first
      @advertised = advertised.to_h { |row| [row.fetch('name'), row] }
    rescue ArgumentError, KeyError, TypeError, JSON::ParserError
      raise Failure, 'Invalid historical Toolchain official catalog inputs'
    end

    def label
      'Toolchain stable release notes'
    end

    def report_key
      'toolchain_stable_history'
    end

    def collect(http, inventory, now:, publisher_parser: nil)
      unless inventory.dig('baseline', 'toolchain') == BASELINE
        raise Failure, 'Historical Toolchain notes replay requires the adopted Toolchain pin'
      end

      return interval_notes_controls(http, now: now) if @interval_notes_controls

      charge = [0]
      trees = {}
      releases = @blank_stable.map do |record|
        capture(http, record, trees, charge, now: now)
      end
      if @publisher_notes_search
        parser = publisher_parser || (@publisher_notes_search == true ? 1 : @publisher_notes_search)
        search = publisher_notes(http, releases, parser: parser, trees: trees)
      end
      intervals = releases.each_cons(2).map { |before, after| interval(http, before, after, trees) }
      tag = classify_tag(http, now: now)
      gaps = (releases + intervals + [tag]).flat_map { |row| row.fetch('gaps') }.uniq
      gaps |= search.fetch('gaps', []) if @launch_publisher_notes_search && search
      result = { 'state' => gaps.empty? ? 'complete' : 'incomplete', 'inventory_sha256' => INVENTORY, 'releases' => releases,
        'intervals' => intervals, 'unrecognized_tag' => tag, 'gaps' => gaps }
      result['publisher_notes_search'] = search if search
      result
    end

    def interval_notes_controls(http, now:)
      catalog = AssessmentToolchainIntervalNotes.inventory(@official_records, now: now)
      records = @official_records.to_h { |record| [record.fetch('tag_name'), record] }
      trees = {}
      charge = [0]
      endpoints = (NOTES_CONTROLS.flatten + ['v0.1.4']).uniq.to_h do |tag|
        [tag, capture(http, records.fetch(tag), trees, charge, now: now)]
      end
      unless endpoints.values.all? { |record| record.key?('source') && record.key?('publication') &&
                                    (record.fetch('gaps') - [AssessmentToolchainIntervalNotes::MISSING]).empty? }
        return { 'state' => 'incomplete', 'catalog_notes' => catalog, 'endpoints' => endpoints,
          'gaps' => ['historical_toolchain_interval_notes_endpoint_unproven'] }
      end
      controls = NOTES_CONTROLS.map do |before, after|
        evidence = AssessmentToolchainIntervalNotes.assess(http, catalog, before.delete_prefix('v'), after.delete_prefix('v'))
        verdict = AssessmentToolchainIntervalNotes.decision(evidence)
        result = { 'tags' => [before, after], 'notes_interval' => evidence, 'decision' => verdict,
          'gaps' => [] }
        result['interval'] = interval(http, endpoints.fetch(before), endpoints.fetch(after), trees) unless verdict
        result
      end
      blocked, passed = controls
      unless blocked.dig('decision', 'reason') == 'toolchain_interval_notes_blocked' &&
             blocked.dig('notes_interval', 'releases').select { |row| row.fetch('gaps').any? }.map { |row| row.fetch('tag') } == ['v0.1.4'] &&
             passed.dig('notes_interval', 'state') == 'complete' && passed.dig('interval', 'gaps') == []
        return { 'state' => 'incomplete', 'catalog_notes' => catalog, 'controls' => controls,
          'gaps' => ['historical_toolchain_interval_notes_controls_failed'] }
      end

      { 'state' => 'complete', 'catalog_notes' => catalog, 'endpoints' => endpoints, 'controls' => controls, 'gaps' => [] }
    rescue Failure => error
      raise ProviderInterrupted, error.message if error.message.match?(RETRYABLE)

      { 'state' => 'incomplete', 'gaps' => [error.message] }
    end

    def publisher_notes(http, releases, parser:, trees:)
      missing = releases.select { |row| row.dig('notes', 'state') == 'missing' }
      return { 'state' => 'not_needed', 'matches' => {} } if missing.empty?

      search = if @launch_publisher_notes_search
        AssessmentToolchainLaunchNotes.collect(http, missing, trees, follow_announcement: @launch_publisher_notes_search == 2)
      else
        AssessmentToolchainNotes.collect(http, missing, parser: parser)
      end
      missing.each do |row|
        match = search.fetch('matches')[row.fetch('tag')]
        next unless match && match['state'] == 'matched'

        row.fetch('notes').merge!('state' => 'publisher_document', 'authority' => match.fetch('authority'))
        row.fetch('gaps').delete('missing_release_notes')
      end
      search
    rescue Failure => error
      raise ProviderInterrupted, error.message if error.message.match?(RETRYABLE)

      { 'state' => 'incomplete', 'matches' => {}, 'gaps' => [error.message] }
    end

    def capture(http, retained, trees, charge, now:)
      tag = retained.fetch('tag_name')
      row = { 'tag' => tag, 'gaps' => [] }
      path = API + '/releases/tags/' + tag
      raw = http.get(path, max_bytes: BUCKET, json: false)
      current = PUBLICATIONS.parse_object(raw)
      fields = %w[tag_name id draft prerelease html_url published_at]
      unless current.values_at(*fields) == retained.values_at(*fields)
        raise Failure, 'historical_toolchain_stable_publication_changed'
      end
      row['publication'] = AssessmentReleaseIdentity.publication(current, REPOSITORY, now: now).merge(
        'retained_record_sha256' => Maintenance.digest(retained), 'response_sha256' => Digest::SHA256.hexdigest(raw))
      row['source'] = source(http, @advertised.fetch(tag))
      trees[tag] = HISTORY.tree(http, row.fetch('source').fetch('tree'))
      row['notes'] = notes(http, current['body'], row.fetch('source'), trees.fetch(tag), charge)
      row['gaps'] << 'missing_release_notes' if row.dig('notes', 'state') == 'missing'
      row
    rescue Failure => error
      raise ProviderInterrupted, error.message if error.message.match?(RETRYABLE)

      row.merge('gaps' => [error.message])
    rescue KeyError, TypeError, ArgumentError
      row.merge('gaps' => ['historical_toolchain_stable_publication_invalid'])
    end

    def source(http, advertised)
      tag = advertised.fetch('name')
      source = HISTORY.resolve_tag(http, tag, failure: 'historical_toolchain_stable')
      object, peeled = advertised.values_at('object_sha', 'peeled_sha')
      unless source.values_at('tag_object', 'commit') == [object, peeled || object]
        raise Failure, 'historical_toolchain_stable_tag_changed'
      end

      source
    end

    def notes(http, published, source, tree, charge)
      unless published.nil? || published.is_a?(String)
        raise Failure, 'historical_toolchain_release_notes_invalid'
      end
      return { 'state' => 'published', 'body_sha256' => Digest::SHA256.hexdigest(published) } if published && !published.strip.empty?

      documents = tree.keys.grep(NOTE_PATH).sort
      if documents.size > 12
        raise Failure, 'historical_toolchain_release_notes_path_limit'
      end

      matches = documents.filter_map do |path|
        mode, sha = tree.fetch(path)
        raise Failure, 'historical_toolchain_release_notes_blob_required' unless mode == '100644'

        doc = AssessmentAuthorityDocuments.document(http, source.fetch('commit'), path, charge, expected_blob: sha, api: API)
        body = version_notes(doc.fetch('body'), source.fetch('tag'))
        doc.except('body').merge('section_sha256' => Digest::SHA256.hexdigest(body)) if body
      end
      raise Failure, 'historical_toolchain_release_notes_ambiguous' if matches.size > 1

      result = { 'state' => matches.empty? ? 'missing' : 'publisher_source', 'searched_paths' => documents }
      result['document'] = matches.first if matches.one?
      result
    end

    def version_notes(text, tag)
      version = Regexp.escape(tag.delete_prefix('v'))
      lines = text.lines
      headings = lines.each_index.select { |index| lines[index].match?(/\A\#{1,6}\s/) }
      matches = headings.select do |index|
        lines[index].match?(/\A\#{1,6}\s+\[?v?#{version}\]?(?:\s*[-–]\s*\d{4}-\d{2}-\d{2})?\s*\z/)
      end
      raise Failure, 'historical_toolchain_release_notes_ambiguous' if matches.size > 1
      return if matches.empty?

      start = matches.first
      level = lines[start][/\A#+/].size
      finish = headings.find { |index| index > start && lines[index][/\A#+/].size <= level } || lines.size
      body = lines[(start + 1)...finish].join
      body unless body.strip.empty?
    end

    def interval(http, before, after, trees)
      names = [before.fetch('tag'), after.fetch('tag')]
      row = { 'tags' => names, 'gaps' => [] }
      left, right = trees.values_at(*names)
      raise Failure, 'historical_toolchain_stable_interval_endpoint_unavailable' unless left && right

      endpoints = [before, after].map { |entry| entry.fetch('source') }
      first, last = endpoints.map { |endpoint| endpoint.fetch('commit') }
      relation = comparison(http, names, endpoints)
      changes = (left.keys | right.keys).sort.filter_map do |path|
        [path, left[path], right[path]] unless left[path] == right[path]
      end
      row.merge('commits' => [first, last], 'comparison' => relation,
        'changed_paths' => changes.size, 'path_changes_sha256' => Maintenance.digest(changes))
    rescue Failure => error
      raise ProviderInterrupted, error.message if error.message.match?(RETRYABLE)

      row.merge('gaps' => [error.message])
    end

    def comparison(http, tags, endpoints)
      HISTORY.comparison(http, *endpoints.map { |endpoint| endpoint.fetch('commit') })
    rescue Failure => error
      raise unless error.message == 'provider_http_404' && @git_ancestry_fallback && FALLBACK_PAIRS.include?(tags)

      AssessmentGitAncestry.compare(http, API, *endpoints).merge('compare_api_state' => 'not_found')
    end

    def classify_tag(http, now:)
      name = @unrecognized.fetch('name')
      row = { 'tag' => name, 'gaps' => [], 'state' => 'unresolved' }
      row['source'] = source(http, @unrecognized)
      commit = http.get(API + '/git/commits/' + row['source'].fetch('commit'), max_bytes: PUBLICATIONS::LIMITS.fetch('github_bytes'))
      row['source_subject'] = commit.fetch('message').lines.first.to_s.strip
      publication = http.get(API + '/releases/tags/' + CGI.escape(name), max_bytes: BUCKET)
      row['publication'] = AssessmentReleaseIdentity.publication(publication, REPOSITORY, now: now)
      row['gaps'] << 'historical_toolchain_non_version_tag_has_publication'
      row
    rescue Failure => error
      raise ProviderInterrupted, error.message if error.message.match?(RETRYABLE)

      if error.message == 'provider_http_404' && row.key?('source_subject')
        return row.merge('state' => 'non_versioned_source_ref', 'release_lookup' => 'not_found')
      end
      row.merge('gaps' => [error.message])
    rescue KeyError, TypeError, ArgumentError
      row.merge('gaps' => ['historical_toolchain_non_version_tag_evidence_invalid'])
    end

    def verify!(report, directory)
      result, = replay(report, directory)
      unless result == report.fetch(report_key)
        raise Failure, 'Historical Toolchain stable notes evidence does not replay'
      end
    end

    def replay(report, directory, publisher_parser: nil)
      ledger = AssessmentMetroGate.budget(report, directory)
      official = lambda do |row|
        url = row.fetch('url').to_s
        url.start_with?(API + '/') || (@publisher_notes_search || @interval_notes_controls) && url.start_with?("https://#{AssessmentToolchainNotes::HOST}/")
      end
      receipts = ledger.fetch('receipts').select { |row| row['transport'] == 'https' }
      unless receipts.all? { |row| official.call(row) && row.fetch('transport_sha256') == Maintenance.file_sha('/usr/bin/curl') &&
                                  row.fetch('request_sha256') == Maintenance.digest(nil) && !row['redirect'] }
        raise Failure, 'Historical Toolchain stable notes provider routes changed'
      end

      reader = AssessmentToolchainCatalog::RetainedResponses.new(directory,
        ledger.merge('receipts' => receipts, 'failures' => ledger.fetch('failures').select(&official)))
      result = collect(reader, report.fetch('inventory'), now: Time.iso8601(report.fetch('created_at')), publisher_parser: publisher_parser)
      raise Failure, 'Historical Toolchain stable notes evidence does not replay' unless reader.replayed?

      [result, ledger]
    end
  end
end
