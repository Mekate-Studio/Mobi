# frozen_string_literal: true

require_relative 'assessment_metro_owner_advisories'
require_relative 'assessment_metro_service_replay'
require_relative 'assessment_metro_jvm_origin'
require_relative 'assessment_metro_ios_jvm_origin'
require_relative 'assessment_metro_protobuf_replay'
require_relative 'assessment_metro_build_selection'
require_relative 'assessment_metro_factory_return'
require_relative 'assessment_metro_delegated_gradle'
require_relative 'assessment_metro_bouncy_castle'
require_relative 'assessment_metro_netty'
require_relative 'assessment_metro_maven_https'
require_relative 'assessment_completion'

module Maintenance
  # Historical qualification stays tied to the exact app inputs and candidate
  # patch. This assessment gives current advisory retries their own bounded,
  # durable ledger while reusing independently verified native evidence.
  class AssessmentMetroIntegrated
    MODE = 'retained_metro_security_pair'
    INPUT = 'metro-ownership-input.json'
    NATIVE_PHASE = 'native_qualification_verified'
    REFRESH = AssessmentMetroSecurityRefresh
    INPUTS = %w[metro_report toolchain_attribution kotlin_report refresh_report classpath_checkpoint embedded_checkpoint].freeze
    PROVIDER_FIELDS = %w[provider_evidence provider_requests provider_charged_bytes provider_failures completion packet_sha256].freeze
    AUTHORIZATION = { 'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }.freeze

    def initialize(source, directory, run_id, manifest: nil, interrupted: nil)
      @source, @directory, @run_id, @interrupted = source, directory, run_id, interrupted
      @evidence = File.join(directory, 'evidence')
      @ledger_path = File.join(@evidence, REFRESH::LEDGER)
      @policy_sha = Maintenance.file_sha(File.join(source.root, 'maintenance-policy.json'))
      @policy = read_json(File.join(source.root, 'maintenance-policy.json'))
      input_path = File.join(directory, INPUT)
      if interrupted
        reference = interrupted.fetch('selection').fetch('input')
        raise Failure, 'Unexpected Metro ownership manifest path' unless reference['file'] == INPUT

        AssessmentPacket.reference!(input_path, reference.fetch('sha256'))
        @input = read_json(input_path)
      else
        raise Failure, 'Metro ownership assessment requires a new report directory' if File.exist?(directory)

        config = read_json(File.expand_path(manifest, source.root))
        unless config.is_a?(Hash) && config.except('recheck_query', 'service_provider_replay', 'jvm_class_origin_replay', 'ios_jvm_class_origin_replay',
                 'protobuf_replay', 'build_selection_replay', 'factory_return_replay', 'delegated_gradle_replay',
                 'bouncy_castle_replay', 'netty_replay', 'maven_https_replay').keys.sort == INPUTS.sort &&
               (!config.key?('recheck_query') || config['recheck_query'].is_a?(Hash)) &&
               (!config.key?('service_provider_replay') || config['service_provider_replay'] == true) &&
               (!config.key?('jvm_class_origin_replay') || config.values_at('service_provider_replay', 'jvm_class_origin_replay') == [true, true]) &&
               (!config.key?('ios_jvm_class_origin_replay') || config['service_provider_replay'] == true && !config['jvm_class_origin_replay']) &&
               (!config.key?('protobuf_replay') || config['protobuf_replay'] == true && config.key?('ios_jvm_class_origin_replay')) &&
               (!config.key?('build_selection_replay') || config['service_provider_replay'] == true &&
                 config.values_at('jvm_class_origin_replay', 'ios_jvm_class_origin_replay', 'protobuf_replay').all?(&:nil?)) &&
               (!config.key?('factory_return_replay') || config.key?('build_selection_replay')) &&
               (!config.key?('delegated_gradle_replay') || config['service_provider_replay'] == true &&
                 config.values_at('jvm_class_origin_replay', 'ios_jvm_class_origin_replay', 'protobuf_replay', 'build_selection_replay', 'factory_return_replay').all?(&:nil?)) &&
               (!config.key?('bouncy_castle_replay') || config['bouncy_castle_replay'] == true && config.key?('delegated_gradle_replay')) &&
               (!config.key?('netty_replay') || config['netty_replay'] == true && config.key?('delegated_gradle_replay') && !config.key?('bouncy_castle_replay')) &&
               (!config.key?('maven_https_replay') || config['maven_https_replay'].is_a?(String) && config['service_provider_replay'] == true &&
                 config.values_at('jvm_class_origin_replay', 'ios_jvm_class_origin_replay', 'protobuf_replay', 'build_selection_replay',
                   'factory_return_replay', 'delegated_gradle_replay', 'bouncy_castle_replay', 'netty_replay').all?(&:nil?))
          raise Failure, 'Metro ownership manifest must name the six retained inputs and use supported replay options'
        end
        inputs = INPUTS.to_h do |name|
          path = File.expand_path(config.fetch(name), source.root)
          raise Failure, 'Unsafe retained Metro evidence path' unless File.realpath(path) == path && File.file?(path)

          [name, { 'file' => path, 'sha256' => Maintenance.file_sha(path) }]
        end
        @input = { 'inputs' => inputs, 'recheck_query' => config['recheck_query'] }
        @input['service_provider_replay'] = true if config['service_provider_replay']
        @input['protobuf_replay'] = true if config['protobuf_replay']
        @input['bouncy_castle_replay'] = true if config['bouncy_castle_replay']
        @input['netty_replay'] = true if config['netty_replay']
        if (relative = config['maven_https_replay'])
          path = File.expand_path(relative, source.root)
          raise Failure, 'Unsafe retained Netty evidence path' unless File.realpath(path) == path && File.file?(path)

          @input['maven_https_replay'] = { 'file' => path, 'sha256' => Maintenance.file_sha(path) }
        end
        if config.key?('build_selection_replay')
          selection = config.fetch('build_selection_replay')
          unless selection.is_a?(Hash) && selection.keys.sort == %w[gradle_distribution prior_report] && selection.values.all? { |path| path.is_a?(String) }
            raise Failure, 'Metro build selection requires the retained protobuf report and pinned Gradle distribution'
          end
          @input['build_selection_replay'] = selection.transform_values do |value|
            path = File.expand_path(value, source.root)
            raise Failure, 'Unsafe Metro build-selection evidence path' unless File.realpath(path) == path && File.file?(path)

            { 'file' => path, 'sha256' => Maintenance.file_sha(path) }
          end
        end
        if config.key?('factory_return_replay')
          replay = config.fetch('factory_return_replay')
          unless replay.is_a?(Hash) && replay.keys.sort == %w[android_seeds distribution maven_seed resource_jar sdk] &&
                 replay.values.all? { |path| path.is_a?(String) }
            raise Failure, 'Metro factory replay requires the retained compiler and Android input seeds'
          end
          @input['factory_return_replay'] = replay.transform_values { |path| File.realpath(File.expand_path(path, source.root)) }
          @input['factory_return_replay']['android_seeds_sha256'] = Maintenance.file_sha(@input.dig('factory_return_replay', 'android_seeds'))
        end
        if config.key?('delegated_gradle_replay')
          replay = config.fetch('delegated_gradle_replay')
          unless replay.is_a?(Hash) && replay.keys.sort == AssessmentMetroDelegatedGradle::INPUTS.sort &&
                 replay.values.all? { |path| path.is_a?(String) }
            raise Failure, 'Metro delegated Gradle replay requires the retained packet, cache, distributions and SDK'
          end
          @input['delegated_gradle_replay'] = replay.to_h do |name, value|
            path = File.expand_path(value, source.root)
            unless File.realpath(path) == path && (name == 'android_sdk' ? File.directory?(path) : File.file?(path))
              raise Failure, 'Unsafe Metro delegated Gradle evidence path'
            end
            reference = { 'file' => path }
            reference['sha256'] = Maintenance.file_sha(path) unless name == 'android_sdk'
            [name, reference]
          end
        end
        if config['jvm_class_origin_replay']
          sdk = ENV['ANDROID_HOME'] || ENV['ANDROID_SDK_ROOT'] || File.join(Dir.home, 'Library/Android/sdk')
          @input['jvm_class_origin_sdk'] = File.realpath(sdk)
        end
        if config.key?('ios_jvm_class_origin_replay')
          native = config.fetch('ios_jvm_class_origin_replay')
          unless native.is_a?(Hash) && (native.keys - %w[distribution maven_seed]).empty? && native['distribution'].is_a?(String)
            raise Failure, 'Metro iOS replay requires the retained Kotlin Native distribution and an optional Maven seed directory'
          end
          @input['ios_jvm_class_origin_replay'] = native.transform_values { |path| File.realpath(File.expand_path(path, source.root)) }
        end
      end

      paths = INPUTS.map do |name|
        reference = @input.fetch('inputs').fetch(name)
        path = reference.fetch('file')
        AssessmentPacket.reference!(path, reference.fetch('sha256'))
        path
      end
      @owner = AssessmentMetroOwnerAdvisories.new(source.root, *paths)
      metro = paths.first
      original_source = Source.new(File.expand_path('../../../..', metro))
      original, _, seal = AssessmentPacket.read(original_source.root, metro)
      unless original_source.git_identity == source.git_identity && app_inputs(original_source) == app_inputs(source) &&
             original['policy_sha256'] == @policy_sha && @owner.binding.fetch('parent_packet_sha256') == seal
        raise Failure, 'Retained Metro qualification does not match these app inputs or policy'
      end

      @row = AssessmentToolchainBootstrapReplay.metro_pair!(original)
      @patch = AssessmentPacket.candidate_patch!(source, File.dirname(metro), @row)
      if @input['service_provider_replay']
        @service_replay = AssessmentMetroServiceReplay.new(original, @row, File.dirname(metro), source)
      end
      if (sdk = @input['jvm_class_origin_sdk'])
        @jvm_origin = AssessmentMetroJvmOrigin.new(source, @directory, original, @row, File.dirname(metro), paths.fetch(2), sdk)
      elsif (native = @input['ios_jvm_class_origin_replay'])
        replay = @input['protobuf_replay'] ? AssessmentMetroProtobufReplay : AssessmentMetroIosJvmOrigin
        @jvm_origin = replay.new(source, @directory, original, @row, File.dirname(metro), paths.fetch(2), native)
      end
      @native = { 'method' => 'retained_paired_checks', 'report' => metro, 'packet_sha256' => seal,
        'run_id' => @owner.binding.fetch('native_run_id'), 'patch_sha256' => @row.fetch('patch_sha256') }
      if (https = @input['maven_https_replay'])
        @maven_https = AssessmentMetroMavenHttps.new(source, @directory, original, @row, @native, https, @input.fetch('inputs'))
      end
      if (delegated = @input['delegated_gradle_replay'])
        rehearsal = if @input['netty_replay']
                      AssessmentMetroNetty
                    elsif @input['bouncy_castle_replay']
                      AssessmentMetroBouncyCastle
                    else
                      AssessmentMetroDelegatedGradle
                    end
        @delegated_gradle = rehearsal.new(source, @directory, original, @row, @native, @patch,
          delegated, @input.fetch('inputs'))
      end
      if (build_selection = @input['build_selection_replay'])
        @build_selection = AssessmentMetroBuildSelection.new(source, original, @row, File.dirname(metro), @native,
          build_selection, @input.fetch('inputs'))
      end
      if (returns = @input['factory_return_replay'])
        seed_path = returns.fetch('android_seeds')
        AssessmentPacket.reference!(seed_path, returns.fetch('android_seeds_sha256'))
        seeds = JSON.parse(AssessmentPublicationQueue.read_range_file(seed_path, AssessmentClasspaths::MAX_TEXT))
        unless seeds.is_a?(Hash) && seeds.size <= 1024 && seeds.all? { |sha, path| AssessmentPacket::SHA.match?(sha) && Pathname.new(path).absolute? }
          raise Failure, 'Metro factory replay seed index is malformed'
        end
        @android_returns = AssessmentMetroAndroidFactoryReturns.new(source, @directory, original, @row, File.dirname(metro), paths.fetch(2),
          returns.fetch('sdk'), seeds, returns.fetch('resource_jar'))
        @ios_returns = AssessmentMetroIosFactoryReturns.new(source, @directory, original, @row, File.dirname(metro), paths.fetch(2), returns)
      end
      if interrupted
        raise Failure, 'Metro ownership patch checkpoint changed' unless AssessmentPacket.candidate_patch!(source, directory, @row) == @patch
      else
        FileUtils.mkdir_p(@evidence)
        RunStore.atomic(input_path, @input)
        RunStore.atomic(File.join(directory, @row.fetch('patch_file', 'candidate-patch.json')), @patch)
      end
      @selection = { 'mode' => MODE, 'component' => 'metro', 'version' => @row.dig('release', 'version'),
        'input' => { 'file' => INPUT, 'sha256' => Maintenance.file_sha(input_path) } }
      @ledger_binding = { 'run_id' => @run_id, 'selection' => @selection, 'native_qualification' => @native,
        'policy_sha256' => @policy_sha, 'source_sha256' => Maintenance.digest(@source.files), 'git' => @source.git_identity }
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Metro ownership assessment evidence is missing or malformed'
    end

    def app_inputs(source)
      source.files.reject { |path, _| path.start_with?('scripts/maintenance/', 'docs/maintenance/') }
    end

    def read_json(path)
      JSON.parse(DependencyPatch.input(path))
    end

    def pending(created_at, deadline_at, provider_error: nil, service_phases: {})
      row = @row.merge('stages' => @row.fetch('stages').merge('security' => { 'state' => 'incomplete', 'gaps' => Array(provider_error) }))
      if @service_replay
        row.fetch('stages')['impact'] = @row.dig('stages', 'impact').merge('compiler_service_replay' => @service_replay.result(service_phases))
      end
      update_decision(row)
      @ledger_binding.merge(AUTHORIZATION).merge('schema' => 1, 'kind' => 'local_release_assessment', 'source' => @source.public_identity,
        'created_at' => created_at, 'provider_deadline_at' => deadline_at, 'state' => provider_error ? 'incomplete' : 'running',
        'operation_state' => provider_error ? 'assessment_paused_for_provider' : 'assessment_running',
        'resume_phase' => service_phases.empty? ? NATIVE_PHASE : "metro_service_#{service_phases.keys.last}_verified",
        'assessment_prerequisite_complete' => false, 'catalogs' => {}, 'assessments' => [row],
        'gaps' => Array(provider_error),
        'bounds' => { 'seconds' => REFRESH::SECONDS, 'official_evidence_api_requests' => REFRESH::REQUESTS,
          'official_response_bytes' => REFRESH::BYTES, 'qualified_candidates' => 1 })
    end

    def run
      service_phases = saved_service_phases(@interrupted)
      deadline_at = @interrupted.fetch('provider_deadline_at') if @interrupted
      if @interrupted
        initial = pending(@interrupted.fetch('created_at'), deadline_at, provider_error: @interrupted.fetch('gaps').first, service_phases: service_phases)
        unless @interrupted.except(*PROVIDER_FIELDS) == initial
          raise Failure, 'Metro ownership assessment requires a matching native checkpoint'
        end

        require_budget_continuation!(checked_ledger)
      end
      provider = AssessmentHTTP.new(@evidence, max_requests: REFRESH::REQUESTS, max_total_bytes: REFRESH::BYTES,
        seconds: REFRESH::SECONDS, checkpoint: @ledger_path, checkpoint_binding: @ledger_binding,
        advisory_max_age: @policy.fetch('advisory_max_age_hours') * 3600, resume: !!@interrupted, observed_maven: @maven_https)
      created_at = @interrupted ? @interrupted.fetch('created_at') : Time.now.utc.iso8601(6)
      deadline_at ||= provider.deadline_at.iso8601(6)
      checkpoint = pending(created_at, deadline_at, service_phases: service_phases)
      yield checkpoint, provider
      service_phases = replay_service(service_phases, provider: provider) do |phases|
        service_phases = phases
        yield pending(created_at, deadline_at, service_phases: phases), provider
      end
      as_of = Time.now.utc
      result, ownership = collect_security(as_of) { provider }
      finished = Time.now.utc
      ledger = checked_ledger
      final = finish(created_at, as_of, finished, result, ownership, ledger, service_phases: service_phases)
      @source.verify!
      raise Failure, 'Metro assessment source index changed during replay' unless @source.git_identity == @ledger_binding.fetch('git')

      yield final, provider
      final
    rescue AssessmentMetroOwnerAdvisories::ProviderInterrupted => error
      raise unless provider&.remaining_seconds&.positive? && provider.requests < REFRESH::REQUESTS

      paused = pending(created_at, deadline_at, provider_error: error.message, service_phases: service_phases)
      yield paused, provider
      paused
    end

    def saved_service_phases(report)
      phases = report&.dig('assessments', 0, 'stages', 'impact', 'compiler_service_replay', 'phases') || {}
      raise Failure, 'Invalid Metro compiler service checkpoint' unless phases.is_a?(Hash)

      phases
    end

    def replay_service(saved, provider: nil)
      phases = AssessmentMetroServiceReplay::PHASES
      unless saved.is_a?(Hash) && saved.keys == phases.take(saved.size) && (@service_replay || saved.empty?)
        raise Failure, 'Invalid Metro compiler service checkpoint'
      end
      return {} unless @service_replay

      verified = {}
      phases.each do |phase|
        proof = @service_replay.phase(phase)
        if @jvm_origin
          origin = @jvm_origin.phase(phase, proof, provider: provider, verify_only: provider.nil? || saved.key?(phase))
          proof = proof.merge('direct_jvm_class_origin' => origin.except('protobuf_replay'))
          proof['protobuf_replay'] = origin.fetch('protobuf_replay') if @input['protobuf_replay']
        elsif @maven_https
          proof = proof.merge(@maven_https.prior_source_impact(phase, proof))
          proof['maven_https_replay'] = @maven_https.phase(phase, provider: provider, saved: saved.dig(phase, 'maven_https_replay'))
        elsif @delegated_gradle
          proof = proof.merge(@delegated_gradle.prior_source_impact(phase, proof))
          retained = saved.fetch(phase).fetch('delegated_gradle_replay') if saved.key?(phase)
          proof['delegated_gradle_replay'] = @delegated_gradle.phase(phase, provider: provider,
            saved: saved.key?(phase) ? retained : nil)
        elsif @build_selection
          proof = proof.merge(@build_selection.prior_source_impact(phase, proof))
          proof['build_selection_replay'] = @build_selection.phase(phase)
          if @android_returns
            proof['factory_return_replay'] = factory_returns(phase, proof, provider, saved.key?(phase))
          end
        end
        if saved.key?(phase) && proof != saved.fetch(phase)
          raise Failure, "Metro compiler service checkpoint changed for #{phase}"
        end
        verified[phase] = proof
        yield verified.dup if block_given? && !saved.key?(phase)
      end
      verified
    end

    def factory_returns(phase, service, provider, checkpointed)
      history = @service_replay.account_attempts(phase, service)
      verify_only = provider.nil? || checkpointed
      service = service.merge('factory_trace_targets' => history.fetch('factory_trace_targets'))
      android = @android_returns.phase(phase, service, provider: provider, verify_only: verify_only)
      ios = @ios_returns.phase(phase, service, provider: provider, verify_only: verify_only).dig('protobuf_replay', 'invocations')
      expected_android = history.fetch('android_attempts').flat_map { |event| event.fetch('possible_invocations') }.map { |call| call.fetch('span_id') }.uniq
      expected_ios = service.fetch('observations').map { |call| call.fetch('span_id') }
      selected_android = android.values.reject { |row| row['state'] == 'support_only' }
      unless selected_android.map { |row| row.dig('captured_invocation', 'span_id') }.sort == expected_android.sort &&
             ios.values.map { |row| row.dig('captured_invocation', 'span_id') }.sort == expected_ios.sort &&
             (selected_android + ios.values).all? { |row| row['state'] == 'verified' && row.fetch('normal_returns').any? { |event| event['from_registrar_selection'] } }
        raise Failure, 'Metro factory returns do not cover every selected historical compiler invocation'
      end
      { 'state' => 'verified', 'scope' => 'captured_android_and_ios_simulator_compiler_invocation_replay',
        'historical_attempts' => history, 'android' => android, 'ios_simulator' => ios }
    end

    def require_budget_continuation!(ledger)
      receipts = @interrupted.fetch('provider_evidence')
      failures = @interrupted.fetch('provider_failures')
      unless ledger.fetch('deadline_at') == @interrupted.fetch('provider_deadline_at') &&
             ledger.fetch('requests') >= @interrupted.fetch('provider_requests') &&
             ledger.fetch('charged_bytes') >= @interrupted.fetch('provider_charged_bytes') &&
             ledger.fetch('receipts').take(receipts.size) == receipts &&
             ledger.fetch('failures').take(failures.size) == failures
        raise Failure, 'Metro ownership provider ledger regressed after its assessment checkpoint'
      end
    end

    def collect_security(as_of, now: nil, &provider)
      phases, shared, ownership = @owner.verified_plan
      result = @owner.resolve(phases, shared, as_of, now: now, recheck: [@input['recheck_query']].compact,
        include_phase_results: true, &provider)
      [result, ownership]
    end

    def checked_ledger
      ledger = REFRESH.checked_ledger(@ledger_path, @ledger_binding)
      maven = [@jvm_origin, @ios_returns].compact.flat_map(&:allowed_urls)
      allowed = ->(url) { url.start_with?(AssessmentMetroOwnerAdvisories::API) || maven.include?(url) }
      receipts = ledger.fetch('receipts')
      observed = receipts.select { |row| row['transport'] == AssessmentMetroMavenHttps::TRANSPORT }
      unless (receipts - observed).all? { |row| allowed.call(row.fetch('url')) && row['transport'] == 'https' } &&
             observed.map { |row| row['phase'] }.uniq.size == observed.size && observed.all? { |row| @maven_https&.valid_receipt?(row) } &&
             ledger.fetch('failures').all? { |row| allowed.call(row.fetch('url')) || @maven_https&.allowed_urls&.include?(row.fetch('url')) }
        raise Failure, 'Unexpected provider evidence in Metro ownership assessment'
      end
      ledger
    end

    def finish(created_at, as_of, finished, result, ownership, ledger, service_phases: {})
      deadline = Time.iso8601(ledger.fetch('deadline_at'))
      unless Time.iso8601(created_at).between?(deadline - REFRESH::SECONDS, as_of) && as_of <= finished && finished <= deadline
        raise Failure, 'Metro ownership assessment is outside the original provider window'
      end
      final = pending(created_at, ledger.fetch('deadline_at'), service_phases: service_phases)
      final.delete('resume_phase')
      row = final.fetch('assessments').first
      if service_phases.keys == AssessmentMetroServiceReplay::PHASES
        impact = row.dig('stages', 'impact')
        gaps = impact.fetch('gaps')
        gaps -= ['protobuf_generated_owner_unproven'] if service_phases.values.all? { |service| service.dig('protobuf_replay', 'state') == 'verified' }
        if (@build_selection || @delegated_gradle || @maven_https) && service_phases.values.all? { |service| service.dig('build_selection_replay', 'state') == 'verified' }
          gaps -= %w[unsupported_source_change_format opaque_runtime_binary_change]
        end
        if (@android_returns || @delegated_gradle || @maven_https) && service_phases.values.all? { |service| service.dig('factory_return_replay', 'state') == 'verified' }
          gaps -= ['service_provider_owner_unproven']
          impact.fetch('compiler_service_replay').merge!('direct_class_definition_source_proven' => true, 'successful_factory_return_proven' => true,
            'scope' => 'selected_android_and_ios_simulator_factory_in_captured_invocation_replay')
          impact['state'] = 'complete' if gaps.empty?
        end
        impact['gaps'] = gaps
      end
      prior = @row.dig('stages', 'security')
      advisories = result.fetch('advisories')
      blocking = advisories.fetch('candidate').fetch('findings').select do |finding|
        finding['severity'] == 'unknown' || @policy.fetch('blocking_severities').include?(finding['severity'])
      end
      row.fetch('stages')['security'] = prior.slice('module_graphs', 'android_sdk_platform', 'swift_sources', 'scope',
        'retained_risk_approval_reused', 'exploitation_or_reachability').merge(
          'state' => 'complete', 'gaps' => [], 'blocking_findings' => blocking,
          'provenance' => ownership.transform_values { |phase| phase.merge('provenance_sha256' => Maintenance.digest(phase)) },
          'advisories' => advisories, 'finding_delta' => result.fetch('finding_delta'),
          'advisory_query_comparison' => result.fetch('query_comparison'), 'advisory_refresh' => result.fetch('refresh'))
      update_decision(row)
      final.merge('state' => 'incomplete', 'operation_state' => 'assessment_packet_recorded',
        'gaps' => row.fetch('decision').fetch('missing_stages').map { |stage| "metro:#{@selection.fetch('version')}:#{stage}" },
        'security_checked_at' => as_of.iso8601(6), 'completed_at' => finished.iso8601(6),
        'provider_budget' => ledger.slice('deadline_at', 'request_limit', 'byte_limit', 'requests', 'charged_bytes', 'sha256'))
    end

    def update_decision(row)
      row['decision'] = AssessmentDecision.evaluate(row.fetch('stages'), age_eligible: row.fetch('age_eligible'), source_verified: true)
      row['next_slices'] = AssessmentDecision.next_slices(row)
    end

    def self.verify(source, directory, report, now:)
      unless report['operation_state'] == 'assessment_packet_recorded' && File.basename(directory) == report['run_id']
        raise Failure, 'Metro ownership assessment is still interrupted'
      end

      replay = new(source, directory, report.fetch('run_id'), interrupted: report)
      ledger = replay.checked_ledger
      time = Time.iso8601(report.fetch('completed_at'))
      as_of = Time.iso8601(report.fetch('security_checked_at'))
      raise Failure, 'Metro ownership assessment completion is in the future' if time > now

      reader = REFRESH::Reader.new(File.join(directory, 'evidence'), ledger.fetch('receipts'))
      service_phases = replay.replay_service(replay.saved_service_phases(report))
      result, ownership = replay.collect_security(as_of, now: time) { reader }
      calculated = replay.finish(report.fetch('created_at'), as_of, time, result, ownership, ledger, service_phases: service_phases)
      %w[receipts requests charged_bytes failures].zip(PROVIDER_FIELDS).each do |key, field|
        calculated[field] = ledger.fetch(key)
      end
      calculated['completion'] = AssessmentCompletion.build(calculated, components: AssessmentCompletion::COMPONENTS,
        schema: report.dig('completion', 'schema'))
      unless report.except('packet_sha256') == calculated
        raise Failure, 'Metro ownership assessment does not match its verified native and provider evidence'
      end

      source.verify!
      raise Failure, 'Metro assessment source index changed during verification' unless source.git_identity == report.fetch('git')

      { 'schema' => 1, 'state' => 'packet_verified', 'packet_sha256' => report.fetch('packet_sha256'),
        'assessment_state' => report.fetch('state'), 'reasons' => [], 'adoption_authorized' => false, 'pr_creation_authorized' => false }
    end
  end
end
