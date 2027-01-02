# frozen_string_literal: true

require_relative 'adapters/kotlin_watch'
require_relative 'lib/watch_history'
require_relative 'watch_cli'
require 'stringio'

module WatchTest
  ROOT = File.expand_path('../..', __dir__)
  NOW = Time.now.utc
  @tests = []
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value, message = 'assertion failed'); raise message unless value; end
  def self.reject(pattern)
    yield
    raise 'Expected refusal'
  rescue Maintenance::Failure => error
    assert(error.message.match?(pattern), error.message)
  end
  def self.config; Maintenance::Compatibility.new(ROOT).config; end
  def self.release(version = '99.0.0', age: 10)
    { 'tag_name' => 'v' + version, 'published_at' => (NOW - age * 86_400).iso8601, 'draft' => false, 'prerelease' => false }
  end
  class Fetcher
    attr_accessor :data, :error, :bad_hash, :failures, :responses
    attr_reader :calls
    def initialize(data)
      @data = data
      @calls = []
      @failures = {}
      @responses = {}
    end
    def get(url, token: nil)
      @calls << [url, token]
      error = @failures[url] || @error
      raise Maintenance::Failure, error if error
      body = JSON.generate(@responses.fetch(url, @data))
      { 'url' => url, 'retrieved_at' => Time.now.utc.iso8601, 'body' => body, 'sha256' => @bad_hash ? '0' * 64 : Digest::SHA256.hexdigest(body) }
    end
  end
  def self.probe(id = 'a' * 32, status: 'passed', state: 'checks_passed')
    [{ 'run_id' => id, 'state' => state, 'reason' => 'named_checks_passed', 'result_sha256' => id * 2, 'adoption_authorized' => false,
       'phases' => %w[baseline candidate].map { |phase| { 'phase' => phase, 'cells' => { 'native_library_compile' => { 'status' => 'passed' }, 'framework_link' => { 'status' => phase == 'candidate' ? status : 'passed' } } } } }, 'cleaned']
  end
  def self.fixture(source_root: ROOT)
    Dir.mktmpdir('mobi-watch-test-') do |root|
      Maintenance::Source.new(source_root).copy_to(root)
      # Watch scenarios own their declared assessment tuple; the caller may be
      # qualifying another wrapper. These fixtures never execute a Toolchain.
      reviewed = JSON.parse(File.read(File.join(root, Maintenance::Compatibility::CONFIG)))
      toolchain = reviewed.fetch('toolchain')
      File.write(File.join(root, 'kotlin'), "#!/bin/sh\nkotlin_cli_version=#{toolchain}\nexit 97 # declaration-only fixture\n")
      File.write(File.join(root, 'kotlin.bat'), "@echo off\nset kotlin_cli_version=#{toolchain}\nexit /b 97\n")
      metro = reviewed.fetch('candidate').fetch('releases').fetch('metro').fetch('version')
      Dir.glob(File.join(root, '*/module.yaml')).each do |path|
        File.write(path, File.read(path).gsub(/(dev\.zacsweers\.metro:(?:runtime|compiler):)[^\s]+/) { Regexp.last_match(1) + metro })
      end
      _, status = Open3.capture2e('/usr/bin/git', 'init', '-q', root); assert(status.success?)
      yield root
    end
  end

  test('watch fixtures keep their assessment tuple when the caller qualifies another wrapper') do
    fixture do |caller|
      path = File.join(caller, 'kotlin')
      expected = JSON.parse(File.read(File.join(caller, Maintenance::Compatibility::CONFIG))).fetch('toolchain')
      other = expected == '0.14.0' ? '0.13.0' : '0.14.0'
      File.write(path, File.read(path).sub(/^kotlin_cli_version=.+$/, 'kotlin_cli_version=' + other))
      Dir.glob(File.join(caller, '*/module.yaml')).each do |file|
        File.write(file, File.read(file).gsub(/(dev\.zacsweers\.metro:(?:runtime|compiler):)[^\s]+/) { Regexp.last_match(1) + '99.0.0' })
      end
      fixture(source_root: caller) do |root|
        version = File.read(File.join(root, 'kotlin'))[/^kotlin_cli_version=(.+)$/, 1]
        assert(version == expected, 'Watch fixture inherited the current caller wrapper')
        assert(Maintenance::Compatibility.new(root).assessment['adoption_authorized'] == false)
      end
    end
  end
  def self.run_watch(root, **options)
    watcher = Maintenance::CompatibilityWatch.new(root, fetcher: Fetcher.new([release]), probe: ->(_source) { probe }, **options)
    [watcher.run, watcher.output]
  end

  test('first observation is explicit and a repeated semantic result stays quiet across run IDs') do
    fixture do |root|
      source = Maintenance::Source.new(root)
      first, output = run_watch(root)
      observation = first.dig('snapshot', 'observation', 'capability_observations').first
      assert(observation['state'] == 'documented_not_rehearsed' && observation['missing_capabilities'].include?('swiftpm_execution'))
      assert(File.read(File.join(output, 'summary.md')).include?('swiftpm_objective_c_visible_api_import_into_kotlin'))
      assert(first['notification']['notify'] && first.dig('notification', 'continuity') == 'initial')
      watcher = Maintenance::CompatibilityWatch.new(root, previous: File.join(output, 'snapshot.json'), fetcher: Fetcher.new([release]), probe: ->(_source) { probe('b' * 32) })
      second = watcher.run
      assert(!second['notification']['notify'], second['notification'].inspect)
      assert(second.dig('snapshot', 'observation', 'assessment_state') == 'checks_passed')
      assert(second['adoption_authorized'] == false && second['bridge_retirement'] == 'defer')
      assert(second.dig('snapshot', 'observation', 'missing_capabilities').include?('native_tests'))
      source.verify!
      io = StringIO.new; Maintenance::Watch.announce(second, io: io); assert(io.string.empty?)
    end
  end

  test('same-scope passing and failing cells identify improvement and regression') do
    old = Maintenance::Watch.snapshot({}, { 'native_state' => 'incompatible', 'matrix' => { 'candidate/framework_link' => 'failed' } })
    current = Maintenance::Watch.snapshot({}, { 'native_state' => 'checks_passed', 'matrix' => { 'candidate/framework_link' => 'passed' } })
    result = Maintenance::Watch.compare(current, old, continuity: 'restored')
    assert(result['changes'].any? { |c| c['kind'] == 'capability_improved' })
    result = Maintenance::Watch.compare(old, current, continuity: 'restored')
    assert(result['changes'].any? { |c| c['kind'] == 'capability_regressed' })
    missing = Maintenance::Watch.snapshot({}, { 'native_state' => 'inconclusive', 'matrix' => { 'candidate/framework_link' => 'not_attempted' } })
    result = Maintenance::Watch.compare(missing, current, continuity: 'restored')
    assert(result['changes'].none? { |c| c['kind'] == 'capability_regressed' })
  end

  test('native release discovery reads adopted versions from the app lockfile') do
    fixture do |root|
      path = 'ios-app/module.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
      lock = JSON.parse(File.read(File.join(root, path)))
      lock['pins'].find { |pin| pin['identity'] == 'swift-clocks' }['state']['version'] = '9.8.7'
      File.write(File.join(root, path), JSON.generate(lock))
      source = Maintenance::Source.new(root)
      result, output = run_watch(root)
      releases = result.dig('snapshot', 'observation', 'releases')
      assert(releases.keys.sort == %w[clocks concurrency_extras kotlin metro tca toolchain])
      assert(releases.fetch('clocks')['reviewed_version'] == '9.8.7')
      { 'tca' => 'swift-composable-architecture', 'concurrency_extras' => 'swift-concurrency-extras' }.each do |name, identity|
        assert(releases.fetch(name)['reviewed_version'] == lock['pins'].find { |pin| pin['identity'] == identity }.fetch('state').fetch('version'))
      end
      assert(releases.values.all? { |provider| provider['state'] == 'observed' })
      assert(File.read(File.join(output, 'summary.md')).include?('| clocks | `observed` | `9.8.7` |'))
      source.verify!
    end
  end

  test('missing corrupt expired future and changed-scope history cannot suppress notifications') do
    Dir.mktmpdir('mobi-watch-history-') do |root|
      file = File.join(root, 'snapshot.json'); now = Time.now.utc
      assert(Maintenance::Watch.previous(file, {})[1] == 'missing')
      File.write(file, '{'); assert(Maintenance::Watch.previous(file, {})[1] == 'invalid')
      data = Maintenance::Watch.snapshot({}, {}, now: now - 32 * 86_400); File.write(file, JSON.generate(data))
      assert(Maintenance::Watch.previous(file, {}, now: now)[1] == 'expired')
      data = Maintenance::Watch.snapshot({}, {}, now: now + 60); File.write(file, JSON.generate(data))
      assert(Maintenance::Watch.previous(file, {}, now: now)[1] == 'invalid_time')
      data = Maintenance::Watch.snapshot({ 'tuple' => 'old' }, {}); File.write(file, JSON.generate(data))
      assert(Maintenance::Watch.previous(file, { 'tuple' => 'new' })[1] == 'scope_changed')
      data['observation']['forged'] = true; File.write(file, JSON.generate(data))
      assert(Maintenance::Watch.previous(file, data['scope'])[1] == 'invalid')
      data = Maintenance::Watch.snapshot({}, {}).merge('recorded_at' => nil)
      data['sha256'] = Maintenance.digest(data.reject { |key, _| key == 'sha256' }); File.write(file, JSON.generate(data))
      assert(Maintenance::Watch.previous(file, {})[1] == 'invalid')
      result = Maintenance::Watch.compare({}, nil, continuity: 'invalid')
      assert(result['notify'] && result['changes'].first['kind'] == 'comparison_unavailable')
    end
  end

  test('stable and prerelease evidence preserves age blocks major changes and source identities') do
    fetcher = Fetcher.new([release, release('98.0.0', age: 2), release('100.0.0').merge('prerelease' => true), release('101.0.0-RC1')])
    result = Maintenance::ReleaseWatch.new(fetcher: fetcher).discover(config)
    assert(result.keys.sort == %w[kotlin metro skie toolchain])
    result.each_value do |provider|
      assert(provider['state'] == 'observed' && provider['source']['sha256'].size == 64)
      assert(provider['newer'].map { |r| r['version'] } == %w[98.0.0 99.0.0 100.0.0 101.0.0-RC1])
      assert(provider['newer'].map { |r| r['channel'] } == %w[stable stable prerelease prerelease])
      assert(provider['newer'].map { |r| r['age_state'] } == %w[age_blocked eligible_for_review eligible_for_review eligible_for_review])
      assert(provider['newer'].all? { |r| r['major_change'] })
    end
    assert(fetcher.calls.all? { |_url, token| token.nil? })
  end

  test('rate limits malformed releases missing dates future releases and digest mismatch are incomplete') do
    fetcher = Fetcher.new([]); fetcher.error = 'provider_http_403'
    [fetcher, Fetcher.new({}), Fetcher.new([release.reject { |key, _| key == 'published_at' }]), Fetcher.new([release(age: -1)]),
     Fetcher.new([release('99.0.0-Beta2').reject { |key, _| key == 'published_at' }]),
     Fetcher.new([release('99.0.0-RC1', age: -1)]), Fetcher.new([release('next').merge('prerelease' => true)]),
     Fetcher.new([release('99.0.0-Beta2..3')])].each do |provider|
      result = Maintenance::ReleaseWatch.new(fetcher: provider).discover(config)
      assert(result.values.all? { |r| r['state'] == 'incomplete' && r['reason'] })
    end
    fetcher = Fetcher.new([release]); fetcher.bad_hash = true
    assert(Maintenance::ReleaseWatch.new(fetcher: fetcher).discover(config).values.all? { |r| r['reason'] == 'provider_evidence_mismatch' })
  end

  test('release ordering retains all newer prerelease channels and excludes drafts and older previews') do
    versions = %w[2.5.0-beta10 2.5.0-Beta2 2.5.0-Alpha1 2.5.0-RC1 2.5.0 2.5.1-dev-123 2.5.1-EAP1 2.4.20-RC2]
    fetcher = Fetcher.new(versions.map { |version| release(version) } + [release('2.6.0-Beta1').merge('draft' => true)])
    pins = config
    pins['candidate']['releases']['kotlin']['version'] = '2.4.20'
    result = Maintenance::ReleaseWatch.new(fetcher: fetcher, now: NOW).discover(pins, direct: true)
    assert(result.keys.sort == %w[kotlin metro toolchain])
    newer = result.fetch('kotlin').fetch('newer')
    assert(newer.map { |r| r['version'] } == %w[2.5.0-Alpha1 2.5.0-Beta2 2.5.0-beta10 2.5.0-RC1 2.5.0 2.5.1-dev-123 2.5.1-EAP1])
    assert(newer.reject { |r| r['version'] == '2.5.0' }.all? { |r| r['channel'] == 'prerelease' })
    assert(newer.find { |r| r['version'] == '2.5.0' }['channel'] == 'stable')
  end

  test('prerelease artifacts expose experimental review and aging without repeated notifications or adoption') do
    fixture do |root|
      fetcher = Fetcher.new([release('99.0.0-Beta2', age: 2).merge('prerelease' => true)])
      watcher = Maintenance::CompatibilityWatch.new(root, now: NOW, fetcher: fetcher, probe: ->(_source) { probe })
      first = watcher.run
      row = first.dig('snapshot', 'observation', 'releases', 'kotlin', 'newer').first
      assert(row['version'] == '99.0.0-Beta2' && row['channel'] == 'prerelease' && row['age_state'] == 'age_blocked')
      %w[tca clocks concurrency_extras].each do |name|
        native = first.dig('snapshot', 'observation', 'releases', name)
        assert(native['newer'] == [row] && native['review_requests'].empty?)
      end
      assert(File.read(File.join(watcher.output, 'summary.md')).include?('99.0.0-Beta2 (experimental prerelease, age_blocked)'))
      assert(first.dig('snapshot', 'observation', 'workarounds', 'IOS-08', 'recheck_state') == 'review_required')
      previous = File.join(watcher.output, 'snapshot.json')
      repeated = Maintenance::CompatibilityWatch.new(root, now: NOW, previous: previous, fetcher: fetcher, probe: ->(_source) { probe })
      assert(!repeated.run.dig('notification', 'notify'))
      aged = Maintenance::CompatibilityWatch.new(root, now: NOW + 6 * 86_400, previous: previous, fetcher: fetcher, probe: ->(_source) { probe })
      result = aged.run
      assert(result.dig('notification', 'notify'))
      assert(result.dig('snapshot', 'observation', 'workarounds', 'IOS-08', 'release_leads', 'kotlin') == ['99.0.0-Beta2'])
      assert(result.dig('snapshot', 'observation', 'releases', 'tca', 'review_requests') == %w[IOS-13 MOB-08])
      assert(result.dig('snapshot', 'observation', 'workarounds', 'IOS-13', 'release_leads', 'clocks') == ['99.0.0-Beta2'])
      assert(result['adoption_authorized'] == false)
      assert(result.dig('snapshot', 'observation', 'workarounds', 'IOS-08', 'retirement_authorized') == false)
      assert(JSON.parse(File.read(File.join(root, 'maintenance-compatibility.json')))['candidate'] == config['candidate'])
      fetcher.data << release('99.0.0-Beta3', age: 0).merge('prerelease' => true)
      next_watch = Maintenance::CompatibilityWatch.new(root, now: NOW + 6 * 86_400,
                                                    previous: File.join(aged.output, 'snapshot.json'), fetcher: fetcher, probe: ->(_source) { probe })
      changed = next_watch.run
      assert(changed.dig('notification', 'notify'))
      assert(changed.dig('notification', 'changes').any? { |change| change['kind'] == 'release_evidence_changed' })
      repeated = Maintenance::CompatibilityWatch.new(root, now: NOW + 6 * 86_400,
                                                   previous: File.join(next_watch.output, 'snapshot.json'), fetcher: fetcher, probe: ->(_source) { probe })
      assert(!repeated.run.dig('notification', 'notify'))
    end
  end

  test('optional public-provider authentication stays out of reports') do
    fetcher = Fetcher.new([release])
    result = Maintenance::ReleaseWatch.new(fetcher: fetcher, token: 'fixture-secret').discover(config)
    assert(fetcher.calls.size == 4 && fetcher.calls.all? { |_url, token| token == 'fixture-secret' })
    assert(!JSON.generate(result).include?('fixture-secret'))
  end

  test('eligible native updates request manual reviews without granting retirement') do
    fixture do |root|
      result, output = run_watch(root)
      releases = result.dig('snapshot', 'observation', 'releases')
      assert(releases.fetch('tca')['review_requests'] == %w[IOS-13 MOB-08])
      %w[clocks concurrency_extras].each do |name|
        assert(releases.fetch(name)['review_requests'] == ['IOS-13'])
      end
      ios13 = result.dig('snapshot', 'observation', 'workarounds', 'IOS-13')
      assert(ios13['release_leads'] == { 'clocks' => ['99.0.0'], 'concurrency_extras' => ['99.0.0'], 'tca' => ['99.0.0'] })
      assert(ios13['recheck_state'] == 'release_review_due')
      assert(ios13['coverage_gaps'].include?('native_dependencies:not_observed'))
      assert(ios13['retirement_state'] == 'unverified' && ios13['retirement_authorized'] == false)
      summary = File.read(File.join(output, 'summary.md'))
      assert(summary.include?('IOS-13, MOB-08') && summary.include?('manual reviews'))
      assert(result['adoption_authorized'] == false)
    end
  end

  test('unusable native pins stay incomplete without guessed release queries or review requests') do
    fixture do |root|
      path = File.join(root, 'ios-app/module.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved')
      original = JSON.parse(File.read(path))
      mutations = [
        ->(lock) { lock['pins'].reject! { |pin| pin['identity'] == 'swift-clocks' } },
        ->(lock) { lock['pins'] << lock['pins'].find { |pin| pin['identity'] == 'swift-clocks' } },
        ->(lock) { lock['pins'].find { |pin| pin['identity'] == 'swift-clocks' }['location'] = 'https://github.com/other/swift-clocks' },
        ->(lock) { lock['pins'].find { |pin| pin['identity'] == 'swift-clocks' }['kind'] = 'localSourceControl' },
        ->(lock) { lock['pins'].find { |pin| pin['identity'] == 'swift-clocks' }['state'] = { 'branch' => 'main' } },
        ->(lock) { lock['pins'].find { |pin| pin['identity'] == 'swift-clocks' }['state']['revision'] = 'not-a-commit' }
      ]
      mutations.each do |mutate|
        lock = Marshal.load(Marshal.dump(original)); mutate.call(lock)
        File.write(path, JSON.generate(lock))
        fetcher = Fetcher.new([release])
        result = Maintenance::CompatibilityWatch.new(root, fetcher: fetcher, probe: ->(_source) { probe }).run
        row = result.dig('snapshot', 'observation', 'releases', 'clocks')
        assert(row['state'] == 'incomplete' && row['reason'] == 'reviewed_pin_unavailable')
        assert(row['reviewed_version'].nil? && row['newer'].empty? && row['review_requests'].empty?)
        assert(fetcher.calls.none? { |url, _| url.include?('/swift-clocks/') })
        assert(result.dig('snapshot', 'observation', 'releases', 'tca', 'state') == 'observed')
        assert(result.dig('snapshot', 'observation', 'assessment_state') == 'incomplete')
        assert(result.dig('snapshot', 'observation', 'workarounds', 'IOS-13', 'coverage_gaps').include?('clocks:provider_incomplete'))
      end
    end
  end

  test('missing malformed and unsupported lockfiles preserve native discovery gaps') do
    fixture do |root|
      path = File.join(root, 'ios-app/module.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved')
      [nil, '{', '[]', JSON.generate('version' => 2, 'pins' => [])].each do |bytes|
        bytes ? File.write(path, bytes) : File.delete(path)
        result, = run_watch(root)
        releases = result.dig('snapshot', 'observation', 'releases')
        %w[tca clocks concurrency_extras].each do |name|
          row = releases.fetch(name)
          assert(row['state'] == 'incomplete' && row['reason'] == 'reviewed_pin_unavailable')
          assert(row['review_requests'].empty?)
        end
        assert(releases.fetch('kotlin')['state'] == 'observed')
        assert(result.dig('snapshot', 'observation', 'assessment_state') == 'incomplete')
      end
    end
  end

  test('native provider failure is isolated and quiet until its evidence changes') do
    fixture do |root|
      fetcher = Fetcher.new([release])
      fetcher.failures['https://api.github.com/repos/pointfreeco/swift-clocks/releases?per_page=30'] = 'provider_http_429'
      first = Maintenance::CompatibilityWatch.new(root, fetcher: fetcher, probe: ->(_source) { probe })
      result = first.run
      releases = result.dig('snapshot', 'observation', 'releases')
      assert(releases.fetch('clocks')['reason'] == 'provider_http_429' && releases.fetch('clocks')['review_requests'].empty?)
      assert(releases.reject { |name, _| name == 'clocks' }.values.all? { |row| row['state'] == 'observed' })
      repeated = Maintenance::CompatibilityWatch.new(root, previous: File.join(first.output, 'snapshot.json'), fetcher: fetcher, probe: ->(_source) { probe })
      assert(!repeated.run.dig('notification', 'notify'))
      fetcher.failures.clear
      recovered = Maintenance::CompatibilityWatch.new(root, previous: File.join(repeated.output, 'snapshot.json'), fetcher: fetcher, probe: ->(_source) { probe })
      result = recovered.run
      assert(result.dig('notification', 'notify'))
      assert(result.dig('snapshot', 'observation', 'releases', 'clocks', 'review_requests') == ['IOS-13'])
      assert(result.dig('snapshot', 'observation', 'assessment_state') == 'checks_passed')
    end
  end

  test('provider failure remains incomplete with a passing probe and unchanged failure is quiet') do
    fixture do |root|
      fetcher = Fetcher.new([]); fetcher.error = 'provider_http_429'
      watcher = Maintenance::CompatibilityWatch.new(root, fetcher: fetcher, probe: ->(_source) { probe })
      first = watcher.run
      assert(first['operation_state'] == 'observation_recorded')
      assert(first.dig('snapshot', 'observation', 'assessment_state') == 'incomplete')
      assert(Maintenance::Watch.summary(first).include?('Unknown: provider evidence is incomplete'))
      next_watch = Maintenance::CompatibilityWatch.new(root, previous: File.join(watcher.output, 'snapshot.json'), fetcher: fetcher, probe: ->(_source) { probe })
      assert(!next_watch.run['notification']['notify'])
    end
  end

  test('newly eligible releases and resolved provider gaps generate meaningful deltas') do
    before = Maintenance::Watch.snapshot({}, { 'releases' => { 'skie' => { 'state' => 'incomplete', 'newer' => [] } } })
    after = Maintenance::Watch.snapshot({}, { 'releases' => { 'skie' => { 'state' => 'observed', 'newer' => [{ 'version' => '1.0.0', 'age_state' => 'eligible_for_review' }] } } })
    result = Maintenance::Watch.compare(after, before, continuity: 'restored')
    assert(result['notify'] && result['changes'].all? { |c| c['kind'] == 'release_evidence_changed' })
  end

  test('cleanup failure and unverified native evidence cannot produce a successful watch operation') do
    fixture do |root|
      watcher = Maintenance::CompatibilityWatch.new(root, fetcher: Fetcher.new([release]), probe: ->(_source) { [probe.first, 'ownership_uncertain'] })
      result = watcher.run
      assert(result['operation_state'] == 'failed' && result.dig('snapshot', 'observation', 'missing_capabilities').include?('watch_cleanup'))
      watcher = Maintenance::CompatibilityWatch.new(root, fetcher: Fetcher.new([release]), probe: ->(_source) { raise Maintenance::Failure, 'bad evidence' })
      assert(watcher.run['operation_state'] == 'failed')
      watcher = Maintenance::CompatibilityWatch.new(root, fetcher: Fetcher.new([release]), probe: ->(_source) { probe(state: 'refused') })
      assert(watcher.run['operation_state'] == 'failed')
    end
  end

  test('restoration provider failure is visible even when a previous file exists') do
    fixture do |root|
      _, output = run_watch(root)
      result, = run_watch(root, previous: File.join(output, 'snapshot.json'), history: 'incomplete')
      assert(result.dig('notification', 'continuity') == 'history_provider_unavailable')
      assert(result.dig('snapshot', 'observation', 'assessment_state') == 'incomplete')
    end
  end

  test('Actions history skips missing and expired snapshots and preserves branch and run scope') do
    base = { 'id' => 20, 'run_number' => 2, 'run_attempt' => 1, 'head_branch' => 'main', 'status' => 'completed', 'path' => '.github/workflows/dependency-compatibility.yml', 'event' => 'schedule' }
    expired = base.merge('id' => 21, 'run_number' => 3)
    cancelled = base.merge('id' => 22, 'run_number' => 4, 'conclusion' => 'cancelled')
    current = base.merge('id' => 30, 'run_number' => 5)
    unrelated = base.merge('id' => 40, 'run_number' => 6, 'head_branch' => 'other')
    fetcher = Fetcher.new('workflow_runs' => [base, unrelated, current, expired, cancelled])
    endpoint = ->(id) { "https://api.github.com/repos/owner/repo/actions/runs/#{id}/artifacts?name=compatibility-watch-state&per_page=2" }
    snapshot = { 'name' => 'compatibility-watch-state', 'expired' => false }
    empty = { 'total_count' => 0, 'artifacts' => [] }
    fetcher.responses = {
      endpoint.call(22) => empty,
      endpoint.call(21) => { 'total_count' => 1, 'artifacts' => [snapshot.merge('expired' => true)] },
      endpoint.call(20) => { 'total_count' => 1, 'artifacts' => [snapshot] }
    }
    lookup = -> { Maintenance::WatchHistory.lookup(repository: 'owner/repo', branch: 'main', current_run: '30', token: 'fixture', fetcher: fetcher) }
    assert(lookup.call == { 'state' => 'found', 'run_id' => '20' })
    assert(fetcher.calls.drop(1).map(&:first) == [22, 21, 20].map(&endpoint))
    assert(fetcher.calls.all? { |_, token| token == 'fixture' })

    # Cancellation can happen after the workflow has uploaded usable state.
    fetcher.calls.clear
    fetcher.responses[endpoint.call(22)] = { 'total_count' => 1, 'artifacts' => [snapshot] }
    assert(lookup.call == { 'state' => 'found', 'run_id' => '22' })
    assert(fetcher.calls.drop(1).map(&:first) == [endpoint.call(22)])
    fetcher.responses[endpoint.call(22)] = empty

    fetcher.responses[endpoint.call(20)] = empty
    assert(lookup.call == { 'state' => 'incomplete', 'run_id' => '' })
    fetcher.calls.clear
    fetcher.responses[endpoint.call(22)] = { 'total_count' => 2, 'artifacts' => [snapshot, snapshot] }
    assert(lookup.call == { 'state' => 'incomplete', 'run_id' => '' })
    assert(fetcher.calls.drop(1).map(&:first) == [endpoint.call(22)])
    fetcher.failures[endpoint.call(22)] = 'provider_http_503'
    assert(lookup.call == { 'state' => 'incomplete', 'run_id' => '' })

    fetcher.data = { 'workflow_runs' => [current, unrelated] }
    assert(lookup.call == { 'state' => 'initial', 'run_id' => '' })
    fetcher.data = { 'workflow_runs' => [base.reject { |key, _| key == 'status' }] }
    assert(lookup.call['state'] == 'incomplete')
    fetcher.error = 'provider_http_403'
    assert(lookup.call['state'] == 'incomplete')
  end

  test('HTTPS transport bounds requests and keeps credentials off argv and inherited environment') do
    calls = []
    status = Struct.new(:exitstatus) { def success?; exitstatus.zero?; end }
    runner = lambda do |*args, **options|
      calls << [args, options]
      ["[]\n200", '', status.new(0)]
    end
    client = Maintenance::WatchHTTP.new(runner: runner)
    response = client.get('https://api.github.com/repos/owner/repo/releases', token: 'fixture-token')
    args, options = calls.fetch(0)
    assert(args[1..2] == ['/usr/bin/curl', '--disable'])
    assert(args.include?('--max-time') && args.include?('--max-filesize') && !args.include?('--location') && !args.include?('--insecure'))
    assert(!args.inspect.include?('fixture-token') && options[:stdin_data].include?('Authorization: Bearer fixture-token'))
    assert(options[:unsetenv_others] && args.first.keys.sort == %w[LC_ALL PATH])
    assert(response['sha256'] == Digest::SHA256.hexdigest('[]') && response['transport_sha256'].size == 64)
    reject(/Unsupported/) { client.get('https://example.com/releases', token: 'fixture-token') }
    reject(/credential/) { client.get('https://api.github.com/releases', token: "bad\nheader") }
    [[0, "[]\n403", /http_403/], [0, "[]\n302", /http_302/], [28, '', /network_unavailable/], [63, '', /response_too_large/]].each do |code, output, pattern|
      failed = Maintenance::WatchHTTP.new(runner: ->(*_args, **_options) { [output, '', status.new(code)] })
      reject(pattern) { failed.get('https://api.github.com/releases') }
    end
  end

  test('watch output refuses existing paths symlinks and paths outside its ignored store') do
    fixture do |root|
      reject(/new directory/) { Maintenance::CompatibilityWatch.new(root, output: 'report.json') }
      FileUtils.mkdir_p(File.join(root, '.maintenance/watch-reports/existing'))
      reject(/new directory/) { Maintenance::CompatibilityWatch.new(root, output: '.maintenance/watch-reports/existing') }
      File.symlink(Dir.tmpdir, File.join(root, '.maintenance/watch-reports/link'))
      reject(/Symlinked/) { Maintenance::CompatibilityWatch.new(root, output: '.maintenance/watch-reports/link/new') }
    end
  end

  test('legacy arbitrary version overrides are refused before executing a watch') do
    key = 'SKIE_COMPAT_KOTLIN_VERSION'; old = ENV[key]
    begin
      ENV[key] = '99.0.0'
      reject(/Legacy SKIE_COMPAT/) { Maintenance::WatchCLI.call(ROOT, []) }
    ensure
      old ? ENV[key] = old : ENV.delete(key)
    end
  end

  test('existing workflow retains its trigger and uses one reviewed evaluator with read-only permissions') do
    workflow = YAML.safe_load(File.read(File.join(ROOT, '.github/workflows/dependency-compatibility.yml')))
    triggers = workflow['on'] || workflow[true]
    assert(triggers.keys.sort == %w[schedule workflow_dispatch])
    assert(triggers['schedule'] == [{ 'cron' => '23 5 * * 1' }])
    assert(workflow['permissions'].values.all? { |value| value == 'read' })
    assert(workflow['concurrency']['cancel-in-progress'] == false)
    steps = workflow['jobs'].values.flat_map { |job| job['steps'] }
    assess = steps.select { |step| step['run'].to_s.include?(' assess-releases ') }
    assert(assess.size == 1 && steps.none? { |step| step['run'].to_s.include?(' prepare-kotlin') })
    java = steps.find { |step| step['uses'].to_s.start_with?('actions/setup-java@') }
    mobile = YAML.safe_load(File.read(File.join(ROOT, '.github/workflows/mobile-ci.yml')))
    assert(java.dig('with', 'java-version') == mobile.dig('env', 'NATIVE_CI_JAVA_VERSION'))
    shell = File.read(File.join(ROOT, 'scripts/ci/check_skie_kotlin_compatibility.sh'))
    assert(shell.include?('watch-compatibility') && !shell.include?('catalog_path'))
    uploads = workflow['jobs'].values.flat_map { |job| job['steps'] }.select { |step| step['uses'].to_s.start_with?('actions/upload-artifact') }
    assert(uploads.all? { |step| step['with']['include-hidden-files'] == true && step['with']['path'].start_with?('.maintenance/watch-reports/current') })
  end

  test('workaround inventory is visible without pretending retirement checks ran') do
    source = Maintenance::Source.new(ROOT)
    result = Maintenance::InteropWorkarounds.observe(ROOT, releases: {}, source_files: source.files)
    assert(result['entries'].size == 17 && result['retirement_authorized'] == false)
    assert(result['entries'].values.all? { |row| row['retirement_state'] == 'unverified' && %w[not_automated available_in_ci].include?(row['probe_state']) })
    assert(result['entries']['IOS-04']['coverage_gaps'].include?('coroutines:not_observed'))
    assert(result['entries']['IOS-01']['coverage_gaps'].include?('xcode:not_observed'))
    assert(result['entries']['IOS-01']['source_state'] == 'not_in_checkout')
    assert(result['entries']['IOS-13']['source_state'] == 'present')
    assert(result['entries']['IOS-13']['coverage_gaps'].include?('native_dependencies:not_observed'))
  end

  test('CI probe availability does not become a retirement result') do
    source = Maintenance::Source.new(ROOT)
    result = Maintenance::InteropWorkarounds.observe(ROOT, releases: {}, source_files: source.files)
    %w[IOS-02 IOS-15 IOS-17].each do |id|
      row = result.fetch('entries').fetch(id)
      assert(row['probe_state'] == 'available_in_ci')
      assert(row['probe_command'] == 'ruby scripts/ios/check_swift_export.rb')
      assert(row['retirement_state'] == 'unverified' && row['retirement_authorized'] == false)
    end
    assert(result['retirement_authorized'] == false)
  end

  test('recorded dispositions stay separate from source presence and release leads') do
    source = Maintenance::Source.new(ROOT)
    entries = Maintenance::InteropWorkarounds.observe(ROOT, releases: {}, source_files: source.files).fetch('entries')
    assert(entries.values.group_by { |row| row.fetch('disposition') }.transform_values(&:size) ==
           { 'active' => 9, 'removed' => 2, 'historical' => 6 })
    assert(entries['IOS-01']['disposition'] == 'removed' && entries['IOS-15']['disposition'] == 'removed')
    assert(entries['IOS-05']['disposition'] == 'historical')
    assert(entries['IOS-02']['disposition'] == 'active' && entries['IOS-14']['disposition'] == 'active')
    assert(entries['IOS-01']['disposition_evidence'].include?('https://github.com/Mekate-Studio/Mobi/pull/44'))
    assert(!entries['IOS-15']['retirement_checks'].empty? && entries['IOS-15']['probe_state'] == 'available_in_ci')

    releases = { 'kotlin' => { 'state' => 'observed', 'newer' => [{ 'version' => '99.0.0', 'age_state' => 'eligible_for_review' }] } }
    changed = Maintenance::InteropWorkarounds.observe(ROOT, releases: releases, source_files: {}).fetch('entries')
    entries.each do |id, row|
      assert(changed[id].slice('disposition', 'disposition_note', 'disposition_evidence') == row.slice('disposition', 'disposition_note', 'disposition_evidence'))
    end
    assert(changed['IOS-15']['recheck_state'] == 'release_review_due')
    assert(changed.values.all? { |row| row['retirement_state'] == 'unverified' && row['retirement_authorized'] == false })
  end

  test('summary separates current requirements, qualified removals and unadopted history with evidence') do
    entries = Maintenance::InteropWorkarounds.observe(ROOT, releases: {}, source_files: {}).fetch('entries')
    summary = Maintenance::InteropWorkarounds.summary(entries).join("\n")
    active, removed = summary.split('### Qualified removals', 2)
    removed, historical = removed.split('### Historical experiments (not adopted)', 2)
    assert(active.include?('### Active app requirements (9)') && active.include?('| IOS-02 |'))
    assert(!active.include?('| IOS-01 |') && !active.include?('| IOS-05 |'))
    assert(removed.include?('| IOS-01 |') && removed.include?('| IOS-15 |') && !removed.include?('| IOS-05 |'))
    assert(historical.include?('| IOS-05 |') && !historical.include?('| IOS-15 |'))
    assert(summary.include?('[#44](https://github.com/Mekate-Studio/Mobi/pull/44)'))
    assert(summary.include?(entries['IOS-02']['disposition_note']))
    assert(summary.include?('did not run retirement probes') && summary.include?('regression'))
  end

  test('an eligible release requests recheck only for its declared workaround triggers') do
    releases = { 'kotlin' => { 'state' => 'observed', 'newer' => [{ 'version' => '99.0.0', 'age_state' => 'eligible_for_review' }] } }
    result = Maintenance::InteropWorkarounds.observe(ROOT, releases: releases, source_files: {})
    assert(result['entries']['IOS-04']['recheck_state'] == 'release_review_due')
    assert(result['entries']['IOS-04']['release_leads'] == { 'kotlin' => ['99.0.0'] })
    assert(result['entries']['IOS-09']['recheck_state'] == 'review_required')
    assert(result['entries'].values.none? { |row| row['retirement_authorized'] })
  end

  test('absent candidate source is not evidence that a workaround was retired') do
    result = Maintenance::InteropWorkarounds.observe(ROOT, releases: {}, source_files: {})
    row = result['entries']['IOS-05']
    assert(row['source_state'] == 'not_in_checkout' && row['retirement_state'] == 'unverified')
    assert(!row['retirement_authorized'] && !row['retirement_checks'].empty?)
  end

  test('provider gaps and age-blocked releases do not become removal evidence') do
    releases = { 'kotlin' => { 'state' => 'incomplete', 'newer' => [] },
                 'toolchain' => { 'state' => 'observed', 'newer' => [{ 'version' => '99.0.0', 'age_state' => 'age_blocked' }] } }
    row = Maintenance::InteropWorkarounds.observe(ROOT, releases: releases, source_files: {})['entries']['IOS-01']
    assert(row['coverage_gaps'].include?('kotlin:provider_incomplete'))
    assert(row['release_leads'].empty? && row['recheck_state'] == 'review_required')
  end

  test('missing registry, missing retirement conditions and claimed probe success are refused') do
    Dir.mktmpdir('mobi-workaround-registry-') do |root|
      reject(/Cannot observe/) { Maintenance::InteropWorkarounds.observe(root, releases: {}, source_files: {}) }
      registry = JSON.parse(File.read(File.join(ROOT, Maintenance::InteropWorkarounds::REGISTRY)))
      [nil, registry['entries'].first.merge('retirement_checks' => []), registry['entries'].first.merge('probe_state' => 'passed'),
       registry['entries'].first.merge('paths' => ['../escape']), registry['entries'].first.merge('disposition' => 'probably_removed'),
       registry['entries'].first.merge('disposition' => 'historical'), registry['entries'].first.merge('disposition_note' => ''),
       registry['entries'].first.merge('disposition_evidence' => []),
       registry['entries'].first.merge('disposition_evidence' => ['https://example.com/unreviewed'])].each do |bad|
        File.write(File.join(root, Maintenance::InteropWorkarounds::REGISTRY), JSON.generate(registry.merge('entries' => [bad])))
        reject(/Invalid/) { Maintenance::InteropWorkarounds.observe(root, releases: {}, source_files: {}) }
      end
    end
  end

  test('watch artifacts and summary expose rechecks while unchanged observations stay quiet') do
    fixture do |root|
      first, output = run_watch(root)
      detail = JSON.parse(File.read(File.join(output, 'workarounds.json')))
      assert(detail['entries']['IOS-01']['recheck_state'] == 'release_review_due')
      assert(first.dig('snapshot', 'observation', 'missing_capabilities').include?('interop_retirement_probes'))
      summary = File.read(File.join(output, 'summary.md'))
      assert(summary.include?('Interop workaround retirement') && summary.include?('not_automated') && summary.include?('xcode:not_observed'))
      assert(detail['entries']['IOS-15']['disposition'] == 'removed')
      assert(first.dig('snapshot', 'observation', 'workarounds', 'IOS-05', 'disposition') == 'historical')
      assert(summary.include?('### Active app requirements (9)') && summary.include?('### Qualified removals (2)') && summary.include?('### Historical experiments (not adopted) (6)'))
      second, = run_watch(root, previous: File.join(output, 'snapshot.json'))
      assert(!second['notification']['notify'])

      registry_path = File.join(root, Maintenance::InteropWorkarounds::REGISTRY)
      registry = JSON.parse(File.read(registry_path))
      entry = registry['entries'].find { |item| item['id'] == 'IOS-15' }
      entry['disposition_note'] += ' Reviewed replacement regression evidence.'
      File.write(registry_path, JSON.pretty_generate(registry))
      updated, = run_watch(root, previous: File.join(output, 'snapshot.json'))
      assert(updated['notification']['notify'] && updated['notification']['continuity'] == 'scope_changed')
      assert(updated.dig('snapshot', 'observation', 'workarounds', 'IOS-15', 'disposition_note') == entry['disposition_note'])
    end
  end

  test('workaround recheck state changes produce an identifiable watch delta') do
    old = Maintenance::Watch.snapshot({}, { 'workarounds' => { 'IOS-01' => { 'recheck_state' => 'review_required' } } })
    current = Maintenance::Watch.snapshot({}, { 'workarounds' => { 'IOS-01' => { 'recheck_state' => 'release_review_due' } } })
    change = Maintenance::Watch.compare(current, old, continuity: 'restored')['changes'].first
    assert(change['kind'] == 'workaround_review_changed' && change['field'] == 'workarounds.IOS-01.recheck_state')
  end

  def self.run
    failures = 0
    @tests.each do |name, block|
      block.call; puts 'PASS ' + name
    rescue StandardError => error
      failures += 1; warn 'FAIL ' + name + ': ' + error.message; warn error.backtrace.first(4).join("\n")
    end
    puts "#{@tests.size} watch contracts, #{failures} failures"
    exit(failures.zero? ? 0 : 1)
  end
end
WatchTest.run if $PROGRAM_NAME == __FILE__
