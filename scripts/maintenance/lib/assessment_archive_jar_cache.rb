# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'assessment_compiler_libraries'
require_relative 'assessment_publication_queue'
require_relative 'run_store'

module Maintenance
  # The cache admits a scoped, publisher-bound paired result from owned storage.
  # Each use checks the original receipt time and rehashes the retained body.
  class AssessmentArchiveJarCache
    DIRECTORY = 'archive-jar-fallback'
    PROOF_LIMIT = 64 * 1024
    POINTER_LIMIT = 4096
    PACKET_LIMIT = 4
    PACKET_POINTER = 'assessment-packets.json'
    GROUP_PASS_LIMIT = 3
    PASS_KEYS = %w[directory proof_sha256].freeze

    def initialize(root, policy_sha256:, max_age_seconds:, named_source: nil, supplement: nil)
      @root = File.realpath(root)
      @store = File.join(@root, '.maintenance', DIRECTORY)
      @policy = policy_sha256
      @max_age = max_age_seconds
      @named_source, @supplement = named_source, supplement
    end

    def remember(reference, now: Time.now.utc)
      remember_record(reference, now)
    end

    def remember_group(references, now: Time.now.utc)
      unless references.is_a?(Array) && references.size.between?(2, GROUP_PASS_LIMIT) &&
             references.all? { |reference| reference.is_a?(Hash) && reference.keys.sort == %w[directory proof_sha256 run_id] } &&
             references.map { |reference| reference.fetch('run_id') }.uniq.one?
        raise Failure, 'archive_jar_cache_invalid_group'
      end

      remember_record(group_record(references), now)
    end

    def remember_assessment(output, report)
      run = report['run_id']
      expected = File.join(@root, '.maintenance', 'release-assessments', run.to_s)
      return unless RunStore::ID.match?(run.to_s) && expected == output && report['operation_state'] == 'assessment_packet_recorded'
      return unless report.fetch('assessments').any? do |row|
        %w[baseline candidate].all? { |phase| row.dig('stages', 'security', 'advisories', phase, 'live_archive_fallback_matches').to_i.positive? }
      end

      parent = File.dirname(@store)
      return unless File.realpath(parent) == parent
      Dir.mkdir(@store, 0o700) unless File.directory?(@store)
      return unless File.realpath(@store) == @store

      # The release-assessment lease serializes packet registration. The legacy
      # manual replay pointer remains independent.
      fresh = { 'run_id' => run, 'packet_sha256' => report.fetch('packet_sha256') }
      entries = ([fresh] + assessment_packets).uniq { |entry| entry.fetch('run_id') }.take(PACKET_LIMIT)
      RunStore.atomic(File.join(@store, PACKET_POINTER), { 'references' => entries })
    rescue Failure, KeyError, SystemCallError
      nil
    end

    def load(reference = nil, now: Time.now.utc)
      entries = []
      if File.directory?(@store) && File.realpath(@store) == @store
        records = reference ? [reference] : registered
        packets = {}
        entries = records.flat_map { |record| load_record(record, now, packets).flat_map(&:values) }
        entries.concat(assessment_packets.flat_map { |packet| load_assessment(packet, now) }) unless reference
      end
      entries.concat(load_assessment(@named_source, now, named: true)) if !reference && @named_source
      entries.concat(@supplement.load(now: now).values) if !reference && @supplement
      entries.group_by { |entry| entry.fetch('url').delete_suffix('.sha256') }.filter_map do |url, options|
        next unless options.map { |entry| entry.fetch('identity') }.uniq.one?

        [url, options.max_by { |entry| entry.fetch('retrieved_at') }]
      end.to_h
    end

    private

    def assessment_packets
      pointer = JSON.parse(read_file(File.join(@store, PACKET_POINTER), POINTER_LIMIT))
      records = pointer.fetch('references')
      return [] unless records.is_a?(Array) && records.size <= PACKET_LIMIT

      records.select do |row|
        row.is_a?(Hash) && row.keys.sort == %w[packet_sha256 run_id] &&
          RunStore::ID.match?(row['run_id'].to_s) && AssessmentPacket::SHA.match?(row['packet_sha256'].to_s)
      end.uniq { |row| row.fetch('run_id') }
    rescue Failure, KeyError, TypeError, JSON::ParserError, SystemCallError
      []
    end

    def load_assessment(reference, now, named: false)
      run = reference.fetch('run_id')
      path = named ? reference.fetch('file') : File.join('.maintenance', 'release-assessments', run, 'report.json')
      owner = named ? File.expand_path('../../../..', path) : @root
      packet, path, seal = AssessmentPacket.read(owner, path)
      return [] unless packet.values_at('run_id', 'policy_sha256', 'operation_state') == [run, @policy, 'assessment_packet_recorded'] &&
        seal == reference['packet_sha256']

      directory = File.dirname(path)
      evidence = File.join(directory, 'evidence')
      return [] unless File.realpath(evidence) == evidence

      receipts = packet.fetch('provider_evidence')
      failures = packet.fetch('provider_failures')
      limit = AssessmentPublicationQueue::ASSESSMENT_REQUESTS
      return [] unless receipts.is_a?(Array) && failures.is_a?(Array) && receipts.size <= limit && failures.size <= limit

      successful = receipts.group_by { |receipt| receipt.fetch('url') }
      missing = failures.group_by { |receipt| receipt.fetch('url') }
      selected = packet.fetch('assessments').select { |row| row['assessment_started'] && row.dig('stages', 'qualification', 'state') == 'complete' }
      return [] unless selected.one?

      paired = %w[baseline candidate].map { |phase| live_fallbacks(directory, selected.first.fetch('stages'), phase) }
      return [] if paired.any?(&:empty?)

      remaining = AssessmentSecurity::ARCHIVE_JAR_FALLBACK_BYTES * (AssessmentSecurity::ARCHIVE_FOLLOWUP_BATCHES + 1)
      paired.first.filter_map do |url, row|
        next unless paired.last[url] && paired.last[url].slice('identity', 'receipt_sha256') == row.slice('identity', 'receipt_sha256') &&
          successful.fetch(url, []).one?
        next unless checksum_charge(evidence, row, successful.fetch(url + '.sha256', []), missing.fetch(url + '.sha256', []), now)

        receipt = successful.fetch(url).first
        bytes = receipt.fetch('bytes')
        next unless bytes.is_a?(Integer) && bytes.between?(1, remaining)

        entry = jar_reference(evidence, row, receipt, now, seal, seal)
        next unless entry

        remaining -= bytes
        entry.last
      end
    rescue Failure, KeyError, TypeError, ArgumentError, NoMethodError, JSON::ParserError, SystemCallError
      []
    end

    def live_fallbacks(directory, stages, phase)
      native = stages.dig('qualification', 'run_id')
      return {} unless RunStore::ID.match?(native.to_s) && stages.dig('evidence', 'state') == 'complete'

      relative = "native/#{native}/assessment-advisories-#{phase}.json"
      sha = stages.dig('evidence', 'files', relative)
      return {} unless AssessmentPacket::SHA.match?(sha.to_s) && sha == stages.dig('security', 'advisories', phase, 'receipt_sha256')

      file = File.join(directory, relative)
      return {} unless File.realpath(file) == file

      body = read_file(file, AssessmentClasspaths::MAX_TEXT)
      return {} unless Digest::SHA256.hexdigest(body) == sha

      rows = JSON.parse(body).fetch('byte_references').fetch('references').select do |row|
        row.values_at('build_selected', 'source', 'state') == [true, 'archive_jar_fallback', 'published_artifact_bytes_match'] &&
          row['url'] == AssessmentSecurity.archive_jar_url(row.fetch('component'))
      end
      # The initial batch and recorded-404 recovery can be followed by the
      # pass over previously unattempted selected archives. The total rehash
      # budget remains independent of how many the packet recorded.
      maximum = AssessmentSecurity::ARCHIVE_JAR_FALLBACK_LIMIT * (AssessmentSecurity::ARCHIVE_FOLLOWUP_BATCHES + 1) +
        AssessmentSecurity::ARCHIVE_REFERENCE_LIMIT
      return {} unless rows.size.between?(1, maximum) && rows.map { |row| row.fetch('url') }.uniq.size == rows.size

      rows.to_h { |row| [row.fetch('url'), row] }
    end

    def proof_count_limit
      AssessmentSecurity::ARCHIVE_REFERENCE_LIMIT / AssessmentSecurity::ARCHIVE_JAR_FALLBACK_LIMIT
    end

    def group_record(references)
      return references.first if references.one?

      { 'run_id' => references.first.fetch('run_id'), 'passes' => references.map { |reference| reference.slice(*PASS_KEYS) } }
    end

    def pass_references(record)
      return [] unless record.is_a?(Hash)
      return [record] unless record.key?('passes')

      run = record['run_id']
      passes = record['passes']
      return [] unless RunStore::ID.match?(run.to_s) && passes.is_a?(Array) && passes.size.between?(2, GROUP_PASS_LIMIT) &&
        passes.all? { |pass| pass.is_a?(Hash) && pass.keys.sort == PASS_KEYS && pass.values.all? { |value| value.is_a?(String) } } &&
        passes.map { |pass| pass.fetch('directory') }.uniq.size == passes.size

      passes.map { |pass| pass.merge('run_id' => run) }
    end

    def load_record(record, now, packets)
      # Each record keeps the same JAR read bound even when it points at
      # several passes. Charge attempted reads, including rejected bodies.
      budget = { remaining: AssessmentSecurity::ARCHIVE_JAR_FALLBACK_BYTES }
      pass_references(record).map { |reference| load_source(reference, now, packets, budget) }
    end

    def remember_record(record, now)
      proofs = load_record(record, now, {}) if File.directory?(@store) && File.realpath(@store) == @store
      raise Failure, 'archive_jar_cache_proof_unavailable' unless proofs && !proofs.empty? && proofs.none?(&:empty?)

      incoming = pass_references(record)
      File.open(File.join(@store, 'latest.lock'), File::RDWR | File::CREAT | File::NOFOLLOW | File::NONBLOCK, 0o600) do |lease|
        raise Failure, 'archive_jar_cache_registration_busy' unless lease.stat.file? && lease.flock(File::LOCK_EX | File::LOCK_NB)

        # Replace any individual entries already represented by the new
        # group. Keep the remaining passes of earlier overlapping groups.
        records = registered.filter_map do |existing|
          remaining = pass_references(existing) - incoming
          group_record(remaining) unless remaining.empty?
        end
        pointer = { 'references' => (records + [record]).last(proof_count_limit) }
        raise Failure, 'archive_jar_cache_pointer_limit' unless JSON.pretty_generate(pointer).bytesize + 1 <= POINTER_LIMIT

        RunStore.atomic(File.join(@store, 'latest.json'), pointer)
      end
    end

    def registered
      path = File.join(@store, 'latest.json')
      pointer = JSON.parse(read_file(path, POINTER_LIMIT))
      entries = pointer.fetch('references') { [pointer] }
      entries.is_a?(Array) && entries.size <= proof_count_limit ? entries : []
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError, JSON::ParserError, SystemCallError
      []
    end

    def packet_binding(run)
      packet, _path, seal = AssessmentPacket.read(@root, File.join('.maintenance', 'release-assessments', run, 'report.json'))
      eligible = packet.fetch('assessments').filter_map do |row|
        row.dig('stages', 'qualification', 'run_id') if row['assessment_started'] && row.dig('stages', 'qualification', 'state') == 'complete'
      end
      [packet['run_id'], packet['policy_sha256'], seal, eligible]
    end

    def load_source(reference, now, packets, budget)
      directory = reference.fetch('directory')
      run = reference.fetch('run_id')
      seal = reference.fetch('proof_sha256')
      return {} unless directory.match?(/\A(?:replay|priority)-[a-zA-Z0-9-]{1,100}\z/) &&
        RunStore::ID.match?(run) && AssessmentPacket::SHA.match?(seal)

      packet_run, policy, packet_sha, eligible = packets[run] ||= packet_binding(run)
      return {} unless [packet_run, policy] == [run, @policy]

      folder = File.join(@store, directory)
      return {} unless File.realpath(folder) == folder

      proof = JSON.parse(read_file(File.join(folder, 'result.json'), PROOF_LIMIT))
      return {} unless %w[paired_build_selected_archive_slice paired_build_selected_archive_priority_replay].include?(proof['scope']) &&
        proof.values_at('retained_packet_sha256', 'sha256') == [packet_sha, seal] &&
        Maintenance.digest(proof.reject { |key, _| key == 'sha256' }) == seal
      return {} unless eligible.include?(proof.fetch('native_run_id'))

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
      return {} unless urls.all? { |url| successful.fetch(url, []).one? }

      total = urls.sum { |url| successful.fetch(url).first.fetch('bytes') }
      return {} unless total.between?(1, budget.fetch(:remaining))

      checksums = baseline.map do |row|
        url = row.fetch('url')
        checksum_url = url + '.sha256'
        checksum_charge(folder, row, successful.fetch(checksum_url, []), missing.fetch(checksum_url, []), now)
      end
      return {} if checksums.any?(&:nil?) || proof.fetch('charged_bytes') < total + checksums.sum

      budget[:remaining] -= total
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
