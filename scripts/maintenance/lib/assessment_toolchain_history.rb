# frozen_string_literal: true

require_relative 'assessment_toolchain_catalog'
require_relative 'assessment_authority_documents'
require 'digest/sha1'

module Maintenance
  module AssessmentToolchainHistory
    PUBLICATIONS = AssessmentToolchainPublications
    VERSIONS = %w[0.13.0 0.14.0 0.14.1].freeze
    SELECTION = { 'mode' => 'historical_toolchain_interval', 'component' => 'toolchain', 'versions' => VERSIONS }.freeze
    OBJECT_SHA = AssessmentReleaseIdentity::SHA
    TREE_MODES = AssessmentAuthorityDocuments::MODES
    MAX_TREE_ENTRIES = 30_000
    MAX_COMPARED_COMMITS = 10_000
    module_function

    def collect(source, http, now:)
      adopted, = AssessmentToolchainBinding.baseline_pin(source)
      raise Failure, 'historical_toolchain_adopted_pin_mismatch' unless adopted == VERSIONS.last

      pins = JSON.parse(File.read(File.join(source.root, AssessmentToolchainBinding::PINS))).fetch('versions')
      trees = {}
      releases = VERSIONS.to_h do |version|
        [version, capture(http, version, pins.fetch(version), now: now, trees: trees)]
      end
      pairs = [[VERSIONS.first, VERSIONS.last], *VERSIONS.each_cons(2)]
      intervals = pairs.map { |before, after| interval(http, before, after, releases, trees) }
      gaps = (releases.values + intervals).flat_map { |row| row.fetch('gaps') }.uniq.sort
      { 'state' => gaps.empty? ? 'complete' : 'incomplete', 'releases' => releases, 'intervals' => intervals, 'gaps' => gaps }
    end

    def catalog(result)
      { 'state' => result['state'] == 'complete' ? 'collected' : 'incomplete', 'repository' => PUBLICATIONS::REPOSITORY,
        'baseline' => VERSIONS.first, 'releases' => VERSIONS.drop(1).map { |version| { 'version' => version, 'channel' => 'stable' } },
        'gaps' => result.fetch('gaps') }
    end

    def capture(http, version, pin, now:, trees:)
      result = { 'state' => 'incomplete', 'version' => version, 'gaps' => [] }
      tag = 'v' + version
      release_url = PUBLICATIONS::API + '/releases/tags/' + tag
      unless pin['release_api'] == release_url && pin['release_response_sha256'].to_s.match?(AssessmentPacket::SHA)
        raise Failure, 'historical_toolchain_release_pin_invalid'
      end

      raw = http.get(release_url, json: false, max_bytes: PUBLICATIONS::LIMITS.fetch('github_bytes'))
      record = PUBLICATIONS.parse_object(raw)
      publication = AssessmentReleaseIdentity.publication(record, PUBLICATIONS::REPOSITORY, now: now)
      notes = record['body']
      unless publication.values_at('tag', 'url', 'published_at') == [tag, pin['release_url'], pin['published_at']] &&
             record['prerelease'] == false && notes.is_a?(String) && !notes.strip.empty?
        raise Failure, 'historical_toolchain_publication_mismatch'
      end

      raw_sha = Digest::SHA256.hexdigest(raw)
      pinned_sha = pin.fetch('release_response_sha256')
      result['publication'] = publication.merge('notes_sha256' => Digest::SHA256.hexdigest(notes),
        'response_sha256' => raw_sha, 'historical_pin_sha256' => pinned_sha,
        'historical_pin_match' => [raw_sha, publication['record_sha256']].include?(pinned_sha))
      if version == VERSIONS.last && !result.dig('publication', 'historical_pin_match')
        raise Failure, 'historical_toolchain_adopted_release_digest_changed'
      end
      result['source'] = resolve_tag(http, tag)
      trees[version] = tree(http, result['source'].fetch('tree'))
      result['source']['entries'] = trees.fetch(version).size
      result['state'] = 'publication_and_source_bound'
      result
    rescue Failure => error
      result.merge('gaps' => [error.message])
    rescue KeyError, TypeError, ArgumentError
      result.merge('gaps' => ['historical_toolchain_release_response_invalid'])
    end

    def resolve_tag(http, tag, api: PUBLICATIONS::API, source: PUBLICATIONS::SOURCE, failure: 'historical_toolchain')
      reference = api + '/git/ref/tags/' + tag
      ref = http.get(reference, max_bytes: PUBLICATIONS::LIMITS.fetch('github_bytes'))
      unless ref.is_a?(Hash) && ref['ref'] == 'refs/tags/' + tag && ref['url'] == api + '/git/refs/tags/' + tag
        raise Failure, failure + '_tag_ref_mismatch'
      end

      object = ref['object']
      object_sha = tag_object_sha(object, %w[tag commit], failure: failure)
      if object['type'] == 'tag'
        annotated = http.get(api + '/git/tags/' + object_sha, max_bytes: PUBLICATIONS::LIMITS.fetch('github_bytes'))
        unless annotated.is_a?(Hash) && annotated.values_at('sha', 'tag') == [object_sha, tag]
          raise Failure, failure + '_annotated_tag_mismatch'
        end
        object = annotated['object']
      end
      revision = tag_object_sha(object, ['commit'], failure: failure)
      resolved = http.get(api + '/git/commits/' + revision, max_bytes: PUBLICATIONS::LIMITS.fetch('github_bytes'))
      tree_sha = resolved.dig('tree', 'sha') if resolved.is_a?(Hash)
      unless tree_sha.to_s.match?(OBJECT_SHA) && resolved.values_at('sha', 'html_url') == [revision, source + '/commit/' + revision] &&
             resolved.dig('tree', 'url') == api + '/git/trees/' + tree_sha
        raise Failure, failure + '_commit_mismatch'
      end

      { 'tag' => tag, 'tag_object' => object_sha, 'commit' => revision, 'tree' => tree_sha }
    end

    def tag_object_sha(object, types, failure: 'historical_toolchain')
      unless object.is_a?(Hash) && types.include?(object['type']) && object['sha'].to_s.match?(OBJECT_SHA)
        raise Failure, failure + '_tag_object_invalid'
      end
      object.fetch('sha')
    end

    def tree(http, tree_sha, api: PUBLICATIONS::API)
      path = api + '/git/trees/' + tree_sha
      response = http.get(path + '?recursive=1')
      rows = response['tree'] if response.is_a?(Hash)
      unless rows.is_a?(Array) && rows.size <= MAX_TREE_ENTRIES && response.values_at('sha', 'url', 'truncated') == [tree_sha, path, false]
        raise Failure, 'historical_toolchain_tree_incomplete'
      end

      domains = { '' => tree_sha }
      children = Hash.new { |hash, name| hash[name] = [] }
      entries = {}
      rows.each do |row|
        name, mode, type, sha = row.values_at('path', 'mode', 'type', 'sha') if row.is_a?(Hash)
        unless row.is_a?(Hash) && name.is_a?(String) && name.valid_encoding? && !name.include?("\0") &&
               name.split('/', -1).none? { |part| ['', '.', '..'].include?(part) } && !name.empty? &&
               TREE_MODES[mode] && TREE_MODES[mode] == type && sha.to_s.match?(OBJECT_SHA) && !entries.key?(name) && !domains.key?(name)
          raise Failure, 'historical_toolchain_tree_entry_invalid'
        end
        parent, _, basename = name.rpartition('/')
        children[parent] << [basename.b, mode, sha]
        if type == 'tree'
          domains[name] = sha
        else
          entries[name] = [mode, sha]
        end
      end
      unless (children.keys - domains.keys).empty? && domains.all? { |dir, sha| git_tree_sha(children[dir]) == sha }
        raise Failure, 'historical_toolchain_tree_object_mismatch'
      end

      entries
    end

    def git_tree_sha(entries)
      ordered = entries.sort_by { |name, mode, _| mode == '040000' ? name + '/' : name }
      payload = ordered.map { |name, mode, sha| mode.delete_prefix('0') + ' ' + name + "\0" + [sha].pack('H*') }.join
      Digest::SHA1.hexdigest("tree #{payload.bytesize}\0" + payload)
    end

    def interval(http, before, after, releases, trees)
      result = { 'baseline' => before, 'candidate' => after, 'state' => 'incomplete', 'gaps' => [] }
      unless trees.key?(before) && trees.key?(after)
        raise Failure, 'historical_toolchain_endpoint_evidence_unavailable'
      end
      left, right = releases.values_at(before, after)
      unless left.dig('publication', 'published_at') < right.dig('publication', 'published_at')
        raise Failure, 'historical_toolchain_publication_order_mismatch'
      end
      start = left.dig('source', 'commit')
      finish = right.dig('source', 'commit')
      relation = comparison(http, start, finish)
      baseline, candidate = trees.values_at(before, after)
      changes = (baseline.keys | candidate.keys).sort.filter_map do |name|
        from, to = [baseline[name], candidate[name]]
        [name, from, to] unless from == to
      end
      result.merge('state' => 'publication_and_interval_bound', 'commits' => [start, finish], 'comparison' => relation,
        'tree_objects' => [left.dig('source', 'tree'), right.dig('source', 'tree')], 'changed_paths' => changes.size,
        'path_changes_sha256' => Maintenance.digest(changes))
    rescue Failure => error
      result.merge('gaps' => [error.message])
    end

    def comparison(http, before, after, api: PUBLICATIONS::API)
      path = api + "/compare/#{before}...#{after}?per_page=1&page="
      # Changed files appear on page one. The complete file identity delta
      # comes from the endpoint trees, so request only ancestry metadata.
      first = http.get(path + '2', max_bytes: 512 * 1024)
      relation = lineage(first, before, after)
      raise Failure, 'historical_toolchain_interval_ancestry_unproven' unless relation

      total = relation.fetch('candidate_only_commits')
      head = total == 2 ? first : http.get(path + total.to_s)
      commits = head['commits'] if head.is_a?(Hash)
      unless lineage(head, before, after) == relation && commits.is_a?(Array) && commits.one? && commits.first.is_a?(Hash) && commits.first['sha'] == after
        raise Failure, 'historical_toolchain_interval_head_mismatch'
      end
      relation
    end

    def lineage(data, before, after)
      return unless data.is_a?(Hash) && data.dig('base_commit', 'sha') == before

      status, ahead, behind, total = data.values_at('status', 'ahead_by', 'behind_by', 'total_commits')
      merge = data.dig('merge_base_commit', 'sha')
      return unless ahead.is_a?(Integer) && ahead.between?(1, MAX_COMPARED_COMMITS) && ahead == total && behind.is_a?(Integer)

      linear = status == 'ahead' && behind.zero? && merge == before
      diverged = status == 'diverged' && behind.between?(1, MAX_COMPARED_COMMITS) && merge.to_s.match?(OBJECT_SHA) && ![before, after].include?(merge)
      return unless linear || diverged

      { 'relation' => status, 'merge_base' => merge, 'baseline_only_commits' => behind, 'candidate_only_commits' => ahead }
    end

    def verify!(source, report, directory)
      unless report['selection'] == SELECTION && report['assessment_prerequisite_complete'] == false &&
             report.fetch('provider_evidence').all? { |row| row.values_at('transport', 'transport_sha256') == ['https', Maintenance.file_sha('/usr/bin/curl')] }
        raise Failure, 'Historical Toolchain packet source or transport changed'
      end

      http, started = AssessmentToolchainCatalog.verification_input(report, directory, history: SELECTION)
      result = collect(source, http, now: started)
      unless http.replayed? && report['toolchain_historical_interval'] == result && report.fetch('catalogs') == { 'toolchain' => catalog(result) }
        raise Failure, 'Historical Toolchain publication or interval evidence does not replay'
      end
    end
  end
end
