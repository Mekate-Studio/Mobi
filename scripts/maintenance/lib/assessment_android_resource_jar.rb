# frozen_string_literal: true

require_relative 'build_inputs'

module Maintenance
  module AssessmentAndroidResourceJar
    SOURCES = %w[MobiResourceJarAgent.java MobiResourceJarRead.java MobiOutputDirectoryRead.java MobiLocalKlibRead.java MobiNativeStdlibTrace.java
      MobiSimulatorStdlibRead.java MobiSwiftExporterJarRead.java MobiMappedJdkRead.java MobiJvmSystemImageRead.java MobiCompilerJarRead.java MobiNativeCompilerJarRead.java].freeze
    VERSIONS = %w[2.5.0-RC 2.5.0].freeze
    MAX_BYTES = 64 * 1024
    MAX_EVENTS = 8
    SDK_EVENTS_PER_COMMAND = 64
    MAPLIBRE_JAR_LIMIT = 1024 * 1024
    MAPLIBRE_EVENTS_PER_COMMAND = 128
    MAPLIBRE_CAPTURE = 'android_maplibre_jar_reads'
    GEOJSON_CAPTURE = 'android_geojson_jar_reads'
    AAR_CAPTURE = 'android_aar_member_reads'
    AAR_MEMBER_LIMIT = 8 * 1024 * 1024
    AAR_MEMBER_EVENTS_PER_COMMAND = 128
    AAR_EVENT_LIMIT = 8192
    AAR_MEMBER_PATH = %r{\A(?:[A-Za-z0-9][A-Za-z0-9._+\-]{0,127}/){3,24}(?:classes\.jar|libs/repackaged\.jar)\z}
    CAPTURE_SCOPES = {
      resource: ['', MAX_EVENTS, MAX_EVENTS],
      sdk: ['sdk-', SDK_EVENTS_PER_COMMAND, 32],
      maplibre: ['maplibre-', MAPLIBRE_EVENTS_PER_COMMAND, 64],
      geojson: ['geojson-', MAPLIBRE_EVENTS_PER_COMMAND, 64]
    }.freeze
    TRACE_SOURCE = %r{\Abuild/logs/amper_\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}_([1-9]\d{0,8})-[1-9]\d{0,8}_(test|build|run)/telemetry/kotlin_cli_traces\.jsonl\z}
    COMMANDS = %w[android-test android-build-debug].freeze
    TRACE_COMMANDS = { 'android-test' => 'test', 'android-build-debug' => 'build' }.freeze
    module_function

    def prepare(control, java)
      return if control.match?(/[\s"'\\]/)

      tools = %w[javac jar].to_h { |name| [name, File.join(java, 'bin', name)] }
      return unless tools.values.all? { |path| File.executable?(path) }

      root = File.join(control, 'android-resource-jar')
      classes = File.join(root, 'classes')
      FileUtils.mkdir_p(classes, mode: 0o700)
      manifest = File.join(root, 'manifest')
      File.write(manifest, "Premain-Class: mobi.maintenance.MobiResourceJarAgent\nBoot-Class-Path: reader.jar\n")
      agent = File.join(root, 'agent.jar')
      compile = [tools.fetch('javac'), '--release', '25', '-d', classes, *SOURCES.map { |name| File.expand_path('../' + name, __dir__) }]
      packaging = [
        [tools.fetch('jar'), '--create', '--file', agent, '--manifest', manifest, '-C', classes, 'mobi/maintenance/MobiResourceJarAgent.class', '-C', classes, 'mobi/maintenance/MobiResourceJarAgent$1.class',
          '-C', classes, 'mobi/maintenance/MobiResourceJarAgent$2.class'],
        [tools.fetch('jar'), '--create', '--file', File.join(root, 'reader.jar'), *%w[
          MobiResourceJarRead MobiResourceJarRead$Target MobiResourceJarRead$Read MobiResourceJarRead$Index MobiResourceJarRead$CachedIndex
          MobiLocalKlibRead MobiLocalKlibRead$Identity MobiLocalKlibRead$Session MobiNativeStdlibTrace MobiNativeStdlibTrace$1
          MobiSimulatorStdlibRead MobiSimulatorStdlibRead$Session MobiSimulatorStdlibRead$Identity MobiSimulatorStdlibRead$LinkerExecutable MobiSimulatorStdlibRead$Library MobiSimulatorStdlibRead$Cached MobiSimulatorStdlibRead$Link MobiSimulatorStdlibRead$Context
          MobiOutputDirectoryRead MobiOutputDirectoryRead$FileValue MobiOutputDirectoryRead$Identity
          MobiOutputDirectoryRead$Input MobiOutputDirectoryRead$Session MobiOutputDirectoryRead$Budget
          MobiSwiftExporterJarRead MobiMappedJdkRead MobiMappedJdkRead$Identity
          MobiJvmSystemImageRead MobiJvmSystemImageRead$Scope MobiCompilerJarRead MobiCompilerJarRead$Jar MobiCompilerJarRead$Compiler
          MobiNativeCompilerJarRead MobiNativeCompilerJarRead$Session
        ].flat_map { |name| ['-C', classes, "mobi/maintenance/#{name}.class"] }]
      ]
      commands = [compile, *packaging]
      env = { 'PATH' => '/usr/bin:/bin', 'JAVA_HOME' => java, 'LANG' => 'C', 'LC_ALL' => 'C' }
      return unless commands.each_with_index.all? do |argv, index|
        Maintenance.run(argv, cwd: root, env: env, log: File.join(root, "setup-#{index}.log"), timeout: 10).success?
      end

      agent
    rescue Failure, SystemCallError
      nil
    end

    def capture(agent, windows, scope: :resource)
      return unless agent && windows && windows.keys.sort == COMMANDS.sort

      prefix, command_limit, process_limit = CAPTURE_SCOPES.fetch(scope)
      scoped = scope != :resource
      COMMANDS.to_h do |name|
        dir = File.join(File.dirname(agent), prefix + name)
        files = Dir.children(dir).sort
        return unless files.size <= command_limit

        events = files.map do |file|
          match = /\Acompiler-([1-9]\d{0,8})-(0|[1-9]\d?)\.tsv\z/.match(file)
          return unless match && match[2].to_i < process_limit

          path = File.join(dir, file)
          BuildInputs.safe_file!(path, dir)
          body = File.binread(path, 224)
          row = /\A(index|entry|cached)\t([1-9]\d{0,19})\t([a-f0-9]{64})\t([1-9]\d{0,7})(?:\t([a-z0-9][a-z0-9_-]{0,99}))?(?:\t(0|[1-9]\d?))?\n\z/.match(body)
          return unless row && File.size(path) == body.bytesize && scoped == !row[5].nil? &&
            (row[1] == 'cached' ? scoped && row[6] : row[6].nil?)

          event = { 'pid' => match[1].to_i, 'sequence' => match[2].to_i, 'type' => row[1],
            'time_ns' => row[2].to_i, 'sha256' => row[3], 'bytes' => row[4].to_i }
          event['compiler_module'] = row[5] if scoped
          event['origin_sequence'] = row[6].to_i if row[6]
          event
        end
        [name, windows.fetch(name).slice('start_ns', 'end_ns').merge('events' => events)]
      end
    rescue Failure, SystemCallError
      nil
    end

    def compiler_span(call, candidates, windows, trace_commands: TRACE_COMMANDS)
      return unless candidates.one?

      span = candidates.first
      return unless span.values_at('producer', 'module', 'arguments_sha256') == call.values_at('producer', 'module', 'arguments_sha256') &&
        span['span_id'].to_s.match?(/\A(?!0{16}\z)[a-f0-9]{16}\z/) && span['trace_id'].to_s.match?(/\A(?!0{32}\z)[a-f0-9]{32}\z/)

      times = span.values_at('span_start_ns', 'span_end_ns').map(&:to_s)
      return unless times.all? { |time| time.match?(/\A[1-9]\d{0,19}\z/) }

      start_ns, end_ns = times.map(&:to_i)
      matches = windows.select { |_name, window| window.fetch('start_ns') <= start_ns && start_ns < end_ns && end_ns <= window.fetch('end_ns') }
      return unless matches.one?

      command = matches.keys.first
      source = TRACE_SOURCE.match(span['trace_source'].to_s)
      return unless source && source[1].to_i > 1 && source[2] == trace_commands[command]

      modules = span.fetch('arguments').grep(/\A-module-name=[a-z0-9][a-z0-9_-]{0,99}\z/).map { |arg| arg.delete_prefix('-module-name=') }
      return unless modules.one? && [call.fetch('module'), call.fetch('module') + '_test'].include?(modules.first)

      span.slice('trace_id', 'span_id').merge('command' => command, 'pid' => source[1].to_i,
        'compiler_module' => modules.first, 'start_ns' => start_ns, 'end_ns' => end_ns)
    end

    def capture_aar_members(agent, windows)
      return unless agent && windows && windows.keys.sort == COMMANDS.sort

      COMMANDS.to_h do |name|
        dir = File.join(File.dirname(agent), 'aar-' + name)
        files = Dir.children(dir).sort
        return unless files.size <= AAR_EVENT_LIMIT

        members = {}; targets = {}
        files.each do |file|
          match = /\Amember-([1-9]\d{0,8})-(0|[1-9]\d{0,2})-(0|[1-9]\d?)\.tsv\z/.match(file)
          return unless match && match[2].to_i < 128 && match[3].to_i <= 32

          path = File.join(dir, file)
          BuildInputs.safe_file!(path, dir)
          body = File.binread(path, 768)
          relative, event = body.split("\t", 2)
          return unless File.size(path) == body.bytesize && relative && relative.bytesize <= 512 && AAR_MEMBER_PATH.match?(relative)

          row = /\A(index|entry|cached|unavailable|overflow)\t([1-9]\d{0,19})\t(?:([a-f0-9]{64})\t([1-9]\d{0,7})|-)\t(android-app(?:_test)?)(?:\t(\d{1,2}))?\n\z/.match(event.to_s)
          return unless row && (row[1] == 'cached' ? row[6] : row[1] == 'overflow' || row[6].nil?)

          key = match.captures.take(2)
          return unless (targets[key] ||= relative) == relative

          token = AssessmentCompilerLibraries::CACHE + relative
          observed = { 'pid' => match[1].to_i, 'sequence' => match[3].to_i, 'type' => row[1],
            'time_ns' => row[2].to_i, 'sha256' => row[3], 'bytes' => row[4]&.to_i, 'compiler_module' => row[5] }
          observed['origin_sequence'] = row[6].to_i if row[6]
          (members[token] ||= []) << observed
        end
        [name, windows.fetch(name).slice('start_ns', 'end_ns').merge('members' => members)]
      end
    rescue Failure, SystemCallError
      nil
    end

    def scoped_compiler_reads(capture, traces, identity, calls, windows, byte_limit:, event_limit:)
      return unless capture['traces_sha256'] == Maintenance.digest(traces) &&
        identity['kind'] == 'file' && identity['bytes'].is_a?(Integer) &&
        identity['bytes'].between?(1, byte_limit) && identity['sha256'].to_s.match?(/\A[a-f0-9]{64}\z/)

      versions = calls.map { |call| call.fetch('version') }.uniq
      return unless versions.one? && VERSIONS.include?(versions.first)

      return unless windows.is_a?(Hash) && windows.keys.sort == COMMANDS.sort && windows.values.all? do |window|
        window.values_at('start_ns', 'end_ns').all?(Integer) && window['start_ns'].positive? && window['start_ns'] < window['end_ns'] &&
          window['events'].is_a?(Array) && window['events'].size <= event_limit
      end

      test, build = windows.values_at(*COMMANDS)
      return unless test.fetch('end_ns') <= build.fetch('start_ns')

      timed = BuildInputs.invocations(traces, compiler_version: versions.first, include_arguments: true, include_timing: true).group_by { |span| span.fetch('span_id') }
      spans = calls.map { |call| compiler_span(call, timed.fetch(call.fetch('span_id'), []), windows) }
      return if spans.any?(&:nil?) || spans.map { |span| span.fetch('span_id') }.uniq.size != calls.size

      scopes = spans.group_by { |span| span.values_at('command', 'pid', 'compiler_module') }
      return unless scopes.values.all?(&:one?)

      events = windows.flat_map do |command, window|
        rows = window.fetch('events')
        return unless rows.group_by { |row| row.fetch('pid') }.values.all? do |process|
          ordered = process.sort_by { |row| row.fetch('sequence') }
          ordered.map { |row| row['sequence'] } == (0...ordered.size).to_a &&
            ordered.map { |row| row.fetch('time_ns') }.each_cons(2).all? { |before, after| before <= after }
        end
        by_mapping = rows.to_h { |row| [row.values_at('pid', 'sequence'), row] }
        rows.map do |row|
          span = scopes.fetch([command, *row.values_at('pid', 'compiler_module')], []).first
          return unless span && %w[index entry cached].include?(row['type']) && row['time_ns'].is_a?(Integer) &&
            row['time_ns'].between?(span.fetch('start_ns'), span.fetch('end_ns')) &&
            row.values_at('sha256', 'bytes') == identity.values_at('sha256', 'bytes')

          if row['type'] == 'cached'
            origin = by_mapping[[row.fetch('pid'), row.fetch('origin_sequence')]]
            return unless origin && origin['type'] == 'index' && origin['compiler_module'] != row['compiler_module'] &&
              origin.fetch('sequence') < row.fetch('sequence') && origin['time_ns'] <= row['time_ns']
          end
          row.merge('span_id' => span.fetch('span_id'))
        end
      end
      by_span = events.group_by { |row| row.fetch('span_id') }
      matched = spans.filter_map do |span|
        rows = by_span.fetch(span.fetch('span_id'), []).sort_by { |row| row.fetch('sequence') }
        next unless %w[index cached].include?(rows.first&.fetch('type'))

        span.slice('command', 'pid', 'compiler_module', 'trace_id', 'span_id').merge(
          'index_reads' => rows.count { |row| row['type'] == 'index' }, 'entry_reads' => rows.count { |row| row['type'] == 'entry' },
          'cached_indexes' => rows.count { |row| row['type'] == 'cached' })
      end
      { 'state' => matched.size == spans.size ? 'compiler_archive_bytes_matched' : 'incomplete',
        'mechanism' => 'kotlin_fast_jar_unlinked_read_only_mapping', 'identity' => identity,
        'selected_spans' => spans.size, 'matched_spans' => matched,
        'unmatched_span_ids' => spans.map { |span| span.fetch('span_id') } - matched.map { |span| span.fetch('span_id') },
        'evidence_sha256' => Maintenance.digest(windows) }
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError
      nil
    end

    def compiler_read(capture, traces, identity, producer)
      calls = capture.fetch('invocations').select { |call| producer.fetch('consumer_span_ids').include?(call['span_id']) }
      # This scope qualifies a single app compilation. Additional consumers
      # require independent, non-overlapping read and process bindings.
      return unless calls.one? && VERSIONS.include?(calls.first['version'])

      call = calls.first
      observed = BuildInputs.invocations(traces, compiler_version: call['version'], include_timing: true)
      spans = observed.select { |span| span['span_id'] == call['span_id'] }
      return unless spans.one?

      span = spans.first
      return unless span.values_at('producer', 'module', 'arguments_sha256') == call.values_at('producer', 'module', 'arguments_sha256')
      start_ns, end_ns = span.values_at('span_start_ns', 'span_end_ns').map(&:to_s)
      return unless start_ns.match?(/\A[1-9]\d{0,19}\z/) && end_ns.match?(/\A[1-9]\d{0,19}\z/) &&
        start_ns.to_i < end_ns.to_i && span['trace_id'].to_s.match?(/\A(?!0{32}\z)[a-f0-9]{32}\z/) &&
        span['span_id'].to_s.match?(/\A(?!0{16}\z)[a-f0-9]{16}\z/)

      windows = capture['android_resource_jar_reads']
      return unless windows.is_a?(Hash) && windows.keys.sort == COMMANDS.sort && windows.values.all? do |window|
        window.values_at('start_ns', 'end_ns').all?(Integer) && window['start_ns'].positive? && window['start_ns'] < window['end_ns'] &&
          window['events'].is_a?(Array) && window['events'].size <= MAX_EVENTS
      end

      test, build = windows.values_at(*COMMANDS)
      return unless test.fetch('end_ns') <= build.fetch('start_ns')

      matches = windows.select { |_name, window| window['start_ns'] <= start_ns.to_i && end_ns.to_i <= window['end_ns'] }
      return unless matches.one? && (windows.keys - matches.keys).all? { |name| windows.fetch(name).fetch('events').empty? }

      command, window = matches.first
      source = TRACE_SOURCE.match(span['trace_source'].to_s)
      return unless source && source[1].to_i > 1 && source[2] == TRACE_COMMANDS[command]

      events = window.fetch('events').sort_by { |row| row.fetch('sequence') }
      return unless events.count { |row| row['type'] == 'index' } == 1 && events.map { |row| row['sequence'] } == (0...events.size).to_a &&
        events.all? do |row|
          %w[index entry].include?(row['type']) && row['pid'] == source[1].to_i &&
            row['bytes'].is_a?(Integer) && row['bytes'].between?(1, MAX_BYTES) &&
            row.values_at('sha256', 'bytes') == identity.values_at('sha256', 'bytes') &&
            row['time_ns'].is_a?(Integer) && row['time_ns'].between?(start_ns.to_i, end_ns.to_i)
        end

      return unless events.first['type'] == 'index' && events.map { |row| row['time_ns'] }.each_cons(2).all? { |before, after| before <= after }

      { 'state' => 'compiler_archive_bytes_matched', 'mechanism' => 'kotlin_fast_jar_unlinked_read_only_mapping',
        'command' => command, 'pid' => source[1].to_i, 'trace_id' => span.fetch('trace_id'), 'span_id' => span.fetch('span_id'),
        'identity' => identity, 'evidence_sha256' => Maintenance.digest(window),
        'index_reads' => 1, 'entry_reads' => events.size - 1 }
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError
      nil
    end
  end
end
