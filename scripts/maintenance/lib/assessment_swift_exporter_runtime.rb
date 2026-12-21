# frozen_string_literal: true

require_relative 'assessment_swift_exporter_classpath'

module Maintenance
  # The host launch is a separate consumer from :swift-export:compileJvm.
  module AssessmentSwiftExporterRuntime
    PROOF = 'swift_exporter_runtime_classpath'
    GAP = 'swift_exporter_runtime_classpath_owners_unproven'
    MODULE = AssessmentSwiftExporterClasspath::MODULE
    TASK = 'task :swift-export:runJvm'
    PRODUCER = 'task :swift-export:jarJvm'
    LOCAL_JAR = '{work}/build/tasks/_swift-export_jarJvm/swift-export-jvm.jar'
    MAX_LAUNCHES = 16
    MAX_JARS = 32
    module_function

    def selection(graphs, owners, traces, downloads)
      module_graphs = graphs.fetch('graphs').select { |row| row['module'] == MODULE }
      return if module_graphs.empty?

      roots = module_graphs.select { |row| row.values_at('scope', 'usage', 'platforms') == ['runtime', 'main', ['jvm']] }
      raise Failure, 'swift_exporter_runtime_graph_unbound' unless graphs['format'] == 'toolchain-pretty-graph-v1' && roots.one?
      raise Failure, 'swift_exporter_runtime_trace_unbound' unless traces && JSON.generate(traces).bytesize <= AssessmentClasspaths::MAX_TEXT
      trace_sha256 = Maintenance.digest(traces)
      raise Failure, 'swift_exporter_runtime_trace_unbound' unless owners['compiler_traces_sha256'] == trace_sha256
      unless downloads.is_a?(Hash) && downloads['home'].is_a?(Hash) &&
          JSON.generate(downloads).bytesize <= AssessmentClasspaths::MAX_TEXT
        raise Failure, 'swift_exporter_runtime_fingerprints_unavailable'
      end

      launches = launcher_calls(traces)
      orders = launches.map { |launch| launch.fetch('paths') }.uniq
      raise Failure, 'swift_exporter_runtime_launch_classpaths_disagree' unless orders.one?

      graph = roots.first
      coords = graph.fetch('nodes').filter_map { |node| node['coordinate'] if node['constraint'] == false }
        .group_by { |coordinate| coordinate.values_at('group', 'name') }
      rows = orders.first.each_with_index.map do |path, position|
        row = { 'path' => path, 'position' => position }
        next row.merge('state' => 'producer_observed', 'reason' => 'swift_exporter_runtime_local_jar_bytes_unproven') if path == LOCAL_JAR

        maven_input(row, coords, downloads.fetch('home'))
      end
      { 'state' => 'selected', 'resolver' => graph.slice('module', 'scope', 'usage', 'platforms').merge('graph_sha256' => Maintenance.digest(graph)),
        'downloaded_artifacts_sha256' => Maintenance.digest(downloads), 'traces_sha256' => trace_sha256,
        'fingerprint_timing' => 'post_build_downloaded_artifact_inventory',
        'launches' => launches.map { |launch| launch.reject { |key, _value| key == 'paths' } }, 'bindings' => rows }
    rescue Failure, KeyError, TypeError, NoMethodError => error
      { 'state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'swift_exporter_runtime_evidence_unavailable' }
    end

    def launcher_calls(traces)
      spans = traces.flat_map { |trace| trace.fetch('payloads') }.flat_map { |payload| payload.fetch('resourceSpans') }
        .flat_map { |resource| resource.fetch('scopeSpans') }.flat_map { |scope| scope.fetch('spans') }
      tasks = spans.select { |span| span['name'] == TASK }
      raise Failure, 'swift_exporter_runtime_launches_unavailable' unless tasks.size.between?(1, MAX_LAUNCHES)

      children = spans.group_by { |span| span.values_at('traceId', 'parentSpanId') }
      occurrences = spans.map { |span| span.values_at('traceId', 'spanId') }.tally
      tasks.map do |task|
        trace = task.fetch('traceId')
        launches = children.fetch([trace, task.fetch('spanId')], []).select { |span| span['name'] == 'java-exec' }
        local = children.fetch([trace, task.fetch('parentSpanId')], []).select { |span| span['name'] == PRODUCER }
        raise Failure, 'swift_exporter_runtime_launch_unbound' unless launches.one? && local.one?

        launcher = launches.first
        producers = children.fetch([trace, local.first.fetch('spanId')], []).select { |span| span['name'] == 'inc: run: :swift-export:jarJvm' }
        raise Failure, 'swift_exporter_runtime_local_producer_unbound' unless producers.one?

        jar = producers.first
        unique_spans = [task, launcher, local.first, jar].all? do |span|
          span['spanId'].to_s.match?(/\A[0-9a-f]{16}\z/) && occurrences[[trace, span['spanId']]] == 1
        end
        raise Failure, 'swift_exporter_runtime_span_identity_unbound' unless trace.match?(/\A[0-9a-f]{32}\z/) && unique_spans
        fields = attributes(launcher)
        producer = attributes(jar)
        paths = fields.fetch('classpath').split(':', -1)
        unless fields.values_at('main-class', 'exit-code') == ['MainKt', 0] && paths.size.between?(2, MAX_JARS) &&
            paths.first == LOCAL_JAR && paths.uniq == paths && producer['output-files'] == [LOCAL_JAR]
          raise Failure, 'swift_exporter_runtime_classpath_unbound'
        end
        { 'trace_id' => trace, 'task_span' => task.fetch('spanId'), 'java_exec_span' => launcher.fetch('spanId'),
          'local_jar_producer_span' => jar.fetch('spanId'), 'local_jar_producer_status' => producer.fetch('status'),
          'classpath_sha256' => Maintenance.digest(paths), 'paths' => paths }
      end
    end

    def attributes(span)
      rows = span.fetch('attributes')
      fields = rows.to_h { |row| [row.fetch('key'), BuildInputs.attribute(row.fetch('value'))] }
      raise Failure, 'swift_exporter_runtime_duplicate_attribute' unless fields.size == rows.size

      fields
    end

    def maven_input(row, coords, downloads)
      path = row.fetch('path')
      lead = AssessmentCompilerLibraries.lead(path)
      component = lead.fetch('component')
      row['component'] = component
      row['classifier'] = lead['classifier'] if lead['classifier']
      versions = coords.fetch(component.values_at('group', 'name'), []).map { |coordinate| coordinate.fetch('selected') }.uniq
      unless lead.values_at('extension', 'member') == ['jar', nil] && versions == [component.fetch('version')]
        raise Failure, 'swift_exporter_runtime_graph_coordinate_unbound'
      end
      identity = downloads.fetch(path.delete_prefix('{home}/'))
      AssessmentOwnership.identity!(identity)
      row.merge('identity' => identity.slice('sha256', 'bytes').merge('kind' => 'file'), 'state' => 'fingerprinted')
    rescue Failure, KeyError => error
      row.merge('state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'swift_exporter_runtime_input_fingerprint_missing')
    end

    def bind(selection, compile_proof)
      return selection.merge('gaps' => [GAP]) unless selection['state'] == 'selected'

      verified = Array(compile_proof&.fetch('bindings', [])).select { |row| row['state'] == 'matched' }.group_by { |row| row['path'] }
      rows = selection.fetch('bindings').map do |row|
        next row unless row['state'] == 'fingerprinted'

        matches = verified.fetch(row.fetch('path'), [])
        if matches.one? && matches.first.values_at('component', 'identity') == row.values_at('component', 'identity') && !row.key?('classifier')
          row.merge(matches.first.slice('publisher_authority', 'publisher_receipt_sha256', 'reference_sha256'), 'state' => 'matched')
        else
          row.merge('reason' => 'swift_exporter_runtime_publisher_bytes_unproven')
        end
      end
      selection.merge('state' => 'incomplete', 'gaps' => [GAP], 'bindings' => rows,
        'selected_bindings' => rows.size, 'matched_bindings' => rows.count { |row| row['state'] == 'matched' },
        'fingerprinted_maven_inputs' => rows.count { |row| row.key?('identity') },
        'launch_count' => selection.fetch('launches').size)
    end
  end
end
