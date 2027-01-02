# frozen_string_literal: true

require_relative 'lib/assessment_compiler_libraries'
require_relative 'lib/release_assessment'
require_relative 'lib/assessment_security'
require_relative 'lib/assessment_publication_queue'
require_relative 'test_compiler_classpaths'
require_relative 'test_assessment_ownership'

module CompilerLibrariesTest
  MOD = Maintenance::AssessmentCompilerLibraries
  APP_OWNERS = Maintenance::AssessmentAndroidAppOwnership
  SWIFT_EXPORTER = Maintenance::AssessmentSwiftExporterClasspath
  AAR_PROOF = APP_OWNERS::AAR_PROOF
  AAR_CLASSPATH_PROOF = APP_OWNERS::AAR_CLASSPATH_PROOF
  JAR_CLASSPATH_PROOF = APP_OWNERS::JAR_CLASSPATH_PROOF
  STDLIB_PROOF = 'android_app_stdlib_ownership'
  RUNTIME_PROOF = 'android_app_runtime_jar_ownership'
  CHECKSUM_PROOF = APP_OWNERS::CHECKSUM_PROOF
  BODY = "selected library\0\xff".b.freeze
  @tests = []
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value); raise 'assertion failed' unless value; end
  def self.reject
    yield; raise 'Expected refusal'
  rescue Maintenance::Failure
    true
  end
  def self.path(suffix = 'example/library/1.0/library-1.0.jar'); MOD::CACHE + suffix; end
  def self.identity(body = BODY); { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }; end
  def self.provenance(paths = { path => BODY })
    data = AssessmentOwnershipTest.provenance
    traces = CompilerClasspathsTest.traces(['-classpath', paths.keys.join(':')])
    settings = CompilerClasspathsTest.settings
    prints = paths.to_h { |key, body| [key.delete_prefix('{home}/'), identity(body)] }
    capture = Maintenance::AssessmentClasspaths.retained(traces, settings, { 'home' => prints }, compiler_version: '2.4.10')
    data['owner_inputs'].merge!('toolchain_version' => '0.14.1', 'selected_plugin_artifacts' => {}, 'effective_settings' => settings,
      'effective_settings_sha256' => Maintenance.digest(settings), 'compiler_traces_sha256' => Maintenance.digest(traces),
      'invocations' => capture['invocations'], 'compiler_classpaths' => capture)
    data['archives'] = paths.each_with_index.map do |(_key, body), index|
      { 'scope' => 'cache', 'path' => "unknown-#{index}.jar", 'identity' => identity(body), 'metadata' => [], 'gaps' => ['no_embedded_maven_identity'] }
    end
    data
  end
  def self.spec(data = provenance); MOD.requirements(data); end
  def self.collect(specifications = { 'baseline' => spec, 'candidate' => spec }, transport: nil, max_requests: 128)
    Dir.mktmpdir do |root|
      http = Maintenance::AssessmentHTTP.new(root, max_requests: max_requests, transport: transport || ->(_url) { identity['sha256'] })
      result = MOD.collect_pair(http, specifications)
      yield result, http if block_given?
      result
    end
  end
  def self.with_limit(name, value)
    old = MOD.const_get(name); MOD.send(:remove_const, name); MOD.const_set(name, value)
    yield
  ensure
    MOD.send(:remove_const, name); MOD.const_set(name, old)
  end
  def self.aar(entries = [['classes.jar', BODY]])
    script = "import sys,json,base64,zipfile,io; out=io.BytesIO(); z=zipfile.ZipFile(out,'w'); " \
      "[z.writestr(n,base64.b64decode(b)) for n,b in json.load(sys.stdin)]; z.close(); sys.stdout.buffer.write(out.getvalue())"
    out, _err, status = Open3.capture3('/usr/bin/python3', '-c', script,
      stdin_data: JSON.generate(entries.map { |name, body| [name, [body].pack('m0')] }), binmode: true)
    raise 'fixture ZIP failed' unless status.success?
    out
  end

  def self.android_app_library_fixture(additional_aars: [], member_only_aars: [], repackaged_aars: [], additional_jars: [], additional_checksum_jars: [])
    aar_components = APP_OWNERS::PROOFS.fetch(AAR_PROOF).fetch(:components) + additional_aars
    coordinates = aar_components.map { |group, name| { 'group' => group, 'name' => name, 'selected' => '1.0' } }
    files = coordinates.to_h do |component|
      group, name = component.values_at('group', 'name')
      members = { 'classes.jar' => BODY + name }
      members['libs/repackaged.jar'] = members.fetch('classes.jar').reverse if repackaged_aars.include?([group, name])
      [path("#{group.tr('.', '/')}/#{name}/1.0/#{name}-1.0"), [members, aar(members.to_a)]]
    end
    paths = files.flat_map do |stem, (members, archive)|
      members.map { |member, body| [stem + '/' + member, body] } + [[stem + '.aar', archive]]
    end.to_h
    member_only_aars.each do |group, name|
      paths.delete(path("#{group.tr('.', '/')}/#{name}/1.0/#{name}-1.0.aar"))
    end
    jar_coordinates = APP_OWNERS::PROOFS.fetch(STDLIB_PROOF).fetch(:components).map { |group, name| [group, name, '2.4.10'] }
    jar_coordinates += [%w[dev.zacsweers.metro runtime-jvm 1.5.0], %w[com.google.code.gson gson 2.10.1]]
    jar_coordinates += additional_jars
    checksum_coordinates = [
      %w[androidx.annotation annotation-jvm 1.9.1], %w[androidx.arch.core core-common 2.2.0],
      %w[androidx.collection collection-jvm 1.5.0], %w[androidx.lifecycle lifecycle-common-jvm 2.11.0],
      %w[org.jetbrains.kotlinx kotlinx-coroutines-android 1.11.0], %w[org.jetbrains.kotlinx kotlinx-coroutines-core-jvm 1.11.0],
      %w[org.jetbrains.kotlinx kotlinx-serialization-core-jvm 1.7.3], %w[org.maplibre.gl android-sdk-geojson 6.0.1]
    ] + additional_checksum_jars
    jars = (jar_coordinates + checksum_coordinates).to_h do |group, name, version|
      coordinates << { 'group' => group, 'name' => name, 'selected' => version }
      [path("#{group.tr('.', '/')}/#{name}/#{version}/#{name}-#{version}.jar"), BODY + name]
    end
    paths.merge!(jars)
    traces = CompilerClasspathsTest.traces(['-classpath', paths.keys.join(':')], name: 'android-app')
    spans = traces.first.dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans')
    compiler = spans.shift
    APP_OWNERS::TASKS.values.each_with_index do |task, index|
      ids = (1..4).map { |offset| format('%016x', index * 4 + offset) }
      trace_id = 'f' * 32
      spans << compiler.merge('spanId' => ids[0], 'parentSpanId' => ids[1], 'traceId' => trace_id)
      ['inc: execute', 'inc: run: ' + task, 'task ' + task].each_with_index do |name, position|
        spans << { 'name' => name, 'spanId' => ids[position + 1], 'parentSpanId' => ids[position + 2], 'traceId' => trace_id }
      end
    end
    settings = CompilerClasspathsTest.settings('android-app', 'android')
    capture = Dir.mktmpdir do |home|
      paths.each do |token, body|
        file = File.join(home, token.delete_prefix('{home}/'))
        FileUtils.mkdir_p(File.dirname(file))
        File.binwrite(file, body)
      end
      Maintenance::AssessmentClasspaths.capture(traces, settings, { '{home}' => File.realpath(home) }, compiler_version: '2.4.10')
    end
    data = provenance(paths)
    data['owner_inputs'].merge!('effective_settings' => settings, 'effective_settings_sha256' => Maintenance.digest(settings),
      'compiler_traces_sha256' => Maintenance.digest(traces), 'invocations' => capture['invocations'], 'compiler_classpaths' => capture)
    scopes = APP_OWNERS::TASKS.keys.map do |usage|
      { 'module' => 'android-app', 'scope' => 'compile', 'usage' => usage, 'platforms' => ['android'],
        'nodes' => coordinates.map { |coordinate| { 'constraint' => false, 'coordinate' => coordinate.dup } } }
    end
    publications = files.to_h { |stem, (_, archive)| [MOD.lead(stem + '.aar')['url'], archive] }
    publications.merge!(jars.to_h { |token, body| [MOD.lead(token)['url'], body] })
    checksum_coordinates.each do |group, name, version|
      filename = "#{name}-#{version}.jar"
      url = MOD.lead(path("#{group.tr('.', '/')}/#{name}/#{version}/#{filename}")).fetch('url')
      publications[url + '.sha256'] = "#{Digest::SHA256.hexdigest(publications.fetch(url))}  #{filename}\n"
    end
    [{ 'format' => 'toolchain-pretty-graph-v1', 'graphs' => scopes }, data, traces, publications]
  end

  def self.android_app_publication_client(directory, publications)
    transport = lambda do |url, payload = nil|
      next JSON.generate('results' => payload.fetch('queries').map { {} }) if payload
      raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256') && !publications.key?(url)

      publications.fetch(url)
    end
    http = Maintenance::AssessmentHTTP.new(directory, transport: transport)
    queue = Maintenance::AssessmentPublicationQueue.new(path: File.join(directory, 'publication-queue.json'), binding: {})
    [http, queue]
  end

  test('standard direct publications and exact AAR member layout are only unverified leads') do
    %w[jar aar klib].each do |extension|
      lead = MOD.lead(path("example/library/1.0/library-1.0.#{extension}"))
      assert(lead['component'] == { 'group' => 'example', 'name' => 'library', 'version' => '1.0' } && lead['url'].end_with?("library-1.0.#{extension}"))
    end
    lead = MOD.lead(path('example/library/1.0/library-1.0/classes.jar'))
    assert(lead['member'] == 'classes.jar' && lead['extension'] == 'aar')
    row = spec['inputs'].first
    assert(row['state'] == 'reference_lead' && !row['verified'] && row['priority'].zero?)
  end

  test('compact Gradle hashes retain a canonical primary JAR claim only with agreeing resolver ownership') do
    component = { 'group' => 'example', 'name' => 'library', 'version' => '1.0' }
    # The captured hash directory can omit leading zeroes.
    suffix = "example/library/1.0/#{'a' * 36}/library-1.0.jar"
    lead = MOD.lead(MOD::GRADLE_CACHE + suffix)
    assert(lead.values_at('component', 'extension', 'member') == [component, 'jar', nil])
    archive = { 'scope' => 'cache', 'path' => (MOD::GRADLE_CACHE + suffix).delete_prefix('{cache}/'), 'identity' => identity }
    owner = { 'components' => [component.merge('kind' => 'maven')] }
    security = Maintenance::AssessmentSecurity
    assert(security.selected_cache_jar_claim(archive, owner).values_at('build_selected', 'identity', 'component') == [true, identity, component])
    assert(security.selected_cache_jar_claim(archive, { 'components' => [component.merge('version' => '2.0', 'kind' => 'maven')] }).nil?)
    reject { MOD.lead(MOD::GRADLE_CACHE + suffix.sub('a' * 36, 'wrong')) }
  end

  test('direct classified publications preserve exact safe filename tokens as unverified leads') do
    %w[jar aar klib].each do |extension|
      input = path("example/library/1.0/library-1.0-cinterop-utils.#{extension}")
      lead = MOD.lead(input)
      assert(lead['classifier'] == 'cinterop-utils' && lead['extension'] == extension && !lead['member'])
      assert(lead['url'].end_with?("/example/library/1.0/library-1.0-cinterop-utils.#{extension}"))
      row = spec(provenance(input => BODY))['inputs'].first
      assert(row['state'] == 'reference_lead' && !row['verified'])
    end
    assert(MOD.lead(path('example/library/1.0/library-1.0-' + 'a' * 80 + '.klib'))['classifier'].size == 80)
    ['a' * 81, '.hidden', '%2fescape', 'bad name', 'bad?query', 'bad#fragment'].each do |classifier|
      reject { MOD.lead(path('example/library/1.0/library-1.0-' + classifier + '.klib')) }
    end
    reject { MOD.lead(path('example/library/1.0/library-2.0-cinterop-utils.klib')) }
    reject { MOD.lead(path('example/library/1.0/library-1.0-classified/classes.jar')) }
  end

  test('main and classified artifacts require separate exact paired references and matching bytes') do
    classified = path('example/library/1.0/library-1.0-cinterop-utils.klib')
    body = BODY + ' native interop'
    specification = spec(provenance(path => BODY, classified => body))
    pair = { 'baseline' => specification, 'candidate' => specification }
    transport = ->(url) { identity(url.include?('-cinterop-utils.klib') ? body : BODY)['sha256'] }
    collect(pair, transport: transport) do |rows, http|
      assert(http.requests == 2)
      rows.each_value do |row|
        assert(row['coverage']['verified_inputs'] == 2 && !row['selected_classpath_proven'] && !row['adoption_authorized'])
        assert(row['references'].map { |ref| ref['url'] }.uniq.size == 2)
        assert(row['references'].find { |ref| ref['classifier'] }['classifier'] == 'cinterop-utils')
      end
    end
    collect(pair) do |rows, _http|
      row = rows['candidate']['bindings'].find { |input| input['path'] == classified }
      assert(!row['verified'] && row['state'] == 'compiler_library_published_bytes_differ')
    end
  end

  test('classifier tampering and wrong sidecar filename cannot borrow main artifact proof') do
    classified = path('example/library/1.0/library-1.0-cinterop-utils.klib')
    specification = spec(provenance(classified => BODY))
    tampered = Marshal.load(Marshal.dump(specification)); tampered['inputs'].first['lead']['classifier'] = 'other'
    reject { MOD.publications('baseline' => tampered) }
    collect({ 'baseline' => specification }, transport: ->(_url) { identity['sha256'] + '  library-1.0.jar' }) do |rows, _http|
      assert(rows['baseline']['coverage']['verified_inputs'].zero?)
      assert(rows['baseline']['gaps'].include?('compiler_library_sha256_unavailable'))
    end
  end

  test('unsafe layouts malformed classifiers snapshots and arbitrary extracted members cannot invent coordinates') do
    ['{cache}/example.jar', path('example/library/../library-1.0.jar'), path('example/library/1.0/library-1.0-.jar'),
     path('example/library/1.0-SNAPSHOT/library-1.0-SNAPSHOT.jar'), path('example/library/1.0/library-1.0/other.jar'),
     path('example/library/1.0/library-1.0.jar?x'), path('example/library/1.0/library-1.0//classes.jar')].each { |item| reject { MOD.lead(item) } }
  end

  test('capture scope settings identities and fingerprints are required before reference acquisition') do
    data = provenance; data['owner_inputs']['compiler_traces_sha256'] = 'f' * 64
    assert(spec(data)['inputs'].empty? && spec(data)['gaps'].include?('compiler_library_capture_binding_failed'))
    data = provenance; data['owner_inputs']['compiler_classpaths']['inputs'][path] = { 'state' => 'incomplete', 'gaps' => ['missing'] }
    assert(spec(data)['inputs'].first['reason'] == 'compiler_library_input_fingerprint_unavailable')
    assert(collect({ 'baseline' => spec(data), 'candidate' => spec(data) }).values.all? { |row| row['coverage']['verified_inputs'].zero? })
  end

  test('paired direct publication requests deduplicate and bind exact independent SHA256 evidence') do
    collect do |rows, http|
      assert(http.requests == 1)
      rows.each_value do |row|
        assert(row['coverage']['verified_inputs'] == 1 && row['coverage']['verified_archive_matches'] == 1)
        assert(row['references'].first['authority'] == 'published_sha256_sidecar')
        assert(row['requirements_sha256'] == Maintenance.digest(spec))
        assert(!row['selected_classpath_proven'] && !row['adoption_authorized'] && !row['retirement_authorized'])
      end
    end
  end

  test('Swift exporter JVM compile and runtime inputs require their exact tasks, graphs, and publisher receipts') do
    version = '2.5.0-RC'
    runtime = Maintenance::AssessmentSwiftExporterRuntime
    compiler_jar = path("org/jetbrains/kotlin/kotlin-compiler-embeddable/#{version}/kotlin-compiler-embeddable-#{version}.jar")
    paths = { path => BODY, compiler_jar => BODY.reverse }
    data = provenance(paths)
    traces = CompilerClasspathsTest.traces(['-classpath', paths.keys.join(':'), '-jdk-home=/qualified-jdk',
      '-module-name=swift-export', '-Xjdk-release=25'], name: SWIFT_EXPORTER::MODULE)
    traces.first['source'] = 'build/logs/amper_2026-12-22_10-42-10_67-58_run/telemetry/kotlin_cli_traces.jsonl'
    spans = traces.first.dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans')
    compiler = spans.first
    compiler.fetch('attributes').find { |a| a['key'] == 'compiler-version' }['value'] = { 'stringValue' => version }
    trace_id = 'f' * 32
    ids = %w[1000000000000001 1000000000000002 1000000000000003 1000000000000004]
    compiler.merge!('spanId' => ids.first, 'traceId' => trace_id, 'parentSpanId' => ids[1],
      'startTimeUnixNano' => '150', 'endTimeUnixNano' => '175')
    ['inc: execute', 'inc: run: ' + SWIFT_EXPORTER::TASK, 'task ' + SWIFT_EXPORTER::TASK].each_with_index do |name, index|
      spans << { 'traceId' => trace_id, 'spanId' => ids[index + 1], 'parentSpanId' => ids[index + 2], 'name' => name }
    end
    runtime_only = path('example/runtime/1/runtime-1-all.jar')
    local_jar = runtime::LOCAL_JAR
    launch_attrs = [{ 'key' => 'classpath', 'value' => { 'stringValue' => [local_jar, *paths.keys, runtime_only].join(':') } },
                    { 'key' => 'main-class', 'value' => { 'stringValue' => 'MainKt' } },
                    { 'key' => 'exit-code', 'value' => { 'intValue' => '0' } }]
    jar_attrs = [{ 'key' => 'status', 'value' => { 'stringValue' => 'CacheHit' } },
                 { 'key' => 'output-files', 'value' => { 'arrayValue' => { 'values' => [{ 'stringValue' => local_jar }] } } }]
    runtime_spans = [[runtime::TASK, 5, 9, []], ['java-exec', 6, 5, launch_attrs], [runtime::PRODUCER, 7, 9, []],
                     ['inc: run: :swift-export:jarJvm', 8, 7, jar_attrs]]
    runtime_spans.each do |name, span, parent, attributes|
      spans << { 'traceId' => trace_id, 'spanId' => format('%016x', span), 'parentSpanId' => format('%016x', parent),
                 'name' => name, 'attributes' => attributes }
    end
    settings = CompilerClasspathsTest.settings(SWIFT_EXPORTER::MODULE, 'jvm')
    settings.fetch(SWIFT_EXPORTER::MODULE).fetch('settings@jvm').fetch('kotlin')['version'] = version
    capture = Dir.mktmpdir do |root|
      paths.each do |path, body|
        file = File.join(root, path.delete_prefix('{home}/'))
        FileUtils.mkdir_p(File.dirname(file))
        File.binwrite(file, body)
      end
      Maintenance::AssessmentClasspaths.capture(traces, settings, { '{home}' => File.realpath(root) }, compiler_version: version)
    end
    owners = data.fetch('owner_inputs')
    owners.merge!('compiler_version' => version, 'effective_settings' => settings, 'effective_settings_sha256' => Maintenance.digest(settings),
      'compiler_traces_sha256' => Maintenance.digest(traces), 'invocations' => capture['invocations'], 'compiler_classpaths' => capture)
    nodes = paths.keys.map do |path|
      lead = MOD.lead(path).fetch('component')
      { 'constraint' => false, 'coordinate' => lead.slice('group', 'name').merge('selected' => lead.fetch('version')) }
    end
    graph = { 'module' => SWIFT_EXPORTER::MODULE, 'scope' => 'compile', 'usage' => 'main', 'platforms' => ['jvm'], 'nodes' => nodes }
    runtime_node = { 'constraint' => false, 'coordinate' => { 'group' => 'example', 'name' => 'runtime', 'selected' => '1' } }
    runtime_graph = graph.merge('scope' => 'runtime', 'nodes' => nodes + [runtime_node])
    graphs = { 'format' => 'toolchain-pretty-graph-v1', 'graphs' => [graph, runtime_graph] }
    runtime_body = BODY.swapcase
    downloads = { 'home' => paths.merge(runtime_only => runtime_body).to_h { |input, body| [input.delete_prefix('{home}/'), identity(body)] } }
    without_image = Maintenance::AssessmentSecurity.queries(graphs, data, compiler_traces: traces, downloaded_artifacts: downloads)
    image_proof = Maintenance::AssessmentJvmSystemImage
    image_id = identity('runtime image').merge('kind' => 'file', 'stat_sha256' => '8' * 64)
    home = Digest::SHA256.hexdigest('/qualified-jdk')
    image = { 'home_sha256' => home, 'files' => image_proof::FILES.to_h { |file| [file, image_id] } }
    member = '/modules/java.base/module-info.class'
    sample = identity('selected class').slice('sha256', 'bytes')
    event = sample.merge('pid' => 67, 'time_ns' => 168, 'compiler_module' => 'swift-export', 'home_sha256' => home, 'member' => member)
    capture[image_proof::EXPORTER_PROOF] = { 'reference_image' => image, 'references' => { member => sample }, 'windows' => {
      'ios-test' => { 'start_ns' => 100, 'end_ns' => 200, 'before' => image, 'after' => image, 'events' => [event] },
      'ios-build-debug' => { 'start_ns' => 300, 'end_ns' => 400, 'before' => image, 'after' => image, 'events' => [] }
    } }
    compiler_origin = Maintenance::AssessmentJvmCompilerJar
    capture[compiler_origin::CAPTURE] = true
    inputs = Maintenance::AssessmentSecurity.queries(graphs, data, compiler_traces: traces, downloaded_artifacts: downloads)
    assert(inputs.values_at('queries', 'archive_claims') == without_image.values_at('queries', 'archive_claims'))
    assert(inputs.fetch('jvm_compiler_jar_selection')['gaps'] == [compiler_origin::GAP])
    jdk = inputs.dig('observed_owner_inputs', image_proof::EXPORTER_PROOF)
    assert(jdk['state'] == image_proof::MATCHED && jdk.fetch('bindings').map { |binding| binding.values_at('span_id', 'command', 'identity') } ==
      [[ids.first, 'ios-test', sample]])
    derive = ->(observed, raw = traces) { image_proof.derive(observed, raw, version, proof: image_proof::EXPORTER_PROOF) }
    [{ 'pid' => 68 }, { 'time_ns' => 176 }, { 'sha256' => 'f' * 64 }, { 'compiler_module' => 'android-app' }].each do |change|
      altered = Marshal.load(Marshal.dump(capture))
      altered.dig(image_proof::EXPORTER_PROOF, 'windows', 'ios-test', 'events').first.merge!(change)
      assert(derive.call(altered)['gaps'] == [image_proof::EXPORTER_GAP])
    end
    missing = Marshal.load(Marshal.dump(capture))
    missing.dig(image_proof::EXPORTER_PROOF, 'windows', 'ios-test', 'events').clear
    assert(derive.call(missing)['gaps'] == [image_proof::EXPORTER_GAP])
    selection = inputs.fetch('swift_exporter_classpath_selection')
    assert(selection.fetch('bindings').map { |row| row.fetch('argument_positions') } == [[[0, 0]], [[0, 1]]])
    assert(SWIFT_EXPORTER.selection(graphs.merge('graphs' => [graph, graph]), owners, traces)['reason'] == 'swift_exporter_compile_graph_unbound')
    altered_traces = Marshal.load(Marshal.dump(traces))
    altered_traces.first.dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans')[3]['name'] = 'task :swift-export:compileJvmTest'
    rebound = owners.merge('compiler_classpaths' => capture.merge('traces_sha256' => Maintenance.digest(altered_traces)))
    assert(SWIFT_EXPORTER.selection(graphs, rebound, altered_traces)['reason'] == 'swift_exporter_compile_task_unbound')
    assert(derive.call(rebound.fetch('compiler_classpaths'), altered_traces)['gaps'] == [image_proof::EXPORTER_GAP])
    launch_selection = inputs.fetch('swift_exporter_runtime_selection')
    assert(launch_selection.fetch('bindings').map { |row| row.fetch('path') } == [local_jar, *paths.keys, runtime_only])
    assert(launch_selection.fetch('bindings').last['classifier'] == 'all')
    assert(runtime.selection(graphs.merge('graphs' => [graph, graph]), owners, traces, downloads)['reason'] == 'swift_exporter_runtime_graph_unbound')
    assert(runtime.selection(graphs, owners, altered_traces, downloads)['reason'] == 'swift_exporter_runtime_trace_unbound')
    wrong_parent = Marshal.load(Marshal.dump(traces))
    wrong_parent.first.dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans')[5]['parentSpanId'] = format('%016x', 9)
    changed_owner = owners.merge('compiler_traces_sha256' => Maintenance.digest(wrong_parent))
    assert(runtime.selection(graphs, changed_owner, wrong_parent, downloads)['reason'] == 'swift_exporter_runtime_launch_unbound')
    runtime_url = MOD.lead(runtime_only).fetch('url')
    publications = paths.to_h { |path, body| [MOD.lead(path).fetch('url'), body] }.merge(runtime_url => runtime_body)

    Dir.mktmpdir do |directory|
      root = File.realpath(directory)
      current, control = %w[current control].map do |name|
        target = File.join(root, name)
        FileUtils.mkdir(target)
        android_app_publication_client(target, publications)
      end
      without = inputs.reject { |key, _value| %w[swift_exporter_classpath_selection swift_exporter_runtime_selection].include?(key) }
      Maintenance::AssessmentSecurity.collect_pair(control.first, { 'baseline' => without, 'candidate' => without },
        publication_queue: control.last)
      results = Maintenance::AssessmentSecurity.collect_pair(current.first, { 'baseline' => inputs, 'candidate' => inputs },
        publication_queue: current.last)
      assert(current.first.requests == control.first.requests + 1)
      results.each_value do |receipt|
        proof = receipt.dig('compiler_library_ownership', SWIFT_EXPORTER::PROOF)
        assert(proof.values_at('state', 'selected_bindings', 'matched_bindings', 'matched_by_authority') ==
          ['matched', 2, 2, { 'published_artifact_bytes' => 2 }])
        assert(receipt.dig('compiler_library_ownership', compiler_origin::PROOF, 'gaps') == [compiler_origin::GAP])
        assert(receipt.fetch('reasons').include?(compiler_origin::GAP))
        runtime_proof = receipt.dig('compiler_library_ownership', runtime::PROOF)
        assert(runtime_proof.values_at('state', 'selected_bindings', 'fingerprinted_maven_inputs', 'matched_bindings', 'launch_count', 'runtime_publisher_matches') ==
          ['incomplete', 4, 3, 3, 1, 1])
        assert(runtime_proof.fetch('bindings').map { |row| row['state'] } == %w[producer_observed matched matched matched])
        assert(runtime_proof.dig('bindings', 3, 'publisher_scope') == 'runtime_only')
        changed = Marshal.load(Marshal.dump(launch_selection))
        changed.fetch('bindings')[1].fetch('identity')['bytes'] += 1
        assert(runtime.bind(changed, proof)['matched_bindings'] == 1)
      end
      pair = { 'baseline' => inputs, 'candidate' => inputs }
      assert(runtime.publisher_targets(pair).keys == [runtime_url])
      offline = Maintenance::AssessmentHTTP.new(root, max_requests: 0, transport: ->(_url) { raise 'unexpected acquisition' })
      assert(runtime.collect_publishers(offline, pair).values_at('state', 'reason', 'provider_requests') == ['incomplete', 'provider_request_budget', 0])
      [BODY.reverse, runtime_body.byteslice(1..)].each do |wrong|
        transport = lambda do |url|
          assert(url == runtime_url)
          wrong
        end
        client = Maintenance::AssessmentHTTP.new(root, max_requests: 1, transport: transport)
        failed = runtime.collect_publishers(client, pair)
        assert(failed.values_at('state', 'provider_requests') == ['incomplete', 1])
        assert(failed.dig('references', runtime_url, 'reason') == 'swift_exporter_runtime_publisher_bytes_differ')
      end

      libraries = results.fetch('baseline').fetch('compiler_library_ownership')
      refs = Maintenance::AssessmentSecurity.compiler_jar_evidence(libraries.fetch('references'), receipts: current.first.receipts, output: current.first.output)
      assert(SWIFT_EXPORTER.bind(selection, libraries, phase: 'baseline', publisher_jars: {})['matched_bindings'].zero?)
      url = MOD.lead(compiler_jar).fetch('url')
      reference = libraries.fetch('references').find { |reference| reference['url'] == url }
      source = 'b' * 64
      old = Maintenance.digest(reference)
      reference.merge!('authority' => 'published_artifact_range_replay', 'range_proof_phase' => 'baseline',
        'range_proof_sha256' => source, 'range_proof_packet_sha256' => 'c' * 64)
      libraries.fetch('bindings').find { |row| row['reference_sha256'] == old }['reference_sha256'] = Maintenance.digest(reference)
      libraries.fetch('publication_queue').merge!('retained_compiler_range_publications' => 2, 'retained_compiler_range_proof' => source)
      with_limit(:KOTLIN_COMPILER_JARS, { 'baseline' => { 'version' => version, 'bytes' => BODY.bytesize } }) do
        assert(SWIFT_EXPORTER.bind(selection, libraries, phase: 'baseline', publisher_jars: refs).values_at('state', 'matched_by_authority') ==
          ['matched', { 'published_artifact_bytes' => 1, 'published_artifact_range_replay' => 1 }])
        assert(SWIFT_EXPORTER.bind(selection, libraries, phase: 'candidate', publisher_jars: refs).values_at('state', 'matched_bindings') ==
          ['incomplete', 1])
      end
    end
  end

  test('the local Swift exporter JAR binds exact fresh and warm bytes to its launcher and rejects changed cache bytes') do
    local = Maintenance::AssessmentSwiftExporterLocalJar
    Dir.mktmpdir do |root|
      work = File.realpath(root)
      jar = File.join(work, local::PATH)
      FileUtils.mkdir_p(File.dirname(jar))
      File.binwrite(jar, BODY)
      identity = local.fingerprint(work)
      assert(identity == identity(BODY).merge('kind' => 'file'))

      names = %w[fresh warm]
      launches = names.map.with_index do |name, index|
        clock = 100 + 50 * index
        { 'source' => "build/logs/amper_2026-12-21_00-00-00_#{20 + index}-19_run/telemetry/kotlin_cli_traces.jsonl",
          'producer_end_ns' => clock, 'launch_start_ns' => clock + 1, 'launch_end_ns' => clock + 20,
          'local_jar_producer_status' => name == 'fresh' ? 'NoPreviousState' : 'CacheHit' }
      end
      windows = names.each_with_index.to_h do |name, index|
        clock = 100 + 50 * index
        event = { 'pid' => 100 + index, 'parent_pid' => 20 + index, 'start_ns' => clock + 3, 'end_ns' => clock + 5,
          'identity' => identity, 'main_class_sha256' => 'a' * 64 }
        [name, { 'start_ns' => clock - 10, 'end_ns' => clock + 22, 'producer_identity' => identity, 'events' => [event] }]
      end
      proof = local.bind(launches, windows)
      assert(proof['state'] == 'matched')
      assert(proof.dig('launches', 1, 'fresh_read_receipt_sha256') == proof.dig('launches', 0, 'read_receipt_sha256'))
      assert(local.bind([launches.last], windows.slice('warm'))['reason'] == 'swift_exporter_runtime_cached_local_jar_unbound')

      File.binwrite(jar, BODY.reverse)
      changed = local.fingerprint(work)
      assert(changed['bytes'] == identity['bytes'] && changed['sha256'] != identity['sha256'])
      windows.fetch('warm')['producer_identity'] = changed
      assert(local.bind(launches, windows)['reason'] == 'swift_exporter_runtime_local_jar_bytes_changed')
      event = windows.dig('warm', 'events', 0)
      event['identity'] = changed
      assert(local.bind(launches, windows)['reason'] == 'swift_exporter_runtime_cached_local_jar_unbound')
      event['parent_pid'] += 1
      assert(local.bind(launches, windows)['reason'] == 'swift_exporter_runtime_local_jar_bytes_unproven')
    end
  end

  test('Swift exporter fresh and cached launches require the mapped JDK file identities of their own processes') do
    jdk = Maintenance::AssessmentSwiftExporterRuntimeJdk
    launcher = Maintenance::AssessmentSwiftExporterRuntime
    java = '/qualified-jdk/bin/java'
    executable = Digest::SHA256.hexdigest(java)
    image = { 'home_sha256' => 'a' * 64, 'java_executable_sha256' => executable, 'files' => Maintenance::AssessmentMappedJdk::FILES.each_with_index.to_h do |name, index|
      [name, identity(name).merge('kind' => 'file', 'device' => 7, 'inode' => 40 + index, 'stat_sha256' => 'b' * 64)]
    end }
    mapped = image.fetch('files').transform_values { |entry| entry.slice('device', 'inode', 'sha256', 'bytes') }
    jar = identity(BODY).merge('kind' => 'file')
    attributes = ->(values) do
      values.map do |key, value|
        field = case value
                when Integer then { 'intValue' => value.to_s }
                when Array then { 'arrayValue' => { 'values' => value.map { |item| { 'stringValue' => item } } } }
                else { 'stringValue' => value }
                end
        { 'key' => key, 'value' => field }
      end
    end
    windows = {}
    jar_windows = {}
    traces = jdk::COMMANDS.each_with_index.map do |command, index|
      base = 100 + 50 * index
      pid = 60 + index
      parent = 20 + index
      status = index.zero? ? 'NoPreviousState' : 'CacheHit'
      trace_id = format('%032x', index + 10)
      spans = [
        [launcher::TASK, 1, 5, {}, base],
        ['java-exec', 2, 1, { 'classpath' => [launcher::LOCAL_JAR, path].join(':'), 'main-class' => 'MainKt',
          'exit-code' => 0, 'java-executable' => java, 'java-version' => '25.0.5.1' }, base + 1],
        [launcher::PRODUCER, 3, 5, {}, base - 4],
        ['inc: run: :swift-export:jarJvm', 4, 3, { 'status' => status, 'output-files' => [launcher::LOCAL_JAR] }, base - 3]
      ].map do |name, id, ancestor, values, start|
        { 'name' => name, 'traceId' => trace_id, 'spanId' => format('%016x', id), 'parentSpanId' => format('%016x', ancestor),
          'attributes' => attributes.call(values), 'startTimeUnixNano' => start.to_s, 'endTimeUnixNano' => (id == 4 ? base : base + 20).to_s }
      end
      window = { 'start_ns' => base - 10, 'end_ns' => base + 25 }
      jar_windows[command] = window.merge('producer_identity' => jar, 'events' => [
        { 'pid' => pid, 'parent_pid' => parent, 'start_ns' => base + 2, 'end_ns' => base + 3, 'identity' => jar, 'main_class_sha256' => 'c' * 64 }
      ])
      windows[command] = window.merge('before' => image, 'after' => image,
        'event' => { 'pid' => pid, 'start_ns' => base + 4, 'end_ns' => base + 8, 'java_executable_sha256' => executable, 'files' => mapped })
      { 'source' => "build/logs/amper_2026-12-22_10-42-10_#{parent}-19_run/telemetry/kotlin_cli_traces.jsonl",
        'payloads' => [{ 'resourceSpans' => [{ 'scopeSpans' => [{ 'spans' => spans }] }] }] }
    end
    owners = { 'compiler_traces_sha256' => Maintenance.digest(traces), 'swift_exporter_local_jar' => jar_windows, jdk::PROOF => windows }
    proof = jdk.derive(traces, owners)
    assert(proof['state'] == jdk::MATCHED && proof['launches'].map { |launch| launch['local_jar_producer_status'] } == %w[NoPreviousState CacheHit])
    [
      ->(input) { input.fetch('event')['pid'] -= 1 },
      ->(input) { input.fetch('event')['end_ns'] += 40 },
      ->(input) { input.fetch('event')['java_executable_sha256'] = 'f' * 64 },
      ->(input) { input['after'] = {} },
      ->(input) { input.dig('event', 'files', 'bin/java')['sha256'] = 'f' * 64 },
      ->(input) { input.dig('event', 'files', 'lib/modules')['inode'] += 1 },
      ->(input) { input.dig('event', 'files', 'lib/modules')['sha256'] = 'f' * 64 }
    ].each do |change|
      altered = Marshal.load(Marshal.dump(owners))
      change.call(altered.dig(jdk::PROOF, 'ios-build-debug'))
      assert(jdk.derive(traces, altered)['gaps'] == [jdk::GAP])
    end
  end

  test('the running JVM compiler requires a phase-bound whole JAR receipt for all twelve spans') do
    compiler = Maintenance::AssessmentJvmCompilerJar
    image = Maintenance::AssessmentJvmSystemImage
    now = Time.utc(2026, 12, 22)
    roles = { image::PROOF => image::MODULES, image::SHARED_PROOF => image::SHARED_MODULES,
      image::EXPORTER_PROOF => [image::EXPORTER_MODULE] }
    MOD::KOTLIN_COMPILER_JARS.each do |phase, spec|
      version, bytes = spec.values_at('version', 'bytes')
      jar = { 'name' => "kotlin-compiler-embeddable-#{version}.jar", 'sha256' => phase == 'baseline' ? 'a' * 64 : 'b' * 64, 'bytes' => bytes }
      sequence = 0
      images = roles.transform_values do |modules|
        { 'state' => image::MATCHED, 'bindings' => modules.map do |mod|
          sequence += 1
          { 'trace_id' => 'f' * 32, 'span_id' => format('%016x', sequence), 'compiler_module' => mod,
            'command' => mod == image::EXPORTER_MODULE ? 'ios-test' : 'android-test', 'compiler_jar' => jar.dup }
        end }
      end
      selection = compiler.selection(images, version)
      assert(selection['state'] == 'selected' && selection.fetch('bindings').size == 12)
      reference = { 'url' => MOD.kotlin_compiler_jar_url(version), 'state' => 'collected', 'extension' => 'jar',
        'authority' => 'published_artifact_range_replay', 'range_proof_phase' => phase, 'identity' => jar.slice('sha256', 'bytes'),
        'receipt_sha256' => 'c' * 64, 'range_proof_sha256' => 'd' * 64, 'range_proof_packet_sha256' => 'e' * 64,
        'retrieved_at' => (now - 10).iso8601 }
      bind = ->(refs) { compiler.bind(selection, refs, phase: phase, now: now, max_age_seconds: 86_400) }
      assert(bind.call([reference])['state'] == compiler::MATCHED)
      wrong_phase = phase == 'baseline' ? 'candidate' : 'baseline'
      [
        [], [reference, reference], [reference.merge('range_proof_phase' => wrong_phase)],
        [reference.merge('authority' => 'published_sha256_sidecar')], [reference.merge('retrieved_at' => (now - 86_401).iso8601)],
        [reference.merge('identity' => { 'sha256' => '9' * 64, 'bytes' => bytes })]
      ].each { |refs| assert(bind.call(refs)['gaps'] == [compiler::GAP]) }

      altered = Marshal.load(Marshal.dump(images))
      altered.dig(image::SHARED_PROOF, 'bindings').first.fetch('compiler_jar')['sha256'] = '8' * 64
      assert(compiler.selection(altered, version)['gaps'] == [compiler::GAP])
      images.dig(image::EXPORTER_PROOF, 'bindings').first.delete('compiler_jar')
      assert(compiler.selection(images, version)['gaps'] == [compiler::GAP])
    end
  end

  test('malformed oversized mismatched and unavailable checksum references remain gaps') do
    ['0' * 64, 'sha1-only', 'a' * 4097, identity['sha256'] + ' wrong.jar'].each do |body|
      result = collect(transport: ->(_url) { body })['baseline']
      assert(result['coverage']['verified_inputs'].zero? && result['gaps'].any? { |gap| gap.match?(/differ|sha256_unavailable|provider_response_size/) })
    end
    result = collect(transport: ->(_url) { raise Maintenance::Failure, 'provider_http_404' })
    assert(result.values.all? { |row| row['gaps'].include?('provider_http_404') })
    collect(transport: ->(_url) { identity['sha256'].upcase + "  *library-1.0.jar\n" }) { |rows, _http| assert(rows['baseline']['coverage']['verified_inputs'] == 1) }
  end

  test('published AAR and extracted member share one request and preserve both identities') do
    body = aar; member_path = path('example/library/1.0/library-1.0/classes.jar')
    data = provenance(path('example/library/1.0/library-1.0.aar') => body, member_path => BODY)
    collect({ 'baseline' => spec(data), 'candidate' => spec(data) }, transport: ->(_url) { body }) do |rows, http|
      assert(http.requests == 1 && rows['baseline']['coverage']['verified_inputs'] == 2)
      ref = rows['baseline']['references'].first
      assert(ref['identity'] == identity(body) && ref.dig('members', 'classes.jar', 'identity') == identity)
      assert(rows['candidate']['bindings'].any? { |row| row['state'] == 'published_aar_member_bytes_match' })
    end
    result = collect({ 'baseline' => spec(data) }, transport: ->(_url) { aar([['classes.jar', 'changed']]) })['baseline']
    assert(result['coverage']['verified_inputs'].zero?)
  end

  test('Android app ownership joins whole-artifact and checksum proofs without extra requests') do
    graph, data, traces, publications = android_app_library_fixture(
      additional_aars: [%w[example.widgets panel], %w[example.widgets sheet]], additional_jars: [%w[example.tools engine 1.0]],
      additional_checksum_jars: [%w[example.tools api 1.0]])
    input = Maintenance::AssessmentSecurity.queries(graph, data, compiler_traces: traces)
    Dir.mktmpdir do |root|
      (current_http, current_queue), (control_http, control_queue) = %w[with-owners without-owners].map do |name|
        directory = File.join(File.realpath(root), name)
        FileUtils.mkdir(directory)
        android_app_publication_client(directory, publications)
      end
      original = input.reject { |key, _| key == 'android_app_library_selections' }
      Maintenance::AssessmentSecurity.collect_pair(control_http, { 'baseline' => original, 'candidate' => original }, publication_queue: control_queue)
      receipts = Maintenance::AssessmentSecurity.collect_pair(current_http, { 'baseline' => input, 'candidate' => input },
        publication_queue: current_queue, publication_max_age_seconds: 86_400)
      assert(current_http.receipts.count { |row| row['url'].end_with?('.aar') } == 4)
      assert(current_http.receipts.count { |row| row['url'].end_with?('.jar') } == 6)
      assert(current_http.receipts.count { |row| row['url'].end_with?('.sha256') } == 9)
      assert(current_http.requests == control_http.requests)
      receipts.each_value do |receipt|
        { AAR_PROOF => 2, AAR_CLASSPATH_PROOF => 2, JAR_CLASSPATH_PROOF => 2, STDLIB_PROOF => 3, RUNTIME_PROOF => 2, CHECKSUM_PROOF => 8 }.each do |key, count|
          proof = receipt.dig('compiler_library_ownership', key)
          assert(proof.values_at('state', 'matched_bindings', 'gaps') == ['matched', count * 2, []])
          assert(proof['bindings'].map { |row| row.dig('resolver', 'usage') }.tally == { 'main' => count, 'test' => count })
          assert(proof['bindings'].all? { |row| row['consumers'].one? && row['reference_sha256'] })
        end
        assert(receipt.dig('compiler_library_ownership', AAR_CLASSPATH_PROOF, 'selected_bindings') == 4)
        assert(receipt.dig('compiler_library_ownership', JAR_CLASSPATH_PROOF, 'matched_by_authority') ==
          { 'published_artifact_bytes' => 2, 'published_sha256_sidecar' => 2 })
        assert(receipt.dig('compiler_library_ownership', CHECKSUM_PROOF, 'bindings').all? do |row|
          row['publisher_authority'] == 'published_sha256_sidecar' && row['publisher_identity'] == row.fetch('identity').slice('sha256') &&
            row['publisher_receipt_sha256'] && row.dig('identity', 'bytes').positive?
        end)
      end
    end
  end

  test('Android app AAR ownership rejects conflicting selections, unrelated tasks and altered publisher bytes') do
    graph, data, traces, publications = android_app_library_fixture
    owners = data.fetch('owner_inputs')
    selection = APP_OWNERS.selections(graph, owners, traces).fetch(AAR_PROOF)
    ambiguous = Marshal.load(Marshal.dump(graph))
    node = ambiguous['graphs'].first['nodes'].first
    ambiguous['graphs'].first['nodes'] << node.merge('coordinate' => node['coordinate'].merge('selected' => '2.0'))
    selections = APP_OWNERS.selections(ambiguous, owners, traces)
    assert(selections.dig(AAR_PROOF, 'reason') == 'android_app_resolver_component_unbound' && selections.dig(STDLIB_PROOF, 'state') == 'selected')

    unrelated = Marshal.load(Marshal.dump(traces))
    task = unrelated.first.dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans').find { |span| span['name'].start_with?('task ') }
    task['name'] = 'task :shared-core:compileAndroidDebug'
    rebound = owners.merge('compiler_classpaths' => owners['compiler_classpaths'].merge('traces_sha256' => Maintenance.digest(unrelated)))
    assert(APP_OWNERS.selections(graph, rebound, unrelated).values.all? { |row| row['reason'] == 'android_app_compiler_task_unbound' })

    Dir.mktmpdir do |directory|
      http, queue = android_app_publication_client(File.realpath(directory), publications)
      inputs = spec(data)
      libraries = queue.collect(http, { 'baseline' => inputs, 'candidate' => inputs }).fetch('baseline')
      assert(APP_OWNERS.bind(selection, libraries, AAR_PROOF)['state'] == 'matched')
      libraries.fetch('references').find { |reference| reference['extension'] == 'aar' }.dig('members', 'classes.jar', 'identity')['bytes'] += 1
      proof = APP_OWNERS.bind(selection, libraries, AAR_PROOF)
      assert(proof.values_at('state', 'matched_bindings', 'gaps') == ['incomplete', 2, [APP_OWNERS::PROOFS.fetch(AAR_PROOF).fetch(:gap)]])
    end
  end

  test('Android app AAR classpath ownership retains partial evidence and requires the task graph and captured outer bytes') do
    graph, data, traces, publications = android_app_library_fixture(additional_aars: [%w[example.widgets panel], %w[example.widgets sheet]])
    owners = data.fetch('owner_inputs')
    selection = APP_OWNERS.selections(graph, owners, traces).fetch(AAR_CLASSPATH_PROOF)
    test_panel = graph.fetch('graphs').last.fetch('nodes').find { |node| node.dig('coordinate', 'name') == 'panel' }
    test_panel.fetch('coordinate')['selected'] = '2.0'
    wrong_version = APP_OWNERS.selections(graph, owners, traces).fetch(AAR_CLASSPATH_PROOF)

    capture = Marshal.load(Marshal.dump(owners.fetch('compiler_classpaths')))
    capture.fetch('inputs').delete(path('example/widgets/panel/1.0/panel-1.0.aar'))
    no_outer_snapshot = APP_OWNERS.selections(graph, owners.merge('compiler_classpaths' => capture), traces).fetch(AAR_CLASSPATH_PROOF)
    assert(no_outer_snapshot.fetch('bindings').map { |row| row['reason'] }.compact.sort ==
      %w[android_app_aar_archive_capture_missing android_app_aar_classpath_version_mismatch])

    Dir.mktmpdir do |directory|
      http, queue = android_app_publication_client(File.realpath(directory), publications)
      inputs = spec(data)
      libraries = queue.collect(http, { 'baseline' => inputs, 'candidate' => inputs }).fetch('baseline')
      assert(APP_OWNERS.bind(selection, libraries, AAR_CLASSPATH_PROOF).values_at('state', 'selected_bindings', 'matched_bindings') ==
        ['matched', 4, 4])
      cross_endpoint = Marshal.load(Marshal.dump(libraries))
      central_aar = cross_endpoint.fetch('references').find { |reference| reference.dig('component', 'name') == 'sheet' }
      lead_url = central_aar.fetch('url')
      selected_digest = Maintenance.digest(central_aar)
      alternate = (Maintenance::AssessmentCompilerPlugins.publication_receipt_urls(lead_url) - [lead_url]).fetch(0)
      [alternate, alternate.sub('/sheet/1.0/', '/sheet/2.0/')].each_with_index do |publisher_url, index|
        central_aar['request_url'] = publisher_url
        corrected_digest = Maintenance.digest(central_aar)
        cross_endpoint.fetch('bindings').each do |binding|
          binding['reference_sha256'] = corrected_digest if binding['reference_sha256'] == selected_digest
        end
        selected_digest = corrected_digest
        proof = APP_OWNERS.bind(selection, cross_endpoint, AAR_CLASSPATH_PROOF)
        assert(proof.fetch('matched_bindings') == (index.zero? ? 4 : 2))
      end

      proof = APP_OWNERS.bind(wrong_version, libraries, AAR_CLASSPATH_PROOF)
      assert(proof.values_at('state', 'selected_bindings', 'matched_bindings', 'unmatched_reasons') ==
        ['incomplete', 4, 3, { 'android_app_aar_classpath_version_mismatch' => 1 }])

      publisher = libraries.fetch('references').find { |reference| reference.dig('component', 'name') == 'sheet' }
      publisher.dig('members', 'classes.jar', 'identity')['bytes'] += 1
      proof = APP_OWNERS.bind(wrong_version, libraries, AAR_CLASSPATH_PROOF)
      assert(proof.values_at('state', 'selected_bindings', 'matched_bindings', 'unmatched_reasons') ==
        ['incomplete', 4, 1, { 'android_app_aar_classpath_version_mismatch' => 1, 'android_app_library_publication_unbound' => 2 }])
    end
  end

  test('MapLibre compiler ownership requires publisher bytes and the reads from both selected tasks') do
    component = MOD::MAPLIBRE
    path = MOD::MAPLIBRE_MEMBER_PATH
    member = identity(BODY).merge('kind' => 'file')
    tasks = APP_OWNERS::TASKS.values
    reads = { 'state' => 'compiler_archive_bytes_matched', 'identity' => member, 'matched_spans' => [
      { 'span_id' => '1', 'entry_reads' => 1 }, { 'span_id' => '2', 'entry_reads' => 0 }
    ] }
    aar = { 'bindings' => tasks.each_with_index.map do |task, index|
      { 'state' => 'matched', 'path' => path, 'task' => task, 'component' => component, 'member' => 'classes.jar',
        'identity' => member, 'local_archive_state' => 'publisher_match', 'consumers' => [{ 'span_id' => (index + 1).to_s }],
        'reference_sha256' => 'a' * 64, 'publisher_receipt_sha256' => 'b' * 64 }
    end }
    assert(APP_OWNERS.bind_maplibre_compiler(reads, aar)['state'] == 'matched')

    [nil, reads.merge('identity' => identity(BODY + 'changed').merge('kind' => 'file')),
      reads.merge('matched_spans' => reads.fetch('matched_spans').take(1))].each do |bad_reads|
      assert(APP_OWNERS.bind_maplibre_compiler(bad_reads, aar).values_at('state', 'gaps') ==
        ['incomplete', [APP_OWNERS::MAPLIBRE_COMPILER_GAP]])
    end
    aar.fetch('bindings').last['reference_sha256'] = 'c' * 64
    assert(APP_OWNERS.bind_maplibre_compiler(reads, aar)['state'] == 'incomplete')
  end

  test('GeoJSON compiler ownership requires the same publisher bytes and app class-entry reads') do
    path = APP_OWNERS::GEOJSON_PATH
    component = APP_OWNERS::GEOJSON
    file = identity(BODY).merge('kind' => 'file')
    lead = MOD.lead(path)
    reference = lead.slice('url', 'component', 'extension', 'classifier').merge(
      'state' => 'collected', 'authority' => 'published_artifact_bytes', 'request_url' => lead.fetch('url'),
      'identity' => identity(BODY), 'receipt_sha256' => 'a' * 64)
    digest = Maintenance.digest(reference)
    libraries = { 'capture_sha256' => 'b' * 64, 'references' => [reference], 'bindings' => [
      { 'path' => path, 'identity' => file, 'lead' => lead, 'verified' => true,
        'state' => 'published_library_bytes_match', 'reference_sha256' => digest }
    ] }
    rows = APP_OWNERS::TASKS.values.each_with_index.map do |task, index|
      { 'task' => task, 'path' => path, 'component' => component, 'identity' => file,
        'consumers' => [{ 'span_id' => (index + 1).to_s }] }
    end
    spans = [
      { 'span_id' => '1', 'compiler_module' => 'android-app', 'entry_reads' => 1 },
      { 'span_id' => '2', 'compiler_module' => 'android-app_test', 'entry_reads' => 0 }
    ]
    reads = { 'state' => 'compiler_archive_bytes_matched', 'identity' => file, 'matched_spans' => spans }
    selection = { 'state' => 'selected', 'capture_sha256' => libraries.fetch('capture_sha256'), 'bindings' => rows }
    assert(APP_OWNERS.bind_geojson_compiler({ 'reads' => reads, 'selection' => selection }, libraries, checksums: {})
      .values_at('state', 'reference_sha256') == ['matched', digest])

    [nil, reads.merge('identity' => identity('different').merge('kind' => 'file')),
      reads.merge('matched_spans' => spans.map { |span| span.merge('entry_reads' => 0) }),
      reads.merge('matched_spans' => spans.take(1))].each do |bad_reads|
      result = APP_OWNERS.bind_geojson_compiler({ 'reads' => bad_reads, 'selection' => selection }, libraries, checksums: {})
      assert(result.values_at('state', 'gaps') == ['incomplete', [APP_OWNERS::GEOJSON_COMPILER_GAP]])
    end
  end

  test('AAR compiler members keep distinct read proofs and require the complete owner for advisory attribution') do
    component = { 'group' => 'example', 'name' => 'multi-member', 'version' => '1.0' }
    names = %w[classes.jar libs/repackaged.jar]
    paths = names.map { |member| path('example/multi-member/1.0/multi-member-1.0/' + member) }
    selections = paths.each_with_index.map do |input, index|
      { 'path' => input, 'component' => component, 'member' => names[index],
        'reads' => { 'state' => 'compiler_archive_bytes_matched', 'identity' => identity(names[index]).merge('kind' => 'file'),
          'matched_spans' => [{ 'span_id' => '1', 'entry_reads' => index }, { 'span_id' => '2', 'entry_reads' => 0 }] } }
    end
    rows = selections.flat_map do |selection|
      %w[1 2].map do |span|
        selection.slice('path', 'component', 'member').merge('identity' => selection.dig('reads', 'identity'), 'state' => 'matched',
          'consumers' => [{ 'span_id' => span }], 'reference_sha256' => 'a' * 64, 'publisher_receipt_sha256' => 'b' * 64)
      end
    end
    verify = ->(inputs) { APP_OWNERS.bind_aar_compiler_members(inputs, [{ 'bindings' => rows }]) }
    positive = verify.call(selections)
    assert(positive.values_at('state', 'selected_members', 'matched_members', 'verified_components') == ['matched', 2, 2, [component]])
    assert(positive.fetch('members').map { |member| member['read_scope'] } == %w[archive_index_read class_entries_read])

    missing = [selections.first.merge('reads' => nil), selections.last]
    swapped = selections.zip(selections.reverse).map { |selection, other| selection.merge('reads' => other.fetch('reads')) }
    [missing, swapped].zip([1, 0]).each do |inputs, matches|
      rejected = verify.call(inputs)
      assert(rejected.values_at('state', 'matched_members', 'verified_components', 'gaps') ==
        ['incomplete', matches, [], [APP_OWNERS::AAR_COMPILER_GAP]])
    end
  end

  test('Android app AAR classpath uses the matching runtime graph only for a component absent from compile resolution') do
    aars = [%w[example.widgets panel], %w[example.widgets sheet]]
    graph, data, traces, publications = android_app_library_fixture(additional_aars: aars, member_only_aars: [aars.first])
    compile_graphs = graph.fetch('graphs')
    runtime_graphs = Marshal.load(Marshal.dump(compile_graphs)).map { |row| row.merge('scope' => 'runtime') }
    main, test = compile_graphs
    is_additional_aar = ->(node) { aars.include?(node.fetch('coordinate').values_at('group', 'name')) }
    compile_graphs.each { |g| g.fetch('nodes').reject!(&is_additional_aar) }
    owners = data.fetch('owner_inputs')
    build = lambda do |graphs|
      APP_OWNERS.selections(graph.merge('graphs' => graphs), owners, traces).fetch(AAR_CLASSPATH_PROOF)
    end
    selected = build.call(compile_graphs + runtime_graphs)
    assert(selected.fetch('bindings').map { |b| [b.dig('resolver', 'scope'), b.dig('resolver', 'usage'), b['task']] }.tally ==
      { ['runtime', 'main', APP_OWNERS::TASKS.fetch('main')] => 2, ['runtime', 'test', APP_OWNERS::TASKS.fetch('test')] => 2 })
    missing_main = build.call(compile_graphs + [runtime_graphs.last])
    duplicate_main = build.call(compile_graphs + runtime_graphs + [runtime_graphs.first])
    [missing_main, duplicate_main].each do |result|
      rejected = result.fetch('bindings').select { |b| b['reason'] == 'android_app_aar_runtime_graph_unbound' }
      assert(rejected.size == 2 && rejected.all? { |b| b['task'] == APP_OWNERS::TASKS.fetch('main') })
    end

    panel_node = runtime_graphs.first.fetch('nodes').find { |n| n.dig('coordinate', 'name') == 'panel' }
    newer_panel = panel_node.merge('coordinate' => panel_node.fetch('coordinate').merge('selected' => '2.0'))
    compile_preferred = build.call([main.merge('nodes' => main.fetch('nodes') + [panel_node]), test] + runtime_graphs)
    conflict = build.call([main.merge('nodes' => main.fetch('nodes') + [newer_panel]), test] + runtime_graphs)
    ambiguous = build.call([main.merge('nodes' => main.fetch('nodes') + [panel_node, newer_panel]), test] + runtime_graphs)
    assert(compile_preferred.fetch('bindings').map { |b| b['reason'] }.compact == ['android_app_aar_archive_capture_missing'])
    assert(conflict.fetch('bindings').map { |b| b['reason'] }.compact == ['android_app_aar_classpath_version_mismatch'])
    assert(ambiguous.fetch('bindings').map { |b| b['reason'] }.compact == ['android_app_resolver_component_unbound'])
    wrong_runtime = runtime_graphs.first.merge('nodes' => runtime_graphs.first.fetch('nodes').map { |n| n.equal?(panel_node) ? newer_panel : n })
    assert(build.call(compile_graphs + [wrong_runtime, runtime_graphs.last]).fetch('bindings').map { |b| b['reason'] }.compact ==
      ['android_app_aar_classpath_version_mismatch'])

    Dir.mktmpdir do |directory|
      http, queue = android_app_publication_client(File.realpath(directory), publications)
      inputs = spec(data)
      libraries = queue.collect(http, { 'baseline' => inputs, 'candidate' => inputs }).fetch('baseline')
      requests = http.requests
      proof = APP_OWNERS.bind(selected, libraries, AAR_CLASSPATH_PROOF)
      assert(proof.values_at('state', 'selected_bindings', 'matched_bindings', 'matched_by_graph', 'matched_without_local_aar') ==
        ['matched', 4, 4, { 'runtime' => 4 }, 2])
      assert(proof.fetch('bindings').all? { |b| b['publisher_receipt_sha256'] && b['publisher_identity'] })
      assert(proof.fetch('bindings').select { |b| b['local_archive_state'] == 'not_captured' }.all? { |b| !b.key?('archive_identity') })

      libraries.fetch('bindings').find { |b| b['path'] == path('example/widgets/sheet/1.0/sheet-1.0.aar') }['verified'] = false
      assert(APP_OWNERS.bind(selected, libraries, AAR_CLASSPATH_PROOF).fetch('matched_bindings') == 2)
      member = libraries.fetch('references').find { |r| r.dig('component', 'name') == 'panel' }.dig('members', 'classes.jar', 'identity')
      member['sha256'] = 'f' * 64
      assert(APP_OWNERS.bind(selected, libraries, AAR_CLASSPATH_PROOF).values_at('state', 'matched_bindings') == ['incomplete', 0])
      assert(http.requests == requests)
    end
  end

  test('Android app AAR ownership binds repackaged and classes members separately to one publisher AAR') do
    emoji = [%w[androidx.emoji2 emoji2]]
    graph, data, traces, publications = android_app_library_fixture(additional_aars: emoji, member_only_aars: emoji, repackaged_aars: emoji)
    compile_graphs = graph.fetch('graphs')
    runtime_graphs = compile_graphs.map { |row| row.merge('scope' => 'runtime', 'nodes' => row.fetch('nodes').dup) }
    compile_graphs.each { |row| row.fetch('nodes').reject! { |node| node.dig('coordinate', 'name') == 'emoji2' } }
    graph['graphs'] = compile_graphs + runtime_graphs
    inputs = Maintenance::AssessmentSecurity.queries(graph, data, compiler_traces: traces)
    runtime_selection = inputs.dig('android_app_library_selections', AAR_CLASSPATH_PROOF)
    pair = { 'baseline' => inputs, 'candidate' => inputs }

    Dir.mktmpdir do |directory|
      http, queue = android_app_publication_client(File.realpath(directory), publications)
      results = Maintenance::AssessmentSecurity.collect_pair(http, pair, publication_queue: queue)
      acquisitions = http.receipts.select { |r| r['url'].end_with?('/emoji2-1.0.aar') }
      assert(acquisitions.one?)
      results.each_value do |receipt|
        proof = receipt.dig('compiler_library_ownership', AAR_CLASSPATH_PROOF)
        assert(proof.values_at('state', 'selected_bindings', 'matched_by_member', 'matched_by_graph', 'matched_without_local_aar') ==
          ['matched', 4, { 'classes.jar' => 2, 'libs/repackaged.jar' => 2 }, { 'runtime' => 4 }, 4])
        bindings = proof.fetch('bindings')
        assert(bindings.map { |binding| binding.values_at('task', 'member') }.uniq.size == 4)
        assert(bindings.map { |binding| binding['publisher_receipt_sha256'] }.uniq == [Maintenance.digest(acquisitions.first)])
        bindings.group_by { |binding| binding.fetch('task') }.each_value do |members|
          assert(members.map { |binding| binding.fetch('identity') }.uniq.size == 2)
          assert(members.map { |binding| binding.dig('consumers', 0, 'argument_positions') }.uniq.size == 2)
        end
      end

      libraries = results.fetch('baseline').fetch('compiler_library_ownership')
      ref = libraries.fetch('references').find { |reference| reference.dig('component', 'name') == 'emoji2' }
      original_digest = Maintenance.digest(ref)
      members = ref.fetch('members')
      members['libs/repackaged.jar'] = members.fetch('classes.jar')
      libraries.fetch('bindings').select { |row| row['reference_sha256'] == original_digest }.each do |row|
        row['reference_sha256'] = Maintenance.digest(ref)
      end
      proof = APP_OWNERS.bind(runtime_selection, libraries, AAR_CLASSPATH_PROOF)
      assert(proof.values_at('state', 'matched_by_member', 'unmatched_reasons') ==
        ['incomplete', { 'classes.jar' => 2 }, { 'android_app_library_publication_unbound' => 2 }])
    end
  end

  test('Android app stdlib ownership requires the executed version and exact whole-JAR reference') do
    graph, data, traces, publications = android_app_library_fixture
    owners = data.fetch('owner_inputs')
    selection = APP_OWNERS.selections(graph, owners, traces).fetch(STDLIB_PROOF)
    selected_version = graph['graphs'].last['nodes'].find { |node| node.dig('coordinate', 'name') == 'kotlin-stdlib-jdk8' }.fetch('coordinate')
    selected_version['selected'] = '2.4.11'
    mismatched = APP_OWNERS.selections(graph, owners, traces)
    assert(mismatched.dig(STDLIB_PROOF, 'reason') == 'android_stdlib_compiler_version_mismatch')
    assert(mismatched.dig(AAR_PROOF, 'state') == 'selected')

    Dir.mktmpdir do |directory|
      http, queue = android_app_publication_client(File.realpath(directory), publications)
      inputs = spec(data)
      libraries = queue.collect(http, { 'baseline' => inputs, 'candidate' => inputs }).fetch('baseline')
      assert(APP_OWNERS.bind(selection, libraries, STDLIB_PROOF).fetch('matched_bindings') == 6)
      reference = libraries.fetch('references').find { |row| row.dig('component', 'name') == 'kotlin-stdlib-jdk8' }
      previous_sha = Maintenance.digest(reference)
      reference.merge!('authority' => 'published_sha256_sidecar', 'request_url' => reference.fetch('url') + '.sha256')
      libraries.fetch('bindings').select { |input| input['reference_sha256'] == previous_sha }.each { |input| input['reference_sha256'] = Maintenance.digest(reference) }
      assert(APP_OWNERS.bind(selection, libraries, STDLIB_PROOF).values_at('state', 'matched_bindings') == ['incomplete', 4])
    end
  end

  test('Android app runtime ownership rejects an unselected version and a wrong publisher size') do
    graph, data, traces, publications = android_app_library_fixture
    owners = data.fetch('owner_inputs')
    selection = APP_OWNERS.selections(graph, owners, traces).fetch(RUNTIME_PROOF)
    assert(selection.fetch('bindings').map { |row| row['component'].values_at('name', 'version') }.uniq ==
      [%w[runtime-jvm 1.5.0], %w[gson 2.10.1]])
    gson = graph.fetch('graphs').last.fetch('nodes').find { |node| node.dig('coordinate', 'name') == 'gson' }
    gson.fetch('coordinate')['selected'] = '2.10.2'
    mismatched = APP_OWNERS.selections(graph, owners, traces)
    assert(mismatched.dig(RUNTIME_PROOF, 'state') == 'incomplete')
    assert(mismatched.dig(STDLIB_PROOF, 'state') == 'selected' && mismatched.dig(AAR_PROOF, 'state') == 'selected')

    Dir.mktmpdir do |directory|
      http, queue = android_app_publication_client(File.realpath(directory), publications)
      inputs = spec(data)
      libraries = queue.collect(http, { 'baseline' => inputs, 'candidate' => inputs }).fetch('baseline')
      assert(APP_OWNERS.bind(selection, libraries, RUNTIME_PROOF).fetch('matched_bindings') == 4)
      reference = libraries.fetch('references').find { |row| row.dig('component', 'name') == 'gson' }
      previous_sha = Maintenance.digest(reference)
      reference.fetch('identity')['bytes'] += 1
      libraries.fetch('bindings').select { |input| input['reference_sha256'] == previous_sha }.each { |input| input['reference_sha256'] = Maintenance.digest(reference) }
      assert(APP_OWNERS.bind(selection, libraries, RUNTIME_PROOF).values_at('state', 'matched_bindings', 'gaps') ==
        ['incomplete', 2, [APP_OWNERS::PROOFS.fetch(RUNTIME_PROOF).fetch(:gap)]])
    end
  end

  test('Android standalone JAR ownership keeps a correct publisher checksum separate from a conflicting compile selection') do
    graph, data, traces, publications = android_app_library_fixture(additional_jars: [%w[example.tools engine 1.0]],
      additional_checksum_jars: [%w[com.google.guava guava 33.7.2-android]])
    test_compile = graph.fetch('graphs').last
    test_runtime = Marshal.load(Marshal.dump(test_compile)).merge('scope' => 'runtime')
    graph.fetch('graphs') << test_runtime
    test_compile.fetch('nodes').find { |node| node.dig('coordinate', 'name') == 'guava' }.fetch('coordinate')['selected'] = '33.7.2-jre'
    inputs = Maintenance::AssessmentSecurity.queries(graph, data, compiler_traces: traces)
    selection = inputs.dig('android_app_library_selections', JAR_CLASSPATH_PROOF)
    Dir.mktmpdir do |directory|
      http, queue = android_app_publication_client(File.realpath(directory), publications)
      result = Maintenance::AssessmentSecurity.collect_pair(http, { 'baseline' => inputs, 'candidate' => inputs },
        publication_queue: queue, publication_max_age_seconds: 86_400).fetch('baseline')
      libraries = result.fetch('compiler_library_ownership')
      proof = libraries.fetch(JAR_CLASSPATH_PROOF)
      assert(proof.values_at('state', 'selected_bindings', 'matched_bindings', 'matched_by_authority') ==
        ['incomplete', 4, 3, { 'published_artifact_bytes' => 2, 'published_sha256_sidecar' => 1 }])
      mismatch = proof.fetch('bindings').find { |row| row['state'] == 'incomplete' }
      assert(mismatch.values_at('task', 'graph_selected_versions', 'reason') ==
        [APP_OWNERS::TASKS.fetch('test'), ['33.7.2-jre'], 'android_app_jar_classpath_version_mismatch'])
      assert(mismatch.dig('component', 'version') == '33.7.2-android')
      assert(libraries.fetch('bindings').find { |row| row['path'] == mismatch['path'] }['verified'])

      checksums = Maintenance::AssessmentSecurity.app_jar_checksums(selection, libraries, receipts: http.receipts,
        output: http.output, now: Time.now.utc + 86_401, max_age_seconds: 86_400)
      before = http.requests
      assert(checksums.empty? && APP_OWNERS.bind(selection, libraries, JAR_CLASSPATH_PROOF, checksums: checksums).fetch('matched_bindings') == 2)
      assert(http.requests == before)
    end
  end

  test('Guava task resolution joins the exact Android variant, captured compiler path and publisher checksum once for both phases') do
    guava = Maintenance::AssessmentAndroidGuava
    graph, data, traces, publications = android_app_library_fixture(additional_checksum_jars: [%w[com.google.guava guava 33.7.2-android]])
    test_compile = graph.fetch('graphs').last
    test_compile.fetch('nodes').find { |node| node.dig('coordinate', 'name') == 'guava' }.fetch('coordinate')['selected'] = guava::GRAPH_VERSION
    graph.fetch('graphs') << test_compile.merge('scope' => 'runtime')

    spans = traces.first.dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans')
    compile_task = spans.find { |span| span['name'] == 'task ' + guava::TEST_TASK }
    trace_id = compile_task.fetch('traceId')
    add_span = lambda do |id, name, parent, attributes = {}, times = []|
      span = { 'traceId' => trace_id, 'spanId' => format('%016x', id), 'name' => name, 'parentSpanId' => parent,
        'attributes' => attributes.map { |key, value| { 'key' => key, 'value' => value } } }
      span['startTimeUnixNano'], span['endTimeUnixNano'] = times.map(&:to_s) unless times.empty?
      spans << span
      span.fetch('spanId')
    end
    files = { 'arrayValue' => { 'values' => [{ 'stringValue' => guava::JAR_PATH }] } }
    root = add_span.call(9, 'Run tasks', nil)
    compile_task.merge!('parentSpanId' => root, 'startTimeUnixNano' => '50', 'endTimeUnixNano' => '60')
    resolve = add_span.call(10, guava::RESOLVE_TASK, root, {}, [10, 20])
    context = add_span.call(11, 'resolve-dependencies', resolve,
      { 'amper-module' => { 'stringValue' => 'android-app' }, 'isTest' => { 'boolValue' => true }, 'platform' => { 'stringValue' => 'androidJvm' } })
    output = add_span.call(12, 'inc: run: android-app:android:test', context, { 'output-files' => files })
    execute = add_span.call(13, 'inc: execute', output)
    compute = add_span.call(14, 'Compute serializable value', execute)
    dependency_list = add_span.call(15, 'DR: Resolving dependencies for the list of modules', compute)
    dependency_graph = add_span.call(16, 'DR.graph:resolveDependencies', dependency_list)
    leaf = add_span.call(17, guava::COMPILE_NODES.first, dependency_graph, { 'output-files' => files })
    transform = add_span.call(18, guava::TRANSFORM_TASK, root, {}, [30, 40])
    add_span.call(19, 'inc: run: :android-app:transformDependenciesAndroidTest', transform, { 'inputFiles' => files })
    owners = data.fetch('owner_inputs')
    rebind = lambda do
      sha = Maintenance.digest(traces)
      owners['compiler_traces_sha256'] = sha
      owners.fetch('compiler_classpaths')['traces_sha256'] = sha
      Maintenance::AssessmentSecurity.queries(graph, data, compiler_traces: traces)
    end
    inputs = rebind.call
    selection = inputs.dig('android_app_library_selections', JAR_CLASSPATH_PROOF)
    task_binding = selection.fetch('bindings').find { |row| row['task'] == guava::TEST_TASK }
    assert(task_binding.dig('guava_task_resolution', 'resolver_span_id') == leaf)

    variants = { 'java-api' => 'androidApiElements', 'java-runtime' => 'androidRuntimeElements' }.map do |usage, name|
      { 'name' => name, 'attributes' => { 'org.gradle.category' => 'library', 'org.gradle.usage' => usage, 'org.gradle.jvm.environment' => 'android' },
        'files' => [{ 'name' => 'guava-33.7.2-android.jar', 'url' => '../33.7.2-android/guava-33.7.2-android.jar' }] }
    end
    metadata = { 'formatVersion' => '1.1', 'component' => { 'group' => 'com.google.guava', 'module' => 'guava', 'version' => guava::GRAPH_VERSION },
      'variants' => variants }
    publications[guava.module_url] = JSON.generate(metadata)
    Dir.mktmpdir do |directory|
      http, queue = android_app_publication_client(File.realpath(directory), publications)
      pair = %w[baseline candidate].to_h { |phase| [phase, inputs] }
      results = Maintenance::AssessmentSecurity.collect_pair(http, pair, publication_queue: queue, publication_max_age_seconds: 86_400)
      module_receipts = http.receipts.select { |receipt| receipt['url'] == guava.module_url }
      assert(module_receipts.one?)
      results.each_value do |receipt|
        proof = receipt.dig('compiler_library_ownership', JAR_CLASSPATH_PROOF)
        assert(proof.values_at('state', 'matched_bindings', 'task_resolved_bindings') == ['matched', 2, 1])
        assert(proof.fetch('bindings').find { |row| row['task'] == guava::TEST_TASK }.dig('guava_variant_publication', 'module_receipt_sha256') ==
          Maintenance.digest(module_receipts.first))
      end

      variants.first.fetch('files').first['url'] = 'guava-33.7.2-jre.jar'
      altered = JSON.generate(metadata)
      forged = module_receipts.first.merge('sha256' => Digest::SHA256.hexdigest(altered), 'bytes' => altered.bytesize)
      reject { guava.publisher_reference(altered, forged, now: Time.now.utc, max_age_seconds: 86_400) }
      reject { guava.publisher_reference(publications.fetch(guava.module_url), module_receipts.first, now: Time.now.utc + 86_401, max_age_seconds: 86_400) }
    end

    leaf_span = spans.find { |span| span['spanId'] == leaf }
    leaf_span.fetch('attributes').clear
    rejected = rebind.call.dig('android_app_library_selections', JAR_CLASSPATH_PROOF, 'bindings').find { |row| row['task'] == guava::TEST_TASK }
    assert(rejected.values_at('state', 'reason') == ['incomplete', 'android_app_jar_classpath_version_mismatch'])
  end

  test('Android app checksum ownership rejects stale receipts and tampered sidecar bodies') do
    graph, data, traces, publications = android_app_library_fixture
    selection = APP_OWNERS.selections(graph, data.fetch('owner_inputs'), traces).fetch(CHECKSUM_PROOF)
    Dir.mktmpdir do |directory|
      http, queue = android_app_publication_client(File.realpath(directory), publications)
      inputs = spec(data)
      libraries = queue.collect(http, { 'baseline' => inputs, 'candidate' => inputs }).fetch('baseline')
      sidecars = http.receipts.select { |receipt| receipt['url'].end_with?('.sha256') }
      original_time = sidecars.map { |receipt| Time.iso8601(receipt.fetch('retrieved_at')) }.max
      read = lambda do |at|
        Maintenance::AssessmentSecurity.app_jar_checksums(selection, libraries, receipts: http.receipts, output: http.output,
          now: at, max_age_seconds: 86_400)
      end
      assert(APP_OWNERS.bind(selection, libraries, CHECKSUM_PROOF, checksums: read.call(original_time))['matched_bindings'] == 16)
      expired = read.call(original_time + 86_401)
      assert(expired.empty? && APP_OWNERS.bind(selection, libraries, CHECKSUM_PROOF, checksums: expired)['matched_bindings'].zero?)

      file = File.join(http.output, sidecars.first.fetch('sha256') + '.body')
      body = File.binread(file)
      File.binwrite(file, body.start_with?('0') ? body.sub(/\A0/, '1') : body.sub(/\A./, '0'))
      proof = APP_OWNERS.bind(selection, libraries, CHECKSUM_PROOF, checksums: read.call(original_time))
      assert(proof.values_at('state', 'matched_bindings') == ['incomplete', 14])
    end
  end

  test('both selected AAR members share one publication across the phases') do
    classes = path('example/library/1.0/library-1.0/classes.jar')
    repackaged = path('example/library/1.0/library-1.0/libs/repackaged.jar')
    embedded = BODY + ' embedded'
    body = aar([['classes.jar', BODY], ['libs/repackaged.jar', embedded]])
    specs = { 'baseline' => spec(provenance(classes => BODY)), 'candidate' => spec(provenance(repackaged => embedded)) }
    lead = MOD.lead(repackaged)
    assert(lead['extension'] == 'aar' && lead['member'] == 'libs/repackaged.jar')
    assert(lead['url'] == MOD.lead(classes)['url'])
    collect(specs, transport: ->(_url) { body }) do |rows, http|
      assert(http.requests == 1)
      rows.each_value do |row|
        assert(row.dig('coverage', 'verified_inputs') == 1)
        reference = row['references'].first
        assert(reference['identity'] == identity(body))
        assert(reference['members'] == { 'classes.jar' => { 'identity' => identity }, 'libs/repackaged.jar' => { 'identity' => identity(embedded) } })
      end
    end
  end

  test('missing or different repackaged bytes cannot borrow a matching sibling identity') do
    classes = path('example/library/1.0/library-1.0/classes.jar')
    repackaged = path('example/library/1.0/library-1.0/libs/repackaged.jar')
    specification = spec(provenance(classes => BODY, repackaged => BODY))
    [
      [aar, 'library_aar_member_missing'],
      [aar([['classes.jar', BODY], ['libs/repackaged.jar', BODY + ' changed']]), 'compiler_library_published_bytes_differ']
    ].each do |body, state|
      row = collect({ 'baseline' => specification }, transport: ->(_url) { body }).fetch('baseline')
      assert(row.dig('coverage', 'verified_inputs') == 1)
      bindings = row.fetch('bindings').to_h { |input| [input['path'], input] }
      assert(bindings[classes]['verified'] && !bindings[repackaged]['verified'])
      assert(bindings[repackaged]['state'] == state)
    end
    reject { MOD.lead(path('example/library/1.0/library-1.0-classified/libs/repackaged.jar')) }
    reject { MOD.lead(path('example/library/1.0/library-1.0/libs/other.jar')) }
    reject { MOD.member(aar([['libs/other.jar', BODY]]), 'libs/other.jar') }
    reject { MOD.member(aar([['libs/repackaged.jar', BODY], ['libs/repackaged.jar', BODY]]), 'libs/repackaged.jar') }
  end

  test('ZIP safety rejects duplicate traversal symlink encrypted missing oversized and malformed members') do
    [aar([['classes.jar', BODY], ['classes.jar', BODY]]), aar([['../bad', 'x'], ['classes.jar', BODY]]), aar([['other.jar', BODY]]), 'not a ZIP'].each do |body|
      reject { MOD.member(body) }
    end
    source = File.expand_path('assessment_library_member.py', __dir__)
    script = <<~PY
      import importlib.util,io,zipfile,stat,struct
      spec=importlib.util.spec_from_file_location('members',#{source.inspect}); m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
      for mode in (stat.S_IFLNK,stat.S_IFIFO):
        out=io.BytesIO()
        with zipfile.ZipFile(out,'w') as z:
          info=zipfile.ZipInfo('classes.jar'); info.external_attr=(mode|0o777)<<16; z.writestr(info,b'x')
        try: m.inspect(out.getvalue()); raise AssertionError('accepted special file')
        except ValueError: pass
      m.MAX_ENTRIES=0
      out=io.BytesIO()
      with zipfile.ZipFile(out,'w') as z: z.writestr('classes.jar',b'x')
      try: m.inspect(out.getvalue()); raise AssertionError('accepted entry limit')
      except ValueError: pass
      m.MAX_ENTRIES=4096
      encrypted=bytearray(out.getvalue()); offset=encrypted.index(b'PK\x01\x02'); struct.pack_into('<H',encrypted,offset+8,1)
      try: m.inspect(encrypted); raise AssertionError('accepted encrypted entry')
      except ValueError: pass
      huge=bytearray(out.getvalue()); struct.pack_into('<I',huge,offset+24,m.MAX_BYTES+1)
      try: m.inspect(huge); raise AssertionError('accepted member limit')
      except ValueError: pass
      for mode in (stat.S_IFDIR,):
        bad=io.BytesIO()
        with zipfile.ZipFile(bad,'w') as z:
          info=zipfile.ZipInfo('classes.jar'); info.external_attr=(mode|0o777)<<16; z.writestr(info,b'x')
        try: m.inspect(bad.getvalue()); raise AssertionError('accepted directory member')
        except ValueError: pass
      bad=io.BytesIO()
      with zipfile.ZipFile(bad,'w',compression=zipfile.ZIP_BZIP2) as z: z.writestr('classes.jar',b'x')
      try: m.inspect(bad.getvalue()); raise AssertionError('accepted unsupported compression')
      except ValueError: pass
      m.MAX_BYTES=100
      try: m.inspect(out.getvalue()); raise AssertionError('accepted body limit')
      except ValueError: pass
    PY
    assert(system({ 'PYTHONDONTWRITEBYTECODE' => '1' }, '/usr/bin/python3', '-c', script))
  end

  test('embedded claim conflicts and equal-byte competing publications stay ambiguous') do
    data = provenance
    data['archives'][0]['metadata'] = [{ 'component' => { 'group' => 'other', 'name' => 'owner', 'version' => '2' } }]
    row = collect({ 'baseline' => spec(data) })['baseline']
    assert(row['archives'][0]['publication_state'] == 'compiler_library_embedded_claim_conflict')
    data = provenance(path => BODY, path('example/other/1.0/other-1.0.jar') => BODY)
    row = collect({ 'baseline' => spec(data) })['baseline']
    assert(row['coverage']['verified_inputs'].zero? && row['gaps'].include?('compiler_library_published_owner_ambiguous'))
    specification = spec
    specification['archives'][0]['identity']['bytes'] += 1
    row = collect({ 'baseline' => specification })['baseline']
    assert(row['coverage']['verified_inputs'] == 1 && row['coverage']['verified_archive_matches'].zero?)
  end

  test('unassigned observed archives have priority and deferred publications stay visible') do
    data = provenance(path => BODY, path('a/early/1/early-1.jar') => 'other')
    data['archives'].pop
    with_limit(:MAX_PUBLICATIONS, 1) do
      collect({ 'baseline' => spec(data), 'candidate' => spec(data) }) do |rows, http|
        assert(http.requests == 1 && http.receipts[0]['url'].include?('/example/library/'))
        assert(rows['baseline']['gaps'].include?('compiler_library_publication_budget'))
      end
    end
    with_limit(:MAX_BYTES, MOD::MAX_BODY - 1) { collect { |rows, http| assert(http.requests.zero? && rows['baseline']['gaps'].include?('compiler_library_reference_byte_budget')) } }
    with_limit(:MAX_BYTES, MOD::MAX_BODY) do
      collect({ 'baseline' => spec(data) }, transport: ->(_url) { raise Maintenance::Failure, 'failed' }) do |rows, http|
        assert(http.requests == 1 && rows['baseline']['pair_reference_bytes_charged'] == MOD::MAX_BODY)
      end
    end
  end

  test('reference bytes require a matching transport receipt and no private or fallback registry') do
    fake = Object.new
    def fake.get(_url, **_options); Digest::SHA256.hexdigest(CompilerLibrariesTest::BODY); end
    def fake.receipts; []; end
    row = MOD.collect_pair(fake, { 'baseline' => spec })['baseline']
    assert(row['gaps'].include?('compiler_library_reference_receipt_missing'))
    previous = ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL']
    begin
      ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'] = 'https://private.invalid/maven2'
      assert(spec['inputs'].first['reason'] == 'unsupported_library_reference_registry')
    ensure
      ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'] = previous
    end
  end

  test('security queries label leads and both advisory phases precede publication requests') do
    data = provenance
    graph = { 'format' => 'toolchain-pretty-graph-v1', 'graphs' => [{ 'nodes' => [] }] }
    input = Maintenance::AssessmentSecurity.queries(graph, data)
    query = MOD.query(spec['inputs'].first['lead']['component'])
    assert(input['origins'][Maintenance.digest(query)] == ['compiler_library_publication_lead_unverified'])
    calls = []
    transport = lambda do |url, payload = nil|
      calls << url
      url.end_with?('querybatch') ? JSON.generate('results' => payload['queries'].map { {} }) : identity['sha256']
    end
    Dir.mktmpdir do |root|
      http = Maintenance::AssessmentHTTP.new(root, transport: transport)
      pair = Maintenance::AssessmentSecurity.collect_pair(http, { 'baseline' => input, 'candidate' => Marshal.load(Marshal.dump(input)) })
      assert(calls.first.end_with?('querybatch') && calls[1].end_with?('.sha256')) # identical paired queries use the shared URL/payload cache
      pair.each_value do |receipt|
        assert(receipt['verified_compiler_library_queries'].size == 1 && receipt['advisory_state'] == 'complete')
        assert(receipt['origins'][Maintenance.digest(query)].include?('published_compiler_library_binding'))
        assert(receipt['state'] == 'incomplete')
      end
      assert(input['origins'][Maintenance.digest(query)] == ['compiler_library_publication_lead_unverified'])
    end
  end

  test('a publication match cannot supply missing advisory queries or hide a phase failure') do
    specification = spec
    input = { 'queries' => [{ 'commit' => 'a' * 40 }], 'origins' => {}, 'library_requirements' => specification }
    Dir.mktmpdir do |root|
      http = Maintenance::AssessmentHTTP.new(root, transport: ->(url, payload = nil) { url.end_with?('querybatch') ? JSON.generate('results' => payload['queries'].map { {} }) : identity['sha256'] })
      receipt = Maintenance::AssessmentSecurity.collect(http, input)
      assert(receipt['compiler_library_ownership']['coverage']['verified_inputs'] == 1)
      assert(receipt['verified_compiler_library_queries'].empty? && receipt['reasons'].include?('verified_compiler_library_query_missing'))
    end
    query = MOD.query(specification['inputs'].first['lead']['component'])
    inputs = %w[baseline candidate].each_with_index.to_h { |phase, index| [phase, { 'queries' => [query, { 'commit' => (index.zero? ? 'a' : 'b') * 40 }], 'origins' => {}, 'library_requirements' => specification }] }
    Dir.mktmpdir do |root|
      transport = lambda do |url, payload = nil|
        if payload
          raise Maintenance::Failure, 'provider_http_503' if payload['queries'].last['commit'] == 'a' * 40
          JSON.generate('results' => payload['queries'].map { {} })
        else
          identity['sha256']
        end
      end
      http = Maintenance::AssessmentHTTP.new(root, transport: transport)
      pair = Maintenance::AssessmentSecurity.collect_pair(http, inputs)
      assert(pair['baseline']['advisory_state'] == 'incomplete' && pair['candidate']['advisory_state'] == 'complete')
      assert(pair['baseline']['verified_compiler_library_queries'].first['advisory_state'] == 'incomplete')
      assert(pair['candidate']['verified_compiler_library_queries'].first['advisory_state'] == 'complete')
    end
  end

  test('text and output limits credit no partial publication bindings') do
    original = Maintenance::AssessmentClasspaths::MAX_TEXT
    begin
      specification = spec
      Maintenance::AssessmentClasspaths.send(:remove_const, :MAX_TEXT); Maintenance::AssessmentClasspaths.const_set(:MAX_TEXT, 1)
      result = collect({ 'baseline' => specification })['baseline']
      assert(result['gaps'] == ['compiler_library_text_limit'] && !result['bindings'])
      begin
        MOD.bind(specification, []); raise 'accepted output limit'
      rescue Maintenance::Failure => error
        assert(error.message == 'compiler_library_output_limit')
      end
    ensure
      Maintenance::AssessmentClasspaths.send(:remove_const, :MAX_TEXT); Maintenance::AssessmentClasspaths.const_set(:MAX_TEXT, original)
    end
  end

  test('publication budget failure never erases completed advisory evidence or resolves absent findings') do
    input = { 'queries' => [{ 'commit' => 'a' * 40 }], 'origins' => {}, 'library_requirements' => spec }
    Dir.mktmpdir do |root|
      http = Maintenance::AssessmentHTTP.new(root, max_requests: 1, transport: ->(_url, payload) { JSON.generate('results' => payload['queries'].map { {} }) })
      pair = Maintenance::AssessmentSecurity.collect_pair(http, { 'baseline' => input, 'candidate' => Marshal.load(Marshal.dump(input)) })
      assert(pair.values.all? { |row| row['advisory_state'] == 'complete' && row['reasons'].include?('provider_request_budget') })
      assert(Maintenance::AssessmentSecurity.finding_delta(pair)['state'] == 'incomplete')
    end
  end

  if $PROGRAM_NAME == __FILE__
    failures = 0
    @tests.each do |name, block|
      block.call; puts "PASS #{name}"
    rescue StandardError => error
      failures += 1; warn "FAIL #{name}: #{error.message}\n#{error.backtrace.first(3).join("\n")}"
    end
    puts "#{@tests.size} compiler-library contracts, #{failures} failures"
    exit(failures.zero? ? 0 : 1)
  end
end
