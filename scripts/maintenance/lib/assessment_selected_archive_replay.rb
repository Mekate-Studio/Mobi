# frozen_string_literal: true

require_relative 'assessment_bootstrap_ownership'
require_relative 'assessment_completion'
require_relative 'assessment_followups'
require_relative 'assessment_metro_security_replay'
require_relative 'assessment_selected_archive_ranges'
require_relative 'assessment_selected_classpath_replay'
require_relative 'assessment_selected_embedded_replay'
require_relative 'assessment_selected_owner_advisories'
require_relative 'assessment_exposure'

module Maintenance
  # Replay the missing archive checks from one exact, qualified pair. The
  # publishers, native results and decisions retain their original scope.
  class AssessmentSelectedArchiveReplay
    MODE = 'retained_selected_archive_replay'
    INPUT = 'selected-archive-input.json'
    CHECKPOINT = 'selected-archive-checkpoint.json'
    LIMITS = AssessmentPublicationQueue
    RANGE = AssessmentSelectedArchiveRanges
    PHASES = AssessmentFollowups::PHASES
    BOUNDS = { 'official_evidence_api_requests' => LIMITS::ASSESSMENT_REQUESTS,
      'official_response_bytes' => LIMITS::ASSESSMENT_BYTES }.freeze
    AUTHORIZATION = { 'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }.freeze
    PROVIDER_FIELDS = %w[provider_evidence provider_requests provider_charged_bytes provider_failures completion packet_sha256].freeze
    attr_reader :primary_reference

    def initialize(source, output, id, manifest: nil, now: Time.now.utc)
      @source, @output, @id, @now = source, output, id, now
      @input_file = File.join(output, INPUT)
      @inputs = manifest ? locate_inputs(manifest) : read(@input_file, 64 * 1024)
      parent = checked(@inputs.fetch('assessment'))
      @parent_root = File.realpath(File.expand_path('../../../..', parent))
      @parent, @parent_file, @parent_seal = AssessmentPacket.read(@parent_root, parent)
      @directory = File.dirname(@parent_file)
      @parent_source = Source.new(@parent_root)
      @policy = @parent.fetch('policy_sha256')
      policy = read(File.join(source.root, 'maintenance-policy.json'), 64 * 1024, sha: @policy)
      @max_age = policy.fetch('release_evidence_max_age_hours') * 3600
      @blocking_severities = policy.fetch('blocking_severities')
      @row, extra = @parent.fetch('assessments').select { |row| row['assessment_started'] }
      require_match!(@parent['operation_state'] == 'assessment_packet_recorded' && @row && !extra &&
        @row.dig('stages', 'qualification').values_at('state', 'baseline', 'candidate') == %w[complete passed passed] &&
        %w[cleanup evidence].all? { |stage| @row.dig('stages', stage, 'state') == 'complete' }, 'Expected one sealed passing assessment pair')
      require_match!(source.git_identity == @parent_source.git_identity && app_inputs(source) == app_inputs(@parent_source),
        'Selected archive replay app or Git identity changed')
      AssessmentPacket.candidate_patch!(@parent_source, @directory, @row)
      @native = @row.dig('stages', 'qualification', 'run_id')
      @parent_ledger = ledger(File.join(@directory, 'evidence', 'provider-budget.json'))
      @registry = @parent_ledger.dig('binding', 'maven_endpoint')
      @stages = @row.fetch('stages')
      @raw = PHASES.to_h do |phase|
        [phase, AssessmentMetroSecurityReplay.phase_receipts(@directory, @row, @native, phase).first]
      end
      @phases = PHASES.to_h { |phase| [phase, phase_inputs(phase)] }
      plans = @phases.values.map { |phase| phase.fetch('targets').values.sort_by { |row| row.fetch('url') } }
      require_match!(plans.uniq.one? && plans.first.size.between?(1, LIMITS::ASSESSMENT_REQUESTS) &&
        plans.first.map { |row| row.fetch('url') }.uniq.size == plans.first.size, 'Paired missing archive selections are different or empty')
      @targets = plans.first.to_h { |target| [target.fetch('url'), target] }
      @primary_reference = { 'file' => @parent_file, 'packet_sha256' => @parent_seal, 'run_id' => @parent.fetch('run_id') }
      @receipts = [receipt_source(@inputs.fetch('assessment')), *@inputs.fetch('receipts').map { |ref| receipt_source(ref) }]
      if @inputs['verify_classpaths']
        @classpath = AssessmentSelectedClasspathReplay.new(@parent_source, @directory, @parent, @row, @raw,
          registry: @registry, max_age: @max_age)
      end
      @advisories_from = @inputs['advisories_from']
      if @inputs['verify_embedded'] && !@advisories_from
        @embedded = AssessmentSelectedEmbeddedReplay.new(@parent_source, @directory, @parent, @row, registry: @registry, max_age: @max_age)
      end
      @advisory_max_age = policy.fetch('advisory_max_age_hours') * 3600 if @advisories_from
      @binding = { 'run_id' => id, 'parent_packet_sha256' => @parent_seal, 'parent_budget_sha256' => @parent_ledger.fetch('sha256'),
        'patch_sha256' => @row.fetch('patch_sha256'), 'native_run_id' => @native, 'policy_sha256' => @policy,
        'source_sha256' => Maintenance.digest(@source.files), 'inputs_sha256' => Maintenance.digest(@inputs),
        'archive_targets_sha256' => Maintenance.digest(@targets) }
      @binding['runtime_targets_sha256'] = Maintenance.digest(@classpath.targets) if @classpath
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Selected archive replay inputs are missing or malformed'
    end

    def run(resume:, verify: false)
      packet = File.join(@output, 'report.json')
      if resume || verify
        prior, = AssessmentPacket.read(@source.root, packet)
        expected = verify ? 'assessment_packet_recorded' : 'selected_archive_replay_started'
        require_match!(prior['operation_state'] == expected && prior['selection'] == selection, 'Selected archive replay checkpoint changed')
      else
        require_match!(!File.exist?(packet) && !File.exist?(@input_file), 'Selected archive replay must start in a new directory')
        FileUtils.mkdir_p(@output, mode: 0o700)
        RunStore.atomic(@input_file, @inputs)
      end
      require_match!(File.realpath(@output) == @output, 'Unsafe selected archive replay directory')
      evidence = File.join(@output, 'evidence')
      budget_file = File.join(evidence, 'provider-budget.json')
      unless verify
        FileUtils.mkdir_p(evidence, mode: 0o700)
        http = AssessmentHTTP.new(evidence, max_requests: LIMITS::ASSESSMENT_REQUESTS, max_total_bytes: LIMITS::ASSESSMENT_BYTES,
          seconds: LIMITS::ASSESSMENT_SECONDS, checkpoint: budget_file, checkpoint_binding: @binding, resume: resume,
          release_max_age: @max_age, advisory_max_age: @advisory_max_age || @max_age,
          transport: (uses_provider? ? nil : ->(*) { raise Failure, 'Selected archive replay uses retained provider responses' }))
      end
      budget = ledger(budget_file)
      check_budget!(budget)
      checked_at = Time.iso8601(budget.fetch('deadline_at')) - LIMITS::ASSESSMENT_SECONDS
      require_match!(checked_at <= (verify ? @now : Time.now.utc), 'Selected archive replay start is in the future')
      require_match!(AssessmentPacket.verify(@parent_root, @parent_file, now: checked_at).values_at('state', 'packet_sha256') ==
        ['packet_verified', @parent_seal], 'Original selected archive assessment does not verify')
      yield(document(budget, {}, complete: false), http) unless verify || resume

      runtime_jobs = (@classpath&.targets || {}).transform_keys { |url| "runtime:#{url}" }
      queue_binding = uses_provider? ? Maintenance.digest(budget.slice('binding', 'deadline_at', 'request_limit', 'byte_limit')) : budget.fetch('sha256')
      queue = AssessmentFollowups::Queue.new(File.join(@output, CHECKPOINT), queue_binding, @targets.keys + runtime_jobs.keys)
      check = lambda do |job, _|
        if (target = runtime_jobs[job])
          @receipts.lazy.filter_map do |source|
            AssessmentSelectedClasspathReplay.publication(target, source, now: checked_at, max_age: @max_age)
          end.first || target.merge('state' => 'needs_evidence', 'reason' => 'no_matching_fresh_retained_runtime_receipt')
        else
          publication(@targets.fetch(job), checked_at)
        end
      end
      results = queue.run(verify: verify, &check)
      queue.run(verify: true, &check) if resume
      @source.verify!
      archives = results.slice(*@targets.keys)
      runtime = results.slice(*runtime_jobs.keys).values.to_h { |receipt| [receipt.fetch('url'), receipt] }
      embedded = retained_embedded(checked_at) if @advisories_from
      advisory_plan = {}
      classpaths = @classpath&.verify(runtime, now: checked_at) do |phase, inputs, libraries, compile, runtime_proof, plugins|
        next unless embedded

        advisory_plan[phase] = AssessmentSelectedOwnerAdvisories.phase_plan(inputs, libraries, compile, runtime_proof, plugins,
          @phases.fetch(phase).fetch('bootstrap_components'), embedded.fetch(phase), @raw.fetch(phase))
      end
      ready = classpaths&.values&.all? { |phase| phase.dig('after', 'state') == 'complete' } &&
        archives.values.all? { |receipt| receipt['retained_from_packet_sha256'] }
      if @embedded && ready
        client = if http
                   AssessmentSelectedEmbeddedReplay::LiveHTTP.new(http)
                 else
                   AssessmentSelectedEmbeddedReplay::RecordedHTTP.new(@output, budget, @now, @max_age)
                 end
        embedded = @embedded.verify(client, @receipts, now: checked_at)
      end
      if @advisories_from
        require_match!(ready, 'Advisory regeneration requires complete archive and classpath coverage')
        advisories = AssessmentSelectedOwnerAdvisories.collect(@output, advisory_plan, @parent, @directory, @raw, budget,
          as_of: checked_at, max_age: @advisory_max_age, http: http)
      end
      updated = ledger(budget_file)
      check_budget!(updated)
      require_match!((uses_provider? && !verify || updated == budget) && updated['deadline_at'] == budget['deadline_at'] &&
        ledger(File.join(@directory, 'evidence', 'provider-budget.json')) == @parent_ledger,
        'Selected archive ledger changed during replay')
      report = document(updated, archives, complete: true, classpaths: classpaths, runtime: runtime, embedded: embedded, advisories: advisories)
      if verify
        require_match!(prior.except(*PROVIDER_FIELDS) == report &&
          prior.values_at('provider_evidence', 'provider_requests', 'provider_charged_bytes', 'provider_failures') ==
            updated.values_at('receipts', 'requests', 'charged_bytes', 'failures') &&
          prior.fetch('completion') == AssessmentCompletion.build(prior, components: AssessmentCompletion::COMPONENTS,
            schema: prior.dig('completion', 'schema')),
          'Selected archive decision packet changed')
        prior
      else
        yield(report, http)
        report
      end
    end

    def receipt_sources
      @receipts
    end

    def embedded_receipt_source
      receipt_source(@advisories_from)
    end

    private

    def app_inputs(source)
      source.files.reject { |file, _| file.start_with?('scripts/maintenance/', 'docs/maintenance/') }
    end

    def selection
      { 'mode' => MODE, 'input' => { 'file' => INPUT, 'sha256' => Maintenance.file_sha(@input_file) } }
    end

    def locate_inputs(manifest)
      data = read(File.realpath(File.expand_path(manifest, @source.root)), 64 * 1024)
      options = %w[verify_classpaths verify_embedded]
      require_match!(data.except(*options, 'advisories_from').keys.sort == %w[assessment receipts] && data['receipts'].is_a?(Array) &&
        data['receipts'].size <= 4 && data.values_at(*options).all? { |value| [nil, true, false].include?(value) } &&
        (!data['verify_embedded'] || data['verify_classpaths']) &&
        (!data.key?('advisories_from') || data['verify_classpaths'] && data['advisories_from'].is_a?(String)),
        'Expected one assessment, up to four receipt packets and classpath verification before embedded or advisory verification')
      reference = lambda do |path|
        file = File.expand_path(path, @source.root)
        require_match!(file == File.realpath(file) && File.basename(file) == 'report.json', 'Unsafe receipt packet path')
        { 'file' => file, 'sha256' => Maintenance.file_sha(file) }
      end
      located = { 'assessment' => reference.call(data.fetch('assessment')), 'receipts' => data.fetch('receipts').map { |path| reference.call(path) } }
        .merge(data.slice(*options))
      located['advisories_from'] = reference.call(data.fetch('advisories_from')) if data.key?('advisories_from')
      located['selected_security_projection'] = 2 if located['advisories_from']
      located
    end

    def retained_embedded(checked_at)
      file = checked(@advisories_from)
      owner = File.expand_path('../../../..', file)
      report, _, seal = AssessmentPacket.read(owner, file)
      keys = %w[parent_packet_sha256 policy_sha256 native_run_id patch_sha256]
      phases = report.dig('selected_embedded_replay', 'phases')
      require_match!(report.dig('selection', 'mode') == MODE && report['operation_state'] == 'assessment_packet_recorded' &&
        !report.key?('selected_owner_advisories') && report.fetch('binding').slice(*keys) == @binding.slice(*keys) &&
        phases&.keys == PHASES && AssessmentPacket.verify(owner, file, now: checked_at).values_at('state', 'packet_sha256') == ['packet_verified', seal],
        'Expected sealed embedded ownership for this exact assessment pair')
      phases
    end

    def checked(reference)
      file = reference.fetch('file')
      require_match!(file == File.realpath(file) && File.basename(file) == 'report.json', 'Unsafe retained receipt packet path')
      AssessmentPacket.reference!(file, reference.fetch('sha256'))
      file
    end

    def receipt_source(reference)
      file = checked(reference)
      report = read(file, 32 * 1024 * 1024)
      directory = File.dirname(file)
      require_match!(report['packet_sha256'] == Maintenance.digest(report.except('packet_sha256')) &&
        report.values_at('kind', 'operation_state', *AUTHORIZATION.keys) == ['local_release_assessment', 'assessment_packet_recorded', *AUTHORIZATION.values],
        'Retained receipt packet seal changed')
      if report.key?('provider_evidence')
        evidence = File.join(directory, 'evidence')
        budget = ledger(File.join(evidence, 'provider-budget.json'))
        require_match!((report['policy_sha256'] || report.dig('binding', 'policy_sha256')) == @policy &&
          report['provider_evidence'] == budget['receipts'] &&
          report.values_at('provider_requests', 'provider_charged_bytes') == budget.values_at('requests', 'charged_bytes'),
          'Retained provider receipts differ from the assessment ledger')
        ranges = report.fetch('assessments').filter_map { |row| row.dig('stages', 'security', 'prioritized_gradle_compiler', 'range_proof_sha256') }
      else
        # Older exact-pair supplements seal their ledger beside the report.
        evidence = directory
        budget = ledger(File.join(evidence, 'provider-budget.json'))
        limits = budget.slice('requests', 'request_limit', 'charged_bytes', 'byte_limit', 'deadline_at')
        require_match!(report.dig('binding', 'policy_sha256') == @policy && report['binding'] == budget['binding'] &&
          report.values_at('provider_ledger_sha256', 'provider_budget') == [budget.fetch('sha256'), limits],
          'Retained supplemental receipts differ from their sealed ledger')
        ranges = report.fetch('archives').values.filter_map { |row| row['range_proof_sha256'] }
      end
      rows = budget.fetch('receipts')
      require_match!(budget.values_at('request_limit', 'byte_limit') == [LIMITS::ASSESSMENT_REQUESTS, LIMITS::ASSESSMENT_BYTES] &&
        budget.fetch('requests').between?(rows.size, LIMITS::ASSESSMENT_REQUESTS) &&
        budget.fetch('charged_bytes').between?(0, LIMITS::ASSESSMENT_BYTES), 'Retained archive ledger exceeds its limits')
      { 'seal' => report.fetch('packet_sha256'), 'directory' => evidence, 'receipts' => rows.group_by { |row| row.fetch('url') },
        'ranges' => ranges }
    end

    def phase_inputs(phase)
      provenance_file = "native/#{@native}/steps/#{phase}-toolchain-mobile/assessment-provenance.json"
      provenance = AssessmentClasspathReplay.native_json(@directory, provenance_file, @stages.dig('evidence', 'files'))
      ownership = AssessmentOwnership.derive(provenance)
      selected = ownership.fetch('archives').select { |row| row.fetch('selection_observed') }
      version = @parent.dig('inventory', 'baseline', 'toolchain')
      refs = AssessmentBootstrapOwnership.references(@parent_source, version)
      members = AssessmentBootstrapOwnership.bind(ownership, refs)
      input = { 'bootstrap_archives' => members.map { |member| member.fetch('identity') },
        'selected_archive_inventory' => selected }
      raw = @raw.fetch(phase)
      prior = AssessmentSecurity.selected_archive_ownership(input, *raw.values_at('compiler_library_ownership', 'byte_references'))
      require_match!(prior == raw.fetch('selected_archive_ownership') &&
        prior == @stages.dig('security', 'advisories', phase, 'selected_archive_ownership'), 'Sealed archive selection changed')
      targets = prior.fetch('unverified_paths').to_h do |path|
        matches = selected.select { |row| row['path'] == path }
        require_match!(matches.one?, 'Missing archive path is ambiguous')
        selected_row = matches.first
        lead = AssessmentCompilerLibraries.lead("{#{selected_row.fetch('scope')}}/#{path}", @registry)
        component = lead.fetch('component')
        require_match!(lead.values_at('extension', 'classifier', 'member') == ['jar', nil, nil] &&
          selected_row.fetch('components').all? { |owner| owner == component.merge('kind' => 'maven') }, 'Archive publication differs from its selected owner')
        [path, lead.slice('url', 'component').merge('identity' => selected_row.fetch('identity'), 'build_selected' => true)]
      end
      { 'input' => input, 'prior' => prior, 'targets' => targets,
        'bootstrap_components' => members.map { |member| member.fetch('component') }.uniq }
    end

    def publication(target, checked_at)
      url, identity = target.values_at('url', 'identity')
      @receipts.each do |source|
        if target['component'] == RANGE::GRADLE_COMPILER && source.fetch('ranges').any?
          ranges = RANGE.new(@source.root, policy_sha256: @policy, max_age_seconds: @max_age)
          proof = ranges.verify_packet_proof(source.fetch('directory'), identity: identity, now: checked_at)
          if proof['url'] == url && source.fetch('ranges').include?(proof['range_proof_sha256'])
            return target.merge(proof).merge('retained_from_packet_sha256' => source.fetch('seal'))
          end
        end
        [url + '.sha256', url].each do |route|
          rows = source.fetch('receipts').fetch(route, [])
          next unless rows.one?

          receipt = rows.first
          next unless receipt.values_at('transport', 'transport_sha256', 'request_sha256', 'request_accept') ==
            ['https', Maintenance.file_sha('/usr/bin/curl'), Maintenance.digest(nil), '*/*'] && !receipt['redirect'] &&
            (checked_at - Time.iso8601(receipt.fetch('retrieved_at'))).between?(0, @max_age)

          checksum = route != url
          limit = checksum ? AssessmentCompilerLibraries::MAX_CHECKSUM : AssessmentHTTP::MAX_BYTES
          body = AssessmentClasspathReplay::RetainedBodies.new(source.fetch('directory'), []).body(receipt, limit)
          hash = checksum ? AssessmentCompilerLibraries.checksum(body, url) : Digest::SHA256.hexdigest(body)
          next unless hash == identity['sha256'] && (checksum || body.bytesize == identity['bytes'])

          return target.merge('url' => route, 'state' => checksum ? 'published_checksum_matches' : 'published_artifact_bytes_match',
            'reference_sha256' => hash, 'receipt_sha256' => Maintenance.digest(receipt), 'retrieved_at' => receipt.fetch('retrieved_at'),
            'retained_from_packet_sha256' => source.fetch('seal'))
        end
      rescue Failure, ArgumentError, SystemCallError
        next
      end
      target.merge('state' => 'needs_evidence', 'reason' => 'no_matching_fresh_retained_archive_receipt')
    end

    def document(budget, results, complete:, classpaths: nil, runtime: {}, embedded: nil, advisories: nil)
      refs = results.values
      archives = @phases.to_h do |phase, check|
        raw = @raw.fetch(phase)
        previous = raw.fetch('byte_references')
        verified = AssessmentSecurity.selected_archive_ownership(check.fetch('input'), raw.fetch('compiler_library_ownership'),
          previous.merge('references' => previous.fetch('references') + refs))
        [phase, { 'before' => check.fetch('prior'), 'after' => verified }]
      end
      security = Marshal.load(Marshal.dump(@stages.fetch('security')))
      archives.each { |phase, row| security.dig('advisories', phase)['selected_archive_ownership'] = row.fetch('after') }
      stages = @stages.transform_values { |stage| stage.slice('state') }
      stages['qualification'] = @stages.fetch('qualification').slice('state', 'run_id', 'baseline', 'candidate')
      stages['security'] = security
      record_classpaths(security, classpaths) if classpaths
      record_embedded(security, embedded) if embedded
      record_advisories(security, advisories) if advisories
      if advisories && [1, 2].include?(@inputs['selected_security_projection'])
        security['earlier_provider_gaps'] = AssessmentSelectedOwnerAdvisories.reconcile_provider_diagnostics(security, @raw)
      end
      if advisories && @inputs['selected_security_projection'] == 2
        patch = AssessmentPacket.candidate_patch!(@parent_source, @directory, @row)
        input = @row.merge('stages' => stages)
        review = AssessmentExposure.review(@parent_source, @directory, input, patch, files: @stages.dig('evidence', 'files'), retained: true)
        security['exposure_review'] = review if review
      end
      reasons = Array(security['gaps'])
      reasons |= ['security_decision_required'] if @inputs['selected_security_projection'] != 2 || AssessmentExposure.blocking?(security)
      reasons |= ['selected_archive_receipts_missing_or_stale'] unless archives.values.all? { |phase| phase.dig('after', 'state') == 'complete' }
      decision = AssessmentFollowups.recommendation(@row.fetch('decision'), reasons)
      if complete && @inputs['selected_security_projection'] == 2 && security['state'] == 'complete' && reasons.empty?
        decision = decision.merge('recommendation' => 'propose', 'reason' => 'no_increase_in_measured_exposure')
      else
        decision = decision.merge('recommendation' => 'defer', 'reason' => 'retained_security_decision')
      end
      row = @row.slice('component', 'baseline', 'release', 'patch_sha256', 'assessment_started').merge(
        'stages' => stages, 'decision' => decision, 'assessment_followups' => decision)
      report = { 'schema' => 1, 'kind' => 'local_release_assessment', 'run_id' => @id, 'state' => complete ? 'incomplete' : 'running',
        'operation_state' => complete ? 'assessment_packet_recorded' : 'selected_archive_replay_started',
        'selection' => selection, 'bounds' => BOUNDS, 'catalogs' => @parent.fetch('catalogs'), 'assessments' => [row],
        'created_at' => (Time.iso8601(budget.fetch('deadline_at')) - LIMITS::ASSESSMENT_SECONDS).iso8601(6),
        'binding' => @binding, 'provider_budget' => budget.slice('requests', 'request_limit', 'charged_bytes', 'byte_limit', 'deadline_at'),
        'selected_archive_replay' => { 'phases' => archives, 'receipts' => results }, 'gaps' => reasons,
        'assessment_prerequisite_complete' => false }.merge(AUTHORIZATION)
      report['selected_classpath_replay'] = { 'phases' => classpaths, 'receipts' => runtime } if classpaths
      report['selected_embedded_replay'] = { 'phases' => embedded } if embedded
      report['selected_owner_advisories'] = advisories.except('advisories') if advisories
      report
    end

    def record_classpaths(security, phases)
      resolved = []
      phases.each do |phase, proof|
        advisory = security.fetch('advisories').fetch(phase)
        advisory['compiler_classpath_closure'] = proof.fetch('after')
        libraries = advisory.fetch('compiler_library_ownership')
        runtime = proof.fetch('runtime')
        libraries[AssessmentSwiftExporterRuntime::PROOF] = runtime.slice('state', 'matched_bindings', 'selected_bindings', 'launch_count',
          'fingerprinted_maven_inputs', 'runtime_publisher_matches', 'runtime_publications', 'local_jar', 'gaps', 'reason')
          .merge('sha256' => Maintenance.digest(runtime))
        if proof.dig('after', 'state') == 'complete'
          closed = AssessmentSelectedClasspathReplay::COMPILER_GAPS
          libraries['gaps'] -= closed
          libraries['selected_classpath_proven'] = libraries.fetch('gaps').empty?
          advisory['reasons'] -= closed
          resolved.concat(closed)
        end
        advisory['reasons'] |= ['verified_compiler_library_query_missing'] unless proof.fetch('runtime_owner_queries_missing').empty?
        original = security.fetch('provenance').fetch(phase)
        checked = AssessmentQualification.phase_provenance(original, libraries, receipt: advisory)
        security.fetch('provenance')[phase] = checked
        resolved.concat(original.fetch('gaps') - checked.fetch('gaps'))
      end
      remaining = security.fetch('advisories').values.flat_map { |phase| phase.fetch('reasons') } |
        security.fetch('provenance').values.flat_map { |phase| phase.fetch('gaps') }
      security['gaps'] = ((security.fetch('gaps') - resolved) | remaining).sort
    end

    def record_embedded(security, phases)
      resolved = []
      phases.each do |phase, proof|
        advisory = security.fetch('advisories').fetch(phase)
        comparison = proof.fetch('comparison')
        advisory['embedded_class_attribution'] = comparison.slice('state', 'selected', 'verified', 'gaps')
        advisory['reasons'] |= comparison.fetch('gaps')
        advisory['reasons'] |= ['verified_embedded_publisher_query_missing'] unless proof.fetch('queries_missing').empty?
        original = security.fetch('provenance').fetch(phase)
        checked = AssessmentQualification.phase_provenance(original, advisory.fetch('compiler_library_ownership'), receipt: advisory)
        security.fetch('provenance')[phase] = checked
        resolved.concat(original.fetch('gaps') - checked.fetch('gaps'))
      end
      remaining = security.fetch('advisories').values.flat_map { |phase| phase.fetch('reasons') } |
        security.fetch('provenance').values.flat_map { |phase| phase.fetch('gaps') }
      security['gaps'] = ((security.fetch('gaps') - resolved) | remaining).sort
    end

    def record_advisories(security, result)
      current = result.fetch('advisories')
      current.each do |phase, receipt|
        display = security.fetch('advisories').fetch(phase)
        display.merge!(receipt.slice('findings', 'queries_sha256', 'advisory_state'))
        display['query_count'] = receipt.fetch('queries').size
        display['reasons'] -= %w[verified_compiler_library_query_missing verified_embedded_publisher_query_missing]
      end
      security['gaps'] -= %w[verified_compiler_library_query_missing verified_embedded_publisher_query_missing]
      security['finding_delta'] = result.fetch('finding_delta')
      security['advisory_query_comparison'] = result.fetch('query_comparison')
      blocking = current.dig('candidate', 'findings').select { |finding| (@blocking_severities + ['unknown']).include?(finding['severity']) }
      if security.fetch('blocking_findings') != blocking
        security.delete('exclusion_review')
        security['gaps'] |= ['security_exclusion_review_required']
      end
      security['blocking_findings'] = blocking
    end

    def ledger(path)
      value = read(path, 8 * 1024 * 1024)
      require_match!(value['sha256'] == Maintenance.digest(value.except('sha256')), 'Selected archive provider ledger changed')
      value
    end

    def check_budget!(budget)
      receipts, requests, bytes, failures = budget.values_at('receipts', 'requests', 'charged_bytes', 'failures')
      require_match!(budget.values_at('binding', 'request_limit', 'byte_limit') == [@binding, LIMITS::ASSESSMENT_REQUESTS, LIMITS::ASSESSMENT_BYTES] &&
        requests.between?(receipts.size, LIMITS::ASSESSMENT_REQUESTS) && bytes.between?(0, LIMITS::ASSESSMENT_BYTES) &&
        (uses_provider? || [receipts, requests, bytes, failures] == [[], 0, 0, []]), 'Selected archive replay budget changed')
      if @advisories_from
        require_match!((receipts + failures).all? { |row| row.fetch('url').start_with?(AdvisoryReview::API) },
          'Selected advisory ledger contains an unrelated provider request')
      end
    end

    def uses_provider?
      @embedded || @advisories_from
    end

    def read(path, limit, sha: nil)
      digest = sha || Maintenance.file_sha(path)
      AssessmentBootstrapOwnership.read_json(path, limit, digest)
    end

    def require_match!(condition, error)
      raise Failure, error unless condition
    end
  end
end
