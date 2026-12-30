# frozen_string_literal: true

require_relative 'assessment_swift_exporter_classpath'
require_relative 'assessment_swift_exporter_local_jar'

module Maintenance
  # The host launch is a separate consumer from :swift-export:compileJvm.
  module AssessmentSwiftExporterRuntime
    PROOF = 'swift_exporter_runtime_classpath'
    GAP = 'swift_exporter_runtime_classpath_owners_unproven'
    MODULE = AssessmentSwiftExporterClasspath::MODULE
    TASK = 'task :swift-export:runJvm'
    PRODUCER = 'task :swift-export:jarJvm'
    LOCAL_JAR = '{work}/' + AssessmentSwiftExporterLocalJar::PATH
    MAX_LAUNCHES = 16
    MAX_JARS = 32
    MAX_PUBLISHER_JARS = 10
    SECONDS_PER_JAR = 10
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
        'local_jar' => AssessmentSwiftExporterLocalJar.bind(launches, owners['swift_exporter_local_jar']),
        'launches' => launches.map { |launch| launch.reject { |key, _value| key == 'paths' } }, 'bindings' => rows }
    rescue Failure, KeyError, TypeError, NoMethodError => error
      { 'state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'swift_exporter_runtime_evidence_unavailable' }
    end

    def launcher_calls(traces)
      spans = traces.flat_map do |trace|
        trace.fetch('payloads').flat_map { |payload| payload.fetch('resourceSpans') }
          .flat_map { |resource| resource.fetch('scopeSpans') }.flat_map { |scope| scope.fetch('spans') }
          .map { |span| span.merge('source' => trace.fetch('source')) }
      end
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
        executable = fields['java-executable']
        executable_sha = Digest::SHA256.hexdigest(executable) if executable.is_a?(String) &&
          executable.match?(%r{\A/[^\x00\r\n]+/bin/java\z}) && (executable.split('/') & %w[. ..]).empty?
        { 'trace_id' => trace, 'task_span' => task.fetch('spanId'), 'java_exec_span' => launcher.fetch('spanId'),
          'java_executable_sha256' => executable_sha, 'java_version' => fields['java-version'],
          'local_jar_producer_span' => jar.fetch('spanId'), 'local_jar_producer_status' => producer.fetch('status'),
          'source' => launcher.fetch('source'), 'launch_start_ns' => span_time(launcher, 'startTimeUnixNano'),
          'launch_end_ns' => span_time(launcher, 'endTimeUnixNano'), 'producer_end_ns' => span_time(jar, 'endTimeUnixNano'),
          'classpath_sha256' => Maintenance.digest(paths), 'paths' => paths }
      end
    end

    def span_time(span, key)
      stamp = span[key].to_s
      stamp.to_i if stamp.match?(/\A[1-9]\d{0,19}\z/)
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

    def publisher_targets(inputs, registry: nil)
      grouped = %w[baseline candidate].flat_map do |phase|
        input = inputs.fetch(phase)
        runtime = input.fetch('swift_exporter_runtime_selection')
        compile = input.fetch('swift_exporter_classpath_selection')
        unless runtime&.fetch('state') == 'selected' && compile&.fetch('state') == 'selected'
          raise Failure, 'swift_exporter_runtime_publisher_pair_unavailable'
        end

        compile_paths = compile.fetch('bindings').map { |row| row.fetch('path') }
        runtime.fetch('bindings').filter_map do |row|
          next unless row['state'] == 'fingerprinted' && !compile_paths.include?(row.fetch('path'))

          lead = AssessmentCompilerLibraries.lead(row.fetch('path'), registry)
          unless lead.values_at('extension', 'member', 'component', 'classifier') == ['jar', nil, *row.values_at('component', 'classifier')]
            raise Failure, 'swift_exporter_runtime_publisher_lead_changed'
          end
          identity = row.fetch('identity')
          AssessmentOwnership.identity!(identity)
          lead.slice('url', 'component', 'classifier').merge('identity' => identity.slice('sha256', 'bytes'))
        end
      end.group_by { |row| row.fetch('url') }
      raise Failure, 'swift_exporter_runtime_publisher_count_limit' if grouped.size > MAX_PUBLISHER_JARS
      targets = grouped.sort.to_h.transform_values do |rows|
        raise Failure, 'swift_exporter_runtime_publisher_identity_conflict' unless rows.uniq.one?

        rows.first
      end
      sizes = targets.values.map { |target| target.dig('identity', 'bytes') }
      unless sizes.all? { |size| size <= AssessmentCompilerLibraries::MAX_BODY } && sizes.sum <= AssessmentCompilerLibraries::MAX_BYTES
        raise Failure, 'swift_exporter_runtime_publisher_byte_limit'
      end
      targets
    rescue KeyError, TypeError
      raise Failure, 'swift_exporter_runtime_publisher_pair_unavailable'
    end

    def collect_publishers(http, inputs)
      result = { 'state' => 'incomplete', 'provider_requests' => 0, 'charged_bytes' => 0, 'references' => {} }
      targets = publisher_targets(inputs)
      result['publications'] = targets.size
      http.require_capacity!(requests: targets.size, bytes: targets.values.sum { |target| target.dig('identity', 'bytes') })
      requests, bytes = http.requests, http.charged_bytes
      references = targets.transform_values { |target| publisher_jar(http, target) }
      result.merge('state' => references.values.all? { |reference| reference['state'] == 'matched' } ? 'matched' : 'incomplete',
        'provider_requests' => http.requests - requests, 'charged_bytes' => http.charged_bytes - bytes, 'references' => references)
    rescue Failure => error
      result.merge('reason' => error.message)
    end

    def publisher_jar(http, target)
      url = target.fetch('url')
      expected = target.fetch('identity')
      # A SHA-256 sidecar has no independent length. Request just the exact
      # classified or unclassified body, with the captured size as its ceiling.
      body = http.get(url, json: false, max_bytes: expected.fetch('bytes'), seconds: SECONDS_PER_JAR)
      actual = { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }
      raise Failure, 'swift_exporter_runtime_publisher_bytes_differ' unless actual == expected

      receipts = http.receipts.select do |receipt|
        receipt.values_at('url', 'request_sha256', 'sha256', 'bytes', 'transport') ==
          [url, Maintenance.digest(nil), *actual.values_at('sha256', 'bytes'), 'https'] && !receipt['redirect']
      end
      raise Failure, 'swift_exporter_runtime_publisher_receipt_unbound' unless receipts.one?

      target.merge('state' => 'matched', 'publisher_authority' => 'published_artifact_bytes',
        'publisher_receipt_sha256' => Maintenance.digest(receipts.first), 'retrieved_at' => receipts.first.fetch('retrieved_at'))
    rescue Failure => error
      target.merge('state' => 'incomplete', 'reason' => error.message)
    end

    def bind(selection, compile_proof, publishers: {}, registry: nil)
      return selection.merge('gaps' => [GAP]) unless selection['state'] == 'selected'

      local = selection.fetch('local_jar', {})
      verified = Array(compile_proof&.fetch('bindings', [])).select { |row| row['state'] == 'matched' }.group_by { |row| row['path'] }
      rows = selection.fetch('bindings').map do |row|
        if row['path'] == LOCAL_JAR && local['state'] == 'matched'
          next row.reject { |key, _value| key == 'reason' }.merge('state' => 'matched', 'owner_scope' => 'local_producer')
        end
        next row unless row['state'] == 'fingerprinted'

        matches = verified.fetch(row.fetch('path'), [])
        if matches.one? && matches.first.values_at('component', 'identity') == row.values_at('component', 'identity') && !row.key?('classifier')
          row.merge(matches.first.slice('publisher_authority', 'publisher_receipt_sha256', 'reference_sha256'), 'state' => 'matched')
        else
          bind_publisher(row, publishers.fetch('references', {}), registry)
        end
      end
      provider_gaps = (rows.filter_map { |row| row['reason'] } + [publishers['reason']]).compact.select { |reason| reason.start_with?('provider_') }
      matched = rows.count { |row| row['state'] == 'matched' }
      gaps = matched == rows.size ? [] : [GAP, *provider_gaps.uniq.sort]
      selection.merge('state' => gaps.empty? ? 'matched' : 'incomplete', 'gaps' => gaps, 'bindings' => rows,
        'selected_bindings' => rows.size, 'matched_bindings' => matched,
        'runtime_publisher_matches' => rows.count { |row| row['publisher_scope'] == 'runtime_only' },
        'runtime_publications' => publishers.reject { |key, _value| key == 'references' },
        'fingerprinted_maven_inputs' => rows.count { |row| row.key?('identity') },
        'launch_count' => selection.fetch('launches').size)
    end

    def bind_publisher(row, references, registry = nil)
      lead = AssessmentCompilerLibraries.lead(row.fetch('path'), registry)
      reference = references[lead.fetch('url')]
      if reference && reference.values_at('state', 'url', 'component', 'classifier', 'identity', 'publisher_authority') ==
          ['matched', lead.fetch('url'), *row.values_at('component', 'classifier'), row.fetch('identity').slice('sha256', 'bytes'), 'published_artifact_bytes'] &&
          AssessmentPacket::SHA.match?(reference['publisher_receipt_sha256'].to_s)
        return row.merge(reference.slice('publisher_authority', 'publisher_receipt_sha256', 'retrieved_at'), 'state' => 'matched',
          'publisher_scope' => 'runtime_only', 'reference_sha256' => Maintenance.digest(reference))
      end

      row.merge('reason' => reference&.fetch('reason', nil) || 'swift_exporter_runtime_publisher_bytes_unproven')
    end
  end
end
