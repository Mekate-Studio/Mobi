# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'assessment_compiler_libraries'
require_relative 'run_store'

module Maintenance
  # The cache admits a scoped, publisher-bound paired result from owned storage.
  # Each use checks the original receipt time and rehashes the retained body.
  class AssessmentArchiveJarCache
    DIRECTORY = 'archive-jar-fallback'
    PROOF_LIMIT = 64 * 1024
    POINTER_LIMIT = 4096

    def initialize(root, policy_sha256:, max_age_seconds:)
      @root = File.realpath(root)
      @store = File.join(@root, '.maintenance', DIRECTORY)
      @policy = policy_sha256
      @max_age = max_age_seconds
    end

    def remember(reference, now: Time.now.utc)
      raise Failure, 'archive_jar_cache_proof_unavailable' if load(reference, now: now).empty?

      references = (registered + [reference]).uniq.last(proof_count_limit)
      RunStore.atomic(File.join(@store, 'latest.json'), { 'references' => references })
    end

    def load(reference = nil, now: Time.now.utc)
      return {} unless File.directory?(@store) && File.realpath(@store) == @store

      sources = reference ? [reference] : registered
      entries = sources.flat_map { |source| load_source(source, now).values }
      entries.group_by { |entry| entry.fetch('url') }.filter_map do |url, options|
        next unless options.map { |entry| entry.fetch('identity') }.uniq.one?

        [url, options.max_by { |entry| entry.fetch('retrieved_at') }]
      end.to_h
    end

    private

    def proof_count_limit
      AssessmentSecurity::ARCHIVE_REFERENCE_LIMIT / AssessmentSecurity::ARCHIVE_JAR_FALLBACK_LIMIT
    end

    def registered
      path = File.join(@store, 'latest.json')
      pointer = JSON.parse(read_file(path, POINTER_LIMIT))
      entries = pointer.fetch('references') { [pointer] }
      entries.is_a?(Array) && entries.size <= proof_count_limit ? entries : []
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError, JSON::ParserError, SystemCallError
      []
    end

    def load_source(reference, now)
      directory = reference.fetch('directory')
      run = reference.fetch('run_id')
      seal = reference.fetch('proof_sha256')
      return {} unless directory.match?(/\A(?:replay|priority)-[a-zA-Z0-9-]{1,100}\z/) &&
        RunStore::ID.match?(run) && AssessmentPacket::SHA.match?(seal)

      packet, _path, packet_sha = AssessmentPacket.read(@root, File.join('.maintenance', 'release-assessments', run, 'report.json'))
      return {} unless packet.values_at('run_id', 'policy_sha256') == [run, @policy]

      folder = File.join(@store, directory)
      return {} unless File.realpath(folder) == folder

      proof = JSON.parse(read_file(File.join(folder, 'result.json'), PROOF_LIMIT))
      return {} unless %w[paired_build_selected_archive_slice paired_build_selected_archive_priority_replay].include?(proof['scope']) &&
        proof.values_at('retained_packet_sha256', 'sha256') == [packet_sha, seal] &&
        Maintenance.digest(proof.reject { |key, _| key == 'sha256' }) == seal
      return {} unless packet.fetch('assessments').any? do |row|
        row['assessment_started'] && row.dig('stages', 'qualification', 'state') == 'complete' &&
          row.dig('stages', 'qualification', 'run_id') == proof.fetch('native_run_id')
      end

      rows = proof.fetch('phases')
      return {} unless rows.keys.sort == %w[baseline candidate] && rows.values.all? do |phase|
        phase.is_a?(Array) && phase.size <= AssessmentSecurity::ARCHIVE_REFERENCE_LIMIT
      end

      # A partially completed pass can contribute only its successful live
      # JAR matches. A replayed row cannot become a new cache origin.
      matched = rows.transform_values do |phase|
        phase.select do |row|
          row['state'] == 'published_artifact_bytes_match' && %w[archive_jar_fallback archive_jar_with_checksum].include?(row['source'])
        end.sort_by { |row| row.fetch('url') }
      end
      baseline = matched.fetch('baseline')
      count = baseline.size
      receipts = proof.fetch('provider_receipts')
      failures = proof.fetch('provider_failures')
      requests = proof.fetch('provider_requests')
      return {} unless baseline == matched.fetch('candidate') && count.between?(1, AssessmentSecurity::ARCHIVE_JAR_FALLBACK_LIMIT) &&
        requests == receipts.size + failures.size && requests.between?(2 * count, AssessmentSecurity::ARCHIVE_REFERENCE_LIMIT) &&
        proof.fetch('network_requests', requests) == requests

      urls = baseline.map { |row| row.fetch('url') }
      return {} unless urls.uniq.size == count

      successful = receipts.group_by { |receipt| receipt.fetch('url') }
      missing = failures.group_by { |receipt| receipt.fetch('url') }
      checksums = baseline.map do |row|
        url = row.fetch('url')
        return {} unless successful.fetch(url, []).one?

        checksum_url = url + '.sha256'
        checksum_charge(folder, row, successful.fetch(checksum_url, []), missing.fetch(checksum_url, []), now)
      end
      return {} if checksums.any?(&:nil?)

      total = urls.sum { |url| successful.fetch(url).first.fetch('bytes') }
      return {} unless total.between?(1, AssessmentSecurity::ARCHIVE_JAR_FALLBACK_BYTES) &&
        proof.fetch('charged_bytes') >= total + checksums.sum

      baseline.filter_map do |row|
        jar_reference(folder, row, successful.fetch(row.fetch('url')).first, now, seal, packet_sha)
      end.to_h
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError, JSON::ParserError, SystemCallError
      {}
    end

    def read_file(path, limit, exact: nil)
      File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |stream|
        stat = stream.stat
        raise Failure, 'archive_jar_cache_file_invalid' unless stat.file? && stat.size.between?(1, limit) && (!exact || stat.size == exact)

        bytes = stream.read(limit + 1)
        raise Failure, 'archive_jar_cache_file_invalid' unless bytes && bytes.bytesize == stat.size

        bytes
      end
    end

    def checksum_charge(folder, row, receipts, failures, now)
      if row['source'] == 'archive_jar_fallback'
        if failures.one? && failures.first.values_at('reason', 'request_sha256') == ['provider_http_404', Maintenance.digest(nil)]
          return AssessmentCompilerLibraries::MAX_CHECKSUM
        end
        return
      end

      # Use the original successful sidecar response and the independent JAR
      # body. A sidecar alone does not establish the publisher's byte length.
      return unless receipts.one? && failures.empty?

      receipt = receipts.first
      return unless row['checksum_receipt_sha256'] == Maintenance.digest(receipt) && fresh_https_get?(receipt, now)

      body = AssessmentSecurity.retained_archive_checksum(folder, receipt)
      return unless AssessmentCompilerLibraries.checksum(body, row.fetch('url')) == row.dig('identity', 'sha256')

      receipt.fetch('bytes')
    end

    def fresh_https_get?(receipt, now)
      stamp = Time.iso8601(receipt.fetch('retrieved_at'))
      stamp <= now && now - stamp <= @max_age &&
        receipt.values_at('request_sha256', 'transport', 'transport_sha256') ==
          [Maintenance.digest(nil), 'https', Maintenance.file_sha('/usr/bin/curl')] && !receipt['redirect']
    end

    def jar_reference(folder, row, receipt, now, seal, packet_sha)
      url, sha, bytes, retrieved = receipt.values_at('url', 'sha256', 'bytes', 'retrieved_at')
      identity = { 'sha256' => sha, 'bytes' => bytes }
      AssessmentOwnership.identity!(identity)
      return unless bytes <= AssessmentSecurity::ARCHIVE_JAR_FALLBACK_BYTES
      return unless row.values_at('build_selected', 'reference_sha256', 'receipt_sha256') == [true, sha, Maintenance.digest(receipt)] &&
        row.fetch('identity').slice('sha256', 'bytes') == identity && fresh_https_get?(receipt, now)

      bytes_read = read_file(File.join(folder, sha + '.body'), bytes, exact: bytes)
      return unless Digest::SHA256.hexdigest(bytes_read) == sha

      [url, { 'url' => url, 'identity' => identity, 'state' => 'published_artifact_bytes_match',
        'source' => "retained_#{row.fetch('source')}", 'reference_sha256' => sha, 'receipt_sha256' => row.fetch('receipt_sha256'),
        'retrieved_at' => retrieved, 'archive_proof_sha256' => seal, 'archive_proof_packet_sha256' => packet_sha }]
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError, SystemCallError
      nil
    end
  end
end
