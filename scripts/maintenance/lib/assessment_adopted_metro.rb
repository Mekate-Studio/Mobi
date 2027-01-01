# frozen_string_literal: true

require_relative 'assessment_metro_archives'
require_relative 'assessment_metro_history'
require_relative 'assessment_toolchain_history'

module Maintenance
  # The scheduled watch checks the adopted compiler separately from any candidate.
  # A release record and Maven checksum identify the two endpoints. A build run
  # or uploaded asset can point to provenance but cannot establish it on its own.
  module AssessmentAdoptedMetro
    HISTORY = AssessmentMetroHistory
    API = HISTORY::API
    MAX_RUNS = 3
    PAGE_SIZE = 100
    BODY_LIMIT = 128 * 1024
    SNAPSHOT_LIMIT = 384 * 1024
    FIELD = 'adopted_metro_provenance'
    module_function

    class Capture
      attr_reader :responses, :used

      def initialize(http: nil, responses: {})
        @http, @responses = http, responses
        @used = []
        @bytes = 0
      end

      def get(url, json: true, max_bytes: BODY_LIMIT)
        limit = [max_bytes, BODY_LIMIT].min
        if @http
          body = @http.get(url, json: false, max_bytes: limit, seconds: 10).dup.force_encoding(Encoding::UTF_8)
          receipt = @http.receipts.find { |row| row.values_at('url', 'request_sha256', 'transport') == [url, Maintenance.digest(nil), 'https'] }
          raise Failure, 'publisher_receipt_missing' unless receipt && !receipt['redirect']

          @responses[url] = receipt.slice('retrieved_at', 'sha256', 'bytes').merge('body' => body)
        end
        entry = @responses.fetch(url)
        body = entry.fetch('body')
        unless body.is_a?(String) && body.valid_encoding? && body.bytesize <= limit &&
               entry.values_at('bytes', 'sha256') == [body.bytesize, Digest::SHA256.hexdigest(body)]
          raise Failure, 'publisher_response_changed'
        end
        Time.iso8601(entry.fetch('retrieved_at'))
        @bytes += body.bytesize
        raise Failure, 'publisher_snapshot_size_limit' if @bytes > SNAPSHOT_LIMIT

        @used << url
        json ? JSON.parse(body) : body
      end
    end

    def refresh(http, version, previous, now:, max_age:)
      prior = rederive(version, previous, now: now)
      if prior && now - Time.iso8601(prior.fetch('checked_at')) <= max_age
        return [prior.merge('receipt_state' => 'reused'), previous]
      end

      capture = Capture.new(http: http)
      observed = derive(capture, version, now: now)
      if prior && %w[commit compiler_sha256].any? { |key| observed[key] != prior[key] }
        raise Failure, 'publisher_identity_changed'
      end

      [observed.merge('receipt_state' => 'refreshed'), { 'observation' => observed, 'responses' => capture.responses }]
    rescue Failure, KeyError, TypeError, ArgumentError, NoMethodError, JSON::ParserError => error
      reason = error.is_a?(Failure) ? error.message : 'publisher_response_invalid'
      observation = { 'repository' => HISTORY::REPOSITORY, 'version' => version, 'state' => 'publisher_check_incomplete',
        'receipt_state' => 'refresh_incomplete', 'reason' => reason }
      observation['last_checked_at'] = prior['checked_at'] if prior
      [observation, prior && previous]
    end

    def verify!(directory, report, policy)
      status = report.fetch(FIELD)
      reference = report.fetch('adopted_metro_snapshot')
      snapshot = File.join(directory, 'snapshot.json')
      AssessmentPacket.reference!(snapshot, reference.fetch('sha256'))
      observed_at = Time.iso8601(reference.fetch('observed_at'))
      data = JSON.parse(File.read(snapshot))
      version = report.fetch('inventory').fetch('baseline').fetch('metro')
      entry = data.fetch('observation').fetch(FIELD)
      saved = entry['receipts']
      rederived = rederive(version, saved, now: observed_at)
      valid = entry['status'] == status && status.values_at('repository', 'version') == [HISTORY::REPOSITORY, version] &&
        (!saved || rederived)
      valid &&= case status['receipt_state']
                when 'refreshed', 'reused'
                  rederived && status.reject { |key, _| key == 'receipt_state' } == rederived &&
                    observed_at - Time.iso8601(rederived.fetch('checked_at')) <= policy.fetch('release_evidence_max_age_hours') * 3600 &&
                    (status['receipt_state'] == 'reused' || in_ledger?(saved, report.fetch('provider_evidence')))
                when 'refresh_incomplete'
                  status['state'] == 'publisher_check_incomplete' && status['last_checked_at'] == rederived&.fetch('checked_at')
                else
                  false
                end
      raise Failure, 'Adopted Metro provenance binding changed' unless valid
    end

    def in_ledger?(saved, receipts)
      saved.fetch('responses').all? do |url, row|
        receipts.any? do |receipt|
          receipt.values_at('url', 'retrieved_at', 'sha256', 'bytes') == [url, *row.values_at('retrieved_at', 'sha256', 'bytes')] &&
            receipt.values_at('request_sha256', 'transport') == [Maintenance.digest(nil), 'https'] && !receipt['redirect']
        end
      end
    end

    def rederive(version, saved, now:)
      return unless saved.is_a?(Hash) && saved.dig('observation', 'version') == version

      reader = Capture.new(responses: saved.fetch('responses'))
      observation = derive(reader, version, now: now)
      return unless observation == saved['observation'] && reader.used.sort == reader.responses.keys.sort
      return if reader.responses.values.any? { |entry| Time.iso8601(entry.fetch('retrieved_at')) > now }

      observation
    rescue Failure, KeyError, TypeError, ArgumentError, NoMethodError, JSON::ParserError
      nil
    end

    def listing(data, key = nil, limit: PAGE_SIZE)
      count = data.fetch('total_count') if key
      rows = key ? data.fetch(key) : data
      unless rows.is_a?(Array) && rows.size <= limit &&
             rows.all? { |row| row.is_a?(Hash) && row['id'].is_a?(Integer) && row['id'].positive? } &&
             rows.map { |row| row['id'] }.uniq.size == rows.size &&
             (key ? count == rows.size : rows.size < PAGE_SIZE)
        raise Failure, 'publisher_listing_incomplete'
      end
      rows
    end

    def derive(http, version, now:)
      raise Failure, 'adopted_metro_pin_invalid' unless AssessmentReleaseNames.strict?(version.to_s)

      release = http.get("#{API}/releases/tags/#{version}")
      publication = AssessmentReleaseIdentity.publication(release, HISTORY::REPOSITORY, now: now)
      raise Failure, 'publisher_release_tag_mismatch' unless publication['tag'] == version

      source = AssessmentToolchainHistory.resolve_tag(http, version, api: API, source: HISTORY::SOURCE, failure: 'adopted_metro')
      commit = source.fetch('commit')
      metadata = AssessmentMetroArchives.metadata(http, 'compiler', version)
      archive = AssessmentMetroArchives.archive_spec(metadata, 'compiler', version, 'jar')
      assets = listing(http.get("#{API}/releases/#{publication.fetch('release_id')}/assets?per_page=#{PAGE_SIZE}&page=1"))
      unless assets.map { |asset| asset['id'] }.sort == listing(release.fetch('assets')).map { |asset| asset['id'] }.sort
        raise Failure, 'publisher_release_assets_mismatch'
      end

      runs = listing(http.get("#{API}/actions/runs?head_sha=#{commit}&per_page=#{PAGE_SIZE}&page=1"), 'workflow_runs', limit: MAX_RUNS)
      records = runs.map { |run| build_record(http, run, commit, archive.fetch('sha256')) }
      candidates = assets.select { |asset| provenance_asset?(asset, archive.fetch('sha256')) }.map { |asset| asset.fetch('id') }
      possible = !candidates.empty? || records.any? { |row| !row.fetch('provenance_artifact_ids').empty? }
      checked_at = http.responses.values.map { |entry| Time.iso8601(entry.fetch('retrieved_at')) }.min.utc.iso8601
      { 'repository' => HISTORY::REPOSITORY, 'version' => version, 'commit' => commit, 'tree' => source.fetch('tree'),
        'release_url' => publication.fetch('url'), 'compiler_url' => archive.fetch('url'), 'compiler_sha256' => archive.fetch('sha256'),
        'compiler_bytes' => archive.fetch('bytes'), 'module_sha256' => metadata.fetch('sha256'), 'checked_at' => checked_at,
        'release_assets' => assets.size, 'provenance_asset_ids' => candidates, 'build_records' => records,
        'state' => possible ? 'publisher_evidence_requires_verification' : 'publisher_provenance_unavailable' }
    end

    def build_record(http, run, commit, sha)
      unless run['head_sha'] == commit && run.dig('repository', 'full_name').to_s.casecmp?(HISTORY::REPOSITORY)
        raise Failure, 'publisher_build_commit_mismatch'
      end
      id = run.fetch('id')
      path = "#{API}/actions/runs/#{id}"
      artifacts = listing(http.get("#{path}/artifacts?per_page=#{PAGE_SIZE}&page=1"), 'artifacts')
      jobs = listing(http.get("#{path}/jobs?filter=all&per_page=#{PAGE_SIZE}&page=1"), 'jobs')
      raise Failure, 'publisher_job_commit_mismatch' unless jobs.all? { |job| job.values_at('run_id', 'head_sha') == [id, commit] }

      run.slice('id', 'path', 'status', 'conclusion').merge('jobs' => jobs.map { |job| job.fetch('id') },
        'artifacts' => artifacts.size,
        'provenance_artifact_ids' => artifacts.filter_map { |asset| asset.fetch('id') if provenance_asset?(asset, sha) })
    end

    def provenance_asset?(asset, sha)
      (sha && asset['digest'] == "sha256:#{sha}") || asset['name'].to_s.match?(/attest|provenance|sigstore|cosign|slsa|compiler/i)
    end
  end
end
