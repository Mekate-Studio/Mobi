# frozen_string_literal: true

require_relative 'lib/assessment_classpaths'
require_relative 'lib/assessment_security'
require_relative 'assessment_check'
require_relative 'test_build_inputs'

module CompilerClasspathsTest
  @tests = []
  MOD = Maintenance::AssessmentClasspaths
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value); raise 'assertion failed' unless value; end
  def self.traces(args, native: false, name: 'shared-core')
    span = BuildInputsTest.span(name, native ? 'iosSimulatorArm64' : 'android')
    key = native ? 'args' : 'compiler-args'
    values = native ? ['-target=ios_simulator_arm64'] + args : args
    span['attributes'].find { |a| a['key'] == key }['value'] = { 'arrayValue' => { 'values' => values.map { |a| { 'stringValue' => a } } } }
    [{ 'source' => 'build/logs/kotlin_cli_traces.jsonl', 'raw_sha256' => 'a' * 64,
      'payloads' => [{ 'resourceSpans' => [{ 'scopeSpans' => [{ 'spans' => [span] }] }] }] }]
  end
  def self.settings(name = 'shared-core', platforms = 'android+iosArm64+iosSimulatorArm64')
    { name => { 'settings@' + platforms => { 'kotlin' => { 'version' => '2.4.10' } } } }
  end
  def self.extract(args, **opts); MOD.extract(traces(args, **opts), settings(opts.fetch(:name, 'shared-core')), compiler_version: '2.4.10').first; end
  def self.with_limit(name, value)
    original = MOD.const_get(name); MOD.send(:remove_const, name); MOD.const_set(name, value)
    yield
  ensure
    MOD.send(:remove_const, name); MOD.const_set(name, original)
  end
  def self.fixture
    Dir.mktmpdir do |root|
      roots = %w[work cache home sdk].to_h { |name| ["{#{name}}", File.join(root, name)] }
      roots.each_value { |path| FileUtils.mkdir_p(path) }
      File.binwrite(File.join(roots['{home}'], 'input.jar'), "binary\0\xff".b)
      FileUtils.mkdir_p(File.join(roots['{work}'], 'classes'))
      File.write(File.join(roots['{work}'], 'classes/A.class'), 'class A')
      File.write(File.join(roots['{sdk}'], 'android.jar'), 'private SDK bytes')
      yield roots
    end
  end
  def self.budget; { 'deadline' => Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10, 'entries' => 0, 'bytes' => 0 }; end

  test('historical trace rows stay unchanged while opt-in arguments permit correct JVM classification') do
    tr = traces(['-classpath={home}/input.jar'], name: 'export-tool')
    old = Maintenance::BuildInputs.invocations(tr)
    assert(old.first['platform'] == 'android' && !old.first.key?('arguments'))
    calls = MOD.extract(tr, settings('export-tool', 'jvm'), compiler_version: '2.4.10')
    assert(calls.first['platform'] == 'jvm' && calls.first['input_gaps'].empty?)
    assert(calls.first['arguments_sha256'] == old.first['arguments_sha256'])
  end

  test('classpaths preserve order repeats spaces and distinct friend roles without scanning controls') do
    call = extract(['-cp', '{home}/one space.jar:{work}/classes:{home}/one space.jar', '-Xfriend-paths={work}/classes', '-jdk-home=/external/jdk'])
    assert(call['library_inputs'].map { |input| input['path'] } == ['{home}/one space.jar', '{work}/classes', '{home}/one space.jar', '{work}/classes'])
    assert(call['library_inputs'].map { |input| input['role'] } == %w[classpath classpath classpath friend])
    assert(call['library_inputs'].take(3).map { |input| input['element_index'] } == [0, 1, 2])
    assert(call['input_controls'].size == 1 && call['input_gaps'].empty?)
    assert(extract(['{work}/library.kt', '-classpath={home}/a.jar'])['input_gaps'].empty?)
  end

  test('native library aliases friend and include inputs retain target and do not split literal commas') do
    call = extract(['-library', '{home}/one.klib', '-l={home}/two,part.klib', '-friend-modules={work}/friend.klib', '-Xinclude={work}/include.klib'], native: true)
    assert(call['platform'] == 'iosSimulatorArm64' && call['input_gaps'].empty?)
    assert(call['library_inputs'].map { |input| input['role'] } == %w[library library friend include])
    assert(call['library_inputs'][1]['path'] == '{home}/two,part.klib')
  end

  test('ambiguous JVM and mismatched native settings never infer targets from archive names') do
    tr = traces(['-classpath={sdk}/android.jar'])
    call = MOD.extract(tr, settings('shared-core', 'android+jvm'), compiler_version: '2.4.10').first
    assert(call['platform'] == 'unclassified' && call['input_gaps'].include?('ambiguous_or_unsupported_jvm_compiler_scope'))
    call = MOD.extract(traces(['-library={home}/a.klib'], native: true), settings('shared-core', 'iosArm64'), compiler_version: '2.4.10').first
    assert(call['platform'] == 'unclassified' && call['input_gaps'].include?('native_compiler_settings_target_mismatch'))
  end

  test('empty unsafe missing duplicate and unsupported input forms stay explicit') do
    [%w[-cp], ['-classpath={home}/a.jar:'], ['-classpath={home}/../escape.jar'], ['@{work}/args'],
     ['-Xfriend-paths={work}/one,{work}/two'], ['-libraries={home}/unknown'],
     ['-cp={home}/one.jar', '-classpath={home}/two.jar'], ['-library={home}/native.klib']].each do |args|
      assert(!extract(args)['input_gaps'].empty?)
    end
    call = extract(['-classpath=/unbound/android.jar:{home}/known.jar'])
    assert(call['library_inputs'].size == 1 && call['input_errors'].size == 1 && !JSON.generate(call).include?('/unbound/'))
  end

  test('live files directories and private SDK inputs get deterministic typed fingerprints') do
    fixture do |roots|
      tr = traces(['-classpath={home}/input.jar:{work}/classes:{sdk}/android.jar:{home}/input.jar'])
      receipt = MOD.capture(tr, settings, roots, compiler_version: '2.4.10')
      assert(receipt['inputs'].size == 3 && receipt['inputs'].values.all? { |input| input['state'] == 'fingerprinted' })
      assert(receipt['inputs']['{home}/input.jar']['identity']['sha256'] == Maintenance.file_sha(File.join(roots['{home}'], 'input.jar')))
      id = receipt['inputs']['{work}/classes']['identity']
      assert(id['kind'] == 'directory' && id['entries'] == 1 && id['digest_format'] == MOD::DIRECTORY_FORMAT)
      assert(MOD.fingerprint('{work}/classes', roots, budget)['identity'] == id)
      File.chmod(0o755, File.join(roots['{work}'], 'classes/A.class'))
      assert(MOD.fingerprint('{work}/classes', roots, budget)['identity'] != id)
      partial = MOD.capture(traces(['-classpath={home}/input.jar:{work}/missing']), settings, roots, compiler_version: '2.4.10')
      assert(partial['inputs']['{home}/input.jar']['state'] == 'fingerprinted' && partial['inputs']['{work}/missing']['state'] == 'incomplete')
    end
  end

  test('symlink leaves ancestors trees and missing paths gain no fingerprint') do
    fixture do |roots|
      File.symlink(roots['{work}'], File.join(roots['{home}'], 'alias'))
      File.symlink(File.join(roots['{home}'], 'input.jar'), File.join(roots['{home}'], 'leaf.jar'))
      %w[{home}/alias/classes/A.class {home}/leaf.jar {home}/missing.jar].each do |path|
        row = MOD.fingerprint(path, roots, budget); assert(row['state'] == 'incomplete' && !row['identity'])
      end
      File.symlink(File.join(roots['{home}'], 'input.jar'), File.join(roots['{work}'], 'classes/link'))
      assert(MOD.fingerprint('{work}/classes', roots, budget)['state'] == 'incomplete')
    end
  end

  test('byte entry input reference and deadline caps cannot credit incomplete fingerprints') do
    fixture do |roots|
      with_limit(:MAX_FILE, 1) { assert(MOD.fingerprint('{home}/input.jar', roots, budget)['gaps'] == ['compiler_input_file_size_limit']) }
      with_limit(:MAX_BYTES, 1) { assert(MOD.fingerprint('{home}/input.jar', roots, budget)['gaps'] == ['compiler_input_byte_limit']) }
      with_limit(:MAX_ENTRIES, 1) { assert(MOD.fingerprint('{work}/classes', roots, budget)['gaps'] == ['compiler_input_entry_limit']) }
      expired = budget.merge('deadline' => 0)
      assert(MOD.fingerprint('{home}/input.jar', roots, expired)['gaps'] == ['compiler_input_capture_deadline'])
      tr = traces(['-classpath={home}/input.jar:{work}/classes'])
      with_limit(:MAX_INPUTS, 1) { assert(MOD.capture(tr, settings, roots, compiler_version: '2.4.10')['gaps'] == ['compiler_classpath_input_limit']) }
      with_limit(:MAX_REFERENCES, 1) { assert(MOD.capture(tr, settings, roots, compiler_version: '2.4.10')['gaps'] == ['compiler_classpath_reference_limit']) }
      with_limit(:MAX_TEXT, 1) { assert(MOD.capture(tr, settings, roots, compiler_version: '2.4.10')['gaps'] == ['compiler_classpath_text_limit']) }
    end
  end

  test('same-size input mutation invalidates the fingerprint despite restored mtime') do
    fixture do |roots|
      original = MOD.method(:signature); changed = false
      MOD.define_singleton_method(:signature) do |file|
        result = original.call(file)
        unless changed
          changed = true; stamp = File.stat(file).mtime
          File.binwrite(file, 'x' * File.size(file)); File.utime(stamp, stamp, file)
        end
        result
      end
      assert(MOD.fingerprint('{home}/input.jar', roots, budget)['gaps'] == ['compiler_input_changed'])
    ensure
      MOD.define_singleton_method(:signature, original) if original
    end
  end

  test('retained inventories prove only exact recorded files and cannot recreate cleaned outputs') do
    tr = traces(['-classpath={home}/input.jar:{work}/classes'])
    inventory = { 'home' => { 'input.jar' => { 'sha256' => 'b' * 64, 'bytes' => 5 } }, 'cache' => {} }
    capture = MOD.retained(tr, settings, inventory, compiler_version: '2.4.10')
    assert(capture['inputs']['{home}/input.jar']['state'] == 'fingerprinted')
    assert(capture['inputs']['{work}/classes']['gaps'] == ['compiler_input_fingerprint_not_retained'])
    assert(capture['fingerprints_sha256'] == Maintenance.digest(inventory))
  end

  test('selection joins exact bytes without clearing unknown owners or treating other archives irrelevant') do
    tr = traces(['-classpath={home}/input.jar'])
    capture = MOD.retained(tr, settings, { 'home' => { 'input.jar' => { 'sha256' => 'b' * 64, 'bytes' => 5 } } }, compiler_version: '2.4.10')
    owners = { 'compiler_classpaths' => capture, 'invocations' => capture['invocations'], 'effective_settings_sha256' => Maintenance.digest(settings),
      'compiler_traces_sha256' => Maintenance.digest(tr), 'delegated_graphs' => [{ 'data' => BuildInputsTest.delegated }] }
    archives = [{ 'scope' => 'cache', 'path' => 'arbitrary.jar', 'identity' => { 'sha256' => 'b' * 64, 'bytes' => 5 } },
      { 'scope' => 'cache', 'path' => 'other.jar', 'identity' => { 'sha256' => 'c' * 64, 'bytes' => 7 } }]
    result = MOD.analyze(owners, archives)
    assert(result['coverage']['inputs_with_observed_owner'] == 1 && result['coverage']['archives_with_explicit_input_match'] == 1)
    assert(result['archive_observations'][0]['path'] == 'arbitrary.jar' && result['state'] == 'incomplete' && !result['selected_classpath_proven'])
    assert(!JSON.generate(result).include?('irrelevant'))
    conflict = archives[0].merge('metadata' => [{ 'component' => { 'group' => 'example', 'name' => 'conflicting', 'version' => '9.0' } }])
    disputed = MOD.analyze(owners, [conflict])
    assert(disputed['gaps'].include?('embedded_claim_conflict') && disputed['archive_observations'][0]['observed_resolver_owner_state'] == 'embedded_claim_conflict')
    with_limit(:MAX_TEXT, JSON.generate(owners).bytesize + 1) do
      many = archives + 40.times.map { |i| archives[0].merge('path' => "same-bytes-#{i}.jar") }
      bounded = MOD.analyze(owners, many)
      assert(bounded['bindings'].empty? && bounded['gaps'] == ['compiler_classpath_output_limit'])
    end
    capture['coverage'] = { 'fingerprinted_inputs' => 999 }; capture['selected_classpath_proven'] = true
    assert(MOD.analyze(owners, archives)['coverage']['fingerprinted_inputs'] == 1)
    capture['inputs']['{home}/input.jar']['identity']['bytes'] = 6
    assert(MOD.analyze(owners, archives)['coverage']['archives_with_explicit_input_match'] == 0)
    owners['effective_settings_sha256'] = 'f' * 64
    assert(MOD.analyze(owners, archives)['gaps'] == ['compiler_classpath_scope_binding_mismatch'])
  end

  ANDROID_OUTPUT = '{work}/build/artifacts/CompiledJvmArtifact/shared-coreandroiddebug/kotlin-output'

  def self.spans(files, index = 0)
    files.fetch(index).dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans')
  end

  def self.android_output_traces
    producer = traces([], name: 'shared-core')
    task = ':shared-core:compileAndroidDebug'
    span = lambda do |name, id, parent_id, start_ns, end_ns|
      { 'name' => name, 'traceId' => 'a' * 32, 'spanId' => id * 16, 'parentSpanId' => parent_id && parent_id * 16,
        'startTimeUnixNano' => start_ns.to_s, 'endTimeUnixNano' => end_ns.to_s, 'status' => {}, 'attributes' => [] }
    end
    enclosing = span.call("task #{task}", '1', nil, 1, 21)
    run = span.call("inc: run: #{task}", '2', '1', 2, 20)
    run['attributes'] = [{ 'key' => 'status', 'value' => { 'stringValue' => 'NoPreviousState' } },
      { 'key' => 'output-files', 'value' => { 'arrayValue' => { 'values' => [{ 'stringValue' => ANDROID_OUTPUT }] } } }]
    execution = span.call('inc: execute', '3', '2', 4, 17)
    compiler = spans(producer).first
    compiler.merge!(span.call('kotlin-compilation', '4', '3', 5, 15).reject { |key, _| key == 'attributes' })
    cached = span.call("inc: run: #{task}", '5', nil, 22, 24)
    cached['attributes'] = Marshal.load(Marshal.dump(run['attributes']))
    cached['attributes'].first['value']['stringValue'] = 'CacheHit'
    cache_read = span.call('inc: read-state', '6', '5', 22, 23)
    spans(producer).replace([enclosing, run, execution, compiler, cached, cache_read])

    consumer = traces(['-classpath=' + ANDROID_OUTPUT, '-Xfriend-paths=' + ANDROID_OUTPUT], name: 'consumer')
    consumer.first['source'] = 'build/logs/later/kotlin_cli_traces.jsonl'
    spans(consumer).first.merge!('traceId' => 'b' * 32, 'spanId' => '7' * 16, 'startTimeUnixNano' => '25', 'endTimeUnixNano' => '30')
    producer + consumer
  end

  def self.write_android_output(roots)
    directory = File.join(roots.fetch('{work}'), ANDROID_OUTPUT.delete_prefix('{work}/'))
    FileUtils.mkdir_p(directory)
    File.write(File.join(directory, 'Core.class'), 'selected Android classes')
  end

  test('a completed exact Android task binds a selected directory across later traces with no publication lead') do
    fixture do |roots|
      write_android_output(roots)
      raw = android_output_traces
      owners = local_capture(raw, roots)
      analysis = MOD.analyze(owners, [], traces: raw)
      row = analysis.fetch('bindings').first
      assert(analysis.dig('coverage', 'android_output_directory_producer_observations') == 1)
      assert(row['path'] == ANDROID_OUTPUT && row.dig('identity', 'kind') == 'directory' && row.dig('identity', 'entries') == 1)
      assert(row.dig('producer', 'task') == ':shared-core:compileAndroidDebug')
      assert(row.dig('producer', 'task_run_span_id') == '2' * 16 && row.dig('producer', 'compiler_span_id') == '4' * 16)
      assert(row.dig('producer', 'consumer_span_ids') == ['7' * 16])
      assert(analysis['gaps'].include?('android_output_directory_compile_time_bytes_unproven') && !analysis['selected_classpath_proven'])
      assert(!analysis['gaps'].include?('compiler_directory_or_empty_input_owner_unproven'))
      spec = Maintenance::AssessmentCompilerLibraries.requirements({ 'owner_inputs' => owners, 'archives' => [] }, classpaths: analysis)
      bound = Maintenance::AssessmentCompilerLibraries.bind(spec, [])
      assert(bound.dig('coverage', 'android_output_directory_producer_observations') == 1)
      assert(bound.dig('coverage', 'publication_leads').zero? && bound.dig('coverage', 'verified_inputs').zero?)

      changed = Marshal.load(Marshal.dump(raw))
      changed.first['raw_sha256'] = 'e' * 64
      assert(MOD.analyze(owners, [], traces: changed)['gaps'] == ['local_klib_trace_binding_mismatch'])
      assert(MOD.analyze(owners, [])['coverage']['android_output_directory_producer_observations'].zero?)
    end
  end

  test('Android directory evidence requires the correct bytes, selection roles and every consumer') do
    fixture do |roots|
      write_android_output(roots)
      raw = android_output_traces
      first = raw.fetch(1)
      first['source'] = 'build/logs/amper_2026-12-18_14-00-00_59-58_test/telemetry/kotlin_cli_traces.jsonl'
      first_span = spans(raw, 1).first
      args = first_span.fetch('attributes').find { |attribute| attribute['key'] == 'compiler-args' }
      args.dig('value', 'arrayValue', 'values') << { 'stringValue' => '-module-name=consumer' }
      second = Marshal.load(Marshal.dump(first))
      second_span = spans([second]).first
      second_span.merge!('spanId' => '8' * 16)
      second_args = second_span.fetch('attributes').find { |attribute| attribute['key'] == 'compiler-args' }
      second_args.dig('value', 'arrayValue', 'values').last['stringValue'] = '-module-name=consumer_test'
      raw << second
      raw.each_index do |i|
        spans(raw, i).each do |span|
          version = span['attributes'].find { |attribute| attribute['key'] == 'compiler-version' }
          version['value']['stringValue'] = '2.5.0' if version
        end
      end

      owners = local_capture(raw, roots, version: '2.5.0')
      capture = owners.fetch('compiler_classpaths')
      identity = capture.dig('inputs', ANDROID_OUTPUT, 'identity')
      output = Maintenance::AssessmentAndroidOutputs
      line = ['consumer', 26, 29, 'shared-core', 'classpath,friend', *identity.values_at('sha256', 'bytes', 'entries')].join("\t") + "\n"
      snapshot = output.parse_receipt(line, 59)
      assert(snapshot.dig('inputs', ANDROID_OUTPUT, 'identity') == identity)
      assert(output.parse_receipt(line.sub('shared-core', '../escape'), 59).nil?)
      receipts = [snapshot, snapshot.merge('compiler_module' => 'consumer_test')]
      capture['android_output_directory_snapshots'] = {
        'android-test' => { 'start_ns' => 1, 'end_ns' => 40, 'receipts' => receipts },
        'android-build-debug' => { 'start_ns' => 41, 'end_ns' => 50, 'receipts' => [] }
      }
      analysis = MOD.analyze(owners, [], traces: raw)
      proof = analysis['bindings'].first.dig('producer', 'compiler_input_snapshots')
      assert(proof['state'] == 'compiler_directory_bytes_matched' && proof['consumers'].map { |row| row['span_id'] } == ['7' * 16, '8' * 16])
      assert(!analysis['gaps'].include?('android_output_directory_compile_time_bytes_unproven') && !analysis['selected_classpath_proven'])

      [
        ->(rows) { rows.pop },
        ->(rows) { rows.last['pid'] += 1 },
        ->(rows) { rows.last['end_ns'] = 35 },
        ->(rows) { rows.last.dig('inputs', ANDROID_OUTPUT)['roles'] = ['classpath'] },
        ->(rows) { rows.last.dig('inputs', ANDROID_OUTPUT, 'identity')['sha256'] = 'f' * 64 },
        ->(rows) { rows << rows.first }
      ].each do |mutate|
        copy = Marshal.load(Marshal.dump(owners))
        mutate.call(copy.dig('compiler_classpaths', 'android_output_directory_snapshots', 'android-test', 'receipts'))
        result = MOD.analyze(copy, [], traces: raw)
        assert(result['bindings'].first.dig('producer', 'compiler_input_snapshots').nil?)
        assert(result['gaps'].include?('android_output_directory_compile_time_bytes_unproven'))
      end
    end
  end

  test('Android directory ownership refuses bad output declarations, execution and consumer timing') do
    fixture do |roots|
      write_android_output(roots)
      controls = [
        ->(rows, _consumer) { rows[1]['attributes'].pop },
        ->(rows, _consumer) { rows[1]['attributes'].last['value']['arrayValue']['values'].first['stringValue'] += '-other' },
        ->(rows, _consumer) { rows[1]['status'] = { 'code' => 'STATUS_CODE_ERROR' } },
        ->(rows, _consumer) { rows[0]['name'] = 'task :wrong:compileAndroidDebug' },
        ->(rows, _consumer) { rows[2]['name'] = 'inc: read-state' },
        ->(rows, _consumer) { rows[3]['traceId'] = 'c' * 32 },
        ->(rows, _consumer) { rows[5]['name'] = 'inc: execute' },
        ->(rows, _consumer) { rows << Marshal.load(Marshal.dump(rows[1])).merge('spanId' => '9' * 16) },
        ->(rows, _consumer) { rows << Marshal.load(Marshal.dump(rows[3])) },
        ->(_rows, consumer) { consumer['startTimeUnixNano'] = '19' },
        ->(_rows, consumer) { consumer['startTimeUnixNano'] = nil }
      ]
      controls.each do |alter|
        raw = android_output_traces
        alter.call(spans(raw), spans(raw, 1).first)
        result = MOD.analyze(local_capture(raw, roots), [], traces: raw)
        assert(result.dig('coverage', 'android_output_directory_producer_observations').zero?)
        assert(result['gaps'].include?('compiler_directory_or_empty_input_owner_unproven'))
      end
    end
  end

  LOCAL_KLIB = '{work}/build/tasks/_native_compileIosSimulatorArm64Debug/native.klib'

  def self.local_trace(args, name:, span:, start_ns:, end_ns:, trace: 'c' * 32)
    data = traces(args, native: true, name: name)
    data.first.dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans', 0).merge!(
      'traceId' => trace, 'spanId' => span, 'startTimeUnixNano' => start_ns, 'endTimeUnixNano' => end_ns)
    data
  end

  test('local KLib snapshots bind exact selections through the simulator test link') do
    fixture do |roots|
      artifact = File.join(roots.fetch('{work}'), LOCAL_KLIB.delete_prefix('{work}/'))
      FileUtils.mkdir_p(File.dirname(artifact))
      File.binwrite(artifact, 'packed test KLib')
      raw = local_trace(['-produce=library', '-output=' + LOCAL_KLIB], name: 'shared-core', span: 'a' * 16, start_ns: '10', end_ns: '20')
      raw.first['source'] = 'build/logs/amper_2026-12-18_14-00-00_59-58_build/telemetry/kotlin_cli_traces.jsonl'
      consumer = local_trace(['-produce=program', '-generate-test-runner', '-library=' + LOCAL_KLIB, '-Xinclude=' + LOCAL_KLIB],
        name: 'consumer', span: 'b' * 16, start_ns: '21', end_ns: '30')
      spans(raw) << spans(consumer).first
      spans(raw).each do |span|
        span['attributes'].find { |attribute| attribute['key'] == 'version' }['value']['stringValue'] = '2.5.0'
      end
      owners = local_capture(raw, roots, version: '2.5.0')
      capture = owners.fetch('compiler_classpaths')
      identity = capture.dig('inputs', LOCAL_KLIB, 'identity')
      args = Maintenance::BuildInputs.invocations(raw, compiler_version: '2.5.0', include_arguments: true).last.fetch('arguments')
      digest = Digest::SHA256.hexdigest(args.join("\0") + "\0")
      dir = File.join(roots.fetch('{cache}'), 'ios-test')
      FileUtils.mkdir_p(dir)
      lines = [[59, 22, 29, digest], [3, *identity.values_at('sha256', 'bytes')], [4, *identity.values_at('sha256', 'bytes')]]
      File.write(File.join(dir, 'compiler-60.tsv'), lines.map { |row| row.join("\t") + "\n" }.join)
      capture['ios_local_klib_snapshots'] = Maintenance::AssessmentLocalKlibs.capture(roots.fetch('{cache}'),
        { 'ios-test' => { 'start_ns' => 1, 'end_ns' => 40 } })
      result = MOD.analyze(owners, [], traces: raw)
      proof = result['bindings'].first.dig('producer', 'compiler_input_snapshots')
      assert(proof['state'] == 'compiler_klib_bytes_matched' && proof['identity'] == identity)
      assert(proof['consumers'].map { |row| row.values_at('operation', 'role') } == [%w[simulator_test_link library], %w[simulator_test_link include]])
      assert(!result['gaps'].include?('local_klib_compile_time_bytes_unproven') && !result['selected_classpath_proven'])
      spec = Maintenance::AssessmentCompilerLibraries.requirements({ 'owner_inputs' => owners, 'archives' => [] }, classpaths: result)
      coverage = Maintenance::AssessmentCompilerLibraries.bind(spec, []).fetch('coverage')
      assert(coverage.values_at('local_klib_snapshot_matches', 'local_klib_snapshot_consumer_pairs', 'local_klib_simulator_test_link_pairs') == [1, 2, 2])
      assert(coverage.values_at('android_output_directory_snapshot_matches', 'publication_leads', 'verified_inputs') == [0, 0, 0])

      [
        ->(rows) { rows.clear },
        ->(rows) { rows.first['parent_pid'] += 1 },
        ->(rows) { rows.first['end_ns'] = 35 },
        ->(rows) { rows.first['arguments_sha256'] = 'd' * 64 },
        ->(rows) { rows.first['inputs'].pop },
        ->(rows) { rows.first['inputs'].last['argument_index'] = 3 },
        ->(rows) { rows.first['inputs'].last['sha256'] = 'f' * 64 },
        ->(rows) { rows << rows.first }
      ].each do |mutate|
        copy = Marshal.load(Marshal.dump(owners))
        mutate.call(copy.dig('compiler_classpaths', 'ios_local_klib_snapshots', 'ios-test', 'events'))
        refused = MOD.analyze(copy, [], traces: raw)
        assert(refused['bindings'].first.dig('producer', 'compiler_input_snapshots').nil?)
        assert(refused['gaps'].include?('local_klib_compile_time_bytes_unproven'))
      end
    end
  end

  def self.local_capture(raw, roots, version: '2.4.10')
    config = settings('shared-core').merge(settings('consumer'))
    config.each_value { |fragments| fragments.each_value { |fragment| fragment.fetch('kotlin')['version'] = version } }
    capture = MOD.capture(raw, config, roots, compiler_version: version)
    { 'state' => 'collected', 'compiler_version' => version, 'invocations' => capture['invocations'],
      'effective_settings' => config, 'compiler_classpaths' => capture, 'compiler_traces_sha256' => Maintenance.digest(raw),
      'effective_settings_sha256' => Maintenance.digest(config), 'selected_plugin_artifacts' => {},
      'delegated_graphs' => [{ 'data' => BuildInputsTest.delegated }] }
  end

  test('local selected KLib binds to an earlier same-trace library producer without Maven or compile-time credit') do
    fixture do |roots|
      file = File.join(roots['{work}'], LOCAL_KLIB.delete_prefix('{work}/'))
      FileUtils.mkdir_p(File.dirname(file))
      File.binwrite(file, 'local compiler output')
      producer = local_trace(['-p', 'library', '-o', LOCAL_KLIB], name: 'shared-core', span: 'a' * 16, start_ns: '10', end_ns: '20')
      consumer = local_trace(['-library=' + LOCAL_KLIB, '-Xinclude=' + LOCAL_KLIB], name: 'consumer',
        span: 'b' * 16, start_ns: '21', end_ns: '30')
      raw = producer + consumer
      owners = local_capture(raw, roots)
      analysis = MOD.analyze(owners, [], traces: raw)
      row = analysis.fetch('bindings').first
      assert(analysis.dig('coverage', 'local_klib_producer_observations') == 1 && analysis.dig('coverage', 'inputs_with_observed_owner').zero?)
      assert(row['path'] == LOCAL_KLIB && row.dig('identity', 'sha256') == Maintenance.file_sha(file))
      assert(row.dig('producer', 'span_id') == 'a' * 16 && row.dig('producer', 'consumer_span_ids') == ['b' * 16])
      assert(analysis['gaps'].include?('local_klib_compile_time_bytes_unproven') && !analysis['selected_classpath_proven'])

      graph = { 'format' => 'toolchain-pretty-graph-v1', 'graphs' => [{ 'nodes' => [] }] }
      inputs = Maintenance::AssessmentSecurity.queries(graph, { 'owner_inputs' => owners, 'archives' => [] }, compiler_traces: raw)
      library = inputs.dig('library_requirements', 'inputs').first
      assert(library['state'] == 'selected_local_klib_producer_observed' && !library['lead'] && library['producer'] == row['producer'])
      assert(!inputs['gaps'].include?('unsupported_library_cache_layout') && inputs['gaps'].include?('local_klib_compile_time_bytes_unproven'))
      assert(MOD.analyze(owners, [], traces: consumer)['gaps'] == ['local_klib_trace_binding_mismatch'])
      assert(MOD.analyze(owners, [])['coverage']['local_klib_producer_observations'].zero?)
    end
  end

  test('local KLib producers refuse competing output claims, wrong trace or target, and missing or overlapping evidence') do
    fixture do |roots|
      file = File.join(roots['{work}'], LOCAL_KLIB.delete_prefix('{work}/'))
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, 'local compiler output')
      producer = local_trace(['-produce=library', '-output=' + LOCAL_KLIB], name: 'shared-core',
        span: 'a' * 16, start_ns: '10', end_ns: '20')
      consume = ->(**changes) do
        settings = { name: 'consumer', span: 'b' * 16, start_ns: '21', end_ns: '30' }.merge(changes)
        local_trace(['-library=' + LOCAL_KLIB], **settings)
      end
      alternate = local_trace(['-produce=program', '-output=' + LOCAL_KLIB], name: 'shared-core',
        span: 'd' * 16, start_ns: '11', end_ns: '16')
      wrong_target = consume.call
      wrong_target.first.dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans', 0)
        .fetch('attributes').find { |attribute| attribute['key'] == 'args' }
        .dig('value', 'arrayValue', 'values').first['stringValue'] = '-target=ios_arm64'
      [consume.call, producer + alternate + consume.call, producer + consume.call(trace: 'd' * 32),
       producer + consume.call(start_ns: '19'), producer + consume.call(start_ns: nil), producer + wrong_target].each do |raw|
        result = MOD.analyze(local_capture(raw, roots), [], traces: raw)
        assert(result.dig('coverage', 'local_klib_producer_observations').zero? && result['gaps'].include?('selected_maven_owner_unassigned'))
      end
      File.unlink(file)
      raw = producer + consume.call
      result = MOD.analyze(local_capture(raw, roots), [], traces: raw)
      assert(result.dig('coverage', 'local_klib_producer_observations').zero? && result['gaps'].include?('compiler_input_missing_or_unreadable'))
    end
  end

  def self.android_resource_fixture(roots, name: 'android-app', option: '-classpath', version: '2.4.10')
    path = MOD::ANDROID_RESOURCE_JAR
    file = File.join(roots['{work}'], path.delete_prefix('{work}/'))
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, 'resource classes')
    trace = traces([option + '=' + path], name: name)
    config = settings(name, 'android')
    config.fetch(name).fetch('settings@android').fetch('kotlin')['version'] = version
    attribute = trace.first.dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans', 0, 'attributes').find { |item| item['key'] == 'compiler-version' }
    attribute['value'] = { 'stringValue' => version }
    capture = MOD.capture(trace, config, roots, compiler_version: version)
    identity = capture.dig('inputs', path, 'identity')
    receipt = BuildInputsTest.delegated.merge('generated_task' => MOD::ANDROID_RESOURCE_BUILD,
      'generated_resource_jar' => { 'state' => 'observed', 'task' => MOD::ANDROID_RESOURCE_TASK, 'path' => path, 'identity' => identity })
    owner = { 'state' => 'collected', 'compiler_version' => version, 'effective_settings' => config,
      'effective_settings_sha256' => Maintenance.digest(config), 'compiler_traces_sha256' => Maintenance.digest(trace),
      'compiler_classpaths' => capture, 'invocations' => capture['invocations'], 'selected_plugin_artifacts' => {},
      'delegated_graphs' => [{ 'raw_sha256' => 'b' * 64, 'data' => receipt }] }
    [owner, trace]
  end

  test('the selected resource JAR binds exact task and bytes without a Maven publication lead') do
    fixture do |roots|
      owners, trace = android_resource_fixture(roots)
      graphs = { 'format' => 'toolchain-pretty-graph-v1', 'graphs' => [{ 'nodes' => [] }] }
      inputs = Maintenance::AssessmentSecurity.queries(graphs, { 'owner_inputs' => owners, 'archives' => [] }, compiler_traces: trace)
      analysis = inputs.dig('observed_owner_inputs', 'compiler_classpaths')
      assert(analysis.dig('coverage', 'android_resource_task_observations') == 1)
      row = inputs.dig('library_requirements', 'inputs').first
      receipt = owners['delegated_graphs'].first.fetch('data')
      assert(row['state'] == 'selected_android_resource_task_output_observed' && row['path'] == MOD::ANDROID_RESOURCE_JAR)
      assert(row['identity'] == receipt.dig('generated_resource_jar', 'identity') && !row['lead'] && !row['verified'])
      assert(row.dig('producer', 'task') == MOD::ANDROID_RESOURCE_TASK && row.dig('producer', 'receipt_sha256') == Maintenance.digest(receipt))
      assert(inputs['gaps'].include?('android_resource_jar_compile_time_bytes_unproven'))
      assert(MOD.analyze(owners, [])['coverage']['android_resource_task_observations'].zero?)
    end
  end

  test('the resource JAR closes its byte gap only for complete reads in the selected Kotlin process and span') do
    fixture do |roots|
      owners, trace = android_resource_fixture(roots, version: '2.5.0')
      trace.first['source'] = 'build/logs/amper_2026-12-18_07-40-00_59-58_build/telemetry/kotlin_cli_traces.jsonl'
      span = trace.first.dig('payloads', 0, 'resourceSpans', 0, 'scopeSpans', 0, 'spans', 0)
      span.merge!('traceId' => 'a' * 32, 'spanId' => 'b' * 16, 'startTimeUnixNano' => '31', 'endTimeUnixNano' => '39')
      capture = MOD.capture(trace, owners.fetch('effective_settings'), roots, compiler_version: '2.5.0')
      owners.merge!('compiler_traces_sha256' => Maintenance.digest(trace), 'compiler_classpaths' => capture, 'invocations' => capture.fetch('invocations'))
      identity = capture.dig('inputs', MOD::ANDROID_RESOURCE_JAR, 'identity')
      event = identity.slice('sha256', 'bytes').merge('pid' => 59, 'sequence' => 0, 'type' => 'index', 'time_ns' => 33)
      capture['android_resource_jar_reads'] = {
        'android-test' => { 'start_ns' => 1, 'end_ns' => 20, 'events' => [] },
        'android-build-debug' => { 'start_ns' => 30, 'end_ns' => 40, 'events' => [event, event.merge('sequence' => 1, 'type' => 'entry', 'time_ns' => 35)] }
      }
      analysis = MOD.analyze(owners, [], traces: trace)
      verified = analysis['bindings'].first.dig('producer', 'compiler_read')
      assert(verified.values_at('state', 'pid', 'span_id', 'index_reads', 'entry_reads') == ['compiler_archive_bytes_matched', 59, 'b' * 16, 1, 1])
      assert(!analysis['gaps'].include?('android_resource_jar_compile_time_bytes_unproven') && !analysis['selected_classpath_proven'])

      untrusted = [
        ->(rows) { rows.clear },
        ->(rows) { rows.first['pid'] = 60 },
        ->(rows) { rows.first['time_ns'] = 30 },
        ->(rows) { rows.last['sha256'] = 'f' * 64 },
        ->(rows) { rows.last['bytes'] += 1 },
        ->(rows) { rows.last['type'] = 'unavailable' },
        ->(rows) { rows.last['sequence'] = 2 }
      ]
      untrusted.each do |mutate|
        copy = Marshal.load(Marshal.dump(owners))
        mutate.call(copy.dig('compiler_classpaths', 'android_resource_jar_reads', 'android-build-debug', 'events'))
        result = MOD.analyze(copy, [], traces: trace)
        assert(result.dig('bindings', 0, 'producer', 'compiler_read').nil?)
        assert(result['gaps'].include?('android_resource_jar_compile_time_bytes_unproven'))
      end
    end
  end

  test('resource JAR binding refuses missing or skipped evidence, wrong task or path, changed bytes and duplicate builds') do
    fixture do |roots|
      mutations = [
        ->(receipt) { receipt.delete('generated_resource_jar') },
        ->(receipt) { receipt['generated_resource_jar'] = { 'state' => 'incomplete', 'reason' => 'task_run_unproven' } },
        ->(receipt) { receipt['generated_resource_jar']['task'] = ':other:generateDebugRFile' },
        ->(receipt) { receipt['generated_resource_jar']['path'] = '{work}/another/R.jar' },
        ->(receipt) { receipt['generated_resource_jar']['identity'] = receipt['generated_resource_jar']['identity'].merge('sha256' => 'f' * 64) }
      ]
      mutations.each do |mutate|
        owners, trace = android_resource_fixture(roots)
        mutate.call(owners['delegated_graphs'].first.fetch('data'))
        assert(MOD.analyze(owners, [], traces: trace)['coverage']['android_resource_task_observations'].zero?)
      end
      owners, trace = android_resource_fixture(roots)
      owners['delegated_graphs'] << owners['delegated_graphs'].first
      assert(MOD.analyze(owners, [], traces: trace)['coverage']['android_resource_task_observations'].zero?)
      owners, trace = android_resource_fixture(roots, name: 'shared-core')
      assert(MOD.analyze(owners, [], traces: trace)['coverage']['android_resource_task_observations'].zero?)
      owners, trace = android_resource_fixture(roots, option: '-Xfriend-paths')
      assert(MOD.analyze(owners, [], traces: trace)['coverage']['android_resource_task_observations'].zero?)
    end
  end

  test('a later input hash cannot hide mutation of an earlier captured input') do
    fixture do |roots|
      original = MOD.method(:fingerprint)
      [['{home}/input.jar:{sdk}/android.jar', File.join(roots['{home}'], 'input.jar')],
       ['{work}/classes:{work}/classes/A.class', File.join(roots['{work}'], 'classes/A.class')]].each do |paths, target|
        count = 0
        MOD.define_singleton_method(:fingerprint) do |path, bound_roots, limit|
          count += 1
          File.binwrite(target, 'changed') if count == 2
          original.call(path, bound_roots, limit)
        end
        result = MOD.capture(traces(['-classpath=' + paths]), settings, roots, compiler_version: '2.4.10')
        assert(result['inputs'].values.all? { |row| row['state'] == 'incomplete' && !row['identity'] })
      end
    ensure
      MOD.define_singleton_method(:fingerprint, original) if original
    end
  end

  test('JVM plugin-bearing invocations remain compatible with scoped plugin requirements') do
    tr = traces(['-Xplugin={cache}/selected.jar', '-classpath={home}/input.jar'], name: 'export-tool')
    config = settings('export-tool', 'jvm')
    config['export-tool']['settings@jvm'].merge!('compose' => { 'enabled' => false })
    config['export-tool']['settings@jvm']['kotlin']['compilerPlugins'] = [{ 'dependency' => { 'groupId' => 'example', 'artifactId' => 'compiler', 'version' => '1.0' } }]
    calls = MOD.extract(tr, config, compiler_version: '2.4.10')
    owners = { 'state' => 'collected', 'compiler_version' => '2.4.10', 'toolchain_version' => '0.14.1', 'invocations' => calls,
      'effective_settings' => config, 'effective_settings_sha256' => Maintenance.digest(config),
      'selected_plugin_artifacts' => { '{cache}/selected.jar' => { 'sha256' => 'a' * 64, 'bytes' => 5 } } }
    spec = Maintenance::AssessmentCompilerPlugins.requirements(owners)
    assert(spec['state'] == 'collected' && spec['invocations'][0]['platform'] == 'jvm')
  end

  test('security summaries rederive explicit capture coverage and retain wider gaps') do
    tr = traces(['-classpath={home}/input.jar'])
    cap = MOD.retained(tr, settings, { 'home' => { 'input.jar' => { 'sha256' => 'b' * 64, 'bytes' => 5 } } }, compiler_version: '2.4.10')
    owners = { 'state' => 'collected', 'compiler_version' => '2.4.10', 'invocations' => cap['invocations'], 'selected_plugin_artifacts' => {},
      'compiler_classpaths' => cap, 'compiler_traces_sha256' => Maintenance.digest(tr), 'effective_settings_sha256' => Maintenance.digest(settings),
      'delegated_graphs' => [{ 'data' => BuildInputsTest.delegated }] }
    graph = { 'format' => 'toolchain-pretty-graph-v1', 'graphs' => [{ 'nodes' => [] }] }
    inputs = Maintenance::AssessmentSecurity.queries(graph, { 'owner_inputs' => owners, 'archives' => [] })
    assert(inputs['observed_owner_inputs']['compiler_classpaths']['coverage']['fingerprinted_inputs'] == 1)
    assert(inputs['observed_owner_inputs']['compiler_classpaths']['sha256'] == Maintenance.digest(MOD.analyze(owners, [])))
    assert(inputs['gaps'].include?('implicit_compiler_inputs_not_enumerated') && inputs['gaps'].include?('selected_build_owner_classpaths_unproven'))
  end

  test('assessment capture binds private SDK bytes and JVM labels before workspace cleanup') do
    fixture do |roots|
      work, cache, home, sdk = %w[work cache home sdk].map { |key| roots.fetch("{#{key}}") }
      control = File.join(work, 'control'); FileUtils.mkdir_p([control, File.join(work, 'build/logs'), File.join(cache, 'gradle/mobi-delegated-evidence')])
      File.write(File.join(cache, 'selected.jar'), 'plugin')
      a = traces(["-Xplugin=#{cache}/selected.jar", "-classpath=#{sdk}/android.jar:#{home}/input.jar"])
      j = traces(["-Xplugin=#{cache}/selected.jar", "-classpath=#{home}/input.jar"], name: 'export-tool')
      raw = a[0]['payloads'][0]; raw['resourceSpans'][0]['scopeSpans'][0]['spans'] += j[0]['payloads'][0]['resourceSpans'][0]['scopeSpans'][0]['spans']
      File.write(File.join(work, 'build/logs/kotlin_cli_traces.jsonl'), JSON.generate(raw) + "\n")
      File.write(File.join(cache, 'gradle/mobi-delegated-evidence/build.json'), JSON.generate(BuildInputsTest.delegated))
      config = settings.merge(settings('export-tool', 'jvm'))
      File.write(File.join(control, 'effective-settings.json'), JSON.generate(config))
      check = Maintenance::AssessmentCheck.allocate
      { work: work, cache: cache, output: File.dirname(work), control: control, env: { 'HOME' => home, 'ANDROID_SDK_ROOT' => sdk }, version: '0.14.1',
        report: { 'toolchain_version' => '0.14.1' } }.each { |name, value| check.instance_variable_set('@' + name.to_s, value) }
      result = check.capture_owner_inputs
      assert(result['state'] == 'collected' && result['invocations'].map { |call| call['platform'] } == %w[android jvm])
      assert(result['compiler_classpaths']['inputs']['{sdk}/android.jar']['identity']['sha256'] == Maintenance.file_sha(File.join(sdk, 'android.jar')))
      assert(result['compiler_traces_sha256'] == result['compiler_classpaths']['traces_sha256'])
      assert(File.file?(File.join(control, 'compiler-classpaths.json')))
      Dir.mktmpdir do |outside|
        check.instance_variable_get('@env')['ANDROID_SDK_ROOT'] = outside
        assert(check.capture_owner_inputs['gaps'] == ['compiler_input_sdk_not_private'])
      end
    end
  end

  test('Native defining JAR receipts bind every compiler process to its phase distribution bytes') do
    proof = Maintenance::AssessmentNativeCompilerJar
    proof_versions = Maintenance::AssessmentLocalKlibs::VERSIONS
    proof_versions.each do |version|
      Dir.mktmpdir do |root|
        path = "Library/Caches/JetBrains/Kotlin/extract.cache/0123456789-kotlin-native-prebuilt-#{version}-macos-aarch64.tar.gz.123abc.d/konan/lib/kotlin-native-compiler-embeddable.jar"
        digest = Digest::SHA256.hexdigest(version)
        downloads = { 'home' => { path => { 'sha256' => digest, 'bytes' => 87_267_039 } } }
        windows = { 'ios-test' => { 'start_ns' => 1, 'end_ns' => 100 }, 'ios-build-debug' => { 'start_ns' => 100, 'end_ns' => 200 } }
        windows.each_key { |name| FileUtils.mkdir_p(File.join(root, name)) }
        raw = (proof::LIBRARY_MODULES + ['shared-ios-app']).each_with_index.flat_map do |name, index|
          options = index == proof::LIBRARY_MODULES.size ? %w[-produce=program -generate-test-runner] : %w[-produce=library]
          options += ["-output={work}/output-#{index}"]
          first = 5 + index * 10
          tr = local_trace(options, name: name, span: format('%016x', index + 1), start_ns: first.to_s, end_ns: (first + 7).to_s)
          tr.first['source'] = 'build/logs/amper_2026-12-19_22-00-00_59-58_build/telemetry/kotlin_cli_traces.jsonl'
          spans(tr).first['attributes'].find { |a| a['key'] == 'version' }['value']['stringValue'] = version
          args_sha = Digest::SHA256.hexdigest((['-target=ios_simulator_arm64'] + options).join("\0") + "\0")
          row = [59, first + 1, first + 6, args_sha, '{home}/' + path, digest, 87_267_039].join("\t") + "\n"
          File.write(File.join(root, 'ios-test', "compiler-#{60 + index}.tsv"), row)
          tr
        end
        captured = proof.capture(root, windows)
        matched = proof.derive(captured, raw, downloads, version)
        assert(matched['state'] == proof::MATCHED && matched['bindings'].size == 8 && matched['gaps'].empty?)
        assert(matched['bindings'].last['operation'] == 'simulator_test_link')
        assert(proof.derive(captured, raw, downloads, (proof_versions - [version]).first)['gaps'] == [proof::GAP])
        changed = { 'home' => { path => downloads.dig('home', path).merge('sha256' => '0' * 64) } }
        assert(proof.derive(captured, raw, changed, version)['gaps'] == [proof::GAP])

        events = captured.dig('ios-test', 'events')
        events << events.first.merge('pid' => 68)
        assert(proof.derive(captured, raw, downloads, version)['gaps'] == [proof::GAP])
        events.pop
        events.shift
        assert(proof.derive(captured, raw, downloads, version)['gaps'] == [proof::GAP])
      end
    end
  end

  test('bundled Native inputs bind only through the originating compiler invocation') do
    proof = Maintenance::AssessmentSimulatorStdlib
    jars = Maintenance::AssessmentNativeCompilerJar
    root = '{home}/distribution'
    distribution = root + '/konan/lib/kotlin-native-compiler-embeddable.jar'
    namespace = root + '/klib/platform/ios_simulator_arm64/org.jetbrains.kotlin.native.platform.'
    jar = { 'pid' => 60, 'parent_pid' => 59, 'start_ns' => 12, 'end_ns' => 20, 'arguments_sha256' => 'a' * 64 }
    rows = { 'ios-test' => { 'start_ns' => 10, 'end_ns' => 30, 'events' => [jar] } }
    binding = { 'command' => 'ios-test', 'pid' => 60, 'span_id' => 'b' * 16, 'event_sha256' => Maintenance.digest(jar) }
    reference = { 'state' => jars::MATCHED, 'distribution_jar' => distribution, 'bindings' => [binding] }
    library = { 'sha256' => 'c' * 64, 'bytes' => 512, 'files' => 4 }
    event = jar.merge('start_ns' => 13, 'end_ns' => 21, 'graphs' => 1,
      'libraries' => [library.merge('path' => root + '/klib/common/stdlib'), library.merge('path' => namespace + 'NewFramework')])
    observations = { proof::BUNDLED_PROOF => { 'ios-test' => rows.fetch('ios-test').merge('events' => [event]) },
      jars::PROOF => rows }
    assert(proof.bundled_coverage(observations, reference).values_at('state', 'expected_spans') == ['complete', 1])
    event['arguments_sha256'] = 'f' * 64
    assert(proof.bundled_coverage(observations, reference).values_at('state', 'bindings') == ['incomplete', []])
  end

  test('Native JDK receipts match the mapped files of every bound compiler process, including the test link') do
    proof = Maintenance::AssessmentNativeRuntimeJdk
    jars = Maintenance::AssessmentNativeCompilerJar
    fields = { 'bin/java' => [7, 41, 'a' * 64, 70_432], 'lib/modules' => [7, 42, 'b' * 64, 144_620_861] }
    executable = 'c' * 64
    image = { 'home_sha256' => 'd' * 64, 'java_executable_sha256' => executable, 'files' => fields.transform_values do |id|
      %w[device inode sha256 bytes].zip(id).to_h.merge('kind' => 'file', 'stat_sha256' => 'e' * 64)
    end }
    windows = { 'ios-test' => { 'start_ns' => 1, 'end_ns' => 100 }, 'ios-build-debug' => { 'start_ns' => 100, 'end_ns' => 200 } }
    Dir.mktmpdir do |root|
      windows.each_key { |name| FileUtils.mkdir_p(File.join(root, name)) }
      bindings = []
      jar_events = 8.times.map do |index|
        pid = 60 + index
        start = 5 + index * 10
        entry = { 'pid' => pid, 'start_ns' => start, 'end_ns' => start + 7 }
        bindings << { 'pid' => pid, 'command' => 'ios-test', 'event_sha256' => Maintenance.digest(entry),
          'operation' => index == 7 ? 'simulator_test_link' : 'library_compilation' }
        row = [start + 1, start + 5, executable, *fields.values.flatten].join("\t") + "\n"
        File.write(File.join(root, 'ios-test', "runtime-#{pid}.tsv"), row)
        entry
      end
      observed = proof.capture(root, windows.transform_values { |window| window.merge('before' => image, 'after' => image) })
      jar_windows = windows.transform_values { |window| window.merge('events' => []) }
      jar_windows.fetch('ios-test')['events'] = jar_events
      jar_proof = { 'state' => jars::MATCHED, 'kotlin' => '2.5.0', 'bindings' => bindings }
      matched = proof.derive(observed, jar_windows, jar_proof)
      assert(matched['state'] == proof::MATCHED && matched['bindings'].size == 8 && matched['files'].keys == fields.keys)
      assert(matched['bindings'].last['operation'] == 'simulator_test_link')

      [
        ->(capture) { capture.fetch('events').pop },
        ->(capture) { capture.fetch('events').last['pid'] += 10 },
        ->(capture) { capture.fetch('events').last['end_ns'] += 10 },
        ->(capture) { capture.fetch('events').last['java_executable_sha256'] = 'f' * 64 },
        ->(capture) { capture.fetch('events').last.dig('files', 'bin/java')['sha256'] = '0' * 64 },
        ->(capture) { capture.fetch('events').last.dig('files', 'lib/modules')['inode'] += 1 },
        ->(capture) { capture.fetch('events').last.dig('files', 'lib/modules')['bytes'] += 1 },
        ->(capture) { capture['after'] = {} }
      ].each do |change|
        altered = Marshal.load(Marshal.dump(observed))
        change.call(altered.fetch('ios-test'))
        assert(proof.derive(altered, jar_windows, jar_proof)['gaps'] == [proof::GAP])
      end
    end
  end

  test('simulator stdlib receipts bind actual linker archives to one matching test link') do
    proof = Maintenance::AssessmentSimulatorStdlib
    source_path = '{cache}/extract.cache/abc-kotlin-native-prebuilt-2.5.0-macos-aarch64.tar.gz.123.d/klib/common/stdlib'
    archive_path = '{work}/build/tasks/stdlib-per-file-cache/bin/libstdlib-cache.a'
    args = ['-produce=program', '-generate-test-runner', '-module-name=shared-ios-app_test', "-output=#{proof::OUTPUT}"]
    raw = local_trace(args, name: 'shared-ios-app', span: 'a' * 16, start_ns: '20', end_ns: '40')
    raw.first['source'] = 'build/logs/amper_2026-12-19_22-00-00_59-58_build/telemetry/kotlin_cli_traces.jsonl'
    spans(raw).first['attributes'].find { |a| a['key'] == 'version' }['value']['stringValue'] = '2.5.0'
    arguments = Digest::SHA256.hexdigest((['-target=ios_simulator_arm64'] + args).join("\0") + "\0")
    data = [[59, 21, 39, arguments, 'b' * 64], [source_path, 'c' * 64, 900, 12], [archive_path, 'd' * 64, 300]]
      .map { |row| row.join("\t") }.join("\n") + "\n"
    event = proof.parse(data, 60)
    capture = { 'traces_sha256' => Maintenance.digest(raw),
      'ios_simulator_test_stdlib' => { 'start_ns' => 10, 'end_ns' => 50, 'event' => event } }
    report = proof.derive(capture, raw, '2.5.0')
    assert(report['state'] == 'test_link_stdlib_bytes_matched' && report['span_id'] == 'a' * 16)
    assert(report['linker_caches'].values_at('count', 'bytes') == [1, 300])
    assert(proof.derive_linker(capture, report)['gaps'] == [proof::LINKER_GAP])

    rows = [['linker-executable-before', 25, proof::XCODE_LINKER, 'e' * 64, 2_750_064],
      ['linker-executable-after', 36, proof::XCODE_LINKER, 'e' * 64, 2_750_064]]
    linker_receipt = data + rows.map { |row| row.join("\t") }.join("\n") + "\n"
    linker_capture = Marshal.load(Marshal.dump(capture))
    linker_capture['ios_simulator_test_stdlib']['event'] = proof.parse(linker_receipt, 60)
    verified = proof.derive_linker(linker_capture, proof.derive(linker_capture, raw, '2.5.0'))
    assert(verified['state'] == proof::LINKER_MATCHED && verified['span_id'] == report['span_id'])
    assert(verified.dig('before', 'observed_at_ns') == 25 && verified.dig('after', 'observed_at_ns') == 36)
    assert(verified.dig('before', 'bytes') == 2_750_064 && verified.dig('after', 'sha256') == 'e' * 64)
    assert(proof.derive_linker(linker_capture, report)['gaps'] == [proof::LINKER_GAP])

    [
      ->(row) { row.delete('after') },
      ->(row) { row.fetch('after')['sha256'] = '0' * 64 },
      ->(row) { row.fetch('after')['bytes'] += 1 },
      ->(row) { row.fetch('before')['observed_at_ns'] = 40 },
      ->(row) { row.fetch('before')['path'] = '{developer}/usr/bin/ld' }
    ].each do |change|
      altered = Marshal.load(Marshal.dump(linker_capture))
      change.call(altered.dig('ios_simulator_test_stdlib', 'event', 'linker_executable'))
      assert(proof.derive_linker(altered, proof.derive(altered, raw, '2.5.0'))['gaps'] == [proof::LINKER_GAP])
    end
    duplicate = proof.parse(linker_receipt + rows.first.join("\t") + "\n", 60)
    assert(duplicate['stdlib'] == event['stdlib'] && !duplicate.key?('linker_executable'))

    assert(proof.derive(capture, raw, '2.5.0-RC')['state'] == 'incomplete')
    assert(proof.parse(data.sub(archive_path, '{work}/../unowned.a'), 60).nil?)

    [
      ->(row) { row['end_ns'] = 41 },
      ->(row) { row['parent_pid'] = 60 },
      ->(row) { row['arguments_sha256'] = '0' * 64 },
      ->(row) { row['linker_caches'] *= 2 },
      ->(row) { row['linker_caches'].first['bytes'] = proof::MAX_CACHE_BYTES + 1 },
      ->(row) { row['stdlib']['path'] = source_path.sub('2.5.0-macos', '2.5.0-RC-macos') }
    ].each do |change|
      altered = Marshal.load(Marshal.dump(capture))
      change.call(altered.dig('ios_simulator_test_stdlib', 'event'))
      assert(proof.derive(altered, raw, '2.5.0')['state'] == 'incomplete')
    end

    capture.dig('ios_simulator_test_stdlib', 'event')['linker_caches'] = []
    assert(proof.derive(capture, raw, '2.5.0').dig('linker_caches', 'count').zero?)

    assert(proof.derive_platforms(capture, proof.derive(capture, raw, '2.5.0'))['state'] == 'incomplete')
    platform = 'org.jetbrains.kotlin.native.platform.Foundation'
    platform_path = source_path.delete_suffix('common/stdlib') + "#{proof::PLATFORM_ROOT}/#{platform}"
    platform_archive = "{cache}/#{platform}-cache/bin/libFoundation.a"
    platform_rows = [
      ['platform-source', platform_path, 'e' * 64, 800, 4],
      ['platform-cache', platform, platform_archive, 'f' * 64, 200]
    ]
    paired = data + platform_rows.map { |row| row.join("\t") }.join("\n") + "\n"
    capture['ios_simulator_test_stdlib']['event'] = proof.parse(paired, 60)
    stdlib = proof.derive(capture, raw, '2.5.0')
    platforms = proof.derive_platforms(capture, stdlib)
    assert(platforms['state'] == 'test_link_platform_klib_bytes_matched' && platforms['span_id'] == stdlib['span_id'])
    assert(platforms['platform_libraries'].values_at('count', 'bytes', 'files') == [1, 800, 4])
    assert(platforms['linker_caches'].values_at('count', 'bytes', 'owners') == [1, 200, 1])

    [
      ->(row) { row['platform_linker_caches'].first['owner'] = 'org.jetbrains.kotlin.native.platform.UIKit' },
      ->(row) { row['platform_linker_caches'].first['path'] = archive_path },
      ->(row) { row['platform_libraries'].first['path'] = platform_path.sub('ios_simulator_arm64', 'ios_arm64') },
      ->(row) { row['platform_libraries'].first['bytes'] = proof::MAX_SOURCE_BYTES + 1 },
      ->(row) { row['platform_libraries'] *= 2 }
    ].each do |change|
      altered = Marshal.load(Marshal.dump(capture))
      change.call(altered.dig('ios_simulator_test_stdlib', 'event'))
      assert(proof.derive_platforms(altered, proof.derive(altered, raw, '2.5.0'))['state'] == 'incomplete')
    end
  end

  test('simulator test executable bytes bind the fresh link to the later cache-hit task') do
    proof = Maintenance::AssessmentSimulatorTestOutput
    stdlib = Maintenance::AssessmentSimulatorStdlib
    trace_id = 'c' * 32
    command = 'a' * 16
    warm_id = 'd' * 32
    row = lambda do |name, trace, id, parent, first, last, status = nil|
      attributes = status ? [
        { 'key' => 'status', 'value' => { 'stringValue' => status } },
        { 'key' => 'output-files', 'value' => { 'arrayValue' => { 'values' => [{ 'stringValue' => proof::OUTPUT }] } } }
      ] : []
      { 'name' => name, 'traceId' => trace, 'spanId' => id, 'parentSpanId' => parent, 'attributes' => attributes,
        'startTimeUnixNano' => first.to_s, 'endTimeUnixNano' => last.to_s }
    end
    raw = local_trace(['-produce=program', '-generate-test-runner', '-module-name=shared-ios-app_test', "-output=#{proof::OUTPUT}"],
      name: 'shared-ios-app', span: command, start_ns: '20', end_ns: '40', trace: trace_id)
    active_spans = spans(raw)
    active_spans.first['parentSpanId'] = '3' * 16
    active_spans.concat([
      row.call(proof::TASK, trace_id, '1' * 16, nil, 12, 45),
      row.call(proof::INCREMENTAL_TASK, trace_id, '2' * 16, '1' * 16, 13, 44, 'NoPreviousState'),
      row.call(proof::EXECUTE, trace_id, '3' * 16, '2' * 16, 14, 43),
      row.call(proof::TASK, warm_id, '4' * 16, nil, 65, 75),
      row.call(proof::INCREMENTAL_TASK, warm_id, '5' * 16, '4' * 16, 66, 74, 'CacheHit')
    ])
    Dir.mktmpdir do |work|
      path = File.join(work, proof::OUTPUT.delete_prefix('{work}/'))
      assert(proof.snapshot(work) == { 'state' => 'absent' })
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, "simulator executable\0")
      File.chmod(0o755, path)
      identity = proof.snapshot(work)
      assert(identity == { 'path' => proof::OUTPUT, 'sha256' => Maintenance.file_sha(path), 'bytes' => File.size(path) })
      File.rename(path, path + '.real')
      File.symlink(path + '.real', path)
      assert(proof.snapshot(work).nil?)

      header = [59, 21, 39, 'a' * 64, 'b' * 64].join("\t")
      library = ["{work}/stdlib", 'c' * 64, 900, 12].join("\t")
      output = ['link-output', 31, proof::OUTPUT, identity.fetch('sha256'), identity.fetch('bytes')].join("\t")
      event = stdlib.parse([header, library, output].join("\n") + "\n", 60)
      assert(event.fetch('link_output') == identity.merge('observed_at_ns' => 31))
      capture = { 'traces_sha256' => Maintenance.digest(raw), 'ios_simulator_test_stdlib' => { 'event' => event },
        proof::PROOF => { 'ios-test' => { 'start_ns' => 10, 'end_ns' => 50, 'before' => { 'state' => 'absent' }, 'after' => identity },
          'ios-build-debug' => { 'start_ns' => 60, 'end_ns' => 80, 'before' => identity.dup, 'after' => identity.dup } } }
      link = { 'state' => stdlib::LINKER_MATCHED, 'version' => '2.5.0', 'trace_id' => trace_id, 'span_id' => command, 'pid' => 60,
        'receipt_sha256' => Maintenance.digest(event), 'after' => { 'observed_at_ns' => 30 } }
      matched = proof.derive(capture, raw, link)
      assert(matched['state'] == proof::MATCHED && matched['identity'] == identity && matched.dig('cached_task', 'status') == 'CacheHit')

      changed = Marshal.load(Marshal.dump(capture))
      changed.dig(proof::PROOF, 'ios-build-debug', 'after')['sha256'] = '0' * 64
      assert(proof.derive(changed, raw, link)['gaps'] == [proof::GAP])
      changed = Marshal.load(Marshal.dump(capture))
      changed.dig(proof::PROOF, 'ios-test')['before'] = identity
      assert(proof.derive(changed, raw, link)['gaps'] == [proof::GAP])
      changed = Marshal.load(Marshal.dump(capture))
      changed.dig('ios_simulator_test_stdlib', 'event', 'link_output')['bytes'] += 1
      assert(proof.derive(changed, raw, link)['gaps'] == [proof::GAP])

      warm = active_spans.last
      warm['attributes'].first['value']['stringValue'] = 'NoPreviousState'
      capture['traces_sha256'] = Maintenance.digest(raw)
      assert(proof.derive(capture, raw, link)['gaps'] == [proof::GAP])
      warm['attributes'].first['value']['stringValue'] = 'CacheHit'
      active_spans << row.call(proof::EXECUTE, warm_id, '6' * 16, warm.fetch('spanId'), 67, 73)
      capture['traces_sha256'] = Maintenance.digest(raw)
      assert(proof.derive(capture, raw, link)['gaps'] == [proof::GAP])
    end
  end

  test('iOS app link evidence binds the Clang command and its observed linker child to each archive receipt') do
    proof = Maintenance::AssessmentIosAppLinkDriver
    linker = Maintenance::AssessmentIosAppLinker
    Dir.mktmpdir do |root|
      root = File.realpath(root)
      work = File.join(root, 'work with space')
      developer = File.join(root, 'Developer')
      clang = File.join(developer, proof::DRIVER)
      FileUtils.mkdir_p(File.dirname(clang))
      File.binwrite(clang, "driver binary\0")
      File.chmod(0o755, clang)
      before = proof.snapshot(developer)
      assert(before.fetch('identity') == { 'sha256' => Maintenance.file_sha(clang), 'bytes' => File.size(clang) })
      driver = before.reject { |key, _| key == 'observed_at_ns' }
      ld = File.join(developer, linker::LINKER)
      File.binwrite(ld, "linker binary\0")
      File.chmod(0o755, ld)
      link_sample = linker.snapshot(developer).reject { |key, _| key == 'observed_at_ns' }
      assert(link_sample['identity'] == { 'sha256' => Maintenance.file_sha(ld), 'bytes' => File.size(ld) })

      archives = {}
      linker_windows = {}
      windows = proof::COMMANDS.zip(%w[built reused]).each_with_index.to_h do |(command, mode), index|
        derived = File.join(work, proof::ARCHIVE::DERIVED.fetch(command))
        product = File.join(derived, proof::PRODUCT)
        dependency = File.join(derived, proof::ARCHIVE::DEPENDENCY_INFO)
        argv = [clang, '-target', 'arm64-apple-ios26.0-simulator', '-dynamiclib', '-lMobiNative',
          '-Xlinker', '-dependency_info', '-Xlinker', dependency, '-o', product, '-v']
        sdk_suffix = '/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator27.3.sdk'
        child = [ld, '-arch', 'arm64', '-platform_version', 'ios-simulator', '26.0', '27.3', '-dylib',
          '-lMobiNative', '-dependency_info', dependency, '-syslibroot', developer + sdk_suffix, '-lSystem', '-lc++', '-lobjc', '-o', product]
        log = "Ld #{product} normal (in target 'app' from project 'module')\n    cd #{Shellwords.escape(work)}\n    #{Shellwords.join(argv)}\n"
        verbose = log + "Apple clang version fixture\n #{Shellwords.join(child)}\n\n"
        selection = proof.selection(log, work, command, developer)
        assert(selection && selection['driver'] == proof::DRIVER_TOKEN && selection['argv_sha256'] == Maintenance.digest(argv))
        assert(proof.selection(log + log, work, command, developer).nil?)
        assert(proof.selection(log.sub('-lMobiNative', '-lOther'), work, command, developer).nil?)
        assert(proof.selection(log.sub('ios26.0-simulator', 'ios26.0'), work, command, developer).nil?)
        assert(proof.selection(log.sub(Shellwords.escape(dependency), '/other.dat'), work, command, developer).nil?)

        start = 10 + index * 50
        receipt = { 'state' => 'app_linked_archive_bytes_matched', 'mode' => mode, 'kotlin' => '2.5.0',
          'linked_product_path' => selection.fetch('linked_product_path'), 'linker_dependency_sha256' => 'c' * 64,
          'linked_product' => { 'sha256' => 'd' * 64, 'bytes' => 128 }, 'linked_at_ns' => start + 5 }
        archives[command] = receipt
        driver_window = { 'before' => driver.merge('observed_at_ns' => start - 2), 'after' => driver.merge('observed_at_ns' => start + 12),
          'start_ns' => start, 'end_ns' => start + 10, 'selection' => selection, 'log_sha256' => Digest::SHA256.hexdigest(verbose),
          'archive_link_receipt_sha256' => Maintenance.digest(receipt) }
        actual = linker.selection(verbose, work, command, developer, selection)
        assert(actual && actual['linker_argv_sha256'] == Maintenance.digest(child))
        assert(actual.values_at('libsystem_sysroot', 'libcpp_sysroot', 'libobjc_sysroot') == ['{developer}' + sdk_suffix] * 3)
        ambiguous = linker.selection(verbose.sub('-lc++', '-lc++ -lc++'), work, command, developer, selection)
        assert(ambiguous['libsystem_sysroot'] == '{developer}' + sdk_suffix && !ambiguous.key?('libcpp_sysroot'))
        ambiguous_objc = linker.selection(verbose.sub('-lobjc', '-lobjc -lobjc'), work, command, developer, selection)
        assert(ambiguous_objc['libcpp_sysroot'] == '{developer}' + sdk_suffix && !ambiguous_objc.key?('libobjc_sysroot'))
        assert(linker.selection(log, work, command, developer, selection).nil?)
        assert(linker.selection(log + " #{Shellwords.join(child)}\n" * 2, work, command, developer, selection).nil?)
        assert(linker.selection(log + " #{Shellwords.join(child).sub('ios-simulator', 'ios')}\n", work, command, developer, selection).nil?)
        linker_windows[command] = { 'before' => link_sample.merge('observed_at_ns' => start - 1),
          'after' => link_sample.merge('observed_at_ns' => start + 11), 'selection' => actual,
          'log_sha256' => driver_window.fetch('log_sha256'), 'driver_observation_sha256' => Maintenance.digest(driver_window) }
        [command, driver_window]
      end
      capture = { proof::PROOF => windows, linker::PROOF => linker_windows, 'swift_export_archive_links' => archives }
      result = proof.derive(capture, '2.5.0')
      assert(result['state'] == proof::MATCHED && result.fetch('bindings').map { |link| link['archive_mode'] } == %w[built reused])
      selected = linker.derive(capture, result)
      assert(selected['state'] == linker::MATCHED && selected.dig('linker', 'identity') == link_sample['identity'])

      [
        ->(window) { window.delete('before') },
        ->(window) { window['after']['identity'] = { 'sha256' => '0' * 64, 'bytes' => File.size(ld) } },
        ->(window) { window['selection']['driver_argv_sha256'] = '0' * 64 },
        ->(window) { window['driver_observation_sha256'] = '0' * 64 }
      ].each do |change|
        altered = Marshal.load(Marshal.dump(capture))
        change.call(altered.dig(linker::PROOF, 'ios-build-debug'))
        assert(linker.derive(altered, result)['gaps'] == [linker::GAP])
      end

      [
        ->(window) { window.delete('before') },
        ->(window) { window['after']['identity'] = { 'sha256' => '0' * 64, 'bytes' => File.size(clang) } },
        ->(window) { window['after']['stat_sha256'] = '0' * 64 },
        ->(window) { window['after']['observed_at_ns'] = window.fetch('start_ns') },
        ->(window) { window['selection']['driver'] = '{developer}/usr/bin/clang' },
        ->(window) { window['archive_link_receipt_sha256'] = '0' * 64 }
      ].each do |change|
        altered = Marshal.load(Marshal.dump(capture))
        change.call(altered.dig(proof::PROOF, 'ios-build-debug'))
        assert(proof.derive(altered, '2.5.0')['gaps'] == [proof::GAP])
      end
    end
  end

  Maintenance::AssessmentIosSdkStub::LIBRARIES.each do |library, (stub, resolved_stub)|
    test("iOS #{library} provenance binds the SDK dependency and resolved bytes to the app link") do
      proof = Maintenance::AssessmentIosSdkStub
      proof_key = proof.proof(library)
      gap = "#{proof_key}_bytes_unproven"
      driver = Maintenance::AssessmentIosAppLinkDriver
      linker = Maintenance::AssessmentIosAppLinker
      Dir.mktmpdir do |root|
        root = File.realpath(root)
        work = File.join(root, 'work')
        developer = File.join(root, 'Developer')
        real_sdk = File.join(developer, proof::SDK_ROOT, 'iPhoneSimulator.sdk')
        sdk = real_sdk.sub(/iPhoneSimulator\.sdk\z/, 'iPhoneSimulator27.3.sdk')
        file = File.join(real_sdk, resolved_stub)
        FileUtils.mkdir_p(File.dirname(file))
        File.symlink(File.basename(real_sdk), sdk)
        alias_path = File.join(sdk, stub)
        File.binwrite(file, "SDK stub\n")
        File.symlink(File.basename(file), alias_path)
        sample = proof.snapshots(developer, sdk)[library]
        identity = { 'sha256' => Maintenance.file_sha(file), 'bytes' => File.size(file) }
        assert(sample.fetch('identity') == identity && sample['resolved_path'].end_with?('/' + resolved_stub))

        sibling, (sibling_stub, _) = proof::LIBRARIES.find { |name, _| name != library }
        sibling_path = File.join(sdk, sibling_stub)
        archives = {}
        driver_windows = {}
        linker_windows = {}
        bindings = []
        windows = driver::COMMANDS.zip(%w[built reused]).each_with_index.to_h do |(command, mode), index|
          derived = File.join(work, proof::ARCHIVE::DERIVED.fetch(command))
          product = File.join(derived, driver::PRODUCT)
          dep = File.join(derived, proof::ARCHIVE::DEPENDENCY_INFO)
          FileUtils.mkdir_p(File.dirname(dep))
          bytes = "\0@(#)PROGRAM:ld fixture\0\x10#{alias_path}\0\x10#{sibling_path}\0\x40#{product}\0"
          File.binwrite(dep, bytes)
          start = 10 + 50 * index
          digest = Maintenance.file_sha(dep)
          archive = { 'state' => 'app_linked_archive_bytes_matched', 'linked_product_path' => '{work}' + product.delete_prefix(work),
            'linker_dependency_sha256' => digest, 'linked_at_ns' => start + 5 }
          archives[command] = archive
          driver_windows[command] = { 'start_ns' => start, 'end_ns' => start + 10 }
          linker_windows[command] = { 'log_sha256' => Digest::SHA256.hexdigest(command) }
          dependencies = proof.dependencies(work, command, developer, sdk, archive)
          input = dependencies.fetch(library)
          assert(dependencies.dig(sibling, 'path') == proof.token(developer, sibling_path))
          assert(input == { 'path' => sample['input_alias'], 'linker_dependency_sha256' => digest })
          File.binwrite(dep, bytes.sub(alias_path, File.join(root, 'different', File.basename(stub))))
          assert(proof.dependencies(work, command, developer, sdk, archive).empty?)
          updated = archive.merge('linker_dependency_sha256' => Maintenance.file_sha(dep))
          updated_dependencies = proof.dependencies(work, command, developer, sdk, updated)
          assert(updated_dependencies[library].nil? && updated_dependencies.dig(sibling, 'path') == proof.token(developer, sibling_path))
          File.binwrite(dep, bytes.sub("\x10#{alias_path}", "\x11#{alias_path}"))
          lookup_only = archive.merge('linker_dependency_sha256' => Maintenance.file_sha(dep))
          assert(proof.dependencies(work, command, developer, sdk, lookup_only)[library].nil?)
          bindings << { 'command' => command, 'archive_mode' => mode, 'linker_dependency_sha256' => digest,
            'selection' => { "#{library}_sysroot" => sample.fetch('sysroot') } }
          [command, { 'before' => sample.merge('observed_at_ns' => start - 1), 'after' => sample.merge('observed_at_ns' => start + 11),
            'dependency_input' => input, 'linker_observation_sha256' => Maintenance.digest(linker_windows.fetch(command)) }]
        end
        capture = { proof_key => windows, 'swift_export_archive_links' => archives, driver::PROOF => driver_windows, linker::PROOF => linker_windows }
        links = { 'state' => linker::MATCHED, 'kotlin' => '2.5.0', 'bindings' => bindings }
        result = proof.derive(capture, links, library)
        assert(result['state'] == "#{proof_key}_bytes_matched" && result.dig('stub', 'identity') == identity && result.fetch('bindings').size == 2)

        [
          ->(window) { window.delete('before') },
          ->(window) { window['after']['identity'] = identity.merge('sha256' => '0' * 64) },
          ->(window) { window['dependency_input']['path'] = "{developer}/another/#{File.basename(stub)}" },
          ->(window) { window['dependency_input']['linker_dependency_sha256'] = '0' * 64 },
          ->(window) { window['linker_observation_sha256'] = '0' * 64 }
        ].each do |change|
          altered = Marshal.load(Marshal.dump(capture))
          change.call(altered.dig(proof_key, 'ios-build-debug'))
          assert(proof.derive(altered, links, library)['gaps'] == [gap])
        end
        altered_links = Marshal.load(Marshal.dump(links))
        altered_links.fetch('bindings').last.fetch('selection').delete("#{library}_sysroot")
        assert(proof.derive(capture, altered_links, library)['gaps'] == [gap])

        File.unlink(alias_path)
        File.symlink(File.join(root, 'other.tbd'), alias_path)
        File.binwrite(File.join(root, 'other.tbd'), 'different')
        assert(proof.snapshots(developer, sdk)[library].nil?)
      end
    end

  end

  test('iOS app SDK inventory binds newly selected stubs without adding a library rule') do
    inventory = Maintenance::AssessmentIosSdkInventory
    stub = Maintenance::AssessmentIosSdkStub
    driver = Maintenance::AssessmentIosAppLinkDriver
    linker = Maintenance::AssessmentIosAppLinker
    Dir.mktmpdir do |raw|
      root = File.realpath(raw)
      developer = File.join(root, 'Developer')
      work = File.join(root, 'work')
      sdk = File.join(developer, stub::SDK_ROOT, 'iPhoneSimulator72.1.sdk')
      relative = 'System/Library/Frameworks/Future.framework/Future.tbd'
      file = File.join(sdk, relative)
      FileUtils.mkdir_p(File.dirname(file))
      File.binwrite(file, 'a newly selected framework stub')
      File.binwrite(File.join(sdk, 'referenced-only.tbd'), 'not selected')
      token = stub.token(developer, sdk)
      capture = { driver::PROOF => {}, linker::PROOF => {}, inventory::PROOF => {}, 'swift_export_archive_links' => {} }
      bindings = driver::COMMANDS.map do |command|
        snapshot = inventory.snapshot(developer, sdk)
        link_start = inventory::ARCHIVE.now_ns
        derived = File.join(work, inventory::ARCHIVE::DERIVED.fetch(command))
        path = File.join(derived, inventory::ARCHIVE::DEPENDENCY_INFO)
        product = File.join(derived, driver::PRODUCT)
        FileUtils.mkdir_p(File.dirname(path))
        rows = "\0@(#)PROGRAM:ld fixture\0\x10#{file}\0\x11#{sdk}/referenced-only.tbd\0\x40#{product}\0"
        File.binwrite(path, rows)
        linked_at = inventory::ARCHIVE.now_ns
        link_end = inventory::ARCHIVE.now_ns
        digest = Maintenance.file_sha(path)
        archive = { 'state' => 'app_linked_archive_bytes_matched', 'linked_product_path' => '{work}' + product.delete_prefix(work),
          'linker_dependency_sha256' => digest, 'linked_at_ns' => linked_at }
        observation = { 'selection' => { 'sdk_stub_sysroot' => token } }
        capture.fetch(driver::PROOF)[command] = { 'start_ns' => link_start, 'end_ns' => link_end }
        capture.fetch(linker::PROOF)[command] = observation
        capture.fetch('swift_export_archive_links')[command] = archive
        observed = inventory.observe(work, command, developer, sdk, snapshot, archive, observation)
        assert(observed['selected'] == [relative])
        assert(observed.dig('bindings', relative, 'before', 'identity', 'sha256') == Maintenance.file_sha(file))
        capture.fetch(inventory::PROOF)[command] = observed
        File.binwrite(file, 'changed after this link')
        changed = inventory.observe(work, command, developer, sdk, snapshot, archive, observation)
        assert(changed.dig('bindings', relative, 'before') != changed.dig('bindings', relative, 'after'))
        File.binwrite(file, 'a newly selected framework stub')
        { 'command' => command, 'linker_dependency_sha256' => digest, 'selection' => observation.fetch('selection') }
      end
      links = { 'state' => linker::MATCHED, 'kotlin' => '2.5.0', 'bindings' => bindings }
      assert(inventory.derive(capture, links).fetch('links').map { |link| link['selected_count'] } == [1, 1])
      observed = capture.fetch(inventory::PROOF).fetch('ios-build-debug')
      observed.fetch('bindings').fetch(relative)['before'] = nil
      assert(inventory.derive(capture, links)['gaps'] == [inventory::GAP])
      observed.fetch('bindings').delete(relative)
      assert(inventory.derive(capture, links)['reason'] == 'sdk_stub_selection_unbound')
    end
  end

  if $PROGRAM_NAME == __FILE__
    failures = 0
    @tests.each do |name, block|
      block.call; puts "PASS #{name}"
    rescue StandardError => error
      failures += 1; warn "FAIL #{name}: #{error.message}\n#{error.backtrace.first(2).join("\n")}"
    end
    puts "#{@tests.size} compiler-classpath contracts, #{failures} failures"
    exit(failures.zero? ? 0 : 1)
  end
end
