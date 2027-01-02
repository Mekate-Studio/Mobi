# frozen_string_literal: true

require_relative 'assessment_compiler_libraries'
require_relative 'assessment_android_guava'

module Maintenance
  # Join the Toolchain resolver, verified publication and actual compiler
  # argument. Preserve the graph scope that supplied each coordinate.
  module AssessmentAndroidAppOwnership
    AAR_PROOF = 'android_app_aar_ownership'
    AAR_CLASSPATH_PROOF = 'android_app_aar_classpath_ownership'
    AAR_COMPILER_PROOF = 'android_app_aar_compiler_members'
    AAR_COMPILER_GAP = 'android_app_aar_compiler_member_bytes_unproven'
    MAPLIBRE_COMPILER_PROOF = 'maplibre_android_classpath_ownership'
    MAPLIBRE_COMPILER_GAP = 'maplibre_android_compiler_member_bytes_unproven'
    GEOJSON = { 'group' => 'org.maplibre.gl', 'name' => 'android-sdk-geojson', 'version' => '6.0.1' }.freeze
    GEOJSON_PATH = AssessmentCompilerLibraries::CACHE +
      "org/maplibre/gl/android-sdk-geojson/#{GEOJSON.fetch('version')}/android-sdk-geojson-#{GEOJSON.fetch('version')}.jar"
    GEOJSON_COMPILER_PROOF = 'android_geojson_compiler_ownership'
    GEOJSON_COMPILER_GAP = 'android_geojson_compiler_bytes_unproven'
    JAR_CLASSPATH_PROOF = 'android_app_jar_classpath_ownership'
    CHECKSUM_PROOF = 'android_app_checksum_jar_ownership'
    CHECKSUM_PROOFS = [CHECKSUM_PROOF, JAR_CLASSPATH_PROOF].freeze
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
      JAR_CLASSPATH_PROOF => {
        extension: 'jar', scope: 'toolchain_android_app_compile_classpath_and_published_jars',
        gap: 'android_app_jar_classpath_owners_unproven'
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
          if key == AAR_CLASSPATH_PROOF
            runtime_graphs = app_graphs.select { |candidate| candidate.values_at('scope', 'usage', 'platforms') == ['runtime', graph.fetch('usage'), ['android']] }
            next aar_classpath(graph, calls, task, capture, runtime_graphs: runtime_graphs)
          end
          if key == JAR_CLASSPATH_PROOF
            runtime_graphs = app_graphs.select { |candidate| candidate.values_at('scope', 'usage', 'platforms') == ['runtime', graph.fetch('usage'), ['android']] }
            guava = if task == AssessmentAndroidGuava::TEST_TASK && owners['toolchain_version'] == '0.14.1'
                      AssessmentAndroidGuava.trace_for(calls, spans, spans_by_id)
                    end
            next jar_classpath(graph, calls, task, capture, runtime_graphs: runtime_graphs, guava: guava)
          end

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

    def selected_versions(graph, group, name)
      coordinates = graph.fetch('nodes').filter_map do |node|
        next unless node['constraint'] == false

        coordinate = node['coordinate']
        coordinate if coordinate&.values_at('group', 'name') == [group, name]
      end
      coordinates.map { |coordinate| coordinate.fetch('selected') }.uniq
    end

    def selected_component(graph, group, name, extension)
      selected = selected_versions(graph, group, name)
      version = selected.first&.delete_suffix('@' + extension)
      unless selected.one? && version.to_s.match?(/\A[0-9A-Za-z_.+\-]+\z/)
        raise Failure, 'android_app_resolver_component_unbound'
      end

      { 'group' => group, 'name' => name, 'version' => version }
    end

    def classpath_paths(calls)
      paths = calls.flat_map do |call|
        call.fetch('library_inputs').filter_map do |input|
          path = input.fetch('path')
          path if input['role'] == 'classpath' && path.start_with?(AssessmentCompilerLibraries::CACHE)
        end
      end.uniq.sort
      raise Failure, 'compiler_classpath_input_limit' if paths.size > AssessmentClasspaths::MAX_INPUTS

      paths
    end

    def aar_member_path?(path)
      AssessmentCompilerLibraries::AAR_MEMBERS.any? { |member| path.end_with?('/' + member) }
    end

    def aar_classpath(graph, calls, task, capture, runtime_graphs:)
      paths = classpath_paths(calls).select { |path| aar_member_path?(path) }
      fixed_components = PROOFS.fetch(AAR_PROOF).fetch(:components)
      paths.filter_map do |path|
        row = { 'path' => path, 'task' => task }
        component, member = AssessmentCompilerLibraries.lead(path).values_at('component', 'member')
        group, name = component.values_at('group', 'name')
        next if member == 'classes.jar' && fixed_components.include?([group, name])

        row['component'] = component
        resolver = graph
        # A runtime graph can supply the owner of the independently observed
        # compiler input only when compile resolution supplied no selection.
        if selected_versions(graph, group, name).empty?
          raise Failure, 'android_app_aar_runtime_graph_unbound' unless runtime_graphs.one?

          resolver = runtime_graphs.first
        end
        unless selected_component(resolver, group, name, 'aar') == component
          raise Failure, 'android_app_aar_classpath_version_mismatch'
        end

        select_artifact(resolver, component, 'aar', calls, task, capture, aar_member: member, require_archive: resolver.equal?(graph))
      rescue Failure, KeyError => error
        row.merge('state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'android_app_library_selection_unavailable')
      end
    end

    def jar_classpath(graph, calls, task, capture, runtime_graphs:, guava:)
      paths = classpath_paths(calls).select { |path| path.end_with?('.jar') && !aar_member_path?(path) }
      fixed_components = PROOFS.values.select { |proof| proof.fetch(:extension) == 'jar' }.flat_map { |proof| proof.fetch(:components, []) }
      paths.filter_map do |path|
        row = { 'path' => path, 'task' => task }
        lead = AssessmentCompilerLibraries.lead(path)
        component = lead.fetch('component')
        group, name = component.values_at('group', 'name')
        next if lead['classifier'].nil? && fixed_components.include?([group, name])

        row['component'] = component
        raise Failure, 'android_app_jar_classpath_classifier_unbound' if lead['classifier']

        # A matching publisher digest cannot reconcile a different graph
        # coordinate. Keep the compiler path and the compile selection visible.
        unless selected_component(graph, group, name, 'jar') == component
          row['graph_selected_versions'] = selected_versions(graph, group, name)
          unless guava && path == AssessmentAndroidGuava::JAR_PATH && row['graph_selected_versions'] == [AssessmentAndroidGuava::GRAPH_VERSION] &&
            runtime_graphs.one? && selected_versions(runtime_graphs.first, group, name) == [AssessmentAndroidGuava::GRAPH_VERSION]
            raise Failure, 'android_app_jar_classpath_version_mismatch'
          end

          row['guava_task_resolution'] = guava.merge('runtime_graph_sha256' => Maintenance.digest(runtime_graphs.first))
        end

        row.merge(select_artifact(graph, component, 'jar', calls, task, capture))
      rescue Failure, KeyError => error
        row.merge('state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'android_app_library_selection_unavailable')
      end
    end

    def select_artifact(graph, component, extension, calls, task, capture, aar_member: 'classes.jar', require_archive: true)
      group, name, version = component.values_at('group', 'name', 'version')
      stem = "#{AssessmentCompilerLibraries::CACHE}#{group.tr('.', '/')}/#{name}/#{version}/#{name}-#{version}"
      archive_path = stem + '.' + extension
      path = extension == 'aar' ? stem + '/' + aar_member : archive_path
      identity = fingerprint(capture, path)

      consumers = calls.map do |call|
        positions = call.fetch('library_inputs').select { |arg| arg.values_at('role', 'path') == ['classpath', path] }
        raise Failure, 'android_app_compiler_argument_unbound' if positions.empty?

        call.slice('span_id', 'arguments_sha256').merge('argument_positions' => positions.map { |arg| arg.values_at('argument_index', 'element_index') })
      end
      result = { 'component' => component, 'task' => task,
        'resolver' => graph.slice('module', 'scope', 'usage', 'platforms').merge('graph_sha256' => Maintenance.digest(graph)),
        'path' => path, 'identity' => identity, 'consumers' => consumers }
      if extension == 'aar'
        result['member'] = aar_member
        if capture.fetch('inputs').key?(archive_path)
          result.merge!('archive_path' => archive_path, 'archive_identity' => fingerprint(capture, archive_path))
        elsif require_archive
          raise Failure, 'android_app_aar_archive_capture_missing'
        end
      end
      result
    end

    def fingerprint(capture, path)
      row = capture.fetch('inputs').fetch(path)
      identity = row.fetch('identity')
      raise Failure, 'android_app_library_input_unfingerprinted' unless row['state'] == 'fingerprinted'

      AssessmentOwnership.identity!(identity)
      identity
    end

    def maplibre_compiler_reads(capture, traces)
      compiler_jar_reads(capture, traces, AssessmentCompilerLibraries::MAPLIBRE_MEMBER_PATH, AssessmentAndroidResourceJar::MAPLIBRE_CAPTURE)
    end

    def compiler_jar_calls(capture, path)
      capture.fetch('invocations').select do |call|
        call.fetch('library_inputs').any? { |input| input['path'] == path }
      end
    end

    def compiler_jar_reads(capture, traces, path, key)
      identity = fingerprint(capture, path)
      calls = compiler_jar_calls(capture, path)
      return if calls.empty? || calls.any? do |call|
        call.values_at('producer', 'module', 'platform', 'input_gaps') != ['kotlin-compilation', 'android-app', 'android', []] ||
          call.fetch('library_inputs').any? { |input| input['path'] == path && input['role'] != 'classpath' }
      end

      reader = AssessmentAndroidResourceJar
      reader.scoped_compiler_reads(capture, traces, identity, calls, capture[key],
        byte_limit: reader::MAPLIBRE_JAR_LIMIT, event_limit: reader::MAPLIBRE_EVENTS_PER_COMMAND)
    rescue Failure, KeyError, TypeError, NoMethodError
      nil
    end

    def selected_aar_compiler_members(capture, traces)
      reader = AssessmentAndroidResourceJar
      cache = AssessmentCompilerLibraries::CACHE
      observed = capture[reader::AAR_CAPTURE]
      by_path = Hash.new { |hash, path| hash[path] = [] }
      capture.fetch('invocations').each do |call|
        next unless call.values_at('producer', 'module', 'platform') == ['kotlin-compilation', 'android-app', 'android']

        classpath_paths([call]).each do |path|
          if path.start_with?(cache) && aar_member_path?(path) && path != AssessmentCompilerLibraries::MAPLIBRE_MEMBER_PATH
            by_path[path] << call
          end
        end
      end
      by_path.sort.map do |path, calls|
        member = { 'path' => path }
        lead = AssessmentCompilerLibraries.lead(path)
        member.merge!(lead.slice('component', 'member'))
        if observed && calls.all? { |call| call.fetch('input_gaps').empty? }
          windows = observed.transform_values do |window|
            window.slice('start_ns', 'end_ns').merge('events' => window.fetch('members').fetch(path, []))
          end
          member['reads'] = reader.scoped_compiler_reads(capture, traces, fingerprint(capture, path), calls, windows,
            byte_limit: reader::AAR_MEMBER_LIMIT, event_limit: reader::AAR_MEMBER_EVENTS_PER_COMMAND)
        end
        member
      rescue Failure, KeyError, TypeError, NoMethodError
        member
      end
    end

    def bind_aar_compiler_members(selections, aar_proofs)
      rows_by_path = aar_proofs.flat_map { |proof| Array(proof && proof['bindings']) }.group_by { |row| row.fetch('path') }
      members = selections.map do |selection|
        member = selection.slice('path', 'component', 'member')
        reads = selection['reads']
        rows = rows_by_path.fetch(member.fetch('path'), [])
        match = matching_aar_compiler_member(reads, rows, member.fetch('component', nil), member.fetch('member', nil))
        next member.merge('state' => 'incomplete') unless match

        entries = reads.fetch('matched_spans').sum { |span| span.fetch('entry_reads') }
        member.merge(match).merge('state' => 'matched', 'compiler_reads' => reads,
          'read_scope' => entries.positive? ? 'class_entries_read' : 'archive_index_read')
      end
      by_component = members.group_by { |row| row['component'] }
      verified = by_component.filter_map do |component, paths|
        component if component && paths.all? { |row| row['state'] == 'matched' } &&
          paths.map { |row| row.fetch('publisher_receipt_sha256') }.uniq.one?
      end
      complete = verified.size == by_component.size
      { 'state' => complete ? 'matched' : 'incomplete', 'gaps' => complete ? [] : [AAR_COMPILER_GAP],
        'selected_members' => members.size, 'matched_members' => members.count { |row| row['state'] == 'matched' },
        'members' => members, 'verified_components' => verified }
    end

    def matching_aar_compiler_member(reads, rows, component, name)
      return unless reads && reads['state'] == 'compiler_archive_bytes_matched' && component && name && !rows.empty?
      return unless rows.all? do |row|
        row.values_at('state', 'component', 'member', 'identity') == ['matched', component, name, reads.fetch('identity')]
      end

      spans = reads.fetch('matched_spans').map { |span| span.fetch('span_id') }.sort
      return unless spans == rows.flat_map { |row| row.fetch('consumers').map { |consumer| consumer.fetch('span_id') } }.sort

      references = rows.map { |row| row.fetch('reference_sha256') }.uniq
      receipts = rows.map { |row| row.fetch('publisher_receipt_sha256') }.uniq
      return unless references.one? && receipts.one?

      { 'identity' => reads.fetch('identity'), 'reference_sha256' => references.first, 'publisher_receipt_sha256' => receipts.first }
    end

    def bind_maplibre_compiler(reads, aar_proof)
      component = AssessmentCompilerLibraries::MAPLIBRE
      incomplete = { 'state' => 'incomplete', 'component' => component, 'gaps' => [MAPLIBRE_COMPILER_GAP] }
      return incomplete unless reads && reads['state'] == 'compiler_archive_bytes_matched'

      path = AssessmentCompilerLibraries::MAPLIBRE_MEMBER_PATH
      rows = Array(aar_proof && aar_proof['bindings']).select { |row| row['path'] == path }
      return incomplete unless rows.map { |row| row.fetch('task') }.sort == TASKS.values.sort &&
        rows.all? do |row|
          row.values_at('state', 'component', 'member', 'local_archive_state', 'identity') ==
            ['matched', component, 'classes.jar', 'publisher_match', reads.fetch('identity')]
        end

      spans = reads.fetch('matched_spans')
      return incomplete unless spans.any? { |span| span.fetch('entry_reads').positive? } &&
        spans.map { |span| span.fetch('span_id') }.sort ==
        rows.flat_map { |row| row.fetch('consumers').map { |consumer| consumer.fetch('span_id') } }.sort

      references = rows.map { |row| row.fetch('reference_sha256') }.uniq
      receipts = rows.map { |row| row.fetch('publisher_receipt_sha256') }.uniq
      return incomplete unless references.one? && receipts.one?

      { 'state' => 'matched', 'component' => component, 'path' => path, 'member' => 'classes.jar',
        'identity' => reads.fetch('identity'), 'compiler_reads' => reads, 'reference_sha256' => references.first,
        'publisher_receipt_sha256' => receipts.first, 'gaps' => [] }
    end

    def bind_geojson_compiler(input, libraries, checksums:)
      result = { 'state' => 'incomplete', 'component' => GEOJSON, 'path' => GEOJSON_PATH, 'gaps' => [GEOJSON_COMPILER_GAP] }
      reads, selection = input.values_at('reads', 'selection')
      return result unless reads && reads['state'] == 'compiler_archive_bytes_matched' &&
        selection['state'] == 'selected' && libraries['capture_sha256'] && selection['capture_sha256'] == libraries['capture_sha256']

      rows = selection.fetch('bindings')
      return result unless rows.all? { |row| row.values_at('path', 'component') == [GEOJSON_PATH, GEOJSON] }

      rows = rows.map { |row| bind_publication(row, libraries, 'jar', checksums) }
      return result unless rows.map { |row| row.fetch('task') }.sort == TASKS.values.sort &&
        rows.all? do |row|
          row.values_at('state', 'component', 'identity') == ['matched', GEOJSON, reads.fetch('identity')]
        end

      spans = reads.fetch('matched_spans')
      return result unless spans.any? { |span| span['compiler_module'] == 'android-app' && span.fetch('entry_reads').positive? } &&
        spans.map { |span| span.fetch('span_id') }.sort ==
        rows.flat_map { |row| row.fetch('consumers').map { |consumer| consumer.fetch('span_id') } }.sort

      references = rows.map { |row| row.fetch('reference_sha256') }.uniq
      receipts = rows.map { |row| row.fetch('publisher_receipt_sha256') }.uniq
      return result unless references.one? && receipts.one?

      result.merge('state' => 'matched', 'gaps' => [], 'identity' => reads.fetch('identity'), 'compiler_reads' => reads,
        'reference_sha256' => references.first, 'publisher_receipt_sha256' => receipts.first)
    end

    def bind(selection, libraries, key, checksums: {}, guava_metadata: nil)
      proof = PROOFS.fetch(key)
      gap = proof.fetch(:gap)
      result = { 'scope' => proof.fetch(:scope), 'state' => 'incomplete', 'gaps' => [gap], 'bindings' => [] }
      return result.merge('reason' => selection.fetch('reason')) unless selection['state'] == 'selected'
      return result.merge('reason' => 'android_app_library_capture_unbound') unless selection['capture_sha256'] == libraries['capture_sha256']

      bindings = selection.fetch('bindings').map do |row|
        next row if row['state'] == 'incomplete'

        if row['guava_task_resolution']
          unless guava_metadata && guava_metadata['state'] == 'matched'
            next row.merge('state' => 'incomplete', 'reason' => guava_metadata&.fetch('reason') || 'guava_module_metadata_unavailable')
          end
          row = row.merge('guava_variant_publication' => guava_metadata)
        end
        bind_publication(row, libraries, proof.fetch(:extension), CHECKSUM_PROOFS.include?(key) ? checksums : {},
          allow_member_only: key == AAR_CLASSPATH_PROOF && row.dig('resolver', 'scope') == 'runtime')
      end
      matches = bindings.select { |row| row['state'] == 'matched' }
      matched = matches.size
      if key == AAR_CLASSPATH_PROOF || key == JAR_CLASSPATH_PROOF
        result['selected_bindings'] = bindings.size
        result['unmatched_reasons'] = bindings.filter_map { |row| row['reason'] }.tally.sort.to_h
        return result.merge('state' => 'not_applicable', 'gaps' => [], 'matched_bindings' => 0) if bindings.empty?
      end
      if key == AAR_CLASSPATH_PROOF
        result['matched_by_graph'] = matches.map { |row| row.dig('resolver', 'scope') }.tally.sort.to_h
        result['matched_by_member'] = matches.map { |row| row.fetch('member') }.tally.sort.to_h
        result['matched_without_local_aar'] = matches.count { |row| row['local_archive_state'] == 'not_captured' }
      elsif key == JAR_CLASSPATH_PROOF
        result['matched_by_authority'] = matches.map { |row| row.fetch('publisher_authority') }.tally.sort.to_h
        result['task_resolved_bindings'] = matches.count { |row| row['guava_task_resolution'] }
      end
      expected = proof[:components] ? proof.fetch(:components).size * TASKS.size : bindings.size
      complete = matched == expected && matched == bindings.size
      result.merge('state' => complete ? 'matched' : 'incomplete', 'gaps' => complete ? [] : [gap], 'capture_sha256' => selection['capture_sha256'],
        'matched_bindings' => matched, 'bindings' => bindings)
    end

    def bind_publication(row, libraries, extension, checksums, allow_member_only: false)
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

      return incomplete unless reference['authority'] == 'published_artifact_bytes' &&
        AssessmentCompilerPlugins.publication_receipt_urls(lead.fetch('url')).include?(reference['request_url'])

      if extension == 'aar'
        return bind_aar_publication(row, libraries, lead, reference, digest, allow_member_only: allow_member_only) || incomplete
      end

      return incomplete unless lead['member'].nil? && !reference.key?('members') &&
        input_matches?(libraries, row.fetch('path'), row.fetch('identity'), lead, digest, 'published_library_bytes_match') &&
        reference['identity'] == row.fetch('identity').slice('sha256', 'bytes') && reference['receipt_sha256'].to_s.match?(/\A[0-9a-f]{64}\z/)

      row.merge('state' => 'matched', 'reference_sha256' => digest, 'publisher_authority' => reference.fetch('authority'),
        'publisher_identity' => reference.fetch('identity'), 'publisher_receipt_sha256' => reference.fetch('receipt_sha256'))
    end

    def bind_aar_publication(row, libraries, lead, reference, digest, allow_member_only:)
      publisher = reference.fetch('identity')
      AssessmentOwnership.identity!(publisher)
      member = row.fetch('member')
      return unless reference['receipt_sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) &&
        AssessmentCompilerLibraries::AAR_MEMBERS.include?(member) && lead['member'] == member &&
        reference.dig('members', member, 'identity') == row.fetch('identity').slice('sha256', 'bytes') &&
        input_matches?(libraries, row.fetch('path'), row.fetch('identity'), lead, digest, 'published_aar_member_bytes_match')

      archive = row['archive_identity']
      if archive
        return unless publisher == archive.slice('sha256', 'bytes') &&
          input_matches?(libraries, row.fetch('archive_path'), archive, lead.merge('member' => nil), digest, 'published_library_bytes_match')
      else
        return unless allow_member_only
      end

      row.merge('state' => 'matched', 'reference_sha256' => digest,
        'publisher_identity' => publisher, 'publisher_receipt_sha256' => reference.fetch('receipt_sha256'),
        'local_archive_state' => archive ? 'publisher_match' : 'not_captured')
    rescue Failure, KeyError
      nil
    end

    def input_matches?(libraries, path, identity, lead, digest, state)
      matches = libraries.fetch('bindings', []).select { |input| input['path'] == path }
      matches.one? && matches.first.values_at('verified', 'state', 'identity', 'lead', 'reference_sha256') ==
        [true, state, identity, lead, digest]
    end
  end
end
