# frozen_string_literal: true

require_relative 'assessment_classpath_replay'
require_relative 'assessment_metro_security_refresh'

module Maintenance
  # Replay the captured Metro invocations using the independent Kotlin 2.5.0
  # publisher evidence. The two Metro phases select the same compiler version.
  class AssessmentMetroClasspathReplay
    BOOTSTRAP = AssessmentToolchainBootstrapReplay
    CLASSPATHS = AssessmentClasspathReplay
    LIBRARIES = CLASSPATHS::LIBRARIES
    QUEUE = CLASSPATHS::QUEUE
    PHASES = CLASSPATHS::PHASES
    STORE = '.maintenance/metro-classpath-replays'
    PUBLISHER_PHASE = 'candidate'

    attr_reader :binding

    def initialize(root, metro_path, attribution_path, kotlin_path, refresh_path)
      @root = root
      report, @directory, row, attribution, _, binding = BOOTSTRAP.inputs(metro_path, attribution_path, now: Time.now.utc)
      @native = binding.fetch('native_run_id')
      @files = row.dig('stages', 'evidence', 'files')
      @sdk = row.dig('stages', 'security', 'android_sdk_platform')
      @version = LIBRARIES::KOTLIN_COMPILER_JARS.fetch(PUBLISHER_PHASE).fetch('version')
      policy_file = File.join(File.expand_path('../../../..', binding.fetch('report')), 'maintenance-policy.json')
      @max_age = JSON.parse(File.read(policy_file)).fetch('release_evidence_max_age_hours') * 3600
      @metro_provider = CLASSPATHS::RetainedBodies.new(File.join(@directory, 'evidence'), report.fetch('provider_evidence'))
      @advisories = PHASES.to_h { |phase| [phase, AssessmentMetroSecurityReplay.phase_receipts(@directory, row, @native, phase).first] }
      kotlin = AssessmentMetroSecurityReplay.retained_kotlin(kotlin_path, report.fetch('policy_sha256'), Time.now.utc)
      @kotlin_provider = CLASSPATHS::RetainedBodies.new(File.join(kotlin.fetch('directory'), 'evidence'), kotlin.dig('report', 'provider_evidence'))
      @donor_libraries = kotlin.dig('phases', PUBLISHER_PHASE, 'compiler_library_ownership')
      @range_path = File.join(kotlin.fetch('directory'), 'evidence', QUEUE::CURRENT_RANGE_FILE)
      @range_sha = @donor_libraries.dig('publication_queue', 'retained_compiler_range_proof')
      @range = QUEUE.read_compiler_range_proof(@range_path, @range_sha, policy_sha256: report.fetch('policy_sha256'))
      @registry = @range.fetch('registry')
      @compiler_url = LIBRARIES.kotlin_compiler_jar_url(@version, @registry)
      @exporter_url = AssessmentCompilerPlugins.artifact_url({ 'group' => 'org.jetbrains.kotlin',
        'name' => 'swift-export-embeddable', 'version' => @version }, @registry)
      @binding = ledger_binding(refresh_path, binding).merge('metro_report' => binding.fetch('report'),
        'attribution_sha256' => attribution.fetch('attribution_sha256'), 'kotlin_publisher' => kotlin.fetch('reference'),
        'compiler_range_sha256' => @range_sha, 'adoption_authorized' => false)
      result = CLASSPATHS.native_json(@directory, "native/#{@native}/result.json", @files)
      CLASSPATHS.verify_sdk_publisher!(@sdk, @metro_provider, result.fetch('run_id'))
      source = Source.new(File.expand_path('../../../..', binding.fetch('report')))
      swift_locks = AssessmentSwiftProvider.phase_locks(source, AssessmentPacket.candidate_patch!(source, @directory, row))
      @inputs = PHASES.to_h do |phase|
        prefix = "native/#{@native}/steps/#{phase}-toolchain-mobile/"
        [phase, CLASSPATHS.phase_inputs(@directory, prefix, @files, result, phase, @version, @sdk, @metro_provider, @registry,
          bootstrap: attribution, swift_lock: swift_locks.fetch(phase))]
      end
      @runtime_publishers = CLASSPATHS.runtime_references(@inputs, @metro_provider, @registry)
    end

    def replay
      store = RunStore.new(File.join(@root, STORE))
      id = @binding.fetch('run_id')
      store.lock(id) do
        file = store.path(id, '.json')
        phases = BOOTSTRAP.read_checkpoint(file, @binding)
        reused = phases.keys
        PHASES.each do |phase|
          receipt = verify_phase(phase)
          AssessmentPacket.reference!(@ledger_path, @ledger_sha)
          if phases.key?(phase)
            raise Failure, 'Metro classpath phase checkpoint changed' unless phases.fetch(phase) == receipt
            next
          end

          phases[phase] = receipt
          BOOTSTRAP.write_checkpoint(file, @binding, phases)
        end
        { 'state' => 'metro_classpaths_replayed', 'file' => file, 'run_id' => id, 'reused_phases' => reused,
          'patch_sha256' => @binding.fetch('patch_sha256'), 'parent_packet_sha256' => @binding.fetch('parent_packet_sha256'),
          'budget' => @binding.fetch('budget'), 'phases' => phases.transform_values { |phase| phase.except('publisher_references') },
          'adoption_authorized' => false }
      end
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Metro classpath replay evidence is missing or malformed'
    end

    def retained_phases(path)
      file = File.expand_path(path)
      original = AssessmentBootstrapOwnership.read_json(file, 8 * 1024 * 1024, Maintenance.file_sha(file))
      # The current input packets already verified against their seals. Use the
      # saved path labels so an exact disposable copy can replay the receipts.
      publisher = @binding.fetch('kotlin_publisher').merge('file' => original.dig('kotlin_publisher', 'file'))
      binding = @binding.merge('metro_report' => original.fetch('metro_report'), 'kotlin_publisher' => publisher)
      phases = BOOTSTRAP.read_checkpoint(file, binding)
      raise Failure, 'Both Metro classpath phase checkpoints are required' unless phases.keys == PHASES

      phases
    end

    def ledger_binding(path, metro)
      path = File.expand_path(path)
      refresh = AssessmentBootstrapOwnership.read_json(path, 8 * 1024 * 1024, Maintenance.file_sha(path))
      binding = refresh.fetch('binding')
      seal = refresh.fetch('packet_sha256')
      id = binding.fetch('run_id')
      unless refresh.values_at('schema', 'state', 'adoption_authorized') == [1, 'metro_security_refresh_recorded', false] &&
             seal == Maintenance.digest(refresh.except('packet_sha256')) && RunStore::ID.match?(id) &&
             path.end_with?("/.maintenance/metro-security-refreshes/#{id}/report.json") &&
             binding.values_at('parent_run_id', 'parent_packet_sha256', 'patch_sha256', 'native_run_id') ==
               metro.values_at('run_id', 'parent_packet_sha256', 'patch_sha256', 'native_run_id')
        raise Failure, 'Metro classpath replay requires the exact security refresh packet'
      end
      @ledger_path = File.join(File.dirname(path), AssessmentMetroSecurityRefresh::LEDGER)
      @ledger_sha = Maintenance.file_sha(@ledger_path)
      ledger = AssessmentMetroSecurityRefresh.checked_ledger(@ledger_path, binding)
      budget = refresh.fetch('budget')
      unless ledger.slice(*budget.keys) == budget && budget.keys.sort == %w[byte_limit charged_bytes deadline_at request_limit requests sha256]
        raise Failure, 'Metro classpath replay provider ledger changed'
      end
      binding.slice('run_id', 'parent_run_id', 'parent_packet_sha256', 'patch_sha256', 'native_run_id', 'policy_sha256')
        .merge('refresh_packet_sha256' => seal, 'budget' => budget.merge('additional_requests' => 0, 'additional_charged_bytes' => 0))
    end

    def verify_phase(phase)
      inputs = @inputs.fetch(phase)
      retained = @advisories.fetch(phase)
      requirements = inputs.fetch('library_requirements')
      libraries = retained.fetch('compiler_library_ownership')
      before = bind_libraries(requirements, libraries.fetch('references'), phase)
      unless before.values_at('bindings', 'capture_sha256', 'requirements_sha256') == libraries.values_at('bindings', 'capture_sha256', 'requirements_sha256')
        raise Failure, "Recorded Metro classpath bindings changed for #{phase}"
      end
      observed_at = Time.iso8601(retained.fetch('created_at'))
      references, restored = publisher_references(requirements, libraries.fetch('references'), observed_at)
      resolved = bind_libraries(requirements, references, phase)
      # The range receipt's phase is that of its Kotlin publisher proof. Both
      # Metro phases use that proof's final Kotlin 2.5.0 archive.
      resolved['publication_queue'] = @donor_libraries.fetch('publication_queue').slice('retained_compiler_range_proof', 'retained_compiler_range_publications')
      jvm = AssessmentJvmCompilerJar.bind(inputs.fetch('jvm_compiler_jar_selection'), references, phase: PUBLISHER_PHASE,
        now: observed_at, max_age_seconds: @max_age, registry: @registry)
      jar_refs = references.select { |ref| ref['authority'] == 'published_artifact_bytes' }.to_h { |ref| [ref['url'], ref] }
      compile = AssessmentSwiftExporterClasspath.bind(inputs.fetch('swift_exporter_classpath_selection'), resolved,
        phase: PUBLISHER_PHASE, publisher_jars: jar_refs, registry: @registry)
      counts = libraries.dig(AssessmentSwiftExporterRuntime::PROOF, 'runtime_publications')
      unless counts.values_at('state', 'publications') == ['matched', @runtime_publishers.size]
        raise Failure, 'Recorded Metro Swift exporter runtime publication set changed'
      end
      runtime = AssessmentSwiftExporterRuntime.bind(inputs.fetch('swift_exporter_runtime_selection'), compile,
        publishers: counts.merge('references' => @runtime_publishers), registry: @registry)
      resolved.merge!(AssessmentJvmCompilerJar::PROOF => jvm, AssessmentSwiftExporterRuntime::PROOF => runtime)
      plugins = CLASSPATHS.replay_plugins(inputs, retained.fetch('compiler_plugin_ownership'), @metro_provider, @registry)
      closure = AssessmentClasspaths.published_closure(requirements, resolved, plugins,
        inputs.fetch('observed_owner_inputs'), inputs.fetch('jvm_disabled_default_library_spans'))
      unless closure['state'] == 'complete' && compile['state'] == 'matched' && runtime['state'] == 'matched'
        raise Failure, "Metro explicit or implicit classpath ownership incomplete for #{phase}"
      end
      yield inputs, resolved, compile, runtime, plugins if block_given?

      closure.merge('verified_explicit_paths' => closure.fetch('explicit_paths') - closure.fetch('unverified_paths').size,
        'swift_exporter_compile_bindings' => compile.fetch('matched_bindings'), 'swift_exporter_runtime_bindings' => runtime.fetch('matched_bindings'),
        'verified_plugins' => plugins.fetch('verified_plugins'), 'compiler_capture_sha256' => resolved.fetch('capture_sha256'),
        'publisher_references' => restored, 'phase_proof_sha256' => Maintenance.digest([resolved, compile, plugins]))
    end

    def bind_libraries(requirements, references, phase)
      LIBRARIES.with_android_sdk_proof(LIBRARIES.bind(requirements, references), @sdk, phase: phase)
    end

    def publisher_references(requirements, retained, observed_at)
      leads = requirements.fetch('inputs').select { |input| input['state'] == 'reference_lead' }.group_by { |input| input.dig('lead', 'url') }
      missing = retained.reject { |reference| reference['state'] == 'collected' }
      unless retained.map { |reference| reference.fetch('url') }.sort == leads.keys.sort &&
             missing.map { |reference| reference.fetch('url') }.sort == [@compiler_url, @exporter_url].sort
        raise Failure, 'Metro selected publisher coverage changed'
      end
      restored = []
      references = retained.map do |reference|
        entries = leads.fetch(reference.fetch('url'))
        if reference['state'] == 'collected'
          CLASSPATHS.verify_library_publisher!(@metro_provider, reference, entries.map { |entry| entry.fetch('lead') }.uniq)
          reference
        else
          raise Failure, 'Metro Kotlin publisher input is ambiguous' unless entries.one?

          proof = kotlin_reference(entries.first, observed_at)
          restored << proof
          proof
        end
      end
      [references, restored]
    end

    def kotlin_reference(entry, observed_at)
      lead = entry.fetch('lead')
      url = lead.fetch('url')
      matches = @donor_libraries.fetch('references').select { |ref| ref['url'] == url }
      raise Failure, 'Retained Kotlin publisher reference missing or ambiguous' unless matches.one?

      reference = matches.first
      if url == @compiler_url
        derived = QUEUE.replay_range_reference(File.dirname(@range_path), @range, PUBLISHER_PHASE, entry, now: observed_at, max_age: @max_age)
        raise Failure, 'Retained Kotlin compiler proof changed' unless derived == reference
      else
        CLASSPATHS.verify_library_publisher!(@kotlin_provider, reference, [lead])
        receipt = @kotlin_provider.receipt(url, digest: reference.fetch('receipt_sha256'))
        identity = entry.fetch('identity').slice('sha256', 'bytes')
        age = observed_at - Time.iso8601(receipt.fetch('retrieved_at'))
        limit = LIBRARIES::SWIFT_EXPORTER_JARS.fetch(PUBLISHER_PHASE).fetch('max_bytes')
        unless identity == reference.fetch('identity') && age.between?(0, @max_age) &&
               @kotlin_provider.body(receipt, limit).bytesize == identity.fetch('bytes')
          raise Failure, 'Retained Kotlin Swift exporter proof changed'
        end
      end
      reference
    end
  end
end
