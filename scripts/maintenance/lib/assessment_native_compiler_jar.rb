# frozen_string_literal: true

require_relative 'assessment_local_klibs'

module Maintenance
  module AssessmentNativeCompilerJar
    PROOF = 'native_compiler_defining_jar'
    GAP = 'native_compiler_defining_jar_bytes_unproven'
    MATCHED = 'selected_native_compiler_jar_matches_local_distribution'
    COMMANDS = AssessmentLocalKlibs::COMMANDS
    MAX_EVENTS = AssessmentLocalKlibs::MAX_EVENTS
    MAX_JAR_BYTES = 96 * 1024 * 1024
    MAX_ROW_BYTES = 768
    LIBRARY_MODULES = %w[shared-core shared-di shared-feature-home shared-feature-nearby-vehicle-map shared-ios-app shared-ios-app shared-ui-home].freeze
    SHA = /\A[a-f0-9]{64}\z/
    module_function

    def capture(root, windows)
      return unless windows && windows.keys.sort == COMMANDS.sort

      windows.to_h do |name, window|
        directory = File.join(root, name)
        files = Dir.children(directory).sort
        return unless files.size <= MAX_EVENTS

        events = files.map do |file|
          pid = /\Acompiler-([1-9]\d{0,8})\.tsv\z/.match(file)
          return unless pid

          path = File.join(directory, file)
          BuildInputs.safe_file!(path, directory)
          body = File.binread(path, MAX_ROW_BYTES)
          return unless File.size(path) == body.bytesize

          row = /\A([1-9]\d{0,8})\t([1-9]\d{0,19})\t([1-9]\d{0,19})\t([a-f0-9]{64})\t([^\x00\t\r\n]{1,512})\t([a-f0-9]{64})\t([1-9]\d{0,8})\n\z/.match(body)
          return unless row && row[7].to_i <= MAX_JAR_BYTES

          { 'pid' => pid[1].to_i, 'parent_pid' => row[1].to_i, 'start_ns' => row[2].to_i, 'end_ns' => row[3].to_i,
            'arguments_sha256' => row[4], 'distribution_jar' => row[5], 'identity' => { 'sha256' => row[6], 'bytes' => row[7].to_i } }
        end
        [name, window.merge('events' => events)]
      end
    rescue Failure, SystemCallError
      nil
    end

    def derive(windows, traces, downloads, version)
      result = { 'state' => 'incomplete', 'scope' => 'defining_jar_per_observed_kotlin_native_simulator_span', 'gaps' => [GAP] }
      return result unless AssessmentLocalKlibs::VERSIONS.include?(version) && valid_windows?(windows)

      spans = BuildInputs.invocations(traces, compiler_version: version, include_arguments: true, include_timing: true)
        .select { |span| span['producer'] == 'konanc' }
      return result unless spans.size == LIBRARY_MODULES.size + 1 &&
        spans.map { |span| span.values_at('trace_id', 'span_id') }.uniq.size == spans.size

      matched = spans.map do |span|
        binding = span_binding(span, windows)
        return result unless binding

        binding
      end
      libraries, tests = matched.partition { |binding, _event| binding['operation'] == 'library_compilation' }
      return result unless libraries.map { |binding, _event| binding['module'] }.sort == LIBRARY_MODULES &&
        tests.map { |binding, _event| binding.values_at('module', 'command') } == [['shared-ios-app', 'ios-test']] &&
        matched.map { |_binding, event| event['pid'] }.uniq.size == spans.size

      origins = matched.map { |_binding, event| event.values_at('distribution_jar', 'identity') }.uniq
      return result unless origins.one?

      path, identity = origins.first
      return result unless inventory_identity(downloads, path, version) == identity && valid_identity?(identity)

      result.merge('state' => MATCHED, 'gaps' => [], 'kotlin' => version, 'distribution_jar' => path, 'identity' => identity,
        'traces_sha256' => Maintenance.digest(traces), 'downloaded_artifacts_sha256' => Maintenance.digest(downloads),
        'bindings' => matched.map(&:first))
    rescue Failure, KeyError, TypeError, NoMethodError
      result
    end

    def valid_windows?(windows)
      windows.is_a?(Hash) && windows.keys.sort == COMMANDS.sort && windows.values.all? do |window|
        window.values_at('start_ns', 'end_ns').all?(Integer) && window['start_ns'].positive? && window['start_ns'] < window['end_ns'] &&
          window['events'].is_a?(Array) && window['events'].size <= MAX_EVENTS &&
          window['events'].map { |event| event['pid'] }.uniq.size == window['events'].size
      end && windows.values.sort_by { |window| window['start_ns'] }.each_cons(2).all? { |a, b| a['end_ns'] <= b['start_ns'] }
    end

    def span_binding(span, windows)
      return unless span['platform'] == 'iosSimulatorArm64' && AssessmentClasspaths.timed_native_call?(span)

      source = AssessmentLocalKlibs::TRACE_SOURCE.match(span.fetch('trace_source'))
      return unless source

      args = span.fetch('arguments')
      produce = AssessmentClasspaths.native_option_values(args, %w[-p -produce])
      operation = if produce == ['library'] && !args.include?('-generate-test-runner')
                    'library_compilation'
                  elsif produce == ['program'] && args.include?('-generate-test-runner')
                    'simulator_test_link'
                  end
      return unless operation

      first, last = span.values_at('span_start_ns', 'span_end_ns').map(&:to_i)
      commands = windows.select { |_command, window| window['start_ns'] <= first && last <= window['end_ns'] }
      return unless commands.one?

      name, window = commands.first
      args_sha = Digest::SHA256.hexdigest(args.join("\0") + "\0")
      events = window.fetch('events').select do |event|
        event['parent_pid'] == source[1].to_i && event['pid'].is_a?(Integer) && event['pid'] > 1 && event['pid'] != event['parent_pid'] &&
          event['arguments_sha256'] == args_sha && event.values_at('start_ns', 'end_ns').all?(Integer) &&
          first <= event['start_ns'] && event['start_ns'] < event['end_ns'] && event['end_ns'] <= last
      end
      return unless events.one?

      event = events.first
      [span.slice('trace_id', 'span_id', 'module').merge('command' => name, 'operation' => operation,
        'pid' => event.fetch('pid'), 'event_sha256' => Maintenance.digest(event)), event]
    end

    def inventory_identity(downloads, path, version)
      release = Regexp.escape(version)
      match = %r{\A\{(home|cache)\}/((?:Library/Caches/JetBrains/Kotlin|toolchain)/extract\.cache/[a-f0-9]{10}-kotlin-native-prebuilt-#{release}-macos-aarch64\.tar\.gz\.[a-f0-9]{6}\.d/konan/lib/kotlin-native-compiler-embeddable\.jar)\z}.match(path)
      return unless match && (match[1] == 'home' ? match[2].start_with?('Library/') : match[2].start_with?('toolchain/'))

      downloads.dig(*match.captures)
    end

    def valid_identity?(identity)
      identity.is_a?(Hash) && SHA.match?(identity['sha256'].to_s) &&
        identity['bytes'].is_a?(Integer) && identity['bytes'].between?(1, MAX_JAR_BYTES)
    end
  end
end
