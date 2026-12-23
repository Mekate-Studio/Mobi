# frozen_string_literal: true

require_relative 'assessment_classpaths'
require_relative 'assessment_swift_exporter_classpath'

module Maintenance
  module AssessmentJvmSystemImage
    PROOF = 'android_app_jvm_system_image'
    GAP = 'android_app_jvm_system_image_bytes_unproven'
    SHARED_PROOF = 'shared_android_jvm_system_image'
    SHARED_GAP = 'shared_android_jvm_system_image_bytes_unproven'
    EXPORTER_PROOF = 'swift_exporter_jvm_system_image'
    EXPORTER_GAP = 'swift_exporter_jvm_system_image_bytes_unproven'
    EXPORTER_COMMANDS = AssessmentLocalKlibs::COMMANDS
    EXPORTER_TRACE_COMMANDS = EXPORTER_COMMANDS.to_h { |name| [name, 'run'] }.freeze
    MATCHED = 'selected_jrt_samples_match_local_system_image'
    FILES = %w[lib/modules lib/jrt-fs.jar].freeze
    COMMANDS = AssessmentAndroidResourceJar::COMMANDS
    MODULES = %w[android-app android-app_test].freeze
    SHARED_TEST_MODULES = %w[shared-core shared-di shared-feature-home shared-feature-nearby-vehicle-map].freeze
    SHARED_MODULES = (SHARED_TEST_MODULES + ['shared-ui-home'] + SHARED_TEST_MODULES.map { |name| name + '_test' }).freeze
    EXPORTER_MODULE = AssessmentSwiftExporterClasspath::MODULE
    ANDROID_MODULES = (MODULES + SHARED_MODULES).freeze
    CAPTURED_MODULES = Regexp.union(ANDROID_MODULES + [EXPORTER_MODULE])
    MEMBER = %r{/modules/[a-z][a-z0-9.]{0,80}/[A-Za-z0-9_$/-]{1,250}\.class}
    COMPILER_JAR = /kotlin-compiler-embeddable-2\.5\.0(?:-RC)?\.jar/
    ROW = /\A([1-9]\d{0,19})\t(#{CAPTURED_MODULES})\t([a-f0-9]{64})\t(#{MEMBER})\t([a-f0-9]{64})\t([1-9]\d{0,6})(?:\t(#{COMPILER_JAR})\t([a-f0-9]{64})\t([1-9]\d{0,7}))?\n\z/
    SHA = /\A[a-f0-9]{64}\z/
    module_function

    def sample(java_home, files: FILES, file_keys: false)
      home = File.realpath(java_home)
      roots = { '{home}' => home }
      budget = { 'deadline' => Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10, 'bytes' => 0, 'entries' => 0 }
      images = files.to_h do |name|
        path = '{home}/' + name
        absolute = AssessmentClasspaths.safe_path(path, roots)
        return unless File.file?(absolute)

        result = AssessmentClasspaths.fingerprint(path, roots, budget)
        id = result['identity']
        return unless id && id['bytes'].positive? && budget.fetch('checks')[absolute] == AssessmentClasspaths.signature(absolute)

        signature = budget.fetch('checks').fetch(absolute)
        id = id.merge('stat_sha256' => Maintenance.digest(signature.map(&:to_s)))
        id = id.merge('device' => signature[0], 'inode' => signature[1]) if file_keys
        [name, id]
      end
      return unless budget.fetch('checks').all? { |file, signature| AssessmentClasspaths.signature(file) == signature }

      { 'home_sha256' => Digest::SHA256.hexdigest(home), 'files' => images }
    rescue Failure, SystemCallError
      nil
    end

    def events(dir, limit:)
      files = Dir.children(dir).sort
      return unless files.size <= limit

      files.map do |file|
        pid = /\Acompiler-([1-9]\d{0,8})-(0|[1-9]\d?)\.tsv\z/.match(file)
        return unless pid && pid[2].to_i < limit

        path = File.join(dir, file)
        BuildInputs.safe_file!(path, dir)
        body = File.binread(path, 512)
        row = ROW.match(body)
        return unless row && File.size(path) == body.bytesize

        event = { 'pid' => pid[1].to_i, 'time_ns' => row[1].to_i, 'compiler_module' => row[2],
          'home_sha256' => row[3], 'member' => row[4], 'sha256' => row[5], 'bytes' => row[6].to_i }
        event['compiler_jar'] = { 'name' => row[7], 'sha256' => row[8], 'bytes' => row[9].to_i } if row[7]
        event
      end
    rescue Failure, SystemCallError
      nil
    end

    def capture_android(agent, java_home, windows)
      captured = capture(agent, java_home, windows, modules: ANDROID_MODULES)
      { PROOF => MODULES, SHARED_PROOF => SHARED_MODULES }.transform_values do |modules|
        next {} if captured.empty?

        filtered = captured.fetch('windows').transform_values do |window|
          window.merge('events' => window.fetch('events').select { |event| modules.include?(event.fetch('compiler_module')) })
        end
        members = filtered.values.flat_map { |window| window.fetch('events').map { |event| event.fetch('member') } }.uniq
        captured.merge('windows' => filtered, 'references' => captured.fetch('references').slice(*members))
      end
    end

    def capture(agent, java_home, windows, modules:, commands: COMMANDS)
      return {} unless agent && windows&.keys&.sort == commands.sort

      windows = windows.to_h do |name, window|
        rows = events(File.join(File.dirname(agent), 'jvm-image-' + name), limit: modules.size)
        return {} unless rows && rows.all? { |event| modules.include?(event.fetch('compiler_module')) }

        [name, window.merge('events' => rows)]
      end
      observed = windows.values.flat_map { |window| window.fetch('events') }
      return {} unless observed.size.between?(1, modules.size)

      members = observed.map { |row| row.fetch('member') }.uniq

      root = File.dirname(agent)
      log = File.join(root, 'jvm-image-members-' + commands.first + '.log')
      argv = [File.join(java_home, 'bin/java'), '-cp', File.join(root, 'reader.jar'), 'mobi.maintenance.MobiJvmSystemImageRead', *members]
      env = { 'PATH' => '/usr/bin:/bin', 'JAVA_HOME' => java_home, 'LANG' => 'C', 'LC_ALL' => 'C' }
      return {} unless Maintenance.run(argv, cwd: root, env: env, log: log, timeout: 10).success?

      raw = File.binread(log, modules.size * 512)
      return {} unless raw.bytesize == File.size(log)

      references = raw.lines.to_h do |line|
        part = /\A(#{MEMBER})\t([a-f0-9]{64})\t([1-9]\d{0,6})\n\z/.match(line)
        return {} unless part

        [part[1], { 'sha256' => part[2], 'bytes' => part[3].to_i }]
      end
      return {} unless raw.lines.size == members.size && references.keys.sort == members.sort

      { 'windows' => windows, 'references' => references, 'reference_image' => sample(java_home) }
    rescue Failure, SystemCallError
      {}
    end

    def valid_image?(image)
      image.is_a?(Hash) && SHA.match?(image['home_sha256'].to_s) && image['files'].is_a?(Hash) &&
        image['files'].keys.sort == FILES.sort && image['files'].values.all? do |id|
          id['kind'] == 'file' && SHA.match?(id['sha256'].to_s) && SHA.match?(id['stat_sha256'].to_s) &&
            id['bytes'].is_a?(Integer) && id['bytes'].between?(1, AssessmentClasspaths::MAX_FILE)
        end
    end

    def derive(capture, traces, version, proof: PROOF)
      exporter = proof == EXPORTER_PROOF
      commands = exporter ? EXPORTER_COMMANDS : COMMANDS
      trace_commands = exporter ? EXPORTER_TRACE_COMMANDS : AssessmentAndroidResourceJar::TRACE_COMMANDS
      modules, scope, gap = case proof
                           when EXPORTER_PROOF
                             [[EXPORTER_MODULE], 'local_jrt_class_sample_for_swift_exporter_compile_jvm', EXPORTER_GAP]
                           when SHARED_PROOF
                             [SHARED_MODULES, 'local_jrt_class_sample_per_shared_android_compiler_span', SHARED_GAP]
                           else
                             [MODULES, 'local_jrt_class_sample_per_android_app_debug_compiler_span', GAP]
                           end
      platform = exporter ? 'jvm' : 'android'
      target_modules = modules.map { |name| name.delete_suffix('_test') }.uniq
      result = { 'state' => 'incomplete', 'scope' => scope, 'gaps' => [gap] }
      evidence = capture.fetch(proof)
      image = evidence.fetch('reference_image')
      windows = evidence.fetch('windows')
      return result unless valid_image?(image) && windows.keys.sort == commands.sort && windows.values.all? do |window|
        window['before'] == image && window['after'] == image && window.values_at('start_ns', 'end_ns').all?(Integer) &&
          window['start_ns'].positive? && window['start_ns'] < window['end_ns'] && window['events'].is_a?(Array) && window['events'].size <= modules.size
      end
      return result unless windows.fetch(commands.first)['end_ns'] <= windows.fetch(commands.last)['start_ns']
      return result unless capture['traces_sha256'] == Maintenance.digest(traces)

      calls = capture.fetch('invocations').select do |call|
        call.values_at('producer', 'platform') == ['kotlin-compilation', platform] && target_modules.include?(call['module'])
      end
      return result unless calls.size == modules.size && calls.map { |call| call['span_id'] }.uniq.size == modules.size

      timed_calls = BuildInputs.invocations(traces, compiler_version: version, include_arguments: true, include_timing: true)
      seen = []
      bindings = calls.map do |call|
        candidates = timed_calls.select { |candidate| candidate['span_id'] == call['span_id'] }
        span = AssessmentAndroidResourceJar.compiler_span(call, candidates, windows, trace_commands: trace_commands)
        return result unless span
        if exporter
          task = AssessmentSwiftExporterClasspath.compiler_task_span(call, traces)
          return result unless task && task.values_at('traceId', 'spanId') == span.values_at('trace_id', 'span_id')
        end

        controls = call.fetch('input_controls').select { |control| control['option'] == '-jdk-home' }
        return result unless controls.one? && controls.first['value_sha256'] == image['home_sha256']

        window = windows.fetch(span['command'])
        observed = window['events'].select do |event|
          event.values_at('pid', 'compiler_module', 'home_sha256') == span.values_at('pid', 'compiler_module') + [image['home_sha256']] &&
            event['time_ns'].is_a?(Integer) && event['time_ns'].between?(span['start_ns'], span['end_ns'])
        end
        return result unless observed.one?

        event = observed.first
        member = event['member']
        id = event.slice('sha256', 'bytes')
        return result unless /\A#{MEMBER}\z/.match?(member.to_s) && SHA.match?(id['sha256'].to_s) &&
          id['bytes'].is_a?(Integer) && id['bytes'].between?(1, 1024 * 1024) && id == evidence.fetch('references')[member]

        seen << event
        span.slice('span_id', 'trace_id', 'command', 'compiler_module').merge('member' => member, 'identity' => id)
          .merge(event.slice('compiler_jar'))
      end
      return result unless bindings.map { |row| row['compiler_module'] }.sort == modules.sort && windows.values.sum { |window| window['events'].size } == seen.uniq.size

      identity = image.fetch('files').transform_values { |id| id.slice('sha256', 'bytes') }
      result.merge('state' => MATCHED, 'gaps' => [], 'image' => identity, 'bindings' => bindings.sort_by { |row| row['compiler_module'] })
    rescue Failure, KeyError, TypeError, NoMethodError
      result
    end
  end
end
