# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require_relative 'lib/assessment_followups'
require_relative 'lib/assessment_exclusion_checks'
require_relative 'lib/assessment_selected_archive_replay'
require_relative 'lib/assessment_swift_evidence'
require_relative 'lib/release_assessment'
require_relative 'assessment_check'

class AssessmentFollowupsTest < Minitest::Test
  include Maintenance

  def test_reservation_counts_the_complete_mandatory_group
    Dir.mktmpdir do |dir|
      client = AssessmentHTTP.new(dir, max_requests: 384, max_total_bytes: 256 * 1024 * 1024, seconds: 60)
      targets = [{ 'requests' => 8, 'identity' => { 'bytes' => 59_197_151 } },
        { 'requests' => 1, 'identity' => { 'bytes' => 11_527_102 } }]
      assert_equal({ 'state' => 'reserved', 'requests' => 9, 'bytes' => 70_724_253 },
        AssessmentFollowups.reserve_publishers(client, targets))
      assert_equal 0, client.requests
      assert_equal 0, client.charged_bytes
    end
  end

  def test_resume_reuses_prefix_and_verification_checks_it
    Dir.mktmpdir do |dir|
      path = File.join(File.realpath(dir), 'followups.json')
      jobs = %w[capacity scope decision]
      binding = { 'candidate' => 'retained' }
      queue = AssessmentFollowups::Queue.new(path, binding, jobs)
      assert_raises(RuntimeError) { queue.run { |name| name == 'scope' ? raise('interrupted') : 'reserved' } }
      queue = AssessmentFollowups::Queue.new(path, binding, jobs)
      assert_equal ['capacity'], queue.reused
      seen = []
      assert_equal({ 'capacity' => 'reserved', 'scope' => 'checked', 'decision' => 'checked' },
        queue.run { |name| seen << name; 'checked' })
      assert_equal %w[scope decision], seen
      assert_raises(Failure) { queue.run(verify: true) { 'changed' } }
      assert_raises(Failure) { AssessmentFollowups::Queue.new(path, { 'candidate' => 'other' }, jobs) }
    end
  end

  def test_runtime_replay_needs_fresh_whole_publisher_bytes
    Dir.mktmpdir do |directory|
      now = Time.utc(2026, 12, 30)
      body = 'runtime jar fixture'
      url = 'https://repo.maven.apache.org/maven2/example/runtime/1/runtime-1-all.jar'
      identity = { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }
      target = { 'url' => url, 'identity' => identity, 'classifier' => 'all' }
      receipt = identity.merge('url' => url, 'transport' => 'https', 'transport_sha256' => Maintenance.file_sha('/usr/bin/curl'),
        'request_sha256' => Maintenance.digest(nil), 'request_accept' => '*/*', 'retrieved_at' => now.iso8601)
      file = File.join(directory, identity.fetch('sha256') + '.body')
      source = { 'directory' => directory, 'seal' => 'fixture', 'receipts' => { url => [receipt] } }
      publication = lambda do |at|
        AssessmentSelectedClasspathReplay.publication(target, source, now: at, max_age: 60)
      end

      assert_nil publication.call(now)
      File.binwrite(file, body)
      assert_equal Maintenance.digest(receipt), publication.call(now).fetch('publisher_receipt_sha256')
      assert_nil publication.call(now + 61)
      File.binwrite(file, body.reverse)
      assert_nil publication.call(now)
    end
  end

  def test_embedded_refresh_reuses_a_missing_route_and_pauses_on_transport_failure
    Dir.mktmpdir do |directory|
      missing = 'https://repo.maven.apache.org/maven2/example/runtime/1/runtime-1-nodeps.jar'
      interrupted = 'https://repo.maven.apache.org/maven2/example/runtime/1/runtime-1.jar'
      state = File.join(directory, 'budget.json')
      limits = { max_requests: 4, max_total_bytes: 4096, seconds: 60, checkpoint: state, checkpoint_binding: { 'scope' => 'embedded' } }
      read = lambda do |url|
        raise Failure, (url == missing ? 'provider_http_404' : 'provider_network_failure')
      end
      http = AssessmentHTTP.new(directory, **limits, transport: read)
      publisher = AssessmentSelectedEmbeddedReplay::LiveHTTP.new(http)
      assert_equal 'provider_http_404', assert_raises(Failure) { publisher.get(missing, max_bytes: 100) }.message
      assert_raises(AssessmentSwiftProvider::ProviderInterrupted) { publisher.get(interrupted, max_bytes: 100) }
      assert_equal 2, http.requests
      resumed = AssessmentHTTP.new(directory, **limits, resume: true, transport: ->(*) { 'publisher bytes' })
      publisher = AssessmentSelectedEmbeddedReplay::LiveHTTP.new(resumed)

      assert_equal 'provider_http_404', assert_raises(Failure) { publisher.get(missing, max_bytes: 100) }.message
      assert_equal 2, resumed.requests
      assert_equal 'publisher bytes', publisher.get(interrupted, json: false, max_bytes: 100)
      assert_equal 3, resumed.requests
      assert_equal http.deadline_at.iso8601(6), resumed.deadline_at.iso8601(6)
    end
  end

  def test_owner_advisories_refresh_only_new_and_stale_answers_across_resume
    Dir.mktmpdir do |directory|
      now = Time.now.utc
      api = AdvisoryReview::API
      batch_url = api + 'querybatch'
      fresh, stale, missing = %w[a b c].map { |char| { 'commit' => char * 40 } }
      report = lambda do |id|
        { 'id' => id, 'affected' => [{ 'package' => {} }], 'modified' => now.iso8601,
          'database_specific' => { 'severity' => 'HIGH' } }
      end
      hit = ->(id) { { 'vulns' => [{ 'id' => id }] } }
      stored = lambda do |url, request, document, date|
        body = JSON.generate(document)
        { 'url' => url, 'request' => request, 'status' => 200, 'retrieved_at' => date.iso8601,
          'body' => body, 'response_sha256' => Digest::SHA256.hexdigest(body) }
      end
      retained = [{
        'batches' => [stored.call(batch_url, { 'queries' => [fresh] }, { 'results' => [hit.call('FRESH')] }, now),
          stored.call(batch_url, { 'queries' => [stale] }, { 'results' => [hit.call('STALE')] }, now - 61)],
        'records' => [stored.call(api + 'vulns/FRESH', nil, report.call('FRESH'), now),
          stored.call(api + 'vulns/STALE', nil, report.call('STALE'), now - 61)]
      }]
      phase = ->(queries) { { 'queries' => queries, 'origins' => {}, 'verified_owner_query_count' => queries.size } }
      plan = { 'baseline' => phase.call([fresh, stale]), 'candidate' => phase.call([stale, missing]) }
      ledger = File.join(directory, 'budget.json')
      limits = { max_requests: 384, max_total_bytes: 256 * 1024 * 1024, seconds: 60,
        checkpoint: ledger, checkpoint_binding: { 'scope' => 'advisory fixture' } }
      calls = []
      fail_once = true
      transport = lambda do |url, request = nil|
        calls << [url, request]
        if url == batch_url
          JSON.generate('results' => [hit.call('STALE'), hit.call('NEW')])
        else
          if fail_once
            fail_once = false
            raise Failure, 'provider_http_503'
          end
          JSON.generate(report.call(url.split('/').last))
        end
      end
      resolve = lambda do |http|
        AssessmentMetroOwnerAdvisories.resolve_from_retained(plan, retained, as_of: now, max_age: 60) { http }
      end
      first = AssessmentHTTP.new(directory, **limits, transport: transport)
      assert_raises(AssessmentMetroOwnerAdvisories::ProviderInterrupted) { resolve.call(first) }
      assert_equal 2, first.requests

      resumed = AssessmentHTTP.new(directory, **limits, resume: true, transport: transport)
      result = resolve.call(resumed)
      assert_equal first.deadline_at.iso8601(6), resumed.deadline_at.iso8601(6)
      assert_equal 4, resumed.requests
      assert_equal [[batch_url, { 'queries' => [stale, missing] }], [api + 'vulns/NEW', nil],
        [api + 'vulns/NEW', nil], [api + 'vulns/STALE', nil]], calls
      assert_equal({ 'retained_queries' => 1, 'new_queries' => 1, 'stale_queries' => 1, 'refreshed_finding_records' => 2 }, result.fetch('refresh'))
      assert_equal [%w[NEW], %w[FRESH], %w[STALE]], result.fetch('finding_delta').values_at('introduced_ids', 'resolved_ids', 'retained_ids')
    end
  end

  def test_archive_diagnostics_clear_only_after_complete_selected_scope
    runtime = AssessmentSwiftExporterRuntime::PROOF
    archive_gap = 'unverified_maven_reference_bytes'
    provider_gap = 'provider_request_budget'
    original = {
      'byte_references' => { 'gaps' => [archive_gap, provider_gap] },
      'compiler_library_ownership' => { runtime => { 'gaps' => [provider_gap] },
        'references' => [{ 'state' => 'collected' }], 'publication_queue' => { 'pending_publications' => 0 } }
    }
    scope = %w[selected_archive_ownership compiler_classpath_closure embedded_class_attribution]
    phase = scope.to_h { |key| [key, { 'state' => 'complete' }] }.merge(
      'state' => 'incomplete', 'advisory_state' => 'complete', 'reasons' => [archive_gap, provider_gap],
      'compiler_library_ownership' => { 'gaps' => [provider_gap], runtime => { 'state' => 'matched' } })
    provenance = { 'observed_owner_inputs' => { 'complete_target_graph' => true }, 'gaps' => [] }
    scope.each do |key|
      incomplete = phase.merge(key => { 'state' => 'incomplete' })
      assert_empty AssessmentSelectedOwnerAdvisories.reconcile_phase(incomplete, provenance, original)
      assert_equal [archive_gap, provider_gap], incomplete.fetch('reasons')
    end
    assert_empty AssessmentSelectedOwnerAdvisories.reconcile_phase(phase, provenance.merge('observed_owner_inputs' => {}), original)

    overlapping = original.merge('non_jar_ownership' => { 'gaps' => [provider_gap] })
    separate = Marshal.load(Marshal.dump(phase))
    assert_equal [archive_gap], AssessmentSelectedOwnerAdvisories.reconcile_phase(separate, provenance, overlapping).fetch('reconciled')
    assert_equal [provider_gap], separate.fetch('reasons')
    assert_equal 'incomplete', separate.fetch('state')

    proof = AssessmentSelectedOwnerAdvisories.reconcile_phase(phase, provenance, original)
    assert_equal [provider_gap, archive_gap], proof.fetch('reconciled')
    assert_equal 'provider_complete', phase.fetch('state')
    assert_empty phase.fetch('reasons')
  end

  def test_inherited_security_findings_require_review_and_increased_exposure_blocks
    proven = { 'selected_archive_count' => 1, 'archive_scope_sha256' => 'a' * 64, 'ios_simulator_jvm_archive_files' => 0 }
    phase = { 'advisory_state' => 'complete' }
    query = { 'package' => { 'ecosystem' => 'Maven', 'name' => 'fixture:build-tool' }, 'version' => '1.0' }
    finding = { 'id' => 'FIXTURE-1', 'severity' => 'critical', 'queries' => [query] }
    state = lambda do |baseline, candidate|
      { 'state' => 'complete', 'module_graphs' => { 'baseline' => 'a' * 64, 'candidate' => 'a' * 64 },
        'advisory_query_comparison' => { 'state' => 'complete' },
        'advisories' => { 'baseline' => phase.merge('findings' => baseline), 'candidate' => phase.merge('findings' => candidate) },
        'blocking_findings' => candidate }
    end
    evaluate = lambda do |security, baseline, candidate|
      exposure = AssessmentExposure.classify(security, { 'baseline' => baseline, 'candidate' => candidate },
        swift_patch: true, retained: false)
      stages = AssessmentDecision::REQUIRED.to_h { |key| [key, { 'state' => 'complete' }] }
      stages['security'] = security.merge('exposure_review' => exposure)
      [exposure, AssessmentDecision.evaluate(stages, age_eligible: true, source_verified: true)]
    end
    inherited, decision = evaluate.call(state.call([finding], [finding]), proven, proven)
    assert_equal 'inherited_in_measured_scope', inherited.fetch('findings').first.fetch('disposition')
    assert_equal 'adopt', decision.fetch('recommendation')
    assert_equal false, decision.fetch('adoption_authorized')
    assert_equal true, inherited.fetch('maintainer_approval_required')

    changed = proven.merge('archive_scope_sha256' => 'b' * 64, 'ios_simulator_jvm_archive_files' => 1)
    increased, decision = evaluate.call(state.call([finding], [finding]), proven, changed)
    assert_equal ['FIXTURE-1'], increased.fetch('blockers')
    assert_equal %w[archive_scope_sha256 ios_simulator_jvm_archive_files], increased.fetch('scope_changes')
    assert_equal 'security_decision_required', decision.fetch('reason')
    assert_equal 'defer', decision.fetch('recommendation')

    new_finding, decision = evaluate.call(state.call([], [finding]), proven, proven)
    assert_equal 'new_or_changed_advisory', new_finding.fetch('findings').first.fetch('disposition')
    assert_equal 'defer', decision.fetch('recommendation')
    unknown = finding.merge('severity' => 'unknown')
    uncertain, decision = evaluate.call(state.call([unknown], [unknown]), proven, proven)
    assert_equal 'exposure_unproven', uncertain.fetch('findings').first.fetch('disposition')
    assert_equal 'defer', decision.fetch('recommendation')
  end

  def test_swift_evidence_reuse_preserves_manifest_and_every_resolved_pin
    lock = lambda do |stamp, revision|
      bytes = JSON.generate('originHash' => stamp, 'version' => 3,
        'pins' => [{ 'identity' => 'example', 'state' => { 'revision' => revision } }])
      { 'path' => AssessmentSwiftResolver::LOCK, 'before_sha256' => 'b' * 64,
        'after_sha256' => Digest::SHA256.hexdigest(bytes), 'content' => bytes }
    end
    manifest = { 'path' => 'Package.swift', 'content' => 'fixed declaration' }
    previous = [manifest, lock.call('a' * 64, 'c' * 40)]
    assert AssessmentSwiftEvidence.same_swift_inputs?(previous, [manifest, lock.call('b' * 64, 'c' * 40)])
    refute AssessmentSwiftEvidence.same_swift_inputs?(previous, [manifest, lock.call('b' * 64, 'd' * 40)])
    refute AssessmentSwiftEvidence.same_swift_inputs?(previous, [manifest, lock.call('invalid', 'c' * 40)])
    refute AssessmentSwiftEvidence.same_swift_inputs?(previous,
      [manifest.merge('content' => 'changed declaration'), lock.call('b' * 64, 'c' * 40)])
  end

  def test_proposal_remains_distinct_from_approval
    ready = AssessmentFollowups.recommendation({ 'recommendation' => 'adopt' }, [])
    assert_equal 'propose', ready.fetch('recommendation')
    assert_equal false, ready.fetch('adoption_authorized')
    blocked = AssessmentFollowups.recommendation({ 'recommendation' => 'adopt' }, ['publisher_receipt_stale'])
    assert_equal 'defer', blocked.fetch('recommendation')
    assert_equal ['publisher_receipt_stale'], blocked.fetch('blockers')
  end

  def test_gradle_followup_requires_the_selected_gradle_version
    finding = { 'id' => 'GRADLE-2026-0008', 'severity' => 'critical' }
    package = { 'ecosystem' => 'Maven', 'name' => 'org.gradle:gradle-core' }
    scoped, unrelated = [DelegatedKotlin::VERSION, '9.0.0'].map do |version|
      finding.merge('queries' => [{ 'package' => package, 'version' => version }])
    end

    checks = AssessmentFollowups.dispositions([scoped, unrelated])
    assert_equal ['delegated_gradle_accessors', nil], checks.map { |row| row.fetch('planned_check') }
  end

  def test_exclusion_checks_keep_missing_evidence_and_contradictions_visible
    scanner = AssessmentExclusionChecks
    log4j, gradle, epoll = [
      ['GHSA-2qrg-x229-3v8q', 'log4j:log4j', '1.2.17'],
      ['GRADLE-2026-0008', 'org.gradle:gradle-core', DelegatedKotlin::VERSION],
      [scanner::EPOLL, 'io.netty:netty-transport-classes-epoll', '4.2.9.Final']
    ].map do |id, name, version|
      { 'id' => id, 'severity' => 'critical', 'queries' => [{ 'package' => { 'ecosystem' => 'Maven', 'name' => name }, 'version' => version }] }
    end
    plans = scanner.plans([log4j, gradle, epoll])
    Dir.mktmpdir do |dir|
      path = File.join(File.realpath(dir), 'intellij-core-fixture.jar')
      entry = 'org/apache/log4j/net/SocketServer.class'
      FileUtils.mkdir_p(File.join(dir, File.dirname(entry)))
      File.binwrite(File.join(dir, entry), 'fixture')
      assert system('/usr/bin/zip', '-q', path, entry, chdir: dir)
      carrier = { 'scope' => 'cache', 'path' => File.basename(path),
        'identity' => { 'sha256' => Maintenance.file_sha(path), 'bytes' => File.size(path) } }
      provenance = { 'archives' => [carrier.merge('metadata' => [])],
        'selected_artifact_bindings' => { 'scopes' => { 'scope' => {} },
          'archives' => [carrier.merge('selection_observed' => true, 'components' => [])] } }
      phases = AssessmentFollowups::PHASES.to_h do |phase|
        capture = scanner.capture(phase, provenance, platform: 'Darwin', debug_passed: true) { path }
        [phase, { 'capture' => capture, 'provenance' => provenance }]
      end
      observations = { 'phases' => { 'baseline' => { 'catalog_path_observed' => false } } }
      rows = scanner.evaluate(plans, phases, observations).to_h { |row| [row.fetch('id'), row] }
      assert_equal 'contradicted', rows[log4j.fetch('id')]['disposition']
      assert_equal 'needs_evidence', rows[gradle.fetch('id')]['disposition']
      assert_equal 'supported_for_review', rows[epoll.fetch('id')]['disposition']
      refute rows.values.any? { |row| row.fetch('approved') }

      File.binwrite(path, 'changed bytes')
      phases['candidate']['capture'] = scanner.capture('candidate', provenance, platform: 'Linux', debug_passed: true) { path }
      assert_empty phases['candidate']['capture'].fetch('carriers')
      rows = scanner.evaluate(plans, phases, observations).to_h { |row| [row.fetch('id'), row] }
      assert_equal 'needs_evidence', rows[log4j.fetch('id')].dig('phases', 'candidate')
      assert_equal 'contradicted', rows[epoll.fetch('id')]['disposition']
    end
  end

  def test_gradle_observer_keeps_one_capture_across_both_android_commands
    Dir.mktmpdir do |dir|
      work, gradle, control = %w[work gradle control].map { |name| File.join(dir, name).tap { |path| Dir.mkdir(path, 0o700) } }
      adapter = File.join(work, 'scripts/maintenance/adapters')
      FileUtils.mkdir_p(adapter)
      File.write(File.join(adapter, 'delegated_gradle_controls.gradle'), '// owned observer')
      Dir.mkdir(File.join(gradle, 'init.d'))
      script = File.join(gradle, 'init.d/mobi-gradle-accessors.gradle')
      captures = []
      env = { 'GRADLE_USER_HOME' => gradle }
      check = AssessmentCheck.allocate
      { work: work, control: control, env: env, native: Struct.new(:nonce).new('a' * 32),
        assessment_host: { 'gradle_accessor_capture' => true } }.each do |name, value|
        check.instance_variable_set("@#{name}", value)
      end
      check.define_singleton_method(:write_evidence) { |_name, receipt| captures << receipt }
      directory = check.with_gradle_accessor_capture('android-test') do
        assert File.file?(script)
        env.fetch('MOBI_GRADLE_CONTROL_OUTPUT')
      end
      assert_empty captures
      refute File.exist?(script)
      check.with_gradle_accessor_capture('android-build-debug') do
        assert File.file?(script)
        assert_equal directory, env.fetch('MOBI_GRADLE_CONTROL_OUTPUT')
      end
      assert_equal ['incomplete'], captures.map { |receipt| receipt.fetch('state') }
      refute File.exist?(script)
      assert_equal({ 'GRADLE_USER_HOME' => gradle }, env)
    end
  end

  def test_archive_replay_keeps_publisher_timestamp_and_refuses_changed_or_expired_bytes
    Dir.mktmpdir do |dir|
      directory = File.realpath(dir)
      sha = Digest::SHA256.hexdigest('selected jar bytes')
      url = 'https://repo.maven.apache.org/maven2/example/library/1.0/library-1.0.jar'
      checksum = sha + "\n"
      fetched = Time.utc(2026, 12, 29, 20, 0)
      receipt = { 'url' => url + '.sha256', 'bytes' => checksum.bytesize,
        'sha256' => Digest::SHA256.hexdigest(checksum), 'retrieved_at' => fetched.iso8601,
        'transport' => 'https', 'transport_sha256' => Maintenance.file_sha('/usr/bin/curl'),
        'request_sha256' => Maintenance.digest(nil), 'request_accept' => '*/*' }
      file = File.join(directory, receipt.fetch('sha256') + '.body')
      File.binwrite(file, checksum)
      replay = AssessmentSelectedArchiveReplay.allocate
      replay.instance_variable_set(:@max_age, 3600)
      replay.instance_variable_set(:@receipts, [{ 'directory' => directory, 'seal' => 'a' * 64, 'ranges' => [],
        'receipts' => { receipt.fetch('url') => [receipt] } }])
      target = { 'url' => url, 'identity' => { 'sha256' => sha, 'bytes' => 18 }, 'build_selected' => true }
      match = replay.send(:publication, target, fetched + 20)
      assert_equal ['published_checksum_matches', fetched.iso8601, 'a' * 64],
        match.values_at('state', 'retrieved_at', 'retained_from_packet_sha256')
      assert_equal 'needs_evidence', replay.send(:publication, target, fetched + 3601).fetch('state')
      File.binwrite(file, 'f' * checksum.bytesize)
      assert_equal 'needs_evidence', replay.send(:publication, target, fetched + 20).fetch('state')
      File.unlink(file)
      assert_equal 'needs_evidence', replay.send(:publication, target, fetched + 20).fetch('state')
    end
  end
end
