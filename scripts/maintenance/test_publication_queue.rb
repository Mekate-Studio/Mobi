# frozen_string_literal: true

require_relative 'lib/assessment_publication_queue'
require_relative 'assessment_cli'
require_relative 'test_compiler_libraries'

module PublicationQueueTest
  MOD = Maintenance::AssessmentPublicationQueue
  @tests = []
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value); raise 'assertion failed' unless value; end
  def self.reject(code = nil)
    yield; raise 'Expected refusal'
  rescue Maintenance::Failure => error
    assert(error.message == code) if code
  end
  def self.spec(count = 40, overrides: {})
    files = count.times.to_h { |i| [CompilerLibrariesTest.path("example/lib#{i}/1/lib#{i}-1.jar"), overrides.fetch(i) { "unique body #{i}" }] }
    CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(files))
  end
  def self.pair(specification = spec); { 'baseline' => specification, 'candidate' => Marshal.load(Marshal.dump(specification)) }; end
  def self.binding; { 'source_sha256' => 'a' * 64, 'qualification_result_sha256' => 'b' * 64 }; end
  def self.fixture(count = 40, overrides: {})
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory); specs = pair(spec(count, overrides: overrides))
      bodies = specs['baseline']['inputs'].to_h do |input|
        component = input.fetch('lead').fetch('component'); i = component['name'].delete_prefix('lib')
        [input['lead']['url'], overrides.fetch(i.to_i) { "unique body #{i}" }]
      end
      transport = ->(url) { url.end_with?('.sha256') ? Digest::SHA256.hexdigest(bodies.fetch(url.delete_suffix('.sha256'))) : bodies.fetch(url) }
      yield directory, specs, transport
    end
  end
  def self.http(directory, transport)
    Maintenance::AssessmentHTTP.new(directory, max_requests: 384, transport: transport)
  end
  def self.queue(directory, **options)
    MOD.new(path: File.join(directory, 'publication-queue.json'), binding: binding, **options)
  end
  def self.with_limits(values)
    original = MOD::LIMITS; MOD.send(:remove_const, :LIMITS); MOD.const_set(:LIMITS, original.merge(values).freeze)
    yield
  ensure
    MOD.send(:remove_const, :LIMITS); MOD.const_set(:LIMITS, original)
  end
  def self.reseal(path)
    data = JSON.parse(File.read(path)); yield data
    data['sha256'] = Maintenance.digest(data.reject { |key, _| key == 'sha256' }); Maintenance::RunStore.atomic(path, data)
  end

  def self.checksum_packet(root, specs, transport, run: 'a' * 32)
    output = File.join(root, '.maintenance', 'release-assessments', run)
    evidence = File.join(output, 'evidence')
    FileUtils.mkdir_p(evidence)
    publisher = http(evidence, transport)
    Maintenance::AssessmentCompilerLibraries.publications(specs).each do |url, _rows|
      publisher.get(url + '.sha256', json: false)
    end
    policy = 'b' * 64
    report = { 'schema' => 1, 'kind' => 'local_release_assessment', 'run_id' => run, 'policy_sha256' => policy,
      'operation_state' => 'assessment_packet_recorded', 'provider_evidence' => publisher.receipts,
      'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }
    yield report, evidence if block_given?
    report['packet_sha256'] = Maintenance.digest(report)
    file = File.join(output, 'report.json')
    Maintenance::RunStore.atomic(file, report)
    cache = Maintenance::AssessmentPublicationChecksumCache.new(root, policy_sha256: policy)
    cache.remember(output, report)
    [cache, report, file]
  end

  test('selected whole publisher bytes precede the routine checksum queue under the same request cap') do
    fixture(3) do |directory, specs, transport|
      publications = Maintenance::AssessmentCompilerLibraries.publications(specs).map(&:first)
      requests = []
      client = http(directory, ->(url) { requests << url; transport.call(url) })
      with_limits('requests' => 1) do
        runner = MOD.new(path: File.join(directory, 'publication-queue.json'),
          binding: binding.merge('selected_whole_publications' => [publications.last]))
        phases = runner.collect(client, specs)
        assert(requests == [publications.last] && client.requests == 1)
        assert(phases.values.all? do |phase|
          phase.dig('publication_queue', 'pending_publications') == 2 &&
            phase.fetch('references').any? { |row| row.values_at('url', 'authority') == [publications.last, 'published_artifact_bytes'] }
        end)
      end
    end
  end

  test('a paused routine queue leaves reserved requests for the paired selected archive') do
    fixture(2) do |directory, specs, _transport|
      selected = { 'group' => 'example', 'name' => 'selected', 'version' => '1' }
      identity = { 'sha256' => Digest::SHA256.hexdigest('selected bytes'), 'bytes' => 'selected bytes'.bytesize }
      url = Maintenance::AssessmentSecurity.archive_jar_url(selected) + '.sha256'
      transport = lambda do |target, payload = nil|
        next JSON.generate('results' => payload.fetch('queries').map { {} }) if target.end_with?('/querybatch')
        raise "Unexpected publication request #{target}" unless target == url

        identity.fetch('sha256')
      end
      inputs = specs.each_with_index.to_h do |(phase, specification), index|
        [phase, { 'queries' => [{ 'commit' => (index.zero? ? 'a' : 'b') * 40 }], 'origins' => {},
          'library_requirements' => specification, 'archive_claims' => [
            { 'component' => selected, 'identity' => identity, 'build_selected' => true },
            { 'component' => selected.merge('name' => 'diagnostic'), 'identity' => identity, 'build_selected' => false }] }]
      end
      path = File.join(directory, 'publication-queue.json')
      source = { 'file' => File.join(directory, '.maintenance', 'release-assessments', 'a' * 32, 'report.json') }
      runner = MOD.new(path: path, binding: binding.merge('named_publications' => source))
      capacity = MOD::SELECTED_INPUT_RESERVE.fetch('requests') + 2
      client = Maintenance::AssessmentHTTP.new(directory, max_requests: capacity, transport: transport)
      receipts = Maintenance::AssessmentSecurity.collect_pair(client, inputs, publication_queue: runner, prioritize_selected: true)
      assert(client.requests == 3 && MOD.read(path).fetch('ledger').empty?)
      assert(receipts.values.all? do |phase|
        phase.dig('compiler_library_ownership', 'publication_queue', 'reason') == 'publication_selected_input_reserve' &&
          phase.dig('byte_references', 'references').map { |reference| reference.values_at('url', 'state') } == [[url, 'published_checksum_matches']]
      end)
    end
  end

  test('fresh checksums verify both phases before request limits and recover with their original packet') do
    fixture(2) do |directory, specs, transport|
      cache, report, report_path = checksum_packet(directory, specs, transport)
      result = nil
      with_limits('requests' => 0) do
        runner = queue(directory, checksum_cache: cache)
        client = http(directory, ->(_url) { raise 'unexpected provider request' })
        result = runner.collect(client, specs)
        assert(client.requests.zero? && client.charged_bytes.zero? && client.receipts.size == 2)
        assert(result.values.all? { |row| row.dig('coverage', 'verified_inputs') == 2 &&
          row.dig('publication_queue', 'retained_checksum_publications') == 2 &&
          row.dig('publication_queue', 'batches').zero? && !row['adoption_authorized'] })
        original_times = report.fetch('provider_evidence').map { |receipt| receipt.fetch('retrieved_at') }.sort
        assert(client.receipts.map { |receipt| receipt['retrieved_at'] }.sort == original_times)
        assert(client.receipts.all? { |receipt| receipt['retained_from_packet_sha256'] == report['packet_sha256'] })
        checkpoint = MOD.read(runner.path)
        assert(checkpoint['ledger'].empty? && checkpoint.dig('retained_checksum_origin', 'packet_sha256') == report['packet_sha256'])
        bodies = client.receipts.map { |receipt| File.join(directory, receipt.fetch('sha256') + '.body') }
        assert(bodies.all? { |body| File.file?(body) })

        File.unlink(File.join(directory, '.maintenance', Maintenance::AssessmentPublicationChecksumCache::POINTER))
        resumed = queue(directory, checksum_cache: cache)
        offline = http(directory, ->(_url) { raise 'unexpected provider request' })
        assert(resumed.collect(offline, specs) == result && offline.requests.zero?)
        body = File.binread(bodies.first)
        File.binwrite(bodies.first, 'tampered current copy')
        reject('publication_body_changed') { resumed.collect(offline, specs) }
        File.binwrite(bodies.first, body)
        File.binwrite(report_path, '{}')
        reject('publication_retained_checksum_source_changed') { resumed.collect(offline, specs) }
      end
    end
  end

  test('paired whole artifacts and AAR members reuse fresh sealed responses without publisher requests') do
    jar_path = CompilerLibrariesTest.path('example/library/1/library-1.jar')
    aar_path = CompilerLibrariesTest.path('example/framework/1/framework-1.aar')
    member_path = CompilerLibrariesTest.path('example/framework/1/framework-1/classes.jar')
    classes = 'selected member'
    archive = CompilerLibrariesTest.aar([['classes.jar', classes]])
    inputs = { jar_path => 'selected jar', aar_path => archive, member_path => classes }
    specs = pair(CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(inputs)))
    Dir.mktmpdir do |raw|
      directory = File.realpath(raw)
      output = File.join(directory, '.maintenance', 'release-assessments', 'c' * 32)
      evidence = File.join(output, 'evidence')
      FileUtils.mkdir_p(evidence)
      publisher = http(evidence, ->(url) { url.end_with?('.aar') ? archive : 'selected jar' })
      Maintenance::AssessmentCompilerLibraries.publications(specs).each { |url, _rows| publisher.get(url, json: false) }
      policy = 'b' * 64
      packet = { 'schema' => 1, 'kind' => 'local_release_assessment', 'run_id' => 'c' * 32, 'policy_sha256' => policy,
        'operation_state' => 'assessment_packet_recorded', 'provider_evidence' => publisher.receipts,
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }
      packet['packet_sha256'] = Maintenance.digest(packet)
      Maintenance::RunStore.atomic(File.join(output, 'report.json'), packet)
      cache = Maintenance::AssessmentPublicationChecksumCache.new(directory, policy_sha256: policy)
      cache.remember(output, packet)
      with_limits('requests' => 0) do
        client = http(directory, ->(_url) { raise 'unexpected publisher request' })
        runner = queue(directory, checksum_cache: cache)
        results = runner.collect(client, specs)
        assert(client.requests.zero? && client.charged_bytes.zero? && client.receipts.size == 2)
        assert(results.values.all? do |phase|
          phase.dig('coverage', 'verified_inputs') == 3 && phase.dig('publication_queue', 'retained_artifact_publications') == 2
        end)
        assert(runner.collect(http(directory, ->(_url) { raise 'unexpected publisher request' }), specs) == results)
        file = File.join(directory, publisher.receipts.first.fetch('sha256') + '.body')
        File.binwrite(file, 'changed retained bytes')
        reject('publication_body_changed') { runner.collect(client, specs) }
      end
    end
  end

  test('compiler range recovery selects the exact captured cache path among equal-byte copies') do
    input = { 'path' => '{home}/repository/compiler.jar' }
    identity = { 'sha256' => 'a' * 64, 'bytes' => 100 }
    home = { 'scope' => 'home', 'path' => 'repository/compiler.jar', 'identity' => identity, 'compiler_input_paths' => [input.fetch('path')] }
    other = home.merge('scope' => 'cache')
    assert(MOD.exact_compiler_archive?({ 'archives' => [home, other] }, input, identity))
    assert(!MOD.exact_compiler_archive?({ 'archives' => [other] }, input, identity))
    assert(!MOD.exact_compiler_archive?({ 'archives' => [home.merge('identity' => identity.merge('bytes' => 99)), other] }, input, identity))
  end

  test('warm runs preserve complementary checksum sources and resume against both original seals') do
    fixture(5) do |directory, specs, transport|
      subset = ->(index) { specs.transform_values { |specification| specification.merge('inputs' => [specification.fetch('inputs').fetch(index)]) } }
      _, first, first_path = checksum_packet(directory, subset.call(0), transport)
      cache, second, = checksum_packet(directory, subset.call(1), transport, run: 'b' * 32)
      paired = specs.transform_values { |specification| specification.merge('inputs' => specification.fetch('inputs').first(2)) }
      pointer = File.join(directory, '.maintenance', Maintenance::AssessmentPublicationChecksumCache::POINTER)
      expected = [first, second].map { |report| report.slice('run_id', 'packet_sha256') }

      with_limits('requests' => 0) do
        initial = queue(directory, checksum_cache: cache)
        client = http(directory, ->(_url) { raise 'unexpected provider request' })
        result = initial.collect(client, paired)
        assert(client.requests.zero? && result.values.all? do |phase|
          phase.dig('publication_queue', 'retained_checksum_publications') == 2 && phase.dig('coverage', 'verified_inputs') == 2
        end)
        checkpoint = MOD.read(initial.path)
        origins = checkpoint.fetch('retained_checksum_origins')
        assert(origins.sort_by { |origin| origin.fetch('run_id') } == expected && !checkpoint.key?('retained_checksum_origin'))
        assert(client.receipts.map { |receipt| receipt.fetch('retained_from_packet_sha256') }.sort ==
          expected.map { |origin| origin.fetch('packet_sha256') }.sort)

        %w[c d e].each_with_index do |id, offset|
          checksum_packet(directory, subset.call(offset + 2), transport, run: id * 32) do |report, _evidence|
            report.fetch('provider_evidence').concat(client.receipts)
          end
        end
        stored = JSON.parse(File.read(pointer)).fetch('references')
        assert(stored.size == 4 && (expected - stored).empty? && stored.any? { |origin| origin['run_id'] == 'e' * 32 })
        another = File.join(directory, 'warm')
        FileUtils.mkdir_p(another)
        repeated = http(another, ->(_url) { raise 'unexpected provider request' })
        replay = queue(another, checksum_cache: cache).collect(repeated, paired)
        assert(repeated.requests.zero? && repeated.receipts == client.receipts &&
          replay.values.all? { |phase| phase.dig('publication_queue', 'retained_checksum_publications') == 2 })

        File.unlink(pointer)
        resumed = http(directory, ->(_url) { raise 'unexpected provider request' })
        assert(queue(directory, checksum_cache: cache).collect(resumed, paired) == result && resumed.requests.zero?)
        File.binwrite(first_path, '{}')
        reject('publication_retained_checksum_source_changed') { queue(directory, checksum_cache: cache).collect(resumed, paired) }
      end
    end
  end

  test('Central mirror reuse keeps the publisher URL and rejects stale or changed source bytes offline') do
    registry_key = 'KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'
    previous_registry = ENV[registry_key]
    ENV[registry_key] = 'https://repo.maven.apache.org/maven2'
    fixture(1) do |directory, specs, transport|
      clock = Time.now.utc
      cache, report, path = checksum_packet(directory, specs, transport)
      canonical = report.fetch('provider_evidence').first
      ENV[registry_key] = 'https://maven-central.storage-download.googleapis.com/maven2'
      mirror = Marshal.load(Marshal.dump(specs))
      mirror.values.each do |phase|
        phase.fetch('inputs').each do |input|
          lead = input.fetch('lead')
          lead['url'] = lead.fetch('url').sub('repo.maven.apache.org', 'maven-central.storage-download.googleapis.com')
        end
      end
      client = http(directory, ->(_url) { raise 'unexpected provider request' })
      now = clock
      runner = queue(directory, checksum_cache: cache, now: -> { now }, max_age_seconds: 30)
      with_limits('requests' => 0) do
        result = runner.collect(client, mirror)
        assert(client.requests.zero? && client.charged_bytes.zero?)
        assert(client.receipts.first.values_at('url', 'retrieved_at') == canonical.values_at('url', 'retrieved_at'))
        assert(result.values.all? do |phase|
          reference = phase.fetch('references').first
          reference['url'].include?('maven-central.storage-download.googleapis.com') &&
            reference['request_url'] == canonical.fetch('url') && phase.dig('coverage', 'verified_inputs') == 1
        end)
        assert(runner.collect(client, mirror) == result)

        donor = File.join(File.dirname(path), 'evidence', canonical.fetch('sha256') + '.body')
        original = File.binread(donor)
        File.binwrite(donor, 'X' + original.byteslice(1..))
        reject('publication_body_changed') { runner.collect(client, mirror) }
        File.binwrite(donor, original)

        now = clock + 31
        reject('publication_response_stale_or_future') { runner.collect(client, mirror) }
        assert(client.requests.zero?)
      end
    end
  ensure
    ENV[registry_key] = previous_registry
  end

  test('an unusable newer checksum can fall back to another fresh sealed source') do
    fixture(1) do |directory, specs, transport|
      older = Time.now.utc - 10
      _, first, = checksum_packet(directory, specs, transport) do |report, _evidence|
        report.fetch('provider_evidence').first['retrieved_at'] = older.iso8601
      end
      cache, = checksum_packet(directory, specs, transport, run: 'b' * 32) do |report, evidence|
        digest = report.fetch('provider_evidence').first.fetch('sha256')
        File.binwrite(File.join(evidence, digest + '.body'), 'tampered current checksum')
      end
      client = http(directory, ->(_url) { raise 'unexpected provider request' })
      result = queue(directory, checksum_cache: cache).collect(client, specs)
      assert(client.requests.zero? && result['baseline'].dig('publication_queue', 'retained_checksum_publications') == 1)
      assert(client.receipts.first.values_at('retained_from_packet_sha256', 'retrieved_at') == [first.fetch('packet_sha256'), older.iso8601])
    end
  end

  test('invalid retained checksums use the ordinary acquisition path') do
    %w[stale future body_conflict selected_mismatch bad_body bad_policy origin_changed].each do |control|
      fixture(1) do |directory, specs, transport|
        clock = Time.now.utc
        cache, _report, report_path = checksum_packet(directory, specs, transport) do |report, evidence|
          receipt = report.fetch('provider_evidence').first
          case control
          when 'stale' then receipt['retrieved_at'] = (clock - 86_401).iso8601
          when 'future' then receipt['retrieved_at'] = (clock + 60).iso8601
          when 'body_conflict' then report['provider_evidence'] << receipt.dup
          when 'selected_mismatch'
            checksum = Digest::SHA256.hexdigest('different compiled input')
            receipt['sha256'] = Digest::SHA256.hexdigest(checksum)
            File.binwrite(File.join(evidence, receipt.fetch('sha256') + '.body'), checksum)
          when 'bad_body' then File.binwrite(File.join(evidence, receipt.fetch('sha256') + '.body'), 'tampered')
          end
        end
        if control == 'bad_policy'
          cache = Maintenance::AssessmentPublicationChecksumCache.new(directory, policy_sha256: 'c' * 64)
        elsif control == 'origin_changed'
          File.binwrite(report_path, '{}')
        end
        client = http(directory, transport)
        result = queue(directory, checksum_cache: cache).collect(client, specs)
        assert(client.requests == 1 && result['baseline'].dig('coverage', 'verified_inputs') == 1)
        assert(result['baseline'].dig('publication_queue', 'retained_checksum_publications').zero? &&
          client.receipts.none? { |receipt| receipt['retained_from_packet_sha256'] })
      end
    end
  end

  test('retained checksum admission is bounded independently of network reservations') do
    cap = Maintenance::AssessmentPublicationChecksumCache::MAX_SIDECARS
    fixture(cap + 1) do |directory, specs, transport|
      cache, = checksum_packet(directory, specs, transport)
      client = http(directory, ->(_url) { raise 'unexpected provider request' })
      with_limits('requests' => 0) do
        result = queue(directory, checksum_cache: cache).collect(client, specs)['baseline']
        assert(client.requests.zero? && client.receipts.size == cap)
        assert(result['publication_queue'].values_at('retained_checksum_publications', 'pending_publications') == [cap, 1])
      end
    end
  end

  test('a retained whole AAR checksum cannot satisfy a selected archive member') do
    whole_path = CompilerLibrariesTest.path('example/mixed/1/mixed-1.aar')
    member_path = CompilerLibrariesTest.path('example/mixed/1/mixed-1/classes.jar')
    member = 'classes'
    archive = CompilerLibrariesTest.aar([['classes.jar', member]])
    whole = pair(CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(whole_path => archive)))
    mixed = pair(CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(whole_path => archive, member_path => member)))
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      cache, = checksum_packet(directory, whole, ->(_url) { Digest::SHA256.hexdigest(archive) })
      calls = []
      client = http(directory, ->(url) { calls << url; archive })
      phases = queue(directory, checksum_cache: cache).collect(client, mixed)
      assert(calls.size == 1 && calls.first.end_with?('mixed-1.aar'))
      assert(phases.values.all? { |row| row.dig('coverage', 'verified_inputs') == 2 &&
        row.dig('publication_queue', 'retained_checksum_publications').zero? })
    end
  end

  test('HTTP per-response aggregate and cached limits preserve bounded reservations') do
    Dir.mktmpdir do |directory|
      client = Maintenance::AssessmentHTTP.new(directory, transport: ->(_url) { 'hello' }, max_total_bytes: 10)
      url = 'https://repo.maven.apache.org/maven2/example.jar'
      assert(client.get(url, json: false, max_bytes: 8) == 'hello' && client.charged_bytes == 5)
      reject('provider_response_size') { client.get(url, json: false, max_bytes: 4) }
      reject('provider_total_byte_budget') { client.get(url + '2', json: false, max_bytes: 8) }
      assert(client.requests == 1 && client.charged_bytes == 5)
      reject('provider_deadline') { client.get(url, seconds: 0) }
    end
  end

  test('automatic batches advance beyond the first 32 and deduplicate both phases') do
    fixture do |directory, specs, transport|
      client = http(directory, transport); result = queue(directory).collect(client, specs)
      assert(client.requests == 40)
      result.each_value do |row|
        assert(row['coverage']['verified_inputs'] == 40 && row['publication_queue']['batches'] == 2)
        assert(row['publication_queue']['state'] == 'exhausted' && !row['adoption_authorized'])
      end
    end
  end

  test('queued main and classified URLs stay distinct in verified and budget-paused references') do
    paths = { CompilerLibrariesTest.path => CompilerLibrariesTest::BODY,
      CompilerLibrariesTest.path('example/library/1.0/library-1.0-cinterop-utils.klib') => 'classified bytes' }
    specs = pair(CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(paths)))
    bodies = specs['baseline']['inputs'].to_h { |input| [input['lead']['url'], paths.fetch(input['path'])] }
    transport = ->(url) { Digest::SHA256.hexdigest(bodies.fetch(url.delete_suffix('.sha256'))) }
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory); client = http(directory, transport)
      rows = queue(directory).collect(client, specs)
      assert(client.requests == 2 && rows.values.all? { |row| row['coverage']['verified_inputs'] == 2 })
      assert(rows['baseline']['references'].find { |ref| ref['classifier'] }['classifier'] == 'cinterop-utils')
      with_limits('requests' => 0) do
        paused = MOD.new(path: File.join(directory, 'paused.json'), binding: binding).collect(http(directory, transport), specs)
        reference = paused['baseline']['references'].find { |ref| ref['classifier'] }
        assert(reference && reference['classifier'] == 'cinterop-utils' && reference['state'] == 'incomplete')
      end
    end
  end

  test('resume validates raw bodies and keeps original receipt dates without refetching finished publications') do
    fixture do |directory, specs, transport|
      first = queue(directory, batches: 1).collect(http(directory, transport), specs)
      assert(first['baseline']['coverage']['verified_inputs'] == 32 && first['baseline']['publication_queue']['pending_publications'] == 8)
      original = first['baseline']['references'].select { |row| row['state'] == 'collected' }
      client = http(directory, transport); resumed = queue(directory).collect(client, specs)
      assert(client.requests == 8 && resumed['baseline']['coverage']['verified_inputs'] == 40)
      assert(original.all? { |reference| resumed['baseline']['references'].include?(reference) })
      assert(resumed['candidate']['publication_queue']['charged_requests'] == 40)
    end
  end

  test('missing sidecars use bounded artifact bytes from the same registry') do
    fixture(2) do |directory, specs, transport|
      urls = []
      client = http(directory, lambda do |url|
        urls << url
        raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256')
        transport.call(url)
      end)
      result = queue(directory).collect(client, specs)['baseline']
      assert(client.requests == 4 && result['coverage']['verified_inputs'] == 2)
      assert(result['references'].all? { |row| row['authority'] == 'published_artifact_bytes' })
      assert(urls.each_slice(2).all? { |before, after| before == after + '.sha256' })
      assert(result['publication_queue']['charged_bytes'] < 9000)
    end
  end

  test('direct fallback uses the largest phase fingerprint and retains exact per-phase matches') do
    path = CompilerLibrariesTest.path
    candidate = 'candidate whole artifact'
    bodies = { 'baseline' => 'smaller', 'candidate' => candidate }
    specs = bodies.transform_values { |body| CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(path => body)) }
    url = Maintenance::AssessmentCompilerLibraries.publications(specs).first.first
    transport = lambda do |target|
      raise Maintenance::Failure, 'provider_http_404' if target == url + '.sha256'

      raise 'Unexpected artifact URL' unless target == url

      candidate
    end
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      with_limits('bytes' => 4096 + candidate.bytesize) do
        runner = queue(directory)
        phases = runner.collect(http(directory, transport), specs)
        assert(phases['candidate']['coverage']['verified_inputs'] == 1)
        assert(phases['baseline']['bindings'].first['state'] == 'compiler_library_published_bytes_differ')
        ledger = MOD.read(runner.path).fetch('ledger')
        assert(ledger.map { |entry| entry.values_at('limit', 'charged_bytes') } == [[4096, 4096], [candidate.bytesize, candidate.bytesize]])
      end
      runner = MOD.new(path: File.join(directory, 'resume.json'), binding: binding)
      runner.collect(http(directory, transport), specs)
      reseal(runner.path) { |data| data['ledger'].last['limit'] = 8 * 1024 * 1024 }
      offline = http(directory, ->(_url) { raise 'Unexpected network request' })
      assert(runner.collect(offline, specs)['candidate']['coverage']['verified_inputs'] == 1 && offline.requests.zero?)
      reseal(runner.path) { |data| data['ledger'].last['limit'] = candidate.bytesize + 1 }
      reject('invalid_publication_request_ledger') { runner.collect(offline, specs) }
      assert(offline.requests.zero?)
    end
  end

  test('whole-file captures beyond the body cap can use checksums and refuse direct fallback') do
    large = 'a' * (Maintenance::AssessmentCompilerLibraries::MAX_BODY + 1)
    fixture(1, overrides: { 0 => large }) do |directory, specs, transport|
      digest_body = http(directory, transport)
      result = queue(directory).collect(digest_body, specs)
      assert(digest_body.requests == 1 && result.values.all? { |row| row['coverage']['verified_inputs'] == 1 })

      missing = http(directory, lambda do |url|
        raise 'Unexpected artifact download' unless url.end_with?('.sha256')

        raise Maintenance::Failure, 'provider_http_404'
      end)
      recovery = MOD.new(path: File.join(directory, 'oversize.json'), binding: binding)
      phases = recovery.collect(missing, specs)
      gap = 'publication_whole_file_exceeds_body_limit'
      assert(missing.requests == 1 && missing.charged_bytes == 4096)
      assert(phases.values.all? { |row| row['gaps'].include?(gap) && row['coverage']['verified_inputs'].zero? })
      assert(Maintenance::AssessmentCompletion.provider_gap?(gap))

      offline = http(directory, ->(_url) { raise 'Unexpected request during recovery' })
      assert(recovery.collect(offline, specs)['baseline']['references'].first['reason'] == gap && offline.requests.zero?)
    end
  end

  test('direct fallback can match an in-bounds phase beside an oversized phase') do
    path = CompilerLibrariesTest.path
    exact = 'selected whole artifact'
    large = 'a' * (Maintenance::AssessmentCompilerLibraries::MAX_BODY + 1)
    specs = { 'baseline' => large, 'candidate' => exact }.transform_values do |body|
      CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(path => body))
    end
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      client = http(directory, lambda do |url|
        raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256')

        exact
      end)
      runner = queue(directory)
      phases = runner.collect(client, specs)
      assert(client.requests == 2 && MOD.read(runner.path)['ledger'].last['limit'] == exact.bytesize)
      assert(phases['candidate']['coverage']['verified_inputs'] == 1)
      assert(phases['baseline']['bindings'].first['state'] == 'compiler_library_published_bytes_differ')
    end
  end

  test('an oversized direct fallback is charged at the reserved size and earns no byte match') do
    fixture(1) do |directory, specs, _transport|
      client = http(directory, lambda do |url|
        raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256')

        'longer than the selected whole artifact'
      end)
      runner = queue(directory)
      phases = runner.collect(client, specs)
      limit = specs['baseline']['inputs'].first.dig('identity', 'bytes')
      ledger = MOD.read(runner.path).fetch('ledger')
      assert(ledger.last.values_at('state', 'limit', 'charged_bytes') == ['failure', limit, limit])
      assert(phases.values.all? { |row| row['coverage']['verified_inputs'].zero? && row['references'].first['reason'] == 'provider_response_size' })
      reseal(runner.path) { |data| data['ledger'].last['charged_bytes'] -= 1 }
      reject('invalid_publication_request_ledger') { runner.collect(http(directory, ->(_url) { raise 'Unexpected network request' }), specs) }
    end
  end

  test('an AAR member can match even when a selected whole archive has a smaller size') do
    archive = CompilerLibrariesTest.path('example/library/1.0/library-1.0.aar')
    member = CompilerLibrariesTest.path('example/library/1.0/library-1.0/classes.jar')
    bytes = CompilerLibrariesTest.aar([['classes.jar', 'selected classes']])
    spec = CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(archive => 'different whole archive', member => 'selected classes'))
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      client = http(directory, ->(url) { raise 'Unexpected checksum' if url.end_with?('.sha256'); bytes })
      runner = queue(directory)
      phases = runner.collect(client, pair(spec))
      ledger = MOD.read(runner.path).fetch('ledger')
      assert(ledger.size == 1 && ledger.first['limit'] == 8 * 1024 * 1024)
      assert(phases.values.all? { |row| row['bindings'].map { |input| input['state'] }.sort ==
        %w[compiler_library_published_bytes_differ published_aar_member_bytes_match] })
    end
  end

  def self.maplibre_fixture(member: 'classes.jar')
    artifact = 'org/maplibre/gl/android-sdk/13.3.0/android-sdk-13.3.0'
    classes = 'selected classes'
    body = CompilerLibrariesTest.aar([[member, classes], ['assets/padding', 'a' * (8 * 1024 * 1024)]])
    inputs = { CompilerLibrariesTest.path(artifact + '.aar') => body, CompilerLibrariesTest.path(artifact + '/classes.jar') => classes }
    [body, pair(CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(inputs)))]
  end

  test('the paired MapLibre archive and classes.jar share one exact bounded receipt including recovery') do
    body, specs = maplibre_fixture
    url = Maintenance::AssessmentCompilerLibraries.maplibre_archive_url
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      client = http(directory, ->(target) { assert(target == url); body })
      runner = queue(directory)
      phases = runner.collect(client, specs)
      ledger = MOD.read(runner.path).fetch('ledger')
      assert(client.requests == 1 && ledger.map { |row| row.values_at('limit', 'charged_bytes') } == [[body.bytesize, body.bytesize]])
      phases.each_value do |phase|
        assert(phase['coverage']['verified_inputs'] == 2 && phase['coverage']['verified_archive_matches'] == 2)
        assert(phase['bindings'].map { |input| input.fetch('reference_sha256') }.uniq.one?)
        assert(phase['references'].first.fetch('identity') == CompilerLibrariesTest.identity(body))
      end
      offline = http(directory, ->(_url) { raise 'Unexpected request on recovery' })
      replay = runner.collect(offline, specs)
      assert(offline.requests.zero? && replay['baseline']['bindings'] == phases['baseline']['bindings'])
    end
  end

  test('MapLibre refuses changed archive bytes, missing member bytes and excess response size') do
    body, specs = maplibre_fixture
    missing, missing_specs = maplibre_fixture(member: 'other.jar')
    changed = body.dup
    changed.setbyte(changed.bytesize / 2, 98)
    cases = [[specs, changed, 'compiler_library_published_bytes_differ', 0],
      [missing_specs, missing, 'library_aar_member_missing', 1], [specs, body + 'x', 'provider_response_size', 0]]
    cases.each do |inputs, response, reason, verified|
      Dir.mktmpdir do |directory|
        directory = File.realpath(directory)
        client = http(directory, ->(_url) { response })
        phases = queue(directory).collect(client, inputs)
        assert(client.requests == 1)
        assert(phases.values.all? { |phase| phase['coverage']['verified_inputs'] == verified && phase['gaps'].include?(reason) })
      end
    end
  end

  test('the larger MapLibre reservation requires paired fingerprints and aggregate headroom') do
    body, specs = maplibre_fixture
    libs = Maintenance::AssessmentCompilerLibraries
    url = libs.maplibre_archive_url
    difference = Marshal.load(Marshal.dump(specs))
    difference['candidate']['inputs'].find { |input| input.dig('lead', 'member') }['identity']['sha256'] = '0' * 64
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      client = http(directory, ->(_url) { body })
      with_limits('bytes' => body.bytesize - 1) do
        runner = MOD.new(path: File.join(directory, 'budget.json'), binding: binding)
        result = runner.collect(client, specs)['baseline']
        assert(client.requests.zero? && result['publication_queue']['pending_publications'] == 1)
        assert(result['publication_queue']['reason'] == 'publication_total_byte_budget')
      end
      phases = queue(directory).collect(client, difference)
      assert(client.requests == 1 && phases['baseline']['coverage']['verified_inputs'].zero?)
      assert(MOD.read(queue(directory).path)['ledger'].first['limit'] == libs::MAX_BODY)
      [url + '.sha256', url + '?variant=1', url.sub('13.3.0', '13.3.1'), url.sub('.aar', '-sources.aar')].each do |target|
        reject('invalid_provider_response_limit') { client.get(target, json: false, max_bytes: body.bytesize) }
      end
      reject('invalid_provider_response_limit') { client.fetch(url, { 'post' => true }, max_bytes: body.bytesize) }
      reject('invalid_provider_response_limit') { client.get(url, json: false, max_bytes: libs::MAPLIBRE_AAR_MAX + 1) }
      assert(client.requests == 1)
    end
  end

  test('an interrupted MapLibre acquisition keeps its single request reservation') do
    body, specs = maplibre_fixture
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      runner = queue(directory)
      begin
        runner.collect(http(directory, ->(_url) { raise Interrupt }), specs)
        raise 'expected interruption'
      rescue Interrupt
        ledger = MOD.read(runner.path).fetch('ledger')
        assert(ledger.map { |row| row.values_at('state', 'charged_bytes') } == [['reserved', body.bytesize]])
      end
      client = http(directory, ->(_url) { raise 'Unexpected transport' })
      phases = runner.collect(client, specs)
      assert(client.requests.zero? && phases.values.all? { |phase| phase['gaps'].include?('publication_maplibre_archive_attempt_unconfirmed') })
    end
  end

  def self.icu4j_fixture
    path = CompilerLibrariesTest.path('com/ibm/icu/icu4j/79.1/icu4j-79.1.jar')
    body = 'jar contents'.ljust(8 * 1024 * 1024 + 1, 'a')
    [body, pair(CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(path => body)))]
  end

  test('the paired ICU4J JAR uses one exact fallback after its unavailable sidecar and replays offline') do
    body, specs = icu4j_fixture
    libs = Maintenance::AssessmentCompilerLibraries
    url = libs.icu4j_jar_url
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      runner = queue(directory)
      client = http(directory, lambda do |target|
        raise Maintenance::Failure, 'provider_http_404' if target == url + '.sha256'

        assert(target == url)
        body
      end)
      phases = runner.collect(client, specs)
      ledger = MOD.read(runner.path).fetch('ledger')
      assert(client.requests == 2 && ledger.map { |row| row.values_at('url', 'limit', 'charged_bytes') } ==
        [[url + '.sha256', libs::MAX_CHECKSUM, libs::MAX_CHECKSUM], [url, body.bytesize, body.bytesize]])
      assert(phases.values.all? do |phase|
        phase['coverage'].values_at('verified_inputs', 'verified_archive_matches') == [1, 1] &&
          phase['references'].first.values_at('authority', 'identity') == ['published_artifact_bytes', CompilerLibrariesTest.identity(body)]
      end)
      assert(phases.values.map { |phase| phase['references'].first.fetch('receipt_sha256') }.uniq.one?)
      offline = http(directory, ->(_url) { raise 'Unexpected request on recovery' })
      replay = runner.collect(offline, specs)
      assert(offline.requests.zero? && replay.values.map { |phase| phase['bindings'] } == phases.values.map { |phase| phase['bindings'] })
    end
  end

  test('ICU4J uses an available checksum and only identical paired captures qualify for the larger fallback') do
    body, specs = icu4j_fixture
    libs = Maintenance::AssessmentCompilerLibraries
    url = libs.icu4j_jar_url
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      good = http(directory, ->(target) { assert(target == url + '.sha256'); Digest::SHA256.hexdigest(body) })
      phases = MOD.new(path: File.join(directory, 'available.json'), binding: binding).collect(good, specs)
      assert(good.requests == 1 && phases.values.all? { |phase| phase['references'].first['authority'] == 'published_sha256_sidecar' })

      specs['candidate']['inputs'].first['identity']['sha256'] = '0' * 64
      missing = http(directory, ->(target) { assert(target == url + '.sha256'); raise Maintenance::Failure, 'provider_http_404' })
      phases = queue(directory).collect(missing, specs)
      assert(missing.requests == 1 && phases.values.all? { |phase| phase['gaps'].include?('publication_whole_file_exceeds_body_limit') })

      [url + '.sha256', url + '?variant=1', url.sub('.jar', '-sources.jar'), url.sub('79.1', '79.2')].each do |target|
        reject('invalid_provider_response_limit') { missing.get(target, json: false, max_bytes: body.bytesize) }
      end
      reject('invalid_provider_response_limit') { missing.get(url, json: false, max_bytes: libs::ICU4J_JAR_MAX + 1) }
      reject('invalid_provider_response_limit') { missing.fetch(url, { 'post' => true }, max_bytes: body.bytesize) }
      assert(missing.requests == 1)
    end
  end

  test('ICU4J checks published bytes and preserves headroom and interrupted fallback charges') do
    body, specs = icu4j_fixture
    libs = Maintenance::AssessmentCompilerLibraries
    transport = ->(url) { raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256') }
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      with_limits('bytes' => libs::MAX_CHECKSUM + body.bytesize - 1) do
        runner = MOD.new(path: File.join(directory, 'budget.json'), binding: binding)
        client = http(directory, ->(url) { transport.call(url); raise 'Unexpected artifact request' })
        phases = runner.collect(client, specs)
        assert(client.requests == 1 && phases.values.all? { |phase| phase['publication_queue']['reason'] == 'publication_total_byte_budget' })
      end

      changed = http(directory, ->(url) { transport.call(url); 'x' + body.byteslice(1..) })
      runner = MOD.new(path: File.join(directory, 'changed.json'), binding: binding)
      phases = runner.collect(changed, specs)
      assert(changed.requests == 2 && phases.values.all? { |phase| phase['gaps'].include?('compiler_library_published_bytes_differ') })

      runner = queue(directory)
      begin
        runner.collect(http(directory, ->(url) { transport.call(url); raise Interrupt }), specs)
        raise 'expected interruption'
      rescue Interrupt
        ledger = MOD.read(runner.path).fetch('ledger')
        assert(ledger.last.values_at('state', 'charged_bytes') == ['reserved', body.bytesize])
      end
      offline = http(directory, ->(_url) { raise 'Unexpected repeated request' })
      phases = runner.collect(offline, specs)
      assert(offline.requests.zero? && phases.values.all? { |phase| phase['gaps'].include?('publication_icu4j_jar_attempt_unconfirmed') })
    end
  end

  def self.swift_exporter_fixture
    libs = Maintenance::AssessmentCompilerLibraries
    bodies = {}
    specs = libs::SWIFT_EXPORTER_JARS.to_h do |phase, jar|
      version = jar.fetch('version')
      artifact = "org/jetbrains/kotlin/swift-export-embeddable/#{version}/swift-export-embeddable-#{version}.jar"
      body = phase.ljust(jar.fetch('max_bytes'), 'e')
      bodies[libs.swift_exporter_jar_url(version)] = body
      [phase, CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(CompilerLibrariesTest.path(artifact) => body))]
    end
    [bodies, specs]
  end

  test('the two captured Swift exporter JARs have exact phase receipts within one normal batch') do
    bodies, specs = swift_exporter_fixture
    libs = Maintenance::AssessmentCompilerLibraries
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      runner = queue(directory)
      client = http(directory, lambda do |url|
        raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256')

        bodies.fetch(url)
      end)
      phases = runner.collect(client, specs)
      checkpoint = MOD.read(runner.path)
      expected = bodies.flat_map do |url, body|
        [[url + '.sha256', libs::MAX_CHECKSUM, libs::MAX_CHECKSUM], [url, body.bytesize, body.bytesize]]
      end
      assert(client.requests == 4 && checkpoint['ledger'].map { |row| row.values_at('url', 'limit', 'charged_bytes') }.sort == expected.sort)
      assert(checkpoint['batches'].one? && client.charged_bytes < MOD::LIMITS.fetch('batch_bytes'))
      phases.each do |phase, result|
        url = specs.fetch(phase).fetch('inputs').first.dig('lead', 'url')
        assert(result['coverage'].values_at('verified_inputs', 'verified_archive_matches') == [1, 1])
        assert(result['references'].one? && result['references'].first.values_at('url', 'authority', 'identity') ==
          [url, 'published_artifact_bytes', CompilerLibrariesTest.identity(bodies.fetch(url))])
      end
      assert(phases.values.map { |phase| phase['references'].first.fetch('receipt_sha256') }.uniq.size == 2)
      offline = http(directory, ->(_url) { raise 'Unexpected exporter request on recovery' })
      replay = runner.collect(offline, specs)
      assert(offline.requests.zero? && replay.values.map { |phase| phase['bindings'] } == phases.values.map { |phase| phase['bindings'] })
    end
  end

  test('Swift exporter fallbacks require both exact phase selections and refuse altered length or hash') do
    bodies, specs = swift_exporter_fixture
    libs = Maintenance::AssessmentCompilerLibraries
    baseline_url, candidate_url = bodies.keys
    assert(libs.swift_exporter_jar_fallbacks(specs.slice('baseline')).empty?)
    assert(libs.swift_exporter_jar_fallbacks(specs.merge('candidate' => specs.fetch('baseline'))).empty?)
    assert(libs.swift_exporter_jar_fallbacks('baseline' => specs.fetch('candidate'), 'candidate' => specs.fetch('baseline')).empty?)
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      client = http(directory, lambda do |url|
        raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256')

        body = bodies.fetch(url)
        url == baseline_url ? body.byteslice(1..) : 'x' + body.byteslice(1..)
      end)
      phases = queue(directory).collect(client, specs)
      assert(client.requests == 4 && phases.values.all? do |phase|
        phase['coverage']['verified_inputs'].zero? && phase['gaps'].include?('compiler_library_published_bytes_differ')
      end)
      [baseline_url + '.sha256', baseline_url + '?variant=1', baseline_url.sub('.jar', '-sources.jar'),
        candidate_url.sub('2.5.0', '2.5.1'), candidate_url.sub('swift-export-embeddable', 'kotlin-compiler-embeddable')].each do |url|
        reject('invalid_provider_response_limit') { client.get(url, json: false, max_bytes: bodies.fetch(baseline_url).bytesize) }
      end
      reject('invalid_provider_response_limit') { client.get(candidate_url, json: false, max_bytes: bodies.fetch(candidate_url).bytesize + 1) }
      assert(client.requests == 4)
    end
  end

  test('Swift exporter fallbacks preserve budget refusals and interrupted requests') do
    bodies, specs = swift_exporter_fixture
    transport = ->(url) { raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256') }
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      with_limits('bytes' => bodies.values.map(&:bytesize).min - 1) do
        runner = MOD.new(path: File.join(directory, 'budget.json'), binding: binding)
        client = http(directory, ->(url) { transport.call(url); raise 'Unexpected over-budget exporter request' })
        phases = runner.collect(client, specs)
        assert(client.requests == 2 && phases.values.all? { |phase| phase['publication_queue']['reason'] == 'publication_total_byte_budget' })
      end

      runner = queue(directory)
      interrupted = nil
      begin
        runner.collect(http(directory, lambda do |url|
          transport.call(url)
          interrupted = url
          raise Interrupt
        end), specs)
        raise 'expected interruption'
      rescue Interrupt
        ledger = MOD.read(runner.path).fetch('ledger')
        assert(ledger.last.values_at('url', 'state', 'charged_bytes') == [interrupted, 'reserved', bodies.fetch(interrupted).bytesize])
      end
      recovered = http(directory, lambda do |url|
        transport.call(url)
        assert(url != interrupted)
        bodies.fetch(url)
      end)
      phases = runner.collect(recovered, specs)
      assert(recovered.requests == 2 && phases.values.map { |phase| phase['coverage']['verified_inputs'] }.sort == [0, 1])
      assert(phases.values.any? { |phase| phase['gaps'].include?('publication_swift_exporter_jar_attempt_unconfirmed') })
    end
  end

  def self.range_headers(offset, length, total, etag)
    "HTTP/2 206 \r\nContent-Range: bytes #{offset}-#{offset + length - 1}/#{total}\r\nETag: #{etag}\r\nContent-Length: #{length}\r\n\r\n"
  end

  test('compiler Range GETs use curl byte caps and guard later chunks with the first strong ETag') do
    libs = Maintenance::AssessmentCompilerLibraries
    url = libs.kotlin_compiler_jar_url('2.5.0-RC')
    total = libs.compiler_jar_range_size(url)
    previous = Open3.method(:capture3)
    calls = []
    fixture_headers = method(:range_headers)
    Open3.define_singleton_method(:capture3) do |*args, **options|
      offset = calls.size * 2
      calls << options.fetch(:stdin_data).lines.map(&:chomp)
      raise 'Unexpected curl range transport' unless args[1] == '/usr/bin/curl' && args.last == url && args[args.index('--max-filesize') + 1] == '2'
      File.write(args[args.index('--dump-header') + 1], "HTTP/1.1 100 Continue\r\n\r\n" + fixture_headers.call(offset, 2, total, '"strong"'))
      ["ab\n206", '', Struct.new(:success?).new(true)]
    end
    Dir.mktmpdir do |directory|
      client = Maintenance::AssessmentHTTP.new(directory, max_requests: 2, max_total_bytes: 4, token: 'unused-token')
      _, first = client.compiler_jar_range(url, 0, 2)
      _, second = client.compiler_jar_range(url, 2, 2, etag: first.fetch('etag'))
      assert(first.values_at('offset', 'bytes', 'total_bytes', 'sha256') == [0, 2, total, Digest::SHA256.hexdigest('ab')])
      assert(first['request_sha256'] != second['request_sha256'] && client.requests == 2 && client.charged_bytes == 4)
      assert(calls.first.include?('Range: bytes=0-1') && calls.first.include?('Accept-Encoding: identity'))
      assert(calls.last.include?('Range: bytes=2-3') && calls.last.include?('If-Match: "strong"'))
      assert(calls.flatten.none? { |header| header.start_with?('Authorization:') })
      reject('provider_request_budget') { client.compiler_jar_range(url, 4, 2, etag: '"strong"') }
      assert(calls.size == 2 && Dir.empty?(directory))
    end
  ensure
    Open3.define_singleton_method(:capture3, previous)
  end

  test('compiler range verification rejects ignored ranges, ambiguous headers, object changes and invalid scope') do
    libs = Maintenance::AssessmentCompilerLibraries
    url = libs.kotlin_compiler_jar_url('2.5.0-RC')
    total = libs.compiler_jar_range_size(url)
    headers = range_headers(2, 2, total, '"expected"')
    cases = [
      ['ab', '200', headers, 'compiler_jar_range_http_200'],
      ['ab', '412', headers, 'compiler_jar_range_http_412'],
      ['ab', '206', headers.sub('"expected"', 'W/"weak"'), 'compiler_jar_range_etag_invalid'],
      ['ab', '206', headers.sub('"expected"', '"changed"'), 'compiler_jar_range_etag_changed'],
      ['ab', '206', headers.sub("ETag: \"expected\"", "ETag: \"expected\"\r\nETag: \"expected\""), 'compiler_jar_range_etag_invalid'],
      ['ab', '206', headers.sub('2-3', '0-1'), 'compiler_jar_range_bytes_invalid'],
      ['ab', '206', headers.sub(total.to_s, (total + 1).to_s), 'compiler_jar_range_bytes_invalid'],
      ['ab', '206', headers.sub('Content-Length:', "Content-Encoding: gzip\r\nContent-Length:"), 'compiler_jar_range_bytes_invalid'],
      ['a', '206', headers, 'compiler_jar_range_bytes_invalid'],
      ['ab', '206', headers.chomp, 'compiler_jar_range_headers_invalid']
    ]
    Dir.mktmpdir do |directory|
      cases.each do |body, status, response, reason|
        client = Maintenance::AssessmentHTTP.new(directory)
        client.define_singleton_method(:curl_request) { |*| [body, status, response] }
        reject(reason) { client.compiler_jar_range(url, 2, 2, etag: '"expected"') }
        assert(client.requests == 1 && client.charged_bytes == 2 && client.failures.last['reason'] == reason)
      end

      client = Maintenance::AssessmentHTTP.new(directory)
      client.define_singleton_method(:curl_request) { |*| raise 'Unexpected curl' }
      [url + '.sha256', url + '?variant=1', url.sub('.jar', '-sources.jar'), url.sub('2.5.0', '2.5.1')].each do |target|
        reject('invalid_compiler_jar_range') { client.compiler_jar_range(target, 0, 1) }
      end
      reject('invalid_compiler_jar_range') { client.compiler_jar_range(url, 0, Maintenance::AssessmentHTTP::MAX_BYTES + 1) }
      reject('invalid_compiler_jar_range') { client.compiler_jar_range(url, 1, 1) }
      reject('invalid_compiler_jar_range') { client.compiler_jar_range(url, total, 1, etag: '"expected"') }
      assert(client.requests.zero?)
    end
  end

  test('both compiler JAR hashes stream independently within the existing publication limits') do
    libs = Maintenance::AssessmentCompilerLibraries
    step = Maintenance::AssessmentHTTP::MAX_BYTES
    targets = libs::KOTLIN_COMPILER_JARS.to_h do |phase, jar|
      size = jar.fetch('bytes')
      hash = Digest::SHA256.new
      (0...size).step(step) { |offset| hash.update(phase[0] * [step, size - offset].min) }
      [phase, { 'url' => libs.kotlin_compiler_jar_url(jar.fetch('version')), 'identity' => { 'bytes' => size, 'sha256' => hash.hexdigest } }]
    end
    size = targets.values.sum { |target| target.dig('identity', 'bytes') }
    assert(size <= MOD::LIMITS.fetch('bytes') && targets.values.all? { |target| target.dig('identity', 'bytes') > MOD::LIMITS.fetch('batch_bytes') })
    Dir.mktmpdir do |directory|
      client = Maintenance::AssessmentHTTP.new(directory, max_requests: 16, max_total_bytes: size)
      fixture_headers = method(:range_headers)
      client.define_singleton_method(:curl_request) do |url, headers, _payload|
        phase, target = targets.find { |_, entry| entry['url'] == url }
        first, last = headers.find { |header| header.start_with?('Range:') }.scan(/\d+/).map(&:to_i)
        length = last - first + 1
        [phase[0] * length, '206', fixture_headers.call(first, length, target.dig('identity', 'bytes'), %Q("#{phase}"))]
      end
      with_limits('batches' => 3) do
        reject('compiler_jar_range_plan_over_budget') { MOD.collect_compiler_jar_ranges(client, targets) }
        assert(client.requests.zero?)
      end
      limited = Maintenance::AssessmentHTTP.new(directory, max_total_bytes: size - 1)
      reject('provider_total_byte_budget') { MOD.collect_compiler_jar_ranges(limited, targets) }
      assert(limited.requests.zero?)

      targets.fetch('candidate').fetch('identity')['sha256'] = '0' * 64
      phases = MOD.collect_compiler_jar_ranges(client, targets)
      assert(client.requests == 16 && client.charged_bytes == size)
      assert(phases.dig('baseline', 'archive_state') == 'published_library_archive_bytes_match')
      assert(phases.dig('candidate', 'reason') == 'compiler_jar_published_bytes_differ')
      phases.each_value do |result|
        receipts = result.fetch('range_receipts')
        assert(receipts.size == 8 && receipts.map { |receipt| receipt.fetch('etag') }.uniq.one?)
        assert(receipts.each_slice(4).all? { |batch| batch.sum { |receipt| receipt.fetch('bytes') } <= MOD::LIMITS.fetch('batch_bytes') })
      end
    end
  end

  test('prioritized Gradle compiler ranges verify both selected identities within the existing ledger') do
    component = Maintenance::AssessmentSelectedArchiveRanges::GRADLE_COMPILER
    size = Maintenance::AssessmentHTTP::MAX_BYTES + 1
    identity = { 'sha256' => Digest::SHA256.hexdigest('g' * size), 'bytes' => size }
    row = { 'component' => component, 'identity' => identity, 'build_selected' => true }
    claims = { 'baseline' => [row], 'candidate' => [row.dup] }
    Dir.mktmpdir do |raw|
      directory = File.realpath(raw)
      policy = 'd' * 64
      verifier = Maintenance::AssessmentSelectedArchiveRanges.new(directory, policy_sha256: policy, max_age_seconds: 3600)
      client = Maintenance::AssessmentHTTP.new(directory, max_requests: 3, max_total_bytes: size + Maintenance::AssessmentCompilerLibraries::MAX_CHECKSUM)
      headers_for = method(:range_headers)
      client.define_singleton_method(:curl_request) do |url, headers, _payload|
        next ['', '404', ''] if url.end_with?('.jar.sha256')

        first, last = headers.find { |header| header.start_with?('Range:') }.scan(/\d+/).map(&:to_i)
        length = last - first + 1
        ['g' * length, '206', headers_for.call(first, length, size, '"gradle"')]
      end
      different = claims.merge('candidate' => [row.merge('identity' => identity.merge('sha256' => '0' * 64))])
      assert(verifier.prioritize_gradle_compiler(client, different).nil? && client.requests.zero?)
      result = verifier.prioritize_gradle_compiler(client, claims)
      assert(result.values_at('state', 'provider_requests') == ['published_artifact_bytes_match', 2])
      assert(client.requests == 3 && client.charged_bytes == size + Maintenance::AssessmentCompilerLibraries::MAX_CHECKSUM)
      begin
        registry = ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL']
        ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'] = 'https://repo.invalid/maven2'
        assert(verifier.verify_packet_proof(directory, identity: identity) == result)
      ensure
        ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'] = registry
      end
      assert(verifier.prioritize_gradle_compiler(client, claims) == result && client.requests == 3)
      file = File.join(directory, Digest::SHA256.hexdigest('g') + '.body')
      File.binwrite(file, 'h')
      reject('selected_archive_range_chunk_changed') { verifier.verify_packet_proof(directory, identity: identity) }
    end
  end

  test('retained compiler chunks bind without requests and refuse stale or changed evidence') do
    libs = Maintenance::AssessmentCompilerLibraries
    limit = Maintenance::AssessmentHTTP::MAX_BYTES
    policy = 'c' * 64
    now = Time.now.utc
    Dir.mktmpdir do |root|
      root = File.realpath(root)
      store = File.join(root, '.maintenance/compiler-jar-ranges')
      origin = 'compiler-jar-ranges-fixture'
      directory = File.join(store, origin)
      FileUtils.mkdir_p(directory)
      phases = {}
      specs = libs::KOTLIN_COMPILER_JARS.to_h do |phase, jar|
        version, size = jar.values_at('version', 'bytes')
        url = libs.kotlin_compiler_jar_url(version)
        path = CompilerLibrariesTest.path("org/jetbrains/kotlin/kotlin-compiler-embeddable/#{version}/kotlin-compiler-embeddable-#{version}.jar")
        sum = Digest::SHA256.new
        etag = %Q("#{phase}")
        parts = (0...size).step(limit).map do |offset|
          length = [limit, size - offset].min
          body = phase[0] * length
          sha = Digest::SHA256.hexdigest(body)
          File.binwrite(File.join(directory, sha + '.body'), body)
          sum.update(body)
          { 'url' => url, 'offset' => offset, 'bytes' => length, 'total_bytes' => size, 'sha256' => sha, 'etag' => etag,
            'retrieved_at' => now.iso8601, 'request_sha256' => Maintenance.digest({ 'range' => "bytes=#{offset}-#{offset + length - 1}", 'if_match' => offset.zero? ? nil : etag }) }
        end
        identity = { 'sha256' => sum.hexdigest, 'bytes' => size }
        phases[phase] = { 'url' => url, 'input_path' => path, 'identity' => identity, 'observed' => identity, 'range_receipts' => parts, 'state' => 'published_library_bytes_match' }
        [phase, { 'state' => 'incomplete', 'inputs' => [{ 'path' => path, 'identity' => identity, 'lead' => libs.lead(path), 'state' => 'reference_lead', 'priority' => 0 }],
          'archives' => [{ 'identity' => identity, 'compiler_input_paths' => [path], 'claims' => [] }], 'capture_sha256' => 'a' * 64, 'invocations' => [], 'gaps' => [] }]
      end
      proof = { 'schema' => 1, 'scope' => 'retained_compiler_jar_range_proof', 'state' => 'compiler_jars_verified', 'chunks_retained' => true,
        'limits' => MOD::LIMITS, 'registry' => ENV.fetch('KOTLIN_DEFAULT_MAVEN_CENTRAL_URL', 'https://repo.maven.apache.org/maven2'), 'policy_sha256' => policy,
        'retained_packet_sha256' => 'b' * 64, 'transport_sha256' => Maintenance.file_sha('/usr/bin/curl'), 'phases' => phases,
        'provider_requests' => 16, 'charged_bytes' => phases.values.sum { |phase| phase.dig('identity', 'bytes') }, 'provider_failures' => [] }
      proof['sha256'] = Maintenance.digest(proof)
      Maintenance::RunStore.atomic(File.join(directory, 'result.json'), proof)
      Maintenance::RunStore.atomic(File.join(store, 'latest.json'), { 'directory' => origin, 'sha256' => proof.fetch('sha256') })

      run = lambda do |name, time, capture = specs|
        output = File.join(root, ".maintenance/release-assessments/#{name}/evidence")
        FileUtils.mkdir_p(output)
        client = http(output, lambda do |url|
          assert(url.end_with?('.sha256'))
          raise Maintenance::Failure, 'provider_http_404'
        end)
        runner = MOD.new(path: File.join(output, 'publication-queue.json'), binding: { 'policy_sha256' => policy }, now: -> { time })
        [runner.collect(client, capture), client]
      end

      results, client = run.call('valid', now + 1)
      assert(client.requests.zero? && client.charged_bytes.zero?)
      assert(results.values.all? { |result| result['coverage'].values_at('verified_inputs', 'verified_archive_matches') == [1, 1] })
      results, client = run.call('valid', now + 2)
      assert(client.requests.zero? && results.values.all? { |result| result.dig('publication_queue', 'retained_compiler_range_publications') == 2 })

      changed = Marshal.load(Marshal.dump(specs))
      changed['candidate']['inputs'].first['identity']['sha256'] = '0' * 64
      results, client = run.call('changed-selection', now + 2, changed)
      assert(client.requests == 2 && results.values.all? { |result| result['coverage']['verified_inputs'].zero? })

      results, client = run.call('stale', now + 86_401)
      assert(client.requests == 2 && results.values.all? { |result| result['coverage']['verified_inputs'].zero? })
      first = phases.fetch('baseline').fetch('range_receipts').first
      File.open(File.join(directory, first.fetch('sha256') + '.body'), 'r+b') { |stream| stream.write('!') }
      reject('compiler_jar_range_replay_chunk_changed') { run.call('valid', now + 2) }
      results, client = run.call('tampered', now + 2)
      assert(client.requests == 2 && results.values.all? { |result| result['coverage']['verified_inputs'].zero? })
    end
  end

  test('aggregate pressure admits one capture-sized AAR from both phase selections') do
    archive = CompilerLibrariesTest.path('example/library/1.0/library-1.0.aar')
    member = CompilerLibrariesTest.path('example/library/1.0/library-1.0/classes.jar')
    publisher = CompilerLibrariesTest.aar([['classes.jar', 'selected classes']])
    baseline = CompilerLibrariesTest.provenance(archive => 'older archive', member => 'selected classes')
    candidate = CompilerLibrariesTest.provenance(archive => publisher, member => 'selected classes')
    specs = { 'baseline' => CompilerLibrariesTest.spec(baseline), 'candidate' => CompilerLibrariesTest.spec(candidate) }
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      with_limits('bytes' => publisher.bytesize) do
        runner = queue(directory)
        client = http(directory, ->(url) { raise 'Unexpected checksum' if url.end_with?('.sha256'); publisher })
        phases = runner.collect(client, specs)
        ledger = MOD.read(runner.path).fetch('ledger')
        assert(client.requests == 1 && ledger.first.values_at('limit', 'charged_bytes') == [publisher.bytesize, publisher.bytesize])
        assert(phases['candidate']['coverage']['verified_inputs'] == 2 && phases['baseline']['coverage']['verified_inputs'] == 1)
        assert(phases['baseline']['bindings'].find { |row| row['path'] == archive }['state'] == 'compiler_library_published_bytes_differ')
        offline = http(directory, ->(_url) { raise 'Unexpected provider request' })
        assert(runner.collect(offline, specs)['candidate']['coverage']['verified_inputs'] == 2 && offline.requests.zero?)
        reseal(runner.path) { |data| data['ledger'].first['limit'] += 1 }
        reject('invalid_publication_request_ledger') { runner.collect(offline, specs) }
      end
      with_limits('bytes' => publisher.bytesize - 1) do
        runner = MOD.new(path: File.join(directory, 'pending.json'), binding: binding)
        client = http(directory, ->(_url) { raise 'Unexpected provider request' })
        phases = runner.collect(client, specs)
        assert(client.requests.zero? && runner.pending_count == 1)
        assert(phases.values.all? { |row| row['references'].first['reason'] == 'publication_total_byte_budget' })
      end
    end
  end

  test('an oversized response under an AAR size hint earns no matches or wider retry') do
    archive = CompilerLibrariesTest.path('example/library/1.0/library-1.0.aar')
    member = CompilerLibrariesTest.path('example/library/1.0/library-1.0/classes.jar')
    selected = 'small selected AAR'
    publisher = CompilerLibrariesTest.aar([['classes.jar', 'selected classes']])
    specs = pair(CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(archive => selected, member => 'selected classes')))
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      with_limits('bytes' => 4096) do
        runner = queue(directory)
        client = http(directory, ->(_url) { publisher })
        phases = runner.collect(client, specs)
        ledger = MOD.read(runner.path).fetch('ledger')
        assert(client.requests == 1 && ledger.first.values_at('state', 'limit', 'charged_bytes') == ['failure', selected.bytesize, selected.bytesize])
        assert(client.failures.last['reason'] == 'provider_response_size')
        assert(phases.values.all? do |phase|
          phase['coverage']['verified_inputs'].zero? && phase['references'].first['reason'] == MOD::ARCHIVE_HINT_REFUSAL
        end)
        offline = http(directory, ->(_url) { raise 'Unexpected wider retry' })
        replay = runner.collect(offline, specs)
        assert(offline.requests.zero? && replay['baseline']['references'].first['reason'] == MOD::ARCHIVE_HINT_REFUSAL)
      end
    end
  end

  test('a large archive refusal leaves room for smaller checksums in later batches') do
    paths = {
      CompilerLibrariesTest.path('example/a-archive/1/a-archive-1/classes.jar') => 'nested classes',
      CompilerLibrariesTest.path('example/b-library/1/b-library-1.jar') => 'first library',
      CompilerLibrariesTest.path('example/c-library/1/c-library-1.jar') => 'second library'
    }
    specs = pair(CompilerLibrariesTest.spec(CompilerLibrariesTest.provenance(paths)))
    groups = Maintenance::AssessmentCompilerLibraries.publications(specs)
    archive, first, second = groups.map(&:first)
    assert(archive.end_with?('a-archive-1.aar'))
    bodies = groups.to_h { |url, rows| [url + '.sha256', rows.first.fetch('identity').fetch('sha256')] }
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      calls = []
      client = http(directory, ->(url) { calls << url; bodies.fetch(url) })
      with_limits('bytes' => 8192, 'publications_per_batch' => 1) do
        runner = queue(directory)
        phases = runner.collect(client, specs)
        assert(calls == [first + '.sha256', second + '.sha256'] && runner.pending_count == 1)
        data = MOD.read(File.join(directory, 'publication-queue.json'))
        assert(data['ledger'].map { |entry| entry['url'] } == calls && data['finished'] == [first, second])
        assert(data['batches'].map { |batch| batch['attempted'] } == [[archive], [first], [second]])
        phases.each_value do |row|
          cost = row.fetch('publication_queue')
          assert(cost.values_at('reason', 'byte_deferred_publications', 'charged_requests', 'charged_bytes') ==
            ['publication_total_byte_budget', 1, 2, 128])
          assert(row['coverage']['verified_inputs'] == 2 && !row['adoption_authorized'])
          assert(row['references'].find { |ref| ref['url'] == archive }['reason'] == 'publication_total_byte_budget')
        end
      end
    end
  end

  test('compact checksum reservations advance both phases under aggregate byte pressure') do
    fixture(3) do |directory, specs, transport|
      with_limits('bytes' => MOD::COMPACT_CHECKSUM_BYTES + 2 * 64) do
        runner = queue(directory)
        client = http(directory, transport)
        phases = runner.collect(client, specs)
        assert(phases.values.all? { |row| row['coverage']['verified_inputs'] == 3 && !row['adoption_authorized'] })
        ledger = MOD.read(runner.path).fetch('ledger')
        assert(ledger.map { |entry| entry.values_at('limit', 'charged_bytes') } == [[MOD::COMPACT_CHECKSUM_BYTES, 64]] * 3)
        assert(client.requests == 3)
        offline = http(directory, ->(_url) { raise 'unexpected checksum request' })
        replay = runner.collect(offline, specs)
        assert(offline.requests.zero? && replay == phases)
      end

      with_limits('bytes' => MOD::COMPACT_CHECKSUM_BYTES - 1) do
        runner = MOD.new(path: File.join(directory, 'small.json'), binding: binding)
        client = http(directory, ->(_url) { raise 'unexpected checksum request' })
        phases = runner.collect(client, specs)
        assert(client.requests.zero? && phases['baseline'].dig('publication_queue', 'byte_deferred_publications') == 3)
      end
    end
  end

  test('an oversized compact checksum remains byte-deferred and does not retry on resume') do
    fixture(2) do |directory, specs, transport|
      urls = Maintenance::AssessmentCompilerLibraries.publications(specs).map(&:first)
      calls = []
      client = http(directory, lambda do |url|
        calls << url
        raise 'unexpected full artifact fallback' unless url.end_with?('.sha256')

        url == urls.first + '.sha256' ? 'x' * (MOD::COMPACT_CHECKSUM_BYTES + 1) : transport.call(url)
      end)
      with_limits('bytes' => 3 * MOD::COMPACT_CHECKSUM_BYTES) do
        runner = queue(directory)
        phases = runner.collect(client, specs)
        assert(calls == urls.map { |url| url + '.sha256' })
        data = MOD.read(runner.path)
        assert(data['ledger'].map { |entry| entry.values_at('state', 'charged_bytes') } ==
          [['failure', MOD::COMPACT_CHECKSUM_BYTES], ['success', 64]])
        assert(data['finished'] == [urls.last])
        assert(phases.values.all? { |row| row.dig('coverage', 'verified_inputs') == 1 &&
          row.dig('publication_queue', 'byte_deferred_publications') == 1 &&
          row['references'].any? { |ref| ref['url'] == urls.first && ref['reason'] == MOD::COMPACT_CHECKSUM_REFUSAL } })
        offline = http(directory, ->(_url) { raise 'unexpected compact checksum retry' })
        replay = runner.collect(offline, specs)
        assert(offline.requests.zero? && replay['baseline']['gaps'].include?(MOD::COMPACT_CHECKSUM_REFUSAL))
      end
    end
  end

  test('a checksum fallback byte refusal preserves its charge and the later request stop') do
    fixture(3, overrides: { 0 => 'a' * 8192 }) do |directory, specs, transport|
      urls = Maintenance::AssessmentCompilerLibraries.publications(specs).map(&:first)
      calls = []
      client = http(directory, lambda do |url|
        calls << url
        raise Maintenance::Failure, 'provider_http_404' if url == urls.first + '.sha256'

        transport.call(url)
      end)
      with_limits('bytes' => 8192, 'requests' => 2) do
        phases = queue(directory).collect(client, specs)
        assert(calls == urls.first(2).map { |url| url + '.sha256' })
        phases.each_value do |row|
          refs = row.fetch('references').to_h { |ref| [ref['url'], ref] }
          assert(refs[urls[0]]['reason'] == 'publication_total_byte_budget')
          assert(refs[urls[1]]['state'] == 'collected' && refs[urls[2]]['reason'] == 'publication_request_budget')
          assert(row['publication_queue'].values_at('reason', 'byte_deferred_publications', 'charged_bytes') ==
            ['publication_request_budget', 1, 4160])
        end
      end
    end
  end

  test('an interrupted request keeps its reservation and unfinished publication for recovery') do
    fixture(3) do |directory, specs, transport|
      calls = 0
      begin
        queue(directory).collect(http(directory, ->(url) { calls += 1; raise Interrupt if calls == 3; transport.call(url) }), specs)
        raise 'expected interruption'
      rescue Interrupt
        data = MOD.read(File.join(directory, 'publication-queue.json'))
        assert(data['finished'].size == 2 && data['ledger'].size == 3 && data['ledger'].last['state'] == 'reserved')
      end
      client = http(directory, transport); result = queue(directory).collect(client, specs)['baseline']
      assert(client.requests == 1 && result['coverage']['verified_inputs'] == 3 && result['publication_queue']['charged_requests'] == 4)
    end
  end

  test('context phase registry and source identity drift refuse before provider calls') do
    fixture(2) do |directory, specs, transport|
      queue(directory, batches: 1).collect(http(directory, transport), specs)
      client = http(directory, transport)
      changed = MOD.new(path: File.join(directory, 'publication-queue.json'), binding: binding.merge('source_sha256' => 'c' * 64))
      reject('publication_checkpoint_binding_mismatch') { changed.collect(client, specs) }
      changed_specs = Marshal.load(Marshal.dump(specs)); changed_specs['candidate']['gaps'] << 'new gap'
      reject('publication_checkpoint_binding_mismatch') { queue(directory).collect(client, changed_specs) }
      assert(client.requests.zero?)
    end
  end

  test('missing mutated or symlinked raw evidence earns no cached credit and makes no new request') do
    fixture(40) do |directory, specs, transport|
      queue(directory, batches: 1).collect(http(directory, transport), specs)
      data = MOD.read(File.join(directory, 'publication-queue.json')); receipt = data['responses'].values.first['receipt']
      file = File.join(directory, receipt['sha256'] + '.body'); original = File.binread(file)
      File.binwrite(file, 'f' * original.bytesize)
      client = http(directory, transport)
      reject('publication_body_changed') { queue(directory).collect(client, specs) }
      File.unlink(file); File.symlink('/etc/hosts', file)
      reject('publication_body_changed') { queue(directory).collect(client, specs) }
      assert(client.requests.zero?)
    end
  end

  test('future stale and expired evidence cannot gain a fresh resume deadline') do
    fixture(2) do |directory, specs, transport|
      # The HTTP client timestamps responses at acquisition. Keep the queue on
      # the same clock for that run, then advance from the saved evidence.
      initial = queue(directory)
      initial.collect(http(directory, transport), specs)
      checkpoint = MOD.read(initial.path)
      created_at = Time.iso8601(checkpoint.fetch('created_at'))
      latest_response = checkpoint.fetch('responses').values.map { |response| Time.iso8601(response.fetch('retrieved_at')) }.max
      expires_at = created_at + MOD::LIMITS.fetch('seconds')
      client = http(directory, transport)
      reject('publication_checkpoint_expired_or_future') { queue(directory, now: -> { expires_at }).collect(client, specs) }
      reject('publication_response_stale_or_future') { queue(directory, now: -> { latest_response + 2 }, max_age_seconds: 1).collect(client, specs) }
      reject('publication_checkpoint_expired_or_future') { queue(directory, now: -> { created_at - 2 }).collect(client, specs) }
      assert(client.requests.zero?)
    end
  end

  test('replacement after initial validation refuses before network without an unbounded read') do
    fixture(40) do |directory, specs, transport|
      queue(directory, batches: 1).collect(http(directory, transport), specs)
      data = MOD.read(File.join(directory, 'publication-queue.json'))
      receipt = data['responses'].values.first['receipt']; file = File.join(directory, receipt['sha256'] + '.body')
      client = http(directory, transport); resumed = queue(directory)
      resumed.define_singleton_method(:validate) do
        super()
        File.truncate(file, 64 * 1024 * 1024)
      end
      reject('publication_body_changed') { resumed.collect(client, specs) }
      assert(client.requests.zero?)
    end
  end

  test('the original outer assessment deadline also survives restart') do
    fixture(2) do |directory, specs, transport|
      context = binding.merge('assessment_deadline' => (Time.now.utc + 300).iso8601(6))
      deadline = Time.iso8601(context.fetch('assessment_deadline'))
      path = File.join(directory, 'publication-queue.json')
      MOD.new(path: path, binding: context).collect(http(directory, transport), specs)
      client = http(directory, transport)
      reject('publication_assessment_deadline') { MOD.new(path: path, binding: context, now: -> { deadline }).collect(client, specs) }
      assert(client.requests.zero?)
    end
  end

  test('stored progress flags cannot fabricate cached responses') do
    fixture(40) do |directory, specs, transport|
      queue(directory, batches: 1).collect(http(directory, transport), specs)
      file = File.join(directory, 'publication-queue.json')
      reseal(file) { |data| data['finished'] = Maintenance::AssessmentCompilerLibraries.publications(specs).map(&:first) }
      client = http(directory, transport)
      reject('publication_cached_response_missing') { queue(directory).collect(client, specs) }
      assert(client.requests.zero?)
    end
  end

  test('queue lease and unsafe checkpoint reject concurrent or unowned writes') do
    fixture(2) do |directory, specs, transport|
      lock = File.join(directory, 'publication-queue.json.lock')
      File.open(lock, File::RDWR | File::CREAT, 0o600) do |lease|
        lease.flock(File::LOCK_EX | File::LOCK_NB)
        reject('publication_queue_active') { queue(directory).collect(http(directory, transport), specs) }
      end
      File.symlink('/etc/hosts', File.join(directory, 'publication-queue.json'))
      reject('unsafe_publication_checkpoint') { queue(directory).collect(http(directory, transport), specs) }
    end
  end

  test('cumulative request and batch ceilings stay spent across resume') do
    with_limits('requests' => 3, 'publications_per_batch' => 2) do
      fixture(5) do |directory, specs, transport|
        result = queue(directory).collect(http(directory, transport), specs)['baseline']
        assert(result['publication_queue']['pending_publications'] == 2 && result['publication_queue']['charged_requests'] == 3)
        client = http(directory, transport); again = queue(directory).collect(client, specs)['baseline']
        assert(client.requests.zero? && again['publication_queue']['charged_requests'] == 3)
      end
    end
  end

  test('Retry-After persists across process restart without artifact fallback') do
    fixture(2) do |directory, specs, transport|
      client = nil
      client = http(directory, lambda do |url|
        client.failures << { 'url' => url, 'retry_after' => (Time.now.utc + 60).iso8601 }
        raise Maintenance::Failure, 'provider_http_429'
      end)
      result = queue(directory).collect(client, specs)['baseline']
      assert(client.requests == 1 && result['publication_queue']['pending_publications'] == 2)
      resumed = http(directory, transport); queue(directory).collect(resumed, specs)
      assert(resumed.requests.zero?)
    end
  end

  test('security keeps both advisory phases ahead of queue work and defers optional leads when paused') do
    fixture(3) do |directory, specs, transport|
      calls = []
      client = http(directory, lambda do |url, payload = nil|
        calls << url
        payload ? JSON.generate('results' => payload['queries'].map { {} }) : transport.call(url)
      end)
      inputs = specs.each_with_index.to_h do |(phase, specification), index|
        first = specification['inputs'].find { |input| input.dig('lead', 'component', 'name') == 'lib0' }
        claims = [{ 'component' => { 'group' => 'other', 'name' => 'optional', 'version' => '1' }, 'identity' => CompilerLibrariesTest.identity },
          { 'component' => first.dig('lead', 'component'), 'identity' => first.fetch('identity') }]
        [phase, { 'queries' => specification['inputs'].map { |input| Maintenance::AssessmentCompilerLibraries.query(input['lead']['component']) } + [{ 'commit' => (index.zero? ? 'a' : 'b') * 40 }],
          'origins' => {}, 'library_requirements' => specification, 'archive_claims' => claims }]
      end
      with_limits('publications_per_batch' => 1) do
        receipts = Maintenance::AssessmentSecurity.collect_pair(client, inputs, publication_queue: queue(directory, batches: 1))
        assert(calls.first(2).all? { |url| url.end_with?('querybatch') })
        assert(receipts.values.all? { |row| row['advisory_state'] == 'complete' && row['reasons'].include?('archive_references_deferred_for_publications') })
        assert(receipts.values.all? do |row|
          row.dig('byte_references', 'reused_compiler_publications') == 1 &&
            row.dig('byte_references', 'references', 0, 'state') == 'published_checksum_matches'
        end)
        assert(calls.none? { |url| url.include?('/optional/') })
      end
    end
  end

  test('owned recovery revalidates qualified source and phase files and produces only a scoped result') do
    fixture(3) do |directory, specs, transport|
      root = File.join(directory, 'repo'); FileUtils.mkdir_p(root)
      system('/usr/bin/git', '-C', root, 'init', '-q') || raise('fixture git init failed')
      File.write(File.join(root, '.gitignore'), ".maintenance/\n")
      File.write(File.join(root, 'maintenance-policy.json'), JSON.generate('release_evidence_max_age_hours' => 24))
      context = MOD.source_binding(root)
      id = 'a' * 32; prefix = '.maintenance/runs-release-assessment/' + id
      qualification = { 'state' => 'checks_passed', 'binding' => context.slice('source_sha256', 'git') }
      FileUtils.mkdir_p(File.dirname(File.join(root, prefix)))
      Maintenance::RunStore.atomic(File.join(root, prefix + '.result.json'), qualification)
      context['qualification_result'] = { 'file' => prefix + '.result.json', 'sha256' => Maintenance.file_sha(File.join(root, prefix + '.result.json')) }
      context['phase_provenance'] = {}
      specs = specs.to_h do |phase, _spec|
        paths = 3.times.to_h { |i| [CompilerLibrariesTest.path("example/lib#{i}/1/lib#{i}-1.jar"), "unique body #{i}"] }
        data = CompilerLibrariesTest.provenance(paths)
        file = prefix + '/steps/' + phase + '-toolchain-mobile/assessment-provenance.json'
        FileUtils.mkdir_p(File.dirname(File.join(root, file)))
        Maintenance::RunStore.atomic(File.join(root, file), data)
        context['phase_provenance'][phase] = { 'file' => file, 'sha256' => Maintenance.file_sha(File.join(root, file)) }
        [phase, Maintenance::AssessmentCompilerLibraries.requirements(data)]
      end
      evidence = File.join(root, '.maintenance/release-assessments', 'b' * 32, 'evidence'); FileUtils.mkdir_p(evidence)
      path = File.join(evidence, 'publication-queue.json')
      with_limits('publications_per_batch' => 1) do
        MOD.new(path: path, binding: context, batches: 1).collect(http(evidence, transport), specs)
        client = http(evidence, transport); result = MOD.resume(root, path, http: client)
        assert(client.requests == 2 && result['state'] == 'incomplete' && !result['assessment_prerequisite_complete'])
        assert(result['scope'] == 'publication_recovery_not_full_assessment_or_advisory_renewal')
        original = File.binread(File.join(root, prefix + '.result.json'))
        File.write(File.join(root, 'authored.txt'), 'source changed')
        blocked = http(evidence, transport)
        reject('publication_resume_source_changed') { MOD.resume(root, path, http: blocked) }
        assert(blocked.requests.zero? && original == File.binread(File.join(root, prefix + '.result.json')))
      end
    end
  end

  test('owned recovery uses the bound compiler traces for directory producers and refuses trace drift') do
    CompilerClasspathsTest.fixture do |roots|
      CompilerClasspathsTest.write_android_output(roots)
      raw = CompilerClasspathsTest.android_output_traces
      library = CompilerLibrariesTest.path
      file = File.join(roots.fetch('{home}'), library.delete_prefix('{home}/'))
      FileUtils.mkdir_p(File.dirname(file))
      File.binwrite(file, CompilerLibrariesTest::BODY)
      arguments = CompilerClasspathsTest.spans(raw, 1).first.fetch('attributes').find { |entry| entry['key'] == 'compiler-args' }
      arguments.dig('value', 'arrayValue', 'values').first['stringValue'] += ':' + library
      owners = CompilerClasspathsTest.local_capture(raw, roots)
      provenance = { 'owner_inputs' => owners, 'archives' => [] }
      classpaths = Maintenance::AssessmentClasspaths.analyze(owners, [], traces: raw)
      specs = pair(Maintenance::AssessmentCompilerLibraries.requirements(provenance, classpaths: classpaths))
      root = File.realpath(roots.fetch('{work}'))
      system('/usr/bin/git', '-C', root, 'init', '-q') || raise('fixture git init failed')
      File.write(File.join(root, '.gitignore'), ".maintenance/\n")
      File.write(File.join(root, 'maintenance-policy.json'), JSON.generate('release_evidence_max_age_hours' => 24))
      binding = MOD.source_binding(root)
      prefix = '.maintenance/runs-release-assessment/' + ('a' * 32)
      binding['phase_provenance'] = {}; binding['phase_compiler_traces'] = {}
      specs.each_key do |phase|
        control = prefix + '/steps/' + phase + '-toolchain-mobile/'
        FileUtils.mkdir_p(File.join(root, control))
        { 'phase_provenance' => ['assessment-provenance.json', provenance], 'phase_compiler_traces' => ['compiler-traces.json', raw] }.each do |key, (name, body)|
          file = control + name
          Maintenance::RunStore.atomic(File.join(root, file), body)
          binding[key][phase] = { 'file' => file, 'sha256' => Maintenance.file_sha(File.join(root, file)) }
        end
      end
      result = prefix + '.result.json'
      Maintenance::RunStore.atomic(File.join(root, result), { 'state' => 'checks_passed', 'binding' => binding.slice('source_sha256', 'git') })
      binding['qualification_result'] = { 'file' => result, 'sha256' => Maintenance.file_sha(File.join(root, result)) }
      directory = File.join(root, '.maintenance/release-assessments', 'b' * 32, 'evidence')
      FileUtils.mkdir_p(directory)
      path = File.join(directory, 'publication-queue.json')
      first = http(directory, ->(_url) { CompilerLibrariesTest.identity.fetch('sha256') })
      MOD.new(path: path, binding: binding).collect(first, specs)
      assert(first.requests == 1)
      offline = http(directory, ->(_url) { raise 'Unexpected provider request' })
      replay = MOD.resume(root, path, http: offline)
      assert(replay['phases'].values.all? { |phase| phase.dig('coverage', 'android_output_directory_producer_observations') == 1 })
      trace = binding['phase_compiler_traces']['baseline'].fetch('file')
      original = File.binread(File.join(root, trace))
      File.write(File.join(root, trace), '[]')
      reject('publication_qualification_changed') { MOD.resume(root, path, http: offline) }
      File.binwrite(File.join(root, trace), original)
      reseal(path) { |data| data['binding']['phase_compiler_traces']['baseline'] = binding['phase_compiler_traces']['candidate'] }
      reject('publication_phase_path_mismatch') { MOD.resume(root, path, http: offline) }
      reseal(path) { |data| data['binding']['phase_compiler_traces'].delete('baseline') }
      reject('publication_resume_phase_coverage') { MOD.resume(root, path, http: offline) }
      assert(offline.requests.zero?)
    end
  end

  if $PROGRAM_NAME == __FILE__
    failures = 0
    @tests.each do |name, block|
      block.call; puts "PASS #{name}"
    rescue StandardError => error
      failures += 1; warn "FAIL #{name}: #{error.message}\n#{error.backtrace.first(3).join("\n")}"
    end
    puts "#{@tests.size} publication-queue contracts, #{failures} failures"
    exit(failures.zero? ? 0 : 1)
  end
end
