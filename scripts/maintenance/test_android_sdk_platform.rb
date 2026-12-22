# frozen_string_literal: true

require_relative 'lib/release_assessment'
require_relative 'lib/assessment_security'
require_relative 'test_build_inputs'

module AndroidSDKPlatformTest
  VERIFY = Maintenance::AssessmentAndroidSDKPlatform
  RUN = '1' * 32
  PATH = '.maintenance/release-assessments/' + ('2' * 32) + '/report.json'
  JAR = "selected android classes\0".b
  PROPERTIES = "Pkg.Revision=2\n"
  ZIP_JAR = 'android-17/android.jar'
  ZIP_PROPERTIES = 'android-17/source.properties'
  URL = VERIFY::REPOSITORY + 'platform-37.0_r02.zip'
  LIBRARIES = Maintenance::AssessmentCompilerLibraries
  OTHER_SDK = '{sdk}/platforms/android-36.0/android.jar'
  ENTRIES = [[ZIP_JAR, JAR], [ZIP_PROPERTIES, PROPERTIES]].freeze
  module_function

  def assert(condition, message)
    raise message unless condition
  end

  def zip(entries = ENTRIES)
    script = <<~PYTHON
      import base64, io, json, sys, zipfile
      out = io.BytesIO()
      with zipfile.ZipFile(out, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
          for name, body in json.load(sys.stdin):
              archive.writestr(name, base64.b64decode(body))
      sys.stdout.buffer.write(out.getvalue())
    PYTHON
    out, _err, status = Open3.capture3('/usr/bin/python3', '-I', '-c', script,
      stdin_data: JSON.generate(entries.map { |name, body| [name, [body].pack('m0')] }), binmode: true)
    assert(status.success?, 'fixture ZIP assembly failed')
    out
  end

  def catalog(body, checksum: Digest::SHA1.hexdigest(body), filename: 'platform-37.0_r02.zip')
    <<~XML
      <sdk:sdk-repository xmlns:sdk="http://schemas.android.com/sdk/android/repo/repository2/03">
        <remotePackage path="#{VERIFY::PACKAGE}">
          <revision><major>2</major></revision><channelRef ref="channel-0"/>
          <archives><archive><complete>
            <size>#{body.bytesize}</size><checksum type="sha1">#{checksum}</checksum><url>#{filename}</url>
          </complete></archive></archives>
        </remotePackage>
      </sdk:sdk-repository>
    XML
  end

  def fixture(root, candidate_jar: JAR, candidate_properties: PROPERTIES, candidate_role: 'classpath', candidate_status: 'passed', include_other_sdk: false, baseline_stability: nil)
    directory = File.dirname(File.join(root, PATH))
    refs = {}
    VERIFY::PHASES.each do |phase|
      jar, properties, role = phase == 'candidate' ? [candidate_jar, candidate_properties, candidate_role] : [JAR, PROPERTIES, 'classpath']
      prefix = "native/#{RUN}/steps/#{phase}-toolchain-mobile/"
      paths = [VERIFY::SELECTED_JAR]
      paths << OTHER_SDK if include_other_sdk
      identity = { 'kind' => 'file', 'sha256' => Digest::SHA256.hexdigest(jar), 'bytes' => jar.bytesize }
      refs_for_call = paths.map { |path| { 'role' => role, 'path' => path } }
      files = { 'compiler-classpaths.json' => { 'schema' => 1, 'settings_sha256' => 'a' * 64, 'traces_sha256' => 'b' * 64,
        'invocations' => [{ 'platform' => 'android', 'producer' => 'kotlin-compilation', 'input_gaps' => [], 'module' => 'android-app',
          'span_id' => phase == 'baseline' ? '1' * 16 : '2' * 16, 'library_inputs' => refs_for_call }],
        'inputs' => paths.to_h { |path| [path, { 'state' => 'fingerprinted', 'identity' => identity }] } },
        'sdk-inputs.json' => { "#{VERIFY::PLATFORM}/source.properties" => Digest::SHA256.hexdigest(properties) } }
      if phase == 'baseline' && baseline_stability
        files.fetch('compiler-classpaths.json')['android_sdk_command_stability'] = baseline_stability
      end
      FileUtils.mkdir_p(File.join(directory, prefix))
      files.each do |name, payload|
        path = File.join(directory, prefix + name)
        File.write(path, JSON.generate(payload))
        refs[prefix + name] = Maintenance.file_sha(path)
      end
    end
    packet = { 'schema' => 1, 'kind' => 'local_release_assessment', 'adoption_authorized' => false,
      'retirement_authorized' => false, 'pr_creation_authorized' => false, 'assessments' => [
        { 'assessment_started' => true, 'stages' => { 'qualification' => {
          'run_id' => RUN, 'state' => 'complete', 'baseline' => 'passed', 'candidate' => candidate_status },
          'evidence' => { 'run_id' => RUN, 'state' => 'complete', 'files' => refs } } }
      ] }
    packet['packet_sha256'] = Maintenance.digest(packet)
    File.write(File.join(root, PATH), JSON.generate(packet))
    refs
  end

  def verify(root, archive, xml: catalog(archive))
    requests = []
    result = VERIFY.verify(root, PATH, transport: lambda do |url|
      requests << url
      { VERIFY::CATALOG => xml, URL => archive }.fetch(url)
    end)
    assert(Dir.glob(File.join(root, '.maintenance', 'android-sdk-platform-*')).empty?, 'the temporary bodies survived')
    [result, requests]
  end

  def native_captures(root, refs)
    VERIFY::PHASES.to_h do |phase|
      prefix = "native/#{RUN}/steps/#{phase}-toolchain-mobile/"
      directory = File.join(root, File.dirname(PATH), prefix)
      evidence = %w[compiler-classpaths sdk-inputs].to_h do |name|
        filename = name + '.json'
        [name, { 'file' => filename, 'sha256' => refs.fetch(prefix + filename) }]
      end
      classpaths = JSON.parse(File.read(File.join(directory, 'compiler-classpaths.json')))
      yield phase, evidence, classpaths if block_given?
      [phase, VERIFY.native_capture(directory, evidence, classpaths)]
    end
  end

  def library_spec(classpaths)
    owners = { 'state' => 'collected', 'invocations' => classpaths.fetch('invocations'),
      'compiler_classpaths' => classpaths, 'effective_settings_sha256' => classpaths.fetch('settings_sha256'),
      'compiler_traces_sha256' => classpaths.fetch('traces_sha256'), 'delegated_graphs' => [{ 'data' => BuildInputsTest.delegated }] }
    LIBRARIES.requirements({ 'owner_inputs' => owners, 'archives' => [] })
  end

  def paired_security(root, body)
    advisory = Maintenance::AdvisoryReview::API + 'querybatch'
    inputs = VERIFY::PHASES.to_h do |phase|
      [phase, { 'queries' => [{ 'commit' => Digest::SHA1.hexdigest(phase) }], 'origins' => {},
        'archive_claims' => [{ 'component' => { 'group' => 'example', 'name' => phase, 'version' => '1.0' },
          'identity' => { 'sha256' => 'c' * 64, 'bytes' => 100 } }] }]
    end
    [
      { requests: 6, bytes: 32 * 1024 * 1024, xml: catalog(body), reason: nil },
      { requests: 3, bytes: 32 * 1024 * 1024, xml: catalog(body), reason: 'provider_request_budget' },
      { requests: 6, bytes: 8 * 1024 * 1024 + 4096,
        xml: catalog(body).sub("<size>#{body.bytesize}</size>", '<size>9437184</size>'), reason: 'provider_total_byte_budget' }
    ].each do |limits|
      calls = []
      http = Maintenance::AssessmentHTTP.new(root, max_requests: limits.fetch(:requests), max_total_bytes: limits.fetch(:bytes),
        transport: lambda do |url, payload = nil|
          calls << url
          next JSON.generate('results' => payload.fetch('queries').map { {} }) if url == advisory

          { VERIFY::CATALOG => limits.fetch(:xml), URL => body }.fetch(url) { 'c' * 64 }
        end)
      captures = native_captures(root, fixture(root, candidate_properties: 'other properties', include_other_sdk: true)) do |phase, _evidence, classpaths|
        inputs.fetch(phase)['library_requirements'] = library_spec(classpaths)
      end
      proof = nil
      receipts = Maintenance::AssessmentSecurity.collect_pair(http, inputs) do
        proof = VERIFY.collect_pair(http, captures)
      end
      assert(calls.first(3) == [advisory, advisory, VERIFY::CATALOG], 'SDK acquisition ran before the advisory pair')
      assert(receipts.values.all? { |receipt| receipt['advisory_state'] == 'complete' }, 'SDK refusal changed advisory coverage')
      assert(proof['reason'] == limits.fetch(:reason), 'SDK budget refusal lost its cause')
      libraries = receipts.transform_values { |receipt| receipt.fetch('compiler_library_ownership') }
      assert(libraries.values.all? { |row| row.dig('coverage', 'verified_inputs') == 0 &&
        row.dig('coverage', 'publication_leads') == 0 && row['gaps'].include?('unsupported_library_cache_layout') },
        'SDK evidence changed Maven coverage or discarded the unrelated SDK gap')
      assert(libraries['candidate'].dig('coverage', 'android_sdk_platform_publisher_matches') == 0 &&
        libraries['candidate']['gaps'].include?(VERIFY::PUBLISHER_GAP), 'candidate borrowed SDK publisher credit')
      assert(receipts.values.all? { |receipt| receipt['verified_compiler_library_queries'].empty? }, 'SDK publisher proof produced a Maven advisory query')
      if limits[:reason]
        assert(!calls.include?(URL) && proof.dig('provider_cost', 'requests') == 1, 'archive escaped shared budget')
        assert(proof['provider_failures'].size == 1 && proof['state'] == 'incomplete', 'budget failure lost its provider receipt')
        assert(libraries['baseline'].dig('coverage', 'android_sdk_platform_publisher_matches') == 0, 'missing archive earned SDK publisher credit')
      else
        assert(calls[3] == URL && calls.drop(4).size == 2, 'archive was not shared or ran after routine checksums')
        bound = libraries['baseline']['bindings'].find { |row| row['path'] == VERIFY::SELECTED_JAR }
        assert(bound['state'] == VERIFY::BOUND_INPUT && bound.dig('publisher_reference', 'archive_url') == URL &&
          bound.dig('publisher_reference', 'archive_sha256') == Digest::SHA256.hexdigest(body) &&
          bound.dig('publisher_reference', 'proof_sha256') == Maintenance.digest(proof), 'missing exact scoped SDK binding')
        assert(libraries['baseline']['gaps'].include?(VERIFY::TIMING_GAP) && !libraries['baseline']['gaps'].include?(VERIFY::PUBLISHER_GAP),
          'baseline SDK binding lost its evidence scope')
        assert(proof.dig('phases', 'baseline', 'state') == 'matched' &&
          proof.dig('phases', 'candidate', 'mismatches') == ['source.properties'], 'shared archive mismatch was not attributed')
        bytes = limits.fetch(:xml).bytesize + body.bytesize
        assert(proof['provider_cost'] == { 'requests' => 2, 'charged_bytes' => bytes, 'response_bytes' => bytes }, 'SDK cost included unrelated requests')
        assert(proof['provider_evidence'].all? { |receipt| File.file?(File.join(root, receipt.fetch('sha256') + '.body')) },
          'shared provider body unavailable to packet verification')
        reused = VERIFY.collect_pair(http, captures)
        assert(reused['provider_evidence'] == proof['provider_evidence'] && reused['provider_cost'].values.all?(&:zero?), 'cache reuse lost evidence or double charged')
      end
    end

    refs = fixture(root)
    bad = native_captures(root, refs) do |phase, _evidence, classpaths|
      classpaths['timing'] = 'different trace' if phase == 'candidate'
    end
    http = Maintenance::AssessmentHTTP.new(root, transport: ->(_url) { raise 'unexpected SDK acquisition' })
    proof = VERIFY.collect_pair(http, bad)
    assert(proof.dig('phases', 'baseline', 'state') == 'captured' &&
      proof.dig('phases', 'candidate', 'reason') == 'sdk_platform_classpath_binding_mismatch' &&
      http.requests.zero?, 'mismatched graph capture reached the provider')
    altered = native_captures(root, refs) do |phase, evidence, _classpaths|
      evidence.fetch('sdk-inputs')['sha256'] = '0' * 64 if phase == 'baseline'
    end
    assert(altered.dig('baseline', 'reason') == 'sdk_platform_capture_digest_mismatch', 'changed SDK digest was accepted')
  end

  def command_windows(root)
    sdk = File.join(root, 'sdk')
    path = File.join(sdk, VERIFY::PLATFORM, 'android.jar')
    FileUtils.mkdir_p(File.dirname(path))
    assert(!VERIFY.command_sample(sdk), 'missing SDK JAR was sampled')
    File.binwrite(path, JAR)
    sample = VERIFY.command_sample(sdk)
    assert(sample == VERIFY.command_sample(sdk), 'stable JAR identity changed between samples')
    File.binwrite(path + '.new', JAR)
    File.rename(path + '.new', path)
    replacement = VERIFY.command_sample(sdk)
    assert(replacement['identity'] == sample['identity'] && replacement['stat_sha256'] != sample['stat_sha256'],
      'same-content replacement was invisible to the endpoint sample')
    File.rename(path, path + '.new')
    File.symlink(path + '.new', path)
    assert(!VERIFY.command_sample(sdk), 'symlinked SDK JAR was sampled')
    File.unlink(path)
    File.rename(path + '.new', path)

    span = BuildInputsTest.span('android-app', 'android').merge('spanId' => '1' * 16, 'traceId' => '3' * 32,
      'startTimeUnixNano' => '150', 'endTimeUnixNano' => '175')
    args = span.fetch('attributes').find { |attribute| attribute['key'] == 'compiler-args' }
    args.dig('value', 'arrayValue', 'values').concat(%w[-classpath].push(VERIFY::SELECTED_JAR).map { |arg| { 'stringValue' => arg } })
    traces = [{ 'source' => 'build/logs/telemetry/kotlin_cli_traces.jsonl', 'raw_sha256' => 'c' * 64,
      'payloads' => [{ 'resourceSpans' => [{ 'scopeSpans' => [{ 'spans' => [span] }] }] }] }]
    capture = Maintenance::AssessmentClasspaths.capture(traces, { 'android-app' => { 'settings@android' => {} } },
      { '{sdk}' => sdk }, compiler_version: '2.4.10')
    windows = { 'android-test' => { 'before' => replacement, 'after' => replacement, 'start_ns' => 100, 'end_ns' => 200 },
      'android-build-debug' => { 'before' => replacement, 'after' => replacement, 'start_ns' => 300, 'end_ns' => 400 } }
    binding = ->(compiled, raw, bounds) { VERIFY.command_stability(compiled, raw, bounds, compiler_version: '2.4.10') }
    stable = binding.call(capture, traces, windows)
    assert(stable['state'] == VERIFY::WINDOW_OBSERVED &&
      stable.dig('windows', 'android-test', 'selected_spans') == ['1' * 16] &&
      stable.dig('windows', 'android-build-debug', 'selected_spans') == [], 'did not bind the exact window to the selected span')

    assert(binding.call(capture, traces, nil)['state'] == 'unproven', 'missing windows were accepted')
    changed = windows.merge('android-test' => windows.fetch('android-test').merge('after' => sample))
    assert(binding.call(capture, traces, changed)['state'] == 'unproven', 'changed endpoint was accepted')
    overlap = windows.merge('android-test' => windows.fetch('android-test').merge('end_ns' => 325))
    assert(binding.call(capture, traces, overlap)['state'] == 'unproven', 'overlapping command windows were accepted')
    outside = windows.merge('android-test' => windows.fetch('android-test').merge('end_ns' => 160))
    assert(binding.call(capture, traces, outside)['reason'] == 'sdk_platform_window_span_not_enclosed', 'span outside the window was accepted')
    duplicate = traces + traces
    duplicate_capture = capture.merge('traces_sha256' => Maintenance.digest(duplicate))
    assert(binding.call(duplicate_capture, duplicate, windows)['reason'] == 'sdk_platform_window_span_binding_unavailable', 'duplicate span was accepted')
    assert(binding.call(capture, duplicate, windows)['state'] == 'unproven', 'changed trace was accepted')
    stable
  end

  def compiler_read_controls(root)
    sdk = File.join(root, 'sdk-concurrent')
    path = File.join(sdk, VERIFY::PLATFORM, 'android.jar')
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, JAR)
    spans = %w[1 2].map do |id|
      span = BuildInputsTest.span('android-app', 'android').merge('spanId' => id * 16, 'traceId' => '3' * 32,
        'startTimeUnixNano' => '150', 'endTimeUnixNano' => '175')
      span.fetch('attributes').find { |a| a['key'] == 'compiler-version' }['value'] = { 'stringValue' => '2.5.0' }
      args = span.fetch('attributes').find { |attribute| attribute['key'] == 'compiler-args' }
      compiler_module = id == '1' ? 'android-app' : 'android-app_test'
      args.dig('value', 'arrayValue', 'values').concat(['-classpath', VERIFY::SELECTED_JAR, "-module-name=#{compiler_module}"].map { |arg| { 'stringValue' => arg } })
      span
    end
    traces = [{ 'source' => 'build/logs/amper_2026-12-18_09-00-00_59-58_test/telemetry/kotlin_cli_traces.jsonl', 'raw_sha256' => 'c' * 64,
      'payloads' => [{ 'resourceSpans' => [{ 'scopeSpans' => [{ 'spans' => spans }] }] }] }]
    capture = Maintenance::AssessmentClasspaths.capture(traces, { 'android-app' => { 'settings@android' => {} } },
      { '{sdk}' => sdk }, compiler_version: '2.5.0')
    identity = capture.dig('inputs', VERIFY::SELECTED_JAR, 'identity')
    event = identity.slice('sha256', 'bytes').merge('pid' => 59, 'sequence' => 0,
      'compiler_module' => 'android-app', 'type' => 'index', 'time_ns' => 160)
    events = [event, event.merge('compiler_module' => 'android-app_test', 'sequence' => 1, 'time_ns' => 161),
      event.merge('type' => 'entry', 'sequence' => 2, 'time_ns' => 162)]
    capture['android_sdk_jar_reads'] = {
      'android-test' => { 'start_ns' => 100, 'end_ns' => 200, 'events' => events },
      'android-build-debug' => { 'start_ns' => 300, 'end_ns' => 400, 'events' => [] }
    }
    proof = VERIFY.compiler_reads(capture, traces, identity)
    assert(proof['state'] == 'compiler_archive_bytes_matched' && proof['selected_spans'] == 2 &&
      proof['matched_spans'].map { |span| span.values_at('span_id', 'index_reads', 'entry_reads') } == [['1' * 16, 1, 1], ['2' * 16, 1, 0]],
      'overlapping compiler spans lost exact receipt attribution')

    [
      { 'pid' => 60 }, { 'compiler_module' => 'different-module' },
      { 'time_ns' => 176 }, { 'bytes' => identity.fetch('bytes') + 1 }, { 'sha256' => 'f' * 64 }
    ].each do |change|
      altered = Marshal.load(Marshal.dump(capture))
      altered.dig('android_sdk_jar_reads', 'android-test', 'events').last.merge!(change)
      assert(!VERIFY.compiler_reads(altered, traces, identity), 'mismatched SDK receipt earned credit')
    end
    events[1] = events[1].merge('type' => 'cached', 'origin_sequence' => 0)
    cached = VERIFY.compiler_reads(capture, traces, identity)
    assert(cached['state'] == 'compiler_archive_bytes_matched' && cached.fetch('matched_spans').last['cached_indexes'] == 1,
      'an exact earlier SDK index did not bind the cached root')
    events[1]['origin_sequence'] = 2
    assert(!VERIFY.compiler_reads(capture, traces, identity), 'a later or unrelated read backed a cached SDK root')

    events.pop
    events.pop
    partial = VERIFY.compiler_reads(capture, traces, identity)
    assert(partial['state'] == 'incomplete' && partial['unmatched_span_ids'] == ['2' * 16], 'one SDK read masked a missing overlapping read')
  end

  def compiler_jrt_samples(root)
    verify = Maintenance::AssessmentJvmSystemImage
    java = File.realpath(root)
    home = Digest::SHA256.hexdigest(java)
    ids = { 'sha256' => '5' * 64, 'bytes' => 80, 'kind' => 'file', 'stat_sha256' => '6' * 64 }
    image = { 'home_sha256' => home, 'files' => verify::FILES.to_h { |name| [name, ids.dup] } }
    member = '/modules/java.base/java/lang/Object.class'
    reference = { 'sha256' => '7' * 64, 'bytes' => 100 }
    spans = verify::ANDROID_MODULES.each_with_index.map do |mod, index|
      id = format('%016x', index + 1)
      span = BuildInputsTest.span(mod.delete_suffix('_test'), 'android').merge('spanId' => id, 'traceId' => '3' * 32,
        'startTimeUnixNano' => '150', 'endTimeUnixNano' => '175')
      args = span.fetch('attributes').find { |a| a['key'] == 'compiler-args' }
      args.dig('value', 'arrayValue', 'values').concat(["-jdk-home=#{java}", "-module-name=#{mod}"].map { |arg| { 'stringValue' => arg } })
      span
    end
    traces = [{ 'source' => 'build/logs/amper_2026-12-18_09-00-00_59-58_test/telemetry/kotlin_cli_traces.jsonl', 'raw_sha256' => 'c' * 64,
      'payloads' => [{ 'resourceSpans' => [{ 'scopeSpans' => [{ 'spans' => spans }] }] }] }]
    settings = verify::ANDROID_MODULES.map { |mod| mod.delete_suffix('_test') }.uniq.to_h { |mod| [mod, { 'settings@android' => {} }] }
    capture = Maintenance::AssessmentClasspaths.capture(traces, settings, {}, compiler_version: '2.4.10')
    { verify::PROOF => verify::MODULES, verify::SHARED_PROOF => verify::SHARED_MODULES }.each do |proof, modules|
      events = modules.map do |mod|
        reference.merge('pid' => 59, 'time_ns' => 160, 'compiler_module' => mod, 'home_sha256' => home, 'member' => member)
      end
      capture[proof] = { 'reference_image' => image, 'references' => { member => reference }, 'windows' => {
        'android-test' => { 'start_ns' => 100, 'end_ns' => 200, 'before' => image, 'after' => image, 'events' => events },
        'android-build-debug' => { 'start_ns' => 300, 'end_ns' => 400, 'before' => image, 'after' => image, 'events' => [] }
      } }
      matched = verify.derive(capture, traces, '2.4.10', proof: proof)
      assert(matched['state'] == verify::MATCHED && matched.fetch('bindings').map { |row| row['compiler_module'] } == modules.sort,
        'JRT bytes lost a main or test compiler span')
    end

    Dir.mktmpdir('shared-jrt-', root) do |events_dir|
      verify::ANDROID_MODULES.each_with_index do |mod, sequence|
        line = [160, mod, home, member, reference.fetch('sha256'), reference.fetch('bytes')].join("\t") + "\n"
        File.binwrite(File.join(events_dir, "compiler-59-#{sequence}.tsv"), line)
      end
      assert(verify.events(events_dir, limit: 11).size == 11, 'JRT records from a shared compiler process were lost')
      FileUtils.cp(File.join(events_dir, 'compiler-59-0.tsv'), File.join(events_dir, 'compiler-59-11.tsv'))
      assert(!verify.events(events_dir, limit: 11), 'overflowing JRT records earned credit')
    end

    [->(events) { events.pop }, ->(events) { events[-1] = events.first }, ->(events) { events.last['sha256'] = 'f' * 64 }].each do |change|
      altered = Marshal.load(Marshal.dump(capture))
      change.call(altered.dig(verify::SHARED_PROOF, 'windows', 'android-test', 'events'))
      assert(verify.derive(altered, traces, '2.4.10', proof: verify::SHARED_PROOF)['gaps'] == [verify::SHARED_GAP],
        'missing, repeated, or changed shared JRT reads earned credit')
      assert(verify.derive(altered, traces, '2.4.10')['state'] == verify::MATCHED, 'shared proof invalidated the app read')
    end

    [
      { 'pid' => 60 }, { 'time_ns' => 176 }, { 'home_sha256' => 'a' * 64 },
      { 'compiler_module' => 'android-app' }, { 'sha256' => 'b' * 64 }, { 'member' => '/modules/java.base/../Object.class' }
    ].each do |change|
      altered = Marshal.load(Marshal.dump(capture))
      altered.dig(verify::PROOF, 'windows', 'android-test', 'events').last.merge!(change)
      assert(verify.derive(altered, traces, '2.4.10')['gaps'] == [verify::GAP], 'mismatched JRT sample earned credit')
    end
    altered = Marshal.load(Marshal.dump(capture))
    altered.dig(verify::PROOF, 'windows', 'android-test')['after'] = image.merge('files' => {})
    assert(verify.derive(altered, traces, '2.4.10')['state'] == 'incomplete', 'changed JDK image earned credit')
    assert(verify.derive(capture, traces + traces, '2.4.10')['state'] == 'incomplete', 'unbound spans earned credit')
  end

  def compiler_binding_refusals(root, body, baseline_stability)

    specs = {}
    captures = native_captures(root, fixture(root, baseline_stability: baseline_stability)) do |phase, _evidence, classpaths|
      specs[phase] = library_spec(classpaths)
    end
    client = Maintenance::AssessmentHTTP.new(root, transport: ->(url) { { VERIFY::CATALOG => catalog(body), URL => body }.fetch(url) })
    proof = VERIFY.collect_pair(client, captures)
    unbound = LIBRARIES.bind(specs.fetch('baseline'), [])
    assert(unbound['gaps'].include?(VERIFY::PUBLISHER_GAP) && !unbound['gaps'].include?('unsupported_library_cache_layout'),
      'exact selected SDK input was classified as a Maven cache failure')
    bound = LIBRARIES.with_android_sdk_proof(unbound, proof, phase: 'baseline')
    assert(bound.dig('coverage', 'android_sdk_platform_publisher_matches') == 1 &&
      bound.dig('coverage', 'android_sdk_platform_window_spans') == 1 && bound['gaps'].include?(VERIFY::TIMING_GAP),
      'command window coverage lost the SDK match or claimed exact reads')
    read = Marshal.load(Marshal.dump(unbound))
    input = read.fetch('bindings').first
    input['compiler_reads'] = { 'state' => 'compiler_archive_bytes_matched', 'identity' => input['identity'],
      'selected_spans' => 1, 'matched_spans' => [{ 'span_id' => '1' * 16 }], 'unmatched_span_ids' => [] }
    complete = LIBRARIES.with_android_sdk_proof(read, proof, phase: 'baseline')
    assert(complete.dig('coverage', 'android_sdk_platform_compiler_read_spans') == 1 &&
      !complete['gaps'].include?(VERIFY::TIMING_GAP), 'exact observed SDK bytes did not discharge their timing gap')
    input['compiler_reads']['matched_spans'].first['span_id'] = '2' * 16
    assert(LIBRARIES.with_android_sdk_proof(read, proof, phase: 'baseline')['gaps'].include?(VERIFY::TIMING_GAP),
      'same SDK read count from unrelated spans discharged the timing gap')
    candidate = LIBRARIES.with_android_sdk_proof(LIBRARIES.bind(specs.fetch('candidate'), []), proof, phase: 'candidate')
    assert(candidate.dig('coverage', 'android_sdk_platform_publisher_matches') == 1 &&
      candidate.dig('coverage', 'android_sdk_platform_window_spans') == 0,
      'older packet lost its separate publisher match or gained window coverage')
    controls = [
      ->(data) { data['selected_path'] = OTHER_SDK },
      ->(data) { data['package'] = 'platforms;android-36.0' },
      ->(data) { data['phases']['baseline'] = data['phases']['candidate'] },
      ->(data) { data['phases']['baseline']['classpath_sha256'] = 'f' * 64 },
      ->(data) { data['phases']['baseline']['jar']['sha256'] = 'f' * 64 },
      ->(data) { data['archive_members']['android.jar']['bytes'] += 1 },
      ->(data) { data['provider_evidence'].reject! { |receipt| receipt['url'] == URL } }
    ]
    controls.each do |alter|
      changed = Marshal.load(Marshal.dump(proof))
      alter.call(changed)
      assert(LIBRARIES.with_android_sdk_proof(unbound, changed, phase: 'baseline') == unbound, 'mismatched SDK proof earned credit')
    end
    assert(LIBRARIES.with_android_sdk_proof(unbound, nil, phase: 'baseline') == unbound, 'missing SDK proof earned credit')
  end

  def run
    body = zip
    Dir.mktmpdir do |directory|
      root = File.realpath(directory)
      paired_security(root, body)
      compiler_read_controls(root)
      compiler_jrt_samples(root)
      compiler_binding_refusals(root, body, command_windows(root))
      refs = fixture(root)
      result, requests = verify(root, body)
      assert(result['state'] == VERIFY::MATCHED && requests == [VERIFY::CATALOG, URL], 'bounded publisher match failed')
      assert(result['provider_evidence'].size == 2 && result['provider_evidence'].last['sha256'] == Digest::SHA256.hexdigest(body), 'missing archive receipt')
      assert(result['phases'].values.all? { |phase| phase['state'] == 'matched' && phase['capture_sha256'].size == 2 }, 'missing phase bindings')
      assert(%w[adoption_authorized retirement_authorized pr_creation_authorized].none? { |key| result[key] }, 'verification granted authority')

      fixture(root, candidate_jar: 'different android classes', candidate_properties: 'Pkg.Revision=1')
      result, _requests = verify(root, body)
      assert(result['state'] == 'incomplete' && result.dig('phases', 'baseline', 'state') == 'matched' &&
        result.dig('phases', 'candidate', 'mismatches') == %w[android.jar source.properties], 'mismatch lost phase or member attribution')

      fixture(root, candidate_role: 'friend')
      result, requests = verify(root, body)
      assert(result['reason'] == 'sdk_platform_missing_selected_jar_or_package_fingerprint' && requests.empty?, 'non-classpath bytes were accepted')
      fixture(root, candidate_status: 'failed')
      result, requests = verify(root, body)
      assert(result['reason'] == 'sdk_platform_incomplete_paired_qualification' && requests.empty?, 'failed phase was accepted')

      fixture(root)
      File.write(File.join(root, File.dirname(PATH), refs.keys.last), '{}')
      result, requests = verify(root, body)
      assert(result['state'] == 'incomplete' && requests.empty?, 'capture tampering reached a provider')

      fixture(root)
      result, requests = verify(root, body, xml: catalog(body, checksum: '0' * 40))
      assert(result['reason'] == 'sdk_platform_archive_catalog_integrity_mismatch' && requests.size == 2, 'catalog checksum mismatch accepted')
      result, requests = verify(root, body, xml: catalog(body, filename: '../platform-37.0_r02.zip'))
      assert(result['reason'] == 'sdk_platform_invalid_archive_record' && requests == [VERIFY::CATALOG], 'untrusted archive URL followed')
      [catalog(body).sub('<major>2</major>', '<major>2</major><major>3</major>'), '<!DOCTYPE xml>' + catalog(body)].each do |xml|
        result, requests = verify(root, body, xml: xml)
        assert(result['state'] == 'incomplete' && requests == [VERIFY::CATALOG], 'malformed catalog reached archive acquisition')
      end

      [
        [zip(ENTRIES + [[ZIP_JAR, JAR]]), 'sdk_platform_archive_unsafe_or_duplicate_entry'],
        [zip(ENTRIES + [['android-18/android.jar', JAR]]), 'sdk_platform_archive_jar_missing_or_ambiguous'],
        [zip(ENTRIES + [['android-17/../other', 'unsafe']]), 'sdk_platform_archive_unsafe_or_duplicate_entry'],
        [zip(ENTRIES.first(1)), 'sdk_platform_archive_member_missing'],
        [zip([[ZIP_JAR, JAR], [ZIP_PROPERTIES, 'x' * (VERIFY::PROPERTIES_LIMIT + 1)]]), 'sdk_platform_archive_member_limit']
      ].each do |archive, reason|
        result, _requests = verify(root, archive)
        assert(result['state'] == 'incomplete' && result['reason'] == reason, "invalid archive accepted: #{reason}")
      end

      result = VERIFY.verify(root, PATH, transport: ->(_url) { raise Maintenance::Failure, 'provider_http_503' })
      assert(result['reason'] == 'provider_http_503' && result['provider_failures'].size == 1, 'provider failure lost attribution')
      http = Maintenance::AssessmentHTTP.new(root, transport: ->(_url) { body })
      large_limit = Maintenance::AssessmentHTTP::MAX_BYTES + 1
      [URL + '?redirect', URL.sub('37.0', '36.0'), URL.sub('dl.google.com', 'kotlinlang.org')].each do |url|
        begin
          http.get(url, max_bytes: large_limit, json: false)
        rescue Maintenance::Failure => error
          assert(error.message == 'invalid_provider_response_limit', 'unexpected route refusal')
        end
      end
      assert(http.requests.zero?, 'wide provider limit escaped the exact archive route')
      assert(http.get(URL, max_bytes: large_limit, json: false) == body && http.requests == 1, 'archive transport cap override failed')
    end
    puts 'Android SDK platform provenance contracts passed'
  end
end

AndroidSDKPlatformTest.run if $PROGRAM_NAME == __FILE__
