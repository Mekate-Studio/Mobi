# frozen_string_literal: true

require_relative 'assessment_mapped_jdk'
require_relative 'assessment_native_compiler_jar'

module Maintenance
  module AssessmentNativeRuntimeJdk
    PROOF = 'native_compiler_runtime_jdk'
    GAP = 'native_compiler_runtime_jdk_bytes_unproven'
    MATCHED = 'selected_native_compiler_runtime_jdk_bytes_matched'
    COMMANDS = AssessmentNativeCompilerJar::COMMANDS
    module_function

    def capture(root, windows)
      return unless windows && windows.keys.sort == COMMANDS.sort

      windows.to_h do |name, window|
        directory = File.join(root, name)
        files = Dir.children(directory).sort
        return unless files.size <= AssessmentNativeCompilerJar::MAX_EVENTS

        events = files.map do |file|
          event = AssessmentMappedJdk.event(directory, file)
          return unless event

          event
        end
        [name, window.merge('events' => events)]
      end
    rescue Failure, SystemCallError
      nil
    end

    def derive(windows, jar_windows, jar_proof)
      result = { 'state' => 'incomplete', 'scope' => 'local_mapped_kotlin_native_simulator_jdk_files', 'gaps' => [GAP] }
      return result unless jar_proof['state'] == AssessmentNativeCompilerJar::MATCHED &&
        AssessmentNativeCompilerJar.valid_windows?(windows)

      image = windows.fetch(COMMANDS.first).fetch('before')
      return result unless AssessmentMappedJdk.valid_image?(image) && COMMANDS.all? do |name|
        window = windows.fetch(name)
        window.values_at('before', 'after') == [image, image] &&
          window.values_at('start_ns', 'end_ns') == jar_windows.fetch(name).values_at('start_ns', 'end_ns')
      end

      bindings = jar_proof.fetch('bindings')
      observed = windows.flat_map { |command, window| window.fetch('events').map { |event| [command, event['pid']] } }
      return result unless bindings.map { |binding| binding.values_at('command', 'pid') }.sort == observed.sort

      matches = bindings.map do |binding|
        command, pid = binding.values_at('command', 'pid')
        jar = jar_windows.fetch(command).fetch('events').find do |entry|
          entry['pid'] == pid && Maintenance.digest(entry) == binding['event_sha256']
        end
        event = windows.fetch(command).fetch('events').find { |entry| entry['pid'] == pid }
        return result unless jar && within_invocation?(event, jar) && AssessmentMappedJdk.same_mapping?(event, image)

        binding.slice('trace_id', 'span_id', 'module', 'command', 'operation', 'pid').merge(
          'jar_receipt_sha256' => binding.fetch('event_sha256'), 'mapped_jdk_receipt_sha256' => Maintenance.digest(event))
      end
      result.merge('state' => MATCHED, 'gaps' => [], 'kotlin' => jar_proof.fetch('kotlin'), 'bindings' => matches,
        'files' => AssessmentMappedJdk.fingerprints(image))
    rescue Failure, KeyError, TypeError, NoMethodError, ArgumentError
      result
    end

    def within_invocation?(event, jar)
      start_ns, end_ns = event.values_at('start_ns', 'end_ns')
      start_ns.is_a?(Integer) && end_ns.is_a?(Integer) && jar['start_ns'] <= start_ns && start_ns < end_ns && end_ns <= jar['end_ns']
    end
  end
end
