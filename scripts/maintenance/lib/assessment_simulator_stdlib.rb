# frozen_string_literal: true

require_relative 'assessment_local_klibs'

module Maintenance
  module AssessmentSimulatorStdlib
    GAP = 'simulator_test_link_stdlib_bytes_unproven'
    OUTPUT = '{work}/build/tasks/_shared-ios-app_linkIosSimulatorArm64TestDebug/shared-ios-app_test.kexe'
    MAX_FILES = 2048
    MAX_SOURCE_BYTES = 64 * 1024 * 1024
    MAX_CACHE_BYTES = 128 * 1024 * 1024
    MAX_RECEIPT_BYTES = 512 * 1024
    DIGEST = /\A[0-9a-f]{64}\z/
    FILE = /\Acompiler-([1-9]\d{0,8})\.tsv\z/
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
      return unless header && source && files.size <= MAX_FILES

      head = /\A([1-9]\d{0,8})\t([1-9]\d{0,19})\t([1-9]\d{0,19})\t([a-f0-9]{64})\t([a-f0-9]{64})\z/.match(header)
      return unless head

      source_path, sha, bytes, entries = source.split("\t", -1)
      return unless source.count("\t") == 3 && /\A[1-9]\d{0,3}\z/.match?(entries.to_s)

      library = byte_row([source_path, sha, bytes].join("\t"), MAX_SOURCE_BYTES)
      return unless library && entries.to_i <= MAX_FILES

      cached = files.map { |line| byte_row(line, MAX_CACHE_BYTES) }
      return if cached.any?(&:nil?)

      { 'pid' => pid, 'parent_pid' => head[1].to_i, 'start_ns' => head[2].to_i, 'end_ns' => head[3].to_i,
        'arguments_sha256' => head[4], 'link_command_sha256' => head[5],
        'stdlib' => library.merge('files' => entries.to_i), 'linker_caches' => cached }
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
        'stdlib' => stdlib, 'linker_caches' => { 'count' => cached.size, 'bytes' => cached.sum { |row| row.fetch('bytes') },
                                              'inventory_sha256' => Maintenance.digest(cached) })
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError
      result.merge('reason' => 'test_link_observation_invalid')
    end
  end
end
