# frozen_string_literal: true

require_relative 'lib/assessment_compiler_libraries'
require_relative 'lib/release_assessment'
require_relative 'lib/assessment_security'
require_relative 'test_compiler_classpaths'
require_relative 'test_assessment_ownership'

module CompilerLibrariesTest
  MOD = Maintenance::AssessmentCompilerLibraries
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
