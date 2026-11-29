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
  def self.assert(value); raise 'assertion failed' unless value; end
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
