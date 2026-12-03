# frozen_string_literal: true

require_relative 'run_store'
require 'rbconfig'

module Maintenance
  # Positive, process-scoped observations only. A matching source/provider name
  # is a filter lead, never evidence of the bytes that defined a loaded class.
  module AssessmentProviderTrace
    SERVICE = 'dev.zacsweers.metro.compiler.compat.CompatContext$Factory'
    SELECTOR = 'dev.zacsweers.metro.compiler.compat.CompatContext$Companion'
    REGISTRAR = 'dev.zacsweers.metro.compiler.MetroCompilerPluginRegistrar'
    DESCRIPTOR = '()Ldev/zacsweers/metro/compiler/compat/CompatContext;'
    MAX_RECORDINGS = 64
    MAX_FILE = 4 * 1024 * 1024
    MAX_BYTES = 64 * 1024 * 1024
    MAX_OUTPUT = 4 * 1024 * 1024
    module_function

    def targets!(targets)
      raise Failure, 'provider_trace_target_limit' unless targets.is_a?(Array) && targets.size.between?(1, 128)
      raise Failure, 'provider_trace_target_invalid' unless targets.all? do |name|
        name.is_a?(String) && name.bytesize <= 512 && name.match?(/\Adev\.zacsweers\.metro\.compiler\.compat\.[A-Za-z_$][A-Za-z0-9_$]*(?:\.[A-Za-z_$][A-Za-z0-9_$]*)*\z/)
      end
      targets.uniq.sort
    end

    def profile(targets)
      filter = targets!(targets).map { |name| name + '::create' }.join(';')
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <configuration version="2.0" label="Mobi provider execution" description="Exact source descriptor filter leads">
          <event name="jdk.MethodTrace">
            <setting name="enabled">true</setting>
            <setting name="filter">#{filter}</setting>
            <setting name="stackTrace">true</setting>
            <setting name="threshold">0 ms</setting>
          </event>
          <event name="jdk.JVMInformation"><setting name="enabled">true</setting><setting name="period">beginChunk</setting></event>
          <event name="jdk.ProcessStart"><setting name="enabled">true</setting><setting name="stackTrace">false</setting></event>
          <event name="jdk.DataLoss"><setting name="enabled">true</setting></event>
        </configuration>
      XML
    end

    def files!(control)
      paths = Dir.glob(File.join(control, '*.jfr')).sort
      raise Failure, 'provider_trace_recording_limit' if paths.size > MAX_RECORDINGS
      bytes = paths.sum do |path|
        raise Failure, 'provider_trace_unsafe_recording' unless File.file?(path) && !File.symlink?(path) && File.realpath(path) == path && File.basename(path).match?(/\Ahotspot-pid-\d+-id-\d+-[0-9_-]+\.jfr\z/)
        size = File.size(path)
        raise Failure, 'provider_trace_file_limit' if size > MAX_FILE
        size
      end
      raise Failure, 'provider_trace_byte_limit' if bytes > MAX_BYTES
      paths
    end

    def clean_env(java)
      { 'PATH' => '/usr/bin:/bin', 'JAVA_HOME' => java, 'LANG' => 'C', 'LC_ALL' => 'C' }
    end

    def start(control, java, targets)
      return { 'state' => 'not_requested', 'gaps' => [] } if targets.nil?
      raise Failure, 'provider_trace_filter_leads_unavailable' if targets.empty?
      targets = targets!(targets)
      # StartFlightRecording uses commas as option separators. Reject paths
      # that cannot be represented safely; never substitute a different JDK.
      raise Failure, 'provider_trace_path_unsupported' if [control, java].any? { |path| path.match?(/[,"\r\n]/) }
      tool = File.join(java, 'bin/jfr')
      raise Failure, 'provider_trace_runtime_unavailable' unless File.executable?(tool)
      log = File.join(control, 'provider-runtime.log')
      events = %w[jdk.MethodTrace jdk.JVMInformation jdk.ProcessStart]
      status = Maintenance.run([tool, 'metadata', '--events', events.join(',')], cwd: control, env: clean_env(java), log: log, timeout: 10)
      raise Failure, 'provider_trace_runtime_unsupported' unless status.success? && File.size(log) <= MAX_OUTPUT && events.all? { |event| File.read(log).include?('@Name("' + event + '")') }
      path = File.join(control, 'provider-methods.jfc')
      File.write(path, profile(targets))
      options = [ '-Xlog:jfr+startup=off', '-XX:FlightRecorderOptions=memorysize=2m,maxchunksize=1m,stackdepth=128',
        "-XX:StartFlightRecording=name=mobi-provider,settings=#{path},filename=#{control}/,dumponexit=true,maxsize=2m" ]
      { 'state' => 'enabled', 'targets' => targets, 'profile_sha256' => Maintenance.file_sha(path),
        'java_sha256' => Maintenance.file_sha(File.join(java, 'bin/java')), 'jfr_sha256' => Maintenance.file_sha(tool),
        'java_tool_options' => options.map { |arg| '"' + arg + '"' }.join(' '), 'gaps' => [] }
    rescue Failure, SystemCallError => error
      { 'state' => 'incomplete', 'gaps' => [error.is_a?(Failure) ? error.message : 'provider_trace_setup_unavailable'] }
    end

    def executions(events, targets)
      targets = targets!(targets)
      raise Failure, 'provider_trace_event_limit' unless events.is_a?(Array) && events.size <= 256
      events.filter_map do |event|
        next unless event['type'] == 'jdk.MethodTrace' && targets.include?(event['owner']) && event['name'] == 'create' && event['descriptor'] == DESCRIPTOR
        raise Failure, 'provider_trace_stack_truncated' unless event['truncated'] == false
        frames = event.fetch('frames')
        raise Failure, 'provider_trace_frame_limit' unless frames.is_a?(Array) && frames.size <= 128
        # JFR records the caller stack. A covariant bridge can precede the
        # selector; arbitrary callers are not credited just for containing it.
        path = frames.drop_while { |frame| frame['owner'] == event['owner'] && frame['name'] == 'create' }
        next unless path.first == { 'owner' => SELECTOR, 'name' => 'create' }
        next unless path.drop(1).any? { |frame| frame == { 'owner' => REGISTRAR, 'name' => 'registerExtensions' } }
        Time.iso8601(event.fetch('time'))
        event.slice('owner', 'name', 'descriptor', 'time', 'loader_id', 'loader_name', 'frames')
      end
    end

    def vm_identity(document)
      rows = document.fetch('jvms').uniq
      raise Failure, 'provider_trace_vm_identity_unproven' unless rows.size == 1
      vm = rows.first
      pid = document.fetch('identity').fetch('file')[/\Ahotspot-pid-(\d+)-/, 1].to_i
      raise Failure, 'provider_trace_vm_identity_unproven' unless vm['pid'] == pid && pid > 1 && vm['tagged'] == true && vm['start_millis'].is_a?(Integer) && vm['start_millis'].positive? && Time.at(vm['start_millis'] / 1000.0) <= Time.now
      vm
    end

    def os_proof?(owner, nonce)
      proof = owner.fetch('ownership_proof')
      proof['kind'] == 'jvm_tag' && proof['nonce'] == nonce ||
        proof['kind'] == 'owned_gradle_classpath' && proof['sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) ||
        proof['kind'] == 'owned_native_build_child' && %w[private_binary private_wrapper].include?(proof['scope']) && proof['binary_sha256'].to_s.match?(/\A[0-9a-f]{64}\z/)
    end

    def process_bindings(documents, owners, java, nonce:, workspace:)
      raise Failure, 'provider_trace_phase_nonce_invalid' unless nonce.to_s.match?(/\A[0-9a-f]{32}\z/)
      direct = {}; blocked = {}; runtimes = {}
      documents.each do |document|
        identity = document.fetch('identity'); key = identity.fetch('sha256'); vm = vm_identity(document); runtimes[key] = vm
        raise Failure, 'provider_trace_recording_uid_mismatch' unless identity['uid'] == Process.uid
        matches = owners.select do |owner|
          next false unless owner['pid'] == vm['pid']
          next false unless owner['last_observed_at']
          start = Time.strptime(owner.fetch('start'), '%a %b %d %H:%M:%S %Y').to_f * 1000
          last = Time.iso8601(owner.fetch('last_observed_at')).to_f * 1000
          vm['start_millis'] >= start && vm['start_millis'] <= last
        end.uniq { |owner| owner.values_at('pid', 'uid', 'start') }
        blocked[key] = true unless matches.empty?
        if matches.size == 1 && matches.first['uid'] == Process.uid && os_proof?(matches.first, nonce)
          direct[key] = matches.first.slice('pid', 'uid', 'start', 'first_observed_at', 'last_observed_at', 'ownership_proof').merge('kind' => 'live_os_observation', 'jvm_start_millis' => vm['start_millis'])
        end
      end
      executable = File.join(java, 'bin/java')
      safe_executable = (File.stat(executable).mode & 0o6000).zero?
      documents.to_h do |document|
        key = document.fetch('identity').fetch('sha256'); vm = runtimes.fetch(key)
        binding = direct[key]
        unless document.fetch('executions').empty? || binding
          raise Failure, 'provider_trace_process_ownership_unproven' if blocked[key]
          # A two-second child can finish between ps polls. Bind it through an
          # OS-observed parent, the parent's recorded spawn of reviewed Java,
          # and the child's own matching startup PID/time/phase tag. This is
          # post-shutdown evidence only; it never authorizes process signaling.
          matches = documents.flat_map do |parent|
            parent_key = parent.fetch('identity').fetch('sha256'); parent_binding = direct[parent_key]
            next [] unless parent_binding && safe_executable && workspace.is_a?(String) && File.expand_path(workspace) == workspace
            parent.fetch('starts').filter_map do |start|
              next unless start['pid'] == vm['pid'] && start.fetch('command').start_with?(executable + ' @')
              argument_file = start['command'].delete_prefix(executable + ' @')
              next unless argument_file.start_with?(workspace + '/') && File.expand_path(argument_file) == argument_file && !argument_file.match?(/[\s\x00]/)
              time = Time.iso8601(start.fetch('time')).to_f * 1000
              next unless time >= runtimes.fetch(parent_key)['start_millis'] && time <= vm['start_millis'] + 1000 && vm['start_millis'] <= time + 10_000
              { 'kind' => 'parent_jfr_java_start', 'pid' => vm['pid'], 'jvm_start_millis' => vm['start_millis'],
                'uid' => parent_binding['uid'], 'uid_basis' => 'observed_parent_and_non_setuid_reviewed_java',
                'parent_pid' => parent_binding['pid'], 'parent_recording_sha256' => parent_key,
                'launch_sha256' => Maintenance.digest(start), 'signal_authority' => false }
            end
          end.uniq
          raise Failure, 'provider_trace_process_ownership_unproven' unless matches.size == 1
          binding = matches.first
        end
        [key, binding]
      end
    end

    def decode(control, java, capture, owners, nonce:, workspace: nil)
      result = { 'state' => 'incomplete', 'scope' => 'factory_create_attempt_on_registrar_selection_path_per_process_and_phase',
        'successful_return_proven' => false, 'defining_artifact_proven' => false, 'complete_classloader_proven' => false,
        'capture_sha256' => Maintenance.digest(capture), 'recordings' => [], 'executions' => [], 'gaps' => [] }
      return result.merge('state' => capture['state'], 'gaps' => capture.fetch('gaps')) unless capture['state'] == 'enabled'
      raise Failure, 'provider_trace_runtime_drift' unless Maintenance.file_sha(File.join(java, 'bin/java')) == capture.fetch('java_sha256') && Maintenance.file_sha(File.join(java, 'bin/jfr')) == capture.fetch('jfr_sha256')
      raise Failure, 'provider_trace_profile_drift' unless Maintenance.file_sha(File.join(control, 'provider-methods.jfc')) == capture.fetch('profile_sha256')
      paths = files!(control)
      raise Failure, 'provider_trace_recordings_unavailable' if paths.empty?
      helper = File.expand_path('../assessment_provider_trace.java', __dir__)
      total = 0; output_bytes = 0; starts = 0; documents = []
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60
      paths.each_with_index do |path, index|
        identity = { 'file' => File.basename(path), 'sha256' => Maintenance.file_sha(path), 'bytes' => File.size(path), 'uid' => File.stat(path).uid }
        output = File.join(control, "provider-decoded-#{index}.json")
        launcher = [File.realpath(RbConfig.ruby), '-e', 'Process.setrlimit(:FSIZE, 4194304); exec(*ARGV)', File.join(java, 'bin/java'), '-Xmx128m', helper, path, nonce, File.join(java, 'bin/java')]
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        raise Failure, 'provider_trace_decode_deadline' unless remaining.positive?
        status = Maintenance.run(launcher, cwd: control, env: clean_env(java), log: output, stderr_log: File.join(control, "provider-decoder-#{index}.log"), timeout: [remaining, 30].min)
        raise Failure, 'provider_trace_decode_failed' unless status.success? && File.size(output) <= MAX_OUTPUT
        output_bytes += File.size(output)
        raise Failure, 'provider_trace_output_limit' if output_bytes > MAX_OUTPUT
        data = JSON.parse(File.read(output))
        raise Failure, 'provider_trace_schema_unsupported' unless data['schema'] == 2 && data['jvms'].is_a?(Array) && data['jvms'].size <= 16 && data['starts'].is_a?(Array)
        events = executions(data.fetch('events'), capture.fetch('targets'))
        total += data.fetch('events').size
        raise Failure, 'provider_trace_event_limit' if total > 256
        starts += data['starts'].size
        raise Failure, 'provider_trace_child_limit' if starts > 128
        raise Failure, 'provider_trace_recording_drift' unless Maintenance.file_sha(path) == identity['sha256']
        documents << data.merge('identity' => identity, 'executions' => events)
      end
      bindings = process_bindings(documents, owners, java, nonce: nonce, workspace: workspace)
      documents.each do |document|
        identity = document.fetch('identity'); vm = vm_identity(document); binding = bindings.fetch(identity['sha256'])
        raise Failure, 'provider_trace_process_time_mismatch' unless document['executions'].all? do |event|
          time = Time.iso8601(event.fetch('time')); time >= Time.at(vm['start_millis'] / 1000.0) && time <= Time.now
        end
        result['recordings'] << identity.merge('jvm_identity' => vm, 'process' => binding)
        result['executions'].concat(document['executions'].map { |event| event.merge('recording_sha256' => identity['sha256'], 'pid' => vm['pid'], 'process_binding' => binding.fetch('kind')) })
      end
      files!(control)
      raise Failure, 'provider_trace_output_limit' if JSON.generate(result).bytesize > MAX_OUTPUT
      result.merge('state' => result['executions'].empty? ? 'incomplete' : 'observed', 'gaps' => result['executions'].empty? ? ['provider_trace_execution_unobserved'] : [])
    rescue Failure, KeyError, TypeError, ArgumentError, JSON::ParserError, SystemCallError, Timeout::Error => error
      # Never keep partial credit after a truncated/ambiguous decode.
      result.merge('state' => 'incomplete', 'executions' => [], 'gaps' => [error.is_a?(Failure) ? error.message : 'provider_trace_decode_unavailable'])
    end

    def artifact_leads(trace, selected)
      providers = trace.fetch('executions').map { |event| event.fetch('owner') }.uniq.sort
      providers.to_h do |name|
        artifacts = selected.fetch('artifacts', []).filter_map do |artifact|
          inventory = artifact.fetch('inventory')
          next unless inventory['state'] == 'collected' && inventory.fetch('services').any? do |service|
            service['service'] == SERVICE && service.fetch('providers').include?(name) && service.fetch('provider_members').key?(name)
          end
          artifact.slice('component', 'identity', 'path', 'reference_sha256')
        end
        [name, { 'scope' => 'matching_selected_descriptor_and_member_name_only', 'artifacts' => artifacts, 'defining_artifact_proven' => false }]
      end
    end

    def summary(trace)
      return nil unless trace
      trace.slice('state', 'scope', 'successful_return_proven', 'defining_artifact_proven', 'complete_classloader_proven', 'gaps').merge(
        'sha256' => Maintenance.digest(trace), 'recording_count' => trace.fetch('recordings', []).size,
        'binding_kinds' => trace.fetch('executions', []).group_by { |event| event['process_binding'] }.transform_values(&:size),
        'executions' => trace.fetch('executions', []).group_by { |event| [event['owner'], event['pid']] }.map do |(provider, pid), rows|
          { 'provider' => provider, 'pid' => pid, 'attempts' => rows.size }
        end, 'selected_artifact_name_leads' => trace.fetch('selected_artifact_name_leads', {}))
    end
  end
end
