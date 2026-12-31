# frozen_string_literal: true

require_relative 'lib/dependency_patch'
require_relative 'lib/assessment_bundler'
require_relative 'lib/assessment_actions'
require_relative 'lib/maintenance_queue'
require_relative 'lib/renovate_shadow'
require_relative 'dependencies'
require 'minitest/autorun'

class RenovateParityTest < Minitest::Test
  include Maintenance

  ROOT = File.expand_path('../..', __dir__)
  CONTROLLED_VERSION = '999.999.999'
  CONTROLLED_REVISION = 'f' * 40

  def setup
    @source = Source.new(ROOT)
    @inventory = AssessmentInventory.capture(@source)
  end

  def spec(manager, group, targets)
    { 'schema' => 1, 'source_sha256' => @inventory.fetch('source_sha256'), 'manager' => manager, 'group' => group,
      'targets' => targets }
  end

  def target(name, version = CONTROLLED_VERSION, **evidence)
    { name => { 'version' => version }.merge(evidence.transform_keys(&:to_s)) }
  end

  def read(path)
    File.read(File.join(ROOT, path))
  end

  def lock(path, text)
    { 'content' => text, 'before_sha256' => @source.files.fetch(path).fetch('sha256'),
      'sha256' => Digest::SHA256.hexdigest(text) }
  end

  def test_generic_maven_and_paired_coroutines
    component = 'com.slack.circuit:circuit-foundation'
    patch = DependencyPatch.prepare(@source, spec('regex', component, target(component)))
    edit = patch['edits'].first
    assert_equal 'android-app/module.yaml', edit.fetch('path')
    assert_equal read(edit['path']).sub(/#{component}:\S+/, "#{component}:#{CONTROLLED_VERSION}"), edit['content']
    assert_equal 0, patch['provider_requests']
    refute patch['adoption_authorized']

    rows = @inventory.fetch('dependency_occurrences').select { |row| row['group'] == 'kotlin-coroutines' }
    targets = rows.to_h { |row| [row.fetch('name'), { 'version' => CONTROLLED_VERSION }] }
    invalid = spec('regex', 'kotlin-coroutines', targets.slice(targets.keys.first))
    assert_raises(Failure) { DependencyPatch.prepare(@source, invalid) }
    edits = DependencyPatch.prepare(@source, spec('regex', 'kotlin-coroutines', targets)).fetch('edits')
    assert_equal rows.size, edits.sum { |row| row.fetch('content').scan(/kotlinx-coroutines-[\w-]+:#{CONTROLLED_VERSION}/).size }
    @source.verify!
  end

  def test_actions_and_container_preparation_stay_local
    actions = 'actions/checkout'
    inputs = @inventory.fetch('dependency_occurrences')
    distinct_workflows = inputs.select { |row| row['name'] == actions }.map { |row| row.fetch('file') }.uniq.sort
    changes = DependencyPatch.prepare(@source, spec('github-actions', 'github-actions', target(actions, 'v999-controlled'))).fetch('edits')
    assert_equal distinct_workflows, changes.map { |row| row.fetch('path') }
    assert changes.all? { |row| row.fetch('content').include?('actions/checkout@v999-controlled') }

    image = 'eclipse-temurin'
    docker = DependencyPatch.prepare(@source, spec('dockerfile', 'container-image', target(image, '999-controlled'))).fetch('edits').first
    assert_equal read('Dockerfile').sub(/^FROM eclipse-temurin:\S+/, 'FROM eclipse-temurin:999-controlled'), docker.fetch('content')
    assert_raises(Failure) { DependencyPatch.prepare(@source, spec('ruby-version', 'ruby-runtime', target('ruby'))) }
    @source.verify!
  end

  def test_controlled_action_checks_accept_ref_only_edits_and_reject_input_drift
    before = <<~YAML
      permissions:
        contents: read
      jobs:
        validate:
          runs-on: ubuntu-latest
          steps:
            - uses: actions/checkout@v7
              with:
                fetch-depth: 0
    YAML
    action = 'actions/checkout'
    baseline = { 'ref' => 'v7', 'inputs' => { 'fetch-depth' => false } }
    candidate = baseline.merge('ref' => CONTROLLED_REVISION)
    after = before.sub('actions/checkout@v7', "actions/checkout@#{CONTROLLED_REVISION}")
    expected = AssessmentActions.inspect_workflow(before, action, baseline)
    assert_equal expected, AssessmentActions.inspect_workflow(after, action, candidate)
    refute_equal expected, AssessmentActions.inspect_workflow(after.sub('contents: read', 'contents: write'), action, candidate)
    assert_raises(Failure) { AssessmentActions.inspect_workflow(after, action, candidate.merge('inputs' => {})) }
    assert_raises(Failure) { AssessmentActions.inspect_workflow(before, action, candidate) }
  end

  def test_swift_exact_manifest_and_lock_are_prepared_together
    name = 'pointfreeco/swift-clocks'
    path = DependencySources::SWIFT_LOCK
    data = JSON.parse(read(path))
    data.fetch('pins').find { |pin| pin['identity'] == 'swift-clocks' }['state'] =
      { 'version' => CONTROLLED_VERSION, 'revision' => CONTROLLED_REVISION }
    data['originHash'] = 'f' * 64
    contents = JSON.pretty_generate(data)
    selection = spec('swift', name, target(name, revision: CONTROLLED_REVISION))
    assert_raises(Failure) { DependencyPatch.prepare(@source, selection) }
    edits = DependencyPatch.prepare(@source, selection.merge('lock' => lock(path, contents))).fetch('edits')
    assert_equal ['ios-app/Dependencies/Package.swift', path], edits.map { |row| row.fetch('path') }
    assert_includes edits.first['content'], %(.package(url: "https://github.com/#{name}", exact: "#{CONTROLLED_VERSION}"))
    assert_equal contents, edits.last['content']

    baseline = @inventory.dig('baseline', 'clocks')
    rows = DependencyPatch.assessed_swift_rows(@source, 'swift-clocks', baseline)
    assert_equal [edits.first], DependencyPatch.swift_manifests(@source, rows, selection.fetch('targets'))
    release = { 'version' => CONTROLLED_VERSION }
    interval = { 'candidate_commit' => CONTROLLED_REVISION }
    assert_equal edits, AssessmentPatch.prepare(@source, 'clocks', baseline, release, interval, swift_lock: contents)
    assert_raises(Failure) { AssessmentPatch.prepare(@source, 'clocks', baseline, release, interval) }
    assert_raises(Failure) do
      AssessmentPatch.prepare(@source, 'clocks', baseline, release, { 'candidate_commit' => 'e' * 40 }, swift_lock: contents)
    end
    @source.verify!
  end

  def test_bundler_requires_a_bound_lock_and_preserves_manifest
    selection = spec('bundler', 'ruby-gems', target('fastlane'))
    edited_lock = read('Gemfile.lock').sub(/^    fastlane \([^)]+\)/, "    fastlane (#{CONTROLLED_VERSION})")
    patch = DependencyPatch.prepare(@source, selection.merge('lock' => lock('Gemfile.lock', edited_lock)))
    assert_equal ['Gemfile.lock'], patch.fetch('edits').map { |row| row['path'] }
    assert_raises(Failure) { DependencyPatch.prepare(@source, selection.merge('lock' => lock('Gemfile.lock', edited_lock.sub('  remote:', 'GIT')))) }
    assert_raises(Failure) { DependencyPatch.prepare(@source, selection.merge('source_sha256' => 'stale')) }
    @source.verify!
  end

  def test_swift_resolution_updates_the_project_and_manifest_exact_requirements
    identity = 'swift-composable-architecture'
    baseline = @inventory.dig('baseline', 'tca')
    name = "pointfreeco/#{identity}"
    rows = DependencyPatch.assessed_swift_rows(@source, identity, baseline)
    declarations = DependencyPatch.swift_manifests(@source, rows, target(name))
    manifest, project = declarations
    assert_equal %w[ios-app/Dependencies/Package.swift ios-app/module.xcodeproj/project.pbxproj], declarations.map { |edit| edit.fetch('path') }
    assert_equal read(manifest.fetch('path')), manifest.fetch('content').sub(%(exact: "#{CONTROLLED_VERSION}"), %(exact: "#{baseline}"))
    assert_equal read(project.fetch('path')), project.fetch('content').sub("version = #{CONTROLLED_VERSION};", "version = #{baseline};")
    @source.verify!
  end

  def test_bundler_resume_refuses_changed_local_gem_archives
    Dir.mktmpdir do |directory|
      directory = File.realpath(directory)
      cache = File.join(directory, AssessmentBundler::CACHE_DIR)
      Dir.mkdir(cache)
      archive = File.join(cache, 'fastlane-999.999.999.gem')
      File.write(archive, 'controlled archive bytes')
      input = { 'schema' => 1, 'ruby' => File.realpath(RbConfig.ruby), 'ruby_sha256' => Maintenance.file_sha(RbConfig.ruby),
        'archives' => { File.basename(archive) => Maintenance.file_sha(archive) } }
      path = File.join(directory, AssessmentBundler::INPUT_FILE)
      File.write(path, JSON.generate(input))
      reference = { 'file' => AssessmentBundler::INPUT_FILE, 'sha256' => Maintenance.file_sha(path) }
      assert_equal input, AssessmentBundler.load(directory, reference)
      File.write(archive, 'changed bytes')
      assert_raises(Failure) { AssessmentBundler.load(directory, reference) }
    end
  end

  def test_queue_exposes_followup_and_rechecks_when_version_or_source_changes
    queue = MaintenanceQueue.build(@source, inventory: @inventory)
    expected_groups = @inventory.fetch('dependency_occurrences').group_by { |row| row.fetch('group') }
    assert_equal expected_groups.transform_values { |rows| rows.map { |row| row.fetch('id') } },
      queue.fetch('source_groups').transform_values { |group| group.fetch('occurrence_ids') }
    opportunity = queue.fetch('opportunities').find { |row| row['id'] == 'nearby-return-value-checker' }
    assert_equal 'qualification_proposed', opportunity.fetch('review_state')
    refute queue['adoption_authorized']
    assert_includes MaintenanceQueue.markdown(queue), 'shouldRefresh'

    version_shift = @inventory.fetch('baseline').merge('kotlin' => CONTROLLED_VERSION)
    changed = MaintenanceQueue.build(@source, inventory: @inventory.merge('baseline' => version_shift))
    assert_equal 'recheck_required', changed.fetch('opportunities').first.fetch('review_state')
    modified = @source.files.merge(opportunity.fetch('source_files').keys.first => { 'sha256' => 'e' * 64 })
    view = Struct.new(:root, :files).new(ROOT, modified)
    assert_includes MaintenanceQueue.opportunities(view, @inventory.fetch('baseline'), tuple: false).first.fetch('blockers').first, 'changed_source'
  end

  def test_queue_routes_adopted_occurrences_without_adding_candidate_decisions
    expected_groups = {
      'general_maven' => %w[androidx.activity:activity-compose androidx.lifecycle:lifecycle-runtime-compose
        com.slack.circuit:circuit-foundation com.slack.circuit:circuit-test kotlin-coroutines org.maplibre.gl:android-sdk org.robolectric:robolectric],
      'direct_swift' => %w[point-free maplibre/maplibre-gl-native-distribution],
      'github_actions' => %w[github-actions],
      'bundler' => %w[ruby-gems],
      'runtime_selectors' => %w[java-runtime ruby-runtime runner-image],
      'container_image' => %w[container-image]
    }
    inputs = @inventory.fetch('dependency_occurrences')
    expected = expected_groups.transform_values do |groups|
      inputs.filter_map do |row|
        row.fetch('id') if groups.include?(row.fetch('group')) && row['name'] != 'pointfreeco/swift-composable-architecture'
      end
    end
    queue = MaintenanceQueue.build(@source, inventory: @inventory)
    routes = queue.fetch('review_routes')
    assert routes.values.all? { |route| route.fetch('occurrence_ids').any? }
    assert_equal expected, routes.transform_values { |route| route.fetch('occurrence_ids') }
    assert_equal %w[general_maven direct_swift github_actions bundler runtime_selectors],
      routes.select { |_, route| route.fetch('cadence') == 'monthly' }.keys
    assert_empty queue.fetch('candidate_decisions')
    refute queue.fetch('adoption_authorized')

    report = { 'run_id' => 'offline-queue-contract', 'assessments' => [] }
    watch_queue = MaintenanceQueue.build(@source, inventory: @inventory, report: report)
    assert_equal queue.merge('run_id' => report.fetch('run_id')), watch_queue
    assert_includes MaintenanceQueue.markdown(watch_queue), '### Maintainer review routes'
    refute_includes MaintenanceQueue.markdown(watch_queue.reject { |key, _| key == 'review_routes' }), '### Maintainer review routes'
  end

  def test_default_discovery_uses_the_same_declarations_and_preserves_evaluation_bindings
    discovery = Maintenance.discover(ROOT)
    assert_equal 'repository_declarations', discovery.fetch('discovery_source')
    assert_equal 'not_requested', discovery.fetch('release_discovery')
    assert_nil discovery.fetch('tools')
    assert_nil discovery.fetch('native_extraction')
    assert_equal @inventory.fetch('modules'), discovery.dig('adapters', 'kotlin', 'modules')
    assert_equal @inventory.fetch('dependency_occurrences'), discovery.fetch('dependency_occurrences')
    assert_equal @inventory.fetch('resolved_inputs'), discovery.fetch('resolved_inputs')
    declaration_ids = discovery.fetch('dependency_occurrences').map { |row| row.fetch('id') }
    assert_empty declaration_ids - discovery.fetch('components').map { |row| row.fetch('id') }
    result = Policy.new(discovery.fetch('policy')).evaluate(discovery, { 'schema' => 1, 'inventory_id' => discovery.fetch('id') })
    assert_equal 'incomplete', result.fetch('state')
    assert_includes result.fetch('missing_coverage'), 'native_selected_graph_unavailable'
    refute result.fetch('adoption_authorized')
  end

  def test_shadow_counts_occurrences_and_requires_identical_inputs
    counts = @inventory.fetch('dependency_occurrences')
    occurrence = counts.find { |row| row['manager'] == 'bundler' }
    dependency = { 'depName' => occurrence['name'], 'currentValue' => occurrence['version'], 'datasource' => occurrence['datasource'] }
    file = { 'file' => occurrence['file'], 'dependencies' => [dependency, dependency], 'lock_files' => [occurrence['lock_file']] }
    tool_file = { 'file' => 'scripts/maintenance/tools/package.json',
      'dependencies' => [{ 'depName' => 'renovate', 'currentValue' => '44.93.5', 'datasource' => 'npm' }],
      'lock_files' => ['scripts/maintenance/tools/package-lock.json'] }
    config = { 'dependencyDashboard' => true }
    historical_files = @source.files.merge('renovate.json' => { 'sha256' => 'a' * 64, 'executable' => false })
    baseline = { 'source' => { 'files' => historical_files },
      'tools' => { 'identity' => 'controlled-tool' },
      'native_extraction' => { 'managers' => { 'bundler' => [file], 'npm' => [tool_file] }, 'resolved_repository_config' => config,
        'resolved_repository_config_sha256' => Maintenance.digest(config) } }
    seal = -> { baseline['id'] = Maintenance.digest(baseline.reject { |key, _| key == 'id' }) }
    seal.call
    result = RenovateShadow.compare(@source, baseline)
    assert_equal 'declaration_gaps', result.fetch('state')
    assert_equal({ 'legacy' => 2, 'local' => 1, 'matched' => 1 }, result.dig('manager_counts', 'bundler'))
    assert_equal 1, result.fetch('missing_local').size
    assert_equal ['renovate'], result.fetch('retired_legacy').map { |row| row.fetch('name') }
    assert_equal 'identical_active_dependency_inputs', result.fetch('source_scope')
    historical_files['Gemfile'] = { 'sha256' => 'b' * 64, 'executable' => false }
    seal.call
    assert_raises(Failure) { RenovateShadow.compare(@source, baseline) }
  end
end
