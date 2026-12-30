# frozen_string_literal: true

require_relative 'assessment_toolchain_bootstrap_replay'
require_relative 'assessment_advisory_replay'

module Maintenance
  module AssessmentMetroSecurityReplay
    BOOTSTRAP = AssessmentToolchainBootstrapReplay
    PHASES = BOOTSTRAP::PHASES
    STORE = '.maintenance/metro-security-replays'
    module_function

    def replay(root, report_path, attribution_path, bootstrap_path, retained_path, now: Time.now.utc)
      report, directory, row, attribution, ledger, source = BOOTSTRAP.inputs(report_path, attribution_path, now: now)
      bootstrap_path = File.expand_path(bootstrap_path)
      bootstrap = BOOTSTRAP.read_checkpoint(bootstrap_path, source)
      raise Failure, 'Both Toolchain bootstrap phase checkpoints are required' unless bootstrap.keys == PHASES

      donor = retained_kotlin(retained_path, report.fetch('policy_sha256'), now)
      policy = JSON.parse(File.read(File.join(File.expand_path('../../../..', source.fetch('report')), 'maintenance-policy.json')))
      capture = capture_time(report)
      ttl = policy.values_at('release_evidence_max_age_hours', 'advisory_max_age_hours').map { |hours| hours * 3600 }
      binding = source.merge('bootstrap_checkpoint_sha256' => Maintenance.file_sha(bootstrap_path), 'retained_source' => donor.fetch('reference'))
      id = source.fetch('run_id')
      store = RunStore.new(File.join(root, STORE))
      store.lock(id) do
        file = store.path(id, '.json')
        state = checkpoint(file, binding)
        reused = state.fetch('phases').keys
        providers = [[report, directory], donor.values_at('report', 'directory')]
        publications = ArchivePublications.new(providers, capture, ttl.first)
        PHASES.each do |phase|
          receipt = BOOTSTRAP.verify_phase(phase, directory, row, attribution, source.fetch('native_run_id'))
          unless receipt == bootstrap.fetch(phase)
            raise Failure, 'Toolchain bootstrap phase checkpoint changed'
          end
          archives = verify_archives(phase, directory, row, source.fetch('native_run_id'), receipt, publications)
          record(file, binding, state, 'phases', phase, archives)
        end
        queries = state.dig('phases', 'baseline', 'additional_queries')
        unless queries == state.dig('phases', 'candidate', 'additional_queries')
          raise Failure, 'Metro phases disagree on the added advisory queries'
        end
        advisories = verify_advisories(donor, queries, capture, ttl.last)
        record(file, binding, state, nil, 'advisories', advisories)
        ledger_path = File.join(directory, 'evidence', AssessmentToolchainSourceImpact::LEDGER)
        raise Failure, 'Original Metro provider ledger changed' unless AssessmentToolchainSourceImpact.ledger(ledger_path) == ledger

        phases = state.fetch('phases')
        fresh = phases.values.all? do |phase|
          phase.fetch('fresh_publications_at_metro_capture') == phase.fetch('verified_archive_count')
        end
        gaps = []
        gaps << 'stale_archive_publication' unless fresh
        gaps << 'stale_provider' unless advisories.fetch('fresh_at_metro_capture')
        { 'state' => gaps.empty? ? 'metro_security_evidence_replayed' : 'incomplete', 'gaps' => gaps,
          'run_id' => id, 'checkpoint_file' => file, 'reused_archive_phases' => reused, 'budget' => source.fetch('budget'),
          'parent_packet_sha256' => source.fetch('parent_packet_sha256'), 'patch_sha256' => source.fetch('patch_sha256'),
          'archives' => phases.transform_values { |phase| phase.except('matches', 'additional_queries') },
          'advisories' => advisories.except('matches', 'findings'), 'adoption_authorized' => false }
      end
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Metro archive or advisory replay evidence is missing or malformed'
    end

    def capture_time(report)
      report.fetch('provider_evidence').map { |entry| Time.iso8601(entry.fetch('retrieved_at')) }.max ||
        raise(Failure, 'Missing provider capture time')
    end

    def retained_kotlin(retained_path, policy, now)
      file = File.expand_path(retained_path)
      owner = File.expand_path('../../../..', file)
      report, file, seal = AssessmentPacket.read(owner, file)
      row = report.fetch('assessments').find { |entry| entry['assessment_started'] }
      capture = capture_time(report)
      unless report.values_at('policy_sha256', 'operation_state') == [policy, 'assessment_packet_recorded'] &&
             row.values_at('component', 'baseline') == %w[kotlin 2.5.0-RC] && row.dig('release', 'version') == '2.5.0' &&
             capture <= now && AssessmentPacket.verify(owner, file, now: capture).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Retained Kotlin publication and advisory packet could not be verified'
      end

      directory = File.dirname(file)
      phases = PHASES.to_h do |phase|
        receipt, = phase_receipts(directory, row, row.dig('stages', 'qualification', 'run_id'), phase)
        raise Failure, 'Retained Kotlin advisory phase incomplete' unless receipt['advisory_state'] == 'complete'

        [phase, receipt]
      end
      { 'report' => report, 'directory' => directory, 'capture' => capture, 'phases' => phases,
        'reference' => { 'file' => file, 'run_id' => report.fetch('run_id'), 'packet_sha256' => seal } }
    end

    def phase_receipts(directory, row, native, phase)
      raise Failure, 'Unsafe Metro archive phase' unless PHASES.include?(phase) && RunStore::ID.match?(native)

      bundle = row.dig('stages', 'evidence', 'files')
      receipt = BOOTSTRAP.read_evidence(directory, "native/#{native}/assessment-advisories-#{phase}.json", bundle)
      [receipt, bundle]
    end

    def verify_archives(phase, directory, row, native, bootstrap, publications)
      receipt, bundle = phase_receipts(directory, row, native, phase)
      file = "native/#{native}/steps/#{phase}-toolchain-mobile/assessment-provenance.json"
      provenance = BOOTSTRAP.read_evidence(directory, file, bundle)
      selected = AssessmentOwnership.derive(provenance).fetch('archives').select { |archive| archive.fetch('selection_observed') }
      missing = bootstrap.dig('selected_archives_after', 'unverified_paths')
      matches = missing.map do |path|
        rows = selected.select { |archive| archive.fetch('path') == path }
        raise Failure, 'Selected Metro archive path missing or ambiguous' unless rows.one?

        publications.match(rows.first).merge('path' => path)
      end
      prior = receipt.fetch('byte_references')
      enhanced = prior.merge('references' => prior.fetch('references') + matches)
      input = { 'bootstrap_archives' => bootstrap.fetch('members').map { |member| member.fetch('identity') }.uniq,
        'selected_archive_inventory' => selected }
      libraries = receipt.fetch('compiler_library_ownership')
      unless AssessmentSecurity.selected_archive_ownership(input, libraries, prior) == bootstrap.fetch('selected_archives_after')
        raise Failure, 'Toolchain bootstrap archive selection changed'
      end
      result = AssessmentSecurity.selected_archive_ownership(input, libraries, enhanced)
      raise Failure, 'Metro selected archive evidence incomplete' unless result['state'] == 'complete'

      queries = bootstrap.fetch('members').map { |member| AssessmentCompilerLibraries.query(member.fetch('component')) }.uniq - receipt.fetch('queries')
      queries.sort_by! { |query| JSON.generate(query) }
      unless [queries.size, Maintenance.digest(queries)] == bootstrap.values_at('additional_advisory_query_count', 'additional_advisory_queries_sha256')
        raise Failure, 'Metro added advisory query plan changed'
      end
      { 'selected_archives' => result, 'verified_archive_count' => matches.size, 'matches' => matches,
        'fresh_publications_at_metro_capture' => matches.count { |match| match.fetch('fresh_at_metro_capture') },
        'additional_queries' => queries }
    end

    class ArchivePublications
      def initialize(providers, capture, max_age)
        @capture, @max_age = capture, max_age
        @transport = Maintenance.file_sha('/usr/bin/curl')
        @providers = providers.map do |report, directory|
          receipts = report.fetch('provider_evidence')
          [report.fetch('packet_sha256'), receipts, AssessmentClasspathReplay::RetainedBodies.new(File.join(directory, 'evidence'), receipts)]
        end
        @matches = {}
      end

      def match(selected)
        lead = AssessmentCompilerLibraries.lead("{#{selected.fetch('scope')}}/#{selected.fetch('path')}")
        component = lead.fetch('component')
        identity = selected.fetch('identity')
        unless lead.values_at('extension', 'member', 'classifier') == ['jar', nil, nil] &&
               selected.fetch('components').all? { |owner| owner == component.merge('kind' => 'maven') }
          raise Failure, 'Selected Metro archive publisher identity is ambiguous'
        end

        @matches[[component, identity]] ||= publication(lead.fetch('url'), identity).merge('component' => component,
          'identity' => identity, 'build_selected' => true, 'reference_sha256' => identity.fetch('sha256'))
      end

      def publication(url, identity)
        candidates = @providers.flat_map do |seal, receipts, reader|
          receipts.filter_map do |receipt|
            route = receipt.fetch('url')
            next unless [url, url + '.sha256'].include?(route) &&
                        receipt.values_at('transport_sha256', 'request_accept', 'request_sha256') == [@transport, '*/*', Maintenance.digest(nil)]

            time = Time.iso8601(receipt.fetch('retrieved_at'))
            [time, seal, receipt, reader] if time <= @capture
          end
        end
        time, seal, receipt, reader = candidates.reverse.max_by(&:first)
        raise Failure, "Retained selected archive publication missing for #{url}" unless receipt

        route = receipt.fetch('url')
        digest = Maintenance.digest(receipt)
        reader.receipt(route, digest: digest)
        checksum = route != url
        body = reader.body(receipt, checksum ? AssessmentCompilerLibraries::MAX_CHECKSUM : AssessmentHTTP::MAX_BYTES)
        matches = if checksum
                    body.strip[/\A([0-9a-fA-F]{64})(?:\s+[^\r\n]+)?\z/, 1]&.downcase == identity.fetch('sha256')
                  else
                    receipt.values_at('sha256', 'bytes') == identity.values_at('sha256', 'bytes')
                  end
        unless matches
          raise Failure, "Retained selected archive publication has changed bytes for #{url}"
        end
        { 'state' => checksum ? 'published_checksum_matches' : 'published_artifact_bytes_match', 'url' => route,
          'receipt_sha256' => digest, 'packet_sha256' => seal, 'retrieved_at' => receipt.fetch('retrieved_at'),
          'fresh_at_metro_capture' => @capture - time <= @max_age }
      end
    end

    def verify_advisories(donor, queries, metro_capture, max_age)
      capture = donor.fetch('capture')
      phases = donor.fetch('phases')
      bodies = AssessmentAdvisoryReplay::RetainedAdvisories.new(File.join(donor.fetch('directory'), 'evidence'),
        donor.dig('report', 'provider_evidence'), phases, capture_end: capture, max_age: max_age)
      donor_receipt = phases.fetch('candidate')
      slices = donor_receipt.fetch('queries').each_slice(100).to_a
      batches = donor_receipt.fetch('batches')
      raise Failure, 'Retained Kotlin query batches changed' unless slices.size == batches.size

      matches = slices.zip(batches).flat_map do |batch, recorded|
        next [] if (batch & queries).empty?

        payload = { 'queries' => batch }
        url = AdvisoryReview::API + 'querybatch'
        packet = bodies.packet(url, payload)
        result, errors = AdvisoryReview.packet(packet, url, payload, capture)
        rows = result['results']
        unless packet == recorded && errors.empty? && rows.is_a?(Array) && rows.size == batch.size
          raise Failure, 'Retained Kotlin advisory batch changed or was incomplete at capture'
        end
        batch.zip(rows).filter_map do |query, entry|
          next unless queries.include?(query)

          records = entry.fetch('vulns', [])
          unless entry['next_page_token'].to_s.empty? && records.is_a?(Array) &&
                 records.all? { |record| AdvisoryReview::ID.match?(record.fetch('id')) }
            raise Failure, 'Retained Kotlin advisory query results malformed or paginated'
          end
          { 'query' => query, 'response_sha256' => packet.fetch('response_sha256'),
            'retrieved_at' => packet.fetch('retrieved_at'), 'advisory_ids' => records.map { |record| record.fetch('id') }.uniq.sort }
        end
      end
      unless matches.map { |match| match.fetch('query') }.sort_by { |query| JSON.generate(query) } == queries && queries.any?
        raise Failure, 'Retained Kotlin advisory query coverage is incomplete or ambiguous'
      end

      ids = matches.flat_map { |match| match.fetch('advisory_ids') }.uniq.sort
      findings = ids.map do |id|
        result = AssessmentSecurity.finding_record(bodies, id, now: capture)
        raise Failure, 'Retained Kotlin advisory finding could not be verified' unless result.fetch('errors').empty?

        result.fetch('finding').merge('response_sha256' => result.dig('packet', 'response_sha256'),
          'retrieved_at' => result.dig('packet', 'retrieved_at'))
      end
      fresh = (matches + findings).all? { |entry| (metro_capture - Time.iso8601(entry.fetch('retrieved_at'))).between?(0, max_age) }
      { 'historical_state' => 'verified_at_source_capture', 'fresh_at_metro_capture' => fresh,
        'freshness_gap' => fresh ? nil : 'stale_provider', 'queries_verified' => matches.size, 'query_sha256' => Maintenance.digest(queries),
        'findings_verified' => findings.size, 'provider_responses_verified' => bodies.verified_count,
        'source_capture_at' => capture.iso8601, 'metro_capture_at' => metro_capture.iso8601, 'matches' => matches, 'findings' => findings }
    end

    def checkpoint(file, binding)
      return { 'phases' => {} } unless File.exist?(file) || File.symlink?(file)

      unless File.file?(file) && !File.symlink?(file) && File.size(file) <= 8 * 1024 * 1024
        raise Failure, 'Unsafe Metro security replay checkpoint'
      end
      data = JSON.parse(File.read(file))
      unless data.delete('sha256') == Maintenance.digest(data) && data.fetch('binding') == binding
        raise Failure, 'Metro security replay checkpoint binding changed'
      end
      state = data.fetch('state')
      phases = state.fetch('phases').keys
      unless (state.keys - %w[phases advisories]).empty? && phases == PHASES.take(phases.size) &&
             (phases == PHASES || !state.key?('advisories'))
        raise Failure, 'Metro security replay checkpoint phase order changed'
      end
      state
    end

    def record(file, binding, state, group, key, value)
      section = group ? state.fetch(group) : state
      if section.key?(key)
        raise Failure, 'Metro security replay checkpoint receipt changed' unless section.fetch(key) == value

        return
      end
      section[key] = value
      data = { 'binding' => binding, 'state' => state }
      RunStore.atomic(file, data.merge('sha256' => Maintenance.digest(data)))
    end
  end
end
