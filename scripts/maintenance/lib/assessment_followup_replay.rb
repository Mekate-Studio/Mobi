# frozen_string_literal: true

require_relative 'assessment_followups'
require_relative 'assessment_metro_owner_advisories'
require_relative 'assessment_metro_delegated_gradle'

module Maintenance
  # Continue an exact sealed assessment offline. Freshness failures are
  # decision blockers, while local verification can still finish after cutoff.
  class AssessmentFollowupReplay
    MODE = 'retained_security_followups'
    INPUT = 'followup-input.json'
    FILES = %w[report archive_proof advisory_proof classpath_proof embedded_proof gradle_proof].freeze
    PHASES = AssessmentFollowups::PHASES
    BUDGET = AssessmentPublicationQueue
    AUTHORIZATION = { 'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }.freeze
    attr_reader :output, :reused

    def initialize(root, parent, manifest: nil, run_id: nil, now: Time.now.utc, verify: false)
      @now, @verify = now, verify
      if manifest
        data = read_json(File.expand_path(manifest, root))
        raise Failure, 'Assessment replay requires named retained evidence' unless data.keys.sort == FILES.sort

        @inputs = data.transform_values do |name|
          path = File.expand_path(name, root)
          { 'file' => path, 'sha256' => Maintenance.file_sha(path) }
        end
      else
        raise Failure, 'Invalid follow-up run ID' unless RunStore::ID.match?(run_id.to_s)

        @inputs = read_json(File.join(parent, run_id, INPUT))
      end
      @paths = @inputs.transform_values do |reference|
        file = reference.fetch('file')
        AssessmentPacket.reference!(file, reference.fetch('sha256'))
        file
      end
      file = @paths.fetch('report')
      owner = File.expand_path('../../../..', file)
      @original, _, @seal = AssessmentPacket.read(owner, file)
      @source = Source.new(owner)
      policy_file = File.join(root, 'maintenance-policy.json')
      raise Failure, 'Original assessment policy or source changed' unless Maintenance.file_sha(policy_file) == @original.fetch('policy_sha256') &&
        @original['source_sha256'] == Maintenance.digest(@source.files) && @original['git'] == @source.git_identity

      @policy = read_json(policy_file)
      @native_dir = File.dirname(file)
      @run = @original.fetch('run_id')
      @output = File.join(parent, @run)
      started = @original.fetch('assessments').select { |row| row['assessment_started'] }
      @row = started.first
      raise Failure, 'Follow-up replay requires the exact passing native pair' unless (run_id.nil? || run_id == @run) && started.one? &&
        @original['operation_state'] == 'assessment_packet_recorded' &&
        @row.dig('stages', 'qualification').values_at('state', 'baseline', 'candidate') == %w[complete passed passed] &&
        %w[cleanup evidence].all? { |stage| @row.dig('stages', stage, 'state') == 'complete' }

      @patch = @row.fetch('patch_sha256')
      AssessmentPacket.candidate_patch!(@source, @native_dir, @row)
      @native = @row.dig('stages', 'qualification', 'run_id')
      @ledger_file = File.join(@native_dir, 'evidence', 'provider-budget.json')
      @ledger = AssessmentToolchainSourceImpact.ledger(@ledger_file)
      @budget = @ledger.slice('requests', 'request_limit', 'charged_bytes', 'byte_limit', 'deadline_at', 'sha256')
      raise Failure, 'Follow-up replay requires the original bounded ledger' unless @budget.values_at('request_limit', 'byte_limit', 'requests', 'charged_bytes') ==
        [BUDGET::ASSESSMENT_REQUESTS, BUDGET::ASSESSMENT_BYTES, @original['provider_requests'], @original['provider_charged_bytes']]

      @binding = { 'parent_packet_sha256' => @seal, 'patch_sha256' => @patch, 'native_run_id' => @native, 'input_sha256' => Maintenance.digest(@inputs),
        'provider_ledger_sha256' => @ledger.fetch('sha256'), 'policy_sha256' => @original.fetch('policy_sha256') }
      @raw = PHASES.to_h { |phase| [phase, AssessmentMetroSecurityReplay.phase_receipts(@native_dir, @row, @native, phase).first] }
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Follow-up replay input or retained assessment is missing or malformed'
    end

    def run
      existed = File.exist?(@output)
      if existed
        valid = File.realpath(@output) == @output && read_json(File.join(@output, INPUT)) == @inputs
        raise Failure, 'Follow-up replay input changed' unless valid
      else
        Dir.mkdir(@output, 0o700)
        RunStore.atomic(File.join(@output, INPUT), @inputs)
      end

      lock = File.join(@output, 'followup.lock')
      File.open(lock, File::RDWR | File::CREAT | File::NOFOLLOW, 0o600) do |lease|
        raise Failure, 'Assessment follow-up replay is active' unless lease.flock(File::LOCK_EX | File::LOCK_NB)

        report_file = File.join(@output, 'report.json')
        prior = read_json(report_file) if File.exist?(report_file)
        stamp_file = File.join(@output, 'followup-start.json')
        raise Failure, 'Follow-up verification requires the recorded start and final packet' if @verify && (!prior || !File.file?(stamp_file))

        start = if File.exist?(stamp_file)
                  read_json(stamp_file)
                else
                  value = { 'binding' => @binding, 'started_at' => @now.iso8601(6) }
                  RunStore.atomic(stamp_file, value)
                  value
                end
        checked_at = Time.iso8601(start.fetch('started_at'))
        raise Failure, 'Follow-up replay start changed' unless start['binding'] == @binding && checked_at <= @now

        jobs = %w[publisher_capacity archive_ownership advisory_delta finding_followups]
        queue = AssessmentFollowups::Queue.new(File.join(@output, 'followup-checkpoint.json'), start, jobs)
        @reused = queue.reused
        results = queue.run(verify: @verify) do |job, completed|
          case job
          when 'publisher_capacity' then publisher_capacity(checked_at)
          when 'archive_ownership' then archive_ownership
          when 'advisory_delta' then advisory_delta
          when 'finding_followups' then finding_followups(completed.dig('advisory_delta', 'blocking_findings'))
          end
        end
        findings = results.fetch('advisory_delta').fetch('blocking_findings')
        blockers = []
        blockers.concat(results.dig('publisher_capacity', 'reason').split(',')) if results.dig('publisher_capacity', 'state') == 'blocked'
        blockers << 'security_decision_required' if findings.any?
        blockers << 'historical_replay_requires_current_evidence'
        decision = AssessmentFollowups.recommendation(@row.fetch('decision'), blockers)
        raise Failure, 'Original provider ledger changed during follow-up replay' unless AssessmentToolchainSourceImpact.ledger(@ledger_file) == @ledger
        @source.verify!

        report = { 'schema' => 1, 'kind' => 'local_release_assessment', 'run_id' => @run, 'operation_state' => 'assessment_packet_recorded',
          'state' => 'incomplete', 'selection' => { 'mode' => MODE }, 'binding' => @binding, 'checked_at' => start['started_at'],
          'provider_budget' => @budget.merge('additional_requests' => 0, 'additional_bytes' => 0), 'followups' => results,
          'assessment_prerequisite_complete' => false, 'decision' => decision,
          'assessments' => [@row.slice('component', 'baseline', 'release', 'patch_sha256', 'assessment_started').merge(
            'decision' => decision, 'stages' => @row.fetch('stages').transform_values { |stage| stage.slice('state') })] }.merge(AUTHORIZATION)
        report['packet_sha256'] = Maintenance.digest(report)
        raise Failure, 'Follow-up decision packet changed' if prior && report != prior

        RunStore.atomic(report_file, report) unless prior
        report
      end
    end

    def retained(name, packet_key: 'tca_packet_sha256')
      data = read_json(@paths.fetch(name))
      raise Failure, "Follow-up evidence belongs to another assessment: #{name}" unless data.fetch(packet_key) == @seal

      data
    end

    def publisher_capacity(checked_at)
      evidence = retained('classpath_proof')
      claims = PHASES.map { |phase| evidence.dig('phases', phase, 'publisher_claims') }
      raise Failure, 'Paired Kotlin publisher evidence changed' unless claims.uniq.one? && claims.first.is_a?(Array) && claims.first.size == 2

      observed = AssessmentFollowups.publications(@raw)
      targets = observed.map do |target|
        claim = claims.first.find { |entry| entry['url'] == target['url'] }
        raise Failure, 'Paired Kotlin publisher receipt missing' unless claim
        identity = claim.fetch('byte_identity')
        AssessmentOwnership.identity!(identity)
        PHASES.each do |phase|
          bindings = @raw.dig(phase, 'compiler_library_ownership', 'bindings').select { |row| row.dig('lead', 'url') == target['url'] }
          unless bindings.one? && bindings.first.fetch('identity').slice('sha256', 'bytes') == identity
            raise Failure, 'Publisher capacity target is outside the captured TCA classpath'
          end
        end

        requests = target.dig('component', 'name') == 'kotlin-compiler-embeddable' ?
          (identity.fetch('bytes') + AssessmentHTTP::MAX_BYTES - 1) / AssessmentHTTP::MAX_BYTES : 1
        target.merge('identity' => identity, 'requests' => requests, 'fresh' => (checked_at - Time.iso8601(claim.fetch('retrieved_at')))
          .between?(0, @policy.fetch('release_evidence_max_age_hours') * 3600))
      end
      capacity = AssessmentFollowups.reserve_publishers(LedgerWindow.new(@budget, checked_at), targets.reject { |entry| entry['fresh'] })
      capacity.merge('targets' => targets, 'remaining_bytes' => @budget.fetch('byte_limit') - @budget.fetch('charged_bytes'),
        'remaining_requests' => @budget.fetch('request_limit') - @budget.fetch('requests'))
    end

    # Read-only capacity view for a sealed ledger. A retained replay cannot
    # restart the clock or debit the provider.
    class LedgerWindow
      def initialize(budget, now)
        @budget, @now = budget, now
      end

      def require_capacity!(requests:, bytes:)
        reasons = []
        reasons << 'provider_deadline' if @now >= Time.iso8601(@budget.fetch('deadline_at'))
        reasons << 'provider_request_budget' if @budget.fetch('requests') + requests > @budget.fetch('request_limit')
        reasons << 'provider_total_byte_budget' if @budget.fetch('charged_bytes') + bytes > @budget.fetch('byte_limit')
        raise Failure, reasons.join(',') if reasons.any?
      end
    end

    def archive_ownership
      archives = retained('archive_proof')
      embedded = retained('embedded_proof')
      raise Failure, 'Retained archive proof ledger or patch changed' unless archives.values_at('native_run_id', 'patch_sha256', 'budget') == [@native, @patch, @ledger]

      sources = archive_sources(archives)
      PHASES.to_h do |phase|
        row = archives.dig('phases', phase)
        expected = @row.dig('stages', 'evidence', 'files', "native/#{@native}/steps/#{phase}-toolchain-mobile/assessment-provenance.json")
        raise Failure, 'Retained archive provenance digest changed' unless row['provenance_sha256'] == expected
        file = File.join(@native_dir, "native/#{@native}/steps/#{phase}-toolchain-mobile/assessment-provenance.json")
        AssessmentPacket.reference!(file, expected)
        ownership = AssessmentOwnership.derive(read_json(file))
        original = ownership.fetch('archives').select { |archive| archive.fetch('selection_observed') }
        members = AssessmentBootstrapOwnership.bind(ownership, sources.fetch('bootstrap'))
        raise Failure, 'Retained bootstrap ownership changed' unless row.dig('bootstrap', 'members') == members

        hits = row.fetch('matched_publications')
        hits.each { |hit| verify_archive_match!(hit, original, sources) }
        receipt = @raw.fetch(phase)
        selected = AssessmentSecurity.selected_archive_ownership(
          { 'bootstrap_archives' => members.map { |member| member.fetch('identity') },
            'selected_archive_inventory' => original }, receipt.fetch('compiler_library_ownership'),
          receipt.fetch('byte_references').merge('references' => receipt.dig('byte_references', 'references') + hits))
        raise Failure, 'Retained selected archive coverage changed' unless selected == row.fetch('archives') && selected['state'] == 'complete'

        comparison = receipt.fetch('embedded_class_attribution')
        embedded_phase = embedded.fetch('phases').fetch(phase)
        unless comparison['state'] == 'complete' && Maintenance.digest(comparison) == embedded_phase.fetch('comparison_sha256') &&
               comparison['verified'] == embedded_phase.fetch('containers_verified')
          raise Failure, 'Retained embedded archive coverage changed'
        end
        [phase, selected.merge('embedded_containers' => comparison.fetch('verified'))]
      end
    end

    def archive_sources(archives)
      donors = archives.fetch('donor').transform_values do |reference|
        AssessmentPacket.reference!(reference.fetch('file'), reference.fetch('sha256'))
        reference.fetch('file')
      end
      capture = Time.iso8601(archives.fetch('checked_at'))
      ttl = @policy.fetch('release_evidence_max_age_hours') * 3600
      raise Failure, 'Historical archive replay time is outside the TCA evidence window' if capture > @now

      version = @original.fetch('inventory').fetch('baseline').fetch('toolchain')
      bootstrap = AssessmentBootstrapOwnership.references(@source, version, attribution_path: donors.fetch('toolchain_attribution'))
      raise Failure, 'Retained bootstrap publication attribution unavailable' unless bootstrap['state'] == 'collected'

      refresh_path = donors.fetch('refresh_report')
      refresh = read_json(refresh_path)
      raise Failure, 'Historical archive refresh seal changed' unless refresh['packet_sha256'] == Maintenance.digest(refresh.except('packet_sha256'))

      refresh_dir = File.dirname(refresh_path)
      refresh_type = AssessmentMetroSecurityRefresh
      ledger = refresh_type.checked_ledger(File.join(refresh_dir, refresh_type::LEDGER), refresh.fetch('binding'))
      bodies = [refresh_type::Reader.new(refresh_dir, ledger.fetch('receipts'))]
      paths = [@paths.fetch('report'), *donors.values_at('metro_report', 'kotlin_report')]
      paths.each do |path|
        packet, _, = AssessmentPacket.read(File.expand_path('../../../..', path), path)
        bodies << refresh_type::Reader.new(File.join(File.dirname(path), 'evidence'), packet.fetch('provider_evidence'))
      end
      { 'capture' => capture, 'ttl' => ttl, 'bootstrap' => bootstrap, 'readers' => bodies,
        'metro_evidence' => File.join(File.dirname(donors.fetch('metro_report')), 'evidence') }
    end

    def verify_archive_match!(hit, selected, sources)
      expiry = sources.fetch('ttl')
      capture = sources.fetch('capture')
      unless (capture - Time.iso8601(hit.fetch('retrieved_at'))).between?(0, expiry) &&
             hit.values_at('build_selected', 'reference_sha256') == [true, hit.dig('identity', 'sha256')]
        raise Failure, 'Archive receipt is stale at the retained replay time'
      end

      jar = hit.fetch('url').delete_suffix('.sha256')
      endpoint = jar[%r{\Ahttps://[^/]+/maven2(?=/)}, 0]
      matching = selected.any? do |archive|
        next false unless archive.fetch('identity') == hit.fetch('identity') &&
                          archive.fetch('components').all? { |component| component == hit.fetch('component').merge('kind' => 'maven') }

        lead = AssessmentCompilerLibraries.lead("{#{archive.fetch('scope')}}/#{archive.fetch('path')}", endpoint)
        lead.values_at('component', 'url') == [hit.fetch('component'), jar]
      rescue Failure
        false
      end
      raise Failure, 'Publisher match has no exact selected archive' unless matching

      if hit['source'] == 'prioritized_selected_archive_ranges'
        ranges = AssessmentSelectedArchiveRanges.new(@source.root, policy_sha256: @original.fetch('policy_sha256'), max_age_seconds: expiry)
        proof = ranges.verify_packet_proof(sources.fetch('metro_evidence'), identity: hit.fetch('identity'), now: capture)
        raise Failure, 'Historical selected range receipts changed' unless proof == hit.except('build_selected')

        return
      end

      verified = sources.fetch('readers').any? do |reader|
        receipt = reader.receipt(hit.fetch('url'), digest: hit.fetch('receipt_sha256'))
        checksum = hit.fetch('url').end_with?('.sha256')
        body = reader.body(receipt, checksum ? AssessmentCompilerLibraries::MAX_CHECKSUM : AssessmentHTTP::MAX_BYTES)
        sha = checksum ? AssessmentCompilerLibraries.checksum(body, jar) : Digest::SHA256.hexdigest(body)
        receipt['retrieved_at'] == hit['retrieved_at'] && sha == hit.dig('identity', 'sha256') &&
          (checksum || body.bytesize == hit.dig('identity', 'bytes'))
      rescue Failure
        false
      end
      raise Failure, 'Historical archive publisher bytes could not be verified' unless verified
    end

    def advisory_delta
      evidence = retained('advisory_proof')
      phases = evidence.fetch('phases')
      verify_queries!(phases, evidence.fetch('checked_at'))
      raise Failure, 'Retained advisory phase coverage changed' unless phases.keys == PHASES

      PHASES.each do |phase|
        receipt = phases.fetch(phase)
        AssessmentSecurity.advisory_query_scope(receipt)
        raise Failure, 'Retained query plan dropped a captured query' unless (@raw.fetch(phase).fetch('queries') - receipt.fetch('queries')).empty? &&
          receipt.values_at('state', 'advisory_state') == %w[provider_complete complete]
      end
      delta = AssessmentSecurity.finding_delta(phases)
      comparison = AssessmentSecurity.advisory_query_comparison(phases)
      raise Failure, 'Retained advisory delta changed' unless delta == evidence.fetch('finding_delta') && comparison == evidence.fetch('query_comparison')
      blocked = phases.dig('candidate', 'findings').select { |finding| @policy.fetch('blocking_severities').include?(finding['severity']) || finding['severity'] == 'unknown' }
      { 'finding_delta' => delta, 'query_counts' => phases.transform_values { |phase| phase.fetch('queries').size },
        'blocking_findings' => AssessmentFollowups.dispositions(blocked) }
    end

    def verify_queries!(phases, checked_at)
      capture = AssessmentMetroSecurityReplay.capture_time(@original)
      ttl = @policy.fetch('advisory_max_age_hours') * 3600
      reader = AssessmentAdvisoryReplay::RetainedAdvisories.new(File.join(@native_dir, 'evidence'), @original.fetch('provider_evidence'),
        @raw, capture_end: capture, max_age: ttl)
      replayed = AssessmentSecurity.collect_advisories(reader, @raw.transform_values { |phase| phase.slice('queries', 'origins') }, now: capture)
      fields = %w[queries_sha256 batches records findings]
      unless replayed.all? { |phase, receipt| receipt['advisory_state'] == 'complete' && receipt.values_at(*fields) == @raw.fetch(phase).values_at(*fields) }
        raise Failure, 'Original paired advisory responses changed'
      end

      archive = retained('archive_proof')
      donors = archive.fetch('donor').transform_values do |ref|
        AssessmentPacket.reference!(ref.fetch('file'), ref.fetch('sha256'))
        ref.fetch('file')
      end
      shared = PHASES.map { |phase| phases.fetch(phase).fetch('queries') - @raw.fetch(phase).fetch('queries') }
      verified = PHASES.map do |phase|
        (archive.dig('phases', phase, 'bootstrap', 'members').map { |member| AssessmentCompilerLibraries.query(member.fetch('component')) }.uniq -
          @raw.fetch(phase).fetch('queries')).sort_by { |query| JSON.generate(query) }
      end
      unless shared.uniq.one? && shared == verified
        raise Failure, 'Added advisory queries differ from the selected bootstrap ownership'
      end

      stamp = Time.iso8601(checked_at)
      raise Failure, 'Retained advisory replay time changed' unless stamp >= capture && stamp <= @now

      refresh_path = donors.fetch('refresh_report')
      refresh = read_json(refresh_path)
      raise Failure, 'Historical shared advisory receipt seal changed' unless refresh['packet_sha256'] == Maintenance.digest(refresh.except('packet_sha256')) &&
        refresh.dig('binding', 'additional_queries_sha256') == Maintenance.digest(shared.first)

      refresh_dir = File.dirname(refresh_path)
      refresh_type = AssessmentMetroSecurityRefresh
      ledger = refresh_type.checked_ledger(File.join(refresh_dir, refresh_type::LEDGER), refresh.fetch('binding'))
      publisher = refresh_type::Reader.new(refresh_dir, ledger.fetch('receipts'))
      origins = shared.first.to_h { |query| [Maintenance.digest(query), ['independently_reviewed_bootstrap_member']] }
      extra = AssessmentSecurity.collect_advisories(publisher, { 'shared' => { 'queries' => shared.first, 'origins' => origins } },
        now: Time.iso8601(refresh.fetch('completed_at'))).fetch('shared')
      unless extra['advisory_state'] == 'complete' && Maintenance.digest(extra.except('created_at')) == refresh.dig('shared_refresh', 'receipt_sha256')
        raise Failure, 'Historical shared advisory responses changed'
      end

      index = AssessmentMetroOwnerAdvisories::EvidenceIndex.new(stamp, ttl)
      (replayed.values + [extra]).each { |receipt| index.add(receipt) }
      phases.each_value do |phase|
        targets = phase.fetch('queries')
        raise Failure, 'Historical advisory response missing or stale at replay time' unless targets.all? { |query| index.fresh_query?(query) }

        hits = targets.each_with_object({}) { |query, map| index.query_matches(query).each { |id| (map[id] ||= []) << query } }
        raise Failure, 'Historical advisory records missing or stale at replay time' unless hits.keys.all? { |id| index.fresh_finding?(id) }

        observed = hits.sort.map { |id, queries| index.finding(id).merge('queries' => queries) }
        raise Failure, 'Historical advisory findings differ from the verified query responses' unless phase['findings'] == observed
      end
    end

    def finding_followups(findings)
      groups = findings.group_by { |finding| finding['planned_check'] }
      checks = {}
      if (accessors = groups['delegated_gradle_accessors'])
        checks['gradle_accessors'] = gradle_scope(accessors.map { |finding| finding.fetch('id') }.sort)
      end
      { 'verified' => checks, 'unresolved_ids' => groups.fetch(nil, []).map { |finding| finding.fetch('id') }.sort }
    end

    def gradle_scope(ids)
      evidence = read_json(@paths.fetch('gradle_proof'))
      binding = evidence.fetch('binding')
      unless binding.values_at('original_packet_sha256', 'patch_sha256', 'native_run_id', 'original_ledger_sha256') ==
             [@seal, @patch, @native, @ledger.fetch('sha256')] &&
             evidence['risk_accepted'] == false && evidence['adoption_authorized'] == false
        raise Failure, 'Gradle follow-up belongs to a different assessment'
      end

      raise Failure, 'Gradle assessment scope was not derived from advisory evidence' unless ids == evidence.fetch('finding_scope').keys.sort
      checked = AssessmentMetroDelegatedGradle.allocate
      counts = PHASES.to_h do |phase|
        phase_proof = evidence.fetch('phases').fetch(phase)
        id = phase_proof.fetch('attempt')
        raise Failure, 'Unsafe delegated Gradle attempt ID' unless RunStore::ID.match?(id)

        dir = File.join(File.dirname(@paths.fetch('gradle_proof')), 'replay', phase, id)
        source = File.join(dir, 'source')
        raise Failure, 'Gradle capture source is not owned by its attempt' unless File.realpath(source) == source

        observed = checked.captures(File.join(dir, 'observations'))
        verified = observed.group_by { |row| checked.delegated_job(row) }.sort.to_h.transform_values do |rows|
          rows.map { |row| checked.validate_capture(row, source, dir, id) }
        end
        capture = phase_proof.fetch('delegated_builds')
        raise Failure, 'Retained Gradle operation or registry capture changed' unless verified == capture && checked.registry_row(dir) == phase_proof.fetch('registry')
        patch = AssessmentPacket.candidate_patch!(@source, @native_dir, @row)
        patch.each do |edit|
          AssessmentPacket.reference!(File.join(source, edit.fetch('path')), edit.fetch(phase == 'baseline' ? 'before_sha256' : 'after_sha256'))
        end
        AssessmentPacket.reference!(File.join(dir, 'android.log'), phase_proof.fetch('log_sha256'))
        AssessmentPacket.reference!(File.join(dir, 'stop.log'), phase_proof.fetch('stop_sha256'))
        if phase == 'baseline'
          raise Failure, 'Retained Gradle positive control changed' unless checked.read_positive(dir) == phase_proof.fetch('positive_control')
        end
        raise Failure, 'Gradle follow-up lacks both delegated jobs' unless capture.keys.sort == AssessmentMetroDelegatedGradle::JOBS.sort

        count = capture.values.flatten.count do |result|
          result.dig('settings', 'build_src_directory') == false &&
            %w[catalogs catalog_generation included_builds precompiled_sources precompiled_tasks precompiled_generation].all? { |key| result.fetch(key).empty? }
        end
        raise Failure, 'Gradle follow-up contains an accessor path or lacks observations' unless count.positive? && count == capture.values.flatten.size

        [phase, count]
      end
      control = evidence.dig('phases', 'baseline', 'positive_control')
      raise Failure, 'Gradle follow-up positive control is missing' unless control.fetch('catalog_generation').any? && control.fetch('precompiled_sources').any?

      { 'state' => 'scoped_evidence_verified', 'ids' => ids, 'observations' => counts, 'evidence_sha256' => @inputs.dig('gradle_proof', 'sha256'),
        'risk_accepted' => false }
    end

    def read_json(path)
      raise Failure, 'Unsafe retained follow-up evidence' unless File.file?(path) && File.realpath(path) == path && File.size(path) <= 32 * 1024 * 1024

      JSON.parse(File.read(path))
    end
  end
end
