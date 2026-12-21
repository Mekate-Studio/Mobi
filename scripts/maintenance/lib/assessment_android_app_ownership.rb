# frozen_string_literal: true

require_relative 'assessment_compiler_libraries'

module Maintenance
  # Join the Toolchain compile graph to a verified publication and the actual
  # Kotlin compiler argument. Delegated Gradle configurations describe a
  # different resolver and cannot establish these owners.
  module AssessmentAndroidAppOwnership
    AAR_PROOF = 'android_app_aar_ownership'
    AAR_CLASSPATH_PROOF = 'android_app_aar_classpath_ownership'
    CHECKSUM_PROOF = 'android_app_checksum_jar_ownership'
    PROOFS = {
      AAR_PROOF => {
        components: [%w[androidx.activity activity-compose], %w[androidx.core core]].freeze,
        extension: 'aar', scope: 'toolchain_android_app_compile_graph_and_published_aar_members',
        gap: 'android_app_aar_selected_owners_unproven'
      }.freeze,
      AAR_CLASSPATH_PROOF => {
        extension: 'aar', scope: 'toolchain_android_app_compile_classpath_and_published_aar_members',
        gap: 'android_app_aar_classpath_owners_unproven'
      }.freeze,
      'android_app_stdlib_ownership' => {
        components: %w[kotlin-stdlib kotlin-stdlib-jdk7 kotlin-stdlib-jdk8].map { |name| ['org.jetbrains.kotlin', name] }.freeze,
        extension: 'jar', scope: 'toolchain_android_app_compile_graph_and_published_stdlib_jars',
        gap: 'android_app_stdlib_selected_owners_unproven', match_compiler_version: true
      }.freeze,
      'android_app_runtime_jar_ownership' => {
        components: [%w[dev.zacsweers.metro runtime-jvm], %w[com.google.code.gson gson]].freeze,
        extension: 'jar', scope: 'toolchain_android_app_compile_graph_and_published_runtime_jars',
        gap: 'android_app_runtime_jar_selected_owners_unproven'
      }.freeze,
      CHECKSUM_PROOF => {
        components: [
          %w[androidx.annotation annotation-jvm], %w[androidx.arch.core core-common],
          %w[androidx.collection collection-jvm], %w[androidx.lifecycle lifecycle-common-jvm],
          %w[org.jetbrains.kotlinx kotlinx-coroutines-android], %w[org.jetbrains.kotlinx kotlinx-coroutines-core-jvm],
          %w[org.jetbrains.kotlinx kotlinx-serialization-core-jvm], %w[org.maplibre.gl android-sdk-geojson]
        ].freeze,
        extension: 'jar', scope: 'toolchain_android_app_compile_graph_and_published_jar_checksums',
        gap: 'android_app_checksum_jar_selected_owners_unproven'
      }.freeze
    }.freeze
    TASKS = { 'main' => ':android-app:compileAndroidDebug', 'test' => ':android-app:compileAndroidTestDebug' }.freeze
    module_function

    def selections(graphs, owners, traces)
      app_graphs = graphs.fetch('graphs').select { |row| row['module'] == 'android-app' }
      return {} if app_graphs.empty?

      raise Failure, 'android_app_resolver_graph_unavailable' unless graphs['format'] == 'toolchain-pretty-graph-v1'

      capture = owners.fetch('compiler_classpaths')
      settings = owners.fetch('effective_settings')
      version = owners.fetch('compiler_version')
      raise Failure, 'android_app_compiler_trace_unbound' unless traces && capture['timing'] == 'post_build_not_compile_time_read_trace' &&
        capture['traces_sha256'] == Maintenance.digest(traces) &&
        capture['settings_sha256'] == Maintenance.digest(settings) && capture.fetch('invocations') == owners.fetch('invocations')

      calls = AssessmentClasspaths.extract(traces, settings, compiler_version: version)
      raise Failure, 'android_app_compiler_trace_unbound' unless calls == capture.fetch('invocations')

      calls = calls.select { |call| call.values_at('module', 'platform', 'producer') == %w[android-app android kotlin-compilation] }
      spans = traces.flat_map { |trace| trace.fetch('payloads') }.flat_map { |payload| payload.fetch('resourceSpans') }
        .flat_map { |resource| resource.fetch('scopeSpans') }.flat_map { |scope| scope.fetch('spans') }
      spans_by_id = spans.group_by { |span| span.values_at('traceId', 'spanId') }
      calls_by_task = calls.group_by { |call| compiler_task(call, spans, spans_by_id) }
      raise Failure, 'android_app_compiler_task_unbound' unless calls_by_task.keys.sort_by(&:to_s) == TASKS.values.sort

      roots = TASKS.to_h do |usage, task|
        matches = app_graphs.select { |graph| graph.values_at('scope', 'usage', 'platforms') == ['compile', usage, ['android']] }
        raise Failure, 'android_app_resolver_graph_ambiguous' unless matches.one?

        [task, matches.first]
      end
      capture_sha256 = Maintenance.digest(capture)
      PROOFS.to_h do |key, proof|
        bindings = roots.flat_map do |task, graph|
          calls = calls_by_task.fetch(task)
          next aar_classpath(graph, calls, task, capture) if key == AAR_CLASSPATH_PROOF

          proof.fetch(:components).map do |group, name|
            component = selected_component(graph, group, name, proof.fetch(:extension))
            if proof[:match_compiler_version] && component['version'] != version
              raise Failure, 'android_stdlib_compiler_version_mismatch'
            end

            select_artifact(graph, component, proof.fetch(:extension), calls, task, capture)
          end
        end
        [key, { 'state' => 'selected', 'capture_sha256' => capture_sha256, 'bindings' => bindings }]
      rescue Failure, KeyError, TypeError, NoMethodError => error
        [key, incomplete_selection(error)]
      end
    rescue Failure, KeyError, TypeError, NoMethodError => error
      PROOFS.transform_values { |_proof| incomplete_selection(error) }
    end

    def incomplete_selection(error)
      { 'state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'android_app_library_selection_unavailable' }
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

    def selected_component(graph, group, name, extension)
      coordinates = graph.fetch('nodes').filter_map do |node|
        next unless node['constraint'] == false

        coordinate = node['coordinate']
        coordinate if coordinate&.values_at('group', 'name') == [group, name]
      end
      selected = coordinates.map { |coordinate| coordinate.fetch('selected') }.uniq
      version = selected.first&.delete_suffix('@' + extension)
      unless selected.one? && version.to_s.match?(/\A[0-9A-Za-z_.+\-]+\z/)
        raise Failure, 'android_app_resolver_component_unbound'
      end

      { 'group' => group, 'name' => name, 'version' => version }
    end

    def aar_classpath(graph, calls, task, capture)
      paths = calls.flat_map do |call|
        call.fetch('library_inputs').filter_map do |input|
          path = input.fetch('path')
          path if input['role'] == 'classpath' && path.start_with?(AssessmentCompilerLibraries::CACHE) && path.end_with?('/classes.jar')
        end
      end.uniq.sort
      raise Failure, 'compiler_classpath_input_limit' if paths.size > AssessmentClasspaths::MAX_INPUTS

      fixed_components = PROOFS.fetch(AAR_PROOF).fetch(:components)
      paths.filter_map do |path|
        row = { 'path' => path, 'task' => task }
        component = AssessmentCompilerLibraries.lead(path).fetch('component')
        group, name = component.values_at('group', 'name')
        next if fixed_components.include?([group, name])

        row['component'] = component
        # A cache path nominates a publication. The compiler task's own
        # resolver graph must independently select that exact coordinate.
        unless selected_component(graph, group, name, 'aar') == component
          raise Failure, 'android_app_aar_classpath_version_mismatch'
        end
        unless capture.fetch('inputs').key?(path.delete_suffix('/classes.jar') + '.aar')
          raise Failure, 'android_app_aar_archive_capture_missing'
        end

        select_artifact(graph, component, 'aar', calls, task, capture)
      rescue Failure, KeyError => error
        row.merge('state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'android_app_library_selection_unavailable')
      end
    end

    def select_artifact(graph, component, extension, calls, task, capture)
      group, name, version = component.values_at('group', 'name', 'version')
      stem = "#{AssessmentCompilerLibraries::CACHE}#{group.tr('.', '/')}/#{name}/#{version}/#{name}-#{version}"
      archive_path = stem + '.' + extension
      path = extension == 'aar' ? stem + '/classes.jar' : archive_path
      identity = fingerprint(capture, path)

      consumers = calls.map do |call|
        positions = call.fetch('library_inputs').select { |arg| arg.values_at('role', 'path') == ['classpath', path] }
        raise Failure, 'android_app_compiler_argument_unbound' if positions.empty?

        call.slice('span_id', 'arguments_sha256').merge('argument_positions' => positions.map { |arg| arg.values_at('argument_index', 'element_index') })
      end
      result = { 'component' => component, 'task' => task,
        'resolver' => graph.slice('module', 'scope', 'usage', 'platforms').merge('graph_sha256' => Maintenance.digest(graph)),
        'path' => path, 'identity' => identity, 'consumers' => consumers }
      result.merge!('archive_path' => archive_path, 'archive_identity' => fingerprint(capture, archive_path)) if extension == 'aar'
      result
    end

    def fingerprint(capture, path)
      row = capture.fetch('inputs').fetch(path)
      identity = row.fetch('identity')
      raise Failure, 'android_app_library_input_unfingerprinted' unless row['state'] == 'fingerprinted'

      AssessmentOwnership.identity!(identity)
      identity
    end

    def bind(selection, libraries, key, checksums: {})
      proof = PROOFS.fetch(key)
      gap = proof.fetch(:gap)
      result = { 'scope' => proof.fetch(:scope), 'state' => 'incomplete', 'gaps' => [gap], 'bindings' => [] }
      return result.merge('reason' => selection.fetch('reason')) unless selection['state'] == 'selected'
      return result.merge('reason' => 'android_app_library_capture_unbound') unless selection['capture_sha256'] == libraries['capture_sha256']

      bindings = selection.fetch('bindings').map do |row|
        next row if row['state'] == 'incomplete'

        bind_publication(row, libraries, proof.fetch(:extension), key == CHECKSUM_PROOF ? checksums : {})
      end
      matched = bindings.count { |row| row['state'] == 'matched' }
      if key == AAR_CLASSPATH_PROOF
        result['selected_bindings'] = bindings.size
        result['unmatched_reasons'] = bindings.filter_map { |row| row['reason'] }.tally.sort.to_h
        return result.merge('state' => 'not_applicable', 'gaps' => [], 'matched_bindings' => 0) if bindings.empty?
      end
      expected = proof[:components] ? proof.fetch(:components).size * TASKS.size : bindings.size
      complete = matched == expected && matched == bindings.size
      result.merge('state' => complete ? 'matched' : 'incomplete', 'gaps' => complete ? [] : [gap], 'capture_sha256' => selection['capture_sha256'],
        'matched_bindings' => matched, 'bindings' => bindings)
    end

    def bind_publication(row, libraries, extension, checksums)
      incomplete = row.merge('state' => 'incomplete', 'reason' => 'android_app_library_publication_unbound')
      lead = AssessmentCompilerLibraries.lead(row.fetch('path'))
      return incomplete unless lead.values_at('component', 'extension', 'classifier') == [row['component'], extension, nil]

      references = libraries.fetch('references', []).select { |reference| reference['url'] == lead['url'] }
      return incomplete unless references.one?

      reference = references.first
      digest = Maintenance.digest(reference)
      return incomplete unless reference.values_at('component', 'state', 'extension', 'classifier') ==
        [row['component'], 'collected', extension, nil]

      if reference['authority'] == 'published_sha256_sidecar'
        return incomplete unless checksums[lead['url']] == reference && extension == 'jar' && lead['member'].nil? &&
          input_matches?(libraries, row.fetch('path'), row.fetch('identity'), lead, digest, 'published_library_bytes_match') &&
          reference['identity'] == row.fetch('identity').slice('sha256')

        # A publisher sidecar establishes the digest. The file size in the
        # selected identity comes from the bound local compiler capture.
        return row.merge('state' => 'matched', 'reference_sha256' => digest, 'publisher_authority' => reference.fetch('authority'),
          'publisher_identity' => reference.fetch('identity'), 'publisher_receipt_sha256' => reference.fetch('receipt_sha256'))
      end

      return incomplete unless reference.values_at('authority', 'request_url') == ['published_artifact_bytes', lead['url']]

      if extension == 'aar'
        return incomplete unless input_matches?(libraries, row.fetch('path'), row.fetch('identity'), lead, digest, 'published_aar_member_bytes_match') &&
          input_matches?(libraries, row.fetch('archive_path'), row.fetch('archive_identity'), lead.merge('member' => nil), digest, 'published_library_bytes_match') &&
          reference['identity'] == row.fetch('archive_identity').slice('sha256', 'bytes') &&
          reference.dig('members', 'classes.jar', 'identity') == row.fetch('identity').slice('sha256', 'bytes')

        row = row.merge('member' => 'classes.jar')
      else
        return incomplete unless lead['member'].nil? && !reference.key?('members') &&
          input_matches?(libraries, row.fetch('path'), row.fetch('identity'), lead, digest, 'published_library_bytes_match') &&
          reference['identity'] == row.fetch('identity').slice('sha256', 'bytes')
      end

      row.merge('state' => 'matched', 'reference_sha256' => digest)
    end

    def input_matches?(libraries, path, identity, lead, digest, state)
      matches = libraries.fetch('bindings', []).select { |input| input['path'] == path }
      matches.one? && matches.first.values_at('verified', 'state', 'identity', 'lead', 'reference_sha256') ==
        [true, state, identity, lead, digest]
    end
  end
end
