# frozen_string_literal: true

require_relative 'assessment_local_klibs'

module Maintenance
  module AssessmentSimulatorStdlib
    GAP = 'simulator_test_link_stdlib_bytes_unproven'
    PLATFORM_GAP = 'simulator_test_link_platform_klib_bytes_unproven'
    LINKER_GAP = 'simulator_test_link_executable_bytes_unproven'
    LINKER_MATCHED = 'simulator_test_link_executable_bytes_matched'
    XCODE_LINKER = '{developer}/Toolchains/XcodeDefault.xctoolchain/usr/bin/ld'
    MAX_LINKER_BYTES = 16 * 1024 * 1024
    MAX_OUTPUT_BYTES = 128 * 1024 * 1024
    PLATFORM_ROOT = 'platform/ios_simulator_arm64'
    PLATFORM_NAME = /\Aorg\.jetbrains\.kotlin\.native\.platform\.[A-Za-z0-9_]{1,80}\z/
    MAX_PLATFORMS = 256
    MAX_PLATFORM_FILES = 8192
    OUTPUT = '{work}/build/tasks/_shared-ios-app_linkIosSimulatorArm64TestDebug/shared-ios-app_test.kexe'
    MAX_FILES = 2048
    MAX_SOURCE_BYTES = 64 * 1024 * 1024
    MAX_CACHE_BYTES = 128 * 1024 * 1024
    MAX_RECEIPT_BYTES = 512 * 1024
    DIGEST = /\A[0-9a-f]{64}\z/
    FILE = /\Acompiler-([1-9]\d{0,8})\.tsv\z/
    BUNDLED_PROOF = 'native_bundled_library_inputs'
    PATH = %r{\A\{(?:home|cache|work)\}/[A-Za-z0-9_./+@-]+\z}
    module_function

    def capture(directory, window)
      return unless window

      names = Dir.children(directory)
      return unless names.one? && (match = FILE.match(names.first))

      path = File.join(directory, names.first)
      BuildInputs.safe_file!(path, directory)
      body = File.binread(path, MAX_RECEIPT_BYTES + 1)
      return unless body.bytesize <= MAX_RECEIPT_BYTES && File.size(path) == body.bytesize && body.end_with?("\n")

      event = parse(body, match[1].to_i)
      window.merge('event' => event) if event
    rescue Failure, SystemCallError
      nil
    end

    def parse(body, pid)
      header, source, *files = body.lines(chomp: true)
      return unless header && source && files.size <= MAX_FILES + MAX_PLATFORMS + 3

      head = /\A([1-9]\d{0,8})\t([1-9]\d{0,19})\t([1-9]\d{0,19})\t([a-f0-9]{64})\t([a-f0-9]{64})\z/.match(header)
      library = library_row(source)
      return unless head && library

      linker_rows, files = files.partition { |line| line.start_with?('linker-executable-') }
      output_rows, files = files.partition { |line| line.start_with?("link-output\t") }
      platforms, archives = files.partition { |line| line.start_with?("platform-source\t") }
      platform_cache, stdlib_cache = archives.partition { |line| line.start_with?("platform-cache\t") }
      return if platforms.size > MAX_PLATFORMS || archives.size > MAX_FILES

      cached = stdlib_cache.map { |line| byte_row(line, MAX_CACHE_BYTES) }
      selected = platforms.map { |line| library_row(line.delete_prefix("platform-source\t")) }
      linked = platform_cache.map do |line|
        owner, input = line.delete_prefix("platform-cache\t").split("\t", 2)
        row = input && byte_row(input, MAX_CACHE_BYTES)
        row.merge('owner' => owner) if row && PLATFORM_NAME.match?(owner.to_s)
      end
      return if [cached, selected, linked].any? { |rows| rows.any?(&:nil?) }

      event = { 'pid' => pid, 'parent_pid' => head[1].to_i, 'start_ns' => head[2].to_i, 'end_ns' => head[3].to_i,
        'arguments_sha256' => head[4], 'link_command_sha256' => head[5],
        'stdlib' => library, 'linker_caches' => cached }
      event.merge!('platform_libraries' => selected, 'platform_linker_caches' => linked) unless selected.empty? && linked.empty?
      linker = linker_rows.size == 2 && linker_observations(linker_rows)
      event['linker_executable'] = linker if linker
      output = output_row(output_rows.first) if output_rows.one?
      event['link_output'] = output if output
      event
    end

    def capture_bundled(directory, windows)
      return unless windows && windows.keys.sort == AssessmentLocalKlibs::COMMANDS.sort

      windows.to_h do |name, window|
        root = File.join(directory, name)
        paths = Dir.children(root).sort
        return unless paths.size <= AssessmentLocalKlibs::MAX_EVENTS

        events = paths.map do |path|
          pid = FILE.match(path)
          return unless pid

          path = File.join(root, path)
          BuildInputs.safe_file!(path, root)
          body = File.binread(path, MAX_RECEIPT_BYTES + 1)
          return unless body.bytesize <= MAX_RECEIPT_BYTES && File.size(path) == body.bytesize && body.end_with?("\n")

          header, stdlib, *platforms = body.lines(chomp: true)
          parts = /\A([1-9]\d{0,8})\t([1-9]\d{0,19})\t([1-9]\d{0,19})\t([a-f0-9]{64})\t([1-9]\d{0,2})\z/.match(header.to_s)
          return unless parts && stdlib && platforms.size <= MAX_PLATFORMS

          libraries = [stdlib, *platforms].map { |line| library_row(line) }
          return if libraries.any?(&:nil?) || libraries.map { |row| row.fetch('path') }.uniq.size != libraries.size

          { 'pid' => pid[1].to_i, 'parent_pid' => parts[1].to_i, 'start_ns' => parts[2].to_i, 'end_ns' => parts[3].to_i,
            'arguments_sha256' => parts[4], 'graphs' => parts[5].to_i, 'libraries' => libraries }
        end
        [name, window.merge('events' => events)]
      end
    rescue Failure, KeyError, SystemCallError
      nil
    end

    def bundled_coverage(capture, jar_proof)
      windows = capture[BUNDLED_PROOF]
      jar_windows = capture['native_compiler_defining_jar']
      incomplete = { 'state' => 'incomplete', 'bindings' => [] }
      return incomplete unless windows && jar_windows && jar_proof['state'] == AssessmentNativeCompilerJar::MATCHED &&
        windows.keys.sort == jar_windows.keys.sort

      prefix = jar_proof.fetch('distribution_jar').delete_suffix('/konan/lib/kotlin-native-compiler-embeddable.jar')
      expected = jar_proof.fetch('bindings')
      matches = expected.filter_map do |binding|
        command, pid = binding.values_at('command', 'pid')
        window = windows.fetch(command)
        event = window.fetch('events').find { |row| row['pid'] == pid }
        jars = jar_windows.fetch(command).fetch('events')
        jar = jars.find { |row| row['pid'] == pid && Maintenance.digest(row) == binding['event_sha256'] }
        next unless event && jar && window.values_at('start_ns', 'end_ns') == jar_windows.fetch(command).values_at('start_ns', 'end_ns') &&
          event.values_at('parent_pid', 'arguments_sha256') == jar.values_at('parent_pid', 'arguments_sha256') &&
          [window['start_ns'], jar['start_ns'], event['start_ns'], jar['end_ns'], event['end_ns'], window['end_ns']].each_cons(2).all? { |a, b| a <= b }

        stdlib, *platforms = event.fetch('libraries')
        next unless stdlib['path'] == prefix + '/klib/common/stdlib' && platforms.all? do |row|
          row['path'].start_with?(prefix + '/klib/' + PLATFORM_ROOT + '/') && PLATFORM_NAME.match?(File.basename(row['path']))
        end

        binding.slice('span_id', 'command', 'operation').merge('graphs' => event['graphs'], 'libraries' => event['libraries'].size,
          'receipt_sha256' => Maintenance.digest(event))
      end
      { 'state' => matches.size == expected.size && expected.any? ? 'complete' : 'incomplete',
        'expected_spans' => expected.size, 'bindings' => matches }
    rescue KeyError, TypeError, NoMethodError, ArgumentError
      incomplete
    end

    def linker_observations(rows)
      %w[before after].zip(rows).to_h do |stage, row|
        match = /\Alinker-executable-#{stage}\t([1-9]\d{0,19})\t#{Regexp.escape(XCODE_LINKER)}\t([0-9a-f]{64})\t([1-9]\d{0,7})\z/.match(row)
        return unless match && match[3].to_i <= MAX_LINKER_BYTES

        [stage, { 'observed_at_ns' => match[1].to_i, 'path' => XCODE_LINKER, 'sha256' => match[2], 'bytes' => match[3].to_i }]
      end
    end

    def output_row(line)
      match = /\Alink-output\t([1-9]\d{0,19})\t(.+)\z/.match(line)
      return unless match

      bytes = byte_row(match[2], MAX_OUTPUT_BYTES)
      bytes.merge('observed_at_ns' => match[1].to_i) if bytes && bytes['path'] == OUTPUT
    end

    def library_row(line)
      return unless line.count("\t") == 3

      path, sha, bytes, files = line.split("\t", -1)
      identity = byte_row([path, sha, bytes].join("\t"), MAX_SOURCE_BYTES)
      identity.merge('files' => files.to_i) if identity && /\A[1-9]\d{0,3}\z/.match?(files) && files.to_i <= MAX_PLATFORM_FILES
    end

    def byte_row(line, max)
      match = /\A([^\t]+)\t([a-f0-9]{64})\t([1-9]\d{0,8})\z/.match(line)
      return unless match && token_path?(match[1]) && match[3].to_i <= max

      { 'path' => match[1], 'sha256' => match[2], 'bytes' => match[3].to_i }
    end

    def token_path?(path)
      path.is_a?(String) && path.bytesize <= 512 && PATH.match?(path) && (path.split('/') & %w[. ..]).empty? && !path.include?('//')
    end

    def valid_bytes?(row, maximum)
      row.is_a?(Hash) && token_path?(row['path']) && DIGEST.match?(row['sha256'].to_s) &&
        row['bytes'].is_a?(Integer) && row['bytes'].between?(1, maximum)
    end

    def archive_inventory(rows)
      { 'count' => rows.size, 'bytes' => rows.sum { |row| row.fetch('bytes') }, 'inventory_sha256' => Maintenance.digest(rows) }
    end

    def stdlib_path?(path, version)
      path.match?(%r{\A\{(?:cache|home)\}/(?:Library/Caches/JetBrains/Kotlin/)?extract\.cache/[a-z0-9]+-kotlin-native-prebuilt-#{Regexp.escape(version)}-macos-aarch64[A-Za-z0-9.-]*\.d/klib/common/stdlib\z})
    end

    def test_link?(span)
      args = span.fetch('arguments')
      span.values_at('producer', 'module', 'platform') == %w[konanc shared-ios-app iosSimulatorArm64] &&
        (%w[-produce=program -generate-test-runner -module-name=shared-ios-app_test] + ["-output=#{OUTPUT}"] - args).empty?
    end

    def derive(capture, traces, version)
      result = { 'scope' => 'ios_simulator_arm64_test_executable_stdlib', 'state' => 'incomplete' }
      window = capture['ios_simulator_test_stdlib']
      return result.merge('reason' => 'test_link_observation_missing') unless window && traces && AssessmentLocalKlibs::VERSIONS.include?(version) &&
        capture['traces_sha256'] == Maintenance.digest(traces)

      spans = BuildInputs.invocations(traces, compiler_version: version, include_arguments: true, include_timing: true)
      links = spans.select { |span| test_link?(span) }
      return result.merge('reason' => 'test_link_invocation_unbound') unless links.one?

      span = links.first
      source = AssessmentLocalKlibs::TRACE_SOURCE.match(span.fetch('trace_source'))
      event = window.fetch('event')
      arguments = Digest::SHA256.hexdigest(span.fetch('arguments').join("\0") + "\0")
      start_ns, end_ns = span.values_at('span_start_ns', 'span_end_ns').map(&:to_i)
      return result.merge('reason' => 'test_link_observation_unbound') unless source &&
        event['parent_pid'] == source[1].to_i && event['pid'].is_a?(Integer) && event['pid'] > 1 &&
        event['pid'] != event['parent_pid'] && event['arguments_sha256'] == arguments && DIGEST.match?(event['link_command_sha256'].to_s) &&
        [window['start_ns'], window['end_ns'], event['start_ns'], event['end_ns']].all?(Integer) &&
        window['start_ns'].positive? && window['start_ns'] <= start_ns && start_ns <= event['start_ns'] &&
        event['start_ns'] < event['end_ns'] && event['end_ns'] <= end_ns && end_ns <= window['end_ns']

      stdlib = event.fetch('stdlib')
      cached = event.fetch('linker_caches')
      return result.merge('reason' => 'stdlib_or_cache_identity_unbound') unless valid_bytes?(stdlib, MAX_SOURCE_BYTES) &&
        stdlib_path?(stdlib['path'], version) && stdlib['files'].is_a?(Integer) && stdlib['files'].between?(1, MAX_FILES) &&
        cached.is_a?(Array) && cached.size <= MAX_FILES && cached.all? do |row|
          valid_bytes?(row, MAX_CACHE_BYTES) && row['path'].end_with?('.a', '.dylib')
        end
      return result.merge('reason' => 'stdlib_or_cache_identity_unbound') unless cached.map { |row| row.fetch('path') }.uniq.size == cached.size &&
        cached.sum { |row| row.fetch('bytes') } <= MAX_CACHE_BYTES

      result.merge('state' => 'test_link_stdlib_bytes_matched', 'version' => version, 'command' => 'ios-test',
        'span_id' => span.fetch('span_id'), 'trace_id' => span.fetch('trace_id'), 'receipt_sha256' => Maintenance.digest(event),
        'stdlib' => stdlib, 'linker_caches' => archive_inventory(cached))
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError
      result.merge('reason' => 'test_link_observation_invalid')
    end

    def derive_linker(capture, bound_link)
      result = { 'scope' => 'ios_simulator_arm64_test_link_xcode_executable', 'state' => 'incomplete', 'gaps' => [LINKER_GAP] }
      return result.merge('reason' => 'test_link_observation_unbound') unless bound_link['state'] == 'test_link_stdlib_bytes_matched'

      event = capture.fetch('ios_simulator_test_stdlib').fetch('event')
      return result.merge('reason' => 'test_link_observation_unbound') unless Maintenance.digest(event) == bound_link['receipt_sha256']

      linker = event.fetch('linker_executable', {})
      before, after = linker.values_at('before', 'after')
      return result.merge('reason' => 'linker_executable_observation_missing') unless before && after

      identity = before.slice('path', 'sha256', 'bytes')
      return result.merge('reason' => 'linker_executable_identity_unbound') unless identity == after.slice('path', 'sha256', 'bytes') &&
        identity['path'] == XCODE_LINKER && DIGEST.match?(identity['sha256'].to_s) &&
        identity['bytes'].is_a?(Integer) && identity['bytes'].between?(1, MAX_LINKER_BYTES)

      first, last = [before, after].map { |observation| observation['observed_at_ns'] }
      return result.merge('reason' => 'linker_executable_timing_unbound') unless first.is_a?(Integer) && last.is_a?(Integer) &&
        event['start_ns'] <= first && first < last && last <= event['end_ns']

      result.merge(bound_link.slice('version', 'command', 'span_id', 'trace_id', 'receipt_sha256'),
        'state' => LINKER_MATCHED, 'gaps' => [], 'pid' => event.fetch('pid'),
        'link_command_sha256' => event.fetch('link_command_sha256'), 'before' => before, 'after' => after)
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError
      result.merge('reason' => 'linker_executable_observation_invalid')
    end

    def derive_platforms(capture, bound_link)
      result = { 'scope' => 'ios_simulator_arm64_test_executable_platform_klibs', 'state' => 'incomplete' }
      return result.merge('reason' => 'test_link_observation_unbound') unless bound_link['state'] == 'test_link_stdlib_bytes_matched'

      event = capture.fetch('ios_simulator_test_stdlib').fetch('event')
      return result.merge('reason' => 'platform_observation_missing') unless Maintenance.digest(event) == bound_link['receipt_sha256']

      libraries, caches = event.values_at('platform_libraries', 'platform_linker_caches')
      return result.merge('reason' => 'platform_observation_missing') unless libraries.is_a?(Array) && libraries.size.between?(1, MAX_PLATFORMS) &&
        caches.is_a?(Array) && caches.size <= MAX_FILES

      root = bound_link.fetch('stdlib').fetch('path').delete_suffix('common/stdlib') + PLATFORM_ROOT
      names = libraries.filter_map do |row|
        next unless valid_bytes?(row, MAX_SOURCE_BYTES) && row['files'].is_a?(Integer) &&
          row['files'].between?(1, MAX_PLATFORM_FILES) && row['path'].start_with?(root + '/')

        name = row['path'].delete_prefix(root + '/')
        name if PLATFORM_NAME.match?(name)
      end
      source_bytes = libraries.sum { |row| row.fetch('bytes') }
      source_files = libraries.sum { |row| row.fetch('files') }
      return result.merge('reason' => 'platform_klib_identities_unbound') unless names.size == libraries.size && names.uniq == names &&
        source_bytes <= MAX_SOURCE_BYTES && source_files <= MAX_PLATFORM_FILES

      other = event.fetch('linker_caches')
      return result.merge('reason' => 'platform_cache_identities_unbound') unless caches.all? do |row|
        valid_bytes?(row, MAX_CACHE_BYTES) && row['path'].end_with?('.a', '.dylib') && names.include?(row['owner'])
      end
      paths = (other + caches).map { |row| row.fetch('path') }
      cache_inventory = archive_inventory(caches)
      return result.merge('reason' => 'platform_cache_identities_unbound') unless paths.size <= MAX_FILES && paths.uniq == paths &&
        cache_inventory.fetch('bytes') + bound_link.fetch('linker_caches').fetch('bytes') <= MAX_CACHE_BYTES

      result.merge(bound_link.slice('version', 'command', 'span_id', 'trace_id', 'receipt_sha256'),
        'state' => 'test_link_platform_klib_bytes_matched',
        'platform_libraries' => archive_inventory(libraries).merge('files' => source_files),
        'linker_caches' => cache_inventory.merge('owners' => caches.map { |row| row.fetch('owner') }.uniq.size))
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError
      result.merge('reason' => 'platform_observation_invalid')
    end
  end
end
