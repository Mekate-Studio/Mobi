# frozen_string_literal: true

require_relative 'assessment_cli'
require_relative 'lib/assessment_packet'
require_relative 'lib/assessment_adoption_preview'
require_relative 'lib/assessment_live_apply'
require_relative 'lib/assessment_metro_attestations'
require_relative 'lib/assessment_rollback_rehearsal'
require_relative 'lib/assessment_clocks_rehearsal'
require_relative 'lib/assessment_kotlin_artifact_replay'
require_relative 'lib/assessment_security'
require_relative 'assessment_check'
require_relative 'test_build_inputs'
require 'tmpdir'

module ReleaseAssessmentTest
  @tests = []
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value); raise 'assertion failed' unless value; end
  def self.reject(reason)
    yield
    raise 'expected refusal'
  rescue Maintenance::Failure => error
    assert(error.message.include?(reason))
  end
  NOW = Time.utc(2026, 11, 22)
  def self.checksum_inputs(claims)
    %w[baseline candidate].each_with_index.to_h do |phase, index|
      [phase, { 'queries' => [{ 'commit' => (index.zero? ? 'a' : 'b') * 40 }], 'origins' => {}, 'archive_claims' => claims.fetch(phase) }]
    end
  end

  def self.checksum_claim(hash = 'a', name = 'api')
    { 'component' => { 'group' => 'example', 'name' => name, 'version' => '1' }, 'identity' => { 'sha256' => hash * 64, 'bytes' => 100 } }
  end

  def self.release(version, **options)
    { 'id' => Digest::SHA256.hexdigest(version)[0, 12].to_i(16) + 1,
      'tag_name' => 'v' + version, 'draft' => false, 'prerelease' => false, 'published_at' => (NOW - 10 * 86_400).iso8601,
      'body' => 'Fix API cancellation handling', 'html_url' => 'https://github.com/example/owner/releases/tag/v' + version }.merge(options.transform_keys(&:to_s))
  end
  def self.http(&transport)
    Dir.mktmpdir('mobi-assessment-contract-') do |dir|
      yield_http = Maintenance::AssessmentHTTP.new(dir, transport: transport)
      yield_http
    end
  end
  def self.catalog(pages, count: 4)
    transport = Object.new
    transport.define_singleton_method(:get) do |url|
      page = pages.fetch(url[/page=(\d+)\z/, 1].to_i - 1)
      page.size < 100 ? page + [ReleaseAssessmentTest.release('1.0.0')] : page
    end
    Maintenance::AssessmentCatalog.collect(transport, 'example/owner', '1.0.0', now: NOW, pages: count)
  end

  test('scheduled Metro provenance replays exact receipts and keeps missing, stale or changed evidence open') do
    adopted = Maintenance::AssessmentAdoptedMetro
    archives = Maintenance::AssessmentMetroArchives
    api, repository = adopted::API, adopted::HISTORY::REPOSITORY
    version, commit, tree = '1.5.0', 'b' * 40, 'c' * 40
    digest = 'a' * 64
    paths = {
      "#{api}/releases/tags/#{version}" => release(version, tag_name: version, assets: [],
        html_url: "https://github.com/#{repository}/releases/tag/#{version}").merge('id' => 42),
      "#{api}/git/ref/tags/#{version}" => { 'ref' => "refs/tags/#{version}", 'url' => "#{api}/git/refs/tags/#{version}",
        'object' => { 'sha' => commit, 'type' => 'commit' } },
      "#{api}/git/commits/#{commit}" => { 'sha' => commit, 'html_url' => "https://github.com/#{repository}/commit/#{commit}",
        'tree' => { 'sha' => tree, 'url' => "#{api}/git/trees/#{tree}" } },
      archives.artifact_url('compiler', version, 'module') => {
        'formatVersion' => '1.1', 'component' => { 'group' => 'dev.zacsweers.metro', 'module' => 'compiler', 'version' => version,
          'attributes' => { 'org.gradle.status' => 'release' } }, 'variants' => [
            { 'name' => 'runtime', 'files' => [{ 'url' => "compiler-#{version}.jar", 'sha256' => digest, 'size' => 123 }] }
          ] },
      "#{api}/releases/42/assets?per_page=100&page=1" => [],
      "#{api}/actions/runs?head_sha=#{commit}&per_page=100&page=1" => { 'total_count' => 1,
        'workflow_runs' => [{ 'id' => 43, 'head_sha' => commit, 'repository' => { 'full_name' => repository }, 'path' => '.github/workflows/docs.yml' }] },
      "#{api}/actions/runs/43/artifacts?per_page=100&page=1" => { 'total_count' => 0, 'artifacts' => [] },
      "#{api}/actions/runs/43/jobs?filter=all&per_page=100&page=1" => { 'total_count' => 1,
        'jobs' => [{ 'id' => 44, 'run_id' => 43, 'head_sha' => commit }] }
    }
    transport = ->(url) { JSON.generate(paths.fetch(url) { raise Maintenance::Failure, 'provider_http_404' }) }
    Dir.mktmpdir do |dir|
      new_http = -> { Maintenance::AssessmentHTTP.new(dir, transport: transport, max_requests: 384) }
      http = new_http.call
      now = Time.now.utc
      status, cache = adopted.refresh(http, version, nil, now: now, max_age: 86_400)
      assert(status.values_at('state', 'compiler_sha256', 'commit', 'receipt_state') ==
        ['publisher_provenance_unavailable', digest, commit, 'refreshed'])
      assert(status.dig('build_records', 0, 'jobs') == [44] && http.requests == 8)
      now = Time.now.utc
      reused = new_http.call
      assert(adopted.refresh(reused, version, cache, now: now + 1, max_age: 86_400).first['receipt_state'] == 'reused')
      assert(reused.requests.zero?)

      stale = new_http.call
      stale_now = now + 86_401
      assert(adopted.refresh(stale, version, cache, now: stale_now, max_age: 86_400).first['receipt_state'] == 'refreshed')
      assert(stale.requests == 8)

      changed = Marshal.load(Marshal.dump(cache))
      changed['responses'].values.first['body'] << ' '
      assert(adopted.rederive(version, changed, now: now + 1).nil?)
      assert(adopted.refresh(new_http.call, version, changed, now: now + 1, max_age: 86_400).first['receipt_state'] == 'refreshed')

      path = "#{api}/actions/runs/43/artifacts?per_page=100&page=1"
      paths[path] = { 'total_count' => 1, 'artifacts' => [{ 'id' => 45, 'name' => 'compiler-provenance' }] }
      possible, = adopted.refresh(new_http.call, version, nil, now: now, max_age: 86_400)
      assert(possible['state'] == 'publisher_evidence_requires_verification' &&
        possible.dig('build_records', 0, 'provenance_artifact_ids') == [45])

      paths.fetch(archives.artifact_url('compiler', version, 'module')).dig('variants', 0, 'files', 0)['sha256'] = 'e' * 64
      status, retained = adopted.refresh(new_http.call, version, cache, now: stale_now, max_age: 86_400)
      assert(status.values_at('state', 'reason') == %w[publisher_check_incomplete publisher_identity_changed] && retained == cache)

      paths.delete("#{api}/releases/42/assets?per_page=100&page=1")
      status, retained = adopted.refresh(new_http.call, version, cache, now: stale_now, max_age: 86_400)
      assert(status.values_at('state', 'reason', 'last_checked_at') ==
        ['publisher_check_incomplete', 'provider_http_404', cache.dig('observation', 'checked_at')] && retained == cache)
      budget = Maintenance::AssessmentHTTP.new(dir, transport: transport, max_requests: 1)
      assert(adopted.refresh(budget, version, nil, now: now, max_age: 86_400).first['state'] == 'publisher_check_incomplete')
      assert(budget.requests == 1)
    end
  end

  test('Metro compatibility binds the exact Kotlin row and inclusive Metro range') do
    metro = Maintenance::AssessmentMetroHistory
    doc = { 'body_sha256' => 'a' * 64, 'body' => <<~MARKDOWN }
      | Kotlin version | Metro versions (inclusive) | Notes |
      | --- | --- | --- |
      | 2.4.20 | 1.2.0 - | |
      | 2.5.0-Beta2 | 1.5.0 - | |
      | 2.5.0-dev-10106 | 1.4.5 - [1.4.5] | |

      ## Tested Versions

      | Kotlin Version |
      | --- |
      | 2.4.20 |
      | 2.5.0-Beta2 |
    MARKDOWN
    assert(metro.compatibility_row(doc, '1.4.5', '2.4.20').values_at('state', 'listed_in_ci_tested_versions') ==
      ['publisher_documented', true])
    assert(metro.compatibility_row(doc, '1.5.0', '2.5.0-Beta2')['state'] == 'publisher_documented')
    assert(metro.compatibility_row(doc, '1.5.0', '2.5.0').values_at('state', 'listed_in_ci_tested_versions') ==
      ['publisher_pair_unproven', false])
    assert(metro.compatibility_row(doc, '1.4.5', '2.5.0-Beta2')['state'] == 'publisher_pair_unproven')
    assert(metro.compatibility_row(doc, '1.5.0', '2.5.0-dev-10106')['state'] == 'publisher_pair_unproven')
  end

  test('Metro archive checks bind exact module metadata and retained selected bytes') do
    metro = Maintenance::AssessmentMetroArchives
    version = '1.5.0'
    name = "runtime-jvm-#{version}.jar"
    body = "PK\x03\x04example".b
    checksum = Digest::SHA256.hexdigest(body)
    spec = { 'url' => name, 'size' => body.bytesize, 'sha256' => checksum }
    component = { 'group' => 'dev.zacsweers.metro', 'module' => 'runtime', 'version' => version,
      'url' => "../../runtime/#{version}/runtime-#{version}.module", 'attributes' => { 'org.gradle.status' => 'release' } }
    variants = [{ 'name' => 'jvmApiElements-published', 'files' => [spec] }]
    inputs = {
      metro.artifact_url('runtime-jvm', version, 'module') => JSON.generate('formatVersion' => '1.1', 'component' => component, 'variants' => variants),
      metro.artifact_url('runtime-jvm', version, 'jar') => body
    }
    client = Object.new
    client.define_singleton_method(:get) { |url, **| inputs.fetch(url) }
    metadata = metro.metadata(client, 'runtime-jvm', version)
    archive = metro.archive(client, metadata, 'runtime-jvm', version, 'jar')
    assert(archive.values_at('bytes', 'sha256') == [body.bytesize, checksum])
    inputs[archive.fetch('url')] = body.sub('example', 'changed')
    reject('historical_metro_archive_bytes_mismatch') { metro.archive(client, metadata, 'runtime-jvm', version, 'jar') }

    identity = archive.slice('bytes', 'sha256')
    retained = { 'metro' => version, 'compiler_identity' => identity,
      'platforms' => { 'android' => { 'runtime' => 'runtime-jvm', 'runtime_identity' => identity } } }
    archives = { version => { 'archives' => { 'compiler' => archive, 'runtime-jvm' => archive } } }
    assert(metro.bind_mobi!(retained, archives)['state'] == 'retained_mobi_checks_and_selected_archives_verified')
    retained['platforms']['android']['runtime_identity'] = identity.merge('sha256' => '0' * 64)
    reject('differ from the publisher archives') { metro.bind_mobi!(retained, archives) }
  end

  test('Metro attestation lookup distinguishes absence, provider failure and wrong publisher evidence') do
    stage = Maintenance::AssessmentMetroAttestations
    metro = Maintenance::AssessmentMetroHistory
    compiler = { 'sha256' => 'a' * 64, 'source_ref' => 'refs/tags/1.5.0', 'source_commit' => metro::COMMITS.last }
    bundle = { 'dsseEnvelope' => {}, 'verificationMaterial' => {} }
    listing_url = stage.lookup_url(compiler)
    bodies = { listing_url => '{"attestations":[]}', metro::API => { 'id' => 42, 'full_name' => metro::REPOSITORY } }
    reader = Object.new
    reader.define_singleton_method(:get) { |url, **| bodies.fetch(url) }
    refuse_unseen = ->(*) { raise 'Unexpected signature verification' }
    assert(stage.lookup(reader, compiler, refuse_unseen)['state'] == 'no_publisher_attestation_listed')
    bodies[listing_url] = JSON.generate('attestations' => [{ 'repository_id' => 41, 'bundle' => bundle }])
    assert(stage.lookup(reader, compiler, refuse_unseen)['state'] == 'publisher_repository_mismatch')
    bodies[listing_url] = JSON.generate('attestations' => [{ 'repository_id' => 42, 'bundle' => bundle }] * (stage::MAX_ENTRIES + 1))
    assert(stage.lookup(reader, compiler, refuse_unseen)['state'] == 'lookup_limit_exceeded')
    bodies[listing_url] = JSON.generate('attestations' => [{ 'repository_id' => 42, 'bundle' => bundle }])
    approved = ->(entry, bundles, id) do
      assert(bundles == [bundle] && id == 42)
      args = stage.verification_args('/local/gh', '/local/artifact', '/local/bundle', '/local/root', entry)
      assert(args[args.index('--source-ref') + 1] == entry.fetch('source_ref'))
      assert(args[args.index('--source-digest') + 1] == entry.fetch('source_commit'))
      assert(args[args.index('--repo') + 1] == metro::REPOSITORY && args[args.index('--signer-repo') + 1] == metro::REPOSITORY)
      entry == compiler ? 'verified' : 'attestation_verification_refused'
    end
    assert(stage.lookup(reader, compiler, approved)['state'] == 'verified')
    earlier = compiler.merge('source_ref' => 'refs/tags/1.4.5', 'source_commit' => metro::COMMITS.first)
    assert(stage.lookup(reader, earlier, approved)['state'] == 'attestation_verification_refused')
    invalid = Object.new
    invalid.define_singleton_method(:get) { |*, **| raise Maintenance::Failure, 'provider_http_404' }
    assert(stage.evaluate(invalid, [compiler], refuse_unseen).first.values_at('state', 'reason') == %w[evidence_unavailable provider_http_404])
    invalid.define_singleton_method(:get) { |*, **| raise Maintenance::Failure, 'provider_network_failure' }
    assert(stage.evaluate(invalid, [compiler, earlier], refuse_unseen).map { |entry| entry['state'] } == ['provider_retry_required'])
  end

  test('Attestation delivery binds its signed request without exposing the signed query') do
    delivery = Maintenance::AssessmentAttestationDelivery
    path = 'https://tmaproduction.blob.core.windows.net/attestations/42/2026/10/26/123.json.sn'
    first = path + '?sv=1&sig=controlled%2Bfixture'
    public_uri, request = delivery.request(first, 42)
    assert(public_uri == path && request == { 'signed_url_sha256' => Digest::SHA256.hexdigest(first) })
    reject('location_unbound') { delivery.request(first, 43) }
    reject('location_unbound') { delivery.request(first.sub('tmaproduction.blob.core.windows.net', 'example.invalid'), 42) }
    reject('location_unbound') { delivery.request(first + '&sig=duplicate', 42) }
  end

  test('Metro assessment preserves unavailable attestations and blocks only when policy requires them') do
    gate = Maintenance::AssessmentMetroGate
    versions = Maintenance::AssessmentMetroHistory::VERSIONS
    releases = versions.to_h { |version| [version, {}] }
    archives = versions.to_h do |version|
      artifacts = Maintenance::AssessmentMetroArchives::FILES.keys.to_h do |artifact|
        [artifact, { 'sha256' => Digest::SHA256.hexdigest(artifact + version), 'bytes' => 42 }]
      end
      [version, { 'tag' => version, 'release_commit' => 'a' * 40, 'archives' => artifacts }]
    end
    provider = Object.new
    provider.define_singleton_method(:get) { |*, **| raise Maintenance::Failure, 'provider_http_404' }
    optional = gate.assess(provider, releases, nil, nil, policy: {}, archives: archives)
    required = gate.assess(provider, releases, nil, nil, policy: { gate::POLICY => true }, archives: archives)
    assert(optional.values_at('state', 'attestation_state', 'gaps') == ['complete', 'open', []])
    assert(required.values_at('state', 'attestation_state', 'gaps') == ['incomplete', 'open', [gate::BLOCKER]])
    assert(optional['attestations'] == required['attestations'] && optional['attestations'].size == 10)
    assert(gate.decision(optional).nil? && gate.decision(required)['reason'] == gate::BLOCKER)
    assert(required['policy_outcomes'] == { 'optional' => 'eligible_for_next_stage', 'required' => 'blocked' })
  end

  test('Toolchain inventory distinguishes published prereleases from Maven-only leads and incomplete listings') do
    owner = Maintenance::AssessmentToolchainPublications
    published = [
      release('1.0.0', 'html_url' => owner::SOURCE + '/releases/tag/v1.0.0'),
      release('1.1.0-RC1', prerelease: true, 'html_url' => owner::SOURCE + '/releases/tag/v1.1.0-RC1')
    ]
    refs = published.each_with_index.map do |record, index|
      { 'name' => record.fetch('tag_name'), 'object_sha' => (index + 1).to_s * 40 }
    end
    tags = Maintenance::AssessmentReleaseIdentity.tag_groups(refs)
    maven = { 'versions' => %w[1.0.0 1.1.0-RC1 1.1.0-dev-10], 'complete' => true, 'sha256' => 'b' * 64 }
    coverage = owner.channel_coverage(published, maven, tags, 'a' * 64, now: NOW)
    prerelease = coverage.fetch('channels').fetch('prerelease')
    assert(prerelease.values_at('github_publications', 'github_publications_with_advertised_tags', 'maven_versions', 'maven_only_versions') == [1, 1, 2, 1])
    assert(prerelease['maven_only_state'] == 'publication_unavailable')
    assert(coverage.fetch('gaps') == ['toolchain_maven_only_release_publication_unavailable'])

    incomplete = owner.channel_coverage(nil, maven, tags, 'a' * 64, now: NOW)
    assert(incomplete.fetch('gaps').include?('toolchain_github_listing_incomplete'))
    assert(incomplete.dig('channels', 'prerelease', 'maven_only_state') == 'unknown')
    assert(incomplete.dig('channels', 'prerelease', 'maven_only_versions').nil?)
  end

  test('historical Toolchain build requires complete catalog evidence and one exact Maven entry') do
    version = '0.14.0-dev-4632'
    owner = Maintenance::AssessmentToolchainCatalog
    catalog = { 'channel_coverage' => { 'github_listing_complete' => true, 'maven_listing_complete' => false } }
    guarded = Object.new
    guarded.define_singleton_method(:get) { |url, **| raise "Unexpected provider route #{url}" }
    assert(owner.check_historical_build(guarded, catalog, version)['gaps'] == ['toolchain_historical_build_catalog_evidence_incomplete'])

    versions = "<version>#{version}</version>" * 2
    listing = '<metadata><groupId>org.jetbrains.kotlin</groupId><artifactId>kotlin-cli</artifactId>' +
      '<versioning><versions>' + versions + '</versions></versioning></metadata>'
    maven = Maintenance::AssessmentToolchainPublications::ROOT + '/maven-metadata.xml'
    guarded.define_singleton_method(:get) do |url, **|
      raise "Unexpected provider route #{url}" unless url == maven

      listing
    end
    catalog['channel_coverage'].merge!('maven_listing_complete' => true, 'github_publications' => [],
      'maven_listing_sha256' => Digest::SHA256.hexdigest(listing))
    assert(owner.check_historical_build(guarded, catalog, version)['gaps'] == ['toolchain_historical_build_maven_listing_unbound'])
  end

  test('an assessment Maven seed binds the sealed receipt and refuses changed donor bytes') do
    Dir.mktmpdir do |temporary|
      directory = File.realpath(temporary)
      seed = Maintenance::AssessmentMavenCacheSeed
      name = 'example/group/library/1/library-1.pom'
      body = '<project/>'
      file = File.join(directory, Maintenance::AssessmentAndroidMavenReuse::CACHE, name)
      FileUtils.mkdir_p(File.dirname(file))
      File.binwrite(file, body)
      sha512 = Digest::SHA512.hexdigest(body)
      File.write(file + '.sha512', sha512)
      identity = { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }
      manifest = File.join(directory, seed::FILES.first)
      Maintenance::RunStore.atomic(manifest, { 'rows' => { name => { 'state' => 'present_verified', 'identity' => identity } } })
      summary = { 'schema' => 1, 'authority' => 'local_checksum_derived_from_verified_retained_bytes',
        'manifest_sha256' => Maintenance.file_sha(manifest), 'seeded_files' => 1, 'seeded_bytes' => body.bytesize }
      Maintenance::RunStore.atomic(File.join(directory, seed::FILES.last),
        summary.merge('files' => { name => identity.merge('local_sha512' => sha512) }))
      refs = seed::FILES.to_h do |name|
        input = File.join(directory, name)
        [name, { 'sha256' => Maintenance.file_sha(input), 'bytes' => File.size(input) }]
      end
      packet = { 'schema' => 1, 'kind' => 'adopted_android_maven_cache_rehearsal', 'state' => 'complete',
        'tuple' => { 'toolchain' => seed::TOOLCHAIN }, 'seed' => summary, 'evidence' => refs,
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }
      report = File.join(directory, 'report.json')
      Maintenance::RunStore.atomic(report, packet.merge('packet_sha256' => Maintenance.digest(packet)))
      reference = seed.bind(report)
      assert(reference['seeded_files'] == 1 && reference['inputs'] == refs)
      home = File.join(directory, 'owned-home')
      cache = File.join(directory, 'owned-cache')
      seed.stage(reference, toolchain: seed::TOOLCHAIN, home: home, cache: cache)
      cli_file = File.join(cache, 'toolchain', '.m2.cache', name)
      build_file = File.join(home, 'Library/Caches/JetBrains/Kotlin/.m2.cache', name)
      assert([cli_file, build_file].all? { |staged| File.binread(staged) == body && File.read(staged + '.sha512') == sha512 })
      assert([file, cli_file, build_file].map { |staged| File.stat(staged).ino }.uniq.size == 3)
      File.binwrite(file, body.reverse)
      reject('Maven bytes or checksum changed') { seed.bind(report) }
      assert(seed.bind(report, verify_cache: false) == reference)
      File.unlink(file)
      reject('identity is unbound') { seed.bind(report) }
    end
  end

  test('provider resume refreshes stale advisory evidence within the original request limit') do
    Dir.mktmpdir do |directory|
      checkpoint = File.join(directory, 'provider-budget.json')
      transport = ->(_url) { '{}' }
      args = { checkpoint: checkpoint, checkpoint_binding: { 'run_id' => 'same-run' }, max_requests: 384, transport: transport }
      releases = 'https://api.github.com/repos/example/project/releases'
      advisory = 'https://api.osv.dev/v1/vulns/EXAMPLE'
      first = Maintenance::AssessmentHTTP.new(directory, **args)
      first.get(releases)
      first.get(advisory)
      state = JSON.parse(File.read(checkpoint))
      state.fetch('receipts').last['retrieved_at'] = (Time.now.utc - 7200).iso8601
      # Model the rest of the consumed budget without issuing fixture requests.
      state['requests'] = 383
      state['sha256'] = Maintenance.digest(state.reject { |key, _| key == 'sha256' })
      Maintenance::RunStore.atomic(checkpoint, state)
      reject('Provider budget checkpoint invalid') do
        Maintenance::AssessmentHTTP.new(directory, **args.merge(checkpoint_binding: { 'run_id' => 'different-run' }), resume: true)
      end
      resumed = Maintenance::AssessmentHTTP.new(directory, **args, resume: true, advisory_max_age: 3600)
      assert(resumed.receipts.map { |receipt| receipt['url'] } == [releases])
      resumed.get(releases)
      assert(resumed.requests == 383)
      resumed.get(advisory)
      assert(resumed.requests == 384 && resumed.receipts.size == 2)
      reject('provider_request_budget') { resumed.get(releases + '?page=2') }
    end
  end

  test('named provider responses reuse only exact fresh bytes and preserve the resumed ledger') do
    Dir.mktmpdir do |temporary|
      root = File.realpath(temporary)
      run = 'a' * 32
      policy = 'b' * 64
      owner = File.join(root, '.maintenance', 'release-assessments', run)
      prior = File.join(owner, 'evidence')
      output = File.join(root, 'current')
      [prior, output].each { |directory| FileUtils.mkdir_p(directory) }
      report = File.join(owner, 'report.json')
      url = 'https://api.osv.dev/v1/querybatch'
      request = { 'queries' => [{ 'commit' => 'c' * 40 }] }
      body = '{"results":[{"summary":"café"}]}'
      sha = Digest::SHA256.hexdigest(body)
      retrieved = Time.now.utc
      receipt = { 'url' => url, 'sha256' => sha, 'bytes' => body.bytesize, 'retrieved_at' => retrieved.iso8601,
        'request_sha256' => Maintenance.digest(request), 'request_accept' => 'application/json', 'transport' => 'https',
        'transport_sha256' => Maintenance.file_sha('/usr/bin/curl') }
      prior_body = File.join(prior, sha + '.body')
      File.binwrite(prior_body, body)
      packet = { 'schema' => 1, 'kind' => 'local_release_assessment', 'run_id' => run, 'policy_sha256' => policy,
        'operation_state' => 'assessment_packet_recorded', 'provider_evidence' => [receipt],
        'adoption_authorized' => false, 'pr_creation_authorized' => false, 'retirement_authorized' => false }
      seal = Maintenance.digest(packet)
      Maintenance::RunStore.atomic(report, packet.merge('packet_sha256' => seal))
      source = Maintenance::AssessmentRetainedProvider.new({ 'file' => report, 'run_id' => run, 'packet_sha256' => seal }, policy_sha256: policy)
      key = receipt.values_at('url', 'request_sha256', 'request_accept')
      assert(source.lookup(key, now: retrieved + 7200, max_age: 3600, max_bytes: 4096).nil?)
      assert(source.lookup([url, Maintenance.digest(nil), 'application/json'], now: retrieved, max_age: 3600, max_bytes: 4096).nil?)
      assert(source.lookup(key, now: retrieved, max_age: 3600, max_bytes: 1).nil?)
      args = { retained_provider: source, checkpoint: File.join(output, 'provider-budget.json'), checkpoint_binding: { 'run_id' => 'current' },
        transport: ->(*) { raise 'unexpected provider request' } }
      first = Maintenance::AssessmentHTTP.new(output, **args)
      response = first.packet(url, request)
      assert(response['body'] == body && response['response_sha256'] == sha && first.requests.zero? && first.charged_bytes.zero?)
      retained = first.receipts.fetch(0)
      assert(retained['retained_provider_packet_sha256'] == seal && retained['retrieved_at'] == receipt['retrieved_at'])
      reject('response binding changed') { source.verify!(retained.merge('request_sha256' => 'd' * 64)) }
      resumed = Maintenance::AssessmentHTTP.new(output, **args, resume: true)
      assert(resumed.packet(url, request)['body'] == body && resumed.requests.zero? && resumed.deadline_at.iso8601(6) == first.deadline_at.iso8601(6))

      File.binwrite(prior_body, body.reverse)
      refreshed = Maintenance::AssessmentHTTP.new(output, retained_provider: source, transport: ->(*) { body })
      assert(refreshed.packet(url, request)['body'] == body && refreshed.requests == 1 && refreshed.charged_bytes == body.bytesize)
      assert(!refreshed.receipts.fetch(0).key?('retained_provider_packet_sha256'))
    end
  end

  test('failed advisory recovery and changed retained bytes use the existing checkpoint budget') do
    Dir.mktmpdir do |directory|
      checkpoint = File.join(directory, 'provider-budget.json')
      url = Maintenance::AdvisoryReview::API + 'vulns/CONTROLLED'
      attempts = 0
      transport = lambda do |_url|
        attempts += 1
        raise Maintenance::Failure, 'provider_network_failure' if attempts == 2

        '{}'
      end
      args = { checkpoint: checkpoint, checkpoint_binding: { 'run_id' => 'same-advisory-run' }, max_requests: 384,
        transport: transport, fixture_sha256: 'a' * 64 }
      first = Maintenance::AssessmentHTTP.new(directory, **args)
      first.get(url)
      state = JSON.parse(File.read(checkpoint))
      state['requests'] = 382
      state['sha256'] = Maintenance.digest(state.reject { |key, _| key == 'sha256' })
      Maintenance::RunStore.atomic(checkpoint, state)
      File.binwrite(File.join(directory, first.receipts.first.fetch('sha256') + '.body'), '[]')

      retrying = Maintenance::AssessmentHTTP.new(directory, **args, resume: true)
      assert(retrying.receipts.empty? && retrying.requests == 382)
      reject('provider_network_failure') { retrying.get(url) }
      resumed = Maintenance::AssessmentHTTP.new(directory, **args, resume: true)
      assert(resumed.requests == 383 && resumed.failures.last['reason'] == 'provider_network_failure')
      assert(resumed.get(url) == {} && resumed.requests == 384 && resumed.deadline_at.iso8601(6) == first.deadline_at.iso8601(6))
      assert(resumed.get(url) == {} && attempts == 3)
      reject('provider_request_budget') { resumed.get(url + '-OTHER') }
      assert(resumed.requests == 384 && attempts == 3)
    end
  end

  test('historical advisory replay binds non-ASCII bytes and rejects stale or changed responses') do
    require_relative 'lib/assessment_advisory_replay'
    Dir.mktmpdir do |directory|
      url = Maintenance::AdvisoryReview::API + 'vulns/CONTROLLED'
      body = JSON.generate({ 'details' => 'proveniens og ændring' })
      sha = Digest::SHA256.hexdigest(body)
      receipt = { 'url' => url, 'sha256' => sha, 'bytes' => body.bytesize, 'transport' => 'https',
        'transport_sha256' => 'a' * 64, 'request_sha256' => Maintenance.digest(nil), 'retrieved_at' => NOW.iso8601 }
      original = { 'url' => url, 'request' => nil, 'response_sha256' => sha, 'body' => body,
        'retrieved_at' => NOW.iso8601, 'status' => 200 }
      phases = { 'baseline' => { 'batches' => [], 'records' => [original] } }
      reader = Maintenance::AssessmentAdvisoryReplay::RetainedAdvisories
      replay = ->(responses) { reader.new(File.realpath(directory), responses, phases, capture_end: NOW + 60, max_age: 86_400).packet(url, nil) }
      File.binwrite(File.join(directory, sha + '.body'), body)
      assert(replay.call([receipt]) == original)
      reject('receipt_missing') { replay.call([]) }
      reject('stale_at_capture') { replay.call([receipt.merge('retrieved_at' => (NOW - 86_401).iso8601)]) }
      alternate = body.sub('proveniens', 'forandring')
      alternate_sha = Digest::SHA256.hexdigest(alternate)
      File.binwrite(File.join(directory, alternate_sha + '.body'), alternate)
      reject('differs_from_phase_receipt') { replay.call([receipt.merge('sha256' => alternate_sha, 'bytes' => alternate.bytesize)]) }
    end
  end

  test('all published channels and numeric prerelease ordering survive catalog normalization') do
    value = catalog([[release('1.1.0-Beta10'), release('1.1.0-Beta2'), release('1.1.0'), release('2.0.0', draft: true)]])
    assert(value['state'] == 'collected')
    assert(value['releases'].map { |r| r['version'] } == %w[1.1.0-Beta2 1.1.0-Beta10 1.1.0])
    assert(value['releases'].first['channel'] == 'prerelease')
  end

  test('the exact Kotlin rehearsal catalogs only its two publications and refuses a moved tag') do
    catalog = Maintenance::AssessmentCatalog
    repo = 'JetBrains/kotlin'
    versions = %w[2.5.0-RC 2.5.0]
    commits = ['a' * 40, 'b' * 40]
    records = versions.to_h do |version|
      tag = 'v' + version
      ["https://api.github.com/repos/#{repo}/releases/tags/#{tag}",
        JSON.generate(release(version, html_url: "https://github.com/#{repo}/releases/tag/#{tag}", prerelease: version.end_with?('-RC')))]
    end
    maven = Maintenance::AssessmentKotlinListings::COORDINATES.to_h do |coordinate|
      group, artifact = coordinate.split(':')
      versions_xml = (versions + ['2.6.1']).map { |version| "<version>#{version}</version>" }.join
      [catalog.maven_reference(coordinate).fetch('url'), "<metadata><groupId>#{group}</groupId><artifactId>#{artifact}</artifactId>" \
        "<versioning><versions>#{versions_xml}</versions></versioning></metadata>"]
    end
    Dir.mktmpdir do |directory|
      calls = []
      transport = lambda do |url|
        calls << url
        records.merge(maven).fetch(url)
      end
      git = lambda do |repository, seconds:|
        assert(repository == repo && seconds.positive?)
        versions.zip(commits).map { |version, sha| "#{sha}\trefs/tags/v#{version}\n" }.join + "#{'c' * 40}\trefs/tags/v2.6.1\n"
      end
      http = Maintenance::AssessmentHTTP.new(directory, transport: transport, tag_transport: git)
      result = catalog.kotlin_rehearsal_catalog(http, *versions, commits: commits, now: NOW)
      assert(result['state'] == 'collected' && result.fetch('releases').map { |row| row['version'] } == [versions.last])
      assert(result.dig('baseline_source_identity', 'expected_object_sha') == commits.first && result.dig('kotlin_tuple_publication', 'baseline', 'state') == 'listed')
      assert(calls == records.keys + maven.keys && http.requests == 6)
      refused = catalog.kotlin_rehearsal_catalog(http, *versions, commits: [commits.first, 'd' * 40], now: NOW)
      assert(refused['state'] == 'incomplete' && refused['releases'].empty? && refused.fetch('gaps').any? { |gap| gap.include?('differs from the retained commit') })
      assert(http.requests == 6)
    end
  end
  test('catalog walks past older records and marks a full-page bound incomplete') do
    full = Array.new(100) { release('0.9.0') }
    assert(catalog([full, [release('1.1.0')]])['releases'].size == 1)
    value = catalog([full], count: 1)
    assert(value['state'] == 'incomplete' && value['gaps'].include?('release_catalog_page_limit'))
  end
  test('malformed, future and note-free newer releases cannot mean clean no-updates') do
    [release('1.1.0', published_at: (NOW + 1).iso8601), release('1.1.0', body: ''), release('not-a-version')].each do |row|
      assert(catalog([[row]])['state'] == 'incomplete')
    end
  end
  test('historical publication defects do not hide newer intervals, but unknown tags still block') do
    result = catalog([[release('0.9.0', published_at: nil, body: ''), release('1.1.0-Beta2')]])
    assert(result['state'] == 'collected' && result['releases'].size == 1)
    assert(catalog([[release('unknown-historical', published_at: nil)]])['state'] == 'incomplete')
  end
  def self.source_catalog(raw = nil, releases: [release('1.1.0')])
    raw ||= 'a' * 40 + "\trefs/tags/v1.0.0\n" + 'b' * 40 + "\trefs/tags/v1.1.0\n"
    http = Object.new; http.define_singleton_method(:tag_refs) { |_repo| raw }
    Maintenance::AssessmentCatalog.channels(http, 'example/owner', '1.0.0', catalog([releases]))
  end
  def self.source_interval(value, before: 'a' * 40, after: 'b' * 40, compare: nil, fallback: nil, calls: [])
    http = Object.new
    http.define_singleton_method(:remaining_seconds) { 120 }
    http.define_singleton_method(:get) do |url|
      calls << url
      case url
      when %r{/commits/refs%2Ftags%2Fv1\.0\.0\z}
        { 'sha' => before }
      when %r{/commits/refs%2Ftags%2Fv1\.1\.0\z}
        { 'sha' => after }
      when %r{/compare/}
        compare || { 'base_commit' => { 'sha' => before }, 'merge_base_commit' => { 'sha' => before },
          'total_commits' => 1, 'commits' => [{ 'sha' => after }], 'status' => 'ahead', 'files' => [] }
      else
        raise 'unqualified or unexpected source request: ' + url
      end
    end
    Maintenance::AssessmentCatalog.interval(http, 'example/owner', value['baseline_tag'], value['releases'].first,
      baseline_identity: value['baseline_source_identity'], git_fallback: fallback)
  end
  test('published baseline and release bind exact advertised objects without claiming commit verification') do
    raw = 'a' * 40 + "\trefs/tags/v1.0.0\n" + 'c' * 40 + "\trefs/tags/v1.1.0\n" +
      'b' * 40 + "\trefs/tags/v1.1.0^{}\n" + 'b' * 40 + "\trefs/tags/1.1.0\n"
    value = source_catalog(raw)
    identity = value['releases'].first.fetch('source_identity')
    assert(value['state'] == 'collected' && identity['state'] == 'advertised')
    assert(identity['tag_object_sha'] == 'c' * 40 && identity['tag_peeled_sha'] == 'b' * 40)
    assert(identity['expected_object_sha'] == 'b' * 40 && identity['alias_count'] == 2)
    assert(identity['inventory_sha256'] == Digest::SHA256.hexdigest(raw))
    assert(identity['publication_sha256'] == value['releases'].first.dig('publication', 'record_sha256'))
    assert(value.dig('baseline_source_identity', 'expected_object_sha') == 'a' * 40)
    interval = source_interval(value)
    assert(interval['state'] == 'collected' && interval.dig('source_identity', 'state') == 'verified_against_advertisement')
    assert(interval.dig('source_identity', 'candidate', 'tag_object_sha') == 'c' * 40)
  end
  test('missing exact published tags cannot borrow a canonical alias and conflicting aliases block') do
    prefix = 'a' * 40 + "\trefs/tags/v1.0.0\n"
    missing = source_catalog(prefix + 'b' * 40 + "\trefs/tags/1.1.0\n")
    assert(missing['releases'].first.dig('source_identity', 'gaps').include?('published_source_tag_missing'))
    conflict = source_catalog(prefix + 'b' * 40 + "\trefs/tags/v1.1.0\n" + 'c' * 40 + "\trefs/tags/1.1.0\n")
    assert(conflict['releases'].first.fetch('gaps').include?('source_version_alias_conflict'))
    assert(conflict['state'] == 'incomplete')
    no_baseline = source_catalog('b' * 40 + "\trefs/tags/v1.1.0\n")
    assert(no_baseline.dig('baseline_source_identity', 'state') == 'incomplete')
  end
  test('source alias overflow keeps bounded output and full membership evidence') do
    raw = 'a' * 40 + "\trefs/tags/v1.0.0\n" + 'b' * 40 + "\trefs/tags/v1.1.0\n"
    17.times { |i| raw += 'b' * 40 + "\trefs/tags/#{'0' * (i + 1)}1.1.0\n" }
    identity = source_catalog(raw)['releases'].first.fetch('source_identity')
    assert(identity['state'] == 'incomplete' && identity['gaps'].include?('source_version_alias_limit'))
    assert(identity['alias_count'] == 18 && identity['aliases'].size <= 16)
    assert(identity['aliases_sha256'].match?(/\A[0-9a-f]{64}\z/))
  end
  test('conflicting publication records, reused IDs and invalid official URLs remain blocked') do
    row = release('1.1.0')
    [row.merge('body' => 'changed notes'), row.merge('tag_name' => '1.1.0', 'html_url' => row['html_url'].delete_suffix('v1.1.0') + '1.1.0')].each do |duplicate|
      value = source_catalog(releases: [row, duplicate])
      assert(value['state'] == 'incomplete' && value['gaps'].include?('release_publication_identity_ambiguous'))
    end
    invalid = catalog([[row.merge('html_url' => 'https://example.invalid/release')]])
    assert(invalid['state'] == 'incomplete')
    reused = source_catalog(releases: [row, release('1.2.0', id: row['id'])])
    assert(reused['gaps'].include?('release_publication_identity_ambiguous'))
    baseline = release('1.0.0', body: 'contradictory baseline notes')
    value = source_catalog(releases: [row, baseline])
    assert(value.dig('baseline_source_identity', 'state') == 'incomplete')
    repeated = source_catalog(releases: [row, row.dup])
    assert(repeated['state'] == 'collected' && repeated['releases'].size == 1)
  end
  test('tag movement refuses comparison and fallback before crediting an interval') do
    value = source_catalog; calls = []; fallback_calls = 0
    fallback = ->(*) { fallback_calls += 1; raise 'must not recover a moved tag' }
    result = source_interval(value, after: 'c' * 40, fallback: fallback, calls: calls)
    assert(result['state'] == 'incomplete' && result['gaps'].include?('candidate_source_tag_identity_mismatch'))
    assert(calls.size == 2 && calls.none? { |url| url.include?('/compare/') } && fallback_calls.zero?)
    result = source_interval(value, before: 'c' * 40)
    assert(result['gaps'].include?('baseline_source_tag_identity_mismatch'))
  end
  test('cross-bound, missing and changed source evidence refuses before provider requests') do
    original = source_catalog
    %w[missing repository tag inventory_sha256 deriver_sha256 expected_object_sha].each do |field|
      value = JSON.parse(JSON.generate(original)); calls = []
      identity = value['releases'].first['source_identity']
      if field == 'missing'
        value['releases'].first.delete('source_identity')
      else
        identity[field] = field.end_with?('sha256') ? 'c' * 64 : 'invalid'
      end
      result = source_interval(value, calls: calls)
      assert(result['state'] == 'incomplete' && result['gaps'].include?('release_source_binding_invalid') && calls.empty?)
    end
  end
  test('compare endpoint mismatch falls back only to verified immutable commits with identity retained') do
    value = source_catalog
    compare = { 'base_commit' => { 'sha' => 'a' * 40 }, 'merge_base_commit' => { 'sha' => 'a' * 40 },
      'total_commits' => 1, 'commits' => [{ 'sha' => 'c' * 40 }], 'status' => 'ahead', 'files' => [] }
    result = source_interval(value, compare: compare)
    assert(result['state'] == 'incomplete' && result['gaps'].include?('source_interval_head_mismatch'))
    seen = []
    fallback = lambda do |repository, before, after, seconds:|
      seen << [repository, before, after, seconds]
      { 'state' => 'collected', 'baseline_commit' => before, 'candidate_commit' => after, 'files' => [], 'gaps' => [] }
    end
    result = source_interval(value, compare: compare, fallback: fallback)
    assert(result['state'] == 'collected' && seen == [['example/owner', 'a' * 40, 'b' * 40, 120]])
    assert(result.dig('source_identity', 'state') == 'verified_against_advertisement')
    assert(result['api_fallback_reasons'].include?('source_interval_head_mismatch'))
    wrong = ->(*) { { 'state' => 'collected', 'baseline_commit' => 'a' * 40, 'candidate_commit' => 'c' * 40, 'files' => [], 'gaps' => [] } }
    refused = source_interval(value, compare: compare, fallback: wrong)
    assert(refused['state'] == 'incomplete' && refused['gaps'].include?('source_interval_fallback_identity_mismatch'))
  end
  test('unpaginated comparison limits and identical endpoints preserve actual API semantics') do
    value = source_catalog
    commits = (1..249).map { |i| { 'sha' => i.to_s(16).rjust(40, '0') } } + [{ 'sha' => 'b' * 40 }]
    compare = { 'base_commit' => { 'sha' => 'a' * 40 }, 'merge_base_commit' => { 'sha' => 'a' * 40 },
      'total_commits' => 251, 'commits' => commits, 'status' => 'ahead', 'files' => [] }
    assert(source_interval(value, compare: compare)['state'] == 'collected')
    [compare.merge('total_commits' => 249), compare.merge('commits' => commits.take(249)),
      compare.merge('commits' => Array.new(250) { { 'sha' => 'b' * 40 } }), compare.reject { |key, _| key == 'commits' }].each do |bad|
      result = source_interval(value, compare: bad)
      assert(result['state'] == 'incomplete' && result['gaps'].include?('source_interval_head_mismatch'))
    end
    value = source_catalog('a' * 40 + "\trefs/tags/v1.0.0\n" + 'a' * 40 + "\trefs/tags/v1.1.0\n")
    identical = compare.merge('status' => 'identical', 'total_commits' => 0, 'commits' => [])
    assert(source_interval(value, after: 'a' * 40, compare: identical)['state'] == 'collected')
    bad = identical.merge('files' => [{ 'filename' => 'Api.kt', 'patch' => '+class Api' }])
    assert(source_interval(value, after: 'a' * 40, compare: bad)['state'] == 'incomplete')
  end
  test('complete tag advertisement validates count, identity, duplicates and annotation separately') do
    raw = (1..450).map { |i| 'a' * 40 + "\trefs/tags/v1.1.0-Beta#{i}\n" }.join
    raw += 'b' * 40 + "\trefs/tags/v2.0.0\n" + 'c' * 40 + "\trefs/tags/v2.0.0^{}\n"
    tags = Maintenance::AssessmentCatalog.tag_records(raw)
    assert(tags.size == 451 && tags.last['object_sha'] == 'b' * 40 && tags.last['peeled_sha'] == 'c' * 40)
    [raw + raw.lines.first, "bad\trefs/tags/v3.0.0\n", 'a' * 40 + "\trefs/heads/main\n", 'a' * 40 + "\trefs/tags/v3.0.0"].each do |bad|
      reject('tag_inventory') { Maintenance::AssessmentCatalog.tag_records(bad) }
    end
    reject('tag_inventory') { Maintenance::AssessmentCatalog.tag_records(raw, max_records: 450) }
  end
  test('tag inventory uses the shared evidence budget, cache and original raw body') do
    Dir.mktmpdir do |dir|
      calls = 0
      transport = ->(_repository, seconds:) { calls += 1; assert(seconds.positive? && seconds <= 30); 'a' * 40 + "\trefs/tags/v1.1.0\n" }
      http = Maintenance::AssessmentHTTP.new(dir, max_requests: 1, tag_transport: transport)
      first = http.tag_refs('example/owner'); assert(first == http.tag_refs('example/owner'))
      assert(calls == 1 && http.requests == 1 && http.receipts.size == 1)
      receipt = http.receipts.first
      assert(File.binread(File.join(dir, receipt['sha256'] + '.body')) == first)
      assert(receipt['transport'] == 'git_ls_remote_tags' && receipt['transport_sha256'] == Maintenance.file_sha('/usr/bin/git'))
      reject('budget') { http.tag_refs('example/other') }
      reject('repository') { http.tag_refs('example/owner/../../bad') }
    end
  end
  test('controlled tag inventory resumes against the same sealed provider budget') do
    Dir.mktmpdir do |directory|
      fixture_sha = 'f' * 64
      raw = 'a' * 40 + "\trefs/tags/v1.1.0\n"
      calls = 0
      tags = lambda do |_repository, seconds:|
        assert(seconds.positive?)
        calls += 1
        raw
      end
      args = { transport: ->(_url) { raise 'unexpected HTTP transport' }, fixture_sha256: fixture_sha,
        checkpoint: File.join(directory, 'budget.json'), checkpoint_binding: { 'fixture_sha256' => fixture_sha }, max_requests: 384 }
      initial = Maintenance::AssessmentHTTP.new(directory, **args, tag_transport: tags)
      assert(initial.tag_refs('example/owner') == raw)
      assert(initial.receipts.first.values_at('transport', 'transport_sha256') == ['controlled_fixture', fixture_sha])
      resumed = Maintenance::AssessmentHTTP.new(directory, **args, tag_transport: tags, resume: true)
      assert(resumed.tag_refs('example/owner') == raw)
      assert(resumed.requests == 1 && resumed.charged_bytes == raw.bytesize && calls == 1)
      sealed_without_tags = Maintenance::AssessmentHTTP.new(directory, **args, resume: true)
      reject('Controlled fixture does not support Git acquisitions') { sealed_without_tags.tag_refs('example/other') }
      assert(sealed_without_tags.requests == 1 && calls == 1)
    end
  end
  test('historical catalog overlay keeps controlled and provider responses distinct in one ledger') do
    Dir.mktmpdir do |directory|
      fixture_sha = 'f' * 64
      url = 'https://api.github.com/repos/example/project/releases'
      fixture = Object.new
      fixture.define_singleton_method(:reference) { { 'sha256' => fixture_sha } }
      fixture.define_singleton_method(:response) do |route|
        raise Maintenance::Failure, 'controlled_fixture_route_missing' unless route == url

        '["controlled"]'
      end
      fixture.define_singleton_method(:verify_receipt!) do |receipt|
        ReleaseAssessmentTest.assert(receipt.values_at('url', 'sha256') == [url, Digest::SHA256.hexdigest('["controlled"]')])
      end
      live_calls = 0
      transport = lambda do |_route|
        live_calls += 1
        '["provider"]'
      end
      args = { catalog_fixture: fixture, transport: transport, max_requests: 384,
        checkpoint: File.join(directory, 'budget.json'), checkpoint_binding: { 'fixture_sha256' => fixture_sha } }
      http = Maintenance::AssessmentHTTP.new(directory, **args)
      http.with_catalog_fixture do
        assert(http.get(url) == ['controlled'])
        reject('controlled_fixture_route_missing') { http.get(url + '?page=2') }
      end
      assert(live_calls.zero?)
      assert(http.get(url) == ['provider'])
      assert(http.receipts.map { |receipt| receipt.fetch('transport') } == %w[controlled_fixture https])

      resumed = Maintenance::AssessmentHTTP.new(directory, **args, resume: true)
      resumed.with_catalog_fixture { assert(resumed.get(url) == ['controlled']) }
      assert(resumed.get(url) == ['provider'])
      assert(resumed.requests == 3 && live_calls == 1 && resumed.deadline_at.to_i == http.deadline_at.to_i)
    end
  end
  test('inventory transport is credential-free, bounded, and removes storage on success and failure') do
    git = Maintenance::AssessmentGit
    original = git.method(:command); paths = []
    begin
      git.define_singleton_method(:command) do |directory, argv, deadline, **limits|
        paths << directory
        if argv.first == 'init'
          ReleaseAssessmentTest.assert(argv == ['init', '--quiet', '--template=']); next ''
        end
        ReleaseAssessmentTest.assert(argv.include?('--git-dir=.git'))
        ReleaseAssessmentTest.assert(argv.include?('ls-remote') && argv.include?('--tags') && argv.last == 'https://github.com/example/owner.git')
        ReleaseAssessmentTest.assert(argv.include?('http.followRedirects=false') && argv.include?('credential.helper='))
        ReleaseAssessmentTest.assert(limits == { output_limit: 8 * 1024 * 1024, file_limit: 8 * 1024 * 1024 })
        ReleaseAssessmentTest.assert(deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC) <= 30)
        'a' * 40 + "\trefs/tags/v1.1.0\n"
      end
      assert(git.tag_refs('example/owner', seconds: 1).include?('v1.1.0'))
      assert(paths.none? { |path| File.exist?(path) })
      git.define_singleton_method(:command) do |directory, *_argv, **_limits|
        paths << directory; raise Maintenance::Failure, 'contract_transport_failed'
      end
      reject('contract_transport_failed') { git.tag_refs('example/owner', seconds: 1) }
      assert(paths.none? { |path| File.exist?(path) })
      reject('deadline') { git.tag_refs('example/owner', seconds: 31) }
    ensure
      git.define_singleton_method(:command, original)
    end
  end
  test('tag transport cannot inherit local configuration when temp storage is inside another checkout') do
    git = Maintenance::AssessmentGit; original = git.method(:command); old_tmp = ENV['TMPDIR']
    begin
      Dir.mktmpdir('mobi-parent-config-') do |outer|
        assert(system('/usr/bin/git', 'init', '--quiet', '--template=', outer))
        File.open(File.join(outer, '.git/config'), 'a') { |f| f.write("\n[mobi]\ncontract = inherited-parent-config\n") }
        ENV['TMPDIR'] = outer
        git.define_singleton_method(:command) do |directory, argv, deadline, **limits|
          if argv.include?('ls-remote')
            ReleaseAssessmentTest.assert(File.directory?(File.join(directory, '.git')) && argv.include?('--git-dir=.git'))
            ReleaseAssessmentTest.reject('source_git_transport_or_command_failed') do
              original.call(directory, ['config', '--get', 'mobi.contract'], deadline)
            end
            'a' * 40 + "\trefs/tags/v1.1.0\n"
          else
            original.call(directory, argv, deadline, **limits)
          end
        end
        assert(git.tag_refs('example/owner', seconds: 5).include?('v1.1.0'))
      end
    ensure
      ENV['TMPDIR'] = old_tmp
      git.define_singleton_method(:command, original)
    end
  end
  test('unknown tag names and transport failure stay explicit without a page fallback') do
    http = Object.new
    http.define_singleton_method(:tag_refs) { |_repo| 'a' * 40 + "\trefs/tags/source/checkpoint\n" }
    seed = { 'state' => 'collected', 'releases' => [], 'gaps' => [] }
    result = Maintenance::AssessmentCatalog.channels(http, 'example/owner', '1.0.0', seed)
    assert(result['state'] == 'incomplete' && result.dig('tag_inventory', 'state') == 'collected')
    assert(result.dig('tag_inventory', 'unrecognized_tags') == 1 && result['gaps'].include?('unrecognized_tag_catalog_entry'))
    http.define_singleton_method(:tag_refs) { |_repo| raise Maintenance::Failure, 'inventory_failed' }
    failed = Maintenance::AssessmentCatalog.channels(http, 'example/owner', '1.0.0', seed)
    assert(!failed['channels_cross_checked'] && failed.dig('tag_inventory', 'state') == 'incomplete' && failed['gaps'].include?('inventory_failed'))
  end
  def self.kotlin_record(tag, title, id)
    release(tag, tag_name: tag, name: title, id: id, html_url: 'https://github.com/JetBrains/kotlin/releases/tag/' + tag)
  end
  def self.kotlin_catalog(rows, repository: 'JetBrains/kotlin')
    http = Object.new
    http.define_singleton_method(:get) { |_url| rows + [ReleaseAssessmentTest.kotlin_record('v2.5.0-RC', 'Kotlin 2.5.0-RC', 99)] }
    Maintenance::AssessmentCatalog.collect(http, repository, '2.5.0-RC', now: NOW)
  end
  def self.name_proofs
    [kotlin_record('build-1.0.0', 'Kotlin 1.0.0', 1), kotlin_record('build-1.0.1', '1.0.1', 2)]
  end
  test('official publication correspondence classifies historical names with bound evidence') do
    rows = name_proofs + [kotlin_record('v1.4-M3', 'Kotlin 1.4-M3', 3), kotlin_record('build-1.1-M01', 'Kotlin 1.1 M01 (Early Access Preview)', 4), kotlin_record('v2.6.0', 'Kotlin 2.6.0', 5)]
    result = kotlin_catalog(rows); names = result.fetch('name_interpretation')
    assert(result['state'] == 'collected' && result['releases'].map { |r| r['version'] } == ['2.6.0'])
    assert(names['build_prefix_proofs'].size == 2 && names['historical_aliases'].size == 4)
    assert(names['build_prefix_proofs'].all? { |r| r['record_sha256'].match?(/\A[0-9a-f]{64}\z/) && r['release_id'].is_a?(Integer) })
    assert(names['baseline_core'] == [2, 5, 0] && names['deriver_sha256'] == Maintenance.file_sha(File.join(__dir__, 'lib/assessment_release_names.rb')))
  end
  test('historical naming inference refuses missing, future, mismatched and repeated proof identities') do
    assert(kotlin_catalog(name_proofs.take(1))['state'] == 'incomplete')
    bad = name_proofs.map(&:dup); bad.last['id'] = bad.first['id']
    assert(kotlin_catalog(bad).dig('name_interpretation', 'build_prefix_proofs').size < 2)
    equivalent = kotlin_record('build-01.0.0', 'Kotlin 01.0.0', 3)
    assert(kotlin_catalog([name_proofs.first, equivalent]).dig('name_interpretation', 'build_prefix_proofs').size < 2)
    short = kotlin_record('v1.4-M3', 'Kotlin 1.4-M3', 4)
    same_minor = Maintenance::AssessmentReleaseNames.analyze(name_proofs + [short], 'JetBrains/kotlin', '1.4.1', now: NOW)
    assert(!same_minor['historical_aliases'].key?('v1.4-M3'))
    bad = name_proofs.map(&:dup); bad.last['published_at'] = (NOW + 1).iso8601
    assert(kotlin_catalog(bad).dig('name_interpretation', 'build_prefix_proofs').size < 2)
    mismatch = kotlin_record('v1.2-rc1', '1.2-RC', 3)
    assert(kotlin_catalog(name_proofs + [mismatch])['gaps'].include?('unreadable_release_record'))
    wrong_url = name_proofs.map(&:dup); wrong_url.last['html_url'] = 'https://example.invalid/release'
    assert(kotlin_catalog(wrong_url).dig('name_interpretation', 'build_prefix_proofs').size < 2)
  end
  test('same and newer inferred tags stay blocked without borrowing canonical release authority') do
    seed = kotlin_catalog(name_proofs + [kotlin_record('v1.4-M3', 'Kotlin 1.4-M3', 3), kotlin_record('v2.6.0', 'Kotlin 2.6.0', 4)])
    names = %w[v2.0.0 build-1.5.0-dev-10 v1.4-M3 build-2.5.0-dev-10106 build-2.5.0-RC build-2.6.0 v2.6.0 source/checkpoint]
    raw = names.map { |n| 'a' * 40 + "\trefs/tags/#{n}\n" }.join
    http = Object.new; http.define_singleton_method(:tag_refs) { |_repo| raw }
    result = Maintenance::AssessmentCatalog.channels(http, 'JetBrains/kotlin', '2.5.0-RC', seed)
    inventory = result['tag_inventory']; group = inventory.fetch('blocked_build_group')
    assert(result['state'] == 'incomplete' && result['channels_cross_checked'])
    assert(result['releases'].map { |r| r['tag'] } == ['v2.6.0'])
    assert(group['count'] == 3 && group['same_core_count'] == 2 && group['newer_core_count'] == 1)
    assert(group['inventory_sha256'] == Digest::SHA256.hexdigest(raw) && group['per_version_assessment_complete'] == false)
    assert(inventory['historical_versions'] + inventory['newer_versions'] + inventory['unrecognized_tags'] + group['count'] == names.size)
  end
  def self.numbered_build_catalog(refs, records: [], pages: nil)
    baseline = kotlin_record('v2.5.0-RC', 'Kotlin 2.5.0-RC', 99)
    seed = if pages
      transport = Object.new
      transport.define_singleton_method(:get) { |_url| pages }
      Maintenance::AssessmentCatalog.collect(transport, 'JetBrains/kotlin', '2.5.0-RC', now: NOW, pages: 1)
    else
      kotlin_catalog(name_proofs + records)
    end
    raw = ([['v2.5.0-RC', 'a']] + refs).map do |name, object, peeled|
      "#{object * 40}\trefs/tags/#{name}\n" + (peeled ? "#{peeled * 40}\trefs/tags/#{name}^{}\n" : '')
    end.join
    http = Object.new
    http.define_singleton_method(:tag_refs) { |_repo| raw }
    value = Maintenance::AssessmentCatalog.channels(http, 'JetBrains/kotlin', '2.5.0-RC', seed)
    inventory = value.fetch('tag_inventory')
    assert(inventory['historical_versions'] + inventory['newer_versions'] + inventory['unrecognized_tags'] +
      inventory.fetch('publication_source_alias_tags') + inventory['blocked_build_group']['count'] == inventory['tag_count'])
    [value, baseline, raw]
  end

  test('numbered builds bind to the exact baseline or canonical publication with source-only authority') do
    publication = kotlin_record('v2.6.0-Beta2', 'Kotlin 2.6.0-Beta2', 17)
    releases = [['v2.6.0-Beta2', 'b', 'c'], ['build-2.6.0-beta2-release-24', 'd', 'c'], ['build-2.5.0-RC-10', 'a']]
    result, baseline, raw = numbered_build_catalog(releases, records: [publication])
    inventory = result.fetch('tag_inventory')
    binding = inventory.fetch('publication_source_aliases')
    assert(inventory['publication_source_alias_tags'] == 2 && inventory['blocked_build_group']['count'].zero?)
    assert(binding['inventory_sha256'] == Digest::SHA256.hexdigest(raw) && binding['authority'] == 'shared_advertised_source_only')
    assert(binding['examples'].map { |p| p['publication_sha256'] } == [Maintenance.digest(baseline), Maintenance.digest(publication)])
    assert(binding['examples'].all? { |p| !p.key?('published_at') && !p.key?('notes_sha256') })
    assert(result['releases'].map { |r| r['tag'] } == [publication['tag_name']])
    assert(result['releases'][0].dig('source_identity','aliases').map { |a| a['name'] } == [publication['tag_name']])
    assert(binding['examples'][0]['published_source_identity_sha256'] == Maintenance.digest(result['baseline_source_identity']))
    assert(binding['examples'][1]['published_source_identity_sha256'] == Maintenance.digest(result['releases'][0]['source_identity']))
  end

  test('numbered build spelling and peeled target must both match') do
    bad = [['build-2.5.0-RC-20', 'a', 'b'], ['build-2.5.0-Beta2-20', 'a'], ['build-2.5.0-dev-20', 'a'],
      ['build-2.5.0-RC', 'a'], ['build-2.5.0-RC-release-20-extra', 'a']]
    result, = numbered_build_catalog(bad)
    assert(result.dig('tag_inventory', 'publication_source_alias_tags').zero?)
    assert(result.dig('tag_inventory', 'blocked_build_group', 'count') == bad.size)
  end

  test('competing canonical versions, conflicting aliases and unresolved published targets veto correspondence') do
    build = ['build-2.5.0-RC-20', 'a']
    [['v2.5.0-Beta2', 'a'], ['2.5.0-RC', 'c']].each do |other|
      result, = numbered_build_catalog([build, other])
      assert(result.dig('tag_inventory', 'publication_source_alias_tags').zero? && result.dig('tag_inventory', 'blocked_build_group', 'count') == 1)
    end
    conflict = kotlin_record('unresolved-name', 'Different', 35)
    result, = numbered_build_catalog([build, ['unresolved-name', 'a']], records: [conflict])
    assert(result.dig('tag_inventory', 'publication_source_alias_tags').zero?)
  end

  test('incomplete catalog pages, reused publication IDs and unvalidated titles do not qualify numbered tags') do
    build = ['build-2.5.0-RC-20', 'a']
    baseline = kotlin_record('v2.5.0-RC', 'Kotlin 2.5.0-RC', 99)
    result, = numbered_build_catalog([build], pages: [baseline, *name_proofs, *Array.new(97, baseline)])
    assert(result['gaps'].include?('release_catalog_page_limit') && result.dig('tag_inventory', 'publication_source_alias_tags').zero?)
    result, = numbered_build_catalog([build], records: [kotlin_record('unresolved-name', 'Different', 99)])
    assert(result.dig('tag_inventory', 'publication_source_alias_tags').zero?)
    result, = numbered_build_catalog([build], records: [baseline.merge('name' => 'Kotlin 2.6.0')])
    assert(result.dig('tag_inventory', 'publication_source_alias_tags').zero?)
  end

  test('numbered build evidence hashes complete dense membership and limits report examples') do
    builds = Array.new(500) { |i| ["build-2.5.0-RC-#{i}", 'a'] }
    first, = numbered_build_catalog(builds)
    second, = numbered_build_catalog(builds.drop(1))
    evidence = first.dig('tag_inventory','publication_source_aliases')
    assert(evidence['count'] == 500 && evidence['examples'].size <= 4 && JSON.generate(evidence).bytesize < 8 * 1024)
    assert(evidence['membership_sha256'] != second.dig('tag_inventory','publication_source_aliases','membership_sha256'))
  end

  test('contradictory or inconsistently repeated published names cannot be hidden by a family rule') do
    conflict = kotlin_record('build-1.6.0', 'Kotlin 3.0.0', 3)
    seed = kotlin_catalog(name_proofs + [conflict])
    assert(seed['gaps'].include?('unreadable_release_record'))
    http = Object.new; http.define_singleton_method(:tag_refs) { |_repo| 'a' * 40 + "\trefs/tags/build-1.6.0\n" }
    result = Maintenance::AssessmentCatalog.channels(http, 'JetBrains/kotlin', '2.5.0-RC', seed)
    assert(result.dig('tag_inventory', 'unrecognized_tags') == 1 && result.dig('tag_inventory', 'historical_versions') == 0)
    duplicate = name_proofs.first.merge('name' => 'Kotlin 3.0.0')
    result = kotlin_catalog(name_proofs + [duplicate])
    assert(result['state'] == 'incomplete' && result.dig('name_interpretation', 'historical_aliases').empty?)
    short = kotlin_record('v1.4-M3', 'Kotlin 1.4-M3', 4)
    duplicate = conflict.merge('name' => 'Kotlin 1.6.0')
    result = kotlin_catalog(name_proofs + [short, conflict, duplicate])
    assert(!result.dig('name_interpretation', 'historical_aliases').key?('build-1.6.0'))
    assert(kotlin_catalog(name_proofs + [conflict.merge('name' => 'Kotlin 3.0')])['state'] == 'incomplete')
  end
  test('naming evidence cannot transfer across a baseline or repository and has a publication record bound') do
    seed = kotlin_catalog(name_proofs); calls = 0; http = Object.new
    http.define_singleton_method(:tag_refs) { |_repo| calls += 1; '' }
    [['JetBrains/kotlin', '3.0.0'], ['JetBrains/kotlin', '2.5.0'], ['example/owner', '2.5.0-RC']].each do |repo, baseline|
      result = Maintenance::AssessmentCatalog.channels(http, repo, baseline, seed)
      assert(result['state'] == 'incomplete' && result['gaps'].include?('release_name_evidence_binding_changed'))
    end
    assert(calls == 0)
    reject('release_name_record_limit') { Maintenance::AssessmentReleaseNames.analyze(Array.new(401) { name_proofs.first }, 'JetBrains/kotlin', '2.5.0-RC', now: NOW) }
  end
  test('large unbound build families remain one compact blocked group with full raw membership') do
    seed = kotlin_catalog(name_proofs); raw = (1..2000).map { |i| 'a' * 40 + "\trefs/tags/build-3.0.0-dev-#{i}\n" }.join
    http = Object.new; http.define_singleton_method(:tag_refs) { |_repo| raw }
    result = Maintenance::AssessmentCatalog.channels(http, 'JetBrains/kotlin', '2.5.0-RC', seed)
    assert(result['releases'].empty? && result.dig('tag_inventory', 'blocked_build_group', 'count') == 2000)
    assert(result['state'] == 'incomplete' && result['gaps'].include?('published_source_tag_missing'))
    assert(result.dig('tag_inventory', 'diagnostic_gaps') == ['build_tag_publication_binding_unproven'] && JSON.generate(result).bytesize < 16 * 1024)
  end
  test('provider HTTP budget, byte limit, allowlist and per-payload cache are enforced') do
    Dir.mktmpdir do |dir|
      calls = 0
      transport = ->(_url, _payload = nil) { calls += 1; '{}' }
      http = Maintenance::AssessmentHTTP.new(dir, transport: transport, max_requests: 2)
      http.get('https://api.github.com/repos/example/owner')
      http.get('https://api.github.com/repos/example/owner')
      http.packet('https://api.osv.dev/v1/querybatch', { 'queries' => [] })
      assert(calls == 2 && http.receipts.size == 2)
      reject('budget') { http.get('https://api.github.com/other') }
      reject('Unsupported') { http.get('https://api.github.com.evil.invalid/') }
      reject('Unsupported') { http.get('https://user:pass@api.github.com/') }
      assert(!JSON.generate(http.failures).include?('user:pass'))
      large = Maintenance::AssessmentHTTP.new(dir, transport: ->(_url) { 'x' * (Maintenance::AssessmentHTTP::MAX_BYTES + 1) })
      reject('size') { large.get('https://api.github.com/large') }
    end
  end
  def self.curl_contract(status_code: 0, &server)
    calls = []
    status = Object.new; status.define_singleton_method(:success?) { status_code.zero? }
    status.define_singleton_method(:exitstatus) { status_code }
    Open3.define_singleton_method(:capture3) do |*args, **options|
      raise 'unexpected command' unless args[1] == '/usr/bin/curl'
      url = args.last; headers = options.fetch(:stdin_data).lines.map(&:chomp)
      calls << { 'url' => url, 'headers' => headers, 'argv' => args.drop(1) }
      response = server.call(url, headers)
      [response, '', status]
    end
    calls
  end
  test('actual curl transport negotiates each provider and confines credentials to GitHub API stdin') do
    previous = Open3.method(:capture3)
    calls = curl_contract do |url, headers|
      expected = URI(url).host == 'api.github.com' ? 'application/vnd.github+json' :
        %w[youtrack.jetbrains.com api.osv.dev].include?(URI(url).host) ? 'application/json' : '*/*'
      headers.include?('Accept: ' + expected) ? "{}\n200" : "{}\n406"
    end
    Dir.mktmpdir do |dir|
      count = Maintenance::AssessmentHTTP::HOSTS.size
      http = Maintenance::AssessmentHTTP.new(dir, token: 'contract-token', max_requests: count + 1)
      Maintenance::AssessmentHTTP::HOSTS.each do |host|
        url = 'https://' + host + '/contract'
        http.get(url)
        http.get(url)
      end
      http.packet('https://api.osv.dev/v1/querybatch', { 'queries' => [] })
      assert(http.requests == count + 1 && calls.size == count + 1 && http.receipts.size == count + 1)
      assert(calls.last['headers'].include?('Content-Type: application/json') && calls.last['argv'].include?('--data-binary'))
      calls.each do |call|
        github = URI(call['url']).host == 'api.github.com'
        assert(call['headers'].include?('Authorization: Bearer contract-token') == github)
        assert(call['argv'].none? { |arg| arg.to_s.include?('contract-token') })
        receipt = http.receipts.find { |row| row['url'] == call['url'] }
        assert(receipt['request_accept'] == call['headers'].find { |line| line.start_with?('Accept: ') }.delete_prefix('Accept: '))
      end
    end
  ensure
    Open3.define_singleton_method(:capture3, previous)
  end

  test('curl byte-limit exits retain size attribution without retrying as network failures') do
    previous = Open3.method(:capture3)
    { 63 => 'provider_response_size', 28 => 'provider_network_failure' }.each do |code, reason|
      calls = curl_contract(status_code: code) { |_url, _headers| "\n000" }
      Dir.mktmpdir do |dir|
        http = Maintenance::AssessmentHTTP.new(dir, max_requests: 1)
        reject(reason) { http.get('https://api.github.com/contract', max_bytes: 1024) }
        assert(http.requests == 1 && calls.size == 1 && http.failures.last['reason'] == reason)
      end
    end
  ensure
    Open3.define_singleton_method(:capture3, previous)
  end
  test('protocol errors retain negotiated media and do not retry or forward credentials') do
    previous = Open3.method(:capture3)
    calls = curl_contract { |_url, _headers| "{}\n406" }
    Dir.mktmpdir do |dir|
      http = Maintenance::AssessmentHTTP.new(dir, token: 'contract-token', max_requests: 1)
      reject('provider_http_406') { http.get('https://youtrack.jetbrains.com/api/issues/contract') }
      reject('provider_request_budget') { http.get('https://youtrack.jetbrains.com/api/issues/another') }
      assert(calls.size == 1 && http.requests == 1 && http.receipts.empty?)
      assert(calls.first['headers'].include?('Accept: application/json'))
      assert(calls.first['headers'].none? { |line| line.start_with?('Authorization:') })
      assert(http.failures.first['reason'] == 'provider_http_406' && http.failures.first['request_accept'] == 'application/json')
    end
  ensure
    Open3.define_singleton_method(:capture3, previous)
  end
  test('tag and Maven-only prereleases remain visible and missing publication evidence blocks them') do
    http = Object.new
    http.define_singleton_method(:get) do |url, **_options|
      if url.include?('/tags?')
        [{ 'name' => 'v1.1.0-Beta2', 'commit' => { 'sha' => 'a' * 40 } }]
      else
        '<metadata><groupId>example</groupId><artifactId>api</artifactId><versioning><versions><version>1.0.0</version><version>1.1.0-Beta10</version></versions></versioning></metadata>'
      end
    end
    http.define_singleton_method(:tag_refs) { |_repo| 'a' * 40 + "\trefs/tags/v1.1.0-Beta2\n" }
    seed = { 'state' => 'collected', 'releases' => [], 'gaps' => [] }
    result = Maintenance::AssessmentCatalog.channels(http, 'example/owner', '1.0.0', seed, maven: ['example:api'])
    assert(result['channels_cross_checked'] && result['releases'].map { |row| row['version'] } == %w[1.1.0-Beta2 1.1.0-Beta10])
    assert(result['releases'].all? { |row| row['channel'] == 'prerelease' && row['published_at'].nil? && !row['gaps'].empty? })
    http.define_singleton_method(:get) { |_url, **_options| [] }
    missing = Maintenance::AssessmentCatalog.channels(http, 'example/owner', '1.0.0', seed, maven: ['example:api'])
    assert(missing['state'] == 'incomplete')
    versions = (1..4001).map { |i| '<version>1.1.0-Beta' + i.to_s + '</version>' }.join
    http.define_singleton_method(:get) do |url, **_options|
      url.include?('/tags?') ? [] : '<metadata><groupId>example</groupId><artifactId>api</artifactId><versioning><versions>' + versions + '</versions></versioning></metadata>'
    end
    bounded = Maintenance::AssessmentCatalog.channels(http, 'example/owner', '1.0.0', seed, maven: ['example:api'])
    assert(bounded['state'] == 'incomplete' && bounded['gaps'].include?('maven_version_count_limit') && bounded['releases'].size == 4000)
  end
  def self.kotlin_listing_catalog(metadata: {}, builds: [], tags: [], releases: [], full_page: false)
    catalog = Maintenance::AssessmentCatalog
    coordinates = Maintenance::AssessmentKotlinListings::COORDINATES
    baseline = '2.5.0-RC'
    base = kotlin_record('v' + baseline, 'Kotlin ' + baseline, 99)
    newer = kotlin_record('v2.6.0-RC', 'Kotlin 2.6.0-RC', 98)
    rows = [base, newer, *name_proofs, *releases]
    rows = rows + Array.new(100 - rows.size, base) if full_page
    http = Object.new
    requests = []
    http.define_singleton_method(:get) do |url, **_options|
      requests << url
      next rows if url.include?('/releases?')
      artifact = url.split('/')[-2]
      values = if url.start_with?(Maintenance::AssessmentKotlinBuildChannels::ROOT + '/')
        ['1.0.0']
      else
        metadata.fetch(artifact, [baseline, '2.6.0-RC'])
      end
      raise Maintenance::Failure, 'provider_http_404' if values.nil?
      next values if values.is_a?(String)
      '<metadata><groupId>org.jetbrains.kotlin</groupId><artifactId>' + artifact + '</artifactId><versioning><versions>' +
        values.map { |value| '<version>' + value + '</version>' }.join + '</versions></versioning></metadata>'
    end
    raw = ([base['tag_name'], newer['tag_name']] + builds + tags).map { |name| 'a' * 40 + "\trefs/tags/#{name}\n" }.join
    http.define_singleton_method(:tag_refs) { |_repo| raw }
    seed = catalog.collect(http, 'JetBrains/kotlin', baseline, now: NOW, pages: 1)
    result = catalog.channels(http, 'JetBrains/kotlin', baseline, seed, kotlin_tuple: true)
    listings, central = requests.grep(/maven-metadata/).partition { |url| url.start_with?(Maintenance::AssessmentKotlinBuildChannels::ROOT + '/') }
    assert(central.map { |url| 'org.jetbrains.kotlin:' + url.split('/')[-2] } == coordinates)
    assert(listings.size == (builds.empty? ? 0 : Maintenance::AssessmentKotlinBuildChannels::SCOPES.size))
    assert(!result.key?('github_listing_input'))
    [result, raw]
  end

  test('all three exact Kotlin coordinates retain baseline and canonical candidate listing') do
    value, = kotlin_listing_catalog
    candidate = value.fetch('releases').find { |r| r['version'] == '2.6.0-RC' }
    coordinates = Maintenance::AssessmentKotlinListings::COORDINATES
    assert(value['channels_cross_checked'] && value.dig('kotlin_tuple_publication','baseline','state') == 'listed')
    assert(candidate.dig('kotlin_tuple_listing','coordinates') == coordinates.to_h { |key| [key,'listed'] })
    assert(candidate['gaps'].empty? && candidate.dig('source_identity','state') == 'advertised')
  end

  test('companion-only and case-distinct Maven versions remain visible and incomplete') do
    value, = kotlin_listing_catalog(metadata: { 'kotlin-compiler-embeddable' => %w[2.5.0-RC 2.6.0-rc 2.7.0-dev-10] })
    releases = value.fetch('releases').to_h { |r| [r['version'],r] }
    assert(releases.keys.sort == %w[2.6.0-RC 2.6.0-rc 2.7.0-dev-10])
    assert(releases['2.6.0-RC'].dig('kotlin_tuple_listing','coordinates','org.jetbrains.kotlin:kotlin-compiler-embeddable') == 'not_listed_in_checked_sources')
    assert(releases['2.6.0-RC']['gaps'].include?('kotlin_candidate_tuple_publication_unproven'))
    assert(releases['2.6.0-rc'].dig('kotlin_tuple_listing','coordinates','org.jetbrains.kotlin:kotlin-compiler-embeddable') == 'listed')
    assert(releases['2.7.0-dev-10']['published_at'].nil? && releases['2.7.0-dev-10']['tag'].nil?)
  end

  test('build listing coverage counts exact GitHub and Maven hits and scopes complete absences') do
    build_names = %w[build-2.6.0-RC build-2.6.0-dev-1 build-2.6.0-dev-2]
    value, raw = kotlin_listing_catalog(builds: build_names, metadata: { 'kotlin-native-utils' => %w[2.5.0-RC 2.6.0-RC 2.6.0-dev-1] })
    group = value.dig('tag_inventory','blocked_build_group')
    coverage = group.fetch('listing_coverage')
    assert(group['count'] == 3 && coverage['counts'] == {'listed'=>2,'not_listed_in_checked_sources'=>1,'coverage_unavailable'=>0})
    assert(group.dig('build_channel_coverage', 'counts', 'not_listed_in_checked_build_channels') == 3)
    assert(coverage['inventory_sha256'] == Digest::SHA256.hexdigest(raw))
    assert(coverage['examples'].first['github_release_tags'] == ['v2.6.0-RC'])
    assert(coverage['examples'][1]['maven_coordinates'] == ['org.jetbrains.kotlin:kotlin-native-utils'])
    assert(!value['releases'].any? { |r| build_names.include?(r['tag']) })
    ref = value.dig('kotlin_tuple_publication','maven_sources').find { |r| r['coordinate'] == 'org.jetbrains.kotlin:kotlin-native-utils' }
    assert(ref['sha256'].match?(/\A[0-9a-f]{64}\z/) && ref['version_count'] == 3)
    assert(value.dig('tag_inventory', 'diagnostic_gaps').include?('build_tag_publication_binding_unproven'))
    assert(!value['gaps'].include?('build_tag_publication_binding_unproven') && !group['per_version_assessment_complete'])
  end

  def self.kotlin_publication_coverage(catalog)
    candidate = catalog.fetch('releases').find { |row| row['version'] == '2.6.0-RC' }
    Maintenance::AssessmentCatalog.kotlin_publication_coverage(catalog, candidate, age_cutoff: NOW - 7 * 86_400)
  end

  test('Kotlin release coverage retains standalone tag diagnostics without creating update candidates') do
    value, = kotlin_listing_catalog(builds: %w[build-2.6.0-RC build-2.7.0-dev-10], tags: %w[v3.0.0 arbitrary-tag])
    assert(value['state'] == 'collected' && value['gaps'].empty?)
    assert(value['releases'].map { |release| release['version'] } == ['2.6.0-RC'])
    assert(value.dig('tag_inventory', 'diagnostic_gaps') == %w[build_tag_publication_binding_unproven unrecognized_tag_catalog_entry])
    assert(value.dig('tag_inventory', 'newer_versions') == 2 && value.dig('tag_inventory', 'blocked_build_group', 'count') == 2)
    assert(kotlin_publication_coverage(value)['state'] == 'complete')
  end

  test('Kotlin coverage blocks an intervening official prerelease with missing notes or source despite its age') do
    prerelease = kotlin_record('v2.5.0-RC2', 'Kotlin 2.5.0 RC2', 97).merge(
      'prerelease' => true, 'published_at' => (NOW - 86_400).iso8601, 'body' => '')
    value, = kotlin_listing_catalog(releases: [prerelease])
    coverage = kotlin_publication_coverage(value)
    row = coverage.fetch('blocking_releases').first
    assert(coverage['state'] == 'incomplete' && coverage['blocking_releases'].size == 1)
    assert(row['scope'] == 'selected_interval' && row['version'] == '2.5.0-RC2')
    assert(row['gaps'].include?('unreadable_release_record') && row['gaps'].include?('published_source_tag_missing'))
  end

  test('Kotlin coverage defers a reliably young newer release and blocks uncertain or eligible newer releases') do
    mod = Maintenance::AssessmentCatalog
    stable = kotlin_record('v2.7.0', 'Kotlin 2.7.0', 97).merge('body' => '')
    cutoff = NOW - 7 * 86_400
    [(NOW - 86_400).iso8601, cutoff.iso8601, nil].each_with_index do |date, index|
      value, = kotlin_listing_catalog(releases: [stable.merge('published_at' => date)])
      row = value.fetch('releases').find { |release| release['version'] == '2.7.0' }
      assert(row['gaps'].include?('unreadable_release_record'))
      coverage = kotlin_publication_coverage(value)
      assert(mod.kotlin_age_deferred?(row, cutoff) == index.zero?)
      if index.zero?
        assert(coverage['state'] == 'complete' && coverage['blocking_releases'].empty?)
      else
        assert(coverage['state'] == 'incomplete' && coverage.dig('blocking_releases', 0, 'scope') == 'newer_release_eligibility')
      end
    end
  end

  test('Kotlin coverage blocks unbound exact Maven releases and incomplete authoritative pages') do
    value, = kotlin_listing_catalog(metadata: { 'kotlin-compiler-embeddable' => %w[2.5.0-RC 2.6.0-RC 2.7.0-RC] })
    coverage = kotlin_publication_coverage(value)
    assert(coverage['state'] == 'incomplete' && coverage['gaps'].include?('maven_version_official_release_tag_notes_and_date_unavailable'))
    assert(coverage.dig('blocking_releases', 0, 'scope') == 'newer_release_eligibility')
    value, = kotlin_listing_catalog(full_page: true)
    assert(kotlin_publication_coverage(value)['gaps'].include?('release_catalog_page_limit'))
    value, = kotlin_listing_catalog(releases: [kotlin_record('unorderable', 'Unorderable release', 97)])
    assert(kotlin_publication_coverage(value)['gaps'].include?('unreadable_release_record'))
  end

  test('missing, malformed and capped sources keep absence unavailable while preserving positive siblings') do
    values = %w[2.5.0-RC 2.6.0-RC]
    [nil, '<metadata>', values + Array.new(3999, '2.6.0-RC')].each do |failed|
      value, = kotlin_listing_catalog(metadata: {'kotlin-compiler-embeddable'=>failed},
        builds: %w[build-2.6.0-RC build-2.6.0-dev-1])
      result = value.dig('tag_inventory','blocked_build_group','listing_coverage')
      assert(!value['channels_cross_checked'] && result['counts'] == {'listed'=>1,'not_listed_in_checked_sources'=>0,'coverage_unavailable'=>1})
      assert(value.dig('kotlin_tuple_publication','maven_sources').count { |r| r['state']=='complete' } == 2)
      if failed.nil?
        assert(value.dig('kotlin_tuple_publication','baseline','state') == 'coverage_unavailable')
        assert(value['gaps'].include?('kotlin_baseline_tuple_publication_unproven'))
      end
    end
    value, = kotlin_listing_catalog(builds: ['build-2.6.0-dev-1'], full_page: true)
    result = value.dig('tag_inventory','blocked_build_group','listing_coverage')
    assert(!result['github_pages_complete'] && result['counts']['coverage_unavailable'] == 1)
  end

  def self.build_channel_fixture(versions, listing_overrides: {}, descriptor: {}, resolved: 'b' * 40, build_record: nil, artifact_responses: {})
    mod = Maintenance::AssessmentKotlinBuildChannels
    transport = Object.new; requests = []
    transport.define_singleton_method(:get) do |url, **options|
      requests << [url, options]
      if artifact_responses.key?(url)
        value = artifact_responses.fetch(url)
        raise Maintenance::Failure, 'provider_http_404' if value.nil?
        next value
      end
      if url.end_with?('/maven-metadata.xml')
        path = url.delete_prefix(mod::ROOT + '/')
        scope, artifact = path.split('/').values_at(0, 4)
        values = listing_overrides.fetch([scope, artifact]) { scope == 'bootstrap' ? versions : ['1.0.0'] }
        raise Maintenance::Failure, 'provider_http_404' if values.nil?
        next values if values.is_a?(String)
        next "<metadata><groupId>org.jetbrains.kotlin</groupId><artifactId>#{artifact}</artifactId><versioning><versions>" +
          values.map { |version| "<version>#{version}</version>" }.join + '</versions></versioning></metadata>'
      end
      if url.end_with?('.pom')
        failure = descriptor.fetch('failures', {})[url.split('/')[-2]]
        raise Maintenance::Failure, failure if failure

        version = descriptor.fetch('version', url.split('/')[-2])
        repo = descriptor.fetch('repo', 'https://github.com/JetBrains/kotlin')
        tag = descriptor.fetch('tag', 'b' * 40)
        artifact = url.split('/')[-3]
        body = "<project><groupId>org.jetbrains.kotlin</groupId><artifactId>#{artifact}</artifactId><version>#{version}</version>"
        body += "<scm><url>#{repo}</url><tag>#{tag}</tag></scm>" if tag
        next descriptor.fetch('body', body + '</project>')
      end
      if URI(url).host == Maintenance::AssessmentKotlinBuildRecords::HOST
        raise Maintenance::Failure, 'provider_http_404' if url.include?('/artifacts/')
        raise Maintenance::Failure, 'provider_http_403' unless build_record
        next JSON.generate(build_record.respond_to?(:call) ? build_record.call(url) : build_record)
      end
      JSON.generate('sha' => resolved, 'html_url' => "https://github.com/JetBrains/kotlin/commit/#{resolved}")
    end
    [transport, requests]
  end

  def self.build_channel_evidence(http, versions, after: nil, &schedule_compiler)
    tags = versions.map { |version| { 'name' => 'build-' + version, 'object_sha' => 'a' * 40, 'peeled_sha' => 'b' * 40 } }
    Maintenance::AssessmentKotlinBuildChannels.collect(http, tags, '2.5.0-RC', 'c' * 64, descriptor_after: after, &schedule_compiler)
  end

  test('build channels bind exact listed POMs to agreeing advertised and independent tag targets') do
    versions = %w[2.6.0-dev-1 2.6.0-dev-3 2.6.0-dev-10 2.6.0-dev-2 2.6.0-RC1-1]
    http, requests = build_channel_fixture(versions.reverse)
    result = build_channel_evidence(http, versions + ['2.6.0-rc1-1', '2.6.0-dev-11'])
    assert(result['counts'] == {'listed'=>5,'not_listed_in_checked_build_channels'=>2,'coverage_unavailable'=>0})
    assert(result['descriptor_attempts'].map { |row| row['version_lead'] } == %w[2.6.0-RC1-1 2.6.0-dev-10 2.6.0-dev-3])
    assert(result['descriptor_deferred'] == 2 && result['examples'].size == 4 && result['inventory_sha256'] == 'c' * 64)
    assert(result['descriptor_attempts'].all? { |row| row['state'] == 'descriptor_source_corroborated' &&
      row['advertised_target'] == 'b' * 40 && row['listing_id'] == 'bootstrap/kotlin-compiler' && row['coordinate_verified'] })
    assert(requests.size == 10 && requests.first(4).all? { |url, options| url.end_with?('maven-metadata.xml') &&
      options == { json: false, max_bytes: 128 * 1024, seconds: 10 } })
    assert(requests.drop(4).each_slice(2).all? { |pom, git| pom.first.end_with?('.pom') && pom.last[:max_bytes] == 64 * 1024 &&
      git.first.include?('/commits/refs%2Ftags%2Fbuild-') && git.last[:max_bytes] == 128 * 1024 })
  end

  test('descriptor windows resume by version across listing changes and wrap under the same bound') do
    versions = %w[2.6.0-dev-10 2.6.0-dev-6 2.6.0-dev-5 2.6.0-dev-3 2.6.0-dev-2 2.6.0-dev-1]
    http, requests = build_channel_fixture(versions)
    val = build_channel_evidence(http, versions.reverse, after: '2.6.0-dev-7')
    assert(val['descriptor_attempts'].map { |row| row['version_lead'] } == %w[2.6.0-dev-6 2.6.0-dev-5 2.6.0-dev-3])
    assert(val['descriptor_selection'] == { 'state' => 'advanced', 'after' => '2.6.0-dev-7', 'next_after' => '2.6.0-dev-3' })
    assert(val['descriptor_deferred'] == 3 && requests.size == 10)
    wrapped = build_channel_evidence(http, versions, after: val.dig('descriptor_selection', 'next_after'))
    assert(wrapped['descriptor_attempts'].map { |row| row['version_lead'] } == %w[2.6.0-dev-2 2.6.0-dev-1 2.6.0-dev-10])
    assert(wrapped['membership_sha256'] == val['membership_sha256'] && wrapped['counts'] == val['counts'])
    invalid = build_channel_evidence(http, versions, after: { 'unexpected' => 'cursor' })
    assert(invalid.dig('descriptor_selection', 'after').nil? &&
      invalid['descriptor_attempts'].map { |row| row['version_lead'] } == %w[2.6.0-dev-10 2.6.0-dev-6 2.6.0-dev-5])
    empty = build_channel_evidence(http, ['2.6.0-dev-11'], after: '2.6.0-dev-3')
    assert(empty['descriptor_selection'] == { 'state' => 'no_listed_leads', 'after' => '2.6.0-dev-3', 'next_after' => '2.6.0-dev-3' })
  end

  test('one newest paired dev lead is sampled independently of the rotating descriptors') do
    versions = %w[2.7.0-dev-1 2.6.0-dev-11 2.6.0-dev-10 2.6.0-dev-9 2.6.0-dev-8 2.6.0-dev-7 2.6.0-dev-6 2.6.0-dev-5]
    listings = { ['dev','swift-export-embeddable'] => %w[2.6.0-dev-11 2.6.0-dev-10 2.6.0-dev-9],
      ['dev','kotlin-native-utils'] => %w[2.6.0-dev-10 2.6.0-dev-9] }
    http, requests = build_channel_fixture(versions, listing_overrides: listings)
    result = build_channel_evidence(http, versions.reverse, after: '2.6.0-dev-8')
    assert(result['descriptor_attempts'].map { |attempt| attempt['version_lead'] } == %w[2.6.0-dev-10 2.6.0-dev-7 2.6.0-dev-6])
    assert(result['descriptor_selection'] == { 'state' => 'advanced', 'after' => '2.6.0-dev-8',
      'next_after' => '2.6.0-dev-6', 'priority_version' => '2.6.0-dev-10' })
    assert(result['descriptor_deferred'] == 5 && requests.size == 10)
    wrapped = build_channel_evidence(http, versions, after: result.dig('descriptor_selection', 'next_after'))
    assert(wrapped['descriptor_attempts'].map { |attempt| attempt['version_lead'] } == %w[2.6.0-dev-10 2.6.0-dev-5 2.7.0-dev-1])
    assert(result['membership_sha256'] == wrapped['membership_sha256'])

    new_version = '2.6.0-dev-12'
    advanced_listings = listings.transform_values { |listed| listed + [new_version] }
    next_http, = build_channel_fixture(versions, listing_overrides: advanced_listings)
    resumed = build_channel_evidence(next_http, versions + [new_version], after: '2.6.0-dev-11')
    assert(resumed['descriptor_attempts'].map { |attempt| attempt['version_lead'] } == %w[2.6.0-dev-12 2.6.0-dev-10 2.6.0-dev-9])
    assert(resumed.dig('descriptor_selection', 'next_after') == '2.6.0-dev-9')
  end

  test('priority refusals stay visible and ordinary rotation handles incomplete or small listings') do
    versions = %w[2.6.0-dev-10 2.6.0-dev-9 2.6.0-dev-8 2.6.0-dev-7 2.6.0-dev-6 2.6.0-dev-5]
    listings = { ['dev','swift-export-embeddable'] => versions, ['dev','kotlin-native-utils'] => versions }
    failures = { '2.6.0-dev-10' => 'provider_http_404', '2.6.0-dev-6' => 'provider_request_budget' }
    http, = build_channel_fixture(versions, listing_overrides: listings, descriptor: { 'failures' => failures })
    result = build_channel_evidence(http, versions, after: '2.6.0-dev-8')
    assert(result['descriptor_attempts'].map { |attempt| attempt['reason'] } == ['provider_http_404', nil, 'provider_request_budget'])
    assert(result['descriptor_selection'] == { 'state' => 'provider_refused', 'after' => '2.6.0-dev-8',
      'next_after' => '2.6.0-dev-7', 'priority_version' => '2.6.0-dev-10' })

    partial, = build_channel_fixture(versions, listing_overrides: listings.merge(['bootstrap','kotlin-compiler'] => nil))
    result = build_channel_evidence(partial, versions, after: '2.6.0-dev-8')
    assert(result['descriptor_attempts'].map { |attempt| attempt['version_lead'] } == %w[2.6.0-dev-7 2.6.0-dev-6 2.6.0-dev-5])
    assert(result['descriptor_selection'] == { 'state' => 'listing_incomplete', 'after' => '2.6.0-dev-8', 'next_after' => '2.6.0-dev-8' })

    ordinary, = build_channel_fixture(versions.take(3), listing_overrides: listings)
    result = build_channel_evidence(ordinary, versions.take(3), after: '2.6.0-dev-10')
    assert(result['descriptor_attempts'].map { |attempt| attempt['version_lead'] } == %w[2.6.0-dev-9 2.6.0-dev-8 2.6.0-dev-10])
    assert(!result['descriptor_selection'].key?('priority_version'))
  end

  test('descriptor progress holds on incomplete listings and stops before provider refusals') do
    versions = %w[2.6.0-dev-6 2.6.0-dev-5 2.6.0-dev-4 2.6.0-dev-3 2.6.0-dev-2 2.6.0-dev-1]
    after = versions.first
    partial, = build_channel_fixture(versions, listing_overrides: { ['dev','kotlin-native-utils'] => nil })
    val = build_channel_evidence(partial, versions, after: after)
    assert(val['descriptor_attempts'].first['state'] == 'descriptor_source_corroborated')
    assert(val['descriptor_selection'] == { 'state' => 'listing_incomplete', 'after' => after, 'next_after' => after })
    %w[provider_request_budget provider_total_byte_budget provider_deadline provider_retry_after_active].each do |reason|
      limited, = build_channel_fixture(versions, descriptor: { 'failures' => { '2.6.0-dev-4' => reason } })
      val = build_channel_evidence(limited, versions, after: after)
      assert(val['descriptor_selection'] == { 'state' => 'provider_refused', 'after' => after, 'next_after' => '2.6.0-dev-5' })
      assert(val['descriptor_attempts'][1]['reason'] == reason && val['descriptor_attempts'][2]['state'] == 'descriptor_source_corroborated')
    end
    missing, = build_channel_fixture(versions, descriptor: { 'failures' => { '2.6.0-dev-5' => 'provider_http_404' } })
    val = build_channel_evidence(missing, versions, after: after)
    assert(val['descriptor_attempts'].first['reason'] == 'provider_http_404')
    assert(val['descriptor_selection'] == { 'state' => 'advanced', 'after' => after, 'next_after' => '2.6.0-dev-3' })
  end

  test('build-channel listing failures preserve positive sibling evidence and withhold absence') do
    version = '2.6.0-dev-1'
    [nil, '<metadata>', 'a' * (128 * 1024 + 1), Array.new(4001, '1')].each do |bad|
      http, = build_channel_fixture([version], listing_overrides: { ['dev','kotlin-native-utils'] => bad })
      result = build_channel_evidence(http, [version, '2.6.0-dev-2'])
      assert(result['counts'] == {'listed'=>1,'not_listed_in_checked_build_channels'=>0,'coverage_unavailable'=>1})
      assert(result['sources'].count { |source| source['state'] == 'incomplete' } == 1)
      assert(result['descriptor_attempts'].first['state'] == 'descriptor_source_corroborated')
    end
  end

  test('build-channel descriptors fail closed for absent, unsafe or conflicting source evidence') do
    version = '2.6.0-dev-1'
    cases = [
      [{ 'version' => '2.6.0-dev-2' }, 'b' * 40, 'kotlin_build_descriptor_coordinate_mismatch', false],
      [{ 'tag' => nil }, 'b' * 40, 'kotlin_build_descriptor_scm_unavailable', true],
      [{ 'repo' => 'https://github.com/example/kotlin' }, 'b' * 40, 'kotlin_build_descriptor_repository_unproven', true],
      [{ 'tag' => 'HEAD' }, 'b' * 40, 'kotlin_build_descriptor_immutable_revision_unavailable', true],
      [{ 'tag' => 'a' * 40 }, 'b' * 40, 'kotlin_build_descriptor_advertised_target_mismatch', true],
      [{}, 'a' * 40, 'kotlin_build_descriptor_resolved_target_mismatch', true],
      [{ 'body' => '<!DOCTYPE project><project/>' }, 'b' * 40, 'kotlin_build_descriptor_unsafe', false]
    ]
    cases.each do |descriptor, resolved, reason, coordinate_verified|
      http, requests = build_channel_fixture([version], descriptor: descriptor, resolved: resolved)
      attempt = build_channel_evidence(http, [version])['descriptor_attempts'].first
      assert(attempt['state'] == 'incomplete' && attempt['reason'] == reason && attempt['coordinate_verified'] == coordinate_verified)
      assert(requests.size == (resolved == 'a' * 40 ? 6 : 5))
    end
  end

  def self.public_kotlin_build(version, target = 'b' * 40, **overrides)
    mod = Maintenance::AssessmentKotlinBuildRecords
    { 'id' => 42, 'number' => version, 'status' => 'SUCCESS', 'state' => 'finished', 'personal' => false,
      'buildType' => { 'id' => mod::CONFIGURATION, 'projectId' => mod::PROJECT },
      'revisions' => { 'count' => 1, 'revision' => [{ 'version' => target,
        'vcs-root-instance' => { 'id' => '12', 'vcs-root-id' => 'Kotlin_Master', 'vcsName' => 'jetbrains.git' } }] } }.merge(overrides.transform_keys(&:to_s))
  end

  test('public CI checkout evidence retains the independent Git target and the descriptor gap') do
    version = '2.6.0-dev-10'
    mod = Maintenance::AssessmentKotlinBuildRecords
    listings = { ['dev','swift-export-embeddable'] => [version] }
    http, requests = build_channel_fixture(['1.0.0'], listing_overrides: listings, descriptor: { 'tag' => 'HEAD' },
      build_record: { 'count' => 1, 'build' => [public_kotlin_build(version)] })
    summary = build_channel_evidence(http, [version])
    attempt = summary['descriptor_attempts'].first
    record = attempt['build_record']
    assert(attempt['state'] == 'incomplete' && attempt['reason'] == 'kotlin_build_descriptor_immutable_revision_unavailable')
    assert(record['state'] == 'checkout_revision_corroborated' && record['build_id'] == 42 &&
      record['resolved_git_target'] == 'b' * 40 && record['revision'] == 'b' * 40)
    assert(requests.size == 8 && requests[-2] == [mod.url(version), {json: false, max_bytes: 32 * 1024, seconds: 10}])
    assert(attempt.dig('swift_export_artifact_binding', 'reason') == 'provider_http_404')
    assert(attempt['evidence'].size == 3 && attempt['evidence'].all? { |entry| entry['sha256'].match?(/\A[0-9a-f]{64}\z/) })
  end

  test('public CI checkout checks preserve tag evidence through empty ambiguous and unavailable records') do
    version = '2.6.0-dev-10'
    mod = Maintenance::AssessmentKotlinBuildRecords
    listings = { ['dev','swift-export-embeddable'] => [version] }
    good = public_kotlin_build(version)
    cases = [
      [nil, 'provider_http_403'],
      [{ 'count' => 0, 'build' => [] }, 'kotlin_ci_build_not_observed'],
      [{ 'count' => 1, 'build' => [good], 'nextHref' => '/next' }, 'kotlin_ci_build_lookup_truncated'],
      [{ 'count' => 2, 'build' => [good,good] }, 'kotlin_ci_build_ambiguous'],
      [{ 'count' => 1, 'build' => [good.merge('number' => '2.6.0-dev-11')] }, 'kotlin_ci_build_record_unproven'],
      [{ 'count' => 1, 'build' => [good.merge('personal' => true)] }, 'kotlin_ci_build_record_unproven'],
      [{ 'count' => 1, 'build' => [good.merge('revisions' => { 'count' => 1, 'revision' => [] })] }, 'kotlin_ci_checkout_ambiguous'],
      [{ 'count' => 1, 'build' => [public_kotlin_build(version, 'a' * 40)] }, 'kotlin_ci_checkout_revision_mismatch']
    ]
    cases.each do |page, reason|
      http, = build_channel_fixture(['1.0.0'], listing_overrides: listings, descriptor: { 'tag' => 'HEAD' }, build_record: page)
      record = build_channel_evidence(http, [version])['descriptor_attempts'].first.fetch('build_record')
      assert(record['state'] == 'incomplete' && record['reason'] == reason && record['resolved_git_target'] == 'b' * 40)
    end
    http, requests = build_channel_fixture(['1.0.0'], listing_overrides: listings, descriptor: { 'tag' => 'HEAD' }, resolved: 'a' * 40)
    record = build_channel_evidence(http, [version])['descriptor_attempts'].first.fetch('build_record')
    assert(record['reason'] == 'kotlin_build_descriptor_resolved_target_mismatch' && record['resolved_git_target'].nil?)
    assert(requests.none? { |url, _| URI(url).host == mod::HOST })
  end

  test('public TeamCity retrieval accepts one exact read-only query without authorization headers') do
    mod = Maintenance::AssessmentKotlinBuildRecords
    url = mod.url('2.6.0-dev-10')
    Dir.mktmpdir do |dir|
      http = Maintenance::AssessmentHTTP.new(dir, token: 'fixture-secret')
      calls = []
      http.define_singleton_method(:curl_request) do |target, headers, payload|
        calls << [target, headers, payload]
        ['{"count":0,"build":[]}', '200', '']
      end
      assert(http.get(url) == {'count'=>0,'build'=>[]})
      assert(calls.size == 1 && calls.first[0] == url && calls.first[2].nil? &&
        calls.first[1].include?('Accept: application/json') && calls.first[1].none? { |value| value.include?('fixture-secret') })
      [url + '&fields=private', url.sub('/builds?', '/buildTypes?'), url.sub('/guestAuth/', '/httpAuth/'),
        url.sub('2.6.0-dev-10', '2.6.0')].each do |bad|
        reject('Unsupported assessment URL') { http.get(bad) }
      end
      reject('Unsupported assessment URL') { http.packet(url, {'post'=>true}) }
      assert(http.requests == 1)
    end
  end

  def self.ci_artifact_fixture(artifact: Maintenance::AssessmentKotlinBuildArtifactBinding::ARTIFACT, version: '2.6.0-dev-10', padding: 0)
    mod = Maintenance::AssessmentKotlinBuildArtifactBinding
    listing = { ['dev',artifact] => [version] }
    ci = mod.ci_url(42, version, 'content', artifact: artifact)
    metadata_url = mod.ci_url(42, version, 'metadata', artifact: artifact)
    member = mod.member(version, artifact: artifact)
    registry = Maintenance::AssessmentKotlinBuildChannels::ROOT + '/dev/' + member.delete_prefix('maven.zip!/')
    body = "PK\x03\x04fixture-archive".b + 'x'.b * padding
    metadata = { 'name' => mod.filename(version, artifact: artifact), 'fullName' => member, 'size' => body.bytesize }
    { version: version, listing: listing, ci: ci, metadata_url: metadata_url, registry: registry, body: body, metadata: metadata }
  end

  def self.ci_artifact_responses(fixture)
    { fixture.fetch(:metadata_url) => JSON.generate(fixture.fetch(:metadata)),
      fixture.fetch(:ci) => fixture.fetch(:body), fixture.fetch(:registry) => fixture.fetch(:body) }
  end

  def self.ci_artifact_result(fixture, overrides: {}, checkout_revision: 'b' * 40)
    version = fixture.fetch(:version)
    responses = ci_artifact_responses(fixture).merge(overrides)
    http, requests = build_channel_fixture(['1.0.0'], listing_overrides: fixture.fetch(:listing),
      descriptor: { 'tag' => 'HEAD' }, build_record: { 'count' => 1, 'build' => [public_kotlin_build(version, checkout_revision)] },
      artifact_responses: responses)
    [build_channel_evidence(http, [version])['descriptor_attempts'].first, requests]
  end

  test('exact Kotlin CI and Maven JAR bytes bind one coordinate to the corroborated checkout') do
    f = ci_artifact_fixture
    attempt, requests = ci_artifact_result(f)
    proof = attempt.fetch('artifact_binding')
    assert(attempt['state'] == 'incomplete' && proof['state'] == 'published_bytes_match_checkout')
    assert(proof['build_id'] == 42 && proof['revision'] == 'b' * 40 && proof['checkout_sha256'] == Maintenance.digest(attempt['build_record']))
    assert(proof['listing_sha256'].match?(/\A[0-9a-f]{64}\z/))
    assert(proof['ci_artifact'] == proof['registry_artifact'] && proof['ci_artifact'] ==
      { 'sha256' => Digest::SHA256.hexdigest(f[:body]), 'bytes' => f[:body].bytesize })
    assert(requests.last(3).map(&:first) == f.values_at(:metadata_url,:ci,:registry))
    assert(requests.last(2).all? { |_, options| options == { json: false, max_bytes: f[:body].bytesize, seconds: 10 } })
  end

  test('Kotlin artifact binding requires the exact member, matching complete bytes and a corroborated checkout') do
    f = ci_artifact_fixture; metadata = f.fetch(:metadata); mod = Maintenance::AssessmentKotlinBuildArtifactBinding
    [
      [{f[:metadata_url] => JSON.generate(metadata.merge('fullName'=>'maven.zip!/different.jar'))}, 'kotlin_ci_artifact_member_mismatch', 1],
      [{f[:metadata_url] => JSON.generate(metadata.merge('size'=>mod::ARTIFACT_BYTES+1))}, 'kotlin_ci_artifact_size_unavailable_or_out_of_scope', 1],
      [{f[:ci] => f[:body].byteslice(0..-2)}, 'kotlin_ci_artifact_body_unproven', 2],
      [{f[:ci] => 'a' * f[:body].bytesize}, 'kotlin_ci_artifact_body_unproven', 2],
      [{f[:registry] => nil}, 'provider_http_404', 3],
      [{f[:registry] => f[:body].sub('fixture','changed')}, 'kotlin_ci_artifact_digest_mismatch', 3]
    ].each do |overrides, reason, reads|
      attempt, requests = ci_artifact_result(f, overrides: overrides)
      proof = attempt.fetch('artifact_binding')
      assert(proof['state'] == 'incomplete' && proof['reason'] == reason && proof['evidence'].size == reads)
      assert(requests.count { |url, _| f.values_at(:metadata_url,:ci,:registry).include?(url) } == reads)
      assert(attempt['build_record']['state'] == 'checkout_revision_corroborated')
      assert(proof['ci_artifact']['sha256'] != proof['registry_artifact']['sha256']) if reason.end_with?('_digest_mismatch')
    end
    attempt, requests = ci_artifact_result(f, checkout_revision: 'a' * 40)
    assert(!attempt.key?('artifact_binding') && requests.size == 7)
    f[:listing].delete(['dev',mod::ARTIFACT])
    f[:listing][['dev','kotlin-compiler-embeddable']] = [f[:version]]
    attempt, requests = ci_artifact_result(f)
    assert(!attempt.key?('artifact_binding') && requests.size == 7)
  end

  test('empty Kotlin member metadata checks only the enclosing archive and preserves the incomplete binding') do
    mod = Maintenance::AssessmentKotlinBuildArtifactBinding
    empty = JSON.generate('name' => '', 'fullName' => '')
    archive = mod.archive_metadata_url(42)
    [
      [empty, { 'state' => 'unavailable' }],
      [JSON.generate('name' => 'maven.zip', 'fullName' => 'maven.zip', 'size' => 430_000_000),
        { 'state' => 'observed', 'declared_bytes' => 430_000_000 }],
      [JSON.generate('name' => 'maven.zip', 'fullName' => 'other.zip', 'size' => 500),
        { 'state' => 'incomplete', 'reason' => 'kotlin_ci_archive_metadata_unproven' }],
      ['{', { 'state' => 'incomplete', 'reason' => 'kotlin_ci_archive_metadata_invalid' }],
      [nil, { 'state' => 'incomplete', 'reason' => 'provider_http_404' }]
    ].each do |body, diagnostic|
      f = ci_artifact_fixture
      attempt, requests = ci_artifact_result(f, overrides: { f[:metadata_url] => empty, archive => body })
      proof = attempt.fetch('artifact_binding')
      assert(proof['state'] == 'incomplete' && proof['reason'] == 'kotlin_ci_artifact_metadata_unavailable')
      assert(proof['archive_metadata'] == diagnostic && attempt.dig('build_record', 'state') == 'checkout_revision_corroborated')
      assert(proof['evidence'].map { |entry| entry['url'] } == [f[:metadata_url], archive])
      assert(requests.last == [archive, { json: false, max_bytes: mod::METADATA_BYTES, seconds: mod::SECONDS_PER_READ }])
      assert(!proof.key?('authority') && !proof.key?('ci_artifact') && !proof.key?('registry_artifact'))
    end

    exporter = ci_artifact_fixture(artifact: mod::SWIFT_EXPORT)
    attempt, = ci_artifact_result(exporter, overrides: { exporter[:metadata_url] => empty, archive => empty })
    assert(attempt.dig('swift_export_artifact_binding', 'archive_metadata', 'state') == 'unavailable')

    f = ci_artifact_fixture
    conflicting = JSON.generate('name' => '', 'fullName' => '', 'size' => 0)
    attempt, requests = ci_artifact_result(f, overrides: { f[:metadata_url] => conflicting })
    assert(attempt.dig('artifact_binding', 'reason') == 'kotlin_ci_artifact_member_mismatch')
    assert(requests.last.first == f[:metadata_url] && !attempt['artifact_binding'].key?('archive_metadata'))
  end

  test('Kotlin enclosing archive diagnostics are exact bounded GET metadata and share the HTTP cache') do
    mod = Maintenance::AssessmentKotlinBuildArtifactBinding
    archive = mod.archive_metadata_url(42)
    Dir.mktmpdir do |dir|
      http = Maintenance::AssessmentHTTP.new(dir, token: 'fixture-secret')
      calls = []
      http.define_singleton_method(:curl_request) do |url, headers, payload|
        calls << [url, headers, payload]
        ['{"name":"","fullName":""}', '200', '']
      end
      2.times { assert(http.get(archive, max_bytes: mod::METADATA_BYTES) == mod::EMPTY_METADATA) }
      assert(calls.size == 1 && calls.first[0] == archive && calls.first[2].nil?)
      assert(calls.first[1].include?('Accept: application/json') && calls.first[1].none? { |header| header.include?('fixture-secret') })
      [archive.sub('/metadata/', '/content/'), archive.sub('/metadata/', '/children/'),
        archive.sub('maven.zip', 'other.zip'), archive.sub('/id:42/', '/id:0/'), archive + '&extra=1'].each do |url|
        reject('Unsupported assessment URL') { http.get(url, max_bytes: mod::METADATA_BYTES) }
      end
      reject('Unsupported assessment URL') { http.get(archive, max_bytes: mod::METADATA_BYTES + 1) }
      reject('Unsupported assessment URL') { http.packet(archive, { 'post' => true }) }
      assert(http.requests == 1 && http.receipts.size == 1)
    end
  end

  test('Kotlin JAR transport permits only named CI members and exact scoped registry delivery') do
    f = ci_artifact_fixture; mod = Maintenance::AssessmentKotlinBuildArtifactBinding
    Dir.mktmpdir do |dir|
      http = Maintenance::AssessmentHTTP.new(dir, token: 'fixture-secret')
      calls = []
      http.define_singleton_method(:curl_request) do |url, headers, payload|
        calls << [url,headers,payload]
        ['body', '200', '']
      end
      assert(http.get(f[:ci], json: false, max_bytes: 4096) == 'body')
      assert(http.get(f[:metadata_url], json: false, max_bytes: 4096) == 'body')
      assert(calls[0][1].include?('Accept: */*') && calls[1][1].include?('Accept: application/json'))
      assert(calls.none? { |_,headers,_| headers.any? { |line| line.include?('fixture-secret') } })
      [f[:ci].split('!/').first, f[:ci].sub('.jar','-sources.jar'), f[:ci].sub('/id:42/','/id:0/'),
        f[:ci].sub('/2.6.0-dev-10/','/2.6.0-dev-11/'), f[:ci] + '?extra=true'].each do |url|
        reject('Unsupported assessment URL') { http.get(url, max_bytes: 4096) }
      end
      reject('Unsupported assessment URL') { http.get(f[:ci], max_bytes: mod::ARTIFACT_BYTES + 1) }
      reject('Unsupported assessment URL') { http.get(f[:metadata_url], max_bytes: mod::METADATA_BYTES + 1) }
      reject('Unsupported assessment URL') { http.packet(f[:ci], {'post'=>true}) }
      assert(http.requests == 2)
    end
    channels = Maintenance::AssessmentKotlinBuildChannels
    host = Maintenance::AssessmentJetBrainsDelivery::HOST
    path = channels.redirect_path(f[:registry])
    location = "https://#{host}#{path}?Expires=1&Key-Pair-Id=fixture&Signature=test-signed-value&v=1"
    check_jetbrains_redirect_accounting(f[:registry], location, mod::ARTIFACT_BYTES)
    reject('kotlin_build_descriptor_redirect_scope') { channels.redirect_target(f[:registry].sub('.jar','-sources.jar'), "Location: #{location}\r\n") }
    reject('kotlin_build_descriptor_redirect_scope') { channels.redirect_target(f[:registry], "Location: #{location.sub('kotlin-native-utils','kotlin-compiler-embeddable')}\r\n") }
  end

  test('Swift exporter binds only one listed checkout after the existing utility probes') do
    mod = Maintenance::AssessmentKotlinBuildArtifactBinding
    large = ci_artifact_fixture(artifact: mod::SWIFT_EXPORT, padding: Maintenance::AssessmentHTTP::MAX_BYTES)
    older = ci_artifact_fixture(artifact: mod::SWIFT_EXPORT, version: '2.6.0-dev-9')
    native = ci_artifact_fixture
    versions = [large[:version], older[:version]]
    listings = { ['dev',mod::SWIFT_EXPORT] => versions, ['dev',mod::ARTIFACT] => [native.fetch(:version)] }
    responses = [large, older, native].map { |fixture| ci_artifact_responses(fixture) }.reduce(:merge)
    records = lambda do |url|
      version = URI.decode_www_form(URI(url).query).to_h.fetch('locator')[/number:([^,]+)/, 1]
      { 'count' => 1, 'build' => [public_kotlin_build(version)] }
    end
    http, requests = build_channel_fixture([], listing_overrides: listings, descriptor: { 'tag' => 'HEAD' },
      build_record: records, artifact_responses: responses)
    newer_attempt, older_attempt = build_channel_evidence(http, versions).fetch('descriptor_attempts')
    exporter = newer_attempt.fetch('swift_export_artifact_binding')
    assert(exporter['state'] == 'published_bytes_match_checkout' && exporter['coordinate'] == 'org.jetbrains.kotlin:swift-export-embeddable')
    assert(exporter['ci_artifact'] == exporter['registry_artifact'] &&
      exporter['registry_artifact'] == { 'sha256' => Digest::SHA256.hexdigest(large[:body]), 'bytes' => large[:body].bytesize })
    assert(newer_attempt.dig('artifact_binding','state') == 'published_bytes_match_checkout')
    assert(older_attempt.dig('build_record','state') == 'checkout_revision_corroborated' && !older_attempt.key?('swift_export_artifact_binding'))
    assert(requests.last(3).map(&:first) == large.values_at(:metadata_url, :ci, :registry))
    assert(requests.last(2).all? { |_, options| options == { json: false, max_bytes: large[:body].bytesize, seconds: 10 } })
  end

  test('Swift exporter rejects missing, oversized, short or mismatched content') do
    mod = Maintenance::AssessmentKotlinBuildArtifactBinding
    fixture = ci_artifact_fixture(artifact: mod::SWIFT_EXPORT)
    cases = [
      [{ fixture[:metadata_url] => nil }, 'provider_http_404'],
      [{ fixture[:metadata_url] => JSON.generate(fixture[:metadata].merge('size' => mod::SWIFT_EXPORT_BYTES + 1)) },
        'kotlin_ci_artifact_size_unavailable_or_out_of_scope'],
      [{ fixture[:ci] => fixture[:body].byteslice(0..-2) }, 'kotlin_ci_artifact_body_unproven'],
      [{ fixture[:registry] => fixture[:body].sub('fixture', 'changed') }, 'kotlin_ci_artifact_digest_mismatch']
    ]
    cases.each do |overrides, reason|
      attempt, = ci_artifact_result(fixture, overrides: overrides)
      assert(attempt.dig('build_record','state') == 'checkout_revision_corroborated')
      proof = attempt.fetch('swift_export_artifact_binding')
      assert(proof['state'] == 'incomplete' && proof['reason'] == reason && !proof.key?('authority'))
    end
    invalid_checkout, requests = ci_artifact_result(fixture, checkout_revision: 'a' * 40)
    assert(!invalid_checkout.key?('swift_export_artifact_binding') && requests.size == 7)
  end

  test('the larger provider limit is scoped to the exact read-only Swift exporter content routes') do
    mod = Maintenance::AssessmentKotlinBuildArtifactBinding
    f = ci_artifact_fixture(artifact: mod::SWIFT_EXPORT)
    native = ci_artifact_fixture
    channels = Maintenance::AssessmentKotlinBuildChannels
    host = Maintenance::AssessmentJetBrainsDelivery::HOST
    path = channels.redirect_path(f[:registry])
    location = "https://#{host}#{path}?Expires=1&Key-Pair-Id=fixture&Signature=test-signed-value&v=1"
    check_jetbrains_redirect_accounting(f[:registry], location, mod::SWIFT_EXPORT_BYTES)
    reject('kotlin_build_descriptor_redirect_scope') do
      channels.redirect_target(f[:registry], "Location: #{location.sub(mod::SWIFT_EXPORT, mod::ARTIFACT)}\r\n")
    end

    Dir.mktmpdir do |dir|
      http = Maintenance::AssessmentHTTP.new(dir, transport: ->(_url) { f[:body] })
      limit = mod::SWIFT_EXPORT_BYTES
      assert(http.get(f[:ci], json: false, max_bytes: limit) == f[:body])
      assert(http.get(f[:registry], json: false, max_bytes: limit) == f[:body])
      [f[:metadata_url], f[:ci] + '?extra=true', f[:ci].split('!/').first, f[:ci].sub('.jar','-sources.jar'),
        f[:registry].sub('/dev/', '/bootstrap/'), f[:registry].sub('.jar', '.pom'), f[:registry] + '?extra=true',
        f[:registry].sub(mod::SWIFT_EXPORT, 'kotlin-compiler'),
        "https://#{host}#{path}", native[:registry], native[:ci], 'https://api.github.com/repos/example/owner'].each do |url|
        reject('invalid_provider_response_limit') { http.get(url, max_bytes: limit) }
      end
      reject('invalid_provider_response_limit') { http.get(f[:ci], max_bytes: limit + 1) }
      reject('invalid_provider_response_limit') { http.fetch(f[:registry], { 'post' => true }, max_bytes: limit) }
      reject('Unsupported assessment URL') { http.get(f[:ci].sub('https:', 'http:'), max_bytes: limit) }
      assert(http.requests == 2)
    end
  end

  test('compiler dev sampling follows the priority checkout and requires both companion byte matches') do
    mod = Maintenance::AssessmentKotlinBuildArtifactBinding
    compiler = ci_artifact_fixture(artifact: mod::COMPILER, padding: mod::SWIFT_EXPORT_BYTES)
    native = ci_artifact_fixture
    swift = ci_artifact_fixture(artifact: mod::SWIFT_EXPORT)
    fixtures = [compiler, native, swift]
    version = compiler.fetch(:version)
    versions = [version, *%w[2.6.0-dev-9 2.6.0-dev-8 2.6.0-dev-7]]
    listings = fixtures.map { |fixture| fixture.fetch(:listing) }.reduce(:merge)
    responses = fixtures.map { |fixture| ci_artifact_responses(fixture) }.reduce(:merge)
    records = { 'count' => 1, 'build' => [public_kotlin_build(version)] }

    http, requests = build_channel_fixture(versions, listing_overrides: listings, descriptor: { 'tag' => 'HEAD' },
      build_record: records, artifact_responses: responses)
    attempts = build_channel_evidence(http, versions).fetch('descriptor_attempts')
    proof = attempts.first.fetch(mod::COMPILER_PROOF)
    assert(proof['state'] == mod::MATCHED && proof['coordinate'] == 'org.jetbrains.kotlin:kotlin-compiler-embeddable')
    assert(proof['ci_artifact'] == proof['registry_artifact'] && proof['build_id'] == 42)
    assert(attempts.drop(1).none? { |attempt| attempt.key?(mod::COMPILER_PROOF) })
    assert(requests.last(3).map(&:first) == compiler.values_at(:metadata_url, :ci, :registry))
    assert(requests[-3][1] == { json: false, max_bytes: mod::METADATA_BYTES, seconds: mod::SECONDS_PER_READ })
    assert(requests.last(2).all? { |_, options| options == { json: false, max_bytes: compiler[:body].bytesize, seconds: 20 } })

    http, requests = build_channel_fixture(versions, listing_overrides: listings, descriptor: { 'tag' => 'HEAD' },
      build_record: records, artifact_responses: responses.merge(swift[:registry] => nil))
    attempt = build_channel_evidence(http, versions).fetch('descriptor_attempts').first
    assert(attempt.dig(mod::COMPILER_PROOF, 'reason') == 'kotlin_ci_compiler_companions_unproven' &&
      requests.none? { |url, _| compiler.values_at(:metadata_url, :ci, :registry).include?(url) })
    assert(attempt.dig('artifact_binding', 'state') == mod::MATCHED)

    http, requests = build_channel_fixture(versions, listing_overrides: listings.merge(['dev', mod::COMPILER] => ['1.0.0']),
      descriptor: { 'tag' => 'HEAD' }, build_record: records, artifact_responses: responses)
    attempt = build_channel_evidence(http, versions).fetch('descriptor_attempts').first
    assert(attempt.dig(mod::COMPILER_PROOF, 'reason') == 'kotlin_ci_compiler_dev_listing_unavailable')
    assert(requests.none? { |url, _| compiler.values_at(:metadata_url, :ci, :registry).include?(url) })

    http, requests = build_channel_fixture(versions, listing_overrides: listings, descriptor: { 'tag' => 'HEAD' },
      build_record: records, artifact_responses: responses.merge(
        compiler[:metadata_url] => JSON.generate(compiler[:metadata].merge('size' => mod::COMPILER_BYTES + 1))))
    attempt = build_channel_evidence(http, versions).fetch('descriptor_attempts').first
    assert(attempt.dig(mod::COMPILER_PROOF, 'reason') == 'kotlin_ci_artifact_size_unavailable_or_out_of_scope' &&
      requests.last.first == compiler[:metadata_url])
  end

  test('a late compiler sample follows selected evidence and requires room for both bodies') do
    binding = Maintenance::AssessmentKotlinBuildArtifactBinding
    compiler = ci_artifact_fixture(artifact: binding::COMPILER, padding: 64 * 1024)
    fixtures = [compiler, ci_artifact_fixture, ci_artifact_fixture(artifact: binding::SWIFT_EXPORT)]
    version = compiler.fetch(:version)
    versions = [version, *%w[2.6.0-dev-9 2.6.0-dev-8 2.6.0-dev-7]]
    listings = fixtures.map { |fixture| fixture.fetch(:listing) }.reduce(:merge)
    responses = fixtures.map { |fixture| ci_artifact_responses(fixture) }.reduce(:merge)
    records = { 'count' => 1, 'build' => [public_kotlin_build(version)] }
    selected = 'https://api.github.com/repos/example/owner/releases'
    content_size = compiler.fetch(:body).bytesize
    cap = 1024 * 1024

    [false, true].each do |limited|
      Dir.mktmpdir do |directory|
        fixture, requests = build_channel_fixture(versions, listing_overrides: listings, descriptor: { 'tag' => 'HEAD' },
          build_record: records, artifact_responses: responses)
        selected_bytes = nil
        transport = ->(url) { url == selected ? 'a' * selected_bytes : fixture.get(url) }
        http = Maintenance::AssessmentHTTP.new(directory, transport: transport, max_total_bytes: cap)
        sample = nil
        channel = build_channel_evidence(http, versions) { |work| sample = work }
        attempt = channel.fetch('descriptor_attempts').first
        assert(attempt.dig(binding::COMPILER_PROOF, 'reason') == 'kotlin_ci_compiler_deferred_until_selected_evidence')
        assert(requests.map(&:first).intersection(compiler.values_at(:metadata_url, :ci, :registry)).empty?)
        cursor = channel.fetch('descriptor_selection').dup

        # The constrained case leaves enough capacity for metadata and one
        # body. Starting either body would still leave an incomplete proof.
        selected_bytes = limited ? cap - http.charged_bytes - content_size - binding::METADATA_BYTES : 16
        http.get(selected, json: false, max_bytes: selected_bytes)
        sample.call
        urls = http.receipts.map { |receipt| receipt.fetch('url') }
        proof = attempt.fetch(binding::COMPILER_PROOF)
        if limited
          assert(proof['reason'] == 'provider_total_byte_budget' && !proof.key?('ci_artifact'))
          assert(urls.last(2) == [selected, compiler.fetch(:metadata_url)])
        else
          assert(proof['state'] == binding::MATCHED && proof['ci_artifact'] == proof['registry_artifact'])
          assert(urls.last(4) == [selected, *compiler.values_at(:metadata_url, :ci, :registry)])
        end
        assert(channel.fetch('descriptor_selection') == cursor)
      end
    end
  end

  test('late compiler preflight reports exhausted shared capacity without transport') do
    binding = Maintenance::AssessmentKotlinBuildArtifactBinding
    channels = Maintenance::AssessmentKotlinBuildChannels
    proof = { 'state' => 'incomplete', 'version' => '2.6.0-dev-10', 'coordinate' => 'org.jetbrains.kotlin:' + binding::COMPILER }
    cases = { 'provider_request_budget' => { max_requests: 3 }, 'provider_deadline' => { seconds: 49 } }
    Dir.mktmpdir do |directory|
      cases.each do |reason, limits|
        http = Maintenance::AssessmentHTTP.new(directory, **limits, transport: ->(_url) { raise 'Unexpected transport' })
        result = channels.collect_deferred_compiler(http, nil, nil, proof)
        assert(result == proof.merge('reason' => reason) && http.requests.zero?)
      end
    end
  end

  test('the compiler response ceiling covers only exact read-only content and signed delivery') do
    mod = Maintenance::AssessmentKotlinBuildArtifactBinding
    channels = Maintenance::AssessmentKotlinBuildChannels
    compiler = ci_artifact_fixture(artifact: mod::COMPILER)
    path = channels.redirect_path(compiler[:registry])
    host = Maintenance::AssessmentJetBrainsDelivery::HOST
    location = "https://#{host}#{path}?Expires=1&Key-Pair-Id=fixture&Signature=test-signed-value&v=1"
    check_jetbrains_redirect_accounting(compiler[:registry], location, mod::COMPILER_BYTES)
    reject('kotlin_build_descriptor_redirect_scope') do
      channels.redirect_target(compiler[:registry], "Location: #{location.sub('.jar?', '-sources.jar?')}\r\n")
    end

    Dir.mktmpdir do |dir|
      http = Maintenance::AssessmentHTTP.new(dir, transport: ->(_url) { compiler[:body] })
      limit = mod::COMPILER_BYTES
      assert(http.get(compiler[:ci], json: false, max_bytes: limit) == compiler[:body])
      assert(http.get(compiler[:registry], json: false, max_bytes: limit) == compiler[:body])
      [compiler[:metadata_url], compiler[:ci].split('!/').first, compiler[:ci].sub('.jar','-sources.jar'),
        compiler[:registry].sub('/dev/', '/bootstrap/'), compiler[:registry] + '?extra=true',
        compiler[:registry].sub(compiler[:version], '2.6.0-dev-9'), "https://#{host}#{path}"].each do |url|
        reject('invalid_provider_response_limit') { http.get(url, max_bytes: limit) }
      end
      reject('invalid_provider_response_limit') { http.get(compiler[:ci], max_bytes: limit + 1) }
      reject('invalid_provider_response_limit') { http.fetch(compiler[:registry], { 'post' => true }, max_bytes: limit) }
      assert(http.requests == 2)
    end
  end

  def self.retained_kotlin_packet(root, compiler: false)
    channels = Maintenance::AssessmentKotlinBuildChannels
    fixture = ci_artifact_fixture
    version = fixture.fetch(:version)
    binding = Maintenance::AssessmentKotlinBuildArtifactBinding
    fixtures = [fixture]
    versions = [version]
    if compiler
      fixtures += [ci_artifact_fixture(artifact: binding::SWIFT_EXPORT), ci_artifact_fixture(artifact: binding::COMPILER)]
      versions += %w[2.6.0-dev-9 2.6.0-dev-8 2.6.0-dev-7]
    end
    refs = versions.map { |v| "#{'b' * 40}\trefs/tags/build-#{v}\n" }.join
    listings = fixtures.map { |entry| entry.fetch(:listing) }.reduce(:merge)
    responses = fixtures.map { |entry| ci_artifact_responses(entry) }.reduce(:merge)
    provider, = build_channel_fixture(versions.drop(1), listing_overrides: listings, descriptor: { 'tag' => 'HEAD' },
      build_record: { 'count' => 1, 'build' => [public_kotlin_build(version)] }, artifact_responses: responses)
    run_id = 'e' * 32
    directory = File.join(root, '.maintenance', 'release-assessments', run_id)
    evidence = File.join(directory, 'evidence')
    FileUtils.mkdir_p(evidence)
    started = Time.now.utc.iso8601
    http = Maintenance::AssessmentHTTP.new(evidence, transport: ->(url) { provider.get(url) },
      tag_transport: ->(_repo, seconds:) { refs })
    tag_refs = http.tag_refs(channels::REPOSITORY)
    inventory_sha = Digest::SHA256.hexdigest(tag_refs)
    result = channels.collect(http, Maintenance::AssessmentCatalog.tag_records(tag_refs), '2.5.0-RC', inventory_sha)
    report = { 'schema' => 1, 'kind' => 'local_release_assessment', 'state' => 'incomplete', 'run_id' => run_id,
      'created_at' => started, 'operation_state' => 'assessment_packet_recorded',
      'source_sha256' => 'a' * 64, 'git' => { 'head' => 'b' * 40, 'index_sha256' => 'c' * 64 },
      'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false,
      'provider_evidence' => http.receipts, 'catalogs' => { 'kotlin' => { 'repository' => channels::REPOSITORY,
        'tag_inventory' => { 'sha256' => inventory_sha, 'blocked_build_group' => { 'build_channel_coverage' => result } } } } }
    [File.join(directory, 'report.json'), report, result.fetch('descriptor_attempts').first]
  end

  def self.write_retained_kotlin_packet(path, report)
    report['packet_sha256'] = Maintenance.digest(report.reject { |key, _| key == 'packet_sha256' })
    File.write(path, JSON.generate(report))
  end

  test('retained Kotlin dev artifact verification replays captured evidence independently of current source or age') do
    Dir.mktmpdir do |temp|
      root = File.realpath(temp)
      path, report, attempt = retained_kotlin_packet(root)
      write_retained_kotlin_packet(path, report)
      before = File.binread(path)
      replay = Maintenance::AssessmentKotlinArtifactReplay.verify(root, path, now: Time.now.utc + 32 * 86_400)
      proof = attempt.fetch('artifact_binding')
      assert(replay['state'] == 'historical_artifacts_verified' && replay['packet_sha256'] == report['packet_sha256'])
      assert(replay['verified'] == [proof.slice('version', 'coordinate', 'build_id', 'revision', 'ci_artifact')])
      assert(replay['git'] == report['git'] && replay['assessment_started_at'] == report['created_at'])
      assert(replay['provider_requests'].zero? && !replay['freshness_renewed'] &&
        !replay['adoption_authorized'] && !replay['pr_creation_authorized'] && !replay['retirement_authorized'])
      assert(File.binread(path) == before)
      proof['state'] = 'incomplete'
      write_retained_kotlin_packet(path, report)
      replay = Maintenance::AssessmentKotlinArtifactReplay.verify(root, path)
      assert(replay['state'] == 'incomplete' && replay['unverified_artifact_checks'] == 1 && replay['verified'].empty?)
    end
  end

  test('retained Kotlin artifact verification refuses resealed claims, duplicate receipts, and missing or changed bytes') do
    mod = Maintenance::AssessmentKotlinArtifactReplay
    Dir.mktmpdir do |temp|
      root = File.realpath(temp)
      path, report, attempt = retained_kotlin_packet(root)
      proof = attempt.fetch('artifact_binding')
      captured = proof.fetch('ci_artifact').fetch('sha256')
      body_path = File.join(File.dirname(path), 'evidence', captured + '.body')
      body = File.binread(body_path)

      proof['ci_artifact']['sha256'] = 'a' * 64
      write_retained_kotlin_packet(path, report)
      reject('artifact proof did not reproduce') { mod.verify(root, path) }
      proof['ci_artifact']['sha256'] = captured

      target = attempt['advertised_target']
      attempt['advertised_target'] = 'a' * 40
      write_retained_kotlin_packet(path, report)
      reject('tag target changed') { mod.verify(root, path) }
      attempt['advertised_target'] = target

      receipts = report.fetch('provider_evidence')
      receipts << receipts.first.dup
      write_retained_kotlin_packet(path, report)
      reject('receipt is missing or ambiguous') { mod.verify(root, path) }
      receipts.pop
      original_time = receipts.first['retrieved_at']
      receipts.first['retrieved_at'] = (Time.iso8601(report['created_at']) - 1).iso8601
      write_retained_kotlin_packet(path, report)
      reject('Invalid retained Kotlin provider receipt') { mod.verify(root, path) }
      receipts.first['retrieved_at'] = original_time
      write_retained_kotlin_packet(path, report)

      File.binwrite(body_path, body + 'extra')
      reject('artifact proof did not reproduce') { mod.verify(root, path) }
      File.unlink(body_path)
      reject('artifact proof did not reproduce') { mod.verify(root, path) }
      raw = File.join(root, 'outside.body')
      File.binwrite(raw, body)
      File.symlink(raw, body_path)
      reject('artifact proof did not reproduce') { mod.verify(root, path) }
    end
  end

  test('retained compiler replay rechecks all three coordinates and refuses a changed priority or companion scope') do
    mod = Maintenance::AssessmentKotlinArtifactReplay
    Dir.mktmpdir do |temp|
      root = File.realpath(temp)
      path, report, attempt = retained_kotlin_packet(root, compiler: true)
      write_retained_kotlin_packet(path, report)
      verified = mod.verify(root, path).fetch('verified')
      assert(verified.map { |entry| entry['coordinate'] } == %w[org.jetbrains.kotlin:kotlin-native-utils
        org.jetbrains.kotlin:swift-export-embeddable org.jetbrains.kotlin:kotlin-compiler-embeddable])
      assert(verified.map { |entry| entry['build_id'] }.uniq == [42])

      selection = report.dig('catalogs', 'kotlin', 'tag_inventory', 'blocked_build_group', 'build_channel_coverage', 'descriptor_selection')
      priority_version = selection.delete('priority_version')
      write_retained_kotlin_packet(path, report)
      reject('compiler proof scope changed') { mod.verify(root, path) }
      selection['priority_version'] = priority_version
      attempt.fetch('artifact_binding')['state'] = 'incomplete'
      write_retained_kotlin_packet(path, report)
      reject('compiler proof scope changed') { mod.verify(root, path) }
    end
  end

  test('dense unbound build coverage retains a compact hash of every classified tag') do
    names = 600.times.map { |i| "build-2.6.0-dev-#{i}" }
    first, = kotlin_listing_catalog(builds: names)
    second, = kotlin_listing_catalog(builds: names.reverse)
    changed, = kotlin_listing_catalog(builds: names.drop(1))
    first = first.dig('tag_inventory','blocked_build_group','listing_coverage')
    second = second.dig('tag_inventory','blocked_build_group','listing_coverage')
    changed = changed.dig('tag_inventory','blocked_build_group','listing_coverage')
    assert(first['counts']['not_listed_in_checked_sources'] == 600 && first['examples'].size <= 4 && JSON.generate(first).bytesize < 8 * 1024)
    assert(first['membership_sha256'] == second['membership_sha256'] && first['membership_sha256'] != changed['membership_sha256'])
  end

  def self.toolchain_publications(versions:, tags: {}, published: [], metadata_registry: nil, &provider)
    mod = Maintenance::AssessmentToolchainPublications
    base = release('0.14.1', html_url: mod::SOURCE + '/releases/tag/v0.14.1')
    refs = { 'v0.14.1' => 'a' * 40 }.merge(tags)
    raw = refs.map { |name, sha| sha + "\trefs/tags/#{name}\n" }.join
    registry = metadata_registry || mod::REGISTRY
    transport = lambda do |url|
      case url
      when /releases\?/
        JSON.generate([base] + published)
      when /maven-metadata\.xml\z/
        '<metadata><groupId>org.jetbrains.kotlin</groupId><artifactId>kotlin-cli</artifactId><versioning><versions>' +
          versions.map { |version| '<version>' + version + '</version>' }.join + '</versions></versioning></metadata>'
      else
        provider.call(url)
      end
    end
    Dir.mktmpdir do |dir|
      http = Maintenance::AssessmentHTTP.new(dir, transport: transport, tag_transport: ->(_repo, seconds:) { raw })
      seed = Maintenance::AssessmentCatalog.collect(http, mod::REPOSITORY, '0.14.1', now: NOW)
      value = Maintenance::AssessmentCatalog.channels(http, mod::REPOSITORY, '0.14.1', seed,
        maven: [{ 'coordinate' => mod::COORDINATE, 'registry' => registry }], recover_toolchain: true, now: NOW)
      [value, http.receipts, http.failures, http.requests]
    end
  end

  def self.toolchain_commit(revision)
    JSON.generate('sha' => revision, 'html_url' => Maintenance::AssessmentToolchainPublications::SOURCE + '/commit/' + revision)
  end

  test('Toolchain interval requires the resolved commit URL and baseline release notes') do
    catalog = Maintenance::AssessmentCatalog
    toolchain = Maintenance::AssessmentToolchainPublications
    revision = 'a' * 40
    row = release('0.14.1', html_url: toolchain::SOURCE + '/releases/tag/v0.14.1', body: ' ')
    commit = JSON.parse(toolchain_commit(revision))
    client = Object.new
    client.define_singleton_method(:get) { |url| url.include?('/releases?') ? [row] : commit }

    assert(catalog.commit(client, toolchain::REPOSITORY, 'v0.14.1') == revision)
    commit['html_url'] = 'https://github.com/example/other/commit/' + revision
    reject('toolchain_release_commit_repository_mismatch') { catalog.commit(client, toolchain::REPOSITORY, 'v0.14.1') }
    result = catalog.collect(client, toolchain::REPOSITORY, '0.14.1', now: NOW)
    assert(result['state'] == 'incomplete' && result['gaps'].include?('baseline_release_notes_unavailable'))
  end

  test('historical Toolchain comparisons bind diverged endpoints and refuse a changed merge base or head') do
    history = Maintenance::AssessmentToolchainHistory
    baseline, candidate, merge = %w[a b c].map { |char| char * 40 }
    first = { 'status' => 'diverged', 'ahead_by' => 3, 'behind_by' => 2, 'total_commits' => 3,
      'base_commit' => { 'sha' => baseline }, 'merge_base_commit' => { 'sha' => merge } }
    head = first.merge('commits' => [{ 'sha' => candidate }])
    client = Object.new
    client.define_singleton_method(:get) { |url, **| url.end_with?('page=2') ? first : head }

    relation = history.comparison(client, baseline, candidate)
    assert(relation.values_at('relation', 'merge_base', 'baseline_only_commits', 'candidate_only_commits') == ['diverged', merge, 2, 3])
    head['merge_base_commit'] = { 'sha' => 'd' * 40 }
    reject('historical_toolchain_interval_head_mismatch') { history.comparison(client, baseline, candidate) }
    head['merge_base_commit'] = first['merge_base_commit']
    head['commits'] = [{ 'sha' => 'e' * 40 }]
    reject('historical_toolchain_interval_head_mismatch') { history.comparison(client, baseline, candidate) }
  end

  test('historical Toolchain trees refuse truncation and omitted or changed Git entries') do
    history = Maintenance::AssessmentToolchainHistory
    leaf = 'a' * 40
    entries = [{ 'path' => 'dir/app.kt', 'mode' => '100644', 'type' => 'blob', 'sha' => leaf }]
    subtree = history.git_tree_sha([['app.kt', '100644', leaf]])
    entries << { 'path' => 'dir', 'mode' => '040000', 'type' => 'tree', 'sha' => subtree }
    root = history.git_tree_sha([['dir', '040000', subtree]])
    url = history::PUBLICATIONS::API + '/git/trees/' + root
    response = { 'tree' => entries, 'url' => url, 'sha' => root, 'truncated' => false }
    client = Object.new
    client.define_singleton_method(:get) { |_| response }

    assert(history.tree(client, root) == { 'dir/app.kt' => ['100644', leaf] })
    response['truncated'] = true
    reject('historical_toolchain_tree_incomplete') { history.tree(client, root) }
    response['truncated'] = false
    entries.first['mode'] = '100755'
    reject('historical_toolchain_tree_object_mismatch') { history.tree(client, root) }
    entries.shift
    reject('historical_toolchain_tree_object_mismatch') { history.tree(client, root) }
  end

  test('Toolchain source-impact refuses valid-looking provider metadata for changed Git blob bytes') do
    require_relative 'lib/assessment_toolchain_source_impact'
    impact = Maintenance::AssessmentToolchainSourceImpact
    body = "gradle-toolingApi = \"9.8.0\"\n"
    sha = Digest::SHA1.hexdigest("blob #{body.bytesize}\0" + body)
    url = impact::BLOB_ROUTE + sha
    response = { 'sha' => sha, 'url' => url, 'size' => body.bytesize, 'encoding' => 'base64', 'content' => Base64.strict_encode64(body) }
    client = Object.new
    client.define_singleton_method(:get) { |request, **| request == url ? response : raise('Unexpected blob request') }

    assert(impact.blob(client, sha) == body)
    response['content'] = Base64.strict_encode64(body.sub('9.8.0', '9.8.1'))
    reject('Toolchain source blob does not match the verified Git tree') { impact.blob(client, sha) }
  end

  test('selected classpath replay refuses missing or changed retained publisher bytes') do
    require_relative 'lib/assessment_classpath_replay'
    Dir.mktmpdir do |dir|
      body = 'a' * 64
      sha = Digest::SHA256.hexdigest(body)
      receipt = { 'url' => 'https://repo.maven.apache.org/example.jar.sha256', 'transport' => 'https',
        'sha256' => sha, 'bytes' => body.bytesize, 'request_sha256' => Maintenance.digest(nil) }
      provider = Maintenance::AssessmentClasspathReplay::RetainedBodies.new(File.realpath(dir), [receipt])
      recorded = provider.receipt(receipt.fetch('url'), digest: Maintenance.digest(receipt))
      assert(recorded == receipt)
      reject('classpath_publisher_receipt_missing_or_changed') { provider.receipt(receipt.fetch('url'), digest: 'c' * 64) }
      file = File.join(dir, sha + '.body')
      File.binwrite(file, body)
      assert(provider.body(recorded, 64) == body)
      File.binwrite(file, 'b' * 64)
      reject('classpath_publisher_body_changed') { provider.body(recorded, 64) }
    end
  end

  test('retained Toolchain reads refuse missing, stale and changed bytes without a provider fallback') do
    require_relative 'lib/assessment_toolchain_binding'
    mod = Maintenance::AssessmentToolchainBinding
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir)
      Dir.mkdir(File.join(dir, 'evidence'))
      url = mod::PUBLICATIONS::API + '/commits/v0.14.1'
      body = toolchain_commit('a' * 40)
      sha = Digest::SHA256.hexdigest(body)
      receipt = { 'url' => url, 'request_sha256' => Maintenance.digest(nil), 'sha256' => sha, 'bytes' => body.bytesize,
        'transport' => 'https', 'transport_sha256' => 'a' * 64, 'retrieved_at' => NOW.iso8601 }
      report = { 'provider_evidence' => [receipt] }
      evidence = []
      read = -> { mod.read_receipt(report, dir, url, 'https', NOW - 10, NOW + 100, NOW + 10, 86_400, evidence) }
      reject('toolchain_retained_body_missing_or_changed', &read)
      file = File.join(dir, 'evidence', sha + '.body')
      File.binwrite(file, body)
      assert(read.call == body && evidence.one?)
      receipt['retrieved_at'] = (NOW - 86_401).iso8601
      reject('toolchain_retained_receipt_stale', &read)
      receipt['retrieved_at'] = NOW.iso8601
      File.binwrite(file, body.tr('a', 'b'))
      reject('toolchain_retained_body_missing_or_changed', &read)
      assert(evidence.one?)
    end
  end

  test('retained Toolchain archive binds named build-info fields and refuses a different embedded revision') do
    require_relative 'lib/assessment_toolchain_binding'
    mod = Maintenance::AssessmentToolchainBinding
    version = '0.14.1'
    revision = 'a' * 40
    class_name = 'org/jetbrains/amper/buildinfo/AmperBuild'
    constants = [class_name, [7, 1], 'java/lang/Object', [7, 3], 'mavenVersion', 'Ljava/lang/String;', 'ConstantValue',
      version, [8, 8], 'commitHash', revision, [8, 11]]
    pool = constants.map do |value|
      value.is_a?(String) ? [1, value.bytesize].pack('Cn') + value : value.pack('Cn')
    end.join
    header = [0xcafebabe, 0, 52, constants.size + 1].pack('Nnnn')
    fields = [[0x19, 5, 6, 1, 7, 2, 9], [0x19, 10, 6, 1, 7, 2, 12]].map { |field| field.pack('nnnnnNn') }.join
    bytecode = header + pool + [0x21, 2, 4, 0, 2].pack('n*') + fields + [0, 0].pack('n*')
    pack_archive = <<~PYTHON
      import io, sys, tarfile, zipfile
      jar = io.BytesIO()
      with zipfile.ZipFile(jar, 'w') as archive:
          archive.writestr(sys.argv[2] + '.class', sys.stdin.buffer.read())
      jar.seek(0)
      with tarfile.open(sys.argv[1], 'w:gz') as archive:
          entry = tarfile.TarInfo('lib/amper-build-info-jvm.jar')
          entry.size = len(jar.getvalue())
          archive.addfile(entry, jar)
    PYTHON
    Dir.mktmpdir do |dir|
      file = File.join(File.realpath(dir), 'controlled.tgz')
      _, _, status = Open3.capture3('/usr/bin/python3', '-c', pack_archive, file, class_name, stdin_data: bytecode, binmode: true)
      assert(status.success?)
      sha = Maintenance.file_sha(file)
      proof = mod.bind_archive(file, sha, version, revision)
      assert(proof.values_at('version', 'revision', 'sha256') == [version, revision, sha])
      reject('toolchain_archive_build_info_version_or_revision_mismatch') { mod.bind_archive(file, sha, version, 'b' * 40) }
      reject('toolchain_archive_digest_mismatch') { mod.bind_archive(file, 'b' * 64, version, revision) }
      build = { 'state' => 'source_and_checksum_observed', 'version' => version,
        'archive_checksum' => { 'state' => 'declared_checksum_corroborated', 'archive_url' => Maintenance::AssessmentToolchainDistribution.base_url(version) + '-dist.tgz',
          'declared_sha256' => sha, 'revision' => revision } }
      assert(mod.prove_development_archive(nil, build, local_file: file).fetch('archive') == proof)
      File.binwrite(file, File.binread(file) + 'changed')
      assert(mod.prove_development_archive(nil, build, local_file: file)['gaps'] == ['toolchain_archive_digest_mismatch'])
      File.unlink(file)
      assert(mod.prove_development_archive(nil, build, local_file: file)['gaps'] == ['toolchain_archive_missing'])
    end
  end

  test('Toolchain archive HEAD accounts for only normalized metadata and blocks an oversized body') do
    version = '0.14.0-dev-4632'
    url = Maintenance::AssessmentToolchainDistribution.base_url(version) + '-dist.tgz'
    size = 420_236_651
    build = { 'state' => 'source_and_checksum_observed', 'version' => version,
      'archive_checksum' => { 'state' => 'declared_checksum_corroborated', 'archive_url' => url,
        'declared_sha256' => 'a' * 64, 'revision' => 'b' * 40 } }
    Dir.mktmpdir do |dir|
      http = Maintenance::AssessmentHTTP.new(dir)
      http.define_singleton_method(:curl_request) do |route, *, head: false|
        raise 'Unexpected archive body request' unless route == url && head

        ['', '200', "Content-Length: #{size}\r\n"]
      end
      proof = Maintenance::AssessmentToolchainBinding.prove_development_archive(http, build)
      assert(proof.values_at('publisher_bytes', 'gaps') == [size, ['toolchain_archive_exceeds_assessment_byte_limit']])
      response = http.receipts.fetch(0)
      assert(http.requests == 1 && http.charged_bytes == response['bytes'] &&
        response['request_sha256'] == Maintenance.digest(Maintenance::AssessmentHTTP::TOOLCHAIN_ARCHIVE_HEAD))

      other = Maintenance::AssessmentHTTP.new(dir)
      other.define_singleton_method(:curl_request) { |*, **| ['', '200', "Content-Length: #{size}\r\nContent-Length: invalid\r\n"] }
      reject('toolchain_archive_content_length_unavailable') { other.toolchain_archive_metadata(url) }
    end
  end

  def self.toolchain_pom(version, revision:, source: Maintenance::AssessmentToolchainPublications::SOURCE)
    "<project><groupId>org.jetbrains.kotlin</groupId><artifactId>kotlin-cli</artifactId><version>#{version}</version>" +
      "<scm><url>#{source}</url><tag>#{revision}</tag></scm></project>"
  end

  test('Toolchain can recover exact official publication after resolving its advertised tag') do
    mod = Maintenance::AssessmentToolchainPublications
    tag = 'v0.15.0-RC1'; version = tag.delete_prefix('v'); sha = 'b' * 40
    record = release(version, html_url: mod::SOURCE + '/releases/tag/' + tag, prerelease: true, id: 32)
    value, receipts, failures, requests = toolchain_publications(versions: [version], tags: {tag=>sha}) do |url|
      case url
      when mod::API + '/releases/tags/' + tag then JSON.generate(record)
      when mod::API + '/commits/refs%2Ftags%2F' + tag then toolchain_commit(sha)
      else raise "Unexpected request #{url}"
      end
    end
    row = value.fetch('releases').fetch(0)
    recovery = row.fetch('toolchain_publication_recovery')
    assert(value['state']=='collected' && row['gaps'].empty? && row['channel']=='prerelease')
    assert(row.dig('source_identity','expected_object_sha')==sha && row.dig('publication','record_sha256')==Maintenance.digest(record))
    assert(recovery['state']=='canonical_publication_recovered' && failures.empty? && requests==5)
    assert(recovery['evidence'].all? { |e| receipts.any? { |r| r['url']==e['url'] && r['sha256']==e['sha256'] } })
  end

  test('Toolchain refuses moved, future, mismatched and conflicting exact release evidence') do
    mod = Maintenance::AssessmentToolchainPublications
    version = '0.15.0-RC1'; tag = 'v' + version; sha = 'b' * 40
    record = release(version, html_url: mod::SOURCE + '/releases/tag/' + tag, id: 22)
    cases = [[record, [], 'c' * 40, 'toolchain_recovery_commit_mismatch'],
      [record.merge('tag_name'=>'v0.15.0-RC2'), [], sha, 'toolchain_release_tag_or_notes_unproven'],
      [record.merge('body'=>''), [], sha, 'toolchain_release_tag_or_notes_unproven'],
      [record.merge('published_at'=>(NOW + 1).iso8601), [], sha, 'future_release_date'],
      [record, [record.merge('body'=>'')], sha, 'toolchain_release_catalog_conflict']]
    cases.each do |response, rows, resolved, reason|
      value, = toolchain_publications(versions: [version], tags: {tag=>sha}, published: rows) do |url|
        url.include?('/commits/') ? toolchain_commit(resolved) : JSON.generate(response)
      end
      row = value.fetch('releases').fetch(0)
      assert(row['publication'].nil? && row['published_at'].nil? && row['gaps'].include?('release_publication_identity_unavailable'))
      assert(row.dig('toolchain_publication_recovery','reason')==reason)
    end
  end

  test('official Toolchain POM with immutable SCM revision corroborates only its source claim') do
    mod = Maintenance::AssessmentToolchainPublications
    version = '0.15.0-RC1'; sha = 'b' * 40
    value, _, failures, requests = toolchain_publications(versions: [version]) do |url|
      case url
      when mod::ROOT + "/#{version}/kotlin-cli-#{version}.pom" then toolchain_pom(version, revision: sha)
      when mod::API + '/commits/' + sha then toolchain_commit(sha)
      else raise "Unexpected request #{url}"
      end
    end
    row = value.fetch('releases').fetch(0)
    assert(failures.empty? && requests==5 && row.dig('toolchain_publication_recovery','revision')==sha)
    assert(row.dig('toolchain_publication_recovery','state')=='descriptor_revision_resolved')
    assert(row['tag'].nil? && row['published_at'].nil? && row['notes_sha256'].nil? && row['publication'].nil?)
    assert(row['gaps'].include?('maven_version_official_release_tag_notes_and_date_unavailable'))
  end

  test('Toolchain POM validation refuses foreign coordinates, mutable revisions and identity mismatches') do
    version = '0.15.0-RC1'; sha = 'b' * 40
    descriptor = toolchain_pom(version, revision: sha)
    cases = [[toolchain_pom('0.15.0-RC2', revision: sha), 'toolchain_descriptor_coordinate_mismatch', 4],
      [toolchain_pom(version, revision: sha, source: 'https://github.com/example/toolchain'), 'toolchain_descriptor_repository_unproven', 4],
      [toolchain_pom(version, revision: 'HEAD'), 'toolchain_descriptor_immutable_revision_unavailable', 4],
      ['<!DOCTYPE project>' + descriptor, 'toolchain_descriptor_unsafe', 4],
      [descriptor, 'toolchain_recovery_commit_mismatch', 5]]
    cases.each do |body, reason, calls|
      value, _, _, requests = toolchain_publications(versions: [version]) do |url|
        url.end_with?('.pom') ? body : toolchain_commit('c' * 40)
      end
      recovery = value.fetch('releases').fetch(0).fetch('toolchain_publication_recovery')
      assert(requests==calls && recovery['state']=='incomplete' && recovery['reason']==reason)
    end
  end

  test('Toolchain publication batch retains provider failures and defers the rest without alternate registry probing') do
    mod = Maintenance::AssessmentToolchainPublications
    versions = (1..9).map { |i| "0.15.0-dev-#{i}" }
    value, _, failures, requests = toolchain_publications(versions: versions) do |url|
      assert(url.start_with?(mod::REGISTRY) && url.end_with?('-sources.jar'))
      raise Maintenance::Failure, 'provider_http_404'
    end
    summary = value.fetch('toolchain_publication_recovery')
    assert(summary['attempted_count']==4 && summary['deferred_count']==5 && summary['eligible_count']==9)
    assert(summary['attempts'].map { |r| r['version'] }==versions.reverse.take(4))
    assert(summary['attempts'].all? { |r| r['reason']=='provider_http_404' } && failures.size==4 && requests==7)
    assert(value['releases'].size==9 && value['releases'].all? { |r| r['published_at'].nil? })
    alternate, _, _, alternate_requests = toolchain_publications(versions: versions, metadata_registry: 'https://repo.maven.apache.org/maven2') do |url|
      raise "Unexpected recovery #{url}"
    end
    assert(alternate_requests==3 && alternate.dig('toolchain_publication_recovery','attempted_count').zero?)
  end

  def self.toolchain_source_jar(version, revision:, path: 'main/org/jetbrains/amper/buildinfo/AmperBuild.kt', extra: {})
    source = <<~KOTLIN
      @file:Suppress("REDUNDANT_VISIBILITY_MODIFIER")

      package org.jetbrains.amper.buildinfo

      import kotlin.time.Instant

      public object AmperBuild {
        /** Generated evidence. */
        public const val mavenVersion: String = "#{version}"
        public const val commitHash: String = "#{revision}"
      }
    KOTLIN
    build = "import io,json,sys,zipfile; buffer=io.BytesIO(); archive=zipfile.ZipFile(buffer,'w',zipfile.ZIP_DEFLATED); " \
      "[archive.writestr(path, text) for path,text in json.load(sys.stdin).items()]; archive.close(); sys.stdout.buffer.write(buffer.getvalue())"
    bytes, _err, status = Open3.capture3('/usr/bin/python3', '-c', build, stdin_data: JSON.generate({ path=>source }.merge(extra)), binmode: true)
    assert(status.success?)
    bytes
  end

  test('Toolchain dev build-info verifies an exact source claim without providing a release identity') do
    version = '0.15.0-dev-10'
    sha = 'b' * 40
    body = toolchain_source_jar(version, revision: sha)
    value, _, failures, requests = toolchain_publications(versions: [version]) do |url|
      case url
      when Maintenance::AssessmentToolchainBuildInfo.source_url(version) then body
      when Maintenance::AssessmentToolchainPublications::API + '/commits/' + sha then toolchain_commit(sha)
      else toolchain_distribution_reply(url, version, 'c' * 64)
      end
    end
    row = value.fetch('releases').fetch(0)
    proof = row.fetch('toolchain_publication_recovery')
    assert(requests == 8 && failures.empty? && proof['state'] == 'build_info_revision_resolved' && proof['revision'] == sha)
    checksum = value.dig('toolchain_publication_recovery','distribution_checksum')
    assert(checksum['state'] == 'declared_checksum_corroborated' && checksum['revision'] == sha)
    assert(checksum['declared_sha256'] == 'c' * 64 && !checksum['archive_bytes_verified'] && !checksum['source_to_archive_binding_established'])
    assert(checksum['companion_observation_sha256'] == Maintenance.digest(proof) && checksum['evidence'].size == 3)
    assert(proof.dig('companion_source_claim','member_sha256').match?(/\A[0-9a-f]{64}\z/))
    assert(row['publication'].nil? && row['tag'].nil? && row['published_at'].nil?)
    assert(row['gaps'].include?('release_publication_identity_unavailable'))
  end

  test('Toolchain build-info refuses a changed version, mutable hash, unsafe or wrong member, and moved resolution') do
    version = '0.15.0-dev-10'
    sha = 'b' * 40
    cases = [[toolchain_source_jar('0.15.0-dev-9', revision: sha), 4, 'toolchain_build_info_version_mismatch'],
      [toolchain_source_jar(version, revision: 'HEAD'), 4, 'toolchain_build_info_revision_unproven'],
      [toolchain_source_jar(version, revision: sha, path: 'wrong.kt'), 4, 'toolchain_build_info_member_missing'],
      [toolchain_source_jar(version, revision: sha, extra: {'../bad.kt'=>'unsafe'}), 4, 'toolchain_build_info_unsafe_archive'],
      [toolchain_source_jar(version, revision: sha), 5, 'toolchain_recovery_commit_mismatch']]
    cases.each do |body, count, reason|
      value, _, _, requests = toolchain_publications(versions: [version]) do |url|
        url.end_with?('-sources.jar') ? body : toolchain_commit('c' * 40)
      end
      proof = value.fetch('releases').fetch(0).fetch('toolchain_publication_recovery')
      assert(requests == count && proof['state'] == 'incomplete' && proof['reason'] == reason)
    end
  end

  def self.check_jetbrains_redirect_accounting(url, location, max_bytes)
    previous = Open3.method(:capture3)
    calls = []
    status = Object.new
    status.define_singleton_method(:success?) { true }
    Open3.define_singleton_method(:capture3) do |*args, **options|
      calls << [args, options.fetch(:stdin_data)]
      if args.include?(url)
        File.write(args.fetch(args.index('--dump-header')+1), "Location: #{location}\r\n")
        ["redirect\n307", '', status]
      else
        ReleaseAssessmentTest.assert(args.include?('--config') && args.none? { |arg| arg.to_s.include?('test-signed-value') })
        ReleaseAssessmentTest.assert(options.fetch(:stdin_data) == "url = \"#{location}\"\n")
        ["zip\n200", '', status]
      end
    end
    Dir.mktmpdir do |dir|
      http = Maintenance::AssessmentHTTP.new(dir, max_requests: 2)
      2.times { assert(http.get(url, json: false, max_bytes: max_bytes) == 'zip') }
      assert(calls.size == 2 && http.requests == 2 && http.charged_bytes == 11)
      receipt = http.receipts.fetch(0)
      assert(receipt['url'] == url && receipt.dig('redirect','physical_requests') == 2 && receipt.dig('redirect','host') == Maintenance::AssessmentJetBrainsDelivery::HOST)
      assert(!JSON.generate(receipt).include?('test-signed-value'))
    end
    Dir.mktmpdir do |dir|
      before = calls.size
      http = Maintenance::AssessmentHTTP.new(dir, max_requests: 1)
      reject('provider_request_budget') { http.get(url, json: false, max_bytes: max_bytes) }
      assert(calls.size == before + 1 && http.requests == 1 && http.charged_bytes == 8 && http.receipts.empty?)
    end
    Dir.mktmpdir do |dir|
      before = calls.size
      http = Maintenance::AssessmentHTTP.new(dir, max_requests: 3, max_total_bytes: max_bytes)
      reject('provider_total_byte_budget') { http.get(url, json: false, max_bytes: max_bytes) }
      assert(calls.size == before + 1 && http.requests == 1 && http.charged_bytes == 8)
    end
  ensure
    Open3.define_singleton_method(:capture3, previous) if previous
  end

  test('scoped Toolchain artifact redirect charges both hops and keeps signed values out of evidence') do
    mod = Maintenance::AssessmentToolchainBuildInfo
    delivery = Maintenance::AssessmentToolchainDelivery
    version = '0.15.0-dev-10'
    url = mod.source_url(version)
    location = "https://#{delivery::DELIVERY_HOST}#{delivery::DELIVERY_ROOT}#{mod.artifact_path(version)}?Expires=1&Key-Pair-Id=fixture&Signature=test-signed-value&v=1"
    check_jetbrains_redirect_accounting(url, location, mod::MAX_BYTES)
  end

  test('Kotlin dev descriptors follow only the exact signed path and account for every hop') do
    mod = Maintenance::AssessmentKotlinBuildChannels
    host = Maintenance::AssessmentJetBrainsDelivery::HOST
    path = '/org/jetbrains/kotlin/swift-export-embeddable/2.6.0-dev-10/swift-export-embeddable-2.6.0-dev-10.pom'
    url = mod::ROOT + '/dev' + path
    location = "https://#{host}#{mod::DEV_DELIVERY_ROOT}#{path}?Expires=1&Key-Pair-Id=fixture&Signature=test-signed-value&v=1"
    check_jetbrains_redirect_accounting(url, location, mod::LIMITS.fetch('descriptor_bytes'))

    bad_urls = [url.sub('/dev/', '/bootstrap/'), url.sub(/\.pom\z/, '.jar'), url + '?query=yes',
      url.sub('/swift-export-embeddable/', '/kotlin-native-utils/')]
    bad_urls.each do |bad|
      reject('kotlin_build_descriptor_redirect_scope') { mod.redirect_target(bad, "Location: #{location}\r\n") }
    end
    [location.sub(host, 'example.org'), location.sub('/maven/', '/other/'),
      location.sub('2.6.0-dev-10/', '2.6.0-dev-9/'), location + '&Signature=duplicate'].each do |bad|
      reject('kotlin_build_descriptor_redirect_scope') { mod.redirect_target(url, "Location: #{bad}\r\n") }
    end
  end

  test('Toolchain redirect refuses a different origin, host, artifact path, injected query or duplicate header') do
    mod = Maintenance::AssessmentToolchainBuildInfo
    delivery = Maintenance::AssessmentToolchainDelivery
    version = '0.15.0-dev-10'
    url = mod.source_url(version)
    valid = "https://#{delivery::DELIVERY_HOST}#{delivery::DELIVERY_ROOT}#{mod.artifact_path(version)}?Expires=1&Key-Pair-Id=id&Signature=data"
    assert(delivery.redirect_target(url, "Location: #{valid}\r\n").to_s == valid)
    [valid.sub('https:', 'http:'), valid.sub(delivery::DELIVERY_HOST, 'example.org'), valid.sub(version, '0.14.1'),
      valid + '&url=x', valid + '&Signature=duplicate'].each do |bad|
      reject('toolchain_artifact_redirect_scope') { delivery.redirect_target(url, "Location: #{bad}\r\n") }
    end
    reject('toolchain_artifact_redirect_scope') { delivery.redirect_target(url, "Location: #{valid}\r\nLocation: #{valid}\r\n") }
    reject('toolchain_artifact_redirect_scope') { delivery.redirect_target(url + '?other=yes', "Location: #{valid}\r\n") }
  end

  def self.toolchain_distribution_reply(url, version, digest)
    root = Maintenance::AssessmentToolchainDistribution.base_url(version)
    case url
    when root + '-wrapper' then "kotlin_cli_version=#{version}\nkotlin_cli_sha256=#{digest}\n"
    when root + '-wrapper.bat'
      "set kotlin_cli_version=#{version}\r\nset kotlin_cli_sha256=#{digest}\r\n" \
        "set kotlin_cli_version=%parsed_kotlin_cli_version%\r\nset kotlin_cli_sha256=%parsed_kotlin_cli_sha256%\r\n"
    when root + '-dist.tgz.sha256' then digest
    else raise "Unexpected distribution request: #{url}"
    end
  end

  test('Toolchain distribution declaration refuses missing ambiguous mismatching and oversized evidence') do
    mod = Maintenance::AssessmentToolchainDistribution
    version = '0.16.0-dev-10'
    companion = { 'state'=>'build_info_revision_resolved','revision'=>'b' * 40,'version'=>version }
    digest = 'c' * 64
    wrapper = toolchain_distribution_reply(mod.base_url(version) + '-wrapper', version, digest)
    cases = [
      ['-wrapper', wrapper + "kotlin_cli_version=0.16.0-dev-11\n", 'published_wrapper_version_mismatch', 1],
      ['-wrapper', wrapper + "kotlin_cli_sha256=#{digest}\n", 'published_wrapper_checksum_missing_or_ambiguous', 1],
      ['-wrapper.bat', toolchain_distribution_reply(mod.base_url(version) + '-wrapper.bat', version, 'd' * 64), 'published_wrapper_distributions_disagree', 2],
      ['-dist.tgz.sha256', 'd' * 64, 'toolchain_distribution_checksum_disagrees', 3],
      ['-dist.tgz.sha256', "#{digest} name.tgz", 'toolchain_distribution_checksum_invalid', 3],
      ['-dist.tgz.sha256', 'x' * 4097, 'toolchain_distribution_response_invalid', 3],
      ['-dist.tgz.sha256', nil, 'provider_http_404', 3]
    ]
    cases.each do |suffix, value, reason, count|
      calls = []
      http = Object.new
      http.define_singleton_method(:get) do |url, **options|
        calls << [url, options]
        if url == mod.base_url(version) + suffix
          raise Maintenance::Failure, 'provider_http_404' unless value
          next value
        end
        ReleaseAssessmentTest.toolchain_distribution_reply(url, version, digest)
      end
      proof = mod.collect(http, companion)
      assert(calls.size == count && proof['state'] == 'incomplete' && proof['reason'] == reason && !proof.key?('declared_sha256'))
      assert(proof['evidence'].size == count && calls.all? { |url, context| url.end_with?('-wrapper','-wrapper.bat','.sha256') && context[:seconds] == 10 })
    end
    assert(mod.collect(nil, nil)['state'] == 'not_requested')
    assert(mod.collect(nil, companion.merge('state'=>'incomplete'))['reason'] == 'toolchain_distribution_companion_unproven')
  end

  test('Toolchain distribution probe stays on one newest revision-backed lead') do
    mod = Maintenance::AssessmentToolchainDistribution
    versions = %w[0.16.0-dev-8 0.16.0-dev-9 0.16.0-dev-10]
    sha = 'a' * 40
    sources = versions.to_h { |v| [Maintenance::AssessmentToolchainBuildInfo.source_url(v), toolchain_source_jar(v, revision: sha)] }
    result, receipts, failures, requests = toolchain_publications(versions: versions) do |url|
      if sources.key?(url)
        sources.fetch(url)
      elsif url.include?('/commits/')
        toolchain_commit(sha)
      else
        toolchain_distribution_reply(url, versions.last, 'c' * 64)
      end
    end
    recovery = result.fetch('toolchain_publication_recovery')
    assert(recovery['attempts'].size == 3 && recovery['attempts'].all? { |a| a['state'] == 'build_info_revision_resolved' })
    proof = recovery.fetch('distribution_checksum')
    assert(proof['version'] == versions.last && proof['state'] == 'declared_checksum_corroborated' && failures.empty? && requests == 10)
    assert(proof['evidence'].all? { |e| receipts.any? { |r| r['url'] == e['url'] && r['sha256'] == e['sha256'] } })
    assert(!receipts.any? { |r| r['url'].end_with?('-dist.tgz') })
  end

  test('Toolchain delivery allows exact wrappers only and refuses direct archive and checksum redirects') do
    mod = Maintenance::AssessmentToolchainDistribution
    delivery = Maintenance::AssessmentToolchainDelivery
    root = mod.base_url('0.16.0-dev-10')
    %w[-wrapper -wrapper.bat].each do |suffix|
      url = root + suffix
      path = URI(url).path.delete_prefix(URI(delivery::REGISTRY).path)
      location = "https://#{delivery::DELIVERY_HOST}#{delivery::DELIVERY_ROOT}#{path}?Expires=1&Key-Pair-Id=id&Signature=data"
      assert(delivery.redirect_target(url, "Location: #{location}\r\n").to_s == location)
      reject('toolchain_artifact_redirect_scope') { delivery.redirect_target(root + '-dist.tgz', "Location: #{location}\r\n") }
      reject('toolchain_artifact_redirect_scope') { delivery.redirect_target(root + '-dist.tgz.sha256', "Location: #{location}\r\n") }
      reject('toolchain_artifact_redirect_scope') { delivery.redirect_target(url, "Location: #{location.sub('dev-10/kotlin','dev-9/kotlin')}\r\n") }
    end
  end

  test('provider responses are digest-bound and payload cache does not cross query sets') do
    Dir.mktmpdir do |dir|
      http = Maintenance::AssessmentHTTP.new(dir, transport: ->(_url, payload = nil) { JSON.generate(payload || {}) })
      first = http.packet('https://api.osv.dev/v1/querybatch', { 'queries' => ['a'] })
      second = http.packet('https://api.osv.dev/v1/querybatch', { 'queries' => ['b'] })
      assert(first['response_sha256'] != second['response_sha256'])
      assert(first['response_sha256'] == Digest::SHA256.hexdigest(first['body']))
      assert(http.receipts.all? { |r| File.file?(File.join(dir, r['sha256'] + '.body')) })
    end
  end
  test('diverged or truncated compare responses cannot complete upstream evidence') do
    compare = { 'base_commit' => { 'sha' => 'a' * 40 }, 'merge_base_commit' => { 'sha' => 'b' * 40 }, 'status' => 'diverged',
      'total_commits' => 1, 'commits' => [{ 'sha' => 'b' * 40 }], 'files' => [{ 'filename' => 'Api.kt' }] }
    value = source_interval(source_catalog, compare: compare)
    assert(value['state'] == 'incomplete' && value['gaps'].include?('source_interval_diverged') && value['gaps'].include?('source_interval_patch_missing'))
  end
  def self.stages
    Maintenance::AssessmentDecision::REQUIRED.to_h { |key| [key, { 'state' => 'complete' }] }.merge('security' => { 'state' => 'complete', 'blocking_findings' => [] })
  end
  test('every required incomplete stage and source drift refuse adoption recommendation') do
    Maintenance::AssessmentDecision::REQUIRED.each do |name|
      value = stages; value[name]['state'] = 'incomplete'
      result = Maintenance::AssessmentDecision.evaluate(value, age_eligible: true, source_verified: true)
      assert(result['recommendation'] == 'incomplete' && !result['adoption_authorized'])
    end
    assert(Maintenance::AssessmentDecision.evaluate(stages, age_eligible: true, source_verified: false)['recommendation'] == 'incomplete')
  end
  test('baseline failure is inconclusive and cannot label the candidate regressed') do
    value = stages; value['qualification'].merge!('baseline' => 'failed', 'candidate' => 'not_attempted')
    assert(Maintenance::AssessmentDecision.evaluate(value, age_eligible: true, source_verified: true)['reason'] == 'baseline_inconclusive')
    value['qualification']['baseline'] = 'inconclusive'
    assert(Maintenance::AssessmentDecision.evaluate(value, age_eligible: true, source_verified: true)['reason'] == 'baseline_inconclusive')
    assert(Maintenance::AssessmentDecision.next_slices('stages' => value).first['action'] == 'repair_baseline_qualification_prerequisites')
    value['qualification'].merge!('baseline' => 'passed', 'candidate' => 'failed')
    assert(Maintenance::AssessmentDecision.evaluate(value, age_eligible: true, source_verified: true)['recommendation'] == 'reject')
  end
  test('harness and interrupted candidate checks cannot be labelled native regressions or unattempted') do
    check = Maintenance::AssessmentCheck.allocate
    assert(check.classify_command('maintenance-contracts', 'FAIL reviewed tuple differs', 1) == 'infrastructure')
    assert(check.classify_command('ios-test', '** TEST FAILED **', 1) == 'failed')
    result = { 'reason' => 'candidate_infrastructure', 'steps' => [{ 'phase' => 'baseline', 'status' => 'passed' }],
      'attempts' => [{ 'id' => 'baseline-toolchain-mobile' }, { 'id' => 'candidate-toolchain-mobile' }] }
    assert(Maintenance::AssessmentQualification.phase_outcome(result, 'baseline') == 'passed')
    assert(Maintenance::AssessmentQualification.phase_outcome(result, 'candidate') == 'inconclusive')
    result['reason'] = 'candidate_regression'
    assert(Maintenance::AssessmentQualification.phase_outcome(result, 'candidate') == 'failed')
    result['attempts'].pop; result['reason'] = 'baseline_infrastructure'; result['steps'] = []
    assert(Maintenance::AssessmentQualification.phase_outcome(result, 'candidate') == 'not_attempted')
  end
  test('command evidence records infrastructure classification and keeps candidate decisions incomplete') do
    Dir.mktmpdir do |root|
      check = Maintenance::AssessmentCheck.allocate
      check.instance_variable_set(:@work, root); check.instance_variable_set(:@control, root)
      check.instance_variable_set(:@env, { 'PATH' => '/usr/bin:/bin' })
      check.instance_variable_set(:@report, { 'commands' => [] })
      check.define_singleton_method(:verify_source!) {}
      log = "scope=COMPILE changes: '/cache/com/google/errorprone/error_prone_annotations.jar' CREATED\nCaused by: java.nio.file.NoSuchFileException: /cache/gradle/cp_init"
      script = 'puts ' + log.dump + '; exit 1'
      outcome = catch(:outcome) { check.command('android-test', [RbConfig.ruby, '-e', script]) }
      command = check.report['commands'].last
      assert(outcome == 'infrastructure' && command['classification'] == outcome && command['exit'] == 1)
      assert(command['sha256'] == Maintenance.file_sha(File.join(root, 'android-test.log')))
      result = { 'reason' => 'check_infrastructure_failure', 'steps' => [
        { 'phase' => 'baseline', 'status' => 'passed' }, { 'phase' => 'candidate', 'status' => outcome } ],
        'attempts' => [{ 'id' => 'baseline-toolchain-mobile' }, { 'id' => 'candidate-toolchain-mobile' }] }
      value = stages
      value['qualification'].merge!('state' => 'incomplete', 'baseline' => Maintenance::AssessmentQualification.phase_outcome(result, 'baseline'),
        'candidate' => Maintenance::AssessmentQualification.phase_outcome(result, 'candidate'))
      assert(value['qualification']['candidate'] == 'inconclusive')
      decision = Maintenance::AssessmentDecision.evaluate(value, age_eligible: true, source_verified: true)
      assert(decision['recommendation'] == 'incomplete' && !decision['adoption_authorized'])
    end
  end
  test('contract subprocesses cannot overwrite the enclosing executor control file') do
    Dir.mktmpdir do |root|
      marker = File.join(root, 'outer-check.json'); File.write(marker, 'outer executor')
      native = { 'PATH' => '/usr/bin:/bin', 'HOME' => root, 'TMPDIR' => root,
        'MOBI_RESULT_PATH' => marker, 'MOBI_PHASE' => 'candidate', 'MOBI_RESOURCE_NONCE' => 'a' * 32 }
      child = Maintenance::AssessmentCheck.prerequisite_environment(native)
      script = 'File.write(ENV.fetch("MOBI_RESULT_PATH"), "clobbered") if ENV["MOBI_RESULT_PATH"]; abort("nonce leaked") if ENV["MOBI_RESOURCE_NONCE"] || ENV["MOBI_PHASE"]'
      _output, error, status = Open3.capture3(child, RbConfig.ruby, '-e', script, unsetenv_others: true)
      assert(status.success? && File.read(marker) == 'outer executor')
      assert(child['HOME'] == root && child['TMPDIR'] == root && native['MOBI_RESULT_PATH'] == marker)
    end
  end
  test('complete packet can recommend adoption but never authorize it; age and findings defer') do
    assert(Maintenance::AssessmentDecision.evaluate(stages, age_eligible: true, source_verified: true)['recommendation'] == 'adopt')
    assert(Maintenance::AssessmentDecision.evaluate(stages, age_eligible: false, source_verified: true)['recommendation'] == 'defer')
    assert(Maintenance::AssessmentDecision.evaluate(stages, age_eligible: true, source_verified: true, channel: 'prerelease')['reason'] == 'prerelease_adoption_requires_decision')
    value = stages; value['security']['blocking_findings'] = ['finding']
    result = Maintenance::AssessmentDecision.evaluate(value, age_eligible: true, source_verified: true)
    assert(result['recommendation'] == 'defer' && !result['pr_creation_authorized'] && !result['retirement_authorized'])
  end
  test('impact assessment finds lowercase consumed API removal and preserves source and effect evidence') do
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, 'ios-app/src'))
      File.write(File.join(root, 'ios-app/src/Home.swift'), 'client.refreshNow()')
      File.write(File.join(root, 'maintenance-interop-workarounds.json'), JSON.generate('entries' => [
        { 'id' => 'IOS-13', 'recheck_on' => ['tca'], 'replacement' => 'Supported executor ownership', 'retirement_checks' => ['Keep actual tests'], 'paths' => ['ios-app/src/Home.swift'] }
      ]))
      source = Struct.new(:files).new({ 'ios-app/src/Home.swift' => { 'sha256' => 'a' * 64 } })
      interval = { 'state' => 'collected', 'gaps' => [], 'files' => [{ 'filename' => 'Sources/Client.swift',
        'patch' => "-public func refreshNow() async {}\n+public func reload() async {}\n" }] }
      impact = Maintenance::AssessmentImpact.analyze(root, source, 'tca', interval)
      assert(impact['state'] == 'complete' && impact['findings'].first['risk'] == 'possible_consumed_api_removed_or_renamed')
      assert(impact['findings'].first['effect_changes'].include?('async'))
      assert(impact['workarounds'].first['id'] == 'IOS-13' && !impact['retirement_authorized'])
      metadata = {
        'Sample.xcworkspace/contents.xcworkspacedata' => 'build_or_dependency_configuration',
        'Sample.xcworkspace/xcshareddata/WorkspaceSettings.xcsettings' => 'build_or_dependency_configuration',
        'Makefile' => 'build_or_dependency_configuration',
        'Sources/Client/Documentation.docc/Tutorials/Example.tutorial' => 'documentation'
      }
      interval['files'].concat(metadata.keys.map { |path| { 'filename' => path, 'patch' => "+metadata\n" } })
      classified = Maintenance::AssessmentImpact.analyze(root, source, 'tca', interval)
      assert(classified['state'] == 'complete')
      assert(classified.fetch('changed_files').to_h { |entry| entry.values_at('path', 'kind') }.slice(*metadata.keys) == metadata)
      noise = (0...1100).map { |i| "+class UnusedUpstream#{i}" }.join("\n")
      interval['files'] << { 'filename' => 'Sources/Unused.swift', 'patch' => noise }
      wide = Maintenance::AssessmentImpact.analyze(root, source, 'tca', interval)
      assert(wide['state'] == 'complete' && wide['actual_source_matches'].first['symbols'].include?('refreshNow'))
      interval['files'] << { 'filename' => 'binary.data', 'patch' => nil }
      incomplete = Maintenance::AssessmentImpact.analyze(root, source, 'tca', interval)
      assert(incomplete['state'] == 'incomplete' && incomplete['gaps'].include?('missing_source_patch'))
    end
  end

  test('Toolchain patches require consistent official wrappers and never edit exporter guards') do
    Dir.mktmpdir do |root|
      File.write(File.join(root, 'kotlin'), "kotlin_cli_version=0.14.1\n")
      File.write(File.join(root, 'kotlin.bat'), "set kotlin_cli_version=0.14.1\n")
      files = %w[kotlin kotlin.bat].to_h { |path| [path, { 'sha256' => Maintenance.file_sha(File.join(root, path)) }] }
      source = Struct.new(:root, :files).new(root, files)
      reject('provider_required') { Maintenance::AssessmentPatch.prepare(source, 'toolchain', '0.14.1', { 'version' => '0.15.0' }, {}) }
      http = Object.new
      http.define_singleton_method(:get) do |url, **_options|
        prefix = url.end_with?('.bat') ? 'set ' : ''
        "#{prefix}kotlin_cli_version=0.15.0\n#{prefix}kotlin_cli_sha256=#{'a' * 64}\n"
      end
      edits = Maintenance::AssessmentPatch.prepare(source, 'toolchain', '0.14.1', { 'version' => '0.15.0' }, {}, http: http)
      assert(edits.map { |e| e['path'] } == %w[kotlin kotlin.bat])
      assert(File.read(File.join(root, 'kotlin')).include?('0.14.1'))
      http.define_singleton_method(:get) do |url, **_options|
        prefix = url.end_with?('.bat') ? 'set ' : ''
        "#{prefix}kotlin_cli_version=0.15.0\n#{prefix}kotlin_cli_sha256=#{(prefix.empty? ? 'a' : 'b') * 64}\n"
      end
      reject('distributions_disagree') { Maintenance::AssessmentPatch.prepare(source, 'toolchain', '0.14.1', { 'version' => '0.15.0' }, {}, http: http) }
    end
  end
  def self.kotlin_project(root)
    root = File.realpath(root)
    modules = %w[shared-core ios-app tools/swift-export]
    File.write(File.join(root, 'project.yaml'), "modules:\n" + modules.map { |name| "  - #{name}\n" }.join)
    modules.each do |name|
      FileUtils.mkdir_p(File.join(root, name))
      dependencies = name == 'tools/swift-export' ? %w[swift-export-embeddable kotlin-native-utils kotlin-compiler-embeddable].map { |id| "  - org.jetbrains.kotlin:#{id}:2.5.0-RC\n" }.join : "  - dev.zacsweers.metro:runtime:1.5.0\n"
      File.write(File.join(root, name, 'module.yaml'), "product: jvm/app\ndependencies:\n#{dependencies}settings:\n  kotlin:\n    version: 2.5.0-RC # keep comment\n")
    end
    files = (['project.yaml'] + modules.map { |name| name + '/module.yaml' }).to_h { |path| [path, { 'sha256' => Maintenance.file_sha(File.join(root, path)) }] }
    Struct.new(:root, :files).new(root, files)
  end

  test('Kotlin patch coordinates all module compilers and exporter companions without writing source') do
    Dir.mktmpdir do |root|
      source = kotlin_project(root)
      before = source.files.keys.to_h { |path| [path, File.binread(File.join(root, path))] }
      edits = Maintenance::AssessmentPatch.prepare(source, 'kotlin', '2.5.0-RC', { 'version' => '2.5.0-RC2' }, {})
      assert(edits.map { |edit| edit['path'] }.sort == source.files.keys.reject { |path| path == 'project.yaml' }.sort)
      edits.each do |edit|
        content = edit['content']
        assert(content.include?('version: 2.5.0-RC2 # keep comment') && !content.match?(/2\.5\.0-RC(?!2)/))
        assert(edit['before_sha256'] == source.files[edit['path']]['sha256'] && edit['after_sha256'] == Digest::SHA256.hexdigest(content))
      end
      assert(edits.find { |edit| edit['path'] == 'shared-core/module.yaml' }['content'].include?('metro:runtime:1.5.0'))
      assert(before.all? { |path, body| File.binread(File.join(root, path)) == body })
    end
  end

  test('Kotlin preparation refuses mixed missing ambiguous conditional and unknown coupled declarations') do
    mutations = [
      ['ios-app/module.yaml', ->(text) { text.sub('version: 2.5.0-RC', 'version: 2.5.0-Beta2') }],
      ['ios-app/module.yaml', ->(text) { text.sub(/    version:.*\n/, '') }],
      ['ios-app/module.yaml', ->(text) { text + "    version: 2.5.0-RC\n" }],
      ['ios-app/module.yaml', ->(text) { text + "settings@ios:\n  kotlin:\n    version: 2.5.0-RC\n" }],
      ['tools/swift-export/module.yaml', ->(text) { text.sub(/  - org.jetbrains.kotlin:kotlin-native-utils:.*\n/, '') }],
      ['tools/swift-export/module.yaml', ->(text) { text.sub('kotlin-native-utils:2.5.0-RC', 'kotlin-native-utils:2.5.0-Beta2') }],
      ['tools/swift-export/module.yaml', ->(text) { text.sub('dependencies:', "dependencies:\n  - org.jetbrains.kotlin:unrecognized-compiler-owner:2.5.0-RC") }],
      ['ios-app/module.yaml', ->(text) { text.sub('product: jvm/app', "product: &kind jvm/app\nother: *kind") }],
      ['project.yaml', ->(text) { text.sub('  - ios-app', '  - ../escape') }],
      ['project.yaml', ->(text) { text.sub("  - ios-app\n", '') }]
    ]
    mutations.each do |path, transform|
      Dir.mktmpdir do |root|
        source = kotlin_project(root)
        File.write(File.join(root, path), transform.call(File.read(File.join(root, path))))
        source.files[path]['sha256'] = Maintenance.file_sha(File.join(root, path))
        reject('kotlin_tuple_') { Maintenance::AssessmentPatch.prepare(source, 'kotlin', '2.5.0-RC', { 'version' => '2.5.0-RC2' }, {}) }
      end
    end
  end

  test('Kotlin preparation refuses captured input drift before producing a patch') do
    Dir.mktmpdir do |root|
      source = kotlin_project(root)
      File.write(File.join(root, 'shared-core/module.yaml'), 'changed')
      reject('kotlin_tuple_source_drift') { Maintenance::AssessmentPatch.prepare(source, 'kotlin', '2.5.0-RC', { 'version' => '2.5.0-RC2' }, {}) }
    end
  end

  test('current app tuple patch covers every declared module and preserves production guards') do
    source = Maintenance::Source.new(File.expand_path('../..', __dir__))
    text = File.read(File.join(source.root, 'tools/swift-export/module.yaml'))
    baseline = text[/swift-export-embeddable:([^\s]+)/, 1]
    edits = Maintenance::AssessmentPatch.prepare(source, 'kotlin', baseline, { 'version' => '9.9.9-CONTRACT' }, {})
    modules = YAML.safe_load(File.read(File.join(source.root, 'project.yaml')))['modules']
    assert(edits.map { |edit| edit['path'] }.sort == modules.map { |name| name + '/module.yaml' }.sort)
    assert(edits.all? { |edit| YAML.safe_load(edit['content']).dig('settings', 'kotlin', 'version') == '9.9.9-CONTRACT' })
    exporter = YAML.safe_load(edits.find { |edit| edit['path'] == 'tools/swift-export/module.yaml' }['content'])
    assert(exporter['dependencies'].all? { |dep| dep.end_with?(':9.9.9-CONTRACT') })
    source.verify!
  end

  test('disk bound refuses paired native allocation and missing measurements fail closed') do
    ok = Object.new
    ok.define_singleton_method(:success?) { true }
    low = ->(_root) { ["Filesystem 1024-blocks Used Available Capacity Mounted\n/dev/test 1000 999 1 99% /\n", ok] }
    reject('14_gib') { Maintenance::AssessmentQualification.disk_preflight!('.', probe: low) }
    malformed = ->(_root) { ['invalid', ok] }
    reject('unavailable') { Maintenance::AssessmentQualification.disk_preflight!('.', probe: malformed) }
    enough = ->(_root) { ["Filesystem 1024-blocks Used Available Capacity Mounted\n/dev/test 999999999 0 14680064 0% /\n", ok] }
    assert(Maintenance::AssessmentQualification.disk_preflight!('.', probe: enough) == 14 * 1024 * 1024)
    assert(Maintenance::AssessmentQualification.maven_endpoint(nil).nil?)
    assert(Maintenance::AssessmentQualification.maven_endpoint('https://repo.maven.apache.org/maven2/') == 'https://repo.maven.apache.org/maven2')
    %w[https://user:secret@repo.maven.apache.org/maven2 https://repo.maven.apache.org/maven2?token=secret http://repo.maven.apache.org/maven2].each do |url|
      reject('supported_public_maven_endpoint') { Maintenance::AssessmentQualification.maven_endpoint(url) }
    end
  end

  test('end-to-end packet binds an isolated patch and recommendation never authorizes adoption') do
    Dir.mktmpdir('mobi-assessment-app-') do |root|
      root = File.realpath(root)
      system('/usr/bin/git', 'init', '--quiet', root) || raise('git init failed')
      File.write(File.join(root, '.gitignore'), ".maintenance/\nevidence/\n")
      File.write(File.join(root, 'kotlin'), "kotlin_cli_version=0.14.1\nkotlin_cli_sha256=#{'a' * 64}\n")
      File.write(File.join(root, 'project.yaml'), "modules: [shared-core, tools/swift-export]\n")
      File.write(File.join(root, 'maintenance-policy.json'), JSON.generate('automatic_adoption' => false, 'minimum_release_age_days' => 7,
        'release_evidence_max_age_hours' => 24, 'advisory_max_age_hours' => 24))
      # The discovery bot's historical limit excludes both fixture versions.
      # The repo-owned decision must still use its own assessment policy.
      File.write(File.join(root, 'renovate.json'), JSON.generate('packageRules' => [
        { 'matchDatasources' => ['maven'], 'matchPackageNames' => ['dev.zacsweers.metro:runtime'], 'allowedVersions' => '<=1.4.5' }
      ]))
      File.write(File.join(root, 'maintenance-interop-workarounds.json'), JSON.generate('entries' => []))
      Dir.mkdir(File.join(root, 'shared-core'))
      File.write(File.join(root, 'shared-core/module.yaml'), <<~YAML)
        dependencies:
          - dev.zacsweers.metro:runtime:1.5.0
        settings:
          kotlin:
            version: 2.5.0-RC
            plugins:
              - dependency: dev.zacsweers.metro:compiler:1.5.0
      YAML
      FileUtils.mkdir_p(File.join(root, 'tools/swift-export'))
      File.write(File.join(root, 'tools/swift-export/module.yaml'), <<~YAML)
        dependencies:
          - org.jetbrains.kotlin:swift-export-embeddable:2.5.0-RC
          - org.jetbrains.kotlin:kotlin-native-utils:2.5.0-RC
          - org.jetbrains.kotlin:kotlin-compiler-embeddable:2.5.0-RC
        settings:
          kotlin:
            version: 2.5.0-RC
      YAML
      File.write(File.join(root, 'shared-core/FeedApi.kt'), 'class FeedApi')
      Dir.mkdir(File.join(root, 'evidence'))
      build_versions = (1..6).map { |number| "2.6.0-dev-#{number}" }
      include_coupled_kotlin = false
      metro_archives = Maintenance::AssessmentMetroArchives
      metro_group = Maintenance::AssessmentMetroHistory::GROUP
      archive_body = ->(name) { "PK\x03\x04#{name}".b }
      compatibility = <<~MARKDOWN
        | Kotlin version | Metro versions (inclusive) |
        | --- | --- |
        | 2.5.0-RC | 1.6.0 - |
        | 2.5.0 | 1.6.0 - |
      MARKDOWN
      compatibility_api = Maintenance::AssessmentMetroHistory::API
      compatibility_source = Maintenance::AssessmentMetroHistory::SOURCE
      compatibility_commit = 'c' * 40
      compatibility_blob = Digest::SHA1.hexdigest("blob #{compatibility.bytesize}\0" + compatibility)
      compatibility_dir = Maintenance::AssessmentToolchainHistory.git_tree_sha([['compatibility.md', '100644', compatibility_blob]])
      compatibility_tree = Maintenance::AssessmentToolchainHistory.git_tree_sha([['docs', '040000', compatibility_dir]])
      transport = lambda do |url|
        if url.start_with?(compatibility_api + '/commits?sha=main&path=docs%2Fcompatibility.md&')
          JSON.generate([{ 'sha' => compatibility_commit, 'url' => compatibility_api + '/commits/' + compatibility_commit,
            'html_url' => compatibility_source + '/commit/' + compatibility_commit,
            'commit' => { 'tree' => { 'sha' => compatibility_tree, 'url' => compatibility_api + '/git/trees/' + compatibility_tree },
              'committer' => { 'date' => (NOW - 30 * 86_400).iso8601 } } }])
        elsif url == compatibility_api + '/git/trees/' + compatibility_tree + '?recursive=1'
          JSON.generate('sha' => compatibility_tree, 'url' => compatibility_api + '/git/trees/' + compatibility_tree, 'truncated' => false,
            'tree' => [{ 'path' => 'docs', 'mode' => '040000', 'type' => 'tree', 'sha' => compatibility_dir },
              { 'path' => 'docs/compatibility.md', 'mode' => '100644', 'type' => 'blob', 'sha' => compatibility_blob }])
        elsif url == compatibility_api + '/contents/docs/compatibility.md?ref=' + compatibility_commit
          JSON.generate('path' => 'docs/compatibility.md', 'sha' => compatibility_blob, 'type' => 'file', 'encoding' => 'base64',
            'size' => compatibility.bytesize, 'content' => Base64.strict_encode64(compatibility))
        elsif url.end_with?('maven-metadata.xml')
          group, artifact, versions = if url.include?('/dev/zacsweers/metro/')
                                       ['dev.zacsweers.metro', url.include?('/compiler/') ? 'compiler' : 'runtime', %w[1.5.0 1.6.0]]
                                     elsif url.include?('/kotlin-cli/')
                                       ['org.jetbrains.kotlin', 'kotlin-cli', ['0.14.1']]
                                     elsif url.start_with?(Maintenance::AssessmentKotlinBuildChannels::ROOT + '/bootstrap/')
                                       ['org.jetbrains.kotlin', 'kotlin-compiler', build_versions]
                                     else
                                       ['org.jetbrains.kotlin', url.split('/')[-2], include_coupled_kotlin ? %w[2.5.0-RC 2.5.0] : ['2.5.0-RC']]
                                     end
          '<metadata><groupId>' + group + '</groupId><artifactId>' + artifact + '</artifactId><versioning><versions>' + versions.map { |value| '<version>' + value + '</version>' }.join + '</versions></versioning></metadata>'
        elsif url.include?('/tags?')
          '[]'
        elsif url.include?('/releases?')
          version = url.include?('ZacSweers/metro') ? '1.5.0' : url.include?('kotlin-toolchain') ? '0.14.1' : '2.5.0-RC'
          rows = [release(version)]
          rows << release('1.6.0') if version == '1.5.0'
          repository = url[%r{/repos/(.+)/releases\?}, 1]
          if repository == 'JetBrains/kotlin'
            %w[2.3.0 2.4.0].each { |value| rows << release(value, tag_name: 'build-' + value, name: "Kotlin #{value}") }
            rows << release('2.7.0-RC', body: '', prerelease: true, published_at: (NOW - 86_400).iso8601)
            rows << release('2.5.0') if include_coupled_kotlin
          end
          rows.each { |row| row['html_url'] = "https://github.com/#{repository}/releases/tag/#{row['tag_name']}" }
          JSON.generate(rows)
        elsif url.include?('/dev/zacsweers/metro/') && url.end_with?('.module')
          artifact, version = url.split('/')[-3, 2]
          platform = artifact.start_with?('runtime-')
          component = { 'group' => metro_group, 'module' => platform ? 'runtime' : artifact, 'version' => version,
            'attributes' => { 'org.gradle.status' => 'release' } }
          component['url'] = "../../runtime/#{version}/runtime-#{version}.module" if platform
          name = metro_archives.filename(artifact, version, metro_archives::FILES.fetch(artifact))
          body = archive_body.call(name)
          variants = [{ 'name' => artifact, 'files' => [{ 'url' => name, 'size' => body.bytesize, 'sha256' => Digest::SHA256.hexdigest(body) }] }]
          if artifact == 'runtime'
            metro_archives::FILES.keys.grep(/\Aruntime-/).each do |target|
              variants << { 'name' => target, 'available-at' => { 'group' => metro_group, 'module' => target, 'version' => version,
                'url' => "../../#{target}/#{version}/#{target}-#{version}.module" } }
            end
          end
          JSON.generate('formatVersion' => '1.1', 'component' => component, 'variants' => variants)
        elsif url.include?('/dev/zacsweers/metro/') && url.end_with?('.jar', '.klib')
          archive_body.call(File.basename(url))
        elsif url.include?('/repos/ZacSweers/metro/attestations/')
          '{"attestations":[]}'
        elsif url.end_with?('.pom')
          version = url.split('/')[-2]
          "<project><groupId>org.jetbrains.kotlin</groupId><artifactId>kotlin-compiler</artifactId><version>#{version}</version>" +
            "<scm><url>https://github.com/JetBrains/kotlin</url><tag>#{'b' * 40}</tag></scm></project>"
        elsif url.include?('/commits/refs%2Ftags%2Fbuild-')
          JSON.generate('sha' => 'b' * 40, 'html_url' => "https://github.com/JetBrains/kotlin/commit/#{'b' * 40}")
        elsif url.include?('/compare/')
          JSON.generate('base_commit' => { 'sha' => 'a' * 40 }, 'merge_base_commit' => { 'sha' => 'a' * 40 }, 'status' => 'ahead',
            'total_commits' => 1, 'commits' => [{ 'sha' => 'b' * 40 }],
            'files' => [{ 'filename' => 'FeedApi.kt', 'status' => 'modified', 'patch' => '+ class FeedApi', 'additions' => 1, 'deletions' => 0 }])
        else
          JSON.generate('sha' => url.end_with?('v1.5.0') ? 'a' * 40 : 'b' * 40)
        end
      end
      tags = lambda do |repository, seconds:|
        versions = repository == 'ZacSweers/metro' ? %w[1.5.0 1.6.0] : repository.include?('kotlin-toolchain') ? ['0.14.1'] : ['2.5.0-RC']
        versions << '2.5.0' if repository == 'JetBrains/kotlin' && include_coupled_kotlin
        standard = versions.each_with_index.map { |version, index| (index.zero? ? 'a' : 'b') * 40 + "\trefs/tags/v#{version}\n" }
        if repository == 'JetBrains/kotlin'
          standard.concat(build_versions.map { |value| 'b' * 40 + "\trefs/tags/build-#{value}\n" })
        end
        standard.join
      end
      http = Maintenance::AssessmentHTTP.new(File.join(root, 'evidence'), transport: transport, tag_transport: tags)
      called = 0
      qualifier = lambda do |_root, source, edits, _store, **_options|
        called += 1
        assert(edits.size == 1 && edits.first['content'].include?('metro:runtime:1.6.0'))
        assert(File.read(File.join(source.root, 'shared-core/module.yaml')).include?('metro:runtime:1.5.0'))
        [{ 'state' => 'complete', 'baseline' => 'passed', 'candidate' => 'passed' },
          { 'state' => 'complete', 'blocking_findings' => [] }, { 'state' => 'complete' }]
      end
      runner = Maintenance::ReleaseAssessment.new(root, http: http, qualifier: qualifier, now: NOW)
      result = runner.run
      assert(result.dig('inventory', 'baseline').values_at('kotlin', 'metro', 'toolchain') == %w[2.5.0-RC 1.5.0 0.14.1])
      assert(result.dig('inventory', 'sha256') == Maintenance.file_sha(File.join(runner.output, 'inventory.json')))
      queue_path = File.join(runner.output, 'queue.json')
      assert(result.dig('review_queue', 'sha256') == Maintenance.file_sha(queue_path))
      queue = JSON.parse(File.read(queue_path))
      assert(queue.values_at('run_id', 'source_sha256', 'adoption_authorized') == [result['run_id'], result['source_sha256'], false])
      assert(queue.fetch('candidate_decisions').any? { |entry| entry['component'] == 'metro' && entry['review_state'] == 'awaiting_maintainer_decision' })
      row = result['assessments'].find { |r| r['component'] == 'metro' }
      assert(called == 1 && row['decision']['recommendation'] == 'adopt')
      assert(row.dig('stages', 'metro_compatibility').values_at('metro', 'kotlin', 'state') == %w[1.6.0 2.5.0-RC complete])
      assert(row.dig('stages', 'upstream', 'metro_gate').values_at('state', 'attestation_state') == ['complete', 'open'])
      assert(row['stages']['constraints'] == { 'state' => 'complete', 'source' => 'maintenance-policy.json',
        'sha256' => result['policy_sha256'], 'gaps' => [] })
      assert(row['stages']['impact']['actual_source_matches'].any? { |r| r['path'] == 'shared-core/FeedApi.kt' })
      assert(!result['assessment_prerequisite_complete'] && !result['adoption_authorized'] && !result['pr_creation_authorized'])
      assert(File.file?(File.join(runner.output, row.fetch('patch_file'))) && File.file?(File.join(runner.output, 'summary.md')))
      assert(result['packet_sha256'] == Maintenance.digest(result.reject { |key, _| key == 'packet_sha256' }))
      assert(result['completion']['source_binding']['source_sha256'] == result['source_sha256'])
      assert(result['completion']['milestones'].last.values_at('id', 'state') == %w[MNT-04 complete])
      assert(File.read(File.join(runner.output, 'summary.md')).include?('MNT-01'))
      kotlin_channels = ->(packet) { packet.dig('catalogs', 'kotlin', 'tag_inventory', 'blocked_build_group', 'build_channel_coverage') }
      assert(kotlin_channels.call(result)['descriptor_attempts'].map { |attempt| attempt['version_lead'] } == build_versions.last(3).reverse)
      future_kotlin = result['assessments'].find { |entry| entry['component'] == 'kotlin' && entry.dig('release', 'version') == '2.7.0-RC' }
      assert(future_kotlin.dig('decision', 'reason') == 'release_age_blocked')
      assert(future_kotlin.dig('release', 'gaps').include?('unreadable_release_record'))
      assert(result['gaps'].none? { |gap| gap.start_with?('kotlin:') })
      assert(File.read(File.join(runner.output, 'summary.md')).include?('Cursor advanced (start to 2.6.0-dev-4)'))
      next_http = Maintenance::AssessmentHTTP.new(File.join(root, 'evidence'), transport: transport, tag_transport: tags)
      second = Maintenance::ReleaseAssessment.new(root, http: next_http, qualifier: qualifier, now: NOW + 1).run
      assert(second['history_state'] == 'restored' && second['selection_order'].first == 'tca')
      assert(kotlin_channels.call(second)['descriptor_attempts'].map { |attempt| attempt['version_lead'] } == build_versions.first(3).reverse)
      assert(kotlin_channels.call(second)['descriptor_attempts'].all? { |attempt| attempt['state'] == 'descriptor_source_corroborated' })
      assert(next_http.receipts.count { |receipt| receipt['url'].end_with?('.pom') } == 3)
      assert(second['notification']['changes'].none? { |change| change['field'].start_with?('selection_cursor') })
      assert(called == 2)
      assert(second['selection'] == { 'mode' => 'rotation' })
      default_history = File.join(root, '.maintenance/release-assessment-state.json')
      default_sha = Maintenance.file_sha(default_history)
      focused_http = Maintenance::AssessmentHTTP.new(File.join(root, 'evidence'), transport: transport, tag_transport: tags)
      focused = Maintenance::ReleaseAssessment.new(root, http: focused_http, qualifier: qualifier, now: NOW + 2, component: 'metro').run
      assert(called == 3 && focused['selection'] == { 'mode' => 'component', 'component' => 'metro' })
      assert(focused['history_state'] == 'missing' && focused['catalogs'].keys == ['metro'])
      assert(focused['coverage']['components'] == ['metro'] && !focused['assessment_prerequisite_complete'])
      assert(focused_http.receipts.none? { |receipt| receipt.fetch('url').include?('JetBrains/kotlin') })
      assert(focused['bounds']['qualified_candidates'] == 1 && focused['bounds']['official_evidence_api_requests'] == second['bounds']['official_evidence_api_requests'])
      assert(Maintenance.file_sha(default_history) == default_sha && File.file?(File.join(root, '.maintenance/release-assessment-metro-state.json')))
      restored = Maintenance::ReleaseAssessment.new(root, http: http, qualifier: qualifier, now: NOW + 3, component: 'metro').run
      assert(called == 4 && restored['history_state'] == 'restored')
      assert(restored['catalogs'].keys == ['metro'])
      excluded = Maintenance::ReleaseAssessment.new(root, http: http, qualifier: qualifier, now: NOW + 4, component: 'kotlin', previous: default_history).run
      assert(called == 4 && excluded['history_state'] != 'restored')
      assert(kotlin_channels.call(excluded).dig('descriptor_selection', 'after').nil?)
      assert(excluded['catalogs'].keys == ['kotlin'] && excluded['assessments'].none? { |entry| entry['component'] == 'metro' })
      assert(excluded['assessments'].none? { |entry| entry['assessment_started'] } && !excluded['assessment_prerequisite_complete'])
      assert(Maintenance.file_sha(default_history) == default_sha)
      young = Maintenance::ReleaseAssessment.new(root, http: http, qualifier: qualifier, now: NOW - 9 * 86_400, component: 'metro').run
      assert(called == 4 && young['assessments'].find { |entry| entry['component'] == 'metro' }.dig('decision', 'reason') == 'release_age_blocked')
      reject('Unknown assessment component') { Maintenance::AssessmentCLI.call(root, ['--component', 'unknown']) }
      reject('Usage:') { Maintenance::AssessmentCLI.call(root, ['--component', 'metro', '--component', 'kotlin']) }
      reject('canonical release version') { Maintenance::AssessmentCLI.call(root, ['--version', '1.6.0']) }
      component_history = File.join(root, '.maintenance/release-assessment-metro-state.json')
      component_sha = Maintenance.file_sha(component_history)
      selected = Maintenance::ReleaseAssessment.new(root, http: http, qualifier: qualifier, now: NOW,
        component: 'metro', version: '1.6.0').run
      assert(called == 5 && selected.dig('selection', 'mode') == 'exact_version')
      assert(selected.fetch('assessments').map { |entry| entry.dig('release', 'version') } == ['1.6.0'])
      assert(Maintenance.file_sha(component_history) == component_sha)
      status = Maintenance::AssessmentPacket.status(root, selected.fetch('run_id'))
      assert(status['request_limit'] == 384 && status.dig('candidates', 0, 'stages', 'qualification') == 'complete')
      missing = Maintenance::ReleaseAssessment.new(root, http: http, qualifier: qualifier, now: NOW,
        component: 'metro', version: '9.9.9').run
      assert(called == 5 && missing['state'] == 'incomplete' && missing['assessments'].empty?)
      assert(missing['gaps'].include?('metro:9.9.9:requested_release_not_in_catalog'))
      too_young = Maintenance::ReleaseAssessment.new(root, http: http, qualifier: qualifier, now: NOW - 9 * 86_400,
        component: 'metro', version: '1.6.0').run
      assert(called == 5 && too_young['state'] == 'incomplete')
      assert(too_young['gaps'].include?('metro:1.6.0:release_age_blocked'))

      probes = []
      interrupt_once = true
      observe_request = lambda do |identity|
        probes << identity
        if probes.length == 2 && interrupt_once
          interrupt_once = false
          raise Interrupt
        end
      end
      controlled = lambda do |url|
        observe_request.call(url)
        transport.call(url)
      end
      controlled_tags = lambda do |repo, seconds:|
        observe_request.call(repo)
        tags.call(repo, seconds: seconds)
      end
      resumable = Class.new(Maintenance::ReleaseAssessment) do
        define_method(:build_http) do |directory, _policy, binding|
          Maintenance::AssessmentHTTP.new(directory, transport: controlled, tag_transport: controlled_tags,
            max_requests: 384, checkpoint: File.join(directory, 'provider-budget.json'), checkpoint_binding: binding, resume: !@resume_id.nil?)
        end
      end
      interrupted = resumable.new(root, qualifier: qualifier, now: NOW, component: 'metro', version: '1.6.0')
      begin
        interrupted.run
        raise 'expected interrupt'
      rescue Interrupt
        pending = Maintenance::AssessmentPacket.status(root, File.basename(interrupted.output))
        assert(pending.values_at('resume_phase', 'provider_requests') == ['provider_collection', 2])
      end
      run_id = File.basename(interrupted.output)
      app_source = File.join(root, 'shared-core/FeedApi.kt')
      before = File.binread(app_source)
      begin
        File.binwrite(app_source, before + "\n// Other edit\n")
        reject('matching interrupted assessment') { resumable.new(root, qualifier: qualifier, resume_id: run_id).run }
        assert(probes.size == 2)
      ensure
        File.binwrite(app_source, before)
      end
      resumed = resumable.new(root, qualifier: qualifier, resume_id: run_id).run
      assert(resumed['run_id'] == run_id && called == 6)
      assert(probes.count(probes.first) == 1 && probes.count(probes[1]) == 2)
      assert(resumed['provider_requests'] > pending['provider_requests'] && resumed.dig('bounds', 'official_evidence_api_requests') == 384)
      reject('matching interrupted assessment') { resumable.new(root, qualifier: qualifier, resume_id: run_id).run }
      broken = Maintenance::ReleaseAssessment.new(root, http: http, qualifier: ->(*_args, **_options) { raise IOError, 'fixture failure' }, now: NOW + 2)
      begin
        broken.run
        raise 'expected operation failure'
      rescue IOError
        failure = JSON.parse(File.read(File.join(broken.output, 'report.json')))
        assert(failure['state'] == 'incomplete' && failure['operation_state'] == 'assessment_operation_failed' && !failure['adoption_authorized'])
      end
      include_coupled_kotlin = true
      coupled_attempts = []
      paired = lambda do |_root, source, edits, _store, http:, native_checkpoint:, **_options|
        coupled_attempts << [Maintenance.digest(edits), http.requests]
        assert(native_checkpoint.is_a?(Maintenance::AssessmentNativeCheckpoint))
        shared = edits.find { |edit| edit['path'] == 'shared-core/module.yaml' }
        assert(shared['content'].include?('version: 2.5.0') && shared['content'].include?('metro:compiler:1.6.0'))
        assert(edits.map { |edit| edit.fetch('path') }.uniq.size == edits.size)
        assert(File.read(File.join(source.root, 'shared-core/module.yaml')).include?('2.5.0-RC'))
        http.get('https://api.github.com/repos/example/native-evidence')
        raise Interrupt if coupled_attempts.one?

        [{ 'state' => 'complete', 'baseline' => 'passed', 'candidate' => 'passed' },
          { 'state' => 'complete', 'blocking_findings' => [] }, { 'state' => 'complete' }]
      end
      coupled = resumable.new(root, qualifier: paired, now: NOW, candidate_set: 'metro=1.6.0,kotlin=2.5.0')
      begin
        coupled.run
        result = JSON.parse(File.read(File.join(coupled.output, 'report.json')))
        raise "expected coupled qualification interruption: #{result['gaps'].inspect} #{result['assessments'].map { |r| r['decision'] }.inspect}"
      rescue Interrupt
        coupled_id = File.basename(coupled.output)
        pending = Maintenance::AssessmentPacket.status(root, coupled_id)
        assert(pending['resume_phase'] == 'qualification_started' && coupled_attempts.one?)
      end
      combined = resumable.new(root, qualifier: paired, resume_id: coupled_id).run
      assert(combined['run_id'] == coupled_id && combined['provider_requests'] == pending['provider_requests'])
      assert(coupled_attempts.size == 2 && coupled_attempts.map(&:first).uniq.one?)
      assert(combined.fetch('assessments').one? && combined.fetch('assessments').first['members'] == { 'kotlin' => '2.5.0', 'metro' => '1.6.0' })
      assert(combined.dig('candidate_plan', 'metro_compatibility').values_at('metro', 'kotlin', 'state') == %w[1.6.0 2.5.0 complete])
      assert(!combined['assessment_prerequisite_complete'] && !combined['adoption_authorized'])
      policy = JSON.parse(File.read(File.join(root, 'maintenance-policy.json')))
      queue = Maintenance::AssessmentPublicationQueue
      queue_path = File.join(coupled.output, 'evidence', 'publication-queue.json')
      shared_client = queue.send(:publication_resume_client, root, queue_path, policy, queue.source_binding(root))
      assert(shared_client.requests == combined['provider_requests'])
      assert(JSON.parse(shared_client.get('https://api.github.com/repos/example/native-evidence', json: false))['sha'] == 'b' * 40)
      assert(shared_client.requests == combined['provider_requests'])
    end
  end

  test('adoption preview binds one review and rejects stale evidence and changed patches before emitting a diff') do
    Dir.mktmpdir do |root|
      root = File.realpath(root)
      system('/usr/bin/git', 'init', '--quiet', root) || raise('git init failed')
      File.write(File.join(root, '.gitignore'), ".maintenance/\n")
      policy = File.join(root, 'maintenance-policy.json')
      File.write(policy, JSON.generate('release_evidence_max_age_hours' => 24, 'advisory_max_age_hours' => 24))
      edited = File.join(root, 'dependency list.txt')
      File.write(edited, "old pin\n")
      source = Maintenance::Source.new(root)
      run = 'a' * 32
      native = 'b' * 32
      directory = File.join(root, '.maintenance', 'release-assessments', run)
      store = File.join(root, '.maintenance', 'runs-release-assessment')
      FileUtils.mkdir_p(File.join(directory, 'evidence'))
      fixture = File.join(directory, 'maven-fixture.json')
      File.write(fixture, '{}')
      receipt = File.join(directory, 'evidence', Digest::SHA256.hexdigest('{}') + '.body')
      File.write(receipt, '{}')
      patch = [{ 'path' => 'dependency list.txt', 'before_sha256' => Maintenance.file_sha(edited),
        'content' => "new pin\n", 'after_sha256' => Digest::SHA256.hexdigest("new pin\n") }]
      patch_path = File.join(directory, 'candidate-patch.json')
      File.write(patch_path, JSON.generate(patch))
      source_sha = Maintenance.digest(source.files)
      git = source.git_identity
      patch_sha = Maintenance.digest(patch)
      result = File.join(store, native + '.result.json')
      FileUtils.mkdir_p(store)
      File.write(result, '{}')
      refs = %w[baseline candidate].map do |phase|
        file = File.join(store, native, 'steps', "#{phase}-maven-fixture", 'evidence.json')
        FileUtils.mkdir_p(File.dirname(file))
        File.write(file, '{}')
        { 'file' => file.delete_prefix(root + '/'), 'sha256' => Maintenance.file_sha(file) }
      end
      qualification = { 'state' => 'complete', 'executor_state' => 'checks_passed', 'baseline' => 'passed', 'candidate' => 'passed',
        'run_id' => native, 'result_sha256' => Maintenance.file_sha(result), 'evidence_refs' => refs,
        'binding' => { 'source_sha256' => source_sha, 'git' => git, 'patch_sha256' => patch_sha } }
      row = { 'component' => 'maven', 'coordinate' => 'fixture:leaf', 'assessment_started' => true, 'patch_sha256' => patch_sha,
        'baseline' => '1.0.0', 'release' => { 'version' => '1.0.1' }, 'decision' => { 'recommendation' => 'incomplete' },
        'stages' => { 'qualification' => qualification, 'cleanup' => { 'state' => 'complete' }, 'evidence' => { 'state' => 'complete' } } }
      fixture_sha = Maintenance.file_sha(fixture)
      packet = { 'schema' => 1, 'kind' => 'local_release_assessment', 'run_id' => run, 'created_at' => NOW.iso8601,
        'operation_state' => 'assessment_packet_recorded', 'state' => 'incomplete', 'source_sha256' => source_sha, 'git' => git,
        'policy_sha256' => Maintenance.file_sha(policy), 'assessments' => [row],
        'maven_fixture' => { 'file' => File.basename(fixture), 'sha256' => fixture_sha },
        'selection' => { 'mode' => 'controlled_maven' }, 'coverage' => { 'adoption_readiness' => 'controlled_evidence_only' },
        'provider_evidence' => [{ 'url' => 'https://api.osv.dev/v1/querybatch', 'retrieved_at' => NOW.iso8601,
          'sha256' => Maintenance.file_sha(receipt), 'transport' => 'controlled_fixture', 'transport_sha256' => fixture_sha }],
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }
      packet['packet_sha256'] = Maintenance.digest(packet)
      report_path = File.join(directory, 'report.json')
      File.write(report_path, JSON.generate(packet))
      preview = Maintenance::AssessmentAdoptionPreview
      approval = { 'schema' => 1, 'kind' => 'release_adoption_preview_decision', 'decision' => 'approve_preview',
        'mode' => 'controlled_rehearsal', 'reviewer' => 'Test fixture', 'reviewed_at' => NOW.iso8601,
        'binding' => preview.binding(packet, row) }
      decision_path = File.join(directory, 'decision.json')
      File.write(decision_path, JSON.generate(approval))
      args = [root, report_path, decision_path]
      pending = preview.preview(root, report_path, rehearsal: true, clock: -> { NOW })
      assert(pending.values_at('state', 'verification') == %w[approval_required packet_verified] && !pending.key?('diff'))
      output = preview.preview(*args, rehearsal: true, clock: -> { NOW })
      assert(output['state'] == 'dry_run_ready' && !output['adoption_authorized'] && !output['pr_creation_authorized'])
      assert(output['diff'].include?("-old pin\n+new pin\n") && File.read(edited) == "old pin\n")
      reject('provider_evidence_stale') { preview.preview(*args, rehearsal: true, clock: -> { NOW + 86_401 }) }
      File.write(decision_path, JSON.generate(approval.merge('binding' => approval['binding'].merge('packet_sha256' => 'c' * 64))))
      reject('different packet') { preview.preview(*args, rehearsal: true, clock: -> { NOW }) }
      File.write(decision_path, JSON.generate(approval.merge('mode' => 'maintainer_review')))
      reject('complete adoption recommendation') { preview.preview(*args, clock: -> { NOW }) }
      reject('official candidate packet') { preview.preview(*args, live_gate: true, clock: -> { NOW }) }

      apply_path = File.join(directory, 'apply-decision.json')
      apply_binding = approval.fetch('binding').merge('diff_sha256' => output.fetch('diff_sha256'))
      apply = approval.merge('kind' => 'release_adoption_apply_decision', 'decision' => 'approve_apply',
        'mode' => Maintenance::AssessmentLiveApply::REHEARSAL_MODE, 'binding' => apply_binding)
      build = ->(decision, **options) { Maintenance::AssessmentLiveApply.new(*args, decision, clock: -> { NOW }, **options) }
      reject('does not approve this apply') { build.call(decision_path, rehearsal: true).run }
      File.write(apply_path, JSON.generate(apply))
      reject('does not approve this apply') { build.call(apply_path).run }
      reject('official candidate packet') { build.call(apply_path, rehearsal: true).run }
      File.write(apply_path, JSON.generate(apply.merge('binding' => apply_binding.merge('diff_sha256' => '0' * 64))))
      reject('different packet, patch, diff, or scope') { build.call(apply_path, rehearsal: true).run }
      assert(!File.exist?(File.join(root, Maintenance::AssessmentLiveApply::STORE)))

      File.write(decision_path, JSON.generate(approval))
      File.write(patch_path, JSON.generate(patch.map { |edit| edit.merge('content' => 'drift') }))
      reject('candidate patch changed') { preview.preview(*args, rehearsal: true, clock: -> { NOW }) }
      row['decision'] = { 'recommendation' => 'defer', 'reason' => 'security_decision_required' }
      packet['packet_sha256'] = Maintenance.digest(packet.except('packet_sha256'))
      File.write(report_path, JSON.generate(packet))
      File.unlink(patch_path)
      deferred = preview.preview(root, report_path, rehearsal: true, clock: -> { NOW })
      assert(deferred.values_at('state', 'verification') == %w[deferred seal_checked] && !deferred.key?('diff'))
      assert(deferred['decision'] == row['decision'])
      reject('security_decision_required') { preview.preview(*args, rehearsal: true, clock: -> { NOW }) }
      live = preview.preview(root, report_path, live_gate: true, clock: -> { NOW })
      assert(live.values_at('state', 'verification') == %w[deferred seal_checked] && !live.key?('diff'))
      reject('security_decision_required') { preview.preview(*args, live_gate: true, clock: -> { NOW }) }
      assert(File.read(edited) == "old pin\n" && source.git_identity == git)
    end
  end

  test('live source scope requires official transport and the paired mobile adapter') do
    gate = Maintenance::AssessmentAdoptionPreview
    report = { 'selection' => { 'mode' => 'rotation', 'live_candidate_rehearsal' => true },
      'coverage' => { 'catalog_source' => 'official_github_releases_tags_and_selected_maven_metadata',
        'adoption_readiness' => 'per_candidate_exact_packet_only' },
      'provider_evidence' => [{ 'transport' => 'https' }, { 'transport' => 'git_ls_remote_tags' }] }
    qualification = { 'binding' => { 'adapter' => 'release-assessment-mobile' },
      'evidence_refs' => %w[baseline candidate].map { |phase| { 'file' => "steps/#{phase}-toolchain-mobile/evidence.json" } } }
    row = { 'stages' => { 'qualification' => qualification } }
    gate.live_packet_scope!(report, row)
    reject('official candidate packet') { gate.live_packet_scope!(report.merge('maven_fixture' => {}), row) }
    reject('official candidate packet') { gate.live_packet_scope!(report.merge('provider_evidence' => [{ 'transport' => 'controlled_fixture' }]), row) }
    qualification['evidence_refs'].pop
    reject('paired mobile qualification') { gate.live_packet_scope!(report, row) }
  end

  test('retained Clocks rollback only restores an exact written prefix') do
    Dir.mktmpdir do |owned|
      workspace = File.realpath(owned)
      checkout = File.join(workspace, 'checkout')
      evidence = File.join(workspace, 'evidence')
      Dir.mkdir(evidence)
      system('/usr/bin/git', 'init', '--quiet', checkout) || raise('git init failed')
      paths = Maintenance::AssessmentAdoptionPreview::CLOCKS_FILES
      edits = paths.each_with_index.map do |path, index|
        file = File.join(checkout, path)
        FileUtils.mkdir_p(File.dirname(file))
        File.binwrite(file, "original #{index}\n")
        File.binwrite(File.join(evidence, "preimage-#{index}"), File.binread(file))
        { 'path' => path, 'before_sha256' => Maintenance.file_sha(file),
          'after_sha256' => Digest::SHA256.hexdigest("candidate #{index}\n") }
      end
      source = Maintenance::Source.new(checkout)
      rehearsal = Maintenance::AssessmentClocksRehearsal.new(checkout)
      sink = Object.new
      sink.define_singleton_method(:event) { |*_args| }
      sink.define_singleton_method(:save) { |*_args| }
      { workspace: workspace, checkout: checkout, baseline: source.files, edits: edits, git: source.git_identity,
        store: sink, journal: {} }.each { |name, value| rehearsal.instance_variable_set("@#{name}", value) }
      manifest, lock = paths.map { |path| File.join(checkout, path) }
      File.binwrite(manifest, "candidate 0\n")
      File.binwrite(lock, "unexpected lock\n")
      reject('unexpected checkout change') { rehearsal.send(:restore, evidence, {}) }
      assert(File.binread(manifest) == "candidate 0\n" && File.binread(lock) == "unexpected lock\n")
      File.binwrite(lock, "original 1\n")
      result = {}
      rehearsal.send(:restore, evidence, result)
      assert(result['written_files_at_recovery'] == 1 && result['rollback'] == 'verified')
      assert(Maintenance::Source.new(checkout).files == source.files)
      assert(paths.each_index.all? { |index| File.binread(File.join(evidence, "restored-#{index}")) == "original #{index}\n" })
    end
  end

  test('controlled rollback restores known bytes and preserves unexpected checkout changes') do
    Dir.mktmpdir do |owned|
      source_dir, checkout, evidence = %w[assessment checkout evidence].map { |name| File.join(File.realpath(owned), name) }
      [source_dir, checkout].each do |directory|
        system('/usr/bin/git', 'init', '--quiet', directory) || raise('git init failed')
        File.binwrite(File.join(directory, 'module.yaml'), "version: old\n")
        File.binwrite(File.join(directory, 'other.txt'), "baseline\n")
      end
      Dir.mkdir(evidence)
      source = Maintenance::Source.new(source_dir)
      edit = { 'path' => 'module.yaml', 'content' => "version: new\n",
        'before_sha256' => source.files.dig('module.yaml', 'sha256'), 'after_sha256' => Digest::SHA256.hexdigest("version: new\n") }
      diff = Maintenance::AssessmentAdoptionPreview.render_diff(source, [edit])
      sandbox_file = File.join(checkout, 'module.yaml')
      File.binwrite(sandbox_file, edit.fetch('content'))
      candidate = Maintenance::Source.new(checkout)
      unrelated = File.join(checkout, 'other.txt')
      File.binwrite(unrelated, "outside the approved patch\n")
      journal_sink = Object.new
      journal_sink.define_singleton_method(:event) { |*_args| }
      rehearsal = Maintenance::AssessmentRollbackRehearsal.new(source_dir, 'report.json', 'decision.json')
      { checkout: checkout, workspace: File.realpath(owned), preimage: File.binread(File.join(source_dir, 'module.yaml')),
        baseline: source.files, candidate: candidate.files, git: candidate.git_identity,
        edit: edit, store: journal_sink, journal: {} }.each { |name, value| rehearsal.instance_variable_set("@#{name}", value) }
      refused = {}
      rehearsal.send(:rollback, diff, evidence, refused)
      assert(refused['rollback'] == 'refused' && File.binread(sandbox_file) == edit['content'])
      assert(File.binread(unrelated) == "outside the approved patch\n")

      File.binwrite(unrelated, "baseline\n")
      restored = {}
      rehearsal.send(:rollback, diff, evidence, restored)
      assert(restored['rollback'] == 'verified' && Maintenance::Source.new(checkout).files == source.files)
      assert(File.binread(sandbox_file) == File.binread(File.join(source_dir, 'module.yaml')))
    end
  end

  test('controlled rollback refuses a changed supervisor receipt before stopping a group') do
    Dir.mktmpdir do |directory|
      root = File.realpath(directory)
      system('/usr/bin/git', 'init', '--quiet', root) || raise('git init failed')
      rehearsal = Maintenance::AssessmentRollbackRehearsal.new(root)
      store = Maintenance::RunStore.new(File.join(root, 'runs'))
      id = 'a' * 32
      journal = store.allocate(id, {}, {})
      evidence = store.directory(journal, 'evidence', disposable: false)
      control = File.join(evidence, 'candidate')
      Dir.mkdir(control)
      nonce = 'b' * 32
      owner = { 'host' => Maintenance::ProcessGroup.host, 'uid' => Process.uid, 'pid' => 1 << 30,
        'pgid' => 1 << 30, 'nonce' => nonce }
      journal.merge!('candidate_process' => { 'owner' => owner, 'nonce' => nonce }, 'write_phase' => 'candidate_check_running')
      store.save(journal)
      store.event(journal, 'candidate_process_owned', 'pgid' => owner['pgid'], 'owner_sha256' => Maintenance.digest(owner))
      Maintenance::RunStore.atomic(File.join(control, 'started.json'), owner.merge('nonce' => 'c' * 32))
      rehearsal.instance_variable_set(:@store, store)
      rehearsal.instance_variable_set(:@journal, journal)
      reject('process ownership is uncertain') { rehearsal.send(:stop_candidate_process) }
      assert(journal['write_phase'] == 'candidate_check_running' && !journal.key?('candidate_process_stop'))
      assert(!File.read(store.path(id, '.events.jsonl')).include?('candidate_stop_planned'))
    end
  end

  test('controlled successful apply retains only the Git diff that matches the approved bytes') do
    Dir.mktmpdir do |directory|
      root = File.realpath(directory)
      system('/usr/bin/git', 'init', '--quiet', root) || raise('git init failed')
      File.open(File.join(root, '.git', 'info', 'exclude'), 'a') { |file| file.puts('/runs/') }
      target = File.join(root, 'module.yaml')
      File.binwrite(target, "version: old\n")
      system('/usr/bin/git', '-C', root, 'add', '--', 'module.yaml') || raise('git add failed')
      baseline = Maintenance::Source.new(root)
      edit = { 'path' => 'module.yaml', 'content' => "version: new\n", 'before_sha256' => baseline.files.dig('module.yaml', 'sha256') }
      approved = Maintenance::AssessmentAdoptionPreview.render_diff(baseline, [edit])
      approved_sha = Digest::SHA256.hexdigest(approved)
      File.binwrite(target, edit.fetch('content'))
      candidate = Maintenance::Source.new(root)
      rehearsal = Maintenance::AssessmentRollbackRehearsal.new(root)
      store = Maintenance::RunStore.new(File.join(root, 'runs'))
      journal = store.allocate('a' * 32, { 'diff_sha256' => approved_sha }, {})
      evidence = store.directory(journal, 'evidence', disposable: false)
      { checkout: root, candidate: candidate.files, git: baseline.git_identity, edit: edit, store: store, journal: journal }
        .each { |name, value| rehearsal.instance_variable_set("@#{name}", value) }
      # The staged baseline remains fixed. An extra working-tree edit must not appear in the evidence.
      File.binwrite(target, "version: unexpected\n")
      reject('Final checkout diff differs') { rehearsal.send(:retain_applied_diff, approved, evidence, {}) }
      assert(!File.exist?(File.join(evidence, 'applied.diff')))
      File.binwrite(target, edit.fetch('content'))
      record = {}
      rehearsal.send(:retain_applied_diff, approved, evidence, record)
      assert(record['applied_diff_sha256'] == approved_sha && record['git_after_apply'] == baseline.git_identity)
      assert(File.binread(File.join(root, record.fetch('applied_diff_file'))) == approved.b)
    end
  end

  test('controlled Maven transport resumes verified fixture bytes and fails closed on a mismatched checksum') do
    Dir.mktmpdir do |root|
      directory = File.realpath(root)
      java_home = File.join(directory, 'jdk')
      FileUtils.mkdir_p(File.join(java_home, 'bin'))
      %w[java javac].each { |name| File.symlink(File.realpath(RbConfig.ruby), File.join(java_home, 'bin', name)) }
      registry = Maintenance::AssessmentMaven::REGISTRY + '/fixture/leaf'
      jar_url = registry + '/1.0.1/leaf-1.0.1.jar'
      meta = '<metadata><groupId>fixture</groupId><artifactId>leaf</artifactId><versioning><versions>' +
        '<version>1.0.0</version><version>1.0.1</version><version>1.0.2</version></versions></versioning></metadata>'
      responses = { registry + '/maven-metadata.xml' => meta, jar_url + '.sha256' => '0' * 64, jar_url => 'changed candidate bytes' }
      input = { 'schema' => 1, 'coordinate' => 'fixture:leaf', 'java_home' => java_home, 'probe' => 'class MavenProbe {}',
        'published_at' => { '1.0.1' => (NOW - 14 * 86_400).iso8601, '1.0.2' => (NOW - 86_400).iso8601 },
        'responses' => responses.map { |url, bytes| { 'url' => url, 'body_base64' => Base64.strict_encode64(bytes) } } }
      spec = File.join(directory, 'input.json')
      File.write(spec, JSON.generate(input))
      maven = Maintenance::AssessmentMaven.capture(spec, directory)
      sha = maven.reference.fetch('sha256')
      budget = File.join(directory, 'provider-budget.json')
      options = { transport: maven.method(:response), fixture_sha256: sha, checkpoint: budget, checkpoint_binding: { 'fixture_sha256' => sha } }
      http = Maintenance::AssessmentHTTP.new(directory, **options)
      catalog = maven.discover(http, '1.0.0', now: NOW, cutoff: NOW - 7 * 86_400)
      assert(catalog.fetch('releases').map { |row| row.values_at('version', 'age_eligible') } == [['1.0.1', true], ['1.0.2', false]])
      resumed = Maintenance::AssessmentHTTP.new(directory, **options, resume: true)
      assert(maven.discover(resumed, '1.0.0', now: NOW, cutoff: NOW - 7 * 86_400) == catalog)
      assert(resumed.requests == 1 && resumed.receipts.first.values_at('transport', 'transport_sha256') == ['controlled_fixture', sha])
      reject('SHA-256 mismatch') { maven.checked_artifact(resumed, jar_url) }
      reject('controlled_fixture_route_missing') { resumed.get(registry + '/absent', json: false) }
      reject('does not support Git acquisitions') { resumed.tag_refs('fixture/leaf') }
    end
  end

  test('Swift lock drift leaves the interrupted report and budget intact') do
    Dir.mktmpdir do |root|
      root = File.realpath(root)
      system('/usr/bin/git', 'init', '--quiet', root) || raise('git init failed')
      File.write(File.join(root, '.gitignore'), ".maintenance/\n")
      policy = File.join(root, 'maintenance-policy.json')
      File.write(policy, JSON.generate('automatic_adoption' => false))
      source = Maintenance::Source.new(root)
      id = 'a' * 32
      directory = File.join(root, '.maintenance', 'release-assessments', id)
      FileUtils.mkdir_p(File.join(directory, 'evidence'))
      budget = File.join(directory, 'evidence', 'provider-budget.json')
      File.write(budget, 'original budget')
      File.write(File.join(directory, 'swift-solver-lock.json'), JSON.generate('content' => 'changed lock'))
      packet = { 'schema' => 1, 'kind' => 'local_release_assessment', 'run_id' => id, 'created_at' => NOW.iso8601,
        'operation_state' => 'assessment_operation_failed', 'resume_phase' => 'qualification_started',
        'source_sha256' => Maintenance.digest(source.files), 'git' => source.git_identity, 'policy_sha256' => Maintenance.file_sha(policy),
        'history_input' => { 'file' => '.maintenance/history.json' }, 'selection' => { 'component' => 'clocks', 'version' => '1.1.999999' },
        'swift_solver_lock' => { 'sha256' => Digest::SHA256.hexdigest('original lock') },
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }
      packet['packet_sha256'] = Maintenance.digest(packet)
      report = File.join(directory, 'report.json')
      original = JSON.generate(packet)
      File.write(report, original)
      run = Maintenance::ReleaseAssessment.new(root, resume_id: id)
      reject('changed') { run.run }
      assert(File.read(report) == original && File.read(budget) == 'original budget')
    end
  end

  test('assessment summary renders separate publication and maintainer queues') do
    publications = { 'finished_publications' => 3, 'pending_publications' => 2, 'byte_deferred_publications' => 1 }
    security = { 'state' => 'incomplete', 'advisories' => {
      'baseline' => { 'compiler_library_ownership' => { 'publication_queue' => publications } } } }
    assessment = { 'component' => 'kotlin', 'release' => { 'version' => '2.5.0' }, 'assessment_started' => true,
      'stages' => { 'security' => security } }
    report = { 'state' => 'incomplete', 'catalogs' => {}, 'assessments' => [assessment], 'review_queue' => { 'file' => 'queue.json' } }
    report['completion'] = Maintenance::AssessmentCompletion.build(report, components: %w[kotlin])
    report['packet_sha256'] = Maintenance.digest(report)
    queue = { 'source_groups' => { 'kotlin' => {}, 'gradle' => {} }, 'candidate_decisions' => [], 'opportunities' => [] }

    summary = Maintenance::ReleaseAssessment.allocate.render_summary(report, review_queue: queue)
    assert(summary.include?('Library publications: 3 processed, 2 pending'))
    assert(summary.include?('2 dependency groups'))
  end

  test('packet verification rejects stale, modified and source-drifted evidence without authorizing adoption') do
    Dir.mktmpdir do |root|
      root = File.realpath(root)
      system('/usr/bin/git', 'init', '--quiet', root) || raise('git init failed')
      File.write(File.join(root, '.gitignore'), ".maintenance/\n")
      File.write(File.join(root, 'maintenance-policy.json'), JSON.generate('release_evidence_max_age_hours' => 24, 'advisory_max_age_hours' => 24))
      source = Maintenance::Source.new(root)
      directory = File.join(root, '.maintenance', 'release-assessments', 'a' * 32)
      FileUtils.mkdir_p(File.join(directory, 'evidence'))
      body = '{}'; sha = Digest::SHA256.hexdigest(body)
      body_path = File.join(directory, 'evidence', sha + '.body'); File.write(body_path, body)
      packet = { 'schema' => 1, 'kind' => 'local_release_assessment', 'state' => 'incomplete',
        'source_sha256' => Maintenance.digest(source.files), 'git' => source.git_identity, 'policy_sha256' => Maintenance.file_sha(File.join(root, 'maintenance-policy.json')),
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false, 'assessments' => [],
        'provider_evidence' => [{ 'url' => 'https://api.github.com/repos/example/owner', 'retrieved_at' => NOW.iso8601, 'sha256' => sha }] }
      packet['run_id'] = 'a' * 32
      queue_path = File.join(directory, 'queue.json')
      queue = JSON.generate(packet.slice('run_id', 'source_sha256', 'adoption_authorized'))
      File.write(queue_path, queue)
      packet['review_queue'] = { 'file' => 'queue.json', 'sha256' => Maintenance.file_sha(queue_path) }
      packet['packet_sha256'] = Maintenance.digest(packet)
      path = File.join(directory, 'report.json'); File.write(path, JSON.generate(packet))
      verified = Maintenance::AssessmentPacket.verify(root, path, now: NOW)
      assert(verified['state'] == 'packet_verified' && verified['assessment_state'] == 'incomplete' && !verified['adoption_authorized'])
      stale = Maintenance::AssessmentPacket.verify(root, path, now: NOW + 86_401)
      assert(stale['state'] == 'incomplete' && stale['reasons'] == ['provider_evidence_stale'])
      File.write(queue_path, '{}')
      reject('changed') { Maintenance::AssessmentPacket.verify(root, path, now: NOW) }
      File.write(queue_path, queue)
      File.write(body_path, 'changed')
      reject('changed') { Maintenance::AssessmentPacket.verify(root, path, now: NOW) }
      File.write(body_path, body)
      system('/usr/bin/git', '-C', root, 'add', '--all') || raise('git add failed')
      reject('Git identity') { Maintenance::AssessmentPacket.verify(root, path, now: NOW) }
      File.write(File.join(root, 'new-source.kt'), 'changed source')
      reject('source changed') { Maintenance::AssessmentPacket.verify(root, path, now: NOW) }
    end
  end

  test('archive provenance scanner refuses changed bytes and never promotes embedded claims') do
    assert(system({ 'PYTHONDONTWRITEBYTECODE' => '1' }, '/usr/bin/python3', File.join(__dir__, 'test_assessment_provenance.py')))
  end

  test('archive priority retains source-bound owned file hints without promoting their ownership') do
    identity = { 'kind' => 'file', 'sha256' => 'a' * 64, 'bytes' => 100 }
    paths = %w[{home}/library.jar {cache}/direct.jar {sdk}/android.jar {work}/local.jar]
    capture = { 'inputs' => paths.to_h { |path| [path, { 'state' => 'fingerprinted', 'identity' => identity }] } }
    capture['inputs']['{home}/classes.jar'] = { 'state' => 'fingerprinted', 'identity' => identity.merge('kind' => 'directory') }
    capture['inputs']['{home}/missing.jar'] = { 'state' => 'incomplete', 'gaps' => ['missing'] }
    plugins = { '{home}/plugin.jar' => identity.reject { |key, _| key == 'kind' } }
    owners = { 'state' => 'collected', 'compiler_classpaths' => capture, 'selected_plugin_artifacts' => plugins }
    result = Maintenance::AssessmentCheck.archive_inspection_priority(owners)
    assert(result['state'] == 'collected' && result['scope'] == 'inspection_priority_not_ownership')
    assert(result['source_bindings'] == { 'compiler_classpaths_sha256' => Maintenance.digest(capture), 'selected_plugins_sha256' => Maintenance.digest(plugins) })
    assert(result['references'].map { |ref| ref['path'] } == %w[{cache}/direct.jar {home}/library.jar {home}/plugin.jar])
    assert(result['references'].all? { |ref| ref['identity'] == identity.slice('sha256', 'bytes') })
    missing = Maintenance::AssessmentCheck.archive_inspection_priority('state' => 'incomplete')
    assert(missing['state'] == 'incomplete' && missing['references'].empty? && missing['gaps'].include?('archive_priority_capture_unavailable'))
    bad = Marshal.load(Marshal.dump(owners)); bad['selected_plugin_artifacts']['{home}/plugin.jar']['bytes'] = -1
    reject('invalid_selected_byte_identity') { Maintenance::AssessmentCheck.archive_inspection_priority(bad) }
    bad = Marshal.load(Marshal.dump(owners)); bad['compiler_classpaths']['inputs'] = Array.new(1025) { |i| ["{home}/#{i}.jar", {}] }.to_h
    reject('archive_priority_capture_limit') { Maintenance::AssessmentCheck.archive_inspection_priority(bad) }
  end

  test('security queries include selected Swift commits and label embedded claims separately') do
    graph = { 'format' => 'toolchain-pretty-graph-v1', 'graphs' => [{ 'nodes' => [
      { 'coordinate' => { 'group' => 'example', 'name' => 'api', 'selected' => '1.0.0' } }
    ] }] }
    provenance = { 'archives' => [{ 'identity' => { 'sha256' => 'b' * 64, 'bytes' => 10 }, 'metadata' => [{ 'component' => { 'group' => 'example', 'name' => 'launcher', 'version' => '2.0.0' } }], 'gaps' => [] }],
      'swift_locks' => { 'Package.resolved' => { 'pins' => [{ 'identity' => 'swift-api', 'kind' => 'remoteSourceControl',
        'location' => 'https://github.com/example/swift-api', 'state' => { 'revision' => 'a' * 40 } }] } },
      'selected_classpath_proven' => false, 'identity_authority' => 'embedded_claims_not_independent_byte_attribution' }
    inputs = Maintenance::AssessmentSecurity.queries(graph, provenance)
    assert(inputs['queries'].size == 3 && inputs['queries'].include?('commit' => 'a' * 40))
    assert(inputs['gaps'].include?('embedded_claims_need_independent_byte_attribution'))
    assert(inputs['gaps'].include?('selected_build_owner_classpaths_unproven'))
    query = { 'package' => { 'ecosystem' => 'Maven', 'name' => 'example:launcher' }, 'version' => '2.0.0' }
    assert(inputs['origins'][Maintenance.digest(query)] == ['embedded_archive_claim'])
  end

  test('partial provider coverage cannot turn missing records into resolved or introduced findings') do
    summaries = { 'baseline' => { 'state' => 'provider_complete', 'findings' => [{ 'id' => 'GHSA-baseline' }, { 'id' => 'GHSA-both' }] },
      'candidate' => { 'state' => 'incomplete', 'findings' => [{ 'id' => 'GHSA-candidate' }, { 'id' => 'GHSA-both' }] } }
    delta = Maintenance::AssessmentSecurity.finding_delta(summaries)
    assert(delta['state'] == 'incomplete' && delta['resolved_ids'].empty? && delta['introduced_ids'].empty?)
    assert(delta['retained_ids'] == ['GHSA-both'] && delta['observed_baseline_only_ids'] == ['GHSA-baseline'])
    assert(delta['observed_candidate_only_ids'] == ['GHSA-candidate'])
    summaries['candidate']['state'] = 'provider_complete'
    delta = Maintenance::AssessmentSecurity.finding_delta(summaries)
    assert(delta['state'] == 'complete' && delta['resolved_ids'] == ['GHSA-baseline'] && delta['introduced_ids'] == ['GHSA-candidate'])
    summaries['baseline']['state'] = 'incomplete'
    delta = Maintenance::AssessmentSecurity.finding_delta(summaries)
    assert(delta['state'] == 'incomplete' && delta['resolved_ids'].empty? && delta['introduced_ids'].empty?)
  end

  test('a newly selected library enters candidate advisory and checksum verification from the graph') do
    security = Maintenance::AssessmentSecurity
    graph = { 'format' => 'toolchain-pretty-graph-v1', 'graphs' => [{ 'nodes' => [] }] }
    component = { 'group' => 'example', 'name' => 'graph-added', 'version' => '1.0' }
    identity = { 'sha256' => 'c' * 64, 'bytes' => 17 }
    captures = %w[baseline candidate].to_h do |phase|
      delegated = BuildInputsTest.delegated
      archives = []
      if phase == 'candidate'
        config = delegated['configurations'].last
        variant = { 'name' => 'runtime', 'attributes' => {} }
        selected = component.merge('kind' => 'maven')
        config['nodes'] << { 'component' => selected, 'variants' => [variant] }
        config['artifacts'] << { 'component' => selected, 'variant' => variant,
          'name' => 'graph-added-1.0.jar', 'identity' => identity.merge('kind' => 'file') }
        archives << { 'scope' => 'cache', 'path' => 'toolchain/.m2.cache/example/graph-added/1.0/graph-added-1.0.jar',
          'identity' => identity, 'metadata' => [], 'gaps' => [] }
      end
      owners = { 'state' => 'collected', 'compiler_version' => '2.4.10', 'complete_target_graph' => false,
        'delegated_graphs' => [{ 'data' => delegated }], 'selected_plugin_artifacts' => { '{cache}/selected.jar' => { 'sha256' => 'b' * 64, 'bytes' => 5 } },
        'invocations' => Maintenance::BuildInputs.invocations(BuildInputsTest.traces) }
      [phase, security.queries(graph, { 'archives' => archives, 'owner_inputs' => owners })]
    end
    query = Maintenance::AssessmentCompilerLibraries.query(component)
    assert(!captures.fetch('baseline').fetch('queries').include?(query))
    assert(captures.dig('candidate', 'origins', Maintenance.digest(query)).include?('selected_archive_byte_binding'))
    assert(captures.dig('candidate', 'archive_claims').one? { |claim| claim['component'] == component && claim['build_selected'] })
    Dir.mktmpdir do |directory|
      checksum = security.archive_jar_url(component) + '.sha256'
      http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |url, payload = nil|
        next JSON.generate('results' => payload.fetch('queries').map { {} }) if url.end_with?('querybatch')
        raise "unexpected provider request #{url}" unless url == checksum

        identity.fetch('sha256')
      end)
      results = security.collect_pair(http, captures)
      assert(results.dig('candidate', 'byte_references', 'references').any? do |ref|
        ref['component'] == component && ref['state'] == 'published_checksum_matches'
      end)
      assert(results.dig('baseline', 'byte_references', 'references').none? { |ref| ref['component'] == component })
    end
  end

  test('both advisory phases and shared records precede checksum budget exhaustion') do
    Dir.mktmpdir do |root|
      calls = []
      transport = lambda do |url, payload = nil|
        calls << [url, payload]
        if url.end_with?('querybatch')
          JSON.generate('results' => payload.fetch('queries').map { { 'vulns' => [{ 'id' => 'GHSA-aaaa-bbbb-cccc' }] } })
        elsif url.include?('/vulns/')
          JSON.generate('id' => 'GHSA-aaaa-bbbb-cccc', 'modified' => NOW.iso8601, 'affected' => [{}], 'database_specific' => { 'severity' => 'HIGH' })
        else
          'c' * 64
        end
      end
      http = Maintenance::AssessmentHTTP.new(root, max_requests: 4, transport: transport)
      inputs = %w[baseline candidate].each_with_index.to_h do |phase, index|
        [phase, { 'queries' => [{ 'commit' => (index.zero? ? 'a' : 'b') * 40 }], 'origins' => {},
          'archive_claims' => [{ 'component' => { 'group' => 'example', 'name' => phase, 'version' => '1.0.0' },
            'identity' => { 'sha256' => 'c' * 64, 'bytes' => 100 } }] }]
      end
      receipts = Maintenance::AssessmentSecurity.collect_pair(http, inputs)
      assert(http.requests == 4 && calls.map { |url, _| url.split('/').last } == %w[querybatch querybatch GHSA-aaaa-bbbb-cccc baseline-1.0.0.jar.sha256])
      receipts.each do |phase, receipt|
        assert(receipt['advisory_state'] == 'complete' && receipt['findings'].size == 1)
        assert(receipt['findings'].first['queries'] == inputs.fetch(phase).fetch('queries'))
        assert(receipt['queries_sha256'] == Maintenance.digest(inputs.fetch(phase).fetch('queries')))
      end
      assert(receipts['baseline']['records'].first == receipts['candidate']['records'].first)
      assert(receipts['candidate']['state'] == 'incomplete' && receipts['candidate']['reasons'].include?('provider_request_budget'))
      assert(Maintenance::AssessmentSecurity.finding_delta(receipts)['state'] == 'incomplete')
    end
  end

  test('pair query failure stays attributed to its phase without hiding candidate findings') do
    Dir.mktmpdir do |root|
      transport = lambda do |url, payload = nil|
        if url.end_with?('querybatch')
          raise Maintenance::Failure, 'provider_http_503' if payload.fetch('queries').first['commit'] == 'a' * 40
          JSON.generate('results' => [{ 'vulns' => [{ 'id' => 'GHSA-aaaa-bbbb-cccc' }] }])
        else
          JSON.generate('id' => 'GHSA-aaaa-bbbb-cccc', 'modified' => NOW.iso8601, 'affected' => [{}], 'database_specific' => { 'severity' => 'CRITICAL' })
        end
      end
      http = Maintenance::AssessmentHTTP.new(root, transport: transport)
      inputs = { 'baseline' => { 'queries' => [{ 'commit' => 'a' * 40 }], 'origins' => {} },
        'candidate' => { 'queries' => [{ 'commit' => 'b' * 40 }], 'origins' => {} } }
      receipts = Maintenance::AssessmentSecurity.collect_pair(http, inputs)
      assert(receipts['baseline']['advisory_state'] == 'incomplete' && receipts['baseline']['reasons'].include?('provider_http_503'))
      assert(receipts['candidate']['advisory_state'] == 'complete' && receipts['candidate']['findings'].first['severity'] == 'critical')
      assert(receipts['candidate']['reasons'].empty? && receipts['baseline']['findings'].empty?)
      assert(Maintenance::AssessmentSecurity.finding_delta(receipts)['introduced_ids'].empty?)
    end
  end

  test('a failed shared record is fetched once and remains missing in both receipts') do
    Dir.mktmpdir do |root|
      calls = []
      http = Maintenance::AssessmentHTTP.new(root, transport: lambda do |url, payload = nil|
        calls << url
        raise Maintenance::Failure, 'provider_http_503' if url.include?('/vulns/')
        JSON.generate('results' => payload.fetch('queries').map { { 'vulns' => [{ 'id' => 'GHSA-aaaa-bbbb-cccc' }] } })
      end)
      inputs = { 'baseline' => { 'queries' => [{ 'commit' => 'a' * 40 }], 'origins' => {} },
        'candidate' => { 'queries' => [{ 'commit' => 'b' * 40 }], 'origins' => {} } }
      receipts = Maintenance::AssessmentSecurity.collect_pair(http, inputs)
      assert(calls.count { |url| url.include?('/vulns/') } == 1)
      receipts.each_value do |receipt|
        assert(receipt['advisory_state'] == 'incomplete' && receipt['findings'].empty?)
        assert(receipt['reasons'].include?('provider_http_503') && receipt['reasons'].include?('finding_record_coverage_incomplete'))
      end
      reject('phase') { Maintenance::AssessmentSecurity.collect_pair(http, inputs.reject { |phase, _| phase == 'candidate' }, now: NOW) }
    end
  end

  test('an advisory record budget gap cannot become a complete pair or a cleared finding') do
    Dir.mktmpdir do |root|
      http = Maintenance::AssessmentHTTP.new(root, max_requests: 2, transport: lambda do |url, payload = nil|
        raise 'Unexpected record transport after the budget cap' unless url.end_with?('querybatch')
        JSON.generate('results' => payload.fetch('queries').map { { 'vulns' => [{ 'id' => 'GHSA-aaaa-bbbb-cccc' }] } })
      end)
      receipts = Maintenance::AssessmentSecurity.collect_pair(http, {
        'baseline' => { 'queries' => [{ 'commit' => 'a' * 40 }], 'origins' => {} },
        'candidate' => { 'queries' => [{ 'commit' => 'b' * 40 }], 'origins' => {} } })
      assert(http.requests == 2)
      receipts.each_value { |r| assert(r['advisory_state'] == 'incomplete' && r['reasons'].include?('provider_request_budget')) }
      delta = Maintenance::AssessmentSecurity.finding_delta(receipts)
      assert(delta['state'] == 'incomplete' && delta['resolved_ids'].empty? && delta['introduced_ids'].empty?)
    end
  end

  test('security collector retains findings and cannot accept omitted records or pagination') do
    http = Object.new
    http.define_singleton_method(:packet) do |url, request|
      data = if url.end_with?('querybatch')
               { 'results' => [{ 'vulns' => [{ 'id' => 'GHSA-aaaa-bbbb-cccc' }], 'next_page_token' => 'more' }] }
             else
               { 'id' => 'GHSA-aaaa-bbbb-cccc', 'modified' => NOW.iso8601, 'affected' => [{}], 'database_specific' => { 'severity' => 'HIGH' } }
             end
      body = JSON.generate(data)
      { 'url' => url, 'request' => request, 'body' => body, 'response_sha256' => Digest::SHA256.hexdigest(body), 'retrieved_at' => NOW.iso8601, 'status' => 200 }
    end
    inputs = { 'queries' => [{ 'commit' => 'a' * 40 }], 'origins' => {} }
    report = Maintenance::AssessmentSecurity.collect(http, inputs, now: NOW)
    assert(report['state'] == 'incomplete' && report['reasons'].include?('pagination_incomplete'))
    assert(report['findings'].first['severity'] == 'high' && !report['adoption_authorized'])
    http.define_singleton_method(:packet) { |_url, _request| raise Maintenance::Failure, 'provider_request_budget' }
    missing = Maintenance::AssessmentSecurity.collect(http, inputs, now: NOW)
    assert(missing['state'] == 'incomplete' && missing['reasons'].include?('provider_request_budget'))
  end

  test('recorded advisory query comparison detects changed bindings for the same advisory ID') do
    Dir.mktmpdir do |directory|
      common, old, updated = %w[a b c].map { |char| { 'commit' => char * 40 } }
      ids = { common => ['GHSA-shared'], old => %w[GHSA-moved GHSA-baseline], updated => ['GHSA-moved'] }
      http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |url, payload = nil|
        if payload
          JSON.generate('results' => payload.fetch('queries').map { |query| { 'vulns' => ids.fetch(query).map { |id| { 'id' => id } } } })
        else
          JSON.generate('id' => url.split('/').last, 'modified' => NOW.iso8601, 'affected' => [{}])
        end
      end)
      inputs = { 'baseline' => [common, old], 'candidate' => [common, updated] }.transform_values { |queries| { 'queries' => queries, 'origins' => {} } }
      receipts = Maintenance::AssessmentSecurity.collect_pair(http, inputs)
      receipts.each_value { |receipt| receipt['state'] = 'incomplete' }
      request_count = http.requests
      result = Maintenance::AssessmentSecurity.advisory_query_comparison(receipts)
      assert(http.requests == request_count && result['state'] == 'complete' && result['gaps'].empty?)
      assert(result['query_counts'] == { 'shared' => 1, 'baseline_only' => 1, 'candidate_only' => 1 })
      assert(result['advisory_counts'] == { 'shared' => 2, 'baseline_only' => 1, 'candidate_only' => 0 })
      assert(result['phase_query_sha256'] == receipts.transform_values { |receipt| receipt['queries_sha256'] })
      assert(result['differences'].map { |row| row.values_at('id', 'baseline_only_matches', 'candidate_only_matches', 'shared_queries_with_different_results') } ==
        [['GHSA-baseline', 1, 0, 0], ['GHSA-moved', 1, 1, 0]])
      assert(Maintenance::AssessmentSecurity.finding_delta(receipts)['state'] == 'incomplete')
      # Differing provider observations on a shared query are visible apart
      # from associations that changed with the query set.
      receipts['candidate']['findings'].reject! { |row| row['id'] == 'GHSA-shared' }
      result = Maintenance::AssessmentSecurity.advisory_query_comparison(receipts)
      assert(result['differences'].find { |row| row['id'] == 'GHSA-shared' }['shared_queries_with_different_results'] == 1)
    end
  end

  test('recorded advisory query comparison refuses incomplete, ambiguous and unbound receipts') do
    query = { 'commit' => 'a' * 40 }
    receipt = { 'advisory_state' => 'complete', 'queries' => [query], 'queries_sha256' => Maintenance.digest([query]),
      'findings' => [{ 'id' => 'GHSA-example', 'queries' => [query] }] }
    variants = [
      ['advisory_phase_incomplete', nil],
      ['advisory_phase_incomplete', receipt.merge('advisory_state' => 'incomplete')],
      ['advisory_query_digest_mismatch', receipt.merge('queries_sha256' => '0' * 64)],
      ['advisory_query_binding_outside_phase', receipt.merge('findings' => [{ 'id' => 'GHSA-example', 'queries' => [{ 'commit' => 'b' * 40 }] }])],
      ['malformed_advisory_query_binding', receipt.merge('findings' => receipt['findings'] * 2)],
      ['advisory_query_comparison_limit', receipt.merge('queries' => [query] * (Maintenance::AssessmentSecurity::ADVISORY_QUERY_LIMIT + 1))]
    ]
    variants.each do |gap, candidate|
      result = Maintenance::AssessmentSecurity.advisory_query_comparison('baseline' => receipt, 'candidate' => candidate)
      assert(result['state'] == 'incomplete' && result['gaps'] == [gap] &&
        result['incomplete_phases'] == ['candidate'] && !result.key?('differences'))
    end
  end

  test('archive claims reuse exact checksum and artifact receipts without borrowing phase identities') do
    %w[sidecar artifact].each do |authority|
      Dir.mktmpdir do |directory|
        claim = checksum_claim
        publisher = Maintenance::AssessmentCompilerPlugins.artifact_url(claim.fetch('component'))
        artifact = 'published jar bytes'
        expected = authority == 'sidecar' ? 'a' * 64 : Digest::SHA256.hexdigest(artifact)
        http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |url|
          if url.end_with?('.sha256')
            raise Maintenance::Failure, 'provider_http_404' if authority == 'artifact'
            expected
          else
            artifact
          end
        end)
        input = { 'lead' => { 'component' => claim.fetch('component'), 'url' => publisher, 'extension' => 'jar' },
          'identity' => { 'sha256' => expected, 'bytes' => artifact.bytesize } }
        reference = Maintenance::AssessmentCompilerLibraries.reference(http, publisher, [input], fetch: ->(url, limit) { http.get(url, max_bytes: limit, json: false) }, artifact_fallback: true)
        requests = http.requests
        claim = claim.merge('identity' => input['identity'])
        compared = Maintenance::AssessmentSecurity.byte_references(http, [claim], compiler_references: [reference], acquire: false)
        match = compared.fetch('references').first
        assert(http.requests == requests && compared['reused_compiler_publications'] == 1 && compared.fetch('gaps').empty?)
        assert(match['state'] == (authority == 'sidecar' ? 'published_checksum_matches' : 'published_artifact_bytes_match'))
        assert(match['receipt_sha256'] == reference['receipt_sha256'] && !compared['selected_classpath_proven'])
        candidate = claim.merge('identity' => claim.fetch('identity').merge('sha256' => 'f' * 64))
        mismatch = Maintenance::AssessmentSecurity.byte_references(http, [candidate], compiler_references: [reference], acquire: false)
        assert(mismatch.fetch('references').first['state'] == 'published_bytes_differ' && mismatch.fetch('gaps').include?('unverified_maven_reference_bytes'))

        variants = [[reference, reference.dup]] + [
          { 'classifier' => 'debug' }, { 'members' => { 'classes.jar' => {} } },
          { 'receipt_sha256' => 'b' * 64 }, { 'request_url' => publisher + '.other' },
          { 'identity' => { 'sha256' => 'b' * 64, 'bytes' => artifact.bytesize } }
        ].map { |change| [reference.merge(change)] }
        variants.each do |refs|
          refusal = Maintenance::AssessmentSecurity.byte_references(http, [claim], compiler_references: refs, acquire: false)
          assert(http.requests == requests && refusal.fetch('reused_compiler_publications').zero? && refusal.fetch('references').empty?)
          assert(refusal.fetch('gaps') == ['archive_references_deferred_for_publications'])
        end
        if authority == 'sidecar'
          receipt = http.receipts.find { |item| Maintenance.digest(item) == reference['receipt_sha256'] }
          File.binwrite(File.join(directory, receipt.fetch('sha256') + '.body'), 'b' * 64)
          refusal = Maintenance::AssessmentSecurity.byte_references(http, [claim], compiler_references: [reference], acquire: false)
          assert(refusal.fetch('reused_compiler_publications').zero? && http.requests == requests)
        end
      end
    end
  end

  test('exact archive reuse beyond the follow-up cap spends no request slot') do
    Dir.mktmpdir do |directory|
      claim = checksum_claim
      publisher = Maintenance::AssessmentCompilerPlugins.artifact_url(claim.fetch('component'))
      calls = []
      http = Maintenance::AssessmentHTTP.new(directory, transport: ->(url) { calls << url; 'a' * 64 })
      input = { 'lead' => { 'component' => claim.fetch('component'), 'url' => publisher, 'extension' => 'jar' } }
      reference = Maintenance::AssessmentCompilerLibraries.reference(http, publisher, [input], fetch: ->(url, limit) { http.get(url, max_bytes: limit, json: false) })
      others = 33.times.map { |i| checksum_claim('a', 'unknown' + i.to_s) }
      result = Maintenance::AssessmentSecurity.byte_references(http, others + [claim], compiler_references: [reference])
      assert(http.requests == 33 && calls.count(publisher + '.sha256') == 1 && calls.none? { |url| url.include?('unknown32') })
      assert(result.fetch('references').size == 33 && result['reused_compiler_publications'] == 1 && result['gaps'] == ['maven_reference_budget'])
    end
  end

  test('archive checksum success fits a checksum-sized aggregate allowance') do
    Dir.mktmpdir do |directory|
      claim = { 'component' => { 'group' => 'example', 'name' => 'api', 'version' => '1' }, 'identity' => { 'sha256' => 'a' * 64, 'bytes' => 100 } }
      http = Maintenance::AssessmentHTTP.new(directory, max_total_bytes: 4096, transport: ->(_url) { 'a' * 64 + "\n" })
      result = Maintenance::AssessmentSecurity.byte_references(http, [claim])
      assert(result['references'][0]['state'] == 'published_checksum_matches' && http.requests == 1 && http.charged_bytes == 65)
      assert(!result['selected_classpath_proven'])
    end
  end

  test('oversized archive checksums refuse at transport instead of consuming artifact-sized reserves') do
    Dir.mktmpdir do |directory|
      claim = { 'component' => { 'group' => 'example', 'name' => 'api', 'version' => '1' }, 'identity' => { 'sha256' => 'a' * 64, 'bytes' => 100 } }
      http = Maintenance::AssessmentHTTP.new(directory, transport: ->(_url) { 'a' * 4097 })
      result = Maintenance::AssessmentSecurity.byte_references(http, [claim])
      assert(result['gaps'].include?('provider_response_size') && http.charged_bytes == 4096)
      assert(result['references'][0]['state'] == 'incomplete')
    end
  end

  test('paired missing archive checksums preserve both advisory results within a small byte budget') do
    Dir.mktmpdir do |directory|
      calls = []
      http = Maintenance::AssessmentHTTP.new(directory, max_total_bytes: 8 * 1024 * 1024 + 64 * 4096, transport: lambda do |url, payload = nil|
        calls << url
        next JSON.generate('results' => payload['queries'].map { {} }) if payload
        raise Maintenance::Failure, 'provider_http_404'
      end)
      inputs = %w[baseline candidate].each_with_index.to_h do |phase, index|
        claims = 32.times.map do |number|
          { 'component' => { 'group' => 'example', 'name' => phase + number.to_s, 'version' => '1' },
            'identity' => { 'sha256' => 'c' * 64, 'bytes' => 100 } }
        end
        [phase, { 'queries' => [{ 'commit' => (index.zero? ? 'a' : 'b') * 40 }], 'origins' => {}, 'archive_claims' => claims }]
      end
      receipts = Maintenance::AssessmentSecurity.collect_pair(http, inputs)
      raise "Only #{http.requests}/66 requests fit the byte allowance" unless http.requests == 66
      assert(calls.first(2).all? { |url| url.end_with?('querybatch') })
      assert(http.charged_bytes <= 64 * 4096 + 1024)
      receipts.each_value do |receipt|
        assert(receipt['advisory_state'] == 'complete' && receipt['state'] == 'incomplete')
        assert(receipt['reasons'].include?('provider_http_404') && !receipt['reasons'].include?('provider_total_byte_budget'))
        assert(receipt['byte_references']['references'].size == 32 && !receipt['adoption_authorized'])
      end
      assert(Maintenance::AssessmentSecurity.finding_delta(receipts)['state'] == 'incomplete')
    end
  end

  test('paired missing checksums share original failures within the existing request allowance') do
    Dir.mktmpdir do |directory|
      calls = []
      http = Maintenance::AssessmentHTTP.new(directory, max_requests: 34, transport: lambda do |url, payload = nil|
        calls << url
        next JSON.generate('results' => payload['queries'].map { {} }) if payload
        raise Maintenance::Failure, 'provider_http_404'
      end)
      claims = %w[baseline candidate].each_with_index.to_h do |phase, index|
        [phase, 32.times.map { |number| checksum_claim(index.zero? ? 'a' : 'b', 'api' + number.to_s) }]
      end
      claims['candidate'] << checksum_claim('c', 'outside-cap')
      receipts = Maintenance::AssessmentSecurity.collect_pair(http, checksum_inputs(claims))
      raise "Repeated checksum requests: #{http.failures.map { |f| f['reason'] }.tally}" unless http.failures.size == 32
      assert(http.requests == 34 && calls.first(2).all? { |url| url.end_with?('querybatch') })
      assert(http.charged_bytes <= 32 * 4096 + 1024)
      receipts.each do |phase, receipt|
        assert(receipt['advisory_state'] == 'complete' && receipt['state'] == 'incomplete' && !receipt['adoption_authorized'])
        assert(receipt['byte_references']['references'].size == 32)
        receipt['byte_references']['references'].each_with_index do |row, index|
          assert(row['identity'] == claims.fetch(phase)[index]['identity'] && row['state'] == 'incomplete' && row['reason'] == 'provider_http_404')
          assert(row['provider_failure'] == http.failures.find { |failure| failure['url'] == row['url'] })
        end
        assert(!receipt['reasons'].include?('provider_request_budget') && !receipt['byte_references']['selected_classpath_proven'])
      end
      assert(receipts['candidate']['reasons'].include?('maven_reference_budget') && calls.none? { |url| url.include?('outside-cap') })
      assert(Maintenance::AssessmentSecurity.finding_delta(receipts)['state'] == 'incomplete')
    end
  end

  test('a later collection retries missing sidecars even with the same HTTP client') do
    Dir.mktmpdir do |directory|
      missing = true
      http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |_url, payload = nil|
        next JSON.generate('results' => payload['queries'].map { {} }) if payload
        raise Maintenance::Failure, 'provider_http_404' if missing
        'a' * 64
      end)
      inputs = checksum_inputs(%w[baseline candidate].to_h { |phase| [phase, [checksum_claim]] })
      first = Maintenance::AssessmentSecurity.collect_pair(http, inputs)
      assert(http.requests == 3 && http.failures.size == 1)
      original = first['baseline']['byte_references']['references'][0]['provider_failure'].dup
      missing = false
      second = Maintenance::AssessmentSecurity.collect_pair(http, inputs)
      assert(http.requests == 4 && http.failures.size == 1)
      assert(second.values.all? { |receipt| receipt['byte_references']['references'][0]['state'] == 'published_checksum_matches' })
      assert(first['candidate']['byte_references']['references'][0]['provider_failure'] == original)
    end
  end

  test('non-404 failures are not shared as missing checksums') do
    %w[provider_network_failure provider_http_429 provider_http_503 provider_deadline provider_request_budget provider_total_byte_budget provider_response_size].each do |reason|
      Dir.mktmpdir do |directory|
        lookups = 0
        http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |_url, payload = nil|
          next JSON.generate('results' => payload['queries'].map { {} }) if payload
          lookups += 1
          raise Maintenance::Failure, reason if lookups == 1
          'a' * 64
        end)
        inputs = checksum_inputs(%w[baseline candidate].to_h { |phase| [phase, [checksum_claim]] })
        receipts = Maintenance::AssessmentSecurity.collect_pair(http, inputs)
        assert(lookups == 2 && receipts['baseline']['byte_references']['references'][0]['reason'] == reason)
        assert(receipts['candidate']['byte_references']['references'][0]['state'] == 'published_checksum_matches')
      end
    end
  end

  test('a shared successful sidecar still compares each phase artifact identity') do
    Dir.mktmpdir do |directory|
      http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |_url, payload = nil|
        payload ? JSON.generate('results' => payload['queries'].map { {} }) : 'a' * 64
      end)
      receipts = Maintenance::AssessmentSecurity.collect_pair(http, checksum_inputs('baseline' => [checksum_claim], 'candidate' => [checksum_claim('b')]))
      assert(http.requests == 3 && receipts['baseline']['byte_references']['references'][0]['state'] == 'published_checksum_matches')
      assert(receipts['candidate']['byte_references']['references'][0]['state'] == 'published_bytes_differ')
    end
  end

  test('stale or mismatched 404 transport receipts cannot populate shared missing evidence') do
    %w[stale wrong_url wrong_payload].each do |kind|
      Dir.mktmpdir do |directory|
        http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |url, payload = nil|
          next JSON.generate('results' => payload['queries'].map { {} }) if url.end_with?('querybatch')
          raise Maintenance::Failure, 'provider_http_404'
        end)
        if kind == 'stale'
          begin
            http.get(ENV.fetch('KOTLIN_DEFAULT_MAVEN_CENTRAL_URL', 'https://repo.maven.apache.org/maven2').delete_suffix('/') + '/example/api/1/api-1.jar.sha256')
          rescue Maintenance::Failure
            assert(http.failures.size == 1)
          end
        end
        lookups = 0
        http.define_singleton_method(:get) do |url, **_options|
          lookups += 1
          fetch(url + '.other') if kind == 'wrong_url'
          packet(url, {}) if kind == 'wrong_payload'
          raise Maintenance::Failure, 'provider_http_404'
        end
        receipts = Maintenance::AssessmentSecurity.collect_pair(http, checksum_inputs(%w[baseline candidate].to_h { |phase| [phase, [checksum_claim]] }))
        assert(lookups == 2)
        assert(receipts.values.all? { |receipt| row = receipt['byte_references']['references'][0]; row['reason'] == 'provider_http_404' && !row.key?('provider_failure') })
      end
    end
  end

  test('selected archive byte evidence, not embedded coordinates, determines claim priority') do
    security = Maintenance::AssessmentSecurity
    claim = checksum_claim
    selected = claim.merge('scope' => 'cache', 'path' => 'selected.jar', 'metadata' => [claim.slice('component')], 'gaps' => [])
    other = selected.merge('path' => 'other.jar', 'identity' => checksum_claim('b').fetch('identity'))
    ownership = { 'archives' => [selected.merge('state' => 'selected_maven_owner_observed')] }
    claims = security.archive_claims({ 'archives' => [other, selected] }, ownership: ownership, classpaths: { 'archive_observations' => [] })
    assert(claims.map { |row| row.fetch('build_selected') } == [false, true])
  end

  test('embedded ANTLR acquisition refuses unmatched native captures before a publisher request') do
    proof = Maintenance::AssessmentEmbeddedAntlr
    selected = { 'component' => proof::COMPONENT, 'container_path' => proof::CONTAINER_PATH,
      'container_identity' => { 'sha256' => 'f' * 64, 'bytes' => 7 } }
    selection = %w[baseline candidate].to_h { |phase| [phase, selected] }
    Dir.mktmpdir do |raw|
      directory = File.realpath(raw)
      http = Maintenance::AssessmentHTTP.new(directory, transport: ->(_url) { raise 'unexpected publisher request' })
      capture = { 'directory' => directory, 'manifest' => { 'state' => 'collected', 'files' => {} } }
      incomplete = proof.acquire(http, { 'baseline' => capture }, selection, java_home: nil, max_age_seconds: 3600)
      assert(incomplete.values.map { |row| row.fetch('reason') }.uniq == ['embedded_antlr_paired_selection_unavailable'])
      captures = %w[baseline candidate].to_h { |phase| [phase, capture] }
      mismatch = proof.acquire(http, captures, selection, java_home: nil, max_age_seconds: 3600)
      assert(http.requests.zero? && mismatch.values.map { |row| row.fetch('reason') }.uniq == ['embedded_antlr_capture_binding_mismatch'])
    end
  end

  test('selected shaded containers supply outer publisher leads independently of embedded claims') do
    security = Maintenance::AssessmentSecurity
    component = { 'group' => 'example', 'name' => 'container', 'version' => '1.0' }
    identity = { 'sha256' => 'a' * 64, 'bytes' => 64 }
    archive = { 'scope' => 'cache', 'path' => 'gradle/container-1.0.jar', 'identity' => identity,
      'metadata' => [{ 'component' => component.merge('name' => 'member') }], 'gaps' => [] }
    row = archive.slice('scope', 'path', 'identity').merge('state' => 'embedded_claim_conflict', 'selection_observed' => true,
      'components' => [component.merge('kind' => 'maven')],
      'selected_references' => [{ 'component' => component.merge('kind' => 'maven'), 'name' => 'container-1.0.jar' }])
    report = { 'archives' => [archive] }
    build = { 'archives' => [row] }
    classpaths = { 'archive_observations' => [] }
    assert(security.archive_claims(report, ownership: build, classpaths: classpaths) == [
      { 'component' => component, 'identity' => identity, 'build_selected' => true, 'selection_scope' => 'delegated_resolver_outer_archive' }
    ])
    row['selected_references'].first['name'] = 'another.jar'
    assert(security.archive_claims(report, ownership: build, classpaths: classpaths).none? { |claim| claim['build_selected'] })
  end

  test('opaque Gradle settings archive selection requires exact evidence and a matching bundle member') do
    security = Maintenance::AssessmentSecurity
    claim = checksum_claim
    filename = "#{claim.dig('component', 'name')}-#{claim.dig('component', 'version')}.jar"
    archive = claim.merge('scope' => 'cache', 'path' => "bootstrap/kotlin-cli-0.14.1/extra/jars/#{filename}",
      'metadata' => [claim.slice('component')], 'gaps' => [])
    settings = { 'project' => ':', 'owner' => 'settings', 'configuration' => 'classpath' }
    ref = { 'name' => filename, 'component' => { 'kind' => 'opaque' }, 'scope_id' => 'settings-id' }
    binding = archive.merge('state' => 'selected_maven_owner_unassigned', 'selected_references' => [ref])
    build = lambda do |input, proof, scope, version|
      provenance = { 'archives' => [input], 'owner_inputs' => { 'toolchain_version' => version } }
      ownership = { 'archives' => [proof], 'scopes' => { 'settings-id' => scope } }
      security.archive_claims(provenance, ownership: ownership, classpaths: { 'archive_observations' => [] }).first
    end
    selected = build.call(archive, binding, settings, '0.14.1')
    assert(selected.values_at('build_selected', 'selection_scope') == [true, 'delegated_gradle_settings_classpath'])
    shaded = archive.merge('path' => 'bootstrap/kotlin-cli-0.14.1/extra/jars/shaded-container.jar')
    refute_selection = [
      [shaded, binding.merge('path' => shaded['path'], 'selected_references' => [ref.merge('name' => 'shaded-container.jar')]), settings, '0.14.1'],
      [archive.merge('identity' => claim.fetch('identity').merge('bytes' => 101)), binding, settings, '0.14.1'],
      [archive, binding, settings.merge('owner' => 'project'), '0.14.1'],
      [archive, binding, settings, '0.14.0'],
      [archive, binding.merge('state' => 'ambiguous_selected_owners'), settings, '0.14.1']
    ]
    refute_selection.each { |arguments| assert(build.call(*arguments).values_at('build_selected', 'selection_scope') == [false, nil]) }

    Dir.mktmpdir do |directory|
      http = Maintenance::AssessmentHTTP.new(directory, max_requests: 2, transport: lambda do |url|
        raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256')

        'different publisher bytes'
      end)
      results = security.paired_archive_references(http, { 'baseline' => [selected], 'candidate' => [selected] })
      assert(http.requests == 2 && results.values.all? do |phase|
        row = phase.fetch('references').first
        row['selection_scope'] == 'delegated_gradle_settings_classpath' && row['state'] == 'published_bytes_differ'
      end)
    end
  end

  test('a paired missing sidecar admits four selected JARs first and shares exact receipts') do
    security = Maintenance::AssessmentSecurity
    body = 'jar fixture'
    selected = Array.new(5) do |index|
      checksum_claim('a', "selected#{index}").merge('build_selected' => true,
        'identity' => { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize })
    end
    settings = selected.first.merge('component' => checksum_claim('a', 'settings-input').fetch('component'),
      'selection_scope' => 'delegated_gradle_settings_classpath')
    claims = [checksum_claim, settings] + selected
    Dir.mktmpdir do |directory|
      calls = []
      http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |url, payload = nil|
        next JSON.generate('results' => payload['queries'].map { {} }) if payload
        calls << url
        raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256')

        body
      end)
      inputs = checksum_inputs('baseline' => claims, 'candidate' => claims)
      phases = security.collect_pair(http, inputs)
      expected = selected.first(4).map { |claim| security.archive_jar_url(claim.fetch('component')) }
      assert(calls.first(8) == expected.flat_map { |url| [url + '.sha256', url] })
      followup = [selected.last, settings].map { |claim| security.archive_jar_url(claim.fetch('component')) }
      assert(calls.reject { |url| url.end_with?('.sha256') } == expected + followup && calls.size == 13)
      assert(http.requests == 15 && http.charged_bytes >= 7 * 4096 + 6 * body.bytesize)
      rows = phases.values.map { |phase| phase.dig('byte_references', 'references').select { |row| row['source'] == 'archive_jar_fallback' } }
      assert(rows[0] == rows[1] && rows[0].size == 6 && rows[0].all? { |row| row['state'] == 'published_artifact_bytes_match' && row['receipt_sha256'] })
      assert(phases.values.all? { |phase| phase['advisory_state'] == 'complete' })
    end
  end

  test('new embedded class claims reuse the original fresh publisher receipt in both phases') do
    tool = Maintenance::AssessmentEmbeddedClasses
    antlr = {}
    assembler = "import sys,zipfile; archive=zipfile.ZipFile(sys.stdout.buffer,'w'); " \
      "archive.writestr('example/origin/Example.class',bytes.fromhex('cafebabe01')); archive.close()"
    body, _, status = Open3.capture3('/usr/bin/python3', '-c', assembler, binmode: true)
    assert(status.success?)
    identity = { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }
    component = { 'group' => 'example', 'name' => 'embedded', 'version' => '1.0' }
    required = [{ 'scope' => 'cache', 'path' => 'selected.jar', 'identity' => identity, 'claims' => [component] }]
    phases = %w[baseline candidate]
    Dir.mktmpdir do |raw|
      root = File.realpath(raw)
      File.binwrite(File.join(root, 'selected.jar'), body)
      captured = tool.capture({ 'cache' => root }, required)
      url = Maintenance::AssessmentCompilerPlugins.artifact_url(component)
      fetcher = Maintenance::AssessmentHTTP.new(root, transport: ->(_url) { body })
      fetcher.get(url, json: false)
      receipt = fetcher.receipts.first
      packet = 'a' * 64
      cached = [{ 'reference' => { 'packet_sha256' => packet }, 'directory' => root, 'receipts' => { url => receipt } }]
      offline = Maintenance::AssessmentHTTP.new(root, transport: ->(_url) { raise Maintenance::Failure, 'provider_request_budget' })
      report = tool.compare(offline, phases.to_h { |phase| [phase, captured] }, phases.to_h { |phase| [phase, required] },
        antlr, retained_sources: cached, max_age: 3600)
      assert(offline.requests.zero? && report.values.all? do |phase|
        phase.values_at('state', 'selected', 'verified') == ['complete', 1, 1] &&
          phase.dig('archives', 0, 'claims', 0, 'retained_from_packet_sha256') == packet
      end)
      File.binwrite(File.join(root, identity.fetch('sha256') + '.body'), 'x' * identity.fetch('bytes'))
      changed = tool.compare(offline, phases.to_h { |phase| [phase, captured] }, phases.to_h { |phase| [phase, required] },
        antlr, retained_sources: cached, max_age: 3600)
      assert(changed.values.all? { |phase| phase.values_at('state', 'verified') == ['incomplete', 0] })
    end
  end

  test('stale embedded publisher bytes refresh by exact SHA-256 and reuse the receipt on paired resume') do
    embedded = Maintenance::AssessmentEmbeddedClasses
    http_client = Maintenance::AssessmentHTTP
    assembler = "import sys,zipfile; archive=zipfile.ZipFile(sys.stdout.buffer,'w'); " \
      "archive.writestr('example/origin/Example.class',bytes.fromhex('cafebabe01')); archive.close()"
    body, _, status = Open3.capture3('/usr/bin/python3', '-c', assembler, binmode: true)
    assert(status.success?)
    identity = { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }
    component = { 'group' => 'example', 'name' => 'embedded', 'version' => '1.0' }
    required = [{ 'scope' => 'cache', 'path' => 'selected.jar', 'identity' => identity, 'claims' => [component] }]
    phases = %w[baseline candidate]
    url = Maintenance::AssessmentCompilerPlugins.artifact_url(component)
    checksum_url = url + '.sha256'
    checksum_limit = Maintenance::AssessmentCompilerLibraries::MAX_CHECKSUM

    Dir.mktmpdir do |raw|
      root = File.realpath(raw)
      File.binwrite(File.join(root, 'selected.jar'), body)
      captured = embedded.capture({ 'cache' => root }, required)
      donor = http_client.new(root, transport: ->(_url) { body })
      donor.get(url, json: false)
      receipt = donor.receipts.first.merge('retrieved_at' => (Time.now.utc - 7200).iso8601)
      source = { 'reference' => { 'packet_sha256' => 'a' * 64 }, 'directory' => root, 'receipts' => { url => receipt } }
      compare = lambda do |client|
        embedded.compare(client, phases.to_h { |phase| [phase, captured] }, phases.to_h { |phase| [phase, required] },
          {}, retained_sources: [source], max_age: 3600)
      end

      checkpoint = File.join(root, 'provider-budget.json')
      limits = { max_requests: 1, max_total_bytes: checksum_limit, checkpoint: checkpoint,
        checkpoint_binding: { 'fixture' => 'embedded-checksum-refresh' } }
      refresh = http_client.new(root, **limits, transport: lambda do |request|
        assert(request == checksum_url)
        identity.fetch('sha256')
      end)
      result = compare.call(refresh)
      assert(refresh.requests == 1 && refresh.charged_bytes == 64)
      assert(result.values.all? do |phase|
        phase.values_at('state', 'selected', 'verified') == ['complete', 1, 1] &&
          phase.fetch('publisher_revalidations') == [{
            'url' => url, 'identity' => identity, 'retained_from_packet_sha256' => 'a' * 64,
            'publisher_receipt_sha256' => Maintenance.digest(receipt), 'publisher_receipt' => receipt, 'checksum_url' => checksum_url,
            'checksum_receipt_sha256' => Maintenance.digest(refresh.receipts.first)
          }]
      end)
      resume = http_client.new(root, **limits, resume: true, transport: ->(_url) { raise 'unexpected new provider call' })
      assert(compare.call(resume) == result && resume.requests == 1 && resume.charged_bytes == 64 &&
        resume.deadline_at.iso8601(6) == refresh.deadline_at.iso8601(6))

      capture = Time.now.utc - 172_800
      archived = refresh.receipts.first.merge('retrieved_at' => capture.iso8601)
      archived_receipt = receipt.merge('retrieved_at' => (capture - 7200).iso8601)
      replay_dir = File.join(root, 'recorded')
      evidence_dir = File.join(replay_dir, 'evidence')
      FileUtils.mkdir_p(evidence_dir)
      checksum_body = archived.fetch('sha256') + '.body'
      FileUtils.cp(File.join(root, checksum_body), File.join(evidence_dir, checksum_body))
      replay = Maintenance::AssessmentSelectedEmbeddedReplay::RecordedHTTP.new(replay_dir,
        { 'receipts' => [archived], 'failures' => [] }, capture, 3600)
      source.fetch('receipts')[url] = archived_receipt
      historical = compare.call(replay)
      assert(historical.values.all? do |phase|
        phase['state'] == 'complete' && phase.dig('publisher_revalidations', 0, 'checksum_receipt_sha256') ==
          Maintenance.digest(archived)
      end)
      source.fetch('receipts')[url] = receipt

      mismatch = http_client.new(root, transport: lambda do |request|
        assert(request == checksum_url)
        'f' * 64
      end)
      rejected = compare.call(mismatch)
      assert(mismatch.requests == 1 && rejected.values.all? do |phase|
        phase.values_at('state', 'verified') == ['incomplete', 0] &&
          phase.dig('archives', 0, 'claims', 0, 'reason') == 'embedded_publisher_bytes_changed'
      end)

      missing = http_client.new(root, max_requests: 2, max_total_bytes: checksum_limit + body.bytesize,
        transport: lambda do |request|
          raise Maintenance::Failure, 'provider_http_404' if request == checksum_url
          assert(request == url)
          body
        end)
      assert(compare.call(missing).values.all? { |phase| phase['state'] == 'complete' })
      assert(missing.requests == 2 && missing.charged_bytes == checksum_limit + body.bytesize)
    end
  end

  test('Netty wrapper ranges refuse changed bytes and resume under the shared provider checkpoint') do
    embedded = Maintenance::AssessmentEmbeddedClasses
    http_client = Maintenance::AssessmentHTTP
    member = Maintenance::AssessmentEmbeddedPublisher::NETTY_MEMBER
    assembler = "import io,sys,zipfile; archive=zipfile.ZipFile(sys.stdout.buffer,'w'); " \
      "archive.writestr(sys.argv[1],b'<project>selected shade recipe</project>'); archive.close()"
    body, _, status = Open3.capture3('/usr/bin/python3', '-c', assembler, member, binmode: true)
    assert(status.success?)
    identity = { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }
    url = 'https://maven-central.storage-download.googleapis.com/maven2/io/netty/netty-common/4.2.0.RC2/netty-common-4.2.0.RC2.jar'
    calls, mode, failed = [], :interrupt, false
    client = Class.new(http_client) do
      define_method(:curl_request) do |address, headers, _payload|
        raise 'unexpected range URL' unless address == url

        interval = headers.find { |header| header.start_with?('Range: bytes=') }.split('=').last
        first, last = interval.split('-').map { |value| Integer(value, 10) }
        length = last - first + 1
        calls << [first, length]
        if first.positive? && mode == :interrupt && !failed
          failed = true
          return ['', '503', "HTTP/2 503\r\n\r\n"]
        end
        etag = '"fixture-netty"'
        unless [first, length] == [0, 1]
          raise 'missing representation precondition' unless headers.include?("If-Match: #{etag}")
        end
        bytes = body.byteslice(first, length)
        bytes.setbyte(0, bytes.getbyte(0) ^ 1) if first.positive? && mode == :changed
        response = "HTTP/2 206\r\nContent-Range: bytes #{interval}/#{body.bytesize}\r\n" \
          "Content-Length: #{length}\r\nETag: #{etag}\r\n\r\n"
        [bytes, '206', response]
      end
    end
    Dir.mktmpdir do |raw|
      root = File.realpath(raw)
      File.binwrite(File.join(root, identity.fetch('sha256') + '.body'), body)
      receipt = { 'url' => url, 'sha256' => identity.fetch('sha256'), 'bytes' => body.bytesize,
        'transport' => 'https', 'transport_sha256' => Maintenance.file_sha('/usr/bin/curl'), 'request_accept' => '*/*',
        'request_sha256' => Maintenance.digest(nil), 'retrieved_at' => (Time.now.utc - 7200).iso8601 }
      source = { 'reference' => { 'packet_sha256' => 'a' * 64 }, 'directory' => root, 'receipts' => { url => receipt } }
      options = { max_requests: 384, max_total_bytes: 256 * 1024 * 1024,
        checkpoint: File.join(root, 'provider-budget.json'), checkpoint_binding: { 'fixture' => 'netty-packaging-range' },
        transport: lambda do |request|
          assert(request == url + '.sha256')
          raise Maintenance::Failure, 'provider_http_404'
        end }
      package = lambda do |provider, proofs|
        embedded.publisher_body(provider, url, [source], 3600, packaging: true, revalidations: proofs)
      end

      provider_output = File.join(root, 'provider-output')
      FileUtils.mkdir_p(provider_output)
      first = client.new(provider_output, **options)
      begin
        package.call(first, {})
        raise 'expected the transient range failure to pause the assessment'
      rescue Maintenance::AssessmentSwiftProvider::ProviderInterrupted => error
        assert(error.phases == { 'embedded_publishers' => 'provider_http_503' })
      end
      assert(first.requests == 3 && first.receipts.size == 1)

      mode = :resume
      resumed = client.new(provider_output, **options, resume: true)
      proofs = {}
      assert(package.call(resumed, proofs).first == body)
      assert(resumed.requests == 5 && resumed.deadline_at.iso8601(6) == first.deadline_at.iso8601(6))
      assert(calls.count([0, 1]) == 1 && calls.size == 4 && calls[1] == calls[2])
      assert(proofs.dig(url, 'authority') == 'published_archive_packaging_member_ranges' &&
        proofs.dig(url, 'range_receipt_sha256') == resumed.receipts.map { |entry| Maintenance.digest(entry) })
      assert(resumed.charged_bytes == Maintenance::AssessmentCompilerLibraries::MAX_CHECKSUM + calls.sum { |_, length| length })
      assert(File.binread(File.join(provider_output, identity.fetch('sha256') + '.body')) == body)

      require_relative 'lib/assessment_embedded_publisher_verification'
      verifier = Maintenance::AssessmentEmbeddedPublisherVerification
      packet = File.join(root, 'packet')
      FileUtils.mkdir_p(packet)
      FileUtils.cp_r(provider_output, File.join(packet, 'evidence'))
      native = 'b' * 32
      files = {}
      comparison = { 'publisher_revalidations' => proofs.values, 'archives' => [{ 'identity' => identity,
        'publisher_wrapper' => { 'group' => 'io.netty', 'name' => 'netty-common', 'version' => '4.2.0.RC2' } }] }
      summaries = %w[baseline candidate].to_h do |phase|
        name = "native/#{native}/assessment-advisories-#{phase}.json"
        path = File.join(packet, name)
        FileUtils.mkdir_p(File.dirname(path))
        Maintenance::RunStore.atomic(path, { 'embedded_class_attribution' => comparison })
        files[name] = Maintenance.file_sha(path)
        [phase, { 'receipt_sha256' => files[name],
          'embedded_class_attribution' => { 'publisher_revalidations_sha256' => Maintenance.digest(proofs.values) } }]
      end
      sealed = { 'stages' => { 'qualification' => { 'run_id' => native }, 'evidence' => { 'files' => files },
        'security' => { 'advisories' => summaries } } }
      recorded = JSON.parse(File.read(options.fetch(:checkpoint)))
      packet_ledger = File.join(packet, 'evidence', 'provider-budget.json')
      check = lambda do |receipts, ledger_receipts = receipts|
        ledger = recorded.except('sha256').merge('receipts' => ledger_receipts)
        Maintenance::RunStore.atomic(packet_ledger, ledger.merge('sha256' => Maintenance.digest(ledger)))
        budget = { 'provider_requests' => resumed.requests, 'provider_charged_bytes' => resumed.charged_bytes, 'provider_evidence' => receipts }
        verifier.verify!(root, packet, sealed, budget, now: Time.now.utc, max_age: 3600)
      end
      check.call(resumed.receipts)
      reject('proof differs from its provider ledger') { check.call(resumed.receipts, resumed.receipts.take(2)) }
      reject('recorded_embedded_packaging_range_missing') { check.call(resumed.receipts.take(2)) }

      mode = :changed
      changed = client.new(root, **options.except(:checkpoint, :checkpoint_binding))
      reject('embedded_publisher_packaging_bytes_changed') { package.call(changed, {}) }
    end
  end

  test('published Kotlin packaging rules bind the exact wrapper and Git blob before literal normalization') do
    packaging = Maintenance::AssessmentEmbeddedPackaging
    archive = 'kotlin-gradle-plugin-2.2.10.jar'
    identity = { 'sha256' => 'f' * 64, 'bytes' => 9999 }
    row = { 'path' => 'bootstrap/extra/jars/' + archive, 'identity' => identity }
    descriptor = { 'component' => { 'group' => 'org.jetbrains.kotlin', 'module' => 'kotlin-gradle-plugin', 'version' => '2.2.10' },
      'variants' => [{ 'files' => [identity.slice('sha256').merge('size' => 9999, 'url' => archive, 'name' => archive)] }] }
    source = <<~KOTLIN
      const val kotlinEmbeddableRootPackage = "org.jetbrains.kotlin"
      val packagesToRelocate = listOf("com.google", "org.apache",)
      packagesToRelocate.forEach { relocate(it, "$kotlinEmbeddableRootPackage.$it") }
      configureEmbeddableCompilerRelocation(withJavaxInject = false)
    KOTLIN
    github = { 'path' => packaging::KOTLIN_RELOCATION, 'type' => 'file', 'encoding' => 'base64', 'size' => source.bytesize,
      'content' => Base64.strict_encode64(source), 'sha' => Digest::SHA1.hexdigest("blob #{source.bytesize}\0" + source) }
    Dir.mktmpdir do |directory|
      http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |url|
        JSON.generate(url.end_with?('.module') ? descriptor : github)
      end)
      result = packaging.kotlin_literals(http, row, [], 3600)
      assert(result['roots'] == %w[com/google/ org/apache/] && http.requests == 2)
      assert(packaging.kotlin_literals(http, row.merge('identity' => identity.merge('bytes' => 10_000)), [], 3600).nil?)
      bad = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |url|
        JSON.generate(url.end_with?('.module') ? descriptor : github.merge('sha' => '1' * 40))
      end)
      assert(packaging.kotlin_literals(bad, row, [], 3600).nil?)
    end
  end

  test('embedded ANTLR proof requires exact paired Gradle settings selection and a fresh publisher receipt') do
    antlr = Maintenance::AssessmentEmbeddedAntlr
    identity = { 'sha256' => 'a' * 64, 'bytes' => 100 }
    archive = { 'scope' => 'cache', 'path' => antlr::CONTAINER_PATH, 'identity' => identity, 'gaps' => [],
      'metadata' => [{ 'member' => antlr::METADATA, 'component' => antlr::COMPONENT }] }
    reference = { 'name' => antlr::CONTAINER, 'component' => { 'kind' => 'opaque' }, 'scope_id' => 'selected-scope' }
    binding = archive.merge('state' => 'selected_maven_owner_unassigned', 'selected_references' => [reference])
    scope = { 'project' => ':', 'owner' => 'settings', 'configuration' => 'classpath' }
    provenance = { 'archives' => [archive], 'owner_inputs' => { 'toolchain_version' => '0.14.1' } }
    ownership = { 'archives' => [binding], 'scopes' => { 'selected-scope' => scope } }
    selected = antlr.selection(provenance, ownership)
    assert(selected.values_at('container_identity', 'settings_scope_ids') == [identity, ['selected-scope']])
    assert(antlr.selection(provenance.merge('archives' => [archive, archive]), ownership).nil?)
    assert(antlr.selection(provenance, ownership.merge('scopes' => { 'selected-scope' => scope.merge('owner' => 'project') })).nil?)

    receipt = antlr::PUBLISHER_IDENTITY.merge('url' => Maintenance::AssessmentSecurity.archive_jar_url(antlr::COMPONENT),
      'transport' => 'https', 'transport_sha256' => Maintenance.file_sha('/usr/bin/curl'), 'request_sha256' => Maintenance.digest(nil),
      'request_accept' => '*/*', 'retrieved_at' => NOW.iso8601)
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      File.write(File.join(directory, 'publisher-receipt.json'), JSON.generate(receipt))
      verify = lambda do |candidate, now|
        proof = antlr.replay(directory, { 'baseline' => selected, 'candidate' => candidate },
          java_home: nil, max_age_seconds: 86_400, now: now)
        proof.values.map { |phase| phase.fetch('reason') }.uniq
      end
      assert(verify.call(selected, NOW) == ['embedded_antlr_java_unavailable'])
      assert(verify.call(selected, NOW + 86_401) == ['embedded_antlr_publisher_receipt_stale'])
      assert(verify.call(selected, NOW - 1) == ['embedded_antlr_publisher_receipt_stale'])
      changed = selected.merge('container_identity' => identity.merge('sha256' => 'b' * 64))
      assert(verify.call(changed, NOW) == ['embedded_antlr_paired_selection_unavailable'])
      assert(verify.call(nil, NOW) == ['embedded_antlr_paired_selection_unavailable'])
      File.write(File.join(directory, 'publisher-receipt.json'), JSON.generate(receipt.merge('redirect' => 'https://other.invalid')))
      assert(verify.call(selected, NOW) == ['embedded_antlr_publisher_receipt_invalid'])
    end
  end

  test('successful embedded ANTLR proof replaces only its exact archive lead and keeps advisory queries') do
    antlr = Maintenance::AssessmentEmbeddedAntlr
    security = Maintenance::AssessmentSecurity
    claim = checksum_claim.merge('component' => antlr::COMPONENT, 'build_selected' => false)
    other = claim.merge('identity' => checksum_claim('b').fetch('identity'))
    another_scope = claim.merge('build_selected' => true)
    query = { 'package' => { 'ecosystem' => 'Maven', 'name' => 'org.antlr:antlr4-runtime' }, 'version' => '4.5.3' }
    proof = { 'state' => antlr::MATCH, 'component' => antlr::COMPONENT, 'container_identity' => claim.fetch('identity') }
    Dir.mktmpdir do |directory|
      url = security.archive_jar_url(antlr::COMPONENT) + '.sha256'
      calls = []
      http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |request_url, payload = nil|
        if payload
          assert(payload.fetch('queries') == [query])
          next JSON.generate('results' => [{}])
        end
        calls << request_url
        'b' * 64
      end)
      inputs = checksum_inputs('baseline' => [claim], 'candidate' => [claim]).transform_values { |input| input.merge('queries' => [query]) }
      paired_proof = { 'baseline' => proof, 'candidate' => proof }
      receipts = security.collect_pair(http, inputs, embedded_antlr: paired_proof)
      assert(calls.empty? && receipts.values.all? do |phase|
        phase['advisory_state'] == 'complete' && phase['embedded_antlr_provenance'] == proof && phase.dig('byte_references', 'references').empty?
      end)
      inputs.each_value { |input| input.fetch('archive_claims').concat([other, another_scope]) }
      receipts = security.collect_pair(http, inputs, embedded_antlr: paired_proof)
      assert(calls.include?(url) && receipts.values.all? do |phase|
        phase.dig('byte_references', 'references').map { |row| row.values_at('identity', 'build_selected') } ==
          [another_scope.values_at('identity', 'build_selected'), other.values_at('identity', 'build_selected')]
      end)
    end
  end

  test('archive fallback refuses mismatched paired identity, unexpected bytes and exhausted headroom') do
    security = Maintenance::AssessmentSecurity
    body = 'jar fixture'
    claim = checksum_claim.merge('build_selected' => true, 'identity' => { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize })
    changed = claim.merge('identity' => claim.fetch('identity').merge('sha256' => 'b' * 64))
    fixtures = [
      [changed, body, 32, 'incomplete', 'provider_http_404', 1],
      [claim, 'x' + body.byteslice(1..), 32, 'published_bytes_differ', nil, 2],
      [claim, body.byteslice(1..), 32, 'published_bytes_differ', nil, 2],
      [claim, body, 1, 'incomplete', 'provider_request_budget', 1]
    ]
    fixtures.each do |candidate, published, budget, state, reason, requests|
      Dir.mktmpdir do |directory|
        http = Maintenance::AssessmentHTTP.new(directory, max_requests: budget, transport: lambda do |url|
          raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256')

          published
        end)
        result = security.paired_archive_references(http, { 'baseline' => [claim], 'candidate' => [candidate] })
        assert(http.requests == requests && result.values.all? { |phase| phase.fetch('references').first.values_at('state', 'reason') == [state, reason] })
      end
    end
  end

  test('paired archive follow-up batches use captured missing sidecars without repeating their requests') do
    security = Maintenance::AssessmentSecurity
    bodies = {}
    claims = 13.times.map do |index|
      body = "selected archive #{index}"
      claim = checksum_claim('a', "library#{index}").merge('build_selected' => true,
        'identity' => { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize })
      bodies[security.archive_jar_url(claim.fetch('component'))] = body
      claim
    end
    Dir.mktmpdir do |directory|
      http = Maintenance::AssessmentHTTP.new(directory, max_requests: 32, transport: lambda do |url|
        raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256')

        bodies.fetch(url)
      end)
      initial = security.paired_archive_references(http, { 'baseline' => claims.first(12), 'candidate' => claims })
      before = http.requests
      result = security.recover_paired_archive_fallbacks(http, initial)
      assert(http.requests - before == 8 && result.values.all? { |phase| phase['paired_followup_matches'] == 8 })
      assert(http.failures.count { |row| row['reason'] == 'provider_http_404' } == 13)
      assert(result['baseline']['gaps'].empty?)
      assert(result['candidate']['references'].last['state'] == 'incomplete')
    end
  end

  test('archive completion checks unattempted selected inputs and shares a publisher match across phases') do
    security = Maintenance::AssessmentSecurity
    raw = 'archive body'
    identity = { 'sha256' => Digest::SHA256.hexdigest(raw), 'bytes' => raw.bytesize }
    claims = %w[already-seen new-module].map { |name| checksum_claim('a', name).merge('identity' => identity, 'build_selected' => true) }
    existing = claims.first.merge('state' => 'published_checksum_matches', 'reference_sha256' => identity.fetch('sha256'))
    embedded = claims.last.merge('state' => 'published_bytes_differ', 'build_selected' => false,
      'identity' => identity.merge('sha256' => 'b' * 64))
    report = { 'baseline' => { 'gaps' => [], 'references' => [] }, 'candidate' => { 'gaps' => [], 'references' => [existing, embedded] } }
    selections = %w[baseline candidate].to_h { |phase| [phase, claims] }
    observed = []
    Dir.mktmpdir do |directory|
      http = Maintenance::AssessmentHTTP.new(directory, transport: lambda do |url|
        observed << url
        raise Maintenance::Failure, 'provider_http_404' if url.end_with?('.sha256')

        raw
      end)
      result = security.complete_paired_archive_references(http, report, selections)
      url = security.archive_jar_url(claims.last.fetch('component'))
      assert(observed == [url + '.sha256', url])
      assert(result.values.all? { |phase| phase['verified_paired_selected_archives'] == 2 })
      assert(result.fetch('baseline').fetch('gaps').empty?)
      assert(result.fetch('candidate').fetch('references').include?(embedded))
      assert(result.fetch('candidate').fetch('gaps') == ['unverified_maven_reference_bytes'])
    end
  end

  test('selected oversized JAR ranges bind both phases and reject changed retained chunks') do
    security = Maintenance::AssessmentSecurity
    component = { 'group' => 'example', 'name' => 'large', 'version' => '1' }
    chunk_bytes = Maintenance::AssessmentHTTP::MAX_BYTES
    archive = ('a' * chunk_bytes) + 'b'
    identity = { 'bytes' => archive.bytesize, 'sha256' => Digest::SHA256.hexdigest(archive) }
    claim = { 'component' => component, 'identity' => identity, 'build_selected' => true }
    phases = { 'baseline' => [claim], 'candidate' => [claim] }
    url = security.archive_jar_url(component)
    Dir.mktmpdir do |raw|
      root = File.realpath(raw)
      FileUtils.mkdir_p(File.join(root, '.maintenance'))
      store = Maintenance::AssessmentSelectedArchiveRanges.new(root, policy_sha256: 'a' * 64, max_age_seconds: 3600)
      http = Maintenance::AssessmentHTTP.new(root, max_requests: 3, max_total_bytes: archive.bytesize + 4096,
        transport: ->(_url) { raise Maintenance::Failure, 'provider_http_404' })
      http.define_singleton_method(:curl_request) do |uri, headers, _payload|
        raise 'unexpected publication' unless uri == url
        range = headers.grep(/\ARange: bytes=/).first.delete_prefix('Range: bytes=')
        first, last = range.split('-').map(&:to_i)
        length = last - first + 1
        raise 'missing If-Match' if first.positive? && !headers.include?('If-Match: "canonical"')

        [archive.byteslice(first, length), '206', "HTTP/2 206\r\nContent-Range: bytes #{range}/#{archive.bytesize}\r\n" \
          "ETag: \"canonical\"\r\nContent-Length: #{length}\r\n\r\n"]
      end
      before = security.paired_archive_references(http, phases)
      result = security.complete_paired_archive_references(http, before, phases, archive_ranges: store)
      assert(http.requests == 3 && result.values.all? do |phase|
        phase.fetch('references').first.values_at('state', 'source') == %w[published_artifact_bytes_match selected_archive_ranges]
      end)
      offline = Maintenance::AssessmentHTTP.new(root, max_requests: 0)
      replay = security.paired_archive_references(offline, phases, archive_ranges: store)
      assert(offline.requests.zero? && replay.values.all? { |phase| phase.fetch('retained_archive_publications') == 1 })
      wrong = identity.merge('sha256' => '0' * 64)
      assert(store.replay(phases.merge('candidate' => [claim.merge('identity' => wrong)])).nil?)
      directory = File.join(root, '.maintenance', Maintenance::AssessmentSelectedArchiveRanges::DIRECTORY)
      pointer = JSON.parse(File.read(File.join(directory, 'latest.json')))
      proof = File.join(directory, pointer.fetch('directory'))
      receipt = JSON.parse(File.read(File.join(proof, 'result.json'))).fetch('ranges').last
      File.binwrite(File.join(proof, receipt.fetch('sha256') + '.body'), 'c')
      assert(store.replay(phases).nil?)
    end
  end

  test('full assessments automatically retain paired archive fallback bytes for subsequent assessments') do
    security = Maintenance::AssessmentSecurity
    policy = 'c' * 64
    run = 'a' * 32
    native = 'b' * 32
    body = 'a newly selected archive'
    sha = Digest::SHA256.hexdigest(body)
    claim = checksum_claim.merge('build_selected' => true, 'identity' => { 'sha256' => sha, 'bytes' => body.bytesize })
    url = security.archive_jar_url(claim.fetch('component'))
    claims = %w[baseline candidate].to_h { |phase| [phase, [claim.merge('selection_scope' => phase)]] }
    Dir.mktmpdir do |raw|
      root = File.realpath(raw)
      output = File.join(root, '.maintenance', 'release-assessments', run)
      evidence = File.join(output, 'evidence')
      FileUtils.mkdir_p(evidence)
      http = Maintenance::AssessmentHTTP.new(evidence, transport: lambda do |path|
        raise Maintenance::Failure, 'provider_http_404' if path.end_with?('.sha256')

        body
      end)
      pair = security.paired_archive_references(http, claims)
      files = {}
      advisories = pair.to_h do |phase, result|
        relative = "native/#{native}/assessment-advisories-#{phase}.json"
        path = File.join(output, relative)
        FileUtils.mkdir_p(File.dirname(path))
        Maintenance::RunStore.atomic(path, { 'byte_references' => result })
        files[relative] = Maintenance.file_sha(path)
        [phase, { 'receipt_sha256' => files.fetch(relative), 'live_archive_fallback_matches' => 1 }]
      end
      packet = { 'schema' => 1, 'kind' => 'local_release_assessment', 'run_id' => run, 'policy_sha256' => policy,
        'operation_state' => 'assessment_packet_recorded', 'provider_evidence' => http.receipts, 'provider_failures' => http.failures,
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false,
        'assessments' => [{ 'assessment_started' => true, 'stages' => { 'qualification' => { 'state' => 'complete', 'run_id' => native },
          'security' => { 'advisories' => advisories }, 'evidence' => { 'state' => 'complete', 'files' => files } } }] }
      packet['packet_sha256'] = Maintenance.digest(packet)
      Maintenance::RunStore.atomic(File.join(output, 'report.json'), packet)
      cache = Maintenance::AssessmentArchiveJarCache.new(root, policy_sha256: policy, max_age_seconds: 3600)
      assert(cache.load.empty?)
      cache.remember_assessment(output, packet)
      assert(cache.load.fetch(url).fetch('identity') == claim.fetch('identity'))
      offline = Maintenance::AssessmentHTTP.new(evidence, transport: ->(_url) { raise 'unexpected network request' })
      replay = security.paired_archive_references(offline, claims, acquire: false, archive_cache: cache)
      assert(offline.requests.zero? && replay.values.all? { |phase| phase.fetch('retained_archive_publications') == 1 })
      assert(cache.load(now: Time.now.utc + 3601).empty?)
      File.binwrite(File.join(evidence, sha + '.body'), 'x' * body.bytesize)
      assert(cache.load.empty?)
    end
  end

  test('archive proof reuse preserves fresh publisher receipts across scoped passes and refuses changed bytes') do
    security = Maintenance::AssessmentSecurity
    cache_class = Maintenance::AssessmentArchiveJarCache
    policy = 'c' * 64
    run = 'a' * 32
    native = 'b' * 32
    Dir.mktmpdir do |root|
      root = File.realpath(root)
      retained = File.join(root, '.maintenance', 'release-assessments', run)
      store = File.join(root, '.maintenance', 'archive-jar-fallback')
      FileUtils.mkdir_p(retained)
      packet = { 'schema' => 1, 'kind' => 'local_release_assessment', 'run_id' => run, 'policy_sha256' => policy,
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false,
        'assessments' => [{ 'assessment_started' => true, 'stages' => { 'qualification' => { 'state' => 'complete', 'run_id' => native } } }] }
      packet['packet_sha256'] = Maintenance.digest(packet)
      Maintenance::RunStore.atomic(File.join(retained, 'report.json'), packet)
      cache = cache_class.new(root, policy_sha256: policy, max_age_seconds: 3600)
      values = %w[one two three].map do |name|
        body = "archive #{name}"
        checksum = Digest::SHA256.hexdigest(body)
        folder = "priority-#{name}"
        output = File.join(store, folder)
        FileUtils.mkdir_p(output)
        claim = checksum_claim('a', name).merge('build_selected' => true,
          'identity' => { 'sha256' => checksum, 'bytes' => body.bytesize })
        http = Maintenance::AssessmentHTTP.new(output, transport: lambda do |url|
          if url.end_with?('.sha256')
            raise Maintenance::Failure, 'provider_http_404' unless name == 'three'

            next checksum + "\n"
          end
          body
        end)
        if name == 'three'
          url = security.archive_jar_url(claim.fetch('component'))
          http.get(url + '.sha256', json: false, max_bytes: Maintenance::AssessmentCompilerLibraries::MAX_CHECKSUM)
          sidecar = http.receipts.first
          row = claim.merge(security.archive_jar_fallback(http, url, claim.fetch('identity'))).merge(
            'source' => 'archive_jar_with_checksum', 'checksum_receipt_sha256' => Maintenance.digest(sidecar))
          rows = %w[baseline candidate].to_h { |phase| [phase, [row]] }
        else
          result = security.paired_archive_references(http, { 'baseline' => [claim], 'candidate' => [claim] })
          rows = result.transform_values { |phase| phase.fetch('references') }
        end
        proof = { 'scope' => 'paired_build_selected_archive_priority_replay', 'retained_packet_sha256' => packet.fetch('packet_sha256'),
          'native_run_id' => native, 'provider_receipts' => http.receipts, 'provider_failures' => http.failures,
          'provider_requests' => http.requests, 'network_requests' => http.requests, 'charged_bytes' => http.charged_bytes,
          'phases' => rows }
        proof['sha256'] = Maintenance.digest(proof)
        Maintenance::RunStore.atomic(File.join(output, 'result.json'), proof)
        reference = { 'run_id' => run, 'directory' => folder, 'proof_sha256' => proof.fetch('sha256') }
        cache.remember(reference)
        [claim, output, proof, reference]
      end

      references = values.map(&:last)
      pointer = File.join(store, 'latest.json')
      singles = JSON.parse(File.read(pointer)).fetch('references')
      assert(singles == references)
      reject('archive_jar_cache_invalid_group') { cache.remember_group(references + [references.first]) }
      reject('archive_jar_cache_invalid_group') { cache.remember_group([references.first, references.last.merge('run_id' => 'f' * 32)]) }
      cache.remember_group(references)
      grouped = File.read(pointer)
      assert(JSON.parse(grouped).fetch('references').size == 1 && cache.load.size == 3)
      cache.remember_group(references.first(2))
      assert(JSON.parse(File.read(pointer)).fetch('references').first == references.last && cache.load.size == 3)
      cache.remember_group(references)

      original_limit = security::ARCHIVE_JAR_FALLBACK_BYTES
      begin
        security.send(:remove_const, :ARCHIVE_JAR_FALLBACK_BYTES)
        security.const_set(:ARCHIVE_JAR_FALLBACK_BYTES, values.first(2).sum { |claim, *| claim.dig('identity', 'bytes') })
        assert(cache.load.size == 2)
        reject('archive_jar_cache_proof_unavailable') { cache.remember_group(references) }
        assert(File.read(pointer) == grouped)
      ensure
        security.send(:remove_const, :ARCHIVE_JAR_FALLBACK_BYTES)
        security.const_set(:ARCHIVE_JAR_FALLBACK_BYTES, original_limit)
      end

      claims = values.map(&:first)
      offline = Maintenance::AssessmentHTTP.new(root, transport: ->(*) { raise 'unexpected archive transfer' })
      replay = security.paired_archive_references(offline, { 'baseline' => claims, 'candidate' => claims }, acquire: false, archive_cache: cache)
      assert(offline.requests.zero? && offline.charged_bytes.zero? && replay.values.all? { |phase| phase['retained_archive_publications'] == 3 })
      assert(replay.values.all? do |phase|
        phase['references'].map { |row| row.fetch('source') }.tally == { 'retained_archive_jar_fallback' => 2, 'retained_archive_jar_with_checksum' => 1 } &&
          phase['references'].all? { |row| row.key?('retrieved_at') }
      end)
      assert(cache.load(now: Time.now.utc + 3601).empty?)
      mismatched = claims.first.merge('identity' => claims.first.fetch('identity').merge('sha256' => 'd' * 64))
      replay = security.paired_archive_references(offline, { 'baseline' => claims, 'candidate' => [mismatched, *claims.drop(1)] }, acquire: false, archive_cache: cache)
      assert(replay.values.all? { |phase| phase['retained_archive_publications'] == 2 })
      claim, output, proof, ref = values.first
      offline_proof = proof.merge('network_requests' => 0)
      offline_proof['sha256'] = Maintenance.digest(offline_proof.reject { |key, _| key == 'sha256' })
      Maintenance::RunStore.atomic(File.join(output, 'result.json'), offline_proof)
      assert(cache.load(ref.merge('proof_sha256' => offline_proof.fetch('sha256'))).empty?)
      Maintenance::RunStore.atomic(File.join(output, 'result.json'), proof)
      File.binwrite(File.join(output, claim.dig('identity', 'sha256') + '.body'), 'changed')
      assert(cache.load.size == 2 && cache.load(ref).empty?)
      _, output, proof, ref = values.last
      sidecar = proof.fetch('provider_receipts').first
      path = File.join(output, sidecar.fetch('sha256') + '.body')
      original = File.binread(path)
      File.binwrite(path, original.sub(/\A./, 'z'))
      assert(cache.load.size == 1 && cache.load(ref).empty?)
      File.binwrite(path, original)
      stale = Time.now.utc - 3601
      sidecar['retrieved_at'] = stale.iso8601
      proof.fetch('phases').each_value { |rows| rows.first['checksum_receipt_sha256'] = Maintenance.digest(sidecar) }
      proof['sha256'] = Maintenance.digest(proof.reject { |key, _| key == 'sha256' })
      Maintenance::RunStore.atomic(File.join(output, 'result.json'), proof)
      assert(cache.load(ref.merge('proof_sha256' => proof.fetch('sha256'))).empty?)
    end
  end

  test('published checksum references distinguish matched, changed and unavailable archive bytes') do
    component = { 'group' => 'example', 'name' => 'api', 'version' => '1.0.0' }
    claim = { 'component' => component, 'identity' => { 'sha256' => 'a' * 64, 'bytes' => 100 } }
    http = Object.new
    http.define_singleton_method(:get) { |_url, **_options| 'a' * 64 + "\n" }
    matched = Maintenance::AssessmentSecurity.byte_references(http, [claim])
    assert(matched['gaps'].empty? && matched['references'].first['state'] == 'published_checksum_matches' && !matched['selected_classpath_proven'])
    http.define_singleton_method(:get) { |_url, **_options| 'b' * 64 }
    assert(Maintenance::AssessmentSecurity.byte_references(http, [claim])['references'].first['state'] == 'published_bytes_differ')
    http.define_singleton_method(:get) { |_url, **_options| raise Maintenance::Failure, 'provider_http_404' }
    missing = Maintenance::AssessmentSecurity.byte_references(http, [claim])
    assert(missing['references'].first['state'] == 'incomplete' && !missing['gaps'].empty?)
  end

  test('actual delegated configuration queries reuse validated producers without upgrading condition coverage') do
    graph = { 'format' => 'toolchain-pretty-graph-v1', 'graphs' => [{ 'nodes' => [{ 'coordinate' => { 'group' => 'example', 'name' => 'api', 'selected' => '1.0.0' } }] }] }
    delegated = BuildInputsTest.delegated
    delegated['gradle'] = '9.8'
    provenance = { 'archives' => [], 'owner_inputs' => { 'state' => 'collected', 'compiler_version' => '2.4.10',
      'selected_plugin_artifacts' => {}, 'delegated_graphs' => [{ 'data' => delegated }], 'complete_target_graph' => false } }
    result = Maintenance::AssessmentSecurity.queries(graph, provenance)
    query = { 'package' => { 'ecosystem' => 'Maven', 'name' => 'org.jetbrains.kotlin:kotlin-gradle-plugin' }, 'version' => '2.4.10' }
    assert(result['queries'].include?(query) && result['origins'][Maintenance.digest(query)] == ['observed_delegated_configuration'])
    assert(result['gaps'].include?('delegated_transform_or_agp_conditions_unproven') && result['gaps'].include?('selected_build_owner_classpaths_unproven'))
    delegated['configurations'][0]['state'] = 'incomplete'
    reject('Incomplete delegated') { Maintenance::AssessmentSecurity.queries(graph, provenance) }
  end

  test('owner capture binds actual compiler arguments and refuses settings/telemetry disagreement') do
    Dir.mktmpdir do |root|
      work, cache, home, control = %w[work cache home control].map { |name| File.join(root, name) }
      FileUtils.mkdir_p([File.join(work, 'build/logs'), File.join(cache, 'gradle/mobi-delegated-evidence'), home, control])
      File.write(File.join(cache, 'selected.jar'), 'plugin bytes')
      trace = BuildInputsTest.traces.first.fetch('payloads').first
      trace_path = File.join(work, 'build/logs/kotlin_cli_traces.jsonl')
      File.write(trace_path, JSON.generate(trace) + "\n")
      File.write(File.join(cache, 'gradle/mobi-delegated-evidence/build.json'), JSON.generate(BuildInputsTest.delegated))
      File.write(File.join(control, 'effective-settings.json'), JSON.generate('shared-core' => { 'settings' => { 'kotlin' => { 'version' => '2.4.10' } } }))
      check = Maintenance::AssessmentCheck.allocate
      { work: work, cache: cache, control: control, env: { 'HOME' => home }, version: '0.12.2', report: { 'toolchain_version' => '0.12.2' } }.each { |name, value| check.instance_variable_set('@' + name.to_s, value) }
      result = check.capture_owner_inputs
      assert(result['state'] == 'collected' && result['invocations'].size == 15 && !result['complete_target_graph'])
      assert(result['toolchain_version'] == '0.12.2' && result['effective_settings_sha256'] == Maintenance.digest(result['effective_settings']))
      assert(result['selected_plugin_artifacts']['{cache}/selected.jar']['sha256'] == Maintenance.file_sha(File.join(cache, 'selected.jar')))
      File.write(trace_path, JSON.generate(trace).gsub('2.4.10', '2.4.20') + "\n")
      assert(check.capture_owner_inputs['state'] == 'incomplete')
      raw = JSON.parse(File.read(File.join(control, 'owner-producers.json')))
      assert(raw['files'].any? { |file| Base64.strict_decode64(file['base64']).include?('2.4.20') && Digest::SHA256.hexdigest(Base64.strict_decode64(file['base64'])) == file['sha256'] })
    end
  end

  class AuthorityFixture
    attr_accessor :mutate, :history, :bodies, :paths
    attr_reader :calls
    def initialize
      @calls = []; @history = ['c' * 40]
      @paths = %w[a b].to_h { |key| [key * 40, 'docs/topics/native/native-swift-export.md'] }
      @bodies = %w[a b c].to_h { |key| [key * 40, 'Official Swift export API documentation'] }
    end

    def blob(body)
      Digest::SHA1.hexdigest("blob #{body.bytesize}\0" + body)
    end

    def get(url, **options)
      @calls << { 'url' => url, 'options' => options }
      uri = URI(url); query = URI.decode_www_form(uri.query.to_s).to_h
      data = if uri.path.end_with?('/commits') && query['until']
        commit = Time.iso8601(query['until']) < NOW ? 'a' * 40 : 'b' * 40
        [{ 'sha' => commit, 'commit' => { 'tree' => { 'sha' => commit.start_with?('a') ? '1' * 40 : '2' * 40 }, 'committer' => { 'date' => (Time.iso8601(query['until']) - 1).iso8601 } } }]
      elsif uri.path.include?('/git/trees/')
        commit = uri.path.end_with?('1' * 40) ? 'a' * 40 : 'b' * 40
        path = paths.fetch(commit)
        parents = path.split('/')[0...-1].each_index.map { |i| { 'path' => path.split('/').take(i + 1).join('/'), 'type' => 'tree', 'mode' => '040000', 'sha' => 'f' * 40 } }
        { 'sha' => uri.path.split('/').last, 'truncated' => false, 'tree' => parents + [{ 'path' => path, 'type' => 'blob', 'mode' => '100644', 'sha' => blob(bodies.fetch(commit)), 'size' => bodies.fetch(commit).bytesize }] }
      elsif uri.path.include?('/contents/')
        commit = query.fetch('ref'); body = bodies.fetch(commit)
        { 'type' => 'file', 'path' => uri.path.split('/contents/', 2).last, 'encoding' => 'base64', 'content' => Base64.strict_encode64(body), 'sha' => blob(body), 'size' => body.bytesize }
      elsif uri.path.include?('/compare/')
        before, after = uri.path.split('/').last.split('...')
        status = after == 'c' * 40 ? 'behind' : before == after ? 'identical' : 'ahead'
        { 'base_commit' => { 'sha' => before }, 'merge_base_commit' => { 'sha' => status == 'behind' ? after : before }, 'status' => status }
      elsif uri.path.end_with?('/commits')
        history.map { |sha| { 'sha' => sha } }
      elsif uri.path.include?('/commits/')
        commit = uri.path.split('/').last
        { 'sha' => commit, 'parents' => [{ 'sha' => 'f' * 40 }], 'commit' => { 'committer' => { 'date' => (NOW - 1000).iso8601 } },
          'files' => [{ 'filename' => paths.fetch('b' * 40), 'status' => 'modified', 'sha' => blob(bodies.fetch(commit)) }] }
      else
        raise 'Unexpected authority request: ' + url
      end
      mutate ? mutate.call(url, data) : data
    end
  end

  def self.authority_document(fixture)
    Maintenance::AssessmentAuthorityDocuments.collect(fixture, baseline_published: (NOW - 100).iso8601, candidate_published: NOW.iso8601)
  end

  test('dated authority discovery binds complete trees and document bytes without a guessed path') do
    fixture = AuthorityFixture.new
    result = authority_document(fixture)
    assert(result['state'] == 'complete' && result['acquisition_state'] == 'complete' && result['history'].empty?)
    assert(result['baseline']['path'] == 'docs/topics/native/native-swift-export.md' && result['baseline']['blob_sha'] == fixture.blob(fixture.bodies['a' * 40]))
    assert(result['history_boundary']['commit'] == 'c' * 40 && result['history_boundary']['relation'] == 'baseline_ancestor')
    query = URI.decode_www_form(URI(fixture.calls.find { |call| call['url'].include?('/commits?') && call['url'].include?('path=') }['url']).query).to_h
    assert(query['sha'] == 'b' * 40 && !query.key?('since') && !query.key?('until'))
    assert(fixture.calls.none? { |call| call['url'].include?('ref=main') || call['url'].include?('native-swift-export.md?ref=HEAD') })
  end

  test('authority tree ambiguity truncation unsafe modes and identity drift refuse without fallback') do
    mutations = [
      ->(data) { data['truncated'] = true },
      ->(data) { data['sha'] = '0' * 40 },
      ->(data) { data['tree'] = [] },
      ->(data) { data['tree'] << data['tree'].last.dup },
      ->(data) { data['tree'] << data['tree'].last.merge('path' => 'docs/topics/native-swift-export.md') },
      ->(data) { data['tree'].last['mode'] = '120000' },
      ->(data) { data['tree'].first.delete('mode'); data['tree'].first.delete('type') },
      ->(data) { data['tree'].last['size'] = 256 * 1024 + 1 },
      ->(data) { data['tree'].last['path'] = '../native-swift-export.md' },
      ->(data) { data['tree'] *= 25_001 }
    ]
    mutations.each do |mutation|
      fixture = AuthorityFixture.new
      fixture.mutate = ->(url, data) { mutation.call(data) if url.include?('/git/trees/'); data }
      result = authority_document(fixture)
      assert(result['state'] == 'incomplete' && result['gaps'].any? && result['acquisition_state'] != 'complete')
    end
    %w[sha content path encoding size].each do |field|
      fixture = AuthorityFixture.new
      fixture.mutate = ->(url, data) { data[field] = field == 'size' ? 100 : 'wrong' if url.include?('/contents/'); data }
      assert(authority_document(fixture)['state'] == 'incomplete')
    end
  end

  test('authority selection rejects absent malformed future reversed and unrelated dated revisions') do
    [
      ->(url, data) { url.include?('/commits?until=') ? [] : data },
      ->(url, data) { data.first['commit']['committer']['date'] = (NOW + 1).iso8601 if url.include?('/commits?until='); data },
      ->(url, data) { data.first['commit']['tree']['sha'] = 'wrong' if url.include?('/commits?until='); data },
      ->(url, data) { data['status'] = 'diverged' if url.include?('/compare/'); data }
    ].each do |mutation|
      fixture = AuthorityFixture.new; fixture.mutate = mutation
      assert(authority_document(fixture)['state'] == 'incomplete')
    end
    result = Maintenance::AssessmentAuthorityDocuments.collect(AuthorityFixture.new, baseline_published: NOW.iso8601, candidate_published: (NOW - 100).iso8601)
    assert(result['gaps'].include?('authority_document_interval_dates'))
    fixture = AuthorityFixture.new
    result = Maintenance::AssessmentAuthorityDocuments.collect(fixture, baseline_published: NOW.iso8601, candidate_published: (Time.now.utc + 60).iso8601)
    assert(result['gaps'].include?('authority_document_interval_dates') && fixture.calls.empty?)
  end

  test('authority history retains backdated changes and reverts without granting applicability') do
    fixture = AuthorityFixture.new
    fixture.history = %w[e d c].map { |key| key * 40 }
    fixture.bodies['d' * 40] = 'Changed guide with different supported APIs'
    fixture.bodies['e' * 40] = fixture.bodies['a' * 40]
    result = authority_document(fixture)
    assert(result['acquisition_state'] == 'complete' && result['state'] == 'incomplete')
    assert(result['history'].map { |row| row['commit'] } == %w[e d].map { |key| key * 40 })
    assert(result['history'].last['body'] == fixture.bodies['d' * 40] && result['baseline']['body_sha256'] == result['candidate']['body_sha256'])
    assert(result['gaps'] == ['authority_document_applicability_unproven'] && !result['retirement_authorized'])
  end

  test('authority history refuses unproven boundaries moves merges truncated files and overflow') do
    mutations = [
      ->(url, data) { data['files'].first['status'] = 'renamed' if url.include?('/commits/d'); data },
      ->(url, data) { data['parents'] *= 2 if url.include?('/commits/d'); data },
      ->(url, data) { data['files'] *= 100 if url.include?('/commits/d'); data },
      ->(url, data) { data['sha'] = 'f' * 40 if url.include?('/commits/d'); data }
    ]
    mutations.each do |mutation|
      fixture = AuthorityFixture.new; fixture.history = ['d' * 40, 'c' * 40]; fixture.bodies['d' * 40] = fixture.bodies['b' * 40]; fixture.mutate = mutation
      assert(authority_document(fixture)['acquisition_state'] != 'complete')
    end
    fixture = AuthorityFixture.new; fixture.history = []
    assert(authority_document(fixture)['gaps'].include?('authority_document_history_boundary_unproven'))
    fixture = AuthorityFixture.new; fixture.paths['b' * 40] = 'docs/topics/native-swift-export.md'
    assert(authority_document(fixture)['gaps'].include?('authority_document_path_changed'))
    fixture = AuthorityFixture.new
    fixture.history = (1..17).map { |i| format('%040x', i + 100) }
    fixture.history.each { |sha| fixture.bodies[sha] = fixture.bodies['b' * 40] }
    result = authority_document(fixture)
    assert(result['gaps'].include?('authority_document_history_limit') && result['history'].size <= 16)
    fixture = AuthorityFixture.new; fixture.bodies['b' * 40] = 'Changed endpoint omitted by history'
    assert(authority_document(fixture)['gaps'].include?('authority_document_history_endpoint_mismatch'))
    fixture = AuthorityFixture.new; fixture.bodies['c' * 40] = 'Wrong boundary'
    assert(authority_document(fixture)['gaps'].include?('authority_document_boundary_content_mismatch'))
    fixture = AuthorityFixture.new
    fixture.history = (1..9).map { |i| format('%040x', i + 100) } + ['c' * 40]
    (fixture.bodies.keys + fixture.history).each { |sha| fixture.bodies[sha] = 'x' * (256 * 1024) }
    assert(authority_document(fixture)['gaps'].include?('authority_document_total_body_limit'))
  end

  test('authority collection shares the provider request budget without alternate acquisition') do
    Dir.mktmpdir do |root|
      fixture = AuthorityFixture.new
      http = Maintenance::AssessmentHTTP.new(root, max_requests: 2, transport: ->(url) { JSON.generate(fixture.get(url)) })
      result = authority_document(http)
      assert(result['gaps'].include?('provider_request_budget') && http.requests == 2)
    end
  end

  test('authority ancestry avoids first-page patches within the original response cap') do
    Dir.mktmpdir do |root|
      fixture = AuthorityFixture.new
      transport = lambda do |url|
        query = URI.decode_www_form(URI(url).query.to_s).to_h
        if url.include?('/compare/') && query['page'] != '2'
          JSON.generate('patches' => 'x' * (512 * 1024 + 1))
        else
          JSON.generate(fixture.get(url))
        end
      end
      http = Maintenance::AssessmentHTTP.new(root, transport: transport)
      result = authority_document(http)
      assert(result['acquisition_state'] == 'complete' && result['state'] == 'complete')
      compares = http.receipts.select { |receipt| receipt['url'].include?('/compare/') }
      assert(compares.size == 2 && compares.all? { |receipt| URI.decode_www_form(URI(receipt['url']).query).to_h == { 'per_page' => '1', 'page' => '2' } })
      assert(http.failures.empty?)
    end
  end

  test('Swift export authority uses dated primary docs, supporting sample and issue identities without retirement') do
    http = Object.new
    fixture = AuthorityFixture.new
    body = fixture.bodies['a' * 40]
    http.define_singleton_method(:get) do |url, **options|
      if url.include?('/JetBrains/kotlin-web-site/')
        fixture.get(url, **options)
      elsif url.include?('youtrack.jetbrains.com')
        { 'idReadable' => url[/KT-\d+/], 'summary' => 'Issue', 'updated' => 1 }
      elsif url.include?('/compare/')
        { 'files' => [], 'status' => 'identical', 'base_commit' => { 'sha' => 'a' * 40 }, 'merge_base_commit' => { 'sha' => 'a' * 40 } }
      else
        [{ 'sha' => 'a' * 40 }]
      end
    end
    result = Maintenance::AssessmentAuthorities.collect(http, baseline_published: (NOW - 100).iso8601, candidate_published: NOW.iso8601)
    assert(result['state'] == 'complete' && !result['retirement_authorized'])
    assert(result['primary_document']['baseline']['body'] == body && result['issues'].map { |row| row['id'] } == %w[KT-64572 KT-80305])
    assert(result['supporting_sample']['role'].include?('not_primary'))
    primary = result.fetch('primary_document_summary')
    assert(primary['acquisition_state'] == 'complete' && primary['retained_history_snapshots'] == 0 && primary['limits']['history_records'] == 16)
    assert(primary['endpoints']['candidate']['path'] == fixture.paths['b' * 40] && !JSON.generate(primary).include?(body))
    http.define_singleton_method(:get) { |_url, **_options| [] }
    assert(Maintenance::AssessmentAuthorities.collect(http, baseline_published: nil, candidate_published: NOW.iso8601)['state'] == 'incomplete')
  end

  test('qualification provenance uses the final SDK evidence for each phase') do
    sdk = Maintenance::AssessmentAndroidSDKPlatform
    qualifier = Maintenance::AssessmentQualification
    input = { 'gaps' => [sdk::PUBLISHER_GAP, 'implicit_compiler_inputs_not_enumerated'], 'provenance_sha256' => 'f' * 64 }
    matched = { 'coverage' => { 'android_sdk_platform_publisher_matches' => 1 }, 'gaps' => [] }
    complete = qualifier.phase_provenance(input, matched)
    assert(complete == { 'gaps' => ['implicit_compiler_inputs_not_enumerated'], 'provenance_sha256' => 'f' * 64 })
    assert(qualifier.phase_provenance(input, matched.merge('gaps' => [sdk::TIMING_GAP]))['gaps'] ==
      [sdk::TIMING_GAP, 'implicit_compiler_inputs_not_enumerated'])
    assert(qualifier.phase_provenance(input, { 'gaps' => [] })['gaps'] ==
      [sdk::PUBLISHER_GAP, 'implicit_compiler_inputs_not_enumerated'])
    assert(qualifier.phase_provenance(input, matched.reject { |key| key == 'gaps' })['gaps'].include?(sdk::PUBLISHER_GAP))
  end

  test('hosted evidence bundle retains bound files and excludes native recorder scratch trees') do
    Dir.mktmpdir do |root|
      root = File.realpath(root)
      id = 'a' * 32
      store = File.join(root, '.maintenance/runs-release-assessment')
      step = File.join(store, id, 'steps/baseline-toolchain-mobile')
      work = File.join(store, id, 'work/baseline')
      output = File.join(root, 'report')
      FileUtils.mkdir_p([step, work, output])
      File.write(File.join(store, id + '.result.json'), '{}')
      capture = File.join(step, 'compiler-classpaths.json')
      evidence = File.join(step, 'evidence.json')
      File.write(capture, '{}')
      File.write(evidence, JSON.generate('compiler-classpaths' => { 'file' => File.basename(capture), 'sha256' => Maintenance.file_sha(capture) }))
      %w[android-resource-jar ios-klibs ios-simulator-stdlib swift-exporter-jar ios-native-compiler-jar ios-native-compiler-jdk new-recorder].each do |name|
        scratch = File.join(step, name)
        FileUtils.mkdir_p(scratch)
        File.write(File.join(scratch, 'raw.json'), 'recorder scratch')
      end
      File.write(File.join(work, 'disposable-cache'), 'not evidence')
      qualification = { 'run_id' => id, 'result_sha256' => Maintenance.file_sha(File.join(store, id + '.result.json')),
                        'evidence_refs' => [{ 'file' => evidence.delete_prefix(root + '/'), 'sha256' => Maintenance.file_sha(evidence) }] }
      bundle = Maintenance::AssessmentBundle.export(root, output, qualification)
      assert(bundle['state'] == 'complete' && bundle['files'].keys.map { |path| File.basename(path) }.sort ==
        %w[compiler-classpaths.json evidence.json result.json])
      assert(bundle['files'].all? { |path, sha| Maintenance.file_sha(File.join(output, path)) == sha })
      FileUtils.remove_entry(capture)
      FileUtils.mkdir_p(capture)
      refused = Maintenance::AssessmentBundle.export(root, output, qualification)
      assert(refused['state'] == 'incomplete' && refused['gaps'].include?('Bound qualification evidence drift'))
      FileUtils.remove_entry(capture)
      File.write(capture, '{}')
      File.write(File.join(store, id + '.result.json'), 'changed result')
      drift = Maintenance::AssessmentBundle.export(root, output, qualification)
      assert(drift['state'] == 'incomplete' && drift['gaps'].include?('Bound qualification evidence drift'))
      File.write(File.join(store, id + '.result.json'), '{}')
      FileUtils.remove_entry(File.join(step, 'android-resource-jar'))
      File.symlink(work, File.join(step, 'android-resource-jar'))
      assert(Maintenance::AssessmentBundle.export(root, output, qualification)['state'] == 'incomplete')
    end
  end

  test('full Git endpoint evidence covers more than 300 files and preserves spaced paths and binary identities') do
    Dir.mktmpdir('mobi-source-diff-contract-') do |repo|
      env = { 'PATH' => '/usr/bin:/bin', 'HOME' => repo, 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }
      git = lambda do |*args, input: ''|
        output, error, status = Open3.capture3(env, '/usr/bin/git', '-c', 'maintenance.auto=false', '-c', 'gc.auto=0', '-C', repo, *args, stdin_data: input, unsetenv_others: true)
        raise error unless status.success?
        output.strip
      end
      git.call('init', '--quiet')
      # Packed imports mirror production's fetched object stores and make this
      # endpoint-diff fixture independent of worktree indexing.
      stream = +''
      2.times do |generation|
        stream << "commit refs/heads/main\nmark :#{generation + 1}\ncommitter Fixture <fixture@example.invalid> #{generation + 1} +0000\ndata 7\nfixture\n"
        stream << "from :1\n" if generation == 1
        files = 301.times.to_h { |i| ["Sources/Api#{i}.kt", "class Api#{i}#{generation == 1 ? 'New' : ''}\n"] }
        files['Sources/Caller space.kt'] = generation.zero? ? "fun oldCall() {}\n" : "fun newCall() {}\n"
        files['docs/image.png'] = generation.zero? ? "\0old" : "\0new"
        files.each { |path, body| stream << "M 100644 inline #{JSON.generate(path)}\ndata #{body.bytesize}\n#{body}\n" }
        stream << "\n"
      end
      stream << "done\n"
      git.call('fast-import', '--quiet', input: stream)
      before = git.call('rev-parse', 'refs/heads/main~1')
      after = git.call('rev-parse', 'refs/heads/main')
      files = Maintenance::AssessmentGit.read_repository(repo, before, after, deadline: Process.clock_gettime(Process::CLOCK_MONOTONIC) + 120)
      assert(files.size == 303)
      assert(files.find { |f| f['filename'] == 'Sources/Caller space.kt' }['patch'].include?('+fun newCall()'))
      image = files.find { |f| f['filename'] == 'docs/image.png' }
      assert(image['binary'] && image['baseline_blob'] != image['candidate_blob'] && image['patch'].empty?)
    end
  end

  test('separate command stderr cannot contaminate machine-readable source output') do
    Dir.mktmpdir do |root|
      out = File.join(root, 'stdout'); err = File.join(root, 'stderr')
      status = Maintenance.run([RbConfig.ruby, '-e', 'STDOUT.write("payload"); STDERR.write("diagnostic")'],
        cwd: root, env: { 'PATH' => '/usr/bin:/bin' }, log: out, stderr_log: err, timeout: 10)
      assert(status.success? && File.read(out) == 'payload' && File.read(err) == 'diagnostic')
    end
  end

  test('owned assessment source index stays independent of an ignored ancestor checkout') do
    Dir.mktmpdir do |parent|
      parent = File.realpath(parent)
      env = { 'PATH' => '/usr/bin:/bin', 'HOME' => parent, 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }
      _out, _err, status = Open3.capture3(env, '/usr/bin/git', 'init', '--quiet', parent, unsetenv_others: true)
      assert(status.success?)
      File.write(File.join(parent, '.gitignore'), "copies/\n")
      File.write(File.join(parent, 'ancestor.kt'), 'parent source')
      _out, _err, status = Open3.capture3(env, '/usr/bin/git', '-C', parent, 'add', '--all', unsetenv_others: true)
      assert(status.success?)
      before = Maintenance::Source.new(parent).public_identity
      work = File.join(parent, 'copies', 'project'); control = File.join(parent, 'copies', 'control')
      FileUtils.mkdir_p(work); FileUtils.mkdir_p(control)
      File.write(File.join(work, '.gitignore'), ".quality/\n")
      File.write(File.join(work, 'candidate.kt'), 'candidate source')
      FileUtils.mkdir_p(File.join(work, '.quality')); File.write(File.join(work, '.quality', 'private-cache'), 'managed tool bytes')
      Maintenance::AssessmentCheck.prepare_index(work, %w[.gitignore candidate.kt], control)
      inputs = Maintenance::Source.new(work)
      assert(inputs.files.keys.sort == %w[.gitignore candidate.kt])
      assert(Maintenance::Source.new(parent).public_identity == before)
    end
  end

  def self.completion_report
    value = stages
    value['qualification'].merge!('baseline' => 'passed', 'candidate' => 'passed')
    value['security'].merge!('gaps' => [], 'blocking_findings' => [],
      'provenance' => %w[baseline candidate].to_h { |phase| [phase, { 'gaps' => [], 'provenance_sha256' => 'f' * 64 }] },
      'advisories' => %w[baseline candidate].to_h { |phase| [phase, { 'advisory_state' => 'complete', 'reasons' => [] }] },
      'finding_delta' => { 'state' => 'complete' })
    { 'run_id' => 'a' * 32, 'source_sha256' => 'b' * 64, 'policy_sha256' => 'c' * 64,
      'git' => { 'head' => 'd' * 40, 'index_sha256' => 'e' * 64 }, 'state' => 'complete',
      'operation_state' => 'assessment_packet_recorded', 'assessment_prerequisite_complete' => true, 'gaps' => [],
      'catalogs' => Maintenance::ReleaseAssessment::COMPONENTS.to_h { |name| [name, { 'state' => 'collected', 'gaps' => [] }] },
      'assessments' => [{ 'component' => 'metro', 'release' => { 'version' => '1.6.0' }, 'assessment_started' => true,
        'stages' => value, 'decision' => { 'recommendation' => 'defer', 'reason' => 'security_decision_required' } }] }
  end

  def self.completion(value)
    Maintenance::AssessmentCompletion.build(value, components: Maintenance::ReleaseAssessment::COMPONENTS)
  end

  test('SkParagraph proof binds the selected arm64 objects and refuses stale or ambiguous archive evidence') do
    helper = MobiSwiftExport::SkparagraphEvidence
    Dir.mktmpdir('mobi-skparagraph-') do |dir|
      klib = File.join(dir, '.m2.cache/org/jetbrains/skiko/skiko-iossimulatorarm64/1.0/skiko-iossimulatorarm64-1.0.klib')
      output = File.join(dir, 'libMobiNative.a')
      FileUtils.mkdir_p(File.dirname(klib))
      source = <<~'PYTHON'
        import hashlib, struct, sys, zipfile
        cpu = 0x0100000C
        name = b"libskparagraph.Proof.o\0"
        def member(subtype, payload):
            body = name + struct.pack("<III", 0xFEEDFACF, cpu, subtype) + payload
            return (f"#1/{len(name):<13}" + "0".ljust(12) + "0".ljust(6) * 2 + "0".ljust(8)
                    + str(len(body)).ljust(10) + "`\n").encode() + body + (b"\n" if len(body) % 2 else b"")
        object_file = member(0, b"point")
        arm = b"!<arch>\n" + object_file
        arme = b"!<arch>\n" + member(2, b"wrong")
        embedded = struct.pack(">12I", 0xCAFEBABE, 2, cpu, 2, 48, len(arme), 0,
                               cpu, 0, 48 + len(arme), len(arm), 0) + arme + arm
        with zipfile.ZipFile(sys.argv[1], "w") as archive:
            archive.writestr("default/targets/ios_simulator_arm64/included/libskparagraph.a", embedded)
        with open(sys.argv[2], "wb") as output:
            output.write(arm)
        print(hashlib.sha256(embedded).hexdigest(), len(embedded))
      PYTHON
      # Single-quoted fixture keeps the byte escapes for the Python interpreter.
      identity, status = Open3.capture2('/usr/bin/python3', '-c', source, klib, output)
      assert(status.success?)
      sha256, size = identity.split
      token = MobiSwiftExport::NativeStdlibEvidence.token
      row = [sha256, size, 'a' * 64, output].join("\t")
      before = "MOBI_NATIVE_STDLIB #{token} skparagraph-before #{row}\n"
      after = "MOBI_NATIVE_STDLIB #{token} skparagraph-after #{row}\n"
      observation = helper.confirm(before + after, token, klib, output)
      assert(observation && observation.fetch('members').map { |member| member['name'] } == ['libskparagraph.Proof.o'])
      assert(helper.confirm(before, token, klib, output).nil?)
      assert(helper.confirm(before + before + after, token, klib, output).nil?)
      assert(helper.confirm(before + after.sub('a' * 64, 'b' * 64), token, klib, output).nil?)

      receipt = { 'inputs' => [{ 'role' => 'library', 'path' => klib }], 'skparagraph_input' => klib,
                  'skparagraph_observation' => observation }
      assert(helper.recheck(receipt, output))
      original = File.binread(output)
      File.binwrite(output, original.sub('point', 'Point'))
      assert(!helper.recheck(receipt, output))
      File.binwrite(output, original + original.byteslice(8..-1))
      assert(!helper.recheck(receipt, output))
    end
  end

  test('completion reporting credits the historical TCA handoff and preserves candidate decisions') do
    report = completion_report
    report['assessments'][0]['stages']['security']['blocking_findings'] = [{ 'id' => 'GHSA-observed' }]
    before = JSON.generate(report); result = completion(report)
    assert(result['milestones'].map { |m| m['id'] } == %w[MNT-01 MNT-02 MNT-03 MNT-04])
    assert(result['schema'] == 2 && result['milestones'].all? { |m| m['state'] == 'complete' })
    assert(result['state'] == 'complete' && result['supporting_stages'].all? { |s| s['state'] == 'complete' })
    handoff = result['milestones'].last
    assert(handoff['blockers'].empty? && handoff.dig('workflow_evidence', 'scope') == 'historical_workflow_capability')
    assert(handoff.fetch('workflow_evidence').values_at('component', 'baseline', 'candidate', 'pull_request') ==
      ['tca', '1.26.2', '1.27.1', 'https://github.com/Mekate-Studio/Mobi/pull/255'])
    assert(result['source_binding']['source_sha256'] == report['source_sha256'])
    assert(result['candidates'][0]['blocking_finding_count'] == 1 && result['candidates'][0]['decision'] == report['assessments'][0]['decision'])
    assert(JSON.generate(report) == before && !result.key?('adoption_authorized') && !result.key?('percentage'))
  end

  test('completion reporting reconstructs legacy handoff evidence with its recorded schema') do
    report = completion_report
    report['completion'] = Maintenance::AssessmentCompletion.build(report,
      components: Maintenance::ReleaseAssessment::COMPONENTS, schema: 1)
    original = JSON.generate(report['completion'])
    legacy = report['completion'].fetch('milestones').last
    assert(legacy.values_at('state', 'blockers') ==
      ['incomplete', [{ 'path' => 'workflow', 'gaps' => ['live_exact_packet_apply_and_pr_unproven'] }]])
    assert(!legacy.key?('workflow_evidence'))
    assert(completion(report)['schema'] == 2 && JSON.generate(report['completion']) == original)
    reject('Unsupported completion index schema') do
      Maintenance::AssessmentCompletion.build(report, components: Maintenance::ReleaseAssessment::COMPONENTS, schema: 3)
    end
  end

  test('completion reporting keeps provenance unknowns and provider gaps despite complete query subsets') do
    report = completion_report; security = report['assessments'][0]['stages']['security']
    security.merge!('state' => 'incomplete', 'gaps' => %w[complete_selected_classpaths_unproven provider_network_failure publication_archive_size_hint_insufficient publication_compact_checksum_response_limit publication_total_byte_budget future_unknown_requirement])
    security.dig('provenance', 'candidate', 'gaps').concat(%w[swift_export_platform_klib_bytes_unproven swift_export_skparagraph_members_unproven])
    result = completion(report); provenance = result['milestones'][1]; providers = result['milestones'][2]
    assert(provenance['state'] == 'incomplete' && providers['state'] == 'incomplete')
    assert(provenance['blockers'][0]['gaps'] ==
      %w[complete_selected_classpaths_unproven swift_export_platform_klib_bytes_unproven swift_export_skparagraph_members_unproven])
    assert(provenance['blockers'][0]['unmapped_gaps'] == ['future_unknown_requirement'])
    assert(providers['blockers'][0]['gaps'] == %w[provider_network_failure publication_archive_size_hint_insufficient publication_compact_checksum_response_limit publication_total_byte_budget])
    assert(providers['blocked_by'] == ['MNT-02'])
    assert(result['candidates'][0]['advisory_phases'].values == %w[complete complete])
  end

  test('completion reporting refuses missing catalog candidate stage and phase evidence') do
    report = completion_report; report['catalogs'].delete('kotlin')
    assert(completion(report)['milestones'][0]['blockers'].any? { |b| b['path'] == 'catalogs.kotlin' })
    report = completion_report; report['assessments'].clear
    result = completion(report)
    assert(result['report_blockers'].include?('no_started_candidate') && result['supporting_stages'].empty?)
    assert(result['milestones'].take(3).all? { |m| m['state'] == 'incomplete' })
    report = completion_report; stages = report['assessments'][0]['stages']; stages.delete('qualification')
    assert(completion(report)['supporting_stages'].find { |s| s['stage'] == 'qualification' }['state'] == 'missing')
    %w[provenance advisories].each do |field|
      value = completion_report; value['assessments'][0]['stages']['security'][field].delete('candidate')
      assert(completion(value)['milestones'][field == 'provenance' ? 1 : 2]['state'] == 'incomplete')
    end
    report = completion_report; report['assessments'][0]['stages']['security']['provenance']['candidate'] = {}
    assert(completion(report)['milestones'][1]['state'] == 'incomplete')
    report = completion_report; report['assessments'][0]['stages']['security'].delete('finding_delta')
    assert(completion(report)['milestones'][2]['state'] == 'incomplete')
  end

  test('completion reporting preserves catalog gaps operation failure and original prerequisite state') do
    report = completion_report; report['catalogs']['kotlin']['gaps'] = ['unreadable_release_record']
    report['gaps'] = ['kotlin:unreadable_release_record']; report['operation_state'] = 'assessment_operation_failed'
    result = completion(report)
    assert(result['milestones'][0]['state'] == 'incomplete')
    assert(result['report_blockers'].include?('assessment_operation_failed') && result['report_blockers'].include?('kotlin:unreadable_release_record'))
    assert(report['assessment_prerequisite_complete'] && result['reported_assessment_prerequisite_complete'])
    report.delete('source_sha256')
    assert(completion(report)['report_blockers'].include?('source_binding_missing'))
  end

  test('completion reporting is sealed in checkpoint packets and rendered in bounded summaries') do
    Dir.mktmpdir do |output|
      runner = Maintenance::ReleaseAssessment.allocate; runner.instance_variable_set(:@output, output)
      http = Struct.new(:receipts, :requests, :failures, :charged_bytes).new([], 0, [], 0)
      report = completion_report
      runner.checkpoint(report, http)
      assert(report['completion'] == completion(report))
      assert(report['packet_sha256'] == Maintenance.digest(report.reject { |key, _| key == 'packet_sha256' }))
      text = File.read(File.join(output, 'summary.md'))
      assert(text.include?('MNT-04') && text.include?('https://github.com/Mekate-Studio/Mobi/pull/255') &&
        text.include?('Each candidate still requires its own apply and PR approvals') &&
        text.include?('../../../docs/maintenance/maintenance-completion.md'))
      sha = report['packet_sha256']
      report['completion']['milestones'][3]['workflow_evidence']['diff_sha256'] = '0' * 64
      assert(sha != Maintenance.digest(report.reject { |key, _| key == 'packet_sha256' }))
      report['state'] = 'running'; report['assessments'] = []; report['catalogs'] = {}
      runner.checkpoint(report, http)
      assert(report['completion']['state'] == 'incomplete' && report['completion']['report_blockers'].include?('no_started_candidate'))
    end
  end

  def self.target_alias_catalog(names, records: name_proofs, repository: 'JetBrains/kotlin', &resolve_commit)
    seed = kotlin_catalog(records, repository: repository)
    sha = ->(value) { value.size == 1 ? value * 40 : value }
    raw = 'a' * 40 + "\trefs/tags/v2.5.0-RC\n" + names.map do |name, object, peeled|
      sha.call(object) + "\trefs/tags/#{name}\n" + (peeled ? sha.call(peeled) + "\trefs/tags/#{name}^{}\n" : '')
    end.join
    http = Object.new; http.define_singleton_method(:tag_refs) { |_repo| raw }
    http.define_singleton_method(:get, &resolve_commit) if resolve_commit
    [Maintenance::AssessmentCatalog.channels(http, repository, '2.5.0-RC', seed), raw]
  end

  test('historical target aliases bind numeric namespace witnesses and annotation without promotion') do
    value, raw = target_alias_catalog([['build-1.2.0-dev-10', 'b'], ['build-1.2-M2-eap-20', 'c', 'b']])
    evidence = value.dig('tag_inventory', 'historical_source_aliases')
    assert(value['state'] == 'collected' && value['releases'].empty?)
    assert(value.dig('tag_inventory', 'historical_source_alias_tags') == 1 && evidence['classified_tags'] == 1)
    assert(evidence['inventory_sha256'] == Digest::SHA256.hexdigest(raw) && !evidence['canonical_identity_established'])
    assert(evidence['examples'].first['namespace'] == [1, 2] && evidence['examples'].first['tag']['object_sha'] == 'c' * 40)
    assert(evidence['examples'].first['tag']['peeled_sha'] == 'b' * 40 && evidence['examples'].first['target_sha'] == 'b' * 40)
    assert(evidence['witness_groups'].first['examples'].first['version_lead'] == '1.2.0-dev-10')
    assert(value.dig('tag_inventory', 'historical_versions') == 3 && value['gaps'].empty?)
  end

  test('historical target aliases support bounded numeric IDE-era prefixes with matching old witnesses') do
    names = %w[M13_/0.13.1391.Idea141.1-141.1532.4 M13/0.13.1391.Idea141.1-141.1532.4 idea13-0.13.1391]
    names.each do |name|
      value, = target_alias_catalog([['build-0.13.1391', 'b'], [name, 'b']])
      assert(value.dig('tag_inventory', 'historical_source_alias_tags') == 1)
    end
    %w[beta2_/1.0.0-beta-2378-IJ143-1-143.379.11 rc_/1.0.0-rc-1001-IJ141-1-141.2735.5 rc1.0.0-rc-1001-IJ143-2-143.1945 1.0.4_/1.0.4-dev-62-IJ143-1-relay build-1.0.6.1].each do |name|
      value, = target_alias_catalog([['v1.0.0', 'b'], [name, 'b']])
      assert(value.dig('tag_inventory', 'historical_source_alias_tags') == 1)
    end
  end

  test('historical target aliases refuse current newer conflicting unsupported and changed-target names') do
    %w[build-2.5-M2-eap-20 build-2.6-M2-eap-20 feature/1.2-M2-eap-20 arbitrary-codename 3.0.0_/1.2-M2-eap-20].each do |name|
      value, = target_alias_catalog([['build-1.2.0-dev-10', 'b'], [name, 'b']])
      assert(value.dig('tag_inventory', 'historical_source_alias_tags').zero? && value.dig('tag_inventory', 'diagnostic_gaps').include?('unrecognized_tag_catalog_entry'))
    end
    value, = target_alias_catalog([['build-1.2.0-dev-10', 'b'], ['build-1.2-M2-eap-20', 'c']])
    assert(value.dig('tag_inventory', 'historical_source_alias_tags').zero?)
    value, = target_alias_catalog([['build-1.2.0-dev-10', 'b'], ['v1.3.0', 'b'], ['build-1.2-M2-eap-20', 'b']])
    assert(value.dig('tag_inventory', 'historical_source_alias_tags').zero?)
    # Distinct annotations of the same target are allowed; equal annotations with
    # different peeled targets cannot be treated as equal source observations.
    value, = target_alias_catalog([['build-1.2.0-dev-10', 'b', 'c'], ['build-1.2-M2-eap-20', 'b', 'd']])
    assert(value.dig('tag_inventory', 'historical_source_alias_tags').zero?)
  end

  test('historical target aliases preserve unresolved publications and require bound sufficient naming evidence') do
    mismatch = kotlin_record('v1.2-rc1', '1.2-RC', 3)
    value, = target_alias_catalog([['v1.2.0', 'b'], ['v1.2-rc1', 'b']], records: name_proofs + [mismatch])
    assert(value.dig('tag_inventory', 'historical_source_alias_tags').zero? && value['gaps'].include?('unreadable_release_record'))
    value, = target_alias_catalog([['v1.2.0', 'b'], ['build-1.2-M2-eap-20', 'b']], records: name_proofs.take(1))
    assert(value.dig('tag_inventory', 'historical_source_alias_tags').zero?)
    value, = target_alias_catalog([['v1.2.0', 'b'], ['build-1.2-M2-eap-20', 'b']], repository: 'example/owner')
    assert(value.dig('tag_inventory', 'historical_source_alias_tags').zero?)
    model = kotlin_catalog(name_proofs)['name_interpretation']; model['baseline'] = '3.0.0'
    reject('binding_changed') { Maintenance::AssessmentReleaseNames.source_aliases([], model, 'JetBrains/kotlin', '2.5.0-RC', 'a' * 64) }
  end

  test('historical target aliases veto every alias at an unresolved publication witness target') do
    rows = name_proofs + [kotlin_record('build-1.6.0', 'Kotlin 3.0.0', 3)]
    [[['build-1.6.0', 'b'], ['build-1.6-M2-eap-20', 'b']],
     [['build-1.6.0', 'b'], ['v1.6.0', 'b'], ['build-1.6-M2-eap-20', 'b']]].each do |names|
      value, = target_alias_catalog(names, records: rows)
      assert(value.dig('tag_inventory', 'historical_source_alias_tags').zero?)
      assert(value['gaps'].include?('unreadable_release_record'))
    end
  end

  test('historical publication target accounts for a short prerelease without promoting its source') do
    record = kotlin_record('v1.2-rc1', '1.2-RC', 3).merge('prerelease' => true)
    refs = [['v1.2-rc1', 'c', 'b'], ['build-1.2.0-rc-39', 'b'], ['rc1.2.0', 'b']]
    value, raw = target_alias_catalog(refs, records: name_proofs + [record])
    inventory = value.fetch('tag_inventory')
    summary = inventory.fetch('historical_publications')
    result = summary.fetch('examples').first
    assert(summary['state'] == 'accounted' && summary['classified_records'] == 1 && summary['unreadable_records_remaining'].zero?)
    assert(result['publication_sha256'] == Maintenance.digest(record) && result['publication_id'] == 3)
    assert(result['advertised_ref']['object_sha'] == 'c' * 40 && result['target_sha'] == 'b' * 40)
    assert(result.dig('numbered_witness', 'name') == 'build-1.2.0-rc-39' && !result.key?('version'))
    assert(summary['inventory_sha256'] == Digest::SHA256.hexdigest(raw) && value['releases'].empty?)
    assert(!value['gaps'].include?('unreadable_release_record') && inventory['historical_versions'] == 3)
    assert(inventory['unrecognized_tags'] == 1 && inventory['historical_source_alias_tags'].zero?)
  end

  test('historical publication targets retain unresolved records alongside corroborated records') do
    short = kotlin_record('v1.2-rc1', '1.2-RC', 3).merge('prerelease' => true)
    unsupported = kotlin_record('some-other-label', 'Unsupported', 4).merge('prerelease' => true)
    refs = [['v1.2-rc1', 'b'], ['build-1.2.0-rc-39', 'b'], ['some-other-label', 'c']]
    value, = target_alias_catalog(refs, records: name_proofs + [short, unsupported])
    summary = value.dig('tag_inventory', 'historical_publications')
    assert(summary['state'] == 'incomplete' && summary['classified_records'] == 1 && summary['unreadable_records_remaining'] == 1)
    assert(value['gaps'].include?('unreadable_release_record') && value.dig('tag_inventory', 'unrecognized_tags') == 1)
  end

  test('historical publication target refuses invalid labels, missing evidence and conflicting witnesses') do
    record = kotlin_record('v1.2-rc1', '1.2-RC', 3).merge('prerelease' => true)
    refs = [['v1.2-rc1', 'b'], ['build-1.2.0-rc-39', 'b']]
    cases = [
      [[refs.last], [record]],
      [[refs.first, ['build-1.2.0-rc-39', 'd']], [record]],
      [[refs.first, ['build-1.2.0-beta-39', 'b']], [record]],
      [refs + [['v1.3.0', 'b']], [record]],
      [refs + [['dot-label', 'b']], [record, kotlin_record('dot-label', 'Unknown', 4)]],
      [refs, [record, record]],
      [refs, [record.merge('name' => '1.2-RC2')]],
      [refs, [record.merge('name' => '1.2-Beta')]],
      [refs, [record.merge('html_url' => 'https://example.invalid/release')]],
      [refs, [record.merge('published_at' => (NOW + 1).iso8601)]],
      [refs, [record.merge('prerelease' => false)]],
      [[['v2.5-rc1', 'b'], ['build-2.5.0-rc-39', 'b']], [kotlin_record('v2.5-rc1', '2.5-RC', 3).merge('prerelease' => true)]]
    ]
    cases.each do |tags, records|
      value, = target_alias_catalog(tags, records: name_proofs + records)
      assert(value.dig('tag_inventory', 'historical_publications', 'classified_records').zero?)
      assert(value['gaps'].include?('unreadable_release_record'))
    end
    baseline = kotlin_record('v2.5.0-RC', 'Kotlin 2.5.0-RC', 99)
    transport = Object.new
    rows = name_proofs + [record, baseline] + 96.times.map { |i| kotlin_record("v1.0.#{i + 2}", "1.0.#{i + 2}", i + 100) }
    transport.define_singleton_method(:get) { |_url| rows }
    transport.define_singleton_method(:tag_refs) { |_repo| refs.map { |tag, object| object * 40 + "\trefs/tags/#{tag}\n" }.join }
    seed = Maintenance::AssessmentCatalog.collect(transport, 'JetBrains/kotlin', '2.5.0-RC', now: NOW, pages: 1)
    value = Maintenance::AssessmentCatalog.channels(transport, 'JetBrains/kotlin', '2.5.0-RC', seed)
    assert(value['gaps'].include?('release_catalog_page_limit') && value['gaps'].include?('unreadable_release_record'))
    assert(!value.fetch('tag_inventory').key?('historical_publications'))
  end

  test('exact early prerelease records require both annotated and lightweight refs to resolve') do
    bootstrap = kotlin_record('M11.1-bootstrap', 'Kotlin M11.1', 1099297).merge('prerelease' => true, 'published_at' => '2015-03-27T18:16:15Z')
    dot = kotlin_record('dot-operator', 'Dot Operator', 250943).merge('prerelease' => true, 'published_at' => '2014-04-01T13:14:22Z')
    bootstrap_target = 'c9e43fdf971416519ece1c530a99aa97bc861b91'
    dot_target = '322d884b6295d14fea28aa1dfd23b5a77e80a731'
    tags = [['M11.1-bootstrap', '52de883fed405464d55d12dbd84c49512ba09783', bootstrap_target], ['dot-operator', dot_target]]
    expected_calls = {
      'https://api.github.com/repos/JetBrains/kotlin/commits/refs%2Ftags%2FM11.1-bootstrap' => bootstrap_target,
      'https://api.github.com/repos/JetBrains/kotlin/commits/refs%2Ftags%2Fdot-operator' => dot_target
    }
    calls = []
    value, = target_alias_catalog(tags, records: [bootstrap, dot]) do |url|
      calls << url
      { 'sha' => expected_calls.fetch(url) }
    end
    inventory = value.fetch('tag_inventory')
    summary = inventory.fetch('historical_publications')
    assert(summary['state'] == 'accounted' && summary['classified_records'] == 2 && summary['unreadable_records_remaining'].zero?)
    assert(calls.sort == expected_calls.keys.sort && value['releases'].empty? && value['gaps'].empty?)
    assert(inventory['historical_versions'] == 3 && inventory['publication_source_alias_tags'].zero?)
    summary.fetch('examples').zip([bootstrap, dot], [bootstrap_target, dot_target]).each do |proof, record, target|
      assert(proof['publication_id'] == record['id'] && proof['publication_sha256'] == Maintenance.digest(record))
      assert(proof['resolved_commit_sha'] == target && proof['target_sha'] == target && !proof.key?('version'))
    end
  end

  test('exact early prerelease records refuse changed or conflicting evidence before commit lookup') do
    tag = ['dot-operator', '322d884b6295d14fea28aa1dfd23b5a77e80a731']
    record = kotlin_record(tag.first, 'Dot Operator', 250943).merge('prerelease' => true, 'published_at' => '2014-04-01T13:14:22Z')
    other = kotlin_record('different-publication', 'Other publication', 50).merge('prerelease' => true)
    cases = [
      [[], [record]], [[['dot-operator', 'c']], [record]], [[tag + ['c']], [record]], [[tag], [record, record]],
      [[tag], [record.merge('id' => 999)]], [[tag], [record.merge('published_at' => '2014-04-02T13:14:22Z')]],
      [[tag], [record.merge('prerelease' => false)]], [[tag], [record, other.merge('id' => record['id'])]],
      [[tag, [other['tag_name'], tag.last]], [record, other]], [[tag, ['v1.0.0', tag.last]], [record]]
    ]
    cases.each do |refs, records|
      value, = target_alias_catalog(refs, records: records) { |url| raise "unexpected commit request #{url}" }
      assert(value.dig('tag_inventory', 'historical_publications', 'classified_records').zero?)
      assert(value['gaps'].include?('unreadable_release_record'))
    end
  end

  test('exact early prerelease records stay unreadable on failed or divergent commit lookup') do
    record = kotlin_record('dot-operator', 'Dot Operator', 250943).merge('prerelease' => true, 'published_at' => '2014-04-01T13:14:22Z')
    tags = [['dot-operator', '322d884b6295d14fea28aa1dfd23b5a77e80a731']]
    [
      ->(_url) { raise Maintenance::Failure, 'provider_http_404' },
      ->(_url) { { 'sha' => 'b' * 40 } },
      ->(_url) { {} }
    ].each do |resolve|
      value, = target_alias_catalog(tags, records: [record], &resolve)
      assert(value.dig('tag_inventory', 'historical_publications', 'classified_records').zero?)
      assert(value.dig('tag_inventory', 'historical_publications', 'unreadable_records_remaining') == 1)
      assert(value['gaps'].include?('unreadable_release_record') && value['releases'].empty?)
    end
  end

  test('historical target aliases retain complete accounting and bounded evidence for dense groups') do
    names = [['build-1.2.0-dev-10', 'b']] + 2000.times.map { |i| ["build-1.2-M2-eap-#{i}", 'b'] }
    value, raw = target_alias_catalog(names); inventory = value['tag_inventory']; evidence = inventory['historical_source_aliases']
    assert(evidence['classified_tags'] == 2000 && evidence['examples'].size <= 4 && evidence['witness_groups'].size <= 4)
    assert(evidence['classified_tags_sha256'].match?(/\A[0-9a-f]{64}\z/) && evidence['witness_groups_sha256'].match?(/\A[0-9a-f]{64}\z/))
    assert(inventory['historical_versions'] + inventory['newer_versions'] + inventory['unrecognized_tags'] + inventory['blocked_build_group']['count'] == inventory['tag_count'])
    assert(inventory['tag_count'] == 2002 && JSON.generate(value).bytesize < 20 * 1024 && evidence['inventory_sha256'] == Digest::SHA256.hexdigest(raw))
  end

  test('Swift mobile packet requires both platforms and the exact phase lock and checkout') do
    Dir.mktmpdir do |directory|
      lock = Maintenance::AssessmentSwiftResolver::LOCK
      before = Digest::SHA256.hexdigest('original lock')
      after = Digest::SHA256.hexdigest('generated lock')
      source = Struct.new(:files).new({ lock => { 'sha256' => before } })
      patch = [{ 'path' => lock, 'content' => 'generated lock', 'before_sha256' => before, 'after_sha256' => after }]
      Maintenance::RunStore.atomic(File.join(directory, 'candidate-patch.json'), patch)
      selected = { 'identity' => 'swift-clocks', 'baseline' => '1.1.1', 'version' => '1.1.999999', 'revision' => 'b' * 40 }
      binding = { 'component' => 'clocks', 'selection' => selected, 'patch_sha256' => Maintenance.digest(patch) }
      row = { 'component' => 'clocks', 'baseline' => '1.1.1', 'release' => { 'version' => '1.1.999999' },
        'patch_sha256' => binding.fetch('patch_sha256'), 'stages' => {
          'upstream' => { 'baseline_commit' => 'a' * 40, 'candidate_commit' => 'b' * 40 } } }
      commands = %w[android-test android-build-debug swift-lock-resolution ios-test ios-build-debug].map do |name|
        { 'check' => name, 'exit' => 0, 'classification' => 'passed' }
      end
      path = File.join(directory, 'swift-locked-input.json')
      receipt = { 'phase' => 'candidate', 'identity' => 'swift-clocks', 'version' => '1.1.999999',
        'checkout_revision' => 'b' * 40, 'lock_sha256' => after, 'checks' => %w[swift-lock-resolution ios-test ios-build-debug] }
      evidence = { 'phase' => 'candidate', 'commands' => commands }
      verify = lambda do
        Maintenance::RunStore.atomic(path, receipt)
        evidence['swift-locked-input'] = { 'file' => File.basename(path), 'sha256' => Maintenance.file_sha(path) }
        Maintenance::AssessmentPacket.verify_swift_mobile_check!(binding, row, source, directory, evidence, directory)
      end
      verify.call
      receipt['checkout_revision'] = 'a' * 40
      reject('paired check receipt changed', &verify)
      receipt['checkout_revision'] = 'b' * 40
      commands.shift
      reject('paired check receipt changed', &verify)
    end
  end

  test('controlled Clocks security refuses expired captures and altered or stale response bytes') do
    Dir.mktmpdir do |temporary|
      directory = File.realpath(temporary)
      security = Maintenance::AssessmentSwiftSecurity
      captured = Time.utc(2026, 12, 26, 12)
      now = captured + 60
      policy = { 'advisory_max_age_hours' => 24, 'release_evidence_max_age_hours' => 24 }
      rotation = Struct.new(:reference).new({ 'sha256' => 'a' * 64 })
      responses = ['b' * 40, 'c' * 40].flat_map do |revision|
        [
          { 'url' => security::SOURCE_API + revision, 'body' => JSON.generate('sha' => revision) },
          { 'url' => security::ADVISORY_API + 'querybatch', 'request' => { 'queries' => [{ 'commit' => revision }] }, 'body' => '{"results":[{}]}' }
        ].map { |route| route.merge('captured_at' => captured.iso8601) }
      end
      fixture = File.join(directory, 'fixture.json')
      Maintenance::RunStore.atomic(fixture, { 'schema' => 1, 'responses' => responses })
      input = security.capture(fixture, directory, rotation: rotation, policy: policy, now: now)
      reject('capture is stale') do
        security.new(directory, input.reference, rotation: rotation, policy: policy, now: now + 86_400)
      end

      evidence = File.join(directory, 'evidence')
      Dir.mkdir(evidence)
      responses.first(2).each do |route|
        body = route.fetch('body')
        sha = Digest::SHA256.hexdigest(body)
        path = File.join(evidence, sha + '.body')
        receipt = { 'url' => route.fetch('url'), 'request_sha256' => Maintenance.digest(route['request']), 'sha256' => sha,
          'bytes' => body.bytesize, 'retrieved_at' => captured.iso8601, 'transport' => 'controlled_fixture', 'transport_sha256' => input.transport_sha256 }
        File.binwrite(path, body)
        input.verify_receipt!(receipt)
        reject('response is stale') { input.verify_receipt!(receipt.merge('retrieved_at' => (now - 90_000).iso8601)) }
        File.binwrite(path, body + ' ')
        reject('evidence missing, symlinked or changed') { input.verify_receipt!(receipt) }
      end
    end
  end

  test('full Swift lock qualification binds the unchanged pins to Xcode and security evidence') do
    Dir.mktmpdir do |directory|
      resolver = Maintenance::AssessmentSwiftResolver
      pins = [['swift-clocks', '1.1.999999', 'b' * 40], ['swift-collections', '1.4.1', 'c' * 40]].map do |identity, version, revision|
        { 'identity' => identity, 'kind' => 'remoteSourceControl', 'location' => "https://github.com/owner/#{identity}",
          'state' => { 'version' => version, 'revision' => revision } }
      end
      bytes = JSON.generate('pins' => pins)
      before = Digest::SHA256.hexdigest('original lock')
      after = Digest::SHA256.hexdigest(bytes)
      source = Struct.new(:files).new({ resolver::LOCK => { 'sha256' => before } })
      patch = [{ 'path' => resolver::LOCK, 'content' => bytes, 'before_sha256' => before, 'after_sha256' => after }]
      Maintenance::RunStore.atomic(File.join(directory, 'candidate-patch.json'), patch)
      selected = { 'identity' => 'swift-clocks', 'baseline' => '1.1.1', 'version' => '1.1.999999', 'revision' => 'b' * 40 }
      binding = { 'component' => 'clocks', 'selection' => selected, 'patch_sha256' => Maintenance.digest(patch) }
      lock_pins = resolver.locked_source_pins(bytes)
      security = { 'pins' => lock_pins.dup }
      row = { 'component' => 'clocks', 'baseline' => '1.1.1', 'release' => { 'version' => '1.1.999999' },
        'patch_sha256' => binding.fetch('patch_sha256'), 'stages' => { 'upstream' => { 'baseline_commit' => 'a' * 40, 'candidate_commit' => 'b' * 40 },
          'security' => { 'fixture_advisories' => { 'candidate' => security } } } }
      commands = %w[android-test android-build-debug swift-lock-resolution ios-test ios-build-debug].map do |name|
        { 'check' => name, 'exit' => 0, 'classification' => 'passed' }
      end
      step = File.join(directory, 'candidate-toolchain-mobile')
      Dir.mkdir(step)
      path = File.join(step, 'swift-locked-input.json')
      receipt = { 'phase' => 'candidate', 'identity' => 'swift-clocks', 'version' => '1.1.999999', 'checkout_revision' => 'b' * 40,
        'lock_sha256' => after, 'checks' => %w[swift-lock-resolution ios-test ios-build-debug], 'pins' => lock_pins.dup }
      verify = lambda do
        Maintenance::RunStore.atomic(path, receipt)
        evidence = { 'phase' => 'candidate', 'commands' => commands,
          'swift-locked-input' => { 'file' => File.basename(path), 'sha256' => Maintenance.file_sha(path) } }
        Maintenance::AssessmentPacket.verify_swift_mobile_check!(binding, row, source, directory, evidence, step, full_lock: true)
      end
      verify.call
      receipt['pins'].delete('swift-collections')
      reject('coverage differ') { verify.call }
      receipt['pins'] = lock_pins
      security['pins'].delete('swift-collections')
      reject('coverage differ') { verify.call }
    end
  end

  test('controlled Swift provider failure retries the same route once across process state') do
    Dir.mktmpdir do |temporary|
      directory = File.realpath(temporary)
      security = Maintenance::AssessmentSwiftSecurity
      now = Time.now.utc
      policy = { 'advisory_max_age_hours' => 24, 'release_evidence_max_age_hours' => 24 }
      rotation = Struct.new(:reference).new({ 'sha256' => 'a' * 64 })
      sources, queries = ['b' * 40, 'c' * 40].map do |revision|
        [
          { 'url' => security::SOURCE_API + revision, 'body' => JSON.generate('sha' => revision) },
          { 'url' => security::ADVISORY_API + 'querybatch', 'request' => { 'queries' => [{ 'commit' => revision }] }, 'body' => '{"results":[{}]}' }
        ]
      end.transpose
      input = File.join(directory, 'fixture.json')
      failure = queries.last.slice('url', 'request').merge('status' => 503)
      routes = (sources + queries).map { |route| route.merge('captured_at' => now.iso8601) }
      Maintenance::RunStore.atomic(input, { 'schema' => 2, 'responses' => routes, 'fail_once' => failure })
      evidence = File.join(directory, 'evidence')
      Dir.mkdir(evidence)
      provider = security.capture(input, directory, rotation: rotation, policy: policy, now: now)
      http = nil
      transport = ->(url, request = nil) { provider.response(url, request, failures: http.failures) }
      args = { transport: transport, fixture_sha256: provider.transport_sha256, max_requests: 384,
        checkpoint: File.join(evidence, 'provider-budget.json'), checkpoint_binding: { 'run_id' => 'same-run' } }
      http = Maintenance::AssessmentHTTP.new(evidence, **args)
      first = http.get(sources.first.fetch('url'))
      url, request = failure.values_at('url', 'request')
      reject('provider_http_503') { http.packet(url, request) }
      deadline = http.deadline_at.iso8601(6)
      assert(http.requests == 2 && http.receipts.size == 1 && http.failures.size == 1)

      provider = security.new(directory, provider.reference, rotation: rotation, policy: policy)
      http = Maintenance::AssessmentHTTP.new(evidence, **args, resume: true)
      assert(http.get(sources.first.fetch('url')) == first && http.requests == 2)
      assert(JSON.parse(http.packet(url, request).fetch('body')) == { 'results' => [{}] })
      assert(http.requests == 3 && http.receipts.size == 2 && http.failures.size == 1 && http.deadline_at.iso8601(6) == deadline)
      http.packet(url, request)
      assert(http.requests == 3)
    end
  end

  test('paired Swift providers use observed checkout commits and share the unchanged source receipt') do
    provider = Maintenance::AssessmentSwiftProvider
    shared = { 'repository' => 'https://github.com/example/shared', 'version' => '1.0.0', 'revision' => 'a' * 40 }
    before = { 'repository' => 'https://github.com/example/clocks', 'version' => '1.1.1', 'revision' => 'b' * 40 }
    after = before.merge('version' => '1.1.999999', 'revision' => 'c' * 40)
    make_selection = lambda do |phase, clocks|
      expected = { 'sha256' => Digest::SHA256.hexdigest(phase), 'pins' => { 'swift-clocks' => clocks, 'shared' => shared } }
      inspected = expected.fetch('pins').transform_values { |pin| pin.merge('tree' => 'd' * 40, 'manifest_sha256' => 'e' * 64) }
      observations = provider::CHECKS.to_h { |check| [check, { 'lock_sha256' => expected['sha256'], 'pins' => inspected.dup, 'gaps' => [] }] }
      witness = { 'schema' => 1, 'phase' => phase, 'lock_sha256' => expected['sha256'], 'observations' => observations }
      [expected, witness]
    end
    locks = { 'baseline' => before, 'candidate' => after }.to_h { |phase, pin| [phase, make_selection.call(phase, pin)] }
    selections = locks.to_h { |phase, (expected, witness)| [phase, provider.selection(phase, witness, expected)] }
    urls = []
    http = Struct.new(:urls) do
      def packet(url, _request)
        urls << url
        body = JSON.generate('sha' => File.basename(url), 'tree' => { 'sha' => 'd' * 40 })
        { 'body' => body, 'response_sha256' => Digest::SHA256.hexdigest(body) }
      end
    end.new(urls)
    proof = provider.collect_sources(http, selections)
    assert(proof.values.all? { |phase| phase['state'] == 'complete' } && urls.size == 3 && urls.uniq.size == 3)
    assert(proof.dig('baseline', 'pins', 'shared') == proof.dig('candidate', 'pins', 'shared'))

    expected, witness = locks.fetch('candidate')
    witness.dig('observations', 'ios-build-debug', 'pins').delete('shared')
    missing = provider.selection('candidate', witness, expected)
    assert(missing['state'] == 'incomplete' && missing.fetch('rejected_pins').keys == ['shared'])
    assert(provider.query_inputs(missing.fetch('pins')).fetch('queries') == [{ 'commit' => after.fetch('revision') }])
  end

  test('paired Swift source capacity counts only distinct uncollected commits') do
    provider = Maintenance::AssessmentSwiftProvider
    http_type = Maintenance::AssessmentHTTP
    shared = { 'repository' => 'https://github.com/example/shared', 'revision' => 'a' * 40, 'tree' => 'b' * 40 }
    changed = shared.merge('revision' => 'c' * 40)
    phases = { 'baseline' => { 'pins' => { 'shared' => shared }, 'gaps' => [] },
      'candidate' => { 'pins' => { 'shared' => shared, 'changed' => changed }, 'gaps' => [] } }
    one_body = provider::SOURCE_MAX_BYTES
    transport = ->(url, *) { JSON.generate('sha' => File.basename(url), 'tree' => { 'sha' => shared['tree'] }) }
    Dir.mktmpdir do |directory|
      limited = http_type.new(directory, transport: transport, max_requests: 1)
      reject('provider_request_budget') { provider.reserve_sources(limited, phases) }
      assert(limited.requests.zero?)
      bounded = http_type.new(directory, transport: transport, max_total_bytes: one_body)
      reject('provider_total_byte_budget') { provider.reserve_sources(bounded, phases) }
      assert(bounded.requests.zero?)

      initial = { transport: transport, max_requests: 2, checkpoint: File.join(directory, 'budget.json'),
        checkpoint_binding: { 'run_id' => 'paired-swift-source' } }
      http = http_type.new(directory, **initial)
      assert(provider.reserve_sources(http, phases) == { 'state' => 'reserved', 'selected_urls' => 2, 'requests' => 2, 'bytes' => 2 * one_body })
      http.packet(provider.source_url(shared), nil, max_bytes: one_body)
      resumed = http_type.new(directory, **initial, resume: true)
      assert(resumed.deadline_at.iso8601(6) == http.deadline_at.iso8601(6))
      assert(provider.reserve_sources(resumed, phases) == { 'state' => 'reserved', 'selected_urls' => 2, 'requests' => 1, 'bytes' => one_body })
      proof = provider.collect_sources(resumed, phases, max_bytes: one_body)
      assert(proof.values.all? { |phase| phase['state'] == 'complete' } && resumed.requests == 2)
    end
  end

  def self.run
    failed = []
    @tests.each do |name, block|
      block.call
      puts 'PASS ' + name
    rescue StandardError => error
      failed << name; warn 'FAIL ' + name + ': ' + error.full_message
    end
    puts "#{@tests.size} release-assessment contracts, #{failed.size} failures"
    exit(failed.empty? ? 0 : 1)
  end
end
ReleaseAssessmentTest.run if $PROGRAM_NAME == __FILE__
