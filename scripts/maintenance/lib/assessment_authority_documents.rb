# frozen_string_literal: true

require_relative 'core'
require 'base64'
require 'uri'

module Maintenance
  module AssessmentAuthorityDocuments
    REPOSITORY = 'JetBrains/kotlin-web-site'
    API = 'https://api.github.com/repos/' + REPOSITORY
    GUIDE = %r{\Adocs/topics/(?:[A-Za-z0-9_-]+/)*native-swift-export\.md\z}
    SHA = /\A[0-9a-f]{40}\z/
    MAX_TREE_ENTRIES = 100_000
    MAX_BODY = 256 * 1024
    MAX_TOTAL_BODY = 2 * 1024 * 1024
    MAX_HISTORY = 16
    MODES = { '040000' => 'tree', '100644' => 'blob', '100755' => 'blob', '120000' => 'blob', '160000' => 'commit' }.freeze
    module_function

    def limits
      { 'tree_entries' => MAX_TREE_ENTRIES, 'tree_response_bytes' => 8 * 1024 * 1024, 'history_records' => MAX_HISTORY,
        'detail_response_bytes' => 512 * 1024, 'body_bytes' => MAX_BODY, 'total_body_bytes' => MAX_TOTAL_BODY }
    end

    def summary(result)
      result.slice('state', 'acquisition_state', 'role', 'scope', 'gaps', 'limits').merge(
        'endpoints' => %w[baseline candidate].to_h { |phase| [phase, result.fetch(phase, {}).slice('commit', 'path', 'tree_sha', 'blob_sha', 'body_sha256')] },
        'retained_history_snapshots' => result.fetch('history').size,
        'history_boundary' => result.fetch('history_boundary', {}).slice('commit', 'relation'))
    end

    def revision(http, at)
      cutoff = Time.iso8601(at)
      query = URI.encode_www_form('until' => at, 'per_page' => '1')
      rows = http.get(API + '/commits?' + query, max_bytes: 256 * 1024)
      raise Failure, 'authority_document_revision_unavailable' unless rows.is_a?(Array) && rows.size == 1 && rows.first.is_a?(Hash)
      row = rows.first
      commit = row['sha']; tree = row.dig('commit', 'tree', 'sha')
      date = Time.iso8601(row.dig('commit', 'committer', 'date'))
      raise Failure, 'authority_document_revision_identity' unless commit.is_a?(String) && commit.match?(SHA) && tree.is_a?(String) && tree.match?(SHA) && date <= cutoff
      { 'commit' => commit, 'tree_sha' => tree, 'committed_at' => date.utc.iso8601, 'selection_until' => cutoff.utc.iso8601 }
    end

    def relation(http, baseline, commit)
      return 'identical' if baseline == commit
      # Changed-file patches are present only on page one. Ancestry needs the
      # comparison metadata, not that potentially large unrelated file payload.
      data = http.get(API + "/compare/#{baseline}...#{commit}?per_page=1&page=2", max_bytes: 512 * 1024)
      raise Failure, 'authority_document_lineage_unproven' unless data.is_a?(Hash) && data.dig('base_commit', 'sha') == baseline
      status = data['status']; merge = data.dig('merge_base_commit', 'sha')
      return status if status == 'ahead' && merge == baseline || status == 'behind' && merge == commit
      raise Failure, 'authority_document_lineage_unproven'
    end

    def endpoint(http, revision, charge)
      tree = http.get(API + '/git/trees/' + revision.fetch('tree_sha') + '?recursive=1')
      raise Failure, 'authority_document_tree_incomplete' unless tree.is_a?(Hash) && tree['sha'] == revision['tree_sha'] && tree['truncated'] == false && tree['tree'].is_a?(Array) && tree['tree'].size <= MAX_TREE_ENTRIES
      entries = {}
      tree['tree'].each do |row|
        raise Failure, 'authority_document_tree_invalid' unless row.is_a?(Hash) && row['path'].is_a?(String) && row['path'].valid_encoding? && row['path'].bytesize.between?(1, 1024) &&
          !row['path'].match?(/[\x00-\x1f\x7f\\]/) && row['path'].split('/', -1).none? { |part| ['', '.', '..'].include?(part) } &&
          row['sha'].is_a?(String) && row['sha'].match?(SHA) && !entries.key?(row['path']) &&
          MODES.key?(row['mode']) && MODES[row['mode']] == row['type']
        entries[row['path']] = row
      end
      matches = entries.values.select { |row| row['path'].match?(GUIDE) }
      raise Failure, 'authority_document_path_missing_or_ambiguous' unless matches.size == 1
      entry = matches.first
      parents = entry['path'].split('/')[0...-1]
      raise Failure, 'authority_document_regular_file_required' unless %w[100644 100755].include?(entry['mode']) && entry['type'] == 'blob' &&
        parents.each_index.all? { |i| entries.dig(parents.take(i + 1).join('/'), 'type') == 'tree' }
      raise Failure, 'authority_document_body_limit' unless entry['size'].is_a?(Integer) && entry['size'].between?(0, MAX_BODY)
      document(http, revision['commit'], entry['path'], charge, expected_blob: entry['sha']).merge(
        'tree_sha' => revision['tree_sha'], 'tree_entries' => entries.size, 'selection_until' => revision['selection_until'])
    end

    def document(http, commit, path, charge, expected_blob: nil, api: API)
      url = api + '/contents/' + path + '?ref=' + commit
      data = http.get(url, max_bytes: 512 * 1024)
      raise Failure, 'authority_document_content_invalid' unless data.is_a?(Hash) && data['type'] == 'file' && data['encoding'] == 'base64' && data['path'] == path && data['content'].is_a?(String) && data['sha'].is_a?(String) && data['sha'].match?(SHA)
      raise Failure, 'authority_document_body_limit' unless data['size'].is_a?(Integer) && data['size'].between?(1, MAX_BODY)
      raise Failure, 'authority_document_total_body_limit' if charge[0] + data['size'] > MAX_TOTAL_BODY
      body = Base64.strict_decode64(data['content'].delete("\n"))
      text = body.dup.force_encoding(Encoding::UTF_8)
      raise Failure, 'authority_document_body_limit' unless body.bytesize <= MAX_BODY && data['size'] == body.bytesize && text.valid_encoding? && !text.include?("\0")
      raise Failure, 'authority_document_body_invalid' if text.strip.empty?
      blob = Digest::SHA1.hexdigest("blob #{body.bytesize}\0" + body)
      raise Failure, 'authority_document_identity_mismatch' unless blob == data['sha'] && (!expected_blob || blob == expected_blob)
      charge[0] += body.bytesize
      raise Failure, 'authority_document_total_body_limit' if charge[0] > MAX_TOTAL_BODY
      { 'commit' => commit, 'path' => path, 'url' => url, 'blob_sha' => blob,
        'body_sha256' => Digest::SHA256.hexdigest(body), 'body' => text }
    end

    def history(http, result, charge)
      before = result.fetch('baseline'); after = result.fetch('candidate')
      raise Failure, 'authority_document_path_changed' unless before['path'] == after['path']
      # Pin traversal to the candidate graph. Time-only filters can hide a
      # backdated change, and equal endpoints can hide change-and-revert history.
      query = URI.encode_www_form('sha' => after['commit'], 'path' => after['path'], 'per_page' => (MAX_HISTORY + 1).to_s)
      rows = http.get(API + '/commits?' + query, max_bytes: 512 * 1024)
      raise Failure, 'authority_document_history_invalid' unless rows.is_a?(Array) && rows.size <= MAX_HISTORY + 1 &&
        rows.all? { |row| row.is_a?(Hash) && row['sha'].is_a?(String) && row['sha'].match?(SHA) } && rows.map { |row| row['sha'] }.uniq.size == rows.size
      rows.take(MAX_HISTORY).each do |row|
        commit = row.fetch('sha')
        status = relation(http, before['commit'], commit)
        if %w[identical behind].include?(status)
          boundary = document(http, commit, before['path'], charge)
          raise Failure, 'authority_document_boundary_content_mismatch' unless boundary['blob_sha'] == before['blob_sha']
          result['history_boundary'] = boundary.reject { |key, _| key == 'body' }.merge('relation' => 'baseline_ancestor')
          latest = result['history'].first || before
          raise Failure, 'authority_document_history_endpoint_mismatch' unless latest['blob_sha'] == after['blob_sha']
          return
        end
        detail = http.get(API + "/commits/#{commit}?per_page=100&page=1", max_bytes: 512 * 1024)
        raise Failure, 'authority_document_history_commit_identity' unless detail.is_a?(Hash) && detail['sha'] == commit
        raise Failure, 'authority_document_merge_history_unsupported' unless detail['parents'].is_a?(Array) && detail['parents'].size == 1 && detail['parents'].first['sha'].is_a?(String) && detail['parents'].first['sha'].match?(SHA)
        files = detail['files']
        raise Failure, 'authority_document_history_files_incomplete' unless files.is_a?(Array) && files.size < 100 && files.all? { |file| file.is_a?(Hash) }
        matches = files.select { |file| file['filename'] == after['path'] }
        raise Failure, 'authority_document_history_path_lineage_unsupported' unless matches.size == 1 && matches.first['status'] == 'modified' && !matches.first.key?('previous_filename') && matches.first['sha'].is_a?(String) && matches.first['sha'].match?(SHA)
        committed_at = Time.iso8601(detail.dig('commit', 'committer', 'date'))
        raise Failure, 'authority_document_history_future_commit' if committed_at > Time.iso8601(result['revisions']['candidate']['selection_until'])
        result['history'] << document(http, commit, after['path'], charge, expected_blob: matches.first['sha']).merge('committed_at' => committed_at.utc.iso8601)
      end
      raise Failure, rows.size >= MAX_HISTORY ? 'authority_document_history_limit' : 'authority_document_history_boundary_unproven'
    end

    def collect(http, baseline_published:, candidate_published:)
      result = { 'state' => 'incomplete', 'acquisition_state' => 'incomplete', 'role' => 'dated_primary_document_not_retirement_proof',
        'scope' => 'dated_endpoints_and_candidate_pinned_official_path_history', 'history' => [], 'gaps' => [], 'retirement_authorized' => false,
        'limits' => limits }
      before = Time.iso8601(baseline_published); after = Time.iso8601(candidate_published)
      raise Failure, 'authority_document_interval_dates' unless before <= after && after <= Time.now.utc && [before, after].all? { |at| at.year.between?(1970, 2099) }
      result['revisions'] = { 'baseline' => revision(http, baseline_published), 'candidate' => revision(http, candidate_published) }
      raise Failure, 'authority_document_revision_lineage_unproven' unless %w[ahead identical].include?(relation(http, result['revisions']['baseline']['commit'], result['revisions']['candidate']['commit']))
      charge = [0]
      %w[baseline candidate].each { |phase| result[phase] = endpoint(http, result['revisions'][phase], charge) }
      history(http, result, charge)
      result['acquisition_state'] = 'complete'
      # Acquiring changed guidance does not establish applicability to Mobi.
      # Preserve every snapshot, including reverted changes, for that interpreter.
      result['gaps'] << 'authority_document_applicability_unproven' unless result['history'].empty?
      result['state'] = result['gaps'].empty? ? 'complete' : 'incomplete'
      result
    rescue Failure, KeyError, ArgumentError, TypeError, NoMethodError => error
      result['gaps'] << (error.is_a?(Failure) ? error.message : 'authority_document_interval_unavailable')
      result
    end
  end
end
