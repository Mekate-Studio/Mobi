# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'assessment_publication_queue'

module Maintenance
  # Oversized selected primary JARs use the same chunk transport and ceilings
  # as compiler JARs. Reuse requires the exact pair and rehashes each chunk.
  class AssessmentSelectedArchiveRanges
    DIRECTORY = 'selected-archive-ranges'
    PACKET_FILE = 'selected-gradle-compiler-ranges.json'
    GRADLE_COMPILER = { 'group' => 'org.jetbrains.kotlin', 'name' => 'kotlin-compiler-embeddable', 'version' => '2.2.10' }.freeze
    PHASES = %w[baseline candidate].freeze
    MAX_PROOF = 32 * 1024
    MAX_RETAINED = 4

    def initialize(root, policy_sha256:, max_age_seconds:, named_source: nil)
      @directory = File.join(File.realpath(root), '.maintenance', DIRECTORY)
      @policy = policy_sha256
      @max_age = max_age_seconds
      @named_source = named_source
    end

    def replay(claims, now: Time.now.utc)
      pointer = JSON.parse(read_file(File.join(@directory, 'latest.json'), 4096))
      name, sha = pointer.values_at('directory', 'sha256')
      return unless name.is_a?(String) && name.match?(/\Aproof-[0-9a-f]{32}\z/) && AssessmentPacket::SHA.match?(sha.to_s)

      directory = File.join(@directory, name)
      proof = JSON.parse(read_file(File.join(directory, 'result.json'), MAX_PROOF))
      return unless proof['policy_sha256'] == @policy && proof['sha256'] == sha &&
        Maintenance.digest(proof.reject { |key, _| key == 'sha256' }) == sha

      component = proof.fetch('component')
      url = AssessmentSecurity.archive_jar_url(component)
      identity = proof.fetch('identity')
      return unless proof['url'] == url && paired?(claims, component, identity)

      verify_chunks(directory, url, identity, proof.fetch('ranges'), now)
      reference(proof, 'retained_selected_archive_ranges')
    rescue Failure, ArgumentError, KeyError, TypeError, JSON::ParserError, SystemCallError
      nil
    end

    def acquire(http, claims, reference_row, source: nil)
      component = reference_row.fetch('component')
      identity = reference_row.fetch('identity')
      url = AssessmentSecurity.archive_jar_url(component)
      return unless paired?(claims, component, identity) && exact_404?(http.failures, reference_row, url)

      store(http, component, url, identity, source: source).reject { |key, _| key == 'proof_path' }
    rescue Failure, SystemCallError
      nil
    end

    def prioritize_gradle_compiler(http, claims)
      row = claims.fetch('baseline').find { |claim| claim['build_selected'] == true && claim['component'] == GRADLE_COMPILER }
      return unless row && paired?(claims, GRADLE_COMPILER, row.fetch('identity'))

      path = File.join(http.output, PACKET_FILE)
      return verify_packet_proof(http.output, identity: row.fetch('identity')) if File.file?(path)

      identity = row.fetch('identity')
      if reuse_named_gradle_ranges(http.output, identity)
        return verify_packet_proof(http.output, identity: identity)
      end

      url = AssessmentSecurity.archive_jar_url(GRADLE_COMPILER)
      checksum = AssessmentSecurity.archive_checksum_reference(http, row.merge('url' => url + '.sha256'), {})
      return checksum if checksum['state'] == 'published_checksum_matches'
      return unless exact_404?(http.failures, checksum, url)

      plan = layout(identity)
      http.require_capacity!(requests: plan.size, bytes: identity.fetch('bytes'))
      ranges = capture_ranges(http, http.output, GRADLE_COMPILER, url, identity, plan)
      proof = { 'schema' => 1, 'policy_sha256' => @policy, 'component' => GRADLE_COMPILER,
        'url' => url, 'identity' => identity, 'ranges' => ranges }
      proof['sha256'] = Maintenance.digest(proof)
      RunStore.atomic(path, proof)
      verify_packet_proof(http.output, identity: identity)
    rescue Failure, SystemCallError
      # The ordinary reference path still records unresolved evidence.
      nil
    end

    def verify_packet_proof(directory, identity:, now: Time.now.utc)
      proof = JSON.parse(read_file(File.join(directory, PACKET_FILE), MAX_PROOF))
      publisher = URI(proof.fetch('url'))
      registry = "#{publisher.scheme}://#{publisher.host}/maven2"
      url = AssessmentCompilerPlugins.artifact_url(GRADLE_COMPILER, registry)
      unless proof.values_at('schema', 'policy_sha256', 'component', 'url', 'identity') == [1, @policy, GRADLE_COMPILER, url, identity] &&
             eligible?(identity) && proof['sha256'] == Maintenance.digest(proof.except('sha256'))
        raise Failure, 'selected_gradle_compiler_range_proof_changed'
      end

      ranges = proof.fetch('ranges')
      verify_chunks(directory, url, identity, ranges, now)
      reference(proof, 'prioritized_selected_archive_ranges').merge('proof_file' => PACKET_FILE, 'provider_requests' => ranges.size)
    rescue JSON::ParserError, URI::InvalidURIError, KeyError, TypeError
      raise Failure, 'selected_gradle_compiler_range_proof_invalid'
    end

    def verify_assessment(root, path)
      packet, path, seal = AssessmentPacket.read(File.realpath(root), path)
      row = packet.fetch('assessments').find do |entry|
        entry['assessment_started'] && entry.dig('stages', 'qualification', 'state') == 'complete'
      end
      stages = row.fetch('stages')
      native = stages.dig('qualification', 'run_id')
      raise Failure, 'selected_archive_source_invalid' unless RunStore::ID.match?(native.to_s) && packet['policy_sha256'] == @policy

      claims = PHASES.to_h do |phase|
        name = "native/#{native}/assessment-advisories-#{phase}.json"
        sha = stages.dig('evidence', 'files', name)
        file = File.join(File.dirname(path), name)
        raise Failure, 'selected_archive_source_invalid' unless sha == stages.dig('security', 'advisories', phase, 'receipt_sha256')

        AssessmentPacket.reference!(file, sha)
        [phase, JSON.parse(read_file(file, AssessmentClasspaths::MAX_TEXT)).fetch('byte_references').fetch('references')]
      end
      row = claims.fetch('baseline').find do |candidate|
        component, identity = candidate.values_at('component', 'identity')
        paired?(claims, component, identity) &&
          exact_404?(packet.fetch('provider_failures'), candidate, AssessmentSecurity.archive_jar_url(component))
      end
      raise Failure, 'selected_oversized_archive_unavailable' unless row

      limits = AssessmentPublicationQueue::LIMITS
      http = AssessmentHTTP.new(File.dirname(path), max_requests: limits.fetch('requests'),
        max_total_bytes: limits.fetch('bytes'), seconds: limits.fetch('seconds'))
      store(http, row.fetch('component'), AssessmentSecurity.archive_jar_url(row.fetch('component')), row.fetch('identity'),
        source: { 'run_id' => packet.fetch('run_id'), 'packet_sha256' => seal, 'source_sha256' => packet.fetch('source_sha256') })
    rescue KeyError, TypeError, JSON::ParserError, SystemCallError
      raise Failure, 'selected_archive_source_invalid'
    end

    private

    def reuse_named_gradle_ranges(output, identity)
      return unless @named_source

      file = @named_source.fetch('file')
      packet, _, seal = AssessmentPacket.read(File.expand_path('../../../..', file), file)
      raise Failure, 'Named Gradle compiler packet changed' unless seal == @named_source.fetch('packet_sha256')

      row = packet.fetch('assessments').find { |entry| entry['assessment_started'] }
      expected = row&.dig('stages', 'security', 'prioritized_gradle_compiler')
      return unless expected&.fetch('identity', nil) == identity

      origin = File.join(File.dirname(file), 'evidence')
      checked = begin
        verify_packet_proof(origin, identity: identity)
      rescue Failure
        return # The current ledger can reacquire expired or unavailable proof.
      end
      raise Failure, 'Named Gradle compiler proof changed' unless checked == expected

      proof = JSON.parse(read_file(File.join(origin, PACKET_FILE), MAX_PROOF))
      proof.fetch('ranges').each do |receipt|
        sha, length = receipt.values_at('sha256', 'bytes')
        body = read_file(File.join(origin, sha + '.body'), length, exact: length)
        raise Failure, 'Named Gradle compiler chunk changed' unless Digest::SHA256.hexdigest(body) == sha

        target = File.join(output, sha + '.body')
        if File.exist?(target)
          AssessmentPacket.reference!(target, sha)
        else
          File.open(target, File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) { |file| file.write(body) }
        end
      end
      RunStore.atomic(File.join(output, PACKET_FILE), proof)
      true
    end

    def eligible?(identity)
      AssessmentOwnership.identity!(identity)
      identity.fetch('bytes').between?(AssessmentHTTP::MAX_BYTES + 1, AssessmentPublicationQueue::LIMITS.fetch('bytes'))
    rescue Failure
      false
    end

    def paired?(claims, component, identity)
      claims.keys.sort == PHASES.sort && eligible?(identity) && claims.values.all? do |rows|
        matches = rows.select { |row| row['build_selected'] == true && row['component'] == component }
        matches.one? && matches.first['identity'] == identity
      end
    end

    def exact_404?(failures, row, url)
      sidecar = url + '.sha256'
      receipt = row['provider_failure']
      row.values_at('build_selected', 'state', 'reason', 'url') == [true, 'incomplete', 'provider_http_404', sidecar] &&
        receipt.is_a?(Hash) && failures.include?(receipt) && receipt.values_at('url', 'reason', 'request_sha256', 'url_sha256') ==
          [sidecar, 'provider_http_404', Maintenance.digest(nil), Digest::SHA256.hexdigest(sidecar)]
    end

    def layout(identity)
      bytes = identity.fetch('bytes')
      (0...bytes).step(AssessmentHTTP::MAX_BYTES).map do |offset|
        [offset, [AssessmentHTTP::MAX_BYTES, bytes - offset].min]
      end
    end

    def store(http, component, url, identity, source:)
      plan = layout(identity)
      http.require_capacity!(requests: plan.size, bytes: identity.fetch('bytes'))
      parent = File.dirname(@directory)
      raise Failure, 'selected_archive_range_path_invalid' unless File.realpath(parent) == parent

      FileUtils.mkdir_p(@directory, mode: 0o700)
      raise Failure, 'selected_archive_range_path_invalid' unless File.realpath(@directory) == @directory

      File.open(File.join(@directory, 'lease'), File::RDWR | File::CREAT | File::NOFOLLOW | File::NONBLOCK, 0o600) do |lease|
        raise Failure, 'selected_archive_range_busy' unless lease.stat.file? && lease.flock(File::LOCK_EX | File::LOCK_NB)

        bound_storage
        name = 'proof-' + SecureRandom.hex(16)
        directory = File.join(@directory, name)
        Dir.mkdir(directory, 0o700)
        complete = false
        begin
          ranges = capture_ranges(http, directory, component, url, identity, plan)
          proof = { 'schema' => 1, 'source' => source, 'component' => component, 'url' => url, 'identity' => identity,
            'policy_sha256' => @policy, 'ranges' => ranges }
          proof['sha256'] = Maintenance.digest(proof)
          RunStore.atomic(File.join(directory, 'result.json'), proof)
          RunStore.atomic(File.join(@directory, 'latest.json'), { 'directory' => name, 'sha256' => proof.fetch('sha256') })
          complete = true
          reference(proof, 'selected_archive_ranges').merge('provider_requests' => ranges.size, 'proof_path' => File.join(directory, 'result.json'))
        ensure
          FileUtils.remove_entry_secure(directory) unless complete
        end
      end
    end

    def capture_ranges(http, directory, component, url, identity, plan)
      etag = nil
      ranges = plan.map do |offset, length|
        body, receipt = http.selected_jar_range(component, identity.fetch('bytes'), offset, length, etag: etag)
        etag ||= receipt.fetch('etag')
        chunk = File.join(directory, receipt.fetch('sha256') + '.body')
        File.open(chunk, File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) { |file| file.write(body) } unless File.exist?(chunk)
        receipt
      end
      verify_chunks(directory, url, identity, ranges, Time.now.utc)
      ranges
    end

    def bound_storage
      cutoff = Time.now.utc - @max_age
      retained = Dir.children(@directory).grep(/\Aproof-[0-9a-f]{32}\z/)
      retained.delete_if do |name|
        directory = File.join(@directory, name)
        file = File.join(directory, 'result.json')
        next false unless File.realpath(directory) == directory && File.file?(file) && File.mtime(file) < cutoff

        proof = JSON.parse(read_file(file, MAX_PROOF))
        stamps = proof.fetch('ranges').map { |receipt| Time.iso8601(receipt.fetch('retrieved_at')) }
        next false if stamps.empty? || stamps.max >= cutoff

        FileUtils.remove_entry_secure(directory)
        true
      rescue Failure, ArgumentError, KeyError, JSON::ParserError, SystemCallError
        false
      end
      raise Failure, 'selected_archive_range_storage_limit' if retained.size >= MAX_RETAINED
    end

    def read_file(path, limit, exact: nil)
      raise Failure, 'selected_archive_range_path_invalid' unless File.realpath(File.dirname(path)) == File.dirname(path)

      AssessmentPublicationQueue.read_range_file(path, limit, exact: exact)
    end

    def verify_chunks(directory, url, identity, receipts, now)
      plan = layout(identity)
      raise Failure, 'selected_archive_range_count_changed' unless receipts.is_a?(Array) && receipts.size == plan.size

      archive = Digest::SHA256.new
      etag = nil
      last = nil
      plan.zip(receipts).each do |(offset, length), receipt|
        request = { 'range' => "bytes=#{offset}-#{offset + length - 1}", 'if_match' => etag }
        sha, tag = receipt.values_at('sha256', 'etag')
        stamp = Time.iso8601(receipt.fetch('retrieved_at'))
        unless receipt.values_at('url', 'offset', 'bytes', 'total_bytes', 'request_sha256') ==
            [url, offset, length, identity.fetch('bytes'), Maintenance.digest(request)] &&
            tag.is_a?(String) && tag.match?(/\A"[\x21\x23-\x7e]{1,128}"\z/) && (!etag || tag == etag) &&
            (!last || stamp >= last) && stamp.between?(now - @max_age, now) && AssessmentPacket::SHA.match?(sha.to_s)
          raise Failure, 'selected_archive_range_receipt_changed'
        end
        etag ||= tag
        last = stamp
        body = read_file(File.join(directory, sha + '.body'), AssessmentHTTP::MAX_BYTES, exact: length)
        raise Failure, 'selected_archive_range_chunk_changed' unless Digest::SHA256.hexdigest(body) == sha

        archive.update(body)
      end
      raise Failure, 'selected_archive_range_jar_changed' unless archive.hexdigest == identity.fetch('sha256')
    end

    def reference(proof, source)
      identity = proof.fetch('identity')
      proof.slice('component', 'identity', 'url').merge('state' => 'published_artifact_bytes_match',
        'source' => source, 'reference_sha256' => identity.fetch('sha256'), 'receipt_sha256' => Maintenance.digest(proof.fetch('ranges')),
        'range_proof_sha256' => proof.fetch('sha256'), 'retrieved_at' => proof.fetch('ranges').first.fetch('retrieved_at'))
    end
  end
end
