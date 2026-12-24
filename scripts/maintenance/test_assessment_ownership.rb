# frozen_string_literal: true

require_relative 'lib/assessment_ownership'
require_relative 'lib/assessment_security'
require_relative 'test_build_inputs'

module AssessmentOwnershipTest
  @tests = []
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value); raise 'assertion failed' unless value; end
  def self.provenance
    graph = BuildInputsTest.delegated
    identity = graph['configurations'][0]['artifacts'][0]['identity'].slice('sha256', 'bytes')
    { 'archives' => [{ 'scope' => 'cache', 'path' => 'arbitrary.jar', 'identity' => identity, 'metadata' => [], 'gaps' => ['no_embedded_maven_identity'] }],
      'owner_inputs' => { 'state' => 'collected', 'compiler_version' => '2.4.10', 'complete_target_graph' => false,
        'delegated_graphs' => [{ 'data' => graph }], 'selected_plugin_artifacts' => { '{cache}/selected.jar' => identity },
        'invocations' => Maintenance::BuildInputs.invocations(BuildInputsTest.traces) } }
  end
  def self.derive(data = provenance); Maintenance::AssessmentOwnership.derive(data); end
  def self.with_limit(name, limit)
    mod = Maintenance::AssessmentOwnership; original = mod.const_get(name)
    mod.send(:remove_const, name); mod.const_set(name, limit)
    yield
  ensure
    mod.send(:remove_const, name); mod.const_set(name, original)
  end

  test('arbitrary archive paths bind exact bytes while preserving all selected scopes and plugin invocations') do
    data = provenance; result = derive(data); row = result['archives'].first
    assert(row['state'] == 'selected_maven_owner_observed' && row['components'].first['name'] == 'kotlin-gradle-plugin')
    assert(row['selected_references'].size == 3 && result['scopes'].size == 3)
    assert(result['compiler_plugins'].first['invocations'].size == 15)
    assert(result['producer_sha256'] == Maintenance.digest(data['owner_inputs']))
    assert(row['selected_references'].all? { |ref| result['scopes'][ref['scope_id']]['producer_sha256'] == Maintenance.digest(data['owner_inputs']['delegated_graphs'][0]['data']) })
    assert(row['selected_references'].all? { |ref| ref['variant'] == { 'name' => 'runtime', 'attributes' => {} } })
    assert(data['archives'].first['gaps'] == ['no_embedded_maven_identity'])
  end

  test('equal names or hashes with different byte lengths never bind') do
    data = provenance; data['archives'][0]['identity'] = data['archives'][0]['identity'].merge('bytes' => 6)
    result = derive(data)
    assert(result['archives'][0]['state'] == 'selected_maven_owner_unassigned')
    data['archives'][0]['identity'] = data['archives'][0]['identity'].merge('bytes' => 5, 'sha256' => 'c' * 64)
    assert(derive(data)['archives'][0]['selected_references'].empty?)
  end

  test('opaque component and embedded coordinates cannot manufacture selected Maven ownership') do
    data = provenance
    data['owner_inputs']['delegated_graphs'][0]['data']['configurations'].each do |row|
      row['artifacts'][0]['component'] = { 'kind' => 'opaque', 'id' => 'f' * 64 }
    end
    data['archives'][0]['metadata'] = [{ 'component' => { 'group' => 'example', 'name' => 'claim', 'version' => '1.0' } }]
    result = derive(data)
    assert(result['archives'][0]['selection_observed'] && result['archives'][0]['components'].empty?)
    assert(result['compiler_plugins'][0]['state'] == 'selected_maven_owner_unassigned')
  end

  test('distinct selected components with equal bytes stay ambiguous rather than choosing first') do
    data = provenance; row = data['owner_inputs']['delegated_graphs'][0]['data']['configurations'][0]
    other = Marshal.load(Marshal.dump(row['artifacts'][0])); other['component']['name'] = 'different-owner'
    row['nodes'] << { 'component' => other['component'], 'variants' => [other['variant']] }; row['artifacts'] << other
    result = derive(data)
    assert(result['archives'][0]['state'] == 'ambiguous_selected_owners' && result['archives'][0]['components'].size == 2)
    assert(result['coverage']['archives_with_observed_owner'] == 0 && result['coverage']['plugins_with_observed_owner'] == 0)
  end

  test('disagreeing embedded claims remain explicit and do not erase selected references') do
    data = provenance; data['archives'][0]['metadata'] = [{ 'component' => { 'group' => 'example', 'name' => 'different', 'version' => '9.9' } }]
    row = derive(data)['archives'][0]
    assert(row['state'] == 'embedded_claim_conflict' && row['selected_references'].size == 3)
  end

  test('same component in distinct variants is scope evidence rather than owner ambiguity') do
    data = provenance; row = data['owner_inputs']['delegated_graphs'][0]['data']['configurations'][0]
    other = Marshal.load(Marshal.dump(row['artifacts'][0])); other['variant']['name'] = 'other-variant'; row['artifacts'] << other
    result = derive(data)
    assert(result['archives'][0]['state'] == 'selected_maven_owner_observed' && result['archives'][0]['selected_references'].size == 4)
  end

  test('directory identities and unobserved downloads are never file-byte owner proof') do
    data = provenance
    data['owner_inputs']['delegated_graphs'][0]['data']['configurations'].each do |row|
      row['artifacts'][0]['identity'].merge!('kind' => 'directory', 'entries' => 1, 'digest_format' => 'sorted_relative_file_hashes_and_symlinks_v1')
    end
    assert(derive(data)['archives'][0]['selected_references'].empty?)
  end

  test('missing extra and escaping plugin fingerprints invalidate all partial ownership credit') do
    [->(o) { o['selected_plugin_artifacts'] = {} },
     ->(o) { o['selected_plugin_artifacts']['{cache}/extra.jar'] = { 'sha256' => 'c' * 64, 'bytes' => 1 } },
     ->(o) { o['invocations'][0]['plugins'] = ['{cache}/../escape.jar'] }].each do |mutate|
      data = provenance; mutate.call(data['owner_inputs']); result = derive(data)
      assert(result['archives'].empty? && result['compiler_plugins'].empty? && !result['gaps'].empty?)
    end
  end

  test('invalid producer scope component and failed invocation cannot establish owner binding') do
    [->(o) { o['delegated_graphs'][0]['data']['configurations'][0]['state'] = 'incomplete' },
     ->(o) { o['delegated_graphs'][0]['data']['configurations'][0]['artifacts'][0]['component'] = { 'kind' => 'maven', 'group' => 'bad/group', 'name' => 'a', 'version' => '1' } },
     ->(o) { o['invocations'][0]['version'] = 'stale' }].each do |mutate|
      data = provenance; mutate.call(data['owner_inputs']); assert(derive(data)['archives'].empty?)
    end
  end

  test('input and expanded output bounds refuse without silently crediting truncated results') do
    { MAX_SCOPES: 2, MAX_REFERENCES: 2, MAX_ARCHIVES: 0, MAX_PLUGINS: 0, MAX_INVOCATIONS: 1, MAX_BYTES: 1 }.each do |name, limit|
      with_limit(name, limit) { assert(derive['archives'].empty?) }
    end
    data = provenance
    20.times { |i| data['archives'] << data['archives'][0].merge('path' => "duplicate-bytes-#{i}.jar") }
    limit = JSON.generate(data).bytesize + 1
    with_limit(:MAX_BYTES, limit) do
      result = derive(data)
      assert(result['archives'].empty? && result['gaps'] == ['selected_provenance_output_limit'])
    end
  end

  test('malformed duplicate or escaped archives refuse and true flags never establish complete classpaths') do
    [->(d) { d['archives'] << d['archives'][0] }, ->(d) { d['archives'][0]['path'] = '../outside.jar' },
     ->(d) { d['archives'][0]['identity'] = { 'sha256' => 'bad', 'bytes' => 5 } }].each do |mutate|
      data = provenance; mutate.call(data); assert(derive(data)['archives'].empty?)
    end
    data = provenance; data['selected_classpath_proven'] = true; data['owner_inputs']['complete_target_graph'] = true
    result = derive(data)
    assert(result['state'] == 'incomplete' && !result['selected_classpath_proven'] && !result['adoption_authorized'])
    assert(result['gaps'].include?('complete_selected_classpaths_unproven'))
  end

  def self.graph
    { 'format' => 'toolchain-pretty-graph-v1', 'graphs' => [{ 'nodes' => [
      { 'coordinate' => { 'group' => 'example', 'name' => 'app', 'selected' => '1.0' } }
    ] }] }
  end

  test('security carries scoped binding origins and coverage while archive and classpath gaps persist') do
    data = provenance; inputs = Maintenance::AssessmentSecurity.queries(graph, data)
    query = { 'package' => { 'ecosystem' => 'Maven', 'name' => 'org.jetbrains.kotlin:kotlin-gradle-plugin' }, 'version' => '2.4.10' }
    assert(inputs['origins'][Maintenance.digest(query)] == %w[observed_delegated_configuration selected_archive_byte_binding selected_compiler_plugin_byte_binding])
    assert(inputs['observed_owner_inputs']['byte_bindings']['coverage']['archives_with_observed_owner'] == 1)
    assert(inputs['gaps'].include?('unassigned_archive_metadata') && inputs['gaps'].include?('selected_build_owner_classpaths_unproven'))
    assert(inputs['gaps'].include?('delegated_transform_or_agp_conditions_unproven'))
  end

  test('stored coverage and global true flags are ignored in favor of rederived bound producer facts') do
    data = provenance
    data['selected_artifact_bindings'] = { 'state' => 'complete', 'selected_classpath_proven' => true, 'coverage' => { 'archives_with_observed_owner' => 999 } }
    data['selected_classpath_proven'] = true
    inputs = Maintenance::AssessmentSecurity.queries(graph, data)
    assert(inputs['observed_owner_inputs']['byte_bindings']['coverage']['archives_with_observed_owner'] == 1)
    assert(inputs['observed_owner_inputs']['byte_bindings']['sha256'] == Maintenance.digest(derive(data)))
    assert(inputs['gaps'].include?('selected_build_owner_classpaths_unproven'))
  end

  test('conflicting claim queries survive separately without receiving selected-byte origin credit') do
    data = provenance; data['archives'][0]['metadata'] = [{ 'component' => { 'group' => 'example', 'name' => 'claim', 'version' => '9.0' } }]
    inputs = Maintenance::AssessmentSecurity.queries(graph, data)
    query = { 'package' => { 'ecosystem' => 'Maven', 'name' => 'example:claim' }, 'version' => '9.0' }
    assert(inputs['queries'].include?(query) && inputs['origins'][Maintenance.digest(query)] == ['embedded_archive_claim'])
    assert(inputs['gaps'].include?('embedded_claim_conflict') && inputs['gaps'].include?('embedded_claims_need_independent_byte_attribution'))
  end

  test('a newly selected non-JAR joins publication verification by exact bytes and resolver component') do
    owners = provenance.fetch('owner_inputs')
    artifact = owners.fetch('delegated_graphs').first.fetch('data').fetch('configurations').first.fetch('artifacts').first
    artifact['name'] = 'kotlin-gradle-plugin-2.4.10.klib'
    id = artifact.fetch('identity')
    path = 'gradle/caches/modules-2/files-2.1/org.jetbrains.kotlin/kotlin-gradle-plugin/2.4.10/' + 'a' * 40 + '/' + artifact.fetch('name')
    downloads = { 'cache' => { path => id }, 'home' => {} }
    tool = Maintenance::AssessmentNonJarOwnership
    selection = tool.selection(owners, downloads)
    candidate = selection.fetch('requirements').first
    assert(candidate.dig('lead', 'extension') == 'klib' && candidate['path'] == '{cache}/' + path)
    assert(tool.bind(selection, { 'bindings' => [candidate.merge('verified' => true)] }).values_at('state', 'selected', 'verified') == ['complete', 1, 1])
    changed = candidate.merge('identity' => id.merge('bytes' => id.fetch('bytes') + 1), 'verified' => true)
    assert(tool.bind(selection, { 'bindings' => [changed] }).values_at('state', 'selected', 'verified') == ['incomplete', 1, 0])
  end

  test('selected publisher and generated AARs retain their separate ownership evidence') do
    tool = Maintenance::AssessmentNonJarOwnership
    owners = provenance.fetch('owner_inputs')
    scope = owners.fetch('delegated_graphs').first.fetch('data').fetch('configurations').first
    external = scope.fetch('artifacts').first
    external['name'] = 'kotlin-gradle-plugin-2.4.10.aar'
    external_id = external.fetch('identity')
    external_path = 'gradle/caches/modules-2/files-2.1/org.jetbrains.kotlin/kotlin-gradle-plugin/2.4.10/' + 'a' * 40 + '/' + external.fetch('name')
    local_id = { 'kind' => 'file', 'sha256' => 'c' * 64, 'bytes' => 100 }
    local_path = '{work}/build/tasks/_mobi-feature_aarAndroidDebug/mobi-feature-jvm.aar'
    scope.fetch('artifacts') << external.merge('name' => File.basename(local_path), 'identity' => local_id, 'component' => { 'kind' => 'opaque', 'id' => 'd' * 64 })

    make_attribute = ->(name, value) { { 'key' => name, 'value' => { 'arrayValue' => { 'values' => [{ 'stringValue' => value }] } } } }
    trace = 'e' * 32
    parent = { 'name' => 'task :mobi-feature:aarAndroidDebug', 'traceId' => trace, 'spanId' => 'c' * 16,
      'startTimeUnixNano' => '10', 'endTimeUnixNano' => '30' }
    producer = { 'name' => 'inc: run: :mobi-feature:aarAndroidDebug', 'traceId' => trace, 'spanId' => 'b' * 16,
      'parentSpanId' => parent.fetch('spanId'), 'startTimeUnixNano' => '12', 'endTimeUnixNano' => '29',
      'attributes' => [make_attribute.call('inputValues', "outputPath=#{local_path}"), make_attribute.call('output-files', local_path)] }
    traces = [{ 'payloads' => [{ 'resourceSpans' => [{ 'scopeSpans' => [{ 'spans' => [parent, producer] }] }] }] }]
    owners['local_android_archive_outputs'] = { local_path => { 'trace_id' => trace, 'span_id' => producer.fetch('spanId'), 'finished_ns' => 29,
      'identity' => local_id } }
    downloads = { 'cache' => { external_path => external_id }, 'home' => {} }
    selection = tool.selection(owners, downloads, traces: traces)
    assert(selection.fetch('local_producers').map { |row| row.fetch('path') } == [local_path])
    proof = selection.fetch('requirements').first.merge('verified' => true)
    assert(tool.bind(selection, { 'bindings' => [proof] }).values_at('state', 'selected', 'verified') == ['complete', 2, 2])
    producer['endTimeUnixNano'] = '28'
    changed = tool.selection(owners, downloads, traces: traces)
    assert(tool.bind(changed, { 'bindings' => [proof] }).values_at('state', 'verified', 'unresolved_artifacts') ==
      ['incomplete', 1, ['mobi-feature-jvm.aar']])
  end

  if $PROGRAM_NAME == __FILE__
    failures = 0
    @tests.each do |name, block|
      block.call; puts "PASS #{name}"
    rescue StandardError => error
      failures += 1; warn "FAIL #{name}: #{error.message}\n#{error.backtrace.first(2).join("\n")}"
    end
    puts "#{@tests.size} selected-ownership contracts, #{failures} failures"
    exit(failures.zero? ? 0 : 1)
  end
end
