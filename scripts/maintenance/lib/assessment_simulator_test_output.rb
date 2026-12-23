# frozen_string_literal: true

require_relative 'assessment_classpaths'
require_relative 'assessment_simulator_stdlib'

module Maintenance
  module AssessmentSimulatorTestOutput
    PROOF = 'simulator_test_executable_output'
    GAP = 'simulator_test_executable_output_bytes_unproven'
    MATCHED = 'simulator_test_executable_output_bytes_matched'
    OUTPUT = AssessmentSimulatorStdlib::OUTPUT
    MAX_BYTES = AssessmentSimulatorStdlib::MAX_OUTPUT_BYTES
    TASK = 'task :shared-ios-app:linkIosSimulatorArm64TestDebug'
    INCREMENTAL_TASK = 'inc: run: :shared-ios-app:linkIosSimulatorArm64TestDebug'
    EXECUTE = 'inc: execute'
    COMMANDS = %w[ios-test ios-build-debug].freeze
    STATUSES = %w[NoPreviousState CacheHit].freeze
    SHA = /\A[a-f0-9]{64}\z/
    module_function

    def snapshot(work)
      path = File.join(work, OUTPUT.delete_prefix('{work}/'))
      return unless File.lstat(path).file? && File.executable?(path)

      budget = { 'deadline' => Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10, 'bytes' => 0, 'entries' => 0, 'max_file' => MAX_BYTES }
      result = AssessmentClasspaths.fingerprint(OUTPUT, { '{work}' => work }, budget)
      identity = result['identity']
      identity.slice('sha256', 'bytes').merge('path' => OUTPUT) if identity && identity['kind'] == 'file' && identity['bytes'].positive?
    rescue Errno::ENOENT
      { 'state' => 'absent' }
    rescue SystemCallError
      nil
    end

    def derive(capture, traces, linker)
      result = { 'scope' => 'ios_simulator_fresh_test_executable_and_cached_output', 'state' => 'incomplete', 'gaps' => [GAP] }
      return result.merge('reason' => 'test_link_observation_unbound') unless linker['state'] == AssessmentSimulatorStdlib::LINKER_MATCHED &&
        capture['traces_sha256'] == Maintenance.digest(traces)

      event = capture.fetch('ios_simulator_test_stdlib').fetch('event')
      return result.merge('reason' => 'test_link_observation_unbound') unless Maintenance.digest(event) == linker['receipt_sha256']

      output = event['link_output']
      windows = capture[PROOF]
      return result.merge('reason' => 'test_output_observation_missing') unless output && windows && windows.keys.sort == COMMANDS.sort

      fresh, warm = windows.values_at(*COMMANDS)
      identity = output.slice('path', 'sha256', 'bytes')
      return result.merge('reason' => 'test_output_identity_unbound') unless identity['path'] == OUTPUT && SHA.match?(identity['sha256'].to_s) &&
        identity['bytes'].is_a?(Integer) && identity['bytes'].between?(1, MAX_BYTES) &&
        fresh['before'] == { 'state' => 'absent' } && fresh['after'] == identity &&
        warm.values_at('before', 'after') == [identity, identity]

      observed_at = output['observed_at_ns']
      return result.merge('reason' => 'test_output_timing_unbound') unless observed_at.is_a?(Integer) &&
        linker.dig('after', 'observed_at_ns') <= observed_at && observed_at <= event['end_ns'] &&
        ordered?(fresh.values_at('start_ns', 'end_ns'), warm.values_at('start_ns', 'end_ns'))

      tasks = link_tasks(traces, windows, linker)
      return result.merge('reason' => 'test_output_task_binding_unavailable') unless tasks

      result.merge('state' => MATCHED, 'gaps' => [], 'kotlin' => linker.fetch('version'), 'identity' => identity,
        'fresh_link' => linker.slice('trace_id', 'span_id', 'pid', 'receipt_sha256').merge('observed_at_ns' => observed_at),
        'fresh_task' => tasks.first, 'cached_task' => tasks.last, 'command_observations' => windows)
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError
      result.merge('reason' => 'test_output_observation_invalid')
    end

    def link_tasks(traces, windows, linker)
      spans = traces.flat_map do |trace|
        trace.fetch('payloads').flat_map { |payload| payload.fetch('resourceSpans') }
          .flat_map { |resource| resource.fetch('scopeSpans') }.flat_map { |scope| scope.fetch('spans') }
      end
      tasks = spans.select { |span| span['name'] == INCREMENTAL_TASK }
      return unless tasks.size == COMMANDS.size

      index = spans.group_by { |span| span.values_at('traceId', 'spanId') }
      children = spans.group_by { |span| span.values_at('traceId', 'parentSpanId') }
      compiler = lookup(index, linker['trace_id'], linker['span_id'], 'konanc')
      return unless compiler

      COMMANDS.zip(STATUSES).map do |command, status|
        window = windows.fetch(command)
        scoped = tasks.select { |span| inside?(span, window.values_at('start_ns', 'end_ns')) }
        return unless scoped.one?

        task = scoped.first
        trace, id, parent_id = task.values_at('traceId', 'spanId', 'parentSpanId')
        parent = lookup(index, trace, parent_id, TASK)
        return unless lookup(index, trace, id, INCREMENTAL_TASK) && parent &&
          inside?(parent, window.values_at('start_ns', 'end_ns')) && inside?(task, times(parent))

        fields = task.fetch('attributes').select { |row| %w[status output-files].include?(row['key']) }
        return unless fields.size == 2 && fields.to_h { |row| [row.fetch('key'), BuildInputs.attribute(row.fetch('value'))] } ==
          { 'status' => status, 'output-files' => [OUTPUT] }

        executions = children.fetch([trace, id], []).select { |span| span['name'] == EXECUTE }
        if status == 'NoPreviousState'
          return unless executions.one? && trace == linker['trace_id'] && compiler['parentSpanId'] == executions.first['spanId'] &&
            lookup(index, trace, executions.first['spanId'], EXECUTE) && inside?(executions.first, times(task)) &&
            inside?(compiler, times(executions.first))
        else
          return unless executions.empty?
        end
        { 'command' => command, 'trace_id' => trace, 'task_span' => parent_id, 'incremental_span' => id, 'status' => status }
      end
    end

    def lookup(index, trace, id, name)
      return unless trace.to_s.match?(/\A(?!0{32}\z)[0-9a-f]{32}\z/) && id.to_s.match?(/\A(?!0{16}\z)[0-9a-f]{16}\z/)

      rows = index.fetch([trace, id], [])
      rows.first if rows.one? && rows.first['name'] == name
    end

    def times(span)
      raw = span.values_at('startTimeUnixNano', 'endTimeUnixNano')
      raw.map(&:to_i) if raw.all? { |time| time.to_s.match?(/\A[1-9]\d{0,19}\z/) }
    end

    def inside?(span, bounds)
      stamps = times(span)
      return false unless stamps

      start, finish = stamps
      bounds && bounds.all?(Integer) && bounds[0] <= start && start < finish && finish <= bounds[1]
    end

    def ordered?(fresh, warm)
      stamps = fresh + warm
      stamps.all?(Integer) && fresh[0].positive? && fresh[0] < fresh[1] && fresh[1] <= warm[0] && warm[0] < warm[1]
    end
  end
end
