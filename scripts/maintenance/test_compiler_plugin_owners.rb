# frozen_string_literal: true

require_relative 'lib/assessment_compiler_plugins'
require_relative 'lib/assessment_security'
require_relative 'lib/release_assessment'
require_relative 'test_assessment_ownership'

module CompilerPluginOwnersTest
  @tests = []
  BODY = "selected plugin bytes\0\xff".b.freeze
  ROOT = { 'group' => 'example', 'name' => 'plugin', 'version' => '1.0' }.freeze
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value, message = 'assertion failed'); raise message unless value; end
  def self.owners
    data = AssessmentOwnershipTest.provenance['owner_inputs']
    data['invocations'] = [data['invocations'].first]
    data['selected_plugin_artifacts'] = { '{cache}/selected.jar' => { 'sha256' => Digest::SHA256.hexdigest(BODY), 'bytes' => BODY.bytesize } }
    data['toolchain_version'] = '0.14.1'
    settings = { 'kotlin' => { 'version' => '2.4.10', 'compilerPlugins' => [{ 'dependency' => { 'groupId' => 'example', 'artifactId' => 'plugin', 'version' => '1.0' } }] }, 'compose' => { 'enabled' => false } }
    data['effective_settings'] = { 'shared-core' => { 'settings@android' => settings } }
    reseal(data)
  end
  def self.reseal(data)
    data['effective_settings_sha256'] = Maintenance.digest(data['effective_settings']); data
  end
  def self.authority
    body = <<~KOTLIN
      private const val KOTLIN_GROUP_ID = "example.kotlin"
      data class ComposeCompilerPluginConfig(val kotlinVersion: KotlinVersion) : CompilerPluginConfig {
          override val mavenCoordinates = CompilerPluginConfig.MavenCoordinates(
              groupId = KOTLIN_GROUP_ID,
              artifactId = "compose-plugin",
              version = kotlinVersion.notation,
          )
      }
    KOTLIN
    { 'state' => 'collected', 'toolchain_version' => '0.14.1', 'commit' => 'a' * 40,
      'url' => Maintenance::AssessmentCompilerPlugins::API + '/contents/' + Maintenance::AssessmentCompilerPlugins::SOURCE + '?ref=' + 'a' * 40,
      'body' => body, 'sha256' => Digest::SHA256.hexdigest(body), 'blob' => Digest::SHA1.hexdigest("blob #{body.bytesize}\0" + body) }
  end
  def self.requirements(data = owners, **options)
    Maintenance::AssessmentCompilerPlugins.requirements(data, **options)
  end
  def self.with_limit(name, value)
    mod = Maintenance::AssessmentCompilerPlugins; original = mod.const_get(name)
    mod.send(:remove_const, name); mod.const_set(name, value)
    yield
  ensure
    mod.send(:remove_const, name); mod.const_set(name, original)
  end
  def self.collect(specs, max_requests: 128, transport: nil)
    Dir.mktmpdir do |root|
      http = Maintenance::AssessmentHTTP.new(root, max_requests: max_requests, transport: transport || ->(_url) { BODY })
      result = Maintenance::AssessmentCompilerPlugins.collect_pair(http, specs)
      yield result, http if block_given?
      result
    end
  end

  test('effective roots remain leads until independently published bytes match scoped selected inputs') do
    spec = requirements
    assert(spec['state'] == 'collected' && spec['roots'] == [ROOT])
    collect({ 'baseline' => spec, 'candidate' => spec }) do |result, http|
      assert(http.requests == 1)
      result.each_value do |row|
        assert(row['state'] == 'complete' && row['selected_plugins'] == 1 && row['verified_plugins'] == 1)
        assert(row['bindings'][0]['invocations'][0]['arguments_sha256'] == spec['invocations'][0]['arguments_sha256'])
        assert(!row['selected_classpath_proven'] && !row['adoption_authorized'] && !row['retirement_authorized'])
      end
    end
  end

  test('official Compose mapping requires exact source body blob version and immutable commit identity') do
    data = owners; fragment = data['effective_settings']['shared-core']['settings@android']
    fragment['compose']['enabled'] = true; fragment['kotlin']['compilerPlugins'] = []; reseal(data)
    spec = requirements(data, authority: authority)
    assert(spec['state'] == 'collected' && spec['roots'] == [{ 'group' => 'example.kotlin', 'name' => 'compose-plugin', 'version' => '2.4.10' }])
    bad = authority.merge('blob' => 'b' * 40)
    assert(requirements(data, authority: bad)['gaps'].include?('compiler_plugin_mapping_identity_mismatch'))
    bad = authority.merge('toolchain_version' => '0.13.0')
    assert(requirements(data, authority: bad)['gaps'].include?('compiler_plugin_mapping_unavailable'))
  end

  test('mapping acquisition verifies GitHub file identity and unknown source syntax stays incomplete') do
    Dir.mktmpdir do |root|
      source = authority
      transport = lambda do |url|
        url.include?('/commits/') ? JSON.generate('sha' => 'a' * 40) : JSON.generate('type' => 'file', 'path' => Maintenance::AssessmentCompilerPlugins::SOURCE,
          'encoding' => 'base64', 'size' => source['body'].bytesize, 'sha' => source['blob'], 'content' => Base64.strict_encode64(source['body']))
      end
      http = Maintenance::AssessmentHTTP.new(root, transport: transport)
      assert(Maintenance::AssessmentCompilerPlugins.authority(http, '0.14.1')['state'] == 'collected')
      assert(http.requests == 2)
      source['body'] = source['body'].sub('kotlinVersion.notation', 'unknownVersion()')
      source['blob'] = Digest::SHA1.hexdigest("blob #{source['body'].bytesize}\0" + source['body'])
      other = Maintenance::AssessmentHTTP.new(root, transport: transport)
      assert(Maintenance::AssessmentCompilerPlugins.authority(other, '0.14.1')['gaps'] == ['unsupported_compose_plugin_mapping'])
      assert(Maintenance::AssessmentCompilerPlugins.authority(http, '../main')['state'] == 'incomplete')
    end
  end

  test('missing Compose authority preserves explicit leads and incomplete coverage') do
    data = owners; data['effective_settings']['shared-core']['settings@android']['compose']['enabled'] = true; reseal(data)
    spec = requirements(data)
    assert(spec['state'] == 'incomplete' && spec['roots'] == [ROOT] && spec['gaps'].include?('compiler_plugin_mapping_unavailable'))
  end

  test('conflicting applicable fragments and settings byte identity drift cannot choose an owner') do
    data = owners; data['effective_settings_sha256'] = 'f' * 64
    assert(requirements(data)['gaps'] == ['compiler_plugin_settings_identity_mismatch'])
    data = owners; other = Marshal.load(Marshal.dump(data['effective_settings']['shared-core']['settings@android']))
    other['kotlin']['compilerPlugins'][0]['dependency']['version'] = '2.0'
    data['effective_settings']['shared-core']['settings@android+iosArm64'] = other; reseal(data)
    assert(requirements(data)['gaps'] == ['conflicting_effective_plugin_roots'])
  end

  test('unsupported plugin scopes classifiers builtins and stale compiler settings remain incomplete') do
    [->(d) { d['effective_settings']['shared-core'] = { 'settings@jvm' => d['effective_settings']['shared-core']['settings@android'] } },
     ->(d) { d['effective_settings']['shared-core']['settings@android']['kotlin']['compilerPlugins'][0]['dependency']['classifier'] = 'native' },
     ->(d) { d['effective_settings']['shared-core']['settings@android']['kotlin']['serialization'] = { 'enabled' => true } },
     ->(d) { d['effective_settings']['shared-core']['settings@android']['kotlin']['version'] = 'stale' }].each do |mutate|
      data = owners; mutate.call(data); reseal(data); assert(requirements(data)['state'] == 'incomplete')
    end
    data = owners; data['invocations'] << data['invocations'][0].merge('module' => 'plugin-free-jvm-tool', 'plugins' => [])
    assert(requirements(data)['state'] == 'collected')
  end

  test('equal artifact bytes under distinct components remain ambiguous') do
    data = owners; dep = Marshal.load(Marshal.dump(data['effective_settings']['shared-core']['settings@android']['kotlin']['compilerPlugins'][0]))
    dep['dependency']['artifactId'] = 'alias'; data['effective_settings']['shared-core']['settings@android']['kotlin']['compilerPlugins'] << dep; reseal(data)
    result = collect({ 'baseline' => requirements(data) })['baseline']
    assert(result['state'] == 'incomplete' && result['verified_plugins'] == 0 && result['gaps'].include?('selected_plugin_owner_ambiguous'))
  end

  test('changed reference bytes retain selected inputs as unassigned and missing configured roots') do
    result = collect({ 'baseline' => requirements }, transport: ->(_url) { BODY + 'changed' })['baseline']
    assert(result['verified_plugins'] == 0 && result['bindings'][0]['identity']['sha256'] == Digest::SHA256.hexdigest(BODY))
    assert(result['gaps'].include?('selected_plugin_owner_unassigned') && result['gaps'].include?('configured_plugin_reference_not_selected'))
  end

  test('reference identity never transfers across phases with different selected bytes') do
    before = requirements; after = Marshal.load(Marshal.dump(before))
    after['selected_plugin_artifacts']['{cache}/selected.jar'] = { 'sha256' => 'e' * 64, 'bytes' => BODY.bytesize }
    collect({ 'baseline' => before, 'candidate' => after }) do |result, http|
      assert(http.requests == 1 && result['baseline']['verified_plugins'] == 1 && result['candidate']['verified_plugins'] == 0)
    end
  end

  test('provider body count aggregate bytes and request limits remain incomplete without fallback') do
    result = collect({ 'baseline' => requirements }, max_requests: 0)['baseline']
    assert(result['gaps'].include?('provider_request_budget'))
    with_limit(:MAX_REFERENCE_BYTES, Maintenance::AssessmentCompilerPlugins::MAX_ARTIFACT - 1) do
      collect({ 'baseline' => requirements }) { |rows, http| assert(http.requests == 0 && rows['baseline']['gaps'].include?('compiler_plugin_reference_byte_budget')) }
    end
    with_limit(:MAX_ARTIFACT, 1) do
      assert(collect({ 'baseline' => requirements })['baseline']['gaps'].include?('compiler_plugin_artifact_size_limit'))
    end
  end

  test('both advisory phases and shared finding records precede plugin bytes and optional checksums') do
    Dir.mktmpdir do |root|
      events = []
      transport = lambda do |url, payload = nil|
        events << url
        if url.end_with?('querybatch')
          JSON.generate('results' => payload['queries'].map { { 'vulns' => [{ 'id' => 'GHSA-aaaa-bbbb-cccc' }] } })
        elsif url.include?('/vulns/')
          JSON.generate('id' => 'GHSA-aaaa-bbbb-cccc', 'modified' => Time.now.utc.iso8601, 'affected' => [{}], 'database_specific' => { 'severity' => 'HIGH' })
        elsif url.end_with?('.sha256') then Digest::SHA256.hexdigest(BODY)
        else BODY
        end
      end
      http = Maintenance::AssessmentHTTP.new(root, transport: transport)
      inputs = %w[baseline candidate].each_with_index.to_h do |phase, i|
        [phase, { 'queries' => [{ 'commit' => (i.zero? ? 'a' : 'b') * 40 }], 'origins' => {}, 'plugin_requirements' => requirements,
          'archive_claims' => [{ 'component' => ROOT, 'identity' => { 'sha256' => Digest::SHA256.hexdigest(BODY), 'bytes' => BODY.bytesize } }] }]
      end
      rows = Maintenance::AssessmentSecurity.collect_pair(http, inputs)
      assert(events.take(2).all? { |url| url.end_with?('querybatch') } && events[2].include?('/vulns/'))
      assert(events[3].end_with?('.jar') && events[4].end_with?('.sha256') && events.size == 5)
      assert(rows.values.all? { |row| row['advisory_state'] == 'complete' && row['compiler_plugin_ownership']['verified_plugins'] == 1 })
      tight = Maintenance::AssessmentHTTP.new(root, max_requests: 3, transport: transport)
      partial = Maintenance::AssessmentSecurity.collect_pair(tight, inputs)
      assert(partial.values.all? { |row| row['advisory_state'] == 'complete' && row['state'] == 'incomplete' && row['compiler_plugin_ownership']['verified_plugins'] == 0 })
    end
  end

  test('a matching plugin in only one invocation cannot cover a different scoped root') do
    data = owners; native = data['invocations'][0].merge('platform' => 'iosArm64', 'producer' => 'konanc')
    data['invocations'] << native
    fragment = Marshal.load(Marshal.dump(data['effective_settings']['shared-core']['settings@android']))
    fragment['kotlin']['compilerPlugins'][0]['dependency']['artifactId'] = 'native-plugin'
    data['effective_settings']['shared-core']['settings@iosArm64'] = fragment; reseal(data)
    spec = requirements(data)
    assert(spec['state'] == 'collected' && spec['roots'].size == 2)
    result = collect({ 'baseline' => spec }, transport: ->(url) { url.include?('/native-plugin/') ? BODY + 'native' : BODY })['baseline']
    assert(result['verified_plugins'] == 0 && result['gaps'].include?('selected_plugin_scope_conflict'))
  end

  test('matching hashes with differing byte lengths or missing transport receipts never prove ownership') do
    spec = requirements; spec['selected_plugin_artifacts']['{cache}/selected.jar']['bytes'] += 1
    assert(collect({ 'baseline' => spec })['baseline']['verified_plugins'] == 0)
    http = Object.new
    http.define_singleton_method(:get) { |_url, **_opts| BODY }
    http.define_singleton_method(:receipts) { [] }
    http.define_singleton_method(:remaining_seconds) { 30 }
    result = Maintenance::AssessmentCompilerPlugins.collect_pair(http, { 'baseline' => requirements })['baseline']
    assert(result['verified_plugins'] == 0 && result['gaps'].include?('compiler_plugin_artifact_receipt_missing'))
  end

  test('root phase source and settings caps refuse explicitly without new requests') do
    spec = requirements; spec['roots'] = 17.times.map { |i| ROOT.merge('name' => "plugin#{i}") }
    collect({ 'baseline' => spec }) { |rows, http| assert(http.requests == 0 && rows['baseline']['gaps'] == ['compiler_plugin_reference_root_limit']) }
    collect({ 'one' => requirements, 'two' => requirements, 'three' => requirements }) { |rows, http| assert(http.requests == 0 && rows.values.all? { |row| row['gaps'] == ['compiler_plugin_phase_limit'] }) }
    with_limit(:MAX_SETTINGS, 1) { assert(requirements['gaps'] == ['compiler_plugin_settings_limit']) }
    with_limit(:MAX_SOURCE, 1) do
      data = owners; data['effective_settings']['shared-core']['settings@android']['compose']['enabled'] = true; reseal(data)
      assert(requirements(data, authority: authority)['state'] == 'incomplete')
    end
    data = owners; data['state'] = 'incomplete'
    assert(requirements(data)['gaps'] == ['selected_owner_inputs_unavailable'])
  end

  test('unapproved registries and coordinate traversal cannot supply published references') do
    previous = ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL']
    ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'] = 'https://api.github.com/not-maven'
    collect({ 'baseline' => requirements }) { |rows, http| assert(http.requests == 0 && rows['baseline']['gaps'] == ['unsupported_plugin_reference_registry']) }
    ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'] = previous
    spec = requirements; spec['roots'] = [ROOT.merge('version' => '..')]
    collect({ 'baseline' => spec }) { |rows, http| assert(http.requests == 0 && rows['baseline']['gaps'] == ['unsafe_plugin_reference_coordinate']) }
  ensure
    ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'] = previous
  end

  SERVICE = 'example.Spi$Factory'
  PROVIDER = 'example.Provider$Nested'
  def self.jar(entries)
    code = "import base64,io,json,sys,zipfile; d=json.load(sys.stdin); b=io.BytesIO(); z=zipfile.ZipFile(b,'w',zipfile.ZIP_DEFLATED); [z.writestr(k,base64.b64decode(v)) for k,v in d]; z.close(); sys.stdout.buffer.write(b.getvalue())"
    values = entries.map { |path, body| [path, Base64.strict_encode64(body)] }
    out, err, status = Open3.capture3('/usr/bin/python3', '-c', code, stdin_data: JSON.generate(values), binmode: true)
    raise err unless status.success?
    out
  end
  def self.service_plugins(body)
    spec = requirements
    spec['selected_plugin_artifacts']['{cache}/selected.jar'] = { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }
    collect({ 'baseline' => spec }, transport: ->(_url) { body }).fetch('baseline')
  end

  test('selected service artifacts preserve ordered descriptor and member bytes without executing classes') do
    body = jar([['META-INF/services/' + SERVICE, "# comment\r\n" + PROVIDER + "\r\n" + PROVIDER + " # duplicate\nexample.External\n"],
      [PROVIDER.tr('.', '/') + '.class', 'not executed class bytes']])
    row = service_plugins(body)
    assert(row['state'] == 'complete' && row['verified_plugins'] == 1)
    services = row.fetch('service_artifacts'); assert(services['state'] == 'observed')
    artifact = services.fetch('artifacts').first
    descriptor = artifact.fetch('inventory').fetch('services').first
    assert(descriptor['providers'] == [PROVIDER, 'example.External'])
    assert(descriptor['provider_members'][PROVIDER]['sha256'] == Digest::SHA256.hexdigest('not executed class bytes'))
    assert(descriptor['provider_members']['example.External'].nil?)
    assert(artifact['invocations'].first['arguments_sha256'] == requirements['invocations'].first['arguments_sha256'])
    assert(!services['execution_proven'] && !services['complete_classloader_proven'])
  end

  test('unsafe duplicate nested multi-release malformed and excessive service archives receive no partial inventory') do
    [jar([['META-INF/services/' + SERVICE, PROVIDER], ['../escape', 'x']]),
     jar([['META-INF/services/' + SERVICE, PROVIDER], ['META-INF/services/' + SERVICE, PROVIDER]]),
     jar([['META-INF/services/' + SERVICE, PROVIDER], ['nested.jar', 'x']]),
     jar([['META-INF/services/' + SERVICE, PROVIDER], ['META-INF/versions/9/X.class', 'x']]),
     jar([['META-INF/services/' + SERVICE, 'invalid name']]),
     jar([['META-INF/services/' + SERVICE, 'a' * 4097]]),
     jar([['META-INF/services/' + SERVICE, PROVIDER], [PROVIDER.tr('.', '/') + '.class', 'x' * (2 * 1024 * 1024 + 1)]]),
     BODY].each do |body|
      row = service_plugins(body)
      assert(row['state'] == 'complete', 'ZIP inspection must not erase the independent publication match')
      services = row.fetch('service_artifacts')
      assert(services['state'] == 'incomplete')
      assert(services['artifacts'].first['inventory']['services'] == [])
    end
  end

  test('service ownership never transfers across unmatched or ambiguous plugin bytes') do
    body = jar([['META-INF/services/' + SERVICE, PROVIDER]])
    spec = requirements
    collect({ 'baseline' => spec }, transport: ->(_url) { body }) do |rows, _http|
      assert(rows['baseline'].fetch('service_artifacts')['artifacts'].empty?)
    end
    row = service_plugins(body)
    changed = Marshal.load(Marshal.dump(row))
    changed['bindings'].first['components'] << ROOT.merge('name' => 'alias')
    selected = Maintenance::AssessmentServices.selected(changed['bindings'], changed['references'])
    assert(selected['state'] == 'incomplete' && selected['artifacts'].empty?)
    changed = Marshal.load(Marshal.dump(row))
    changed['references'].first['services']['artifact_identity']['bytes'] += 1
    selected = Maintenance::AssessmentServices.selected(changed['bindings'], changed['references'])
    assert(selected['state'] == 'incomplete' && selected['artifacts'].empty?)
  end

  test('changed descriptor membership is phase-specific supplemental evidence and keeps impact blockers') do
    body = jar([['META-INF/services/' + SERVICE, PROVIDER], [PROVIDER.tr('.', '/') + '.class', 'bytes']])
    selected = service_plugins(body).fetch('service_artifacts')
    original = { 'state' => 'incomplete', 'gaps' => ['service_provider_owner_unproven', 'protobuf_generated_owner_unproven'],
      'findings' => [{ 'qualification' => %w[android-test ios-test android-build-debug ios-build-debug] }],
      'changed_files' => [{ 'path' => 'compat/META-INF/services/' + SERVICE, 'kind' => 'service_registration',
        'format_analysis' => { 'state' => 'complete', 'structural_change' => true, 'service' => SERVICE,
          'baseline_providers' => [], 'candidate_providers' => [PROVIDER] } }] }
    security = { 'advisories' => { 'baseline' => { 'compiler_service_artifacts' => selected },
      'candidate' => { 'compiler_service_artifacts' => selected } } }
    linked = Maintenance::AssessmentServices.relate(original, security)
    assert(linked['state'] == original['state'] && linked['gaps'] == original['gaps'] && linked['findings'] == original['findings'])
    evidence = linked.fetch('selected_service_membership')
    assert(evidence['phases']['baseline']['changes'].first['expected_providers'].empty?)
    candidate = evidence['phases']['candidate']['changes'].first
    assert(candidate['artifacts'].first['matched_providers'] == [PROVIDER])
    assert(!evidence['execution_proven'] && !evidence['complete_classloader_proven'] && !evidence['source_publication_correspondence_proven'])
    assert(!original.key?('selected_service_membership'))
    missing = Maintenance::AssessmentServices.relate(original, {})
    assert(missing['selected_service_membership']['state'] == 'incomplete')
  end

  test('paired service inventories use one existing download and preserve phase-specific byte selection') do
    body = jar([['META-INF/services/' + SERVICE, PROVIDER]])
    before = requirements; after = Marshal.load(Marshal.dump(before))
    before['selected_plugin_artifacts']['{cache}/selected.jar'] = { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }
    collect({ 'baseline' => before, 'candidate' => after }, transport: ->(_url) { body }) do |rows, http|
      assert(http.requests == 1)
      assert(rows['baseline']['service_artifacts']['artifacts'].size == 1)
      assert(rows['candidate']['service_artifacts']['artifacts'].empty?)
    end
    assert(Maintenance::AssessmentServices.inventory(body, seconds: 0)['reason'] == 'service_archive_inspection_deadline')
  end

  test('archive descriptor entry provider input and aggregate output bounds reject without partial credit') do
    [jar(Array.new(65) { |i| ['META-INF/services/example.Spi' + i.to_s, PROVIDER] }),
     jar(Array.new(8193) { |i| ['file' + i.to_s, ''] }),
     jar([['META-INF/services/' + SERVICE, Array.new(2001) { |i| 'example.P' + i.to_s }.join("\n")]]),
     jar([['META-INF/services/' + SERVICE, "#" + 'x' * (256 * 1024)]]),
     jar([['META-INF/services/' + SERVICE, "\xff".b]])].each do |body|
      result = Maintenance::AssessmentServices.inventory(body)
      assert(result['state'] == 'incomplete' && result['services'].empty?)
    end
    assert(Maintenance::AssessmentServices.inventory('x' * (8 * 1024 * 1024 + 1))['reason'] == 'service_archive_body_limit')
    body = jar([['META-INF/services/' + SERVICE, PROVIDER]])
    row = service_plugins(body)
    mod = Maintenance::AssessmentServices; old = mod::MAX_OUTPUT
    begin
      mod.send(:remove_const, :MAX_OUTPUT); mod.const_set(:MAX_OUTPUT, 1)
      result = mod.selected(row['bindings'], row['references'])
      assert(result['artifacts'].empty? && result['gaps'] == ['service_selected_output_limit'])
    ensure
      mod.send(:remove_const, :MAX_OUTPUT); mod.const_set(:MAX_OUTPUT, old)
    end
  end

  test('missing descriptor provider member and phase evidence remain explicit without clearing blockers') do
    body = jar([['META-INF/services/' + SERVICE, PROVIDER]])
    selected = service_plugins(body).fetch('service_artifacts')
    change = { 'path' => 'compat/META-INF/services/' + SERVICE, 'kind' => 'service_registration',
      'format_analysis' => { 'state' => 'complete', 'structural_change' => true, 'service' => SERVICE,
        'baseline_providers' => [PROVIDER], 'candidate_providers' => [PROVIDER, 'example.Other'] } }
    impact = { 'state' => 'incomplete', 'gaps' => ['service_provider_owner_unproven'], 'changed_files' => [change] }
    security = { 'advisories' => %w[baseline candidate].to_h { |phase| [phase, { 'compiler_service_artifacts' => selected }] } }
    result = Maintenance::AssessmentServices.relate(impact, security)
    phases = result['selected_service_membership']['phases']
    assert(phases['baseline']['gaps'] == ['service_same_archive_provider_member_unobserved'])
    assert(phases['candidate']['gaps'].include?('service_provider_membership_unobserved'))
    assert(phases['candidate']['changes'].first['unobserved_providers'] == ['example.Other'])
    assert(result['gaps'] == impact['gaps'])
    missing = Marshal.load(Marshal.dump(security))
    missing['advisories']['candidate']['compiler_service_artifacts']['artifacts'].first['inventory']['services'] = []
    assert(Maintenance::AssessmentServices.relate(impact, missing)['selected_service_membership']['state'] == 'incomplete')
  end

  test('versioned module descriptors permit root inventory without interpreting module-based discovery') do
    body = jar([['META-INF/services/' + SERVICE, PROVIDER], [PROVIDER.tr('.', '/') + '.class', 'bytes'],
      ['META-INF/versions/', ''], ['META-INF/versions/9/', ''], ['META-INF/versions/9/module-info.class', 'uninterpreted module bytes'],
      ['META-INF/versions/9/OSGI-INF/MANIFEST.MF', 'uninterpreted resource']])
    row = service_plugins(body)
    selected = row.fetch('service_artifacts')
    assert(selected['state'] == 'observed')
    inventory = selected['artifacts'].first['inventory']
    assert(inventory['module_descriptor_entries_present'] && inventory['services'].first['providers'] == [PROVIDER])
    assert(inventory['uninterpreted_versioned_resource_count'] == 1)
    assert(!selected['complete_classloader_proven'] && !selected['execution_proven'])
  end

  test('ZIP encryption special entries corruption and unsupported compression cannot supply service facts') do
    script = <<~PYCODE
      import importlib.util,io,zipfile,stat,struct
      spec=importlib.util.spec_from_file_location('services','scripts/maintenance/assessment_services.py')
      m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
      def reject(b):
        try: m.inspect(b)
        except (ValueError,zipfile.BadZipFile,RuntimeError,NotImplementedError): return
        raise AssertionError('unsafe archive accepted')
      for mode in (stat.S_IFLNK,stat.S_IFIFO,stat.S_IFCHR,stat.S_IFDIR):
        b=io.BytesIO()
        with zipfile.ZipFile(b,'w') as z:
          info=zipfile.ZipInfo('META-INF/services/example.Spi'); info.external_attr=(mode|0o777)<<16;z.writestr(info,b'example.Provider')
        reject(b.getvalue())
      b=io.BytesIO()
      with zipfile.ZipFile(b,'w') as z: z.writestr('META-INF/services/example.Spi',b'example.Provider')
      encrypted=bytearray(b.getvalue());offset=encrypted.index(b'PK\x01\x02');struct.pack_into('<H',encrypted,offset+8,1);reject(encrypted)
      corrupt=bytearray(b.getvalue());offset=corrupt.index(b'example.Provider');corrupt[offset]=ord('X');reject(corrupt)
      b=io.BytesIO()
      with zipfile.ZipFile(b,'w',compression=zipfile.ZIP_BZIP2) as z: z.writestr('META-INF/services/example.Spi',b'example.Provider')
      reject(b.getvalue())
    PYCODE
    assert(system({ 'PYTHONDONTWRITEBYTECODE' => '1' }, '/usr/bin/python3', '-c', script))
  end

  if $PROGRAM_NAME == __FILE__
    failures = 0
    @tests.each do |name, block|
      block.call; puts "PASS #{name}"
    rescue StandardError => error
      failures += 1; warn "FAIL #{name}: #{error.message}\n#{error.backtrace.first(2).join("\n")}"
    end
    puts "#{@tests.size} compiler-plugin ownership contracts, #{failures} failures"
    exit(failures.zero? ? 0 : 1)
  end
end
