# frozen_string_literal: true

require_relative 'assessment_compiler_libraries'

module Maintenance
  # Join the Toolchain compile graph to a verified publication and the actual
  # Kotlin compiler argument. Delegated Gradle configurations describe a
  # different resolver and cannot establish these owners.
  module AssessmentAndroidAarOwnership
    COMPONENTS = [%w[androidx.activity activity-compose], %w[androidx.core core]].freeze
    TASKS = { 'main' => ':android-app:compileAndroidDebug', 'test' => ':android-app:compileAndroidTestDebug' }.freeze
    GAP = 'android_app_aar_selected_owners_unproven'
    module_function

    def selection(graphs, owners, traces)
      app_graphs = graphs.fetch('graphs').select { |row| row['module'] == 'android-app' }
      return if app_graphs.empty?

      raise Failure, 'android_aar_resolver_graph_unavailable' unless graphs['format'] == 'toolchain-pretty-graph-v1'

      capture = owners.fetch('compiler_classpaths')
      settings = owners.fetch('effective_settings')
      raise Failure, 'android_aar_compiler_trace_unbound' unless traces && capture['timing'] == 'post_build_not_compile_time_read_trace' &&
        capture['traces_sha256'] == Maintenance.digest(traces) &&
        capture['settings_sha256'] == Maintenance.digest(settings) && capture.fetch('invocations') == owners.fetch('invocations')

      calls = AssessmentClasspaths.extract(traces, settings, compiler_version: owners.fetch('compiler_version'))
      raise Failure, 'android_aar_compiler_trace_unbound' unless calls == capture.fetch('invocations')

      calls = calls.select { |call| call.values_at('module', 'platform', 'producer') == %w[android-app android kotlin-compilation] }
      spans = traces.flat_map { |trace| trace.fetch('payloads') }.flat_map { |payload| payload.fetch('resourceSpans') }
        .flat_map { |resource| resource.fetch('scopeSpans') }.flat_map { |scope| scope.fetch('spans') }
      spans_by_id = spans.group_by { |span| span.values_at('traceId', 'spanId') }
      calls_by_task = calls.group_by { |call| compiler_task(call, spans, spans_by_id) }
      raise Failure, 'android_aar_compiler_task_unbound' unless calls_by_task.keys.sort_by(&:to_s) == TASKS.values.sort

      selections = TASKS.flat_map do |usage, task|
        roots = app_graphs.select { |graph| graph.values_at('scope', 'usage', 'platforms') == ['compile', usage, ['android']] }
        raise Failure, 'android_aar_resolver_graph_ambiguous' unless roots.one?

        graph = roots.first
        COMPONENTS.map { |group, name| select_component(graph, group, name, calls_by_task.fetch(task), task, capture) }
      end
      { 'state' => 'selected', 'capture_sha256' => Maintenance.digest(capture), 'bindings' => selections }
    rescue Failure, KeyError, TypeError, NoMethodError => error
      { 'state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'android_aar_selection_unavailable' }
    end

    def compiler_task(call, spans, spans_by_id)
      rows = spans.select { |span| span['spanId'] == call['span_id'] }
      return unless rows.one? && call['input_gaps'] == [] && call['input_errors'] == []

      span = rows.first
      return unless span['traceId'].to_s.match?(/\A[0-9a-f]{32}\z/)

      parents = 3.times.map do
        candidates = spans_by_id.fetch(span.values_at('traceId', 'parentSpanId'), [])
        return unless candidates.one?

        span = candidates.first
        span['name']
      end
      TASKS.values.find { |task| parents == ['inc: execute', 'inc: run: ' + task, 'task ' + task] }
    end

    def select_component(graph, group, name, calls, task, capture)
      coordinates = graph.fetch('nodes').filter_map do |node|
        next unless node['constraint'] == false

        coordinate = node['coordinate']
        coordinate if coordinate&.values_at('group', 'name') == [group, name]
      end
      selected = coordinates.map { |coordinate| coordinate.fetch('selected') }.uniq
      version = selected.first&.delete_suffix('@aar')
      unless selected.one? && version.to_s.match?(/\A[0-9A-Za-z_.+\-]+\z/)
        raise Failure, 'android_aar_resolver_component_unbound'
      end

      stem = "#{AssessmentCompilerLibraries::CACHE}#{group.tr('.', '/')}/#{name}/#{version}/#{name}-#{version}"
      member_path = stem + '/classes.jar'
      archive_path = stem + '.aar'
      input = capture.fetch('inputs').fetch(member_path)
      archive = capture.fetch('inputs').fetch(archive_path)
      unless [input, archive].all? { |row| row['state'] == 'fingerprinted' && AssessmentOwnership.identity!(row.fetch('identity')) }
        raise Failure, 'android_aar_input_unfingerprinted'
      end

      consumers = calls.map do |call|
        positions = call.fetch('library_inputs').select { |arg| arg.values_at('role', 'path') == ['classpath', member_path] }
        raise Failure, 'android_aar_compiler_argument_unbound' if positions.empty?

        call.slice('span_id', 'arguments_sha256').merge('argument_positions' => positions.map { |arg| arg.values_at('argument_index', 'element_index') })
      end
      { 'component' => { 'group' => group, 'name' => name, 'version' => version }, 'task' => task,
        'resolver' => graph.slice('module', 'scope', 'usage', 'platforms').merge('graph_sha256' => Maintenance.digest(graph)),
        'path' => member_path, 'identity' => input.fetch('identity'), 'archive_path' => archive_path,
        'archive_identity' => archive.fetch('identity'), 'consumers' => consumers }
    end

    def bind(selection, libraries)
      result = { 'scope' => 'toolchain_android_app_compile_graph_and_published_aar_members', 'state' => 'incomplete', 'gaps' => [GAP], 'bindings' => [] }
      return result.merge('reason' => selection.fetch('reason')) unless selection['state'] == 'selected'
      return result.merge('reason' => 'android_aar_library_capture_unbound') unless selection['capture_sha256'] == libraries['capture_sha256']

      bindings = selection.fetch('bindings').map { |row| bind_publication(row, libraries) }
      matched = bindings.count { |row| row['state'] == 'matched' }
      complete = matched == COMPONENTS.size * TASKS.size && matched == bindings.size
      result.merge('state' => complete ? 'matched' : 'incomplete', 'gaps' => complete ? [] : [GAP], 'capture_sha256' => selection['capture_sha256'],
        'matched_bindings' => matched, 'bindings' => bindings)
    end

    def bind_publication(row, libraries)
      member, archive = %w[path archive_path].map do |key|
        matches = libraries.fetch('bindings', []).select { |input| input['path'] == row.fetch(key) }
        matches.first if matches.one?
      end
      incomplete = row.merge('state' => 'incomplete', 'reason' => 'android_aar_publication_unbound')
      return incomplete unless member && archive && member.values_at('verified', 'state', 'identity') == [true, 'published_aar_member_bytes_match', row['identity']] &&
        archive.values_at('verified', 'state', 'identity') == [true, 'published_library_bytes_match', row['archive_identity']]

      lead = AssessmentCompilerLibraries.lead(row.fetch('path'))
      return incomplete unless lead['component'] == row['component'] && member['lead'] == lead && archive['lead'] == lead.merge('member' => nil)

      references = libraries.fetch('references', []).select { |reference| reference['url'] == lead['url'] }
      return incomplete unless references.one?

      reference = references.first
      digest = Maintenance.digest(reference)
      return incomplete unless [member, archive].all? { |input| input['reference_sha256'] == digest } &&
        reference.values_at('component', 'authority', 'state', 'extension', 'classifier', 'request_url') ==
          [row['component'], 'published_artifact_bytes', 'collected', 'aar', nil, lead['url']] &&
        reference['identity'] == row.fetch('archive_identity').slice('sha256', 'bytes') &&
        reference.dig('members', 'classes.jar', 'identity') == row.fetch('identity').slice('sha256', 'bytes')

      row.merge('state' => 'matched', 'member' => 'classes.jar', 'reference_sha256' => digest)
    end
  end
end
