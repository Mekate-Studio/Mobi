# frozen_string_literal: true

require_relative 'assessment_clocks_apply_checks'
require_relative '../adapters/assessment_qualification'

module Maintenance
  # The native executor builds its own copies of the approved baseline and
  # candidate, with a resumable checkpoint keyed to the same assessment seal.
  class AssessmentClocksNativeApply
    ENV_KEYS = %w[JAVA_HOME ANDROID_HOME ANDROID_SDK_ROOT MOBI_GRADLE_DISTRIBUTION_ARCHIVE KOTLIN_DEFAULT_MAVEN_CENTRAL_URL].freeze

    def initialize(root, source, report, directory, row, edits, resolver_input: nil, resolver_sha: nil)
      @root, @source, @report, @directory, @row, @edits = root, source, report, directory, row, edits
      @resolver_input, @resolver_sha = resolver_input, resolver_sha
      @endpoints = report.fetch('clocks_rotation_upstream').fetch('endpoints')
    end

    def qualify
      host, seed = native_inputs
      host_identity = host.slice('assessment_xcode_version', 'assessment_ios_runtime')
      unless AssessmentQualification.xcode_identity(host.fetch('developer_dir')) == host_identity
        raise Failure, 'Clocks native apply requires the retained Xcode and simulator identity'
      end

      store = RunStore.new(File.join(@root, '.maintenance', AssessmentClocksApplyChecks::NATIVE_STORE))
      id = @report.fetch('run_id')
      checkpoint_key = [@report.fetch('packet_sha256'), @resolver_sha].compact.join('.')
      store.lock(id) do
        checkpoint = AssessmentNativeCheckpoint.new(store.path(id, ".#{checkpoint_key}.native.json"),
          run_id: id, checkpoint_baseline: true)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + Executor::CHECKPOINTED_PAIR_TIMEOUT_SECONDS
        @result, _, cleanup = with_native_environment(host) do
          AssessmentQualification.run(@root, @source, @edits, store, deadline: deadline, http: nil,
            native_checkpoint: checkpoint, controlled_swift_seed: seed)
        end
        unless @result.values_at('state', 'baseline', 'candidate') == %w[complete passed passed] &&
               cleanup.values_at('state', 'result') == %w[complete cleaned]
          raise Failure, "Clocks native apply qualification incomplete (#{@result['reason'] || cleanup['result']})"
        end
      end
      self
    end

    def phase(name, manifest)
      proof = AssessmentClocksApplyChecks.phase(@root, name, manifest, @result.fetch('evidence_refs'), @endpoints,
        store: AssessmentClocksApplyChecks::NATIVE_STORE, source: 'approved_native_run')
      proof.merge('native_run_id' => @result.fetch('run_id'), 'reused_native_result' => @result.fetch('reused_native_result'))
    end

    private

    def native_inputs
      inputs = @row.dig('stages', 'qualification', 'binding', 'execution_files')
      hosts = inputs.select { |input| input.fetch('name').match?(/\A[0-9a-f]{64}\.json\z/) }
      raise Failure, 'Missing or ambiguous retained Clocks host input' unless hosts.one?

      reference = hosts.first
      path = File.join(@source.root, '.maintenance', 'assessment-inputs', reference.fetch('name'))
      host = AssessmentClocksApplyChecks.read_receipt(path, reference.fetch('sha256'))
      java = inputs.select { |input| input['name'] == 'java' }
      raise Failure, 'Missing or ambiguous retained Java identity' unless java.one?

      AssessmentPacket.reference!(File.join(host.fetch('java_home'), 'bin/java'), java.first.fetch('sha256'))
      resolver = @report.fetch('swift_resolver_input')
      locator, sha = AssessmentClocksApplyChecks.resolver!(@directory, @report, @resolver_input)
      raise Failure, 'Approved Swift resolver input changed' if @resolver_input && sha != @resolver_sha

      payload = AssessmentClocksApplyChecks.read_receipt(locator, sha)
      archive = payload.fetch('archive')
      AssessmentPacket.reference!(archive.fetch('path'), archive.fetch('sha256'))
      qualify_mirrors!(payload, host)
      seed = resolver.merge('path' => locator, 'sha256' => sha, 'selection' => @report.fetch('clocks_historical_native').fetch('selection'),
        'verify_all_pins' => true)
      [host, seed]
    end

    def qualify_mirrors!(input, host)
      lock = @edits.find { |edit| edit.fetch('path') == AssessmentSwiftResolver::LOCK }
      baseline = File.binread(File.join(@source.root, lock.fetch('path')))
      [baseline, lock.fetch('content')].each do |bytes|
        pins = JSON.parse(bytes).fetch('pins')
        Dir.mktmpdir('mobi-clocks-mirrors-') do |owned|
          AssessmentSwiftResolver.local_package_environment(input, pins, config: File.join(owned, 'gitconfig'),
            home: owned, temp: owned, developer: host.fetch('developer_dir'))
        end
      end
    end

    def with_native_environment(host)
      previous = ENV.to_h.slice(*ENV_KEYS)
      settings = [host.fetch('java_home'), host.fetch('android_sdk'), host.fetch('android_sdk'),
        host['delegated_gradle_archive_seed'], host['maven_central_url']]
      ENV.update(ENV_KEYS.zip(settings).to_h)
      yield
    ensure
      ENV.update(ENV_KEYS.to_h { |key| [key, previous[key]] })
    end
  end
end
