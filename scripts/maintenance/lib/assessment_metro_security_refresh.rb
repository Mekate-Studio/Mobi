# frozen_string_literal: true

require_relative 'assessment_metro_security_replay'

module Maintenance
  # Refresh the exact publications and added query set from a verified replay.
  # The native captures and original assessment keep their historical dates.
  class AssessmentMetroSecurityRefresh
    REPLAY = AssessmentMetroSecurityReplay
    BOOTSTRAP = REPLAY::BOOTSTRAP
    PHASES = REPLAY::PHASES
    STORE = '.maintenance/metro-security-refreshes'
    REQUESTS = AssessmentPublicationQueue::ASSESSMENT_REQUESTS
    BYTES = AssessmentPublicationQueue::ASSESSMENT_BYTES
    SECONDS = AssessmentPublicationQueue::ASSESSMENT_SECONDS
    LEDGER = AssessmentToolchainSourceImpact::LEDGER

    def initialize(root, replay_path, attribution_path, bootstrap_path)
      @root = root
      replay_path = File.expand_path(replay_path)
      replay_sha = Maintenance.file_sha(replay_path)
      input = AssessmentBootstrapOwnership.read_json(replay_path, 8 * 1024 * 1024, replay_sha).fetch('binding')
      @report, @directory, row, attribution, _, binding = BOOTSTRAP.inputs(input.fetch('report'), attribution_path, now: Time.now.utc)
      @policy = JSON.parse(File.read(File.join(File.expand_path('../../../..', binding.fetch('report')), 'maintenance-policy.json')))
      @release_age, @advisory_age = @policy.values_at('release_evidence_max_age_hours', 'advisory_max_age_hours').map { |hours| hours * 3600 }
      donor = REPLAY.retained_kotlin(input.dig('retained_source', 'file'), @report.fetch('policy_sha256'), Time.now.utc)
      replay_binding = binding.merge('bootstrap_checkpoint_sha256' => Maintenance.file_sha(bootstrap_path), 'retained_source' => donor.fetch('reference'))
      replay = REPLAY.checkpoint(replay_path, replay_binding)
      bootstrap = BOOTSTRAP.read_checkpoint(File.expand_path(bootstrap_path), binding)
      raise Failure, 'Completed paired Metro replay required for refresh' unless bootstrap.keys == PHASES && replay.key?('advisories')

      packages = REPLAY::ArchivePublications.new([[@report, @directory], donor.values_at('report', 'directory')], REPLAY.capture_time(@report), @release_age)
      native = binding.fetch('native_run_id')
      @phases = PHASES.to_h do |phase|
        prior = BOOTSTRAP.verify_phase(phase, @directory, row, attribution, native)
        raise Failure, 'Metro bootstrap input changed before refresh' unless prior == bootstrap.fetch(phase)

        archives = REPLAY.verify_archives(phase, @directory, row, native, prior, packages)
        raise Failure, 'Metro archive replay input changed before refresh' unless archives == replay.dig('phases', phase)

        [phase, archives]
      end
      # The canonical route, captured identity and retained receipt must agree
      # across both phases before a single refresh can cover both.
      archive_plans = @phases.values.map { |phase| phase.fetch('matches').map { |row| row.except('path') }.sort_by { |row| row.fetch('url') } }
      @queries = @phases.dig('baseline', 'additional_queries')
      unless archive_plans.first == archive_plans.last && archive_plans.first.map { |row| row.fetch('url') }.uniq.size == archive_plans.first.size &&
             @queries == @phases.dig('candidate', 'additional_queries') && Maintenance.digest(@queries) == replay.dig('advisories', 'query_sha256')
        raise Failure, 'Metro refresh phases disagree on the exact publication or advisory plan'
      end
      @publications = archive_plans.first
      @phase_advisories = PHASES.to_h { |phase| [phase, REPLAY.phase_receipts(@directory, row, native, phase).first] }
      @binding = binding.slice('parent_packet_sha256', 'patch_sha256', 'native_run_id').merge(
        'parent_run_id' => @report.fetch('run_id'), 'historical_replay_sha256' => replay_sha, 'policy_sha256' => @report.fetch('policy_sha256'),
        'publication_plan_sha256' => Maintenance.digest(@publications), 'additional_queries_sha256' => Maintenance.digest(@queries))
    end

    def run(resume_id: nil, verify: false)
      raise Failure, 'A saved Metro refresh run ID is required for verification' if verify && !resume_id

      id = resume_id || SecureRandom.hex(16)
      store = RunStore.new(File.join(@root, STORE))
      store.lock(id, create: !resume_id) do
        directory = store.path(id)
        budget_file = File.join(directory, LEDGER)
        packet_file = File.join(directory, 'report.json')
        archive_file = File.join(directory, 'archives.json')
        binding = @binding.merge('run_id' => id)
        if resume_id
          raise Failure, 'Metro refresh run directory changed' unless File.realpath(directory) == directory

          ledger = self.class.checked_ledger(budget_file, binding)
        else
          Dir.mkdir(directory, 0o700)
        end
        if File.exist?(packet_file) || verify
          return verify_packet(packet_file, archive_file, directory, ledger, binding)
        end

        http = AssessmentHTTP.new(directory, max_requests: REQUESTS, max_total_bytes: BYTES, seconds: SECONDS,
          checkpoint: budget_file, checkpoint_binding: binding, resume: !!resume_id, release_max_age: @release_age, advisory_max_age: @advisory_age)
        started = http.deadline_at - SECONDS
        archived = File.exist?(archive_file)
        reader = archived ? Reader.new(directory, ledger.fetch('receipts')) : http
        archive_proof = verify_publications(reader, started)
        if archived
          require_same!(archive_file, archive_proof)
        else
          RunStore.atomic(archive_file, archive_proof)
        end
        shared = collect_shared(http)
        completed = Time.now.utc
        raise Failure, 'Metro security refresh deadline elapsed' if completed > http.deadline_at

        ledger = self.class.checked_ledger(budget_file, binding)
        result = packet(binding, ledger, archive_proof, shared, completed)
        RunStore.atomic(packet_file, result)
        result.merge('file' => packet_file, 'reused_archive_checkpoint' => archived)
      end
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Metro refresh inputs or checkpoint are missing or malformed'
    end

    def self.checked_ledger(path, binding)
      ledger = AssessmentToolchainSourceImpact.ledger(path)
      paid = ledger.fetch('receipts')
      unless ledger.values_at('binding', 'request_limit', 'byte_limit') == [binding, REQUESTS, BYTES] &&
             ledger.fetch('requests').between?(paid.size, REQUESTS) && ledger.fetch('charged_bytes').between?(paid.sum { |row| row.fetch('bytes') }, BYTES)
        raise Failure, 'Metro refresh ledger binding changed'
      end
      reader = Reader.new(File.dirname(path), paid)
      paid.each { |receipt| reader.body(receipt, AssessmentHTTP::MAX_BYTES) }
      ledger
    end

    def verify_publications(reader, started)
      @publications.map do |archive|
        next archive.merge('refresh' => 'reused_fresh') if (started - Time.iso8601(archive.fetch('retrieved_at'))).between?(0, @release_age)

        url = archive.fetch('url')
        checksum = url.end_with?('.sha256')
        limit = checksum ? AssessmentCompilerLibraries::MAX_CHECKSUM : AssessmentHTTP::MAX_BYTES
        body = reader.get(url, json: false, max_bytes: limit)
        receipt = reader.receipts.find { |row| row.values_at('url', 'request_sha256') == [url, Maintenance.digest(nil)] }
        identity = archive.fetch('identity')
        sha = checksum ? body.strip[/\A([0-9a-fA-F]{64})(?:\s+[^\r\n]+)?\z/, 1]&.downcase : Digest::SHA256.hexdigest(body)
        unless receipt && sha == identity.fetch('sha256') && (checksum || body.bytesize == identity.fetch('bytes'))
          raise Failure, "Refreshed publisher bytes do not match selected archive at #{url}"
        end
        archive.except('packet_sha256', 'fresh_at_metro_capture').merge('refresh' => 'refreshed',
          'receipt_sha256' => Maintenance.digest(receipt), 'retrieved_at' => receipt.fetch('retrieved_at'))
      end
    end

    def collect_shared(reader, now: nil)
      origins = @queries.to_h { |query| [Maintenance.digest(query), ['independently_reviewed_bootstrap_member']] }
      receipt = AssessmentSecurity.collect_advisories(reader, { 'shared' => { 'queries' => @queries, 'origins' => origins } }, now: now).fetch('shared')
      unless receipt['advisory_state'] == 'complete'
        raise Failure, "Metro shared advisory refresh incomplete (#{receipt.fetch('reasons').uniq.join(', ')})"
      end
      receipt.except('created_at')
    end

    def combined_advisories(shared, completed)
      retained = AssessmentAdvisoryReplay::RetainedAdvisories.new(File.join(@directory, 'evidence'), @report.fetch('provider_evidence'),
        @phase_advisories, capture_end: completed, max_age: @advisory_age)
      inputs = @phase_advisories.transform_values { |phase| phase.slice('queries', 'origins') }
      base = AssessmentSecurity.collect_advisories(retained, inputs, now: completed)
      base.to_h do |phase, receipt|
        prior = @phase_advisories.fetch(phase)
        fields = %w[queries_sha256 batches records findings]
        unless receipt['advisory_state'] == 'complete' && receipt.values_at(*fields) == prior.values_at(*fields) && (receipt.fetch('queries') & @queries).empty?
          raise Failure, 'Retained Metro advisory subset is stale or no longer matches the original scope'
        end
        queries = (receipt.fetch('queries') + @queries).sort_by { |query| JSON.generate(query) }
        findings = (receipt.fetch('findings') + shared.fetch('findings')).group_by { |finding| finding.fetch('id') }.sort.map do |_id, records|
          records.last.merge('queries' => records.flat_map { |record| record.fetch('queries') }.uniq)
        end
        [phase, { 'state' => 'provider_complete', 'advisory_state' => 'complete', 'queries' => queries,
          'queries_sha256' => Maintenance.digest(queries), 'findings' => findings }]
      end
    end

    def packet(binding, ledger, archive_proof, shared, completed)
      unless archive_proof.all? { |row| (completed - Time.iso8601(row.fetch('retrieved_at'))).between?(0, @release_age) }
        raise Failure, 'Metro selected publisher receipts are stale at refresh completion'
      end
      phases = combined_advisories(shared, completed)
      comparison = AssessmentSecurity.advisory_query_comparison(phases)
      raise Failure, 'Metro verified query comparison is incomplete' unless comparison['state'] == 'complete'

      summary = phases.transform_values { |row| { 'query_count' => row.fetch('queries').size, 'queries_sha256' => row.fetch('queries_sha256'),
        'finding_count' => row.fetch('findings').size } }
      value = { 'schema' => 1, 'state' => 'metro_security_refresh_recorded', 'binding' => binding, 'completed_at' => completed.iso8601(6),
        'budget' => ledger.slice('request_limit', 'byte_limit', 'requests', 'charged_bytes', 'deadline_at', 'sha256'),
        'archive_checkpoint_sha256' => Maintenance.digest(archive_proof), 'refreshed_publications' => archive_proof.count { |row| row['refresh'] == 'refreshed' },
        'reused_publications' => archive_proof.count { |row| row['refresh'] == 'reused_fresh' },
        'selected_archives' => @phases.transform_values { |row| row.fetch('selected_archives') },
        'shared_refresh' => { 'query_count' => @queries.size, 'receipt_sha256' => Maintenance.digest(shared), 'findings' => shared.fetch('findings').size },
        'advisory_phases' => summary, 'advisory_query_comparison' => comparison,
        'finding_delta' => AssessmentSecurity.finding_delta(phases).merge('scope' => 'verified_captured_advisory_queries'),
        'adoption_authorized' => false, 'pr_creation_authorized' => false }
      value.merge('packet_sha256' => Maintenance.digest(value))
    end

    def verify_packet(file, archive_file, directory, ledger, binding)
      original = read_json(file)
      completed = Time.iso8601(original.fetch('completed_at'))
      deadline = Time.iso8601(ledger.fetch('deadline_at'))
      unless completed.between?(deadline - SECONDS, [deadline, Time.now.utc].min)
        raise Failure, 'Metro refresh completion is outside the original provider window'
      end
      reader = Reader.new(directory, ledger.fetch('receipts'))
      archives = verify_publications(reader, deadline - SECONDS)
      require_same!(archive_file, archives)
      shared = collect_shared(reader, now: completed)
      verified = packet(binding, ledger, archives, shared, completed)
      raise Failure, 'Metro refresh packet changed' unless original == verified

      { 'state' => 'metro_security_refresh_verified', 'file' => file, 'run_id' => binding.fetch('run_id'),
        'packet_sha256' => original.fetch('packet_sha256'), 'budget' => original.fetch('budget') }
    end

    def require_same!(path, expected)
      raise Failure, 'Metro refresh archive checkpoint changed' unless expected == read_json(path)
    end

    def read_json(path)
      AssessmentBootstrapOwnership.read_json(path, 8 * 1024 * 1024, Maintenance.file_sha(path))
    end

    class Reader < AssessmentClasspathReplay::RetainedBodies
      attr_reader :receipts

      def initialize(directory, receipts)
        super
        @receipts = receipts
      end

      def get(url, json: false, max_bytes: AssessmentHTTP::MAX_BYTES)
        bytes = body(receipt(url), max_bytes)
        json ? JSON.parse(bytes) : bytes
      end

      def packet(url, payload)
        observed = receipt(url, payload: payload)
        { 'url' => url, 'request' => payload, 'body' => body(observed, AssessmentHTTP::MAX_BYTES).force_encoding(Encoding::UTF_8),
          'status' => 200, 'retrieved_at' => observed.fetch('retrieved_at'), 'response_sha256' => observed.fetch('sha256') }
      end
    end
  end
end
