# frozen_string_literal: true

require_relative 'build_inputs'

module Maintenance
  module AssessmentLocalKlibs
    COMMANDS = %w[ios-test ios-build-debug].freeze
    VERSIONS = %w[2.5.0-RC 2.5.0].freeze
    MAX_EVENTS = 24
    MAX_INPUTS = 8
    MAX_BYTES = 1024 * 1024
    TRACE_SOURCE = %r{\Abuild/logs/amper_\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}_([1-9]\d{0,8})-[1-9]\d{0,8}_(?:build|test)/telemetry/kotlin_cli_traces\.jsonl\z}
    module_function

    def capture(root, windows)
      return unless windows && (windows.keys - COMMANDS).empty?

      windows.to_h do |name, window|
        dir = File.join(root, name)
        files = Dir.children(dir).sort
        return unless files.size <= MAX_EVENTS

        events = files.map do |file|
          pid = /\Acompiler-([1-9]\d{0,8})\.tsv\z/.match(file)
          return unless pid

          path = File.join(dir, file)
          BuildInputs.safe_file!(path, dir)
          body = File.binread(path, 1024)
          return unless body.end_with?("\n") && File.size(path) == body.bytesize

          head, *rows = body.lines(chomp: true)
          header = /\A([1-9]\d{0,8})\t([1-9]\d{0,19})\t([1-9]\d{0,19})\t([a-f0-9]{64})\z/.match(head)
          return unless header && rows.size.between?(1, MAX_INPUTS)

          selections = rows.map do |line|
            row = /\A(0|[1-9]\d{0,2})\t([a-f0-9]{64})\t([1-9]\d{0,6})\z/.match(line)
            return unless row && row[1].to_i < 512 && row[3].to_i <= MAX_BYTES

            { 'argument_index' => row[1].to_i, 'sha256' => row[2], 'bytes' => row[3].to_i }
          end
          { 'pid' => pid[1].to_i, 'parent_pid' => header[1].to_i, 'start_ns' => header[2].to_i,
            'end_ns' => header[3].to_i, 'arguments_sha256' => header[4], 'inputs' => selections }
        end
        [name, window.merge('events' => events)]
      end
    rescue Failure, SystemCallError
      nil
    end

    def event_matches?(event, parent, start_ns, end_ns, digest, inputs)
      positions = inputs.map { |row| row.fetch('argument_index') }
      return false unless positions.size.between?(1, MAX_INPUTS) && positions.uniq == positions &&
        event['parent_pid'] == parent && event['pid'].is_a?(Integer) && event['pid'] > 1 && event['pid'] != parent &&
        event['arguments_sha256'] == digest && event.values_at('start_ns', 'end_ns').all?(Integer) &&
        start_ns <= event['start_ns'] && event['start_ns'] < event['end_ns'] && event['end_ns'] <= end_ns

      rows = event['inputs']
      rows.is_a?(Array) && rows.map { |row| row['argument_index'] } == positions &&
        rows.all? do |row|
          row['sha256'].to_s.match?(/\A[a-f0-9]{64}\z/) && row['bytes'].is_a?(Integer) && row['bytes'].between?(1, MAX_BYTES)
        end
    end

    def compiler_snapshots(capture, traces, producers, version)
      windows = capture['ios_local_klib_snapshots']
      return {} unless !producers.empty? && VERSIONS.include?(version) && windows.is_a?(Hash) && (windows.keys - COMMANDS).empty? &&
        windows.values.all? do |window|
          window.values_at('start_ns', 'end_ns').all?(Integer) && window['start_ns'].positive? && window['start_ns'] < window['end_ns'] &&
            window['events'].is_a?(Array) && window['events'].size <= MAX_EVENTS && window['events'].map { |event| event['pid'] }.uniq.size == window['events'].size
        end
      return {} unless windows.values.sort_by { |window| window['start_ns'] }.each_cons(2).all? { |a, b| a['end_ns'] <= b['start_ns'] }

      observed = BuildInputs.invocations(traces, compiler_version: version, include_arguments: true, include_timing: true)
      spans = observed.group_by { |span| span.fetch('span_id') }
      selections = Hash.new { |hash, key| hash[key] = [] }
      capture.fetch('invocations').each do |call|
        inputs = call.fetch('library_inputs').select { |input| AssessmentClasspaths.local_klib_path?(input.fetch('path')) }
        next if inputs.empty?

        receipt = invocation_receipt(call, spans.fetch(call.fetch('span_id')), windows, inputs)
        inputs.each_with_index do |input, index|
          if receipt
            command, span, event, operation = receipt
            proof = span.slice('trace_id', 'span_id').merge('command' => command, 'role' => input.fetch('role'),
              'option' => input.fetch('option'), 'argument_index' => input.fetch('argument_index'), 'pid' => event.fetch('pid'),
              'operation' => operation, 'receipt_sha256' => Maintenance.digest(event))
            selections[input.fetch('path')] << [proof, event.fetch('inputs').fetch(index)]
          else
            selections[input.fetch('path')] << [nil, nil]
          end
        end
      end
      producers.each_with_object({}) do |(path, producer), result|
        identity = capture.dig('inputs', path, 'identity')
        next unless identity&.fetch('kind') == 'file'

        matches = selections.fetch(path)
        next unless matches.all? { |proof, input| proof && input.slice('sha256', 'bytes') == identity.slice('sha256', 'bytes') }
        next unless matches.map { |proof, _input| proof.fetch('span_id') }.uniq.sort == producer.fetch('consumer_span_ids')

        result[path] = { 'state' => 'compiler_klib_bytes_matched', 'mechanism' => 'kotlin_native_effective_argument_read_only_snapshot',
          'identity' => identity, 'consumers' => matches.map(&:first) }
      end
    rescue Failure, KeyError, TypeError, NoMethodError
      {}
    end

    def invocation_receipt(call, spans, windows, inputs)
      return unless spans.one? && call['platform'] == 'iosSimulatorArm64' && call.fetch('input_gaps').empty?

      span = spans.first
      return unless AssessmentClasspaths.timed_native_call?(span) && span['arguments_sha256'] == call['arguments_sha256']

      args = span.fetch('arguments')
      produce = AssessmentClasspaths.native_option_values(args, %w[-p -produce])
      operation = if produce == ['library']
                    'library_compilation'
                  elsif produce == ['program'] && args.include?('-generate-test-runner')
                    'simulator_test_link'
                  end
      return unless operation && inputs.all? { |input| args.fetch(input.fetch('argument_index')) == input.fetch('option') + '=' + input.fetch('path') }

      source = TRACE_SOURCE.match(span.fetch('trace_source'))
      return unless source

      start_ns, end_ns = span.values_at('span_start_ns', 'span_end_ns').map(&:to_i)
      matches = windows.select { |_name, window| window['start_ns'] <= start_ns && end_ns <= window['end_ns'] }
      return unless matches.one?

      name, window = matches.first
      digest = Digest::SHA256.hexdigest(args.join("\0") + "\0")
      events = window.fetch('events').select { |event| event_matches?(event, source[1].to_i, start_ns, end_ns, digest, inputs) }
      [name, span, events.first, operation] if events.one?
    end
  end
end
