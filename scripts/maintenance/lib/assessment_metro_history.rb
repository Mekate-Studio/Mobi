# frozen_string_literal: true

require_relative 'assessment_toolchain_history'
require_relative 'assessment_maven'
require_relative 'assessment_maven_source'
require_relative 'assessment_metro_archives'

module Maintenance
  # A release and catalog check for the historical Mobi Metro transition.
  module AssessmentMetroHistory
    REPOSITORY = 'ZacSweers/metro'
    API = 'https://api.github.com/repos/' + REPOSITORY
    SOURCE = 'https://github.com/' + REPOSITORY
    REGISTRY = AssessmentMaven::REGISTRY
    GROUP = 'dev.zacsweers.metro'
    ARTIFACTS = %w[compiler runtime].freeze
    VERSIONS = %w[1.4.5 1.5.0].freeze
    KOTLIN = %w[2.4.20 2.5.0-Beta2].freeze
    PUBLISHED_AT = %w[2026-09-24T15:15:00Z 2026-10-26T05:18:41Z].freeze
    COMMITS = %w[0a5a42c5d7a700ec07ad545f674077576b318f4f ef9ddf2a5e16456bfbc4803cd87727b6cd9fad27].freeze
    SCM_LOCATIONS = [SOURCE + '/', 'scm:git:git://github.com/' + REPOSITORY + '.git',
      'scm:git:ssh://git@github.com/' + REPOSITORY + '.git'].freeze
    COMPATIBILITY_PATH = 'docs/compatibility.md'
    SELECTION = { 'mode' => 'historical_metro_interval', 'component' => 'metro', 'versions' => VERSIONS,
      'historical_kotlin' => KOTLIN }.freeze
    module_function

    def selection(mobi = nil)
      mobi ? SELECTION.merge('mobi_qualification' => mobi.fetch('source_packet')) : SELECTION
    end

    def collect(http, inventory, now:, mobi: nil)
      result = { 'state' => 'incomplete', 'gaps' => [], 'releases' => {} }
      pins = inventory.fetch('baseline')
      raise Failure, 'historical_metro_adopted_pin_mismatch' unless pins['metro'] == VERSIONS.last

      trees = VERSIONS.each_with_index.to_h do |version, index|
        endpoint = result['releases'][version] = release(http, version, index, now: now)
        [version, AssessmentToolchainHistory.tree(http, endpoint.fetch('tree'), api: API)]
      end
      result['interval'] = interval(http, result.fetch('releases'), trees)
      result['publications'] = publications(http, result.fetch('releases'))
      result['compatibility'] = compatibility(http, result.fetch('releases'), trees, pins.fetch('kotlin'))
      result['gaps'] = result.fetch('compatibility').fetch('gaps')
      if mobi
        raise Failure, 'historical_metro_mobi_tuple_changed' unless pins.values_at('metro', 'kotlin') == mobi.values_at('metro', 'kotlin')

        result['archives'] = AssessmentMetroArchives.collect(http, result)
        result['mobi_qualification'] = AssessmentMetroArchives.bind_mobi!(mobi, result.fetch('archives'))
      end
      result['state'] = 'complete' if result['gaps'].empty?
      result
    rescue Failure => error
      result.merge('gaps' => [error.message])
    rescue KeyError, TypeError, ArgumentError, NoMethodError, JSON::ParserError, REXML::ParseException
      result.merge('gaps' => ['historical_metro_provider_evidence_invalid'])
    end

    def release(http, version, index, now:)
      raw = http.get(API + '/releases/tags/' + version, max_bytes: 256 * 1024, json: false)
      record = AssessmentToolchainPublications.parse_object(raw)
      publication = AssessmentReleaseIdentity.publication(record, REPOSITORY, now: now)
      unless publication.values_at('tag', 'published_at') == [version, PUBLISHED_AT.fetch(index)] && record['prerelease'] == false &&
             record['body'].is_a?(String) && !record['body'].strip.empty?
        raise Failure, 'historical_metro_publication_mismatch'
      end

      identity = AssessmentToolchainHistory.resolve_tag(http, version, api: API, source: SOURCE, failure: 'historical_metro')
      raise Failure, 'historical_metro_tag_commit_mismatch' unless identity['commit'] == COMMITS.fetch(index)

      identity.merge('publication' => publication.merge('response_sha256' => Digest::SHA256.hexdigest(raw),
        'notes_sha256' => Digest::SHA256.hexdigest(record.fetch('body'))))
    end

    def interval(http, releases, trees)
      old_release, new_release = releases.values_at(*VERSIONS)
      before, after = [old_release, new_release].map { |release| release.fetch('commit') }
      relation = AssessmentToolchainHistory.comparison(http, before, after, api: API)
      old_files, new_files = trees.values_at(*VERSIONS)
      delta = (old_files.keys | new_files.keys).sort.filter_map do |path|
        [path, old_files[path], new_files[path]] unless old_files[path] == new_files[path]
      end
      { 'state' => 'endpoint_delta_bound', 'commits' => [before, after], 'comparison' => relation,
        'trees' => [old_release, new_release].map { |release| release.fetch('tree') },
        'changed_paths' => delta.size, 'path_changes_sha256' => Maintenance.digest(delta) }
    end

    def publications(http, releases)
      ARTIFACTS.to_h do |artifact|
        reference = AssessmentCatalog.maven_reference('coordinate' => GROUP + ':' + artifact, 'registry' => REGISTRY)
        versions, count, listing_sha = AssessmentCatalog.maven_versions(http, reference, max_bytes: 512 * 1024)
        unless versions.size == count && VERSIONS.all? { |version| versions.count(version) == 1 }
          raise Failure, 'historical_metro_maven_versions_unbound'
        end

        [artifact, { 'listing' => reference.merge('sha256' => listing_sha),
          'versions' => VERSIONS.to_h { |version| [version, descriptor(http, artifact, version, releases.fetch(version))] } }]
      end
    end

    def descriptor(http, artifact, version, release)
      url = descriptor_url(artifact, version)
      body = http.get(url, max_bytes: 64 * 1024, json: false)
      project = AssessmentMavenSource.project(body, GROUP, artifact, version, failure: 'historical_metro_maven')
      locations = %w[url connection developerConnection].flat_map { |key| project.get_elements('scm/' + key).map(&:text) }
      unless project.get_elements('scm').one? && locations == SCM_LOCATIONS
        raise Failure, 'historical_metro_maven_source_repository_mismatch'
      end
      tags = project.get_elements('scm/tag').map(&:text)
      expected = [version, release.fetch('commit')]
      unless tags.empty? || tags == ['HEAD'] || tags.one? && expected.include?(tags.first)
        raise Failure, 'historical_metro_maven_source_tag_mismatch'
      end

      { 'coordinate' => [GROUP, artifact, version].join(':'), 'url' => url, 'sha256' => Digest::SHA256.hexdigest(body),
        'scm_repository' => SOURCE, 'scm_tag' => tags.first,
        'source_link' => expected.include?(tags.first) ? 'scm_ref_matches' : 'scm_repository_and_release_version' }
    end

    def descriptor_url(artifact, version)
      [REGISTRY, GROUP.tr('.', '/'), artifact, version, "#{artifact}-#{version}.pom"].join('/')
    end

    def compatibility(http, releases, trees, declared_kotlin)
      charge = [0]
      docs = VERSIONS.to_h do |version|
        entry = trees.fetch(version).fetch(COMPATIBILITY_PATH)
        raise Failure, 'historical_metro_compatibility_regular_file_required' unless %w[100644 100755].include?(entry.first)

        [version, AssessmentAuthorityDocuments.document(http, releases.fetch(version).fetch('commit'), COMPATIBILITY_PATH,
          charge, expected_blob: entry.last, api: API)]
      end
      pairs = VERSIONS.zip(KOTLIN).to_h do |metro, kotlin|
        [metro, compatibility_row(docs.fetch(metro), metro, kotlin)]
      end
      { 'published_tables' => docs.transform_values { |doc| doc.except('body') }, 'historical_pairs' => pairs,
        'current_declared_pair' => compatibility_row(docs.fetch(VERSIONS.last), VERSIONS.last, declared_kotlin),
        'gaps' => pairs.values.all? { |pair| pair['state'] == 'publisher_documented' } ? [] : ['historical_metro_kotlin_guidance_unproven'] }
    end

    def compatibility_row(document, metro, kotlin)
      columns = nil
      tested = false
      tested_rows = []
      rows = document.fetch('body').lines.filter_map do |line|
        tested = line.strip == '## Tested Versions' if line.start_with?('#')
        unless line.include?('|')
          columns = nil
          next
        end
        cells = line.strip.delete_prefix('|').delete_suffix('|').split('|', -1).map(&:strip)
        tested_rows << cells.first if tested && cells.one? && cells.first.casecmp?(kotlin)
        kotlin_column = cells.index { |cell| cell.casecmp?('Kotlin version') }
        metro_column = cells.index { |cell| cell.casecmp?('Metro versions (inclusive)') }
        if kotlin_column && metro_column
          columns = [kotlin_column, metro_column]
          next
        end
        next unless columns && kotlin.is_a?(String)

        actual_kotlin, actual_metro = cells.values_at(*columns)
        cells if actual_kotlin&.casecmp?(kotlin) && published_range_contains?(actual_metro, metro)
      end
      { 'metro' => metro, 'kotlin' => kotlin, 'state' => rows.one? ? 'publisher_documented' : 'publisher_pair_unproven',
        'row' => rows.one? ? rows.first : nil, 'listed_in_ci_tested_versions' => tested_rows.one?,
        'document_sha256' => document.fetch('body_sha256') }
    end

    def published_range_contains?(cell, metro)
      version = /\d+\.\d+\.\d+(?:-[a-zA-Z0-9.-]+)?/
      return true if cell == metro

      range = /\A(#{version})\s+-\s*(?:(#{version})|\[(#{version})\])?\z/.match(cell.to_s)
      return false unless range

      minimum, maximum = range[1], range[2] || range[3]
      current = Gem::Version.new(metro)
      current >= Gem::Version.new(minimum) && (maximum.nil? || current <= Gem::Version.new(maximum))
    end

    def catalog(result)
      { 'state' => result['releases'].keys == VERSIONS ? 'collected' : 'incomplete', 'repository' => REPOSITORY,
        'baseline' => VERSIONS.first, 'releases' => result.fetch('releases').map { |version, release|
          { 'version' => version, 'channel' => 'stable', 'publication' => release.fetch('publication') }
        }, 'gaps' => result.fetch('gaps') }
    end

    def verify!(source, report, directory)
      selected = report.fetch('selection')
      unless selected.except('mobi_qualification') == SELECTION && report['assessment_prerequisite_complete'] == false &&
             report.dig('coverage', 'qualification_limit') == 0 &&
             report.fetch('provider_evidence').all? { |receipt| official_receipt?(receipt) }
        raise Failure, 'Historical Metro replay scope or provider transport changed'
      end

      http, started = AssessmentToolchainCatalog.verification_input(report, directory, metro_history: selected)
      reference = selected['mobi_qualification']
      mobi = AssessmentMetroArchives.retained_mobi(source, reference.fetch('report'), now: started) if reference
      raise Failure, 'Retained Mobi Metro assessment binding changed' unless selected == selection(mobi)

      result = collect(http, AssessmentInventory.capture(source), now: started, mobi: mobi)
      unless http.replayed? && report['metro_historical_interval'] == result && report['catalogs'] == { 'metro' => catalog(result) }
        raise Failure, 'Historical Metro publication or interval evidence does not replay'
      end
    end

    def official_receipt?(receipt)
      url = receipt.fetch('url')
      url.start_with?(API + '/', REGISTRY + '/dev/zacsweers/metro/') &&
        receipt.values_at('transport', 'transport_sha256', 'request_sha256') ==
          ['https', Maintenance.file_sha('/usr/bin/curl'), Maintenance.digest(nil)] && !receipt['redirect']
    end
  end
end
