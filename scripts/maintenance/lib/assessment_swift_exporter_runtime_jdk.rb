# frozen_string_literal: true

require_relative 'assessment_mapped_jdk'
require_relative 'assessment_swift_exporter_runtime'

module Maintenance
  module AssessmentSwiftExporterRuntimeJdk
    PROOF = 'swift_exporter_runtime_jdk'
    GAP = 'swift_exporter_runtime_jdk_bytes_unproven'
    MATCHED = 'selected_swift_exporter_runtime_jdk_bytes_matched'
    COMMANDS = AssessmentLocalKlibs::COMMANDS
    module_function

    def capture(root, windows)
      return {} unless windows&.keys&.sort == COMMANDS.sort

      windows.to_h do |name, window|
        directory = File.join(root, name)
        files = Dir.children(directory)
        # Each command launches the exporter exactly once in this scope.
        return {} unless files.one?

        event = AssessmentMappedJdk.event(directory, files.first)
        return {} unless event

        [name, window.merge('event' => event)]
      end
    rescue Failure, SystemCallError
      {}
    end

    def derive(traces, owners)
      result = { 'state' => 'incomplete', 'scope' => 'local_mapped_swift_exporter_jdk_files', 'gaps' => [GAP] }
      windows = owners.fetch(PROOF)
      jar_windows = owners.fetch('swift_exporter_local_jar')
      return result unless traces && Maintenance.digest(traces) == owners['compiler_traces_sha256'] &&
        windows.keys.sort == COMMANDS.sort && jar_windows.keys.sort == COMMANDS.sort

      launches = AssessmentSwiftExporterRuntime.launcher_calls(traces).sort_by { |row| row.fetch('launch_start_ns') }
      local = AssessmentSwiftExporterLocalJar.bind(launches, jar_windows)
      return result unless local['state'] == 'matched' && launches.size == COMMANDS.size

      image = windows.fetch(COMMANDS.first).fetch('before')
      return result unless AssessmentMappedJdk.valid_image?(image) && windows.values.all? { |window| window['before'] == image && window['after'] == image }

      matches = COMMANDS.zip(launches, local.fetch('launches'), %w[NoPreviousState CacheHit]).map do |command, launch, jar, producer|
        window = windows.fetch(command)
        jar_window = jar_windows.fetch(command)
        return result unless jar['command'] == command && jar['local_jar_producer_status'] == producer &&
          window.values_at('start_ns', 'end_ns') == jar_window.values_at('start_ns', 'end_ns')

        event = window.fetch('event')
        jar_event = jar_window.fetch('events').find { |row| Maintenance.digest(row) == jar['read_receipt_sha256'] }
        return result unless jar_event && event['pid'] == jar_event['pid'] &&
          event.values_at('start_ns', 'end_ns').all?(Integer) &&
          jar_event['end_ns'] <= event['start_ns'] && event['start_ns'] <= event['end_ns'] && event['end_ns'] <= launch['launch_end_ns']
        return result unless launch['java_version'].to_s.match?(/\A25(?:\.\d+){0,3}\z/) &&
          event['java_executable_sha256'] == launch['java_executable_sha256'] &&
          AssessmentMappedJdk.same_mapping?(event, image)

        jar.slice('trace_id', 'java_exec_span', 'local_jar_producer_status', 'command').merge(
          'jar_read_receipt_sha256' => jar.fetch('read_receipt_sha256'), 'mapped_read_receipt_sha256' => Maintenance.digest(event))
      end
      result.merge('state' => MATCHED, 'gaps' => [], 'launches' => matches,
        'files' => AssessmentMappedJdk.fingerprints(image))
    rescue Failure, KeyError, TypeError, NoMethodError, ArgumentError
      result
    end
  end
end
