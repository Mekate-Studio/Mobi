# frozen_string_literal: true

require_relative 'assessment_classpaths'

module Maintenance
  module AssessmentJvmSystemImage
    PROOF = 'android_app_jvm_system_image'
    GAP = 'android_app_jvm_system_image_bytes_unproven'
    MATCHED = 'selected_jrt_samples_match_local_system_image'
    FILES = %w[lib/modules lib/jrt-fs.jar].freeze
    COMMANDS = AssessmentAndroidResourceJar::COMMANDS
    MODULES = %w[android-app android-app_test].freeze
    MEMBER = %r{/modules/[a-z][a-z0-9.]{0,80}/[A-Za-z0-9_$/-]{1,250}\.class}
    ROW = /\A([1-9]\d{0,19})\t(android-app(?:_test)?)\t([a-f0-9]{64})\t(#{MEMBER})\t([a-f0-9]{64})\t([1-9]\d{0,6})\n\z/
    SHA = /\A[a-f0-9]{64}\z/
    module_function

    def sample(java_home)
      home = File.realpath(java_home)
      roots = { '{home}' => home }
      budget = { 'deadline' => Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10, 'bytes' => 0, 'entries' => 0 }
      files = FILES.to_h do |name|
        path = '{home}/' + name
        absolute = AssessmentClasspaths.safe_path(path, roots)
        return unless File.file?(absolute)

        result = AssessmentClasspaths.fingerprint(path, roots, budget)
        id = result['identity']
        return unless id && id['bytes'].positive? && budget.fetch('checks')[absolute] == AssessmentClasspaths.signature(absolute)

        [name, id.merge('stat_sha256' => Maintenance.digest(budget.fetch('checks').fetch(absolute).map(&:to_s)))]
      end
      return unless budget.fetch('checks').all? { |file, signature| AssessmentClasspaths.signature(file) == signature }

      { 'home_sha256' => Digest::SHA256.hexdigest(home), 'files' => files }
    rescue Failure, SystemCallError
      nil
    end

    def events(dir)
      files = Dir.children(dir).sort
      return unless files.size <= 2

      files.map do |file|
        pid = /\Acompiler-([1-9]\d{0,8})-[01]\.tsv\z/.match(file)
        return unless pid

        path = File.join(dir, file)
        BuildInputs.safe_file!(path, dir)
        body = File.binread(path, 512)
        row = ROW.match(body)
        return unless row && File.size(path) == body.bytesize

        { 'pid' => pid[1].to_i, 'time_ns' => row[1].to_i, 'compiler_module' => row[2],
          'home_sha256' => row[3], 'member' => row[4], 'sha256' => row[5], 'bytes' => row[6].to_i }
      end
    rescue Failure, SystemCallError
      nil
    end

    def capture(agent, java_home, windows)
      return {} unless agent && windows&.keys&.sort == COMMANDS.sort

      windows = windows.to_h do |name, window|
        rows = events(File.join(File.dirname(agent), 'jvm-image-' + name))
        return {} unless rows

        [name, window.merge('events' => rows)]
      end
      members = windows.values.flat_map { |window| window.fetch('events').map { |row| row.fetch('member') } }.uniq
      return {} unless members.size.between?(1, 2)

      root = File.dirname(agent)
      log = File.join(root, 'jvm-image-members.log')
      argv = [File.join(java_home, 'bin/java'), '-cp', File.join(root, 'reader.jar'), 'mobi.maintenance.MobiJvmSystemImageRead', *members]
      env = { 'PATH' => '/usr/bin:/bin', 'JAVA_HOME' => java_home, 'LANG' => 'C', 'LC_ALL' => 'C' }
      return {} unless Maintenance.run(argv, cwd: root, env: env, log: log, timeout: 10).success?

      raw = File.binread(log, 2048)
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

    def derive(capture, traces, version)
      result = { 'state' => 'incomplete', 'scope' => 'local_jrt_class_sample_per_android_app_debug_compiler_span', 'gaps' => [GAP] }
      evidence = capture.fetch(PROOF)
      image = evidence.fetch('reference_image')
      windows = evidence.fetch('windows')
      return result unless valid_image?(image) && windows.keys.sort == COMMANDS.sort && windows.values.all? do |window|
        window['before'] == image && window['after'] == image && window.values_at('start_ns', 'end_ns').all?(Integer) &&
          window['start_ns'].positive? && window['start_ns'] < window['end_ns'] && window['events'].is_a?(Array) && window['events'].size <= 2
      end
      return result unless windows.fetch(COMMANDS.first)['end_ns'] <= windows.fetch(COMMANDS.last)['start_ns']
      return result unless capture['traces_sha256'] == Maintenance.digest(traces)

      calls = capture.fetch('invocations').select { |call| call.values_at('producer', 'module', 'platform') == %w[kotlin-compilation android-app android] }
      return result unless calls.size == 2 && calls.map { |call| call['span_id'] }.uniq.size == 2

      timed_calls = BuildInputs.invocations(traces, compiler_version: version, include_arguments: true, include_timing: true)
      seen = []
      bindings = calls.map do |call|
        candidates = timed_calls.select { |candidate| candidate['span_id'] == call['span_id'] }
        span = AssessmentAndroidResourceJar.compiler_span(call, candidates, windows)
        return result unless span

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
      end
      return result unless bindings.map { |row| row['compiler_module'] }.sort == MODULES.sort && windows.values.sum { |window| window['events'].size } == seen.uniq.size

      identity = image.fetch('files').transform_values { |id| id.slice('sha256', 'bytes') }
      result.merge('state' => MATCHED, 'gaps' => [], 'image' => identity, 'bindings' => bindings.sort_by { |row| row['compiler_module'] })
    rescue Failure, KeyError, TypeError, NoMethodError
      result
    end
  end
end
