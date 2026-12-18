# frozen_string_literal: true

require_relative 'assessment_android_resource_jar'

module Maintenance
  module AssessmentAndroidOutputs
    PATH = %r{\A\{work\}/build/artifacts/CompiledJvmArtifact/([a-z0-9][a-z0-9-]{0,79})androiddebug/kotlin-output\z}
    CACHE_READ_SPANS = ['inc: read-state', 'inc: compare-state'].freeze
    module_function

    MAX_RECEIPTS = 64
    MAX_RECEIPT_BYTES = 4096
    MAX_INPUTS = 16
    MAX_SNAPSHOT_BYTES = 16 * 1024 * 1024
    MAX_SNAPSHOT_ENTRIES = 2048
    ROLES = %w[classpath friend classpath,friend].freeze

    def capture(agent, windows)
      commands = AssessmentAndroidResourceJar::COMMANDS
      return unless agent && windows && windows.keys.sort == commands.sort

      commands.to_h do |name|
        dir = File.join(File.dirname(agent), 'directories-' + name)
        files = Dir.children(dir).sort
        return unless files.size <= MAX_RECEIPTS

        receipts = files.map do |file|
          pid = /\Acompiler-([1-9]\d{0,8})-(?:[0-9]|[12]\d|3[01])\.tsv\z/.match(file)
          return unless pid

          path = File.join(dir, file)
          BuildInputs.safe_file!(path, dir)
          body = File.binread(path, MAX_RECEIPT_BYTES + 1)
          return unless body.bytesize <= MAX_RECEIPT_BYTES && File.size(path) == body.bytesize && body.end_with?("\n")

          parse_receipt(body, pid[1].to_i)
        end
        return if receipts.any?(&:nil?)

        [name, windows.fetch(name).slice('start_ns', 'end_ns').merge('receipts' => receipts)]
      end
    rescue Failure, SystemCallError
      nil
    end

    def parse_receipt(body, pid)
      lines = body.lines.map { |line| line.chomp.split("\t", -1) }
      return if lines.empty? || lines.size > MAX_INPUTS || lines.any? { |line| line.size != 8 }

      sessions = lines.map { |line| line.take(3) }.uniq
      return unless sessions.one?

      compiler_module, start_ns, end_ns = sessions.first
      return unless compiler_module.match?(/\A[a-z0-9][a-z0-9_-]{0,99}\z/) &&
        [start_ns, end_ns].all? { |time| time.match?(/\A[1-9]\d{0,19}\z/) } && start_ns.to_i < end_ns.to_i

      inputs = lines.map do |_mod, _start, _end, owner, roles, sha, bytes, entries|
        return unless owner.match?(/\A[a-z0-9][a-z0-9-]{0,79}\z/) && ROLES.include?(roles) && sha.match?(/\A[a-f0-9]{64}\z/) &&
          bytes.match?(/\A[1-9]\d{0,7}\z/) && entries.match?(/\A[1-9]\d{0,3}\z/)

        path = "{work}/build/artifacts/CompiledJvmArtifact/#{owner}androiddebug/kotlin-output"
        [path, { 'roles' => roles.split(','), 'identity' => { 'kind' => 'directory', 'sha256' => sha, 'bytes' => bytes.to_i,
          'entries' => entries.to_i, 'digest_format' => AssessmentClasspaths::DIRECTORY_FORMAT } }]
      end
      return unless inputs.map(&:first).uniq.size == inputs.size &&
        inputs.sum { |_path, row| row.dig('identity', 'bytes') } <= MAX_SNAPSHOT_BYTES &&
        inputs.sum { |_path, row| row.dig('identity', 'entries') } <= MAX_SNAPSHOT_ENTRIES

      { 'pid' => pid, 'compiler_module' => compiler_module, 'start_ns' => start_ns.to_i, 'end_ns' => end_ns.to_i, 'inputs' => inputs.to_h }
    end

    def compiler_snapshots(capture, traces, producers)
      return {} if producers.empty?

      calls = capture.fetch('invocations').select { |call| call.fetch('library_inputs').any? { |input| PATH.match?(input['path']) } }
      versions = calls.map { |call| call.fetch('version') }.uniq
      return {} unless versions.one? && AssessmentAndroidResourceJar::VERSIONS.include?(versions.first)

      windows = capture['android_output_directory_snapshots']
      commands = AssessmentAndroidResourceJar::COMMANDS
      return {} unless windows.is_a?(Hash) && windows.keys.sort == commands.sort && windows.values.all? do |window|
        window.values_at('start_ns', 'end_ns').all?(Integer) && window['start_ns'].positive? && window['start_ns'] < window['end_ns'] &&
          window['receipts'].is_a?(Array) && window['receipts'].size <= MAX_RECEIPTS
      end
      return {} unless windows.fetch(commands[0]).fetch('end_ns') <= windows.fetch(commands[1]).fetch('start_ns')

      timed = BuildInputs.invocations(traces, compiler_version: versions.first, include_arguments: true, include_timing: true)
        .group_by { |span| span.fetch('span_id') }
      bindings = calls.filter_map do |call|
        scope = AssessmentAndroidResourceJar.compiler_span(call, timed.fetch(call.fetch('span_id'), []), windows)
        [scope, call] if scope
      end.group_by { |scope, _call| scope.values_at('command', 'pid', 'compiler_module') }
      matched = Hash.new { |hash, path| hash[path] = [] }
      windows.each do |command, window|
        window.fetch('receipts').group_by { |receipt| receipt.values_at('pid', 'compiler_module') }.each do |(pid, name), receipts|
          candidates = bindings.fetch([command, pid, name], [])
          next unless receipts.one? && candidates.one?

          receipt = receipts.first
          span, call = candidates.first
          start_ns, end_ns = receipt.values_at('start_ns', 'end_ns')
          next unless [start_ns, end_ns].all?(Integer) &&
            span.fetch('start_ns') <= start_ns && start_ns < end_ns && end_ns <= span.fetch('end_ns')

          expected = call.fetch('library_inputs').select { |input| PATH.match?(input.fetch('path')) }.group_by { |input| input.fetch('path') }
          observed = receipt.fetch('inputs')
          next unless expected.keys.sort == observed.keys.sort && expected.all? do |path, rows|
            observed.fetch(path).fetch('roles') == rows.map { |row| row.fetch('role') }.uniq.sort &&
              observed.fetch(path).fetch('identity') == capture.dig('inputs', path, 'identity')
          end

          expected.each_key do |path|
            matched[path] << span.slice('command', 'pid', 'compiler_module', 'trace_id', 'span_id').merge(
              'roles' => observed.fetch(path).fetch('roles'), 'receipt_sha256' => Maintenance.digest(receipt))
          end
        end
      end
      producers.filter_map do |path, producer|
        rows = matched.fetch(path, []).sort_by { |row| row.fetch('span_id') }
        next unless rows.map { |row| row.fetch('span_id') } == producer.fetch('consumer_span_ids')

        [path, { 'state' => 'compiler_directory_bytes_matched', 'mechanism' => 'verified_read_only_directory_snapshot',
          'identity' => capture.dig('inputs', path, 'identity'), 'consumers' => rows }]
      end.to_h
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError
      {}
    end

    # The caller has already checked the capture against the bound raw traces.
    def producers(calls, traces)
      selected = Hash.new { |hash, path| hash[path] = [] }
      calls.each do |call|
        call.fetch('library_inputs').each do |input|
          path = input.fetch('path')
          selected[path] << [call, input['role']] if PATH.match?(path)
        end
      end
      return {} if selected.empty?

      spans = traces.flat_map { |trace| trace.fetch('payloads') }.flat_map { |payload| payload.fetch('resourceSpans') }
        .flat_map { |resource| resource.fetch('scopeSpans') }.flat_map { |scope| scope.fetch('spans') }
      by_id = spans.group_by { |span| span['spanId'] }.filter_map { |id, rows| [id, rows.first] if rows.one? }.to_h
      children = spans.group_by { |span| [span['traceId'], span['parentSpanId']] }
      normalized = calls.group_by { |call| call.fetch('span_id') }
      claims = spans.select { |span| span['name'].to_s.start_with?('inc: run: ') }.each_with_object({}) do |span, outputs|
        output_paths(span).uniq.each do |path|
          (outputs[path] ||= []) << span if selected.key?(path)
        end
      end

      selected.filter_map do |path, consumers|
        owner = PATH.match(path)[1]
        task_name = ":#{owner}:compileAndroidDebug"
        writers = claims.fetch(path, []).reject do |run|
          run['name'] == "inc: run: #{task_name}" && cache_hit?(run, children, by_id)
        end
        next unless writers.one?

        run = writers.first
        compiler = producer(run, path, task_name, owner, by_id, children, normalized)
        next unless compiler && consumers.all? do |call, role|
          raw = by_id[call['span_id']]
          %w[classpath friend].include?(role) && android_call?(call) && observed?(raw, by_id) &&
            raw['startTimeUnixNano'].to_i >= run['endTimeUnixNano'].to_i
        end

        [path, { 'task' => task_name, 'output_path' => path, 'trace_id' => run['traceId'],
          'task_run_span_id' => run['spanId'], 'task_completed_ns' => run['endTimeUnixNano'],
          'compiler_span_id' => compiler['spanId'], 'arguments_sha256' => normalized.fetch(compiler['spanId']).first.fetch('arguments_sha256'),
          'consumer_span_ids' => consumers.map { |call, _role| call.fetch('span_id') }.uniq.sort }]
      end.to_h
    end

    def producer(run, path, task_name, owner, by_id, children, normalized)
      return unless observed?(run, by_id) && run['name'] == "inc: run: #{task_name}" &&
        attributes(run, 'status') == [{ 'stringValue' => 'NoPreviousState' }] &&
        attributes(run, 'output-files').one? && output_paths(run) == [path]

      task = by_id[run['parentSpanId']]
      return unless task && task['name'] == "task #{task_name}" && enclosed?(task, run, by_id)

      executions = children.fetch([run['traceId'], run['spanId']], []).select { |span| span['name'] == 'inc: execute' }
      return unless executions.one? && enclosed?(run, executions.first, by_id)

      execution = executions.first
      compilers = children.fetch([execution['traceId'], execution['spanId']], []).select { |span| span['name'] == 'kotlin-compilation' }
      return unless compilers.one? && enclosed?(execution, compilers.first, by_id)

      compiler = compilers.first
      calls = normalized.fetch(compiler['spanId'], [])
      compiler if calls.one? && calls.first['module'] == owner && android_call?(calls.first)
    end

    def cache_hit?(span, children, by_id)
      observed?(span, by_id) && attributes(span, 'status') == [{ 'stringValue' => 'CacheHit' }] &&
        children.fetch([span['traceId'], span['spanId']], []).all? do |child|
          CACHE_READ_SPANS.include?(child['name']) && enclosed?(span, child, by_id)
        end
    end

    def output_paths(span)
      attributes(span, 'output-files').flat_map do |value|
        Array(value.dig('arrayValue', 'values')).filter_map { |entry| entry['stringValue'] }
      end
    end

    def attributes(span, name)
      span.fetch('attributes', []).filter_map { |row| row.fetch('value') if row['key'] == name }
    end

    def android_call?(call)
      call.values_at('producer', 'platform', 'input_gaps') == ['kotlin-compilation', 'android', []]
    end

    def observed?(span, by_id)
      span && by_id[span['spanId']].equal?(span) && span['spanId'].to_s.match?(/\A(?!0{16}\z)[0-9a-f]{16}\z/) &&
        span['traceId'].to_s.match?(/\A(?!0{32}\z)[0-9a-f]{32}\z/) &&
        ['', '0', '1', 'STATUS_CODE_UNSET', 'STATUS_CODE_OK'].include?(span.dig('status', 'code').to_s) &&
        %w[startTimeUnixNano endTimeUnixNano].all? { |key| span[key].to_s.match?(/\A[1-9]\d{0,19}\z/) } &&
        span['startTimeUnixNano'].to_i < span['endTimeUnixNano'].to_i
    end

    def enclosed?(parent, child, by_id)
      observed?(parent, by_id) && observed?(child, by_id) && parent['traceId'] == child['traceId'] &&
        parent['startTimeUnixNano'].to_i <= child['startTimeUnixNano'].to_i && child['endTimeUnixNano'].to_i <= parent['endTimeUnixNano'].to_i
    end
  end
end
