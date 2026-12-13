# frozen_string_literal: true

module Maintenance
  module AssessmentAndroidOutputs
    PATH = %r{\A\{work\}/build/artifacts/CompiledJvmArtifact/([a-z0-9][a-z0-9-]{0,79})androiddebug/kotlin-output\z}
    CACHE_READ_SPANS = ['inc: read-state', 'inc: compare-state'].freeze
    module_function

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
