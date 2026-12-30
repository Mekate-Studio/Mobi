# frozen_string_literal: true

require_relative 'assessment_compiler_libraries'
require_relative 'assessment_packet'

module Maintenance
  # This is the JVM compilation of Mobi's exporter tool. Its host runtime
  # and the classpath used by the app's Kotlin/Native compiler are distinct.
  module AssessmentSwiftExporterClasspath
    PROOF = 'swift_exporter_compile_classpath'
    GAP = 'swift_exporter_compile_classpath_owners_unproven'
    MODULE = 'swift-export'
    TASK = ':swift-export:compileJvm'
    module_function

    def selection(graphs, owners, traces, registry: nil)
      module_graphs = graphs.fetch('graphs').select { |row| row['module'] == MODULE }
      return if module_graphs.empty?

      roots = module_graphs.select { |row| row.values_at('scope', 'usage', 'platforms') == ['compile', 'main', ['jvm']] }
      raise Failure, 'swift_exporter_compile_graph_unbound' unless graphs['format'] == 'toolchain-pretty-graph-v1' && roots.one?

      capture = owners.fetch('compiler_classpaths')
      settings = owners.fetch('effective_settings')
      unless traces && capture['timing'] == 'post_build_not_compile_time_read_trace' &&
        capture['traces_sha256'] == Maintenance.digest(traces) && capture['settings_sha256'] == Maintenance.digest(settings)
        raise Failure, 'swift_exporter_compile_trace_unbound'
      end

      calls = AssessmentClasspaths.extract(traces, settings, compiler_version: owners.fetch('compiler_version'))
      unless calls == capture.fetch('invocations') && calls == owners.fetch('invocations')
        raise Failure, 'swift_exporter_compile_trace_unbound'
      end
      exporter = calls.select { |call| call.values_at('module', 'platform', 'producer') == [MODULE, 'jvm', 'kotlin-compilation'] }
      unless exporter.one? && exporter.first.values_at('input_gaps', 'input_errors') == [[], []]
        raise Failure, 'swift_exporter_compile_invocation_unbound'
      end

      call = exporter.first
      compiler_span = compiler_task_span(call, traces)
      raise Failure, 'swift_exporter_compile_task_unbound' unless compiler_span

      arguments = call.fetch('library_inputs')
      if arguments.empty? || arguments.any? { |argument| argument['role'] != 'classpath' }
        raise Failure, 'swift_exporter_classpath_arguments_unbound'
      end

      graph = roots.first
      coordinates = graph.fetch('nodes').filter_map { |node| node['coordinate'] if node['constraint'] == false }
        .group_by { |coordinate| coordinate.values_at('group', 'name') }
      bindings = arguments.group_by { |argument| argument.fetch('path') }.map do |path, positions|
        row = { 'path' => path, 'argument_positions' => positions.map { |position| position.values_at('argument_index', 'element_index') } }
        lead = AssessmentCompilerLibraries.lead(path, registry)
        component = lead.fetch('component')
        row['component'] = component
        versions = coordinates.fetch(component.values_at('group', 'name'), []).map { |coordinate| coordinate.fetch('selected') }.uniq
        unless lead.values_at('extension', 'classifier', 'member') == ['jar', nil, nil] &&
          versions == [component.fetch('version')]
          raise Failure, 'swift_exporter_classpath_coordinate_unbound'
        end

        input = capture.fetch('inputs').fetch(path)
        identity = input.fetch('identity')
        unless input['state'] == 'fingerprinted' && identity['kind'] == 'file'
          raise Failure, 'swift_exporter_classpath_fingerprint_unbound'
        end
        AssessmentOwnership.identity!(identity)
        row.merge('identity' => identity, 'lead' => lead)
      rescue Failure, KeyError => error
        row.merge('state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'swift_exporter_classpath_input_unbound')
      end
      { 'state' => 'selected', 'capture_sha256' => Maintenance.digest(capture),
        'resolver' => graph.slice('module', 'scope', 'usage', 'platforms').merge('graph_sha256' => Maintenance.digest(graph)),
        'compiler' => call.slice('span_id', 'arguments_sha256', 'version').merge('task' => TASK, 'trace_id' => compiler_span.fetch('traceId')),
        'bindings' => bindings }
    rescue Failure, KeyError, TypeError, NoMethodError => error
      { 'state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'swift_exporter_compile_evidence_unavailable' }
    end

    def compiler_task_span(call, traces)
      spans = traces.flat_map { |trace| trace.fetch('payloads') }.flat_map { |payload| payload.fetch('resourceSpans') }
        .flat_map { |resource| resource.fetch('scopeSpans') }.flat_map { |scope| scope.fetch('spans') }
      found = spans.select { |span| span['spanId'] == call['span_id'] }
      return unless found.one? && found.first['traceId'].to_s.match?(/\A[0-9a-f]{32}\z/)

      compiler = found.first
      span = compiler
      index = spans.group_by { |entry| entry.values_at('traceId', 'spanId') }
      ['inc: execute', 'inc: run: ' + TASK, 'task ' + TASK].each do |name|
        parents = index.fetch(span.values_at('traceId', 'parentSpanId'), [])
        return unless parents.one? && parents.first['name'] == name

        span = parents.first
      end
      compiler
    end

    def bind(selection, libraries, phase:, publisher_jars:, registry: nil)
      result = { 'state' => 'incomplete', 'gaps' => [GAP], 'bindings' => [] }
      return result.merge('reason' => selection.fetch('reason')) unless selection['state'] == 'selected'
      return result.merge('reason' => 'swift_exporter_classpath_capture_unbound') unless selection['capture_sha256'] == libraries['capture_sha256']

      rows = selection.fetch('bindings').map do |row|
        next row if row['state'] == 'incomplete'

        reference = publication(row, libraries, phase, publisher_jars, registry)
        if reference
          row.merge('state' => 'matched', 'publisher_authority' => reference.fetch('authority'),
            'publisher_receipt_sha256' => reference.fetch('receipt_sha256'), 'reference_sha256' => Maintenance.digest(reference))
        else
          row.merge('state' => 'incomplete', 'reason' => 'swift_exporter_classpath_publication_unbound')
        end
      end
      matches = rows.select { |row| row['state'] == 'matched' }
      complete = matches.size == rows.size && !rows.empty?
      result.merge(selection.slice('capture_sha256', 'resolver', 'compiler'), 'state' => complete ? 'matched' : 'incomplete',
        'gaps' => complete ? [] : [GAP], 'selected_bindings' => rows.size, 'matched_bindings' => matches.size,
        'matched_by_authority' => matches.map { |row| row.fetch('publisher_authority') }.tally.sort.to_h, 'bindings' => rows)
    end

    def publication(row, libraries, phase, publisher_jars, registry = nil)
      url = row.dig('lead', 'url')
      references = libraries.fetch('references', []).select { |reference| reference['url'] == url }
      return unless references.one?

      reference = references.first
      return unless reference.values_at('state', 'component', 'extension', 'classifier', 'request_url', 'identity') ==
        ['collected', row.fetch('component'), 'jar', nil, url, row.fetch('identity').slice('sha256', 'bytes')] &&
        !reference.key?('members') && AssessmentPacket::SHA.match?(reference['receipt_sha256'].to_s)

      inputs = libraries.fetch('bindings').select { |binding| binding['path'] == row['path'] }
      return unless inputs.one? && inputs.first.values_at('verified', 'state', 'lead', 'identity', 'reference_sha256') ==
        [true, 'published_library_bytes_match', row.fetch('lead'), row.fetch('identity'), Maintenance.digest(reference)]

      case reference['authority']
      when 'published_artifact_bytes'
        reference if publisher_jars[url] == reference
      when 'published_artifact_range_replay'
        range = AssessmentCompilerLibraries::KOTLIN_COMPILER_JARS[phase]
        return unless range && url == AssessmentCompilerLibraries.kotlin_compiler_jar_url(range.fetch('version'), registry) &&
          reference.dig('identity', 'bytes') == range.fetch('bytes') && reference['range_proof_phase'] == phase &&
          AssessmentPacket::SHA.match?(reference['range_proof_packet_sha256'].to_s) &&
          AssessmentPacket::SHA.match?(reference['range_proof_sha256'].to_s) &&
          (libraries['paired_publisher_range_sha256'] == reference['range_proof_sha256'] ||
           libraries.dig('publication_queue', 'retained_compiler_range_proof') == reference['range_proof_sha256'] &&
           libraries.dig('publication_queue', 'retained_compiler_range_publications') == 2)

        reference
      end
    end
  end
end
