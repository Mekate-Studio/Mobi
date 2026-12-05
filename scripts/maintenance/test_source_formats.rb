# frozen_string_literal: true

require_relative 'assessment_cli'
require 'tmpdir'

module SourceFormatsTest
  @tests = []
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value, message = 'assertion failed'); raise message unless value; end

  def self.file(path, before, after, **extra)
    data = { 'filename' => path, 'status' => 'M', 'patch' => before.to_s.lines.map { |line| '-' + line }.join + after.to_s.lines.map { |line| '+' + line }.join }
    { 'baseline' => before, 'candidate' => after }.each do |phase, body|
      data[phase + '_content'] = body.to_s
      data[phase + '_content_sha256'] = Digest::SHA256.hexdigest(body.to_s)
      data[phase + '_blob'] = body.nil? ? '0' * 40 : Digest::SHA1.hexdigest("blob #{body.bytesize}\0" + body)
      data[phase + '_mode'] = body.nil? ? '000000' : '100644'
    end
    data.merge(extra.transform_keys(&:to_s))
  end

  def self.impact(changes, sources)
    Dir.mktmpdir('mobi-format-impact-') do |root|
      files = sources.to_h do |path, text|
        target = File.join(root, path); FileUtils.mkdir_p(File.dirname(target)); File.write(target, text)
        [path, { 'sha256' => Maintenance.file_sha(target) }]
      end
      File.write(File.join(root, 'maintenance-interop-workarounds.json'), JSON.generate('entries' => []))
      source = Struct.new(:files).new(files)
      Maintenance::AssessmentImpact.analyze(root, source, 'metro', { 'state' => 'collected', 'gaps' => [], 'files' => changes })
    end
  end

  def self.api(*members)
    "public final class example/Client {\n" + members.map { |member| "\t#{member}\n" }.join + "}\n"
  end

  SERVICE = 'runtime/src/main/resources/META-INF/services/example.Spi$Factory'

  test('Space review declarations preserve order quoting duplicates and literal roles') do
    body = "# routing only\r\n* alice bob@example.invalid\r\n/compiler/ \"Kotlin JVM\" \"Kotlin Frontend\" # review\r\n/compiler/ \"Kotlin JVM\" \"Kotlin Frontend\"\r\n"
    change = file('.space/CODEOWNERS', body, body.sub('# routing only', '# changed comment'))
    parsed = Maintenance::AssessmentSourceFormats.analyze(change)
    assert(parsed['format'] == 'space_codeowners' && parsed['state'] == 'complete', parsed['gaps'].inspect)
    assert(!parsed['structural_change'] && parsed['baseline_rules'].size == 3)
    rule = parsed['baseline_rules'][1]
    assert(rule['pattern'] == '/compiler/' && rule['owners'] == [{ 'name' => 'Kotlin JVM', 'quoted' => true }, { 'name' => 'Kotlin Frontend', 'quoted' => true }])
    assert(parsed['baseline_rules'][1] == parsed['baseline_rules'][2] && parsed['symbols'].empty? && parsed['qualified_names'].empty?)
    assert(parsed['pattern_matching'] == 'not_evaluated' && parsed['identity_resolution'] == 'not_performed' && !parsed['runtime_ownership_proven'])
    assert(parsed['policy_validity'] == 'not_established' && parsed['effective_routing'] == 'not_evaluated' && parsed['ownerless_semantics'] == 'not_applicable')
  end

  test('ownerless review records remain literal without exclusion or policy validity credit') do
    body = "* Alice\n*Generated.java\n/src/ Bob\n*Generated.java # literal\n"
    parsed = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', body, body.sub('/src/ Bob', '/src/ Carol')))
    assert(parsed['state'] == 'complete', parsed['gaps'].inspect)
    assert(parsed['interpretation'] == 'structural_declarations_only' && parsed['policy_validity'] == 'not_established')
    assert(parsed['effective_routing'] == 'not_evaluated' && parsed['ownerless_semantics'] == 'not_interpreted')
    assert(parsed['ownerless_declarations'] == { 'baseline' => 2, 'candidate' => 2 })
    assert(parsed['baseline_rules'][1] == { 'pattern' => '*Generated.java', 'owners' => [] })
    assert(parsed['baseline_rules'][1] == parsed['baseline_rules'][3])
    assert(parsed['added_rules'] == [{ 'pattern' => '/src/', 'owners' => [{ 'name' => 'Carol', 'quoted' => false }] }])
    unchanged = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', '*Generated.java', "\t*Generated.java \t# comment\r\n"))
    assert(unchanged['state'] == 'complete' && !unchanged['structural_change'])
    empty = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', '', ''))
    assert(empty['ownerless_semantics'] == 'not_applicable' && empty['policy_validity'] == 'not_established')
    removed = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', body, body.sub("*Generated.java\n", '')))
    assert(removed['removed_rules'] == [{ 'pattern' => '*Generated.java', 'owners' => [] }])
    reordered = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', "* Alice\n*Generated.java\n", "*Generated.java\n* Alice\n"))
    assert(reordered['structural_change'] && reordered['added_rules'].empty? && reordered['removed_rules'].empty?)
    assigned = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', '*Generated.java', '*Generated.java Alice'))
    assert(assigned['removed_rules'].first['owners'].empty? && !assigned['added_rules'].first['owners'].empty?)
  end

  test('ownerless metadata findings preserve unevaluated routing and runtime isolation') do
    report = impact([file('.space/CODEOWNERS', '* Alice', '*Generated.java')], 'shared-core/src/Client.kt' => 'class Generated')
    assert(report['state'] == 'complete', report['gaps'].inspect)
    finding = report['findings'].first
    assert(finding['interpretation'] == 'structural_declarations_only' && finding['policy_validity'] == 'not_established')
    assert(finding['effective_routing'] == 'not_evaluated' && finding['ownerless_semantics'] == 'not_interpreted')
    assert(finding['qualification'].empty? && finding['consumed_removed_symbols'].empty? && finding['effect_changes'].empty?)
    assert(report['actual_source_matches'].empty? && !finding['runtime_ownership_proven'] && !report['retirement_authorized'])
    malformed = impact([file('.space/CODEOWNERS', '*Generated.java', '*Generated.java ""')], {})
    assert(malformed['state'] == 'incomplete' && malformed['findings'].empty?)
  end

  test('Space review rule occurrence and order changes cannot disappear through set comparison') do
    one = "/compiler/ \"Kotlin JVM\"\n"; two = "/compiler/native/ \"Kotlin Native\"\n"
    removed = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', one + one + two, one + two))
    assert(removed['state'] == 'complete' && removed['structural_change'] && removed['removed_rules'].size == 1)
    reordered = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', one + two, two + one))
    assert(reordered['structural_change'] && reordered['removed_rules'].empty? && reordered['added_rules'].empty?)
    assert(reordered['baseline_rules'] == reordered['candidate_rules'].reverse)
    quoted = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', '* Alice', '* "Alice"'))
    assert(quoted['structural_change'])
    created = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', nil, one))
    deleted = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', one, nil))
    assert(created['state'] == 'complete' && created['added_rules'] == deleted['removed_rules'])
  end

  test('Space review syntax and bounds refuse without partial structural credit') do
    invalid = ['/src/ "unfinished', '/src/ "escaped\\\\role"', '/src/ ""',
      '/src/ @github-owner', '[Section] owner', '!excluded/ owner', '/src/[ab] owner',
      '/src/../other/ owner', '/src/ Alice#comment', '/src/ "Alice"joined', "/src/ Alice\fBob",
      '/src/ ' + 'a' * 257, '/' + 'a' * 1024 + ' owner', '/src/ ' + Array.new(65, 'owner').join(' '),
      Array.new(2001, '/src/ owner').join("\n"), Array.new(2001, '*Generated.java').join("\n")]
    invalid.each do |body|
      parsed = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', '/old/ owner', body))
      assert(parsed['state'] == 'incomplete' && !parsed['gaps'].empty?, body[0, 100])
      assert(!parsed.key?('baseline_rules') && !parsed.key?('added_rules') && !parsed['structural_change'])
    end
    normal = file('.space/CODEOWNERS', '/old/ owner', '/new/ owner')
    [normal.reject { |key, _| key == 'baseline_content' }, normal.merge('candidate_content_sha256' => 'a' * 64),
      normal.merge('candidate_mode' => '120000'), normal.merge('binary' => true),
      file('.space/CODEOWNERS', '', 'x' * (256 * 1024 + 1))].each do |change|
      assert(Maintenance::AssessmentSourceFormats.analyze(change)['state'] == 'incomplete')
    end
    # Keep input within the shared endpoint cap while normalized owner records
    # exercise their own cap rather than relying on a record-count refusal.
    many_owners = Array.new(1500, '/src/ ' + Array.new(32, 'a').join(' ')).join("\n")
    parsed = Maintenance::AssessmentSourceFormats.analyze(file('.space/CODEOWNERS', '', many_owners))
    assert(parsed['gaps'].include?('space_codeowners_record_byte_limit') && !parsed.key?('added_rules'))
  end

  test('Space review metadata never becomes Mobi API consumption or runtime owner evidence') do
    change = file('.space/CODEOWNERS', '/shared-core/ "Old Owner"', '/shared-core/ "class Client async Factory"')
    report = impact([change], 'shared-core/src/Client.kt' => 'class Client { fun Factory() {} }')
    assert(report['state'] == 'complete', report['gaps'].inspect)
    assert(report['changed_files'].first['kind'] == 'upstream_review_configuration')
    assert(report['actual_source_matches'].empty? && report['changed_files'].first['qualified_source_matches'].empty?)
    assert(report['changed_files'].first['effect_changes'].empty? && report['changed_files'].first['added_declarations'].empty?)
    finding = report['findings'].first
    assert(finding['risk'] == 'upstream_review_metadata_changed' && finding['qualification'].empty? && finding['consumed_removed_symbols'].empty?)
    assert(!report['retirement_authorized'])
    assert(Maintenance::AssessmentSourceFormats.format('.github/CODEOWNERS').nil? && Maintenance::AssessmentSourceFormats.format('CODEOWNERS').nil?)
    unsupported = impact([change, { 'filename' => 'metadata.unknown', 'patch' => '+unknown' }], 'shared-core/src/Client.kt' => 'class Client')
    assert(unsupported['state'] == 'incomplete' && unsupported['gaps'].include?('unsupported_source_change_format'))
    runtime = impact([change, file('src/Client.kt', 'class Client { fun old() {} }', 'class Client { fun refresh() {} }')], 'shared-core/src/Client.kt' => 'Client().refresh()')
    assert(runtime['findings'].any? { |entry| entry['risk'] != 'upstream_review_metadata_changed' && entry['qualification'] == %w[android-test ios-test android-build-debug ios-build-debug] })
  end

  def self.source_endpoints
    records = %w[1.0.0 1.1.0].each_with_index.map do |version, index|
      { 'id' => index + 1, 'tag_name' => version, 'draft' => false, 'prerelease' => false,
        'published_at' => '2026-01-01T00:00:00Z', 'body' => 'Published notes',
        'html_url' => 'https://github.com/example/owner/releases/tag/' + version }
    end
    http = Object.new
    http.define_singleton_method(:get) { |_url| records }
    http.define_singleton_method(:tag_refs) { |_repo| 'a' * 40 + "\trefs/tags/1.0.0\n" + 'b' * 40 + "\trefs/tags/1.1.0\n" }
    catalog = Maintenance::AssessmentCatalog.collect(http, 'example/owner', '1.0.0', now: Time.utc(2026, 2, 1))
    value = Maintenance::AssessmentCatalog.channels(http, 'example/owner', '1.0.0', catalog)
    { release: value['releases'].first, baseline_identity: value['baseline_source_identity'] }
  end

  test('service removal uses whole files so unchanged duplicate entries preserve membership') do
    change = file(SERVICE, "example.First\nexample.First # duplicate\nexample.Second\n", "example.First\nexample.Second\n")
    report = impact([change], 'shared-core/src/Client.kt' => 'import example.Spi.Factory')
    parsed = report['changed_files'].first['format_analysis']
    assert(parsed && parsed['state'] == 'complete', 'service format was not decoded')
    assert(parsed['removed_providers'].empty? && parsed['added_providers'].empty? && !parsed['provider_order_changed'])
    assert(report['state'] == 'complete' && report['findings'].empty?)
  end

  test('service discovery changes keep ownership blocking and match qualified nested names') do
    change = file(SERVICE, "example.First\nexample.Second\n", "example.Second\nexample.First\nexample.New\n")
    report = impact([change], 'shared-core/src/Client.kt' => 'import example.Spi.Factory',
      'shared-core/src/Other.kt' => 'class Factory',
      'shared-core/src/Loader.java' => 'ServiceLoader.load(example.Spi$Factory.class)')
    parsed = report['changed_files'].first['format_analysis']
    assert(parsed && parsed['added_providers'] == ['example.New'] && parsed['provider_order_changed'])
    assert(report['gaps'].include?('service_provider_owner_unproven') && report['state'] == 'incomplete')
    matches = report['changed_files'].first.fetch('qualified_source_matches')
    assert(matches.map { |match| match['path'] }.sort == %w[shared-core/src/Client.kt shared-core/src/Loader.java])
    assert(report['findings'].first['risk'] == 'service_provider_configuration_changed')
    assert(report['findings'].first['qualification'] == %w[android-test ios-test android-build-debug ios-build-debug])
    assert(!report['retirement_authorized'])
  end

  test('service parsing preserves comments CRLF empty endpoints and literal dollar identifiers') do
    change = file(SERVICE, nil, "\t example.Provider$Nested \t# UTF-8 comment é\r\n\r\nexample.Provider$Nested\r\n")
    parsed = Maintenance::AssessmentSourceFormats.analyze(change)
    assert(parsed['state'] == 'complete' && parsed['added_providers'] == ['example.Provider$Nested'])
    assert(parsed['baseline_providers'].empty? && parsed['candidate_providers'].size == 1)
    removed = Maintenance::AssessmentSourceFormats.analyze(file(SERVICE, "example.Provider\n", nil))
    assert(removed['removed_providers'] == ['example.Provider'])
  end

  test('missing changed binary oversized or symlink endpoint evidence cannot be understood') do
    normal = file(SERVICE, 'example.First', 'example.Second')
    variants = [normal.reject { |key, _| key == 'baseline_content' }, normal.merge('candidate_content_sha256' => 'a' * 64),
      normal.merge('baseline_mode' => '120000'), normal.merge('binary' => true),
      file(SERVICE, '', 'a' * (256 * 1024 + 1)), file(SERVICE, "example.Valid\n", "example.Name WithSpace\n"),
      file(SERVICE, '', "example.Ünicode\n"), file(SERVICE, '', "\fexample.Provider\n")]
    variants << file(SERVICE, '', "\xff".b)
    variants.each { |change| assert(Maintenance::AssessmentSourceFormats.analyze(change)['state'] == 'incomplete') }
  end

  test('API overload removal survives a remaining overload with the same name') do
    before = api('public final fun refresh (I)V', 'public final fun refresh (J)V')
    after = api('public final fun refresh (J)V')
    report = impact([file('api/client.api', before, after)], 'shared-core/src/Client.kt' => 'fun use(client: Client) { client.refresh(1) }')
    parsed = report['changed_files'].first['format_analysis']
    assert(parsed && parsed['state'] == 'complete')
    assert(parsed['removed_signatures'].size == 1 && parsed['removed_signatures'].first['descriptor'] == '(I)V')
    assert(parsed['removed_signatures'].first['owner'] == 'example/Client')
    assert(report['findings'].first['risk'] == 'possible_consumed_binary_api_removed_or_changed')
    assert(report['actual_source_matches'].first['symbols'].include?('refresh'))
  end

  test('API descriptors flags constructors and fields retain distinct complete signatures') do
    before = api('public fun <init> ()V', 'public final fun refresh ([ILjava/lang/String;)Ljava/lang/Object;', 'public static final field VALUE I')
    after = api('public fun <init> (I)V', 'public fun refresh ([JLjava/lang/String;)Ljava/lang/Object;', 'public static final field VALUE J')
    parsed = Maintenance::AssessmentSourceFormats.analyze(file('api/client.api', before, after))
    assert(parsed['state'] == 'complete' && parsed['removed_signatures'].size == 3 && parsed['added_signatures'].size == 3)
    assert(parsed['removed_signatures'].all? { |entry| entry['owner'] == 'example/Client' })
    unchanged = Maintenance::AssessmentSourceFormats.analyze(file('api/client.api', api('public final fun refresh ()V'), api('final public fun refresh ()V')))
    assert(unchanged['removed_signatures'].empty? && unchanged['added_signatures'].empty?)
  end

  test('API class flags and supertype changes are preserved') do
    before = "public class example/Client : example/Parent, example/Interface {\n}\n"
    after = "public final class example/Client : example/Other {\n}\n"
    parsed = Maintenance::AssessmentSourceFormats.analyze(file('api/client.api', before, after))
    assert(parsed['state'] == 'complete' && parsed['removed_signatures'].first['kind'] == 'class')
    assert(parsed['removed_signatures'].first['supertypes'] == %w[example/Parent example/Interface])
  end

  test('malformed unfamiliar and KLib dumps retain explicit incomplete states') do
    invalid = ["public fun refresh ()V\n", "public class example/Client {\n", api('public fun refresh (V)V'),
      api('public fun refresh ()Lmissing'), api('@UnknownAnnotation'), api('public final fun refresh ()V', 'public final fun refresh ()V')]
    invalid.each { |body| assert(Maintenance::AssessmentSourceFormats.analyze(file('api/client.api', '', body))['state'] == 'incomplete') }
    klib = Maintenance::AssessmentSourceFormats.analyze(file('api/client.klib.api', '', '// KLib ABI dump'))
    assert(klib['state'] == 'incomplete' && klib['gaps'].include?('unsupported_klib_api_dump'))
    entries = Array.new(2001) { |index| "example.Provider#{index}\n" }.join
    assert(Maintenance::AssessmentSourceFormats.analyze(file(SERVICE, '', entries))['gaps'].include?('source_format_entry_limit'))
  end

  test('supported formats cannot hide opaque binaries or unrelated unsupported changes') do
    report = impact([file('api/client.api', '', api('public fun refresh ()V')),
      { 'filename' => 'tests/wrapper.jar', 'binary' => true, 'patch' => '' },
      { 'filename' => 'metadata.unknown', 'patch' => '+message Unknown {}' }], 'shared-core/src/Client.kt' => 'Client().refresh()')
    assert(report['state'] == 'incomplete' && report['gaps'].include?('opaque_runtime_binary_change'))
    assert(report['gaps'].include?('unsupported_source_change_format'))
  end

  test('service configuration paths keep precedence over protobuf filename suffixes') do
    change = file('runtime/META-INF/services/example.proto', "example.First\n", "example.Second\n")
    parsed = Maintenance::AssessmentSourceFormats.analyze(change)
    assert(parsed['format'] == 'java_service_provider' && parsed['state'] == 'complete')
    assert(parsed['removed_providers'] == ['example.First'] && parsed['added_providers'] == ['example.Second'])
  end

  test('protobuf records retain nested owners field numbers labels types and scalar options') do
    before = 'syntax = "proto2"; package example; message Meta { message Inner { optional int32 id = 1 [default = 7]; } repeated Inner values = 2; }'
    after = before.sub('optional int32 id = 1 [default = 7]', 'required int64 id = 3 [default = 8]')
    parsed = Maintenance::AssessmentSourceFormats.analyze(file('metadata.proto', before, after))
    assert(parsed['state'] == 'complete', parsed['gaps'].inspect)
    old = parsed['removed_records'].find { |entry| entry['kind'] == 'field' }
    current = parsed['added_records'].find { |entry| entry['kind'] == 'field' }
    assert(old.values_at('owner', 'name', 'number', 'type', 'label') == ['example.Meta.Inner', 'id', 1, 'int32', 'optional'])
    assert(current.values_at('number', 'type', 'label') == [3, 'int64', 'required'] && old['options'] != current['options'])
    assert(parsed['qualified_names'].empty? && parsed['symbols'].empty?)
  end

  test('protobuf proto3 enums order presence and file options remain distinct') do
    before = 'syntax="proto3"; package example; option java_outer_classname="Metadata"; message Meta { enum Kind { NONE = 0; FIRST = 1; SECOND = 2; } string name = 1; }'
    after = before.sub('"Metadata"', '"MetadataV2"').sub('FIRST = 1; SECOND = 2;', 'SECOND = 2; FIRST = 1;').sub('string name', 'optional string name')
    parsed = Maintenance::AssessmentSourceFormats.analyze(file('metadata.proto', before, after))
    assert(parsed['state'] == 'complete' && parsed['structural_change'], parsed['gaps'].inspect)
    assert(parsed['removed_records'].any? { |entry| entry['kind'] == 'enum_value' && entry['owner'] == 'example.Meta.Kind' })
    assert(parsed['removed_records'].any? { |entry| entry['kind'] == 'field' && entry['label'] == 'implicit' })
    assert(parsed['added_records'].any? { |entry| entry['kind'] == 'option' && entry['name'] == 'java_outer_classname' })
  end

  test('protobuf oneof fields retain message tag scope membership order and presence') do
    %w[proto2 proto3].each do |dialect|
      schema = 'syntax="' + dialect + '"; package example; message Meta { oneof value { int32 id=1; string name=2; } repeated string other=3; }'
      parsed = Maintenance::AssessmentSourceFormats.analyze(file('metadata.proto', schema, schema.sub('oneof value', 'oneof choice').sub('int32 id', 'int64 id')))
      assert(parsed['state'] == 'complete', parsed['gaps'].inspect)
      old = parsed['removed_records'].select { |entry| entry['kind'] == 'field' }
      assert(old.size == 2 && old.all? { |entry| entry['owner'] == 'example.Meta' && entry['oneof'] == 'value' && entry['label'] == 'oneof' })
      assert(parsed['added_records'].any? { |entry| entry['kind'] == 'oneof' && entry['name'] == 'choice' })
      assert(old.map { |entry| entry['ordinal'] }.sort == [0, 1])
    end
  end

  test('protobuf comments and whitespace do not change string literals or structural records') do
    before = 'syntax="proto2"; message Meta { optional string text=1 [default="/* literal // text */"]; }'
    after = before.sub('message Meta', "// comment é\nmessage /* gap */ Meta").sub('text=1', "text = 1\n")
    parsed = Maintenance::AssessmentSourceFormats.analyze(file('metadata.proto', before, after))
    assert(parsed['state'] == 'complete' && !parsed['structural_change'], parsed['gaps'].inspect)
    added = Maintenance::AssessmentSourceFormats.analyze(file('metadata.proto', nil, before))
    removed = Maintenance::AssessmentSourceFormats.analyze(file('metadata.proto', before, nil))
    assert(added['state'] == 'complete' && !added['added_records'].empty? && removed['removed_records'] == added['added_records'])
  end

  test('protobuf unknown or malformed constructs cannot gain partial structural credit') do
    invalid = [
      'edition="2023";', 'syntax="proto4";', 'syntax="proto3"; import "other.proto";',
      'syntax="proto3"; message A { oneof value { repeated string name=1; } }',
      'syntax="proto2"; message A { oneof value { string name=1 [default="x"]; } }',
      'syntax="proto3"; message A { int32 id=1; oneof value { string name=1; } }',
      'syntax="proto3"; message A { map<string,string> values=1; }',
      'syntax="proto2"; message A { extensions 10 to max; }',
      'syntax="proto2"; option (custom.name)=true;', 'syntax="proto3"; message A { required int32 id=1; }',
      'syntax="proto2"; message A { int32 id=1; }', 'syntax="proto3"; message A { int32 id=19000; }',
      'syntax="proto3"; message A { int32 id=536870912; }',
      'syntax="proto3"; message A { int32 id=1; int32 other=1; }',
      'syntax="proto3"; message A { int32 id=1; int32 id=2; }',
      'syntax="proto3"; enum A { FIRST=1; }', 'syntax="proto2"; enum A { X=2147483648; }',
      'syntax="proto2"; message A {', 'syntax="proto2"; /* unterminated',
      'syntax="proto2"; message A { optional string s=1 [default="bad\\x41"]; }'
    ]
    invalid.each do |body|
      parsed = Maintenance::AssessmentSourceFormats.analyze(file('metadata.proto', '', body))
      assert(parsed['state'] == 'incomplete' && !parsed['gaps'].empty?, body)
      assert(!parsed.key?('added_records'), 'partial facts credited: ' + body)
    end
  end

  test('protobuf token depth entry and endpoint bounds remain explicit') do
    bodies = [";\n" * 16_385, 'message A {' * 34 + '}' * 34,
      (0...2001).map { |i| "message T#{i} {}" }.join("\n")]
    expected = %w[protobuf_token_limit protobuf_depth_limit source_format_entry_limit]
    bodies.zip(expected).each do |body, reason|
      parsed = Maintenance::AssessmentSourceFormats.analyze(file('metadata.proto', '', body))
      assert(parsed['state'] == 'incomplete' && parsed['gaps'].include?(reason), parsed['gaps'].inspect)
    end
    schema = 'syntax="proto2"; message A {}'
    [file('metadata.proto', '', schema).merge('candidate_mode' => '120000'),
      file('metadata.proto', '', schema).merge('candidate_content_sha256' => 'a' * 64),
      file('metadata.proto', '', ' ' * (256 * 1024 + 1))].each do |change|
      assert(Maintenance::AssessmentSourceFormats.analyze(change)['state'] == 'incomplete')
    end
  end

  test('protobuf schema changes preserve generated-owner and qualification obligations') do
    schema = 'syntax="proto3"; package example; message Meta { int32 id=1; }'
    report = impact([file('metadata.proto', schema, schema.sub('int32', 'int64'))], 'shared-core/src/Client.kt' => 'import example.Meta')
    fact = report['changed_files'].first
    assert(fact['kind'] == 'protobuf_schema' && fact['format_analysis']['state'] == 'complete')
    assert(fact['qualified_source_matches'].empty? && report['gaps'].include?('protobuf_generated_owner_unproven'))
    assert(report['state'] == 'incomplete' && !report['retirement_authorized'])
    assert(report['findings'].first['risk'] == 'protobuf_schema_changed')
    assert(report['findings'].first['qualification'] == %w[android-test ios-test android-build-debug ios-build-debug])
  end

  test('protobuf long names and repeated owners cannot amplify structural output') do
    long_name = 'N' * 129
    long_owner = Array.new(10) { 'N' * 120 }.join('.')
    repeated = 'syntax="proto2"; message ' + 'N' * 120 + ' { message ' + 'I' * 120 + ' { ' +
      (1..1000).map { |i| "optional string field#{i}=#{i};" }.join("\n") + '} }'
    [long_name, long_owner, repeated].each_with_index do |body, index|
      body = index.zero? ? 'message ' + body + ' {}' : index == 1 ? 'package ' + body + ';' : body
      parsed = Maintenance::AssessmentSourceFormats.analyze(file('metadata.proto', '', body))
      reason = %w[protobuf_name_limit protobuf_owner_limit protobuf_record_byte_limit][index]
      assert(parsed['state'] == 'incomplete' && parsed['gaps'].include?(reason), parsed['gaps'].inspect)
    end
  end

  test('aggregate interpreted format bytes refuse excess records without partial credit') do
    mod = Maintenance::AssessmentImpact
    previous = mod::MAX_FORMAT_BYTES
    mod.send(:remove_const, :MAX_FORMAT_BYTES); mod.const_set(:MAX_FORMAT_BYTES, 1024)
    schema = 'syntax="proto3"; message A { int32 id=1; }'
    changes = 10.times.map { |i| file("metadata#{i}.proto", schema, schema.sub('int32', 'int64')) }
    report = impact(changes, 'shared-core/src/Client.kt' => 'class Client')
    assert(report['gaps'].include?('source_format_analysis_byte_limit'))
    refused = report['changed_files'].select { |fact| fact['format_analysis']['gaps'].include?('source_format_analysis_byte_limit') }
    assert(!refused.empty? && refused.all? { |fact| !fact['format_analysis'].key?('added_records') })
  ensure
    mod.send(:remove_const, :MAX_FORMAT_BYTES); mod.const_set(:MAX_FORMAT_BYTES, previous)
  end

  test('small Space policy comparisons require complete verified endpoints') do
    change = file('.space/CODEOWNERS', '/src/ "Old Team"', '/src/ "New Team"')
    http = Object.new
    http.define_singleton_method(:remaining_seconds) { 77 }
    http.define_singleton_method(:get) do |url|
      url.include?('/compare/') ? { 'status' => 'ahead', 'base_commit' => { 'sha' => 'a' * 40 }, 'merge_base_commit' => { 'sha' => 'a' * 40 },
        'total_commits' => 1, 'commits' => [{ 'sha' => 'b' * 40 }],
        'files' => [{ 'filename' => '.space/CODEOWNERS', 'patch' => '+/src/ "New Team"' }] } : { 'sha' => url.end_with?('1.0.0') ? 'a' * 40 : 'b' * 40 }
    end
    endpoints = source_endpoints; calls = []
    fallback = lambda do |_repo, before, after, **options|
      calls << options
      { 'state' => 'collected', 'baseline_commit' => before, 'candidate_commit' => after, 'files' => [change], 'gaps' => [] }
    end
    result = Maintenance::AssessmentCatalog.interval(http, 'example/owner', '1.0.0', endpoints[:release], baseline_identity: endpoints[:baseline_identity], git_fallback: fallback)
    assert(result['state'] == 'collected' && result['files'].first['baseline_content'] == change['baseline_content'] && calls == [{ seconds: 77 }])
    missing = Maintenance::AssessmentCatalog.interval(http, 'example/owner', '1.0.0', endpoints[:release], baseline_identity: endpoints[:baseline_identity])
    assert(missing['gaps'].include?('source_format_endpoint_text_required'))
  end

  test('real Git captures Space policy content instead of using a partial hunk') do
    before = "/src/ \"Owners\"\n/src/ \"Owners\"\n/other/ user\n"
    after = before.sub("/src/ \"Owners\"\n", '')
    repository([{ '.space/CODEOWNERS' => ['100644', before] }, { '.space/CODEOWNERS' => ['100644', after] }]) do |repo, first, last|
      facts = Maintenance::AssessmentGit.read_repository(repo, first, last, deadline: Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30)
      assert(facts.first['baseline_content'] == before && facts.first['candidate_content'] == after)
      parsed = Maintenance::AssessmentSourceFormats.analyze(facts.first)
      assert(parsed['state'] == 'complete' && parsed['removed_rules'].size == 1 && parsed['baseline_rules'].size == 3)
    end
  end

  test('small protobuf comparisons require exact endpoints instead of trusting patches') do
    change = file('metadata.proto', 'syntax="proto2"; message A {}', 'syntax="proto2"; message B {}')
    http = Object.new
    http.define_singleton_method(:remaining_seconds) { 77 }
    http.define_singleton_method(:get) do |url|
      url.include?('/compare/') ? { 'status' => 'ahead', 'base_commit' => { 'sha' => 'a' * 40 }, 'merge_base_commit' => { 'sha' => 'a' * 40 },
        'total_commits' => 1, 'commits' => [{ 'sha' => 'b' * 40 }],
        'files' => [{ 'filename' => 'metadata.proto', 'patch' => '+message B {}' }] } : { 'sha' => url.end_with?('1.0.0') ? 'a' * 40 : 'b' * 40 }
    end
    fallback = ->(_repo, before, after, **_options) { { 'state' => 'collected', 'baseline_commit' => before, 'candidate_commit' => after, 'files' => [change], 'gaps' => [] } }
    endpoints = source_endpoints
    result = Maintenance::AssessmentCatalog.interval(http, 'example/owner', '1.0.0', endpoints[:release],
      baseline_identity: endpoints[:baseline_identity], git_fallback: fallback)
    assert(result['files'].first['candidate_content'] == change['candidate_content'])
    missing = Maintenance::AssessmentCatalog.interval(http, 'example/owner', '1.0.0', endpoints[:release], baseline_identity: endpoints[:baseline_identity])
    assert(missing['state'] == 'incomplete' && missing['gaps'].include?('source_format_endpoint_text_required'))
  end

  test('small complete API comparisons still obtain exact format endpoint content') do
    change = file(SERVICE, 'example.First', 'example.Second')
    http = Object.new
    http.define_singleton_method(:remaining_seconds) { 77 }
    http.define_singleton_method(:get) do |url|
      if url.include?('/compare/')
        { 'status' => 'ahead', 'base_commit' => { 'sha' => 'a' * 40 }, 'merge_base_commit' => { 'sha' => 'a' * 40 },
          'total_commits' => 1, 'commits' => [{ 'sha' => 'b' * 40 }],
          'files' => [{ 'filename' => SourceFormatsTest::SERVICE, 'patch' => '-example.First\n+example.Second' }] }
      else
        { 'sha' => url.end_with?('1.0.0') ? 'a' * 40 : 'b' * 40 }
      end
    end
    calls = []
    fallback = lambda do |repository, before, after, seconds:|
      calls << [repository, before, after, seconds]
      { 'state' => 'collected', 'baseline_commit' => before, 'candidate_commit' => after, 'files' => [change], 'gaps' => [] }
    end
    endpoints = source_endpoints
    result = Maintenance::AssessmentCatalog.interval(http, 'example/owner', '1.0.0', endpoints[:release],
      baseline_identity: endpoints[:baseline_identity], git_fallback: fallback)
    assert(result['state'] == 'collected' && result['files'].first['baseline_content'] == 'example.First')
    assert(calls == [['example/owner', 'a' * 40, 'b' * 40, 77]])
    missing = Maintenance::AssessmentCatalog.interval(http, 'example/owner', '1.0.0', endpoints[:release], baseline_identity: endpoints[:baseline_identity])
    assert(missing['state'] == 'incomplete' && missing['gaps'].include?('source_format_endpoint_text_required'))
  end

  def self.repository(generations)
    Dir.mktmpdir('mobi-format-git-') do |repo|
      env = { 'PATH' => '/usr/bin:/bin', 'HOME' => repo, 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }
      git = lambda do |*args, input: ''|
        output, error, status = Open3.capture3(env, '/usr/bin/git', '-c', 'maintenance.auto=false', '-c', 'gc.auto=0', '-C', repo, *args,
          stdin_data: input, unsetenv_others: true)
        raise error unless status.success?
        output.strip
      end
      git.call('init', '--quiet')
      stream = +''
      generations.each_with_index do |files, index|
        stream << "commit refs/heads/main\nmark :#{index + 1}\ncommitter Fixture <fixture@example.invalid> #{index + 1} +0000\ndata 7\nfixture\n"
        stream << "from :#{index}\n" unless index.zero?
        stream << "deleteall\n"
        files.each do |path, (mode, body)|
          stream << "M #{mode} inline #{JSON.generate(path)}\ndata #{body.bytesize}\n#{body}\n"
        end
        stream << "\n"
      end
      git.call('fast-import', '--quiet', input: stream + "done\n")
      before = git.call('rev-parse', 'refs/heads/main~1')
      after = git.call('rev-parse', 'refs/heads/main')
      yield repo, before, after
    end
  end

  test('real Git endpoint capture preserves full texts modes identities additions and deletions') do
    old = { SERVICE => ['100644', "example.First\nexample.First\nexample.Second\n"],
      'api/deleted.api' => ['100644', api('public fun refresh ()V')] }
    current = { SERVICE => ['100644', "example.First\nexample.Second\n"],
      'api/added.api' => ['100644', api('public fun refresh (I)V')] }
    repository([old, current]) do |repo, before, after|
      facts = Maintenance::AssessmentGit.read_repository(repo, before, after, deadline: Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30)
      assert(facts.size == 3)
      facts.each { |fact| assert(Maintenance::AssessmentSourceFormats.analyze(fact)['state'] == 'complete') }
      assert(facts.find { |fact| fact['filename'] == SERVICE }['baseline_content'] == old.fetch(SERVICE).last)
      assert(facts.find { |fact| fact['filename'] == 'api/deleted.api' }['candidate_mode'] == '000000')
      assert(facts.find { |fact| fact['filename'] == 'api/added.api' }['baseline_content'] == '')
    end
  end

  test('capture refuses oversized blobs and symlink modes without following a target') do
    old = { 'api/large.api' => ['100644', ''], SERVICE => ['100644', 'example.First'] }
    current = { 'api/large.api' => ['100644', 'x' * (256 * 1024 + 1)], SERVICE => ['120000', '/unowned/target'] }
    repository([old, current]) do |repo, before, after|
      facts = Maintenance::AssessmentGit.read_repository(repo, before, after, deadline: Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30)
      assert(facts.find { |fact| fact['filename'] == 'api/large.api' }['content_gaps'].include?('source_format_file_size_limit'))
      assert(facts.find { |fact| fact['filename'] == SERVICE }['content_gaps'].include?('source_format_regular_file_required'))
      facts.each { |fact| assert(Maintenance::AssessmentSourceFormats.analyze(fact)['state'] == 'incomplete') }
    end
  end

  test('endpoint text is charged to the existing aggregate source transport budget') do
    body = api(*25.times.map { |index| "public final fun call#{index} ()V" })
    repository([{ 'api/client.api' => ['100644', body] }, { 'api/client.api' => ['100644', body.sub('call24', 'refresh')] }]) do |repo, before, after|
      original_limit = Maintenance::AssessmentGit::MAX_PATCHES
      begin
        Maintenance::AssessmentGit.send(:remove_const, :MAX_PATCHES)
        Maintenance::AssessmentGit.const_set(:MAX_PATCHES, 1024)
        begin
          Maintenance::AssessmentGit.read_repository(repo, before, after, deadline: Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30)
          raise 'Expected aggregate endpoint text limit'
        rescue Maintenance::Failure => error
          assert(error.message == 'source_git_text_limit', error.message)
        end
      ensure
        Maintenance::AssessmentGit.send(:remove_const, :MAX_PATCHES)
        Maintenance::AssessmentGit.const_set(:MAX_PATCHES, original_limit)
      end
    end
  end

  def self.run
    failures = 0
    @tests.each do |name, test|
      test.call; puts 'PASS ' + name
    rescue StandardError => error
      failures += 1; warn "FAIL #{name}: #{error.class}: #{error.message}\n#{error.backtrace.first(3).join("\n")}"
    end
    puts "#{@tests.size} source-format contracts, #{failures} failures"
    exit(failures.zero? ? 0 : 1)
  end
end

SourceFormatsTest.run if $PROGRAM_NAME == __FILE__
