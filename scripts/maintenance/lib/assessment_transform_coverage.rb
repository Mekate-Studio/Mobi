# frozen_string_literal: true

require_relative 'assessment_android_transform'
require_relative 'assessment_toolchain_binding'

module Maintenance
  module AssessmentTransformCoverage
    PHASES = %w[cold warm missing].freeze
    GRADLE = '9.8.1'
    GRADLE_CORE = 'd39fddf7b5693deefa42dc6e1ed0584cc5f1737847d2ea2ea440c504c9e6e025'
    ARTIFACT = 'fixture.aar'
    ACTION = 'MobiFixtureExtract'
    MEMBER = 'jni/arm64-v8a/mobi-fixture.bin'
    AAR_SHA = '2638a30f8bf542adad856a76f0da6fbc0a45d2f5e47fa4e4244487fd0d89f175'
    WORKSPACE = %r{\Acaches/9\.8\.1/transforms/([a-f0-9]{32})/transformed/selected\.bin\z}
    IDENTIFY = 'org.gradle.api.internal.artifacts.transform.AbstractTransformExecution$DefaultIdentifyTransformExecutionProgressDetails'
    WORK = 'org.gradle.internal.execution.steps.ExecuteWorkBuildOperationFiringStep$ExecuteWorkDetails'
    ORIGIN = 'org.gradle.internal.execution.steps.IdentityCacheStep$DefaultExecuteDeferredWorkProgressDetails'
    ACTION_START = 'org.gradle.operations.dependencies.transforms.ExecuteTransformActionBuildOperationType$1'
    MAX_TRACE = 2 * 1024 * 1024
    LOOPBACK_POLICY = "(version 1)\n(allow default)\n(deny network-outbound)\n(allow network-outbound (remote ip \"localhost:*\"))\n"
    module_function

    def one(rows, reason)
      raise Failure, reason unless rows.one?

      rows.first
    end

    def operation_end(events, operation)
      ended = one(events.select { |line| line['id'] == operation.fetch('id') && line.key?('endTime') }, 'transform_operation_end_missing_or_ambiguous')
      unless operation['startTime'].is_a?(Integer) && ended['endTime'].is_a?(Integer) && ended['endTime'] >= operation['startTime'] && !ended['failure']
        raise Failure, 'transform_operation_did_not_finish_cleanly'
      end
      ended
    end

    def ancestor?(starts, operation, target)
      parent = operation['parentId']
      16.times do
        return true if parent == target
        return false unless (entry = starts[parent])

        parent = entry['parentId']
      end
      false
    end

    def events_for(events, selected)
      id = WORKSPACE.match(selected)&.[](1)
      raise Failure, 'transform_selected_workspace_invalid' unless id

      identify = one(events.select do |row|
        row['detailsClassName'] == IDENTIFY && row.dig('details', 'artifactName') == ARTIFACT && row.dig('details', 'transformActionClass') == ACTION
      end, 'transform_identity_missing_or_ambiguous')
      unless identify.dig('details', 'identity') == id && identify.dig('details', 'fromAttributes', 'artifactType') == 'aar' &&
             identify.dig('details', 'toAttributes', 'artifactType') == 'mobi-transform-bytes'
        raise Failure, 'transform_identity_does_not_match_selected_workspace'
      end

      running = events.select { |row| row.key?('startTime') }
      starts = running.to_h { |row| [row.fetch('id'), row] }
      raise Failure, 'transform_operation_ids_ambiguous' unless starts.size == running.size

      chain = one(running.select { |row| row.values_at('displayName', 'parentId') == ["Execute transform chain: #{ARTIFACT}", identify['id']] },
        'transform_chain_missing_or_ambiguous')
      work = one(running.select do |row|
        row['detailsClassName'] == WORK && row['parentId'] == chain['id'] && row.dig('details', 'identity') == id && row.dig('details', 'workType') == 'TRANSFORM'
      end, 'transform_work_missing_or_ambiguous')
      origin = one(events.select do |row|
        row['detailsClassName'] == ORIGIN && row['id'] == chain['id'] && row.dig('details', 'workType') == 'TRANSFORM' && row.dig('details', 'identity') == id
      end, 'transform_origin_missing_or_ambiguous').fetch('details')
      origin = origin.slice('originBuildInvocationId', 'originBuildCacheKeyBytes', 'originExecutionTime')
      unless origin['originBuildInvocationId'].to_s.match?(/\A[a-z0-9]{12,64}\z/) &&
             origin['originBuildCacheKeyBytes'].to_s.match?(/\A[A-Za-z0-9+\/]{22}==\z/) &&
             origin['originExecutionTime'].is_a?(Integer) && origin['originExecutionTime'] >= 0
        raise Failure, 'transform_origin_invalid'
      end

      operation_end(events, chain)
      result = operation_end(events, work).fetch('result')
      actions = running.select { |row| row['detailsClassName'] == ACTION_START }
      named = actions.select { |row| row['displayName'] == "#{ACTION} #{ARTIFACT}" }
      joined = actions.select { |row| ancestor?(starts, row, work['id']) }
      raise Failure, 'transform_action_not_bound_to_work' unless named == joined

      joined.each { |action| operation_end(events, action) }
      { 'identity' => id, 'origin' => origin, 'work_result' => result, 'action_count' => joined.size }
    end

    def classify(selection, before, after, events, previous: nil)
      return { 'state' => 'incomplete', 'reason' => 'transform_telemetry_missing' } unless events

      details = events_for(events, selection.fetch('selected'))
      actions = details.fetch('action_count')
      result = details.fetch('work_result')
      origin = details.fetch('origin')
      workspace = details.fetch('identity')
      witness = after.fetch('action_witness')
      status = result['skipMessage']
      if previous.nil? && !before.fetch('workspaces').include?(workspace) && before['action_witness'] == [] &&
         status.nil? && actions == 1 && witness == ['executed'] && result['cachingDisabledReasonCategory'] == 'BUILD_CACHE_DISABLED'
        return details.merge('state' => 'executed')
      end
      if previous&.fetch('state') == 'executed' && origin == previous['origin'] && workspace == previous['identity'] &&
         before == after && before.fetch('workspaces').include?(workspace) && witness == ['executed'] && actions.zero? &&
         status == 'UP-TO-DATE' && result.slice(*origin.keys) == origin
        return details.merge('state' => 'cache_hit', 'cache_scope' => 'local_immutable_transform_workspace')
      end

      { 'state' => 'incomplete', 'reason' => 'transform_execution_or_cache_evidence_contradictory' }
    rescue Failure, KeyError, TypeError, NoMethodError => error
      { 'state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'transform_telemetry_invalid' }
    end

    class Evidence
      attr_reader :references

      def initialize(directory)
        @directory = directory
        @references = {}
      end

      def read(relative, limit: MAX_TRACE)
        path = File.join(@directory, relative)
        unless File.file?(path) && File.realpath(path) == path && File.size(path).between?(1, limit)
          raise Failure, "Missing or oversized Android transform evidence #{relative}"
        end
        bytes = File.binread(path, limit + 1)
        raise Failure, "Android transform evidence changed during read #{relative}" if bytes.bytesize > limit

        @references[relative] = identity(bytes)
        bytes
      end

      def json(relative, **bounds)
        JSON.parse(read(relative, **bounds))
      end

      def present?(relative)
        File.exist?(File.join(@directory, relative)) || File.symlink?(File.join(@directory, relative))
      end

      def identity(bytes)
        { 'sha256' => Digest::SHA256.hexdigest(bytes), 'bytes' => bytes.bytesize }
      end
    end

    def fixture(evidence, directory)
      raw = evidence.read('fixture/' + ARTIFACT, limit: 8192)
      raise Failure, 'Controlled fixture input changed' unless Digest::SHA256.hexdigest(raw) == AAR_SHA

      bytes, _, status = Open3.capture3('/usr/bin/unzip', '-p', File.join(directory, 'fixture', ARTIFACT), MEMBER, binmode: true)
      raise Failure, 'Controlled fixture member unavailable' unless status.success? && bytes.bytesize.between?(1, 4096)

      input = evidence.identity(raw)
      output = evidence.identity(bytes)
      phases = {}; prior = nil; traces = {}; summary = {}
      PHASES.each do |name|
        base = 'runs/' + name
        command = evidence.json(base + '/command.json')
        selection = evidence.json(base + '/selection.json')
        after = evidence.json(base + '/after.json')
        log = evidence.read(base + '/gradle.log')
        trace = base + '/operations-log.txt'
        events = evidence.present?(trace) ? evidence.read(trace).lines.map { |line| JSON.parse(line) } : nil
        before = command.fetch('before')
        selected = selection.fetch('selected')
        unless command.values_at('phase', 'exit', 'telemetry_requested', 'log_sha256') == [name, 0, name != 'missing', Digest::SHA256.hexdigest(log)] &&
               command['pid'].is_a?(Integer) && command['pid'].positive? && command['finished_ns'] > command['started_ns'] &&
               (!prior || before == prior.fetch('after') && prior['pid'] != command['pid'] && prior['finished_ns'] <= command['started_ns']) &&
               log.include?('BUILD SUCCESSFUL') && selection.values_at('gradle', 'gradle_core_sha256', 'offline', 'build_cache', 'input', 'output') ==
                 [GRADLE, GRADLE_CORE, true, false, input, output] && selected.match?(WORKSPACE) &&
               after.values_at('selected', 'output_sha256', 'output_bytes') == [selected, output['sha256'], output['bytes']] &&
               after.fetch('workspaces').include?(WORKSPACE.match(selected)[1])
          raise Failure, 'Controlled transform phase, selected bytes or tool identity changed'
        end

        prior = command.merge('after' => after)
        traces[name] = events
        phases[name] = [selection, before, after]
        summary[name] = classify(selection, before, after, events, previous: summary['cold'])
      end

      selected = phases.fetch('warm').first.fetch('selected')
      output_path = 'fixture-gradle/' + selected
      raw_output = evidence.read(output_path, limit: 4096)
      metadata = evidence.read(File.join(File.dirname(File.dirname(output_path)), 'results.bin'), limit: 256)
      last = phases.fetch('missing').last
      unless evidence.identity(raw_output) == output && metadata == "o/selected.bin\n".b &&
             last.values_at('results_sha256', 'results_bytes') == [Digest::SHA256.hexdigest(metadata), metadata.bytesize] &&
             last == phases.fetch('warm').last && summary.values.map { |row| row['state'] } == %w[executed cache_hit incomplete] &&
             summary.dig('missing', 'reason') == 'transform_telemetry_missing'
        raise Failure, 'Controlled transform fixture did not prove all three states'
      end

      warm_trace = traces.fetch('warm')
      removed_identity = warm_trace.reject { |row| row['detailsClassName'] == IDENTIFY }
      changed_cache = warm_trace.map do |row|
        row.dig('result', 'skipMessage') == 'UP-TO-DATE' ? row.merge('result' => row['result'].merge('skipMessage' => nil)) : row
      end
      controls = { 'dropped_identify' => removed_identity, 'contradictory_work_result' => changed_cache }.transform_values do |events|
        classify(*phases.fetch('warm'), events, previous: summary.fetch('cold'))
      end
      raise Failure, 'Invalid transform telemetry was credited' unless controls.values.all? { |row| row['state'] == 'incomplete' }

      { 'input' => input, 'output' => output, 'phases' => summary, 'controls' => controls }
    end

    def app(evidence, directory, attempt: nil, verify_files: false)
      outcome = evidence.json(attempt ? "attempts/#{attempt}/result.json" : 'app-mirror-result.json')
      log = evidence.read(attempt ? "attempts/#{attempt}/android-debug.log" : 'android-debug-mirror.log')
      unless log.match?(%r{Running Kotlin Toolchain attempt \d+/\d+: \./kotlin build -m android-app -p android -v debug})
        raise Failure, 'Adopted Android Debug command is not bound'
      end

      result = { 'state' => 'incomplete', 'command' => 'scripts/ci/run_job.sh android-build-debug', 'exit' => outcome.fetch('exit') }
      unless result['exit'] == 0
        reason = outcome['local_requests'] == AssessmentPublicationQueue::ASSESSMENT_REQUESTS ? 'local_maven_request_limit' : 'adopted_android_debug_failed'
        return result.merge('reason' => reason)
      end

      relative = Dir.glob('app-gradle/mobi-delegated-evidence/*.json', base: directory).sort
      raise Failure, 'Delegated Android evidence count out of bounds' unless relative.size.between?(1, 16)

      packets = relative.map do |path|
        raw = evidence.read(path, limit: 32 * 1024 * 1024)
        { 'data' => JSON.parse(raw), 'raw_sha256' => Digest::SHA256.hexdigest(raw) }
      end
      selected = one(packets.select { |packet| packet.dig('data', 'generated_task') == AssessmentAndroidTransform::BUILD }, 'Adopted Android Debug producer missing or ambiguous')
      raise Failure, 'Adopted Android Debug used another Gradle version' unless selected.dig('data', 'gradle') == GRADLE

      transform = AssessmentAndroidTransform.derive(packets)
      state = transform['state'] == 'selected_transform_member_matches' ? 'passed' : 'incomplete'
      if state == 'passed' && verify_files
        transform['verified_files'] = app_transform_files(evidence, selected.fetch('data').fetch('maplibre_native_transform'))
      end
      result.merge('state' => state, 'transform' => transform,
        'observer' => selected.dig('data', 'jetifier_conditions', 'transforms')&.slice('state', 'reason', 'planned_count', 'identified_count', 'action_count'))
    end

    def app_transform_files(evidence, row)
      {
        'input' => ['toolchain-home', '{home}', row.fetch('input').fetch('identity')],
        'output' => ['app-gradle', '{gradle-home}', row.fetch('output').fetch('after')],
        'merged' => ['checkout', '{work}', row.fetch('merged').fetch('identity')]
      }.to_h do |name, (directory, token, identity)|
        reference = row.fetch(name).fetch('path')
        raise Failure, 'Unexpected Android transform file root' unless reference.start_with?(token + '/')

        file = directory + reference.delete_prefix(token)
        observed = evidence.identity(evidence.read(file, limit: identity.fetch('bytes')))
        unless observed == identity.slice('bytes', 'sha256')
          raise Failure, 'Android transform bytes changed after the delegated build'
        end
        [name, observed]
      end
    end

    def retained_android(source, path)
      path = File.realpath(path)
      root = File.expand_path('../../../..', path)
      report, file, seal = AssessmentPacket.read(root, path)
      unless AssessmentPacket.verify(root, path)['state'] == 'packet_verified' && report.dig('inventory', 'baseline', 'toolchain') == '0.14.1'
        raise Failure, 'Retained Android release assessment is unverified'
      end
      row = one(report.fetch('assessments').select { |entry| entry['assessment_started'] && entry['component'] == 'kotlin' && entry.dig('release', 'version') == '2.5.0' },
        'Exact retained Android candidate is unavailable')
      qualification = row.fetch('stages').fetch('qualification')
      unless qualification.values_at('candidate', 'executor_state') == %w[passed checks_passed] && qualification['run_id'].to_s.match?(/\A[0-9a-f]{32}\z/)
        raise Failure, 'Retained Android native candidate did not pass'
      end

      directory = File.dirname(file)
      original = Source.new(root)
      edits = AssessmentPacket.candidate_patch!(original, directory, row)
      effective = original.files.merge(edits.to_h { |edit| [edit['path'], original.files.fetch(edit['path']).merge('sha256' => edit['after_sha256'])] })
      includes = ->(name, _) { name.match?(%r{\A(?:android-app/|shared-[^/]+/|project\.yaml\z|kotlin(?:\.bat)?\z|scripts/ci/delegated_kotlin\.rb\z)}) }
      unless effective.select(&includes) == source.files.select(&includes)
        raise Failure, 'Retained Android app or launcher source differs from the adopted checkout'
      end

      prefix = "native/#{qualification.fetch('run_id')}/steps/candidate-toolchain-mobile/"
      files = row.fetch('stages').fetch('evidence').fetch('files')
      records = %w[evidence.json delegated-graphs.json].to_h do |name|
        relative = prefix + name
        body = File.join(directory, relative)
        AssessmentPacket.reference!(body, files.fetch(relative))
        [name, JSON.parse(File.read(body))]
      end
      evidence = records.fetch('evidence.json')
      debug = one(evidence.fetch('commands').select { |command| command['check'] == 'android-build-debug' }, 'Retained Android Debug command is missing')
      packets = records.fetch('delegated-graphs.json')
      build = one(packets.select { |packet| packet.dig('data', 'generated_task') == AssessmentAndroidTransform::BUILD }, 'Retained Android delegated launch is missing')
      transform = AssessmentAndroidTransform.derive(packets)
      unless evidence.values_at('phase', 'toolchain_version') == %w[candidate 0.14.1] && debug['exit'] == 0 && build.dig('data', 'gradle') == GRADLE &&
             transform['state'] == 'selected_transform_member_matches'
        raise Failure, 'Retained Android transform is unverified or belongs to another tuple'
      end

      { 'state' => 'verified_retained', 'report' => file, 'packet_sha256' => seal, 'native_run_id' => qualification['run_id'],
        'applied_android_source_sha256' => Maintenance.digest(effective.select(&includes)),
        'gradle' => GRADLE, 'toolchain' => '0.14.1', 'transform' => transform,
        'observer' => build.dig('data', 'jetifier_conditions', 'transforms')&.slice('state', 'reason', 'planned_count', 'identified_count', 'action_count') }
    end

    def budget(evidence)
      raise Failure, 'Android transform rehearsal network policy changed' unless evidence.read('loopback.sb', limit: 4096) == LOOPBACK_POLICY

      rows = evidence.read('loopback-maven.jsonl').lines.map { |line| JSON.parse(line) }
      outcome = evidence.json('app-mirror-result.json')
      request_limit = AssessmentPublicationQueue::ASSESSMENT_REQUESTS
      byte_limit = AssessmentPublicationQueue::ASSESSMENT_BYTES
      valid = rows.all? do |row|
        %w[GET HEAD].include?(row['method']) && [200, 404, 429].include?(row['status']) && row['bytes'].is_a?(Integer) &&
          row['bytes'].between?(0, 64 * 1024 * 1024) && (row.values_at('method', 'status') == ['GET', 200] || row['bytes'].zero?) &&
          row['path'].to_s.match?(%r{\A[a-zA-Z0-9_./+\-]+\z}) && (row['path'].split('/') & %w[. ..]).empty?
      end
      raise Failure, 'Invalid Android rehearsal request ledger' unless rows.size <= request_limit && valid
      bytes = rows.sum { |row| row.fetch('bytes') }
      unless bytes <= byte_limit && outcome.values_at('local_requests', 'local_bytes') == [rows.size, bytes]
        raise Failure, 'Android rehearsal provider budget changed or exhausted'
      end

      { 'requests' => rows.size, 'charged_bytes' => bytes, 'request_limit' => request_limit, 'byte_limit' => byte_limit,
        'external_provider_requests' => 0, 'transport' => 'loopback_only_seeded_maven' }
    end

    def packet(root, path, retained: nil, verify_only: false)
      directory = File.realpath(File.expand_path(path, root))
      unless directory.start_with?(File.join(File.realpath(root), '.maintenance') + '/')
        raise Failure, 'Android transform rehearsal evidence must be inside the owned maintenance store'
      end

      source = Source.new(File.join(directory, 'checkout'))
      toolchain, pin = AssessmentToolchainBinding.baseline_pin(source)
      raise Failure, 'Android transform rehearsal requires adopted Toolchain 0.14.1' unless toolchain == '0.14.1'

      evidence = Evidence.new(directory)
      %w[build.gradle settings.gradle].each do |name|
        expected = File.join(root, 'scripts', 'maintenance', 'fixtures', 'android-transform', name)
        raise Failure, 'Controlled transform fixture source changed' unless evidence.read('fixture/' + name) == File.binread(expected)
      end
      fixture_result = fixture(evidence, directory)
      app_result = app(evidence, directory)
      budget_result = budget(evidence)
      retained_result = retained_android(source, retained) if retained
      source.verify!
      git = source.git_identity
      packet = { 'schema' => 1, 'kind' => 'adopted_android_transform_rehearsal',
        'state' => app_result['state'] == 'passed' ? 'complete' : 'incomplete', 'git' => git,
        'run_id' => Maintenance.digest([git, evidence.references])[0, 32],
        'source_sha256' => Maintenance.digest(source.files), 'tuple' => { 'toolchain' => toolchain, 'gradle' => GRADLE, 'agp' => '9.3.1',
          'toolchain_archive_sha256' => pin.fetch('distribution_sha256'), 'gradle_core_sha256' => GRADLE_CORE },
        'fixture' => fixture_result, 'android_debug' => app_result, 'retained_android_debug' => retained_result, 'budget' => budget_result,
        'evidence' => evidence.references, 'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }
      sealed = packet.merge('packet_sha256' => Maintenance.digest(packet))
      report = File.join(directory, 'report.json')
      if verify_only || File.exist?(report)
        raise Failure, 'Android transform rehearsal packet changed' unless JSON.parse(DependencyPatch.input(report)) == sealed
      else
        RunStore.atomic(report, sealed)
      end
      sealed
    rescue ArgumentError, KeyError, TypeError, NoMethodError, SystemCallError, JSON::ParserError
      raise Failure, 'Malformed or missing Android transform rehearsal evidence'
    end
  end
end
