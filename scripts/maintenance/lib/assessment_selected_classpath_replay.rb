# frozen_string_literal: true

require_relative 'assessment_classpath_replay'
require_relative 'assessment_paired_publishers'

module Maintenance
  # Close the classpath recorded by a paired build that used the same Kotlin
  # compiler in both phases. Runtime-only JARs require whole publisher bytes.
  class AssessmentSelectedClasspathReplay
    CLASSPATH = AssessmentClasspathReplay
    LIBRARIES = CLASSPATH::LIBRARIES
    PUBLISHERS = AssessmentPairedPublishers
    RUNTIME = AssessmentSwiftExporterRuntime
    COMPILER = AssessmentSwiftExporterClasspath
    COMPILER_GAPS = [RUNTIME::GAP, 'implicit_compiler_inputs_not_enumerated', 'selected_maven_owner_unassigned'].freeze

    attr_reader :targets

    def initialize(source, directory, report, row, raw, registry:, max_age:)
      @report, @raw, @registry, @max_age = report, raw, registry, max_age
      @evidence = File.join(directory, 'evidence')
      @provider = CLASSPATH::RetainedBodies.new(@evidence, report.fetch('provider_evidence'))
      @sdk = row.dig('stages', 'security', 'android_sdk_platform')
      native = row.dig('stages', 'qualification', 'run_id')
      files = row.dig('stages', 'evidence', 'files')
      result = CLASSPATH.native_json(directory, "native/#{native}/result.json", files)
      CLASSPATH.verify_sdk_publisher!(@sdk, @provider, native)
      patch = AssessmentPacket.candidate_patch!(source, directory, row)
      locks = AssessmentSwiftProvider.phase_locks(source, patch)
      @inputs = CLASSPATH::PHASES.to_h do |phase|
        prefix = "native/#{native}/steps/#{phase}-toolchain-mobile/"
        [phase, CLASSPATH.phase_inputs(directory, prefix, files, result, phase, PUBLISHERS::VERSION, @sdk, @provider, registry,
          swift_lock: locks.fetch(phase))]
      end
      @recorded = row.fetch('stages').fetch('security').fetch('paired_publisher_followup')
      @publisher_targets = PUBLISHERS.plan(@inputs, registry)
      unless @recorded.values_at('state', 'targets') == ['complete', @publisher_targets] && @publisher_targets.any?
        raise Failure, 'Selected shared Kotlin publisher plan changed'
      end
      @targets = RUNTIME.publisher_targets(@inputs, registry: registry)
    end

    def self.publication(target, source, now:, max_age:)
      url, identity = target.values_at('url', 'identity')
      rows = source.fetch('receipts').fetch(url, []).select do |receipt|
        receipt.values_at('transport', 'transport_sha256', 'request_sha256', 'request_accept', 'sha256', 'bytes') ==
          ['https', Maintenance.file_sha('/usr/bin/curl'), Maintenance.digest(nil), '*/*', *identity.values_at('sha256', 'bytes')] &&
          !receipt['redirect'] && (now - Time.iso8601(receipt.fetch('retrieved_at'))).between?(0, max_age)
      end
      return unless rows.one?

      receipt = rows.first
      CLASSPATH::RetainedBodies.new(source.fetch('directory'), []).body(receipt, LIBRARIES::MAX_BODY)
      target.merge('state' => 'matched', 'publisher_authority' => 'published_artifact_bytes',
        'publisher_receipt_sha256' => Maintenance.digest(receipt), 'retrieved_at' => receipt.fetch('retrieved_at'),
        'retained_from_packet_sha256' => source.fetch('seal'))
    rescue ArgumentError, Failure, SystemCallError
      nil
    end

    def verify(references, now:)
      path = File.join(@evidence, PUBLISHERS::FILE)
      AssessmentPacket.reference!(path, @recorded.dig('proof', 'sha256'))
      checkpoint = JSON.parse(CLASSPATH::QUEUE.read_range_file(path, 256 * 1024))
      binding = checkpoint.fetch('binding')
      requirements = @inputs.transform_values { |phase| phase.fetch('library_requirements') }
      unless binding.values_at('targets', 'registry', 'phase_inputs_sha256') ==
        [@publisher_targets, @registry, Maintenance.digest(requirements)]
        raise Failure, 'Selected publisher checkpoint inputs changed'
      end
      saved = PUBLISHERS.read_checkpoint(path, binding).fetch('completed')
      reader = Struct.new(:output, :receipts).new(@evidence, @report.fetch('provider_evidence'))
      shared = @publisher_targets.map do |target|
        PUBLISHERS.reference(reader, target, saved.fetch(target.fetch('url')), binding, now, @max_age)
      end
      @inputs.to_h do |phase, inputs|
        proof = rebind(phase, inputs, shared, references, now) do |bound, compile, runtime, plugins|
          yield phase, inputs, bound, compile, runtime, plugins if block_given?
        end
        [phase, proof]
      end
    end

    private

    def rebind(phase, inputs, shared, publishers, now)
      retained = @raw.fetch(phase)
      original = retained.fetch('compiler_library_ownership')
      refs = original.fetch('references')
      requirements = inputs.fetch('library_requirements')
      bound = LIBRARIES.with_android_sdk_proof(LIBRARIES.bind(requirements, refs), @sdk, phase: phase)
      unless bound.values_at('bindings', 'capture_sha256', 'requirements_sha256') ==
        original.values_at('bindings', 'capture_sha256', 'requirements_sha256') && shared.all? { |ref| refs.count(ref) == 1 }
        raise Failure, "Selected compiler bindings changed for #{phase}"
      end

      range = shared.find { |ref| ref['authority'] == 'published_artifact_range_replay' }
      bound['paired_publisher_range_sha256'] = range.fetch('range_proof_sha256')
      proof = AssessmentJvmCompilerJar.bind(inputs.fetch('jvm_compiler_jar_selection'), refs, phase: PUBLISHERS::PHASE,
        now: now, max_age_seconds: @max_age, registry: @registry)
      jars = AssessmentSecurity.compiler_jar_evidence(refs.select { |ref| ref['authority'] == 'published_artifact_bytes' },
        receipts: @report.fetch('provider_evidence'), output: @evidence)
      compile = COMPILER.bind(inputs.fetch('swift_exporter_classpath_selection'), bound, phase: PUBLISHERS::PHASE,
        publisher_jars: jars, registry: @registry)
      unless proof == original.fetch(AssessmentJvmCompilerJar::PROOF) && compile == original.fetch(COMPILER::PROOF)
        raise Failure, "Selected JVM compiler or exporter compile evidence changed for #{phase}"
      end
      publisher_state = publishers.values.all? { |ref| ref['state'] == 'matched' } ? 'matched' : 'incomplete'
      runtime = RUNTIME.bind(inputs.fetch('swift_exporter_runtime_selection'), compile, registry: @registry,
        publishers: { 'state' => publisher_state, 'publications' => publishers.size, 'references' => publishers })
      plugins = CLASSPATH.replay_plugins(inputs, retained.fetch('compiler_plugin_ownership'), @provider, @registry)
      bound.merge!(AssessmentJvmCompilerJar::PROOF => proof, RUNTIME::PROOF => runtime)
      closure = AssessmentClasspaths.published_closure(requirements, bound, plugins,
        inputs.fetch('observed_owner_inputs'), inputs.fetch('jvm_disabled_default_library_spans'))
      uncovered = runtime.fetch('bindings').filter_map do |binding|
        next unless binding['state'] == 'matched' && binding['component']

        query = LIBRARIES.query(binding.fetch('component'))
        query unless retained.fetch('queries').include?(query)
      end.uniq
      yield bound, compile, runtime, plugins
      { 'before' => retained.fetch('compiler_classpath_closure'), 'after' => closure,
        'verified_plugins' => plugins.fetch('verified_plugins'), 'compiler_capture_sha256' => bound.fetch('capture_sha256'),
        'swift_exporter_compile_bindings' => compile.fetch('matched_bindings'), 'runtime' => runtime,
        'runtime_owner_queries_missing' => uncovered }
    end
  end
end
