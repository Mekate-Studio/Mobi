# frozen_string_literal: true

require_relative 'dependency_patch'
require_relative 'assessment_bundle'

module Maintenance
  # Resolve one selected Swift package against retained local inputs before
  # preparing the application qualification patch.
  class AssessmentSwiftResolver
    FILE = 'swift-resolver-input.json'
    CHECKPOINT = 'swift-resolver-checkpoint.json'
    SPEC = 'swift-resolver-spec.json'
    CHECK = 'swift-resolver'
    LOCK = DependencySources::SWIFT_LOCK
    RESOLVED = 'resolved-lock.json'
    GITHUB_PACKAGE = %r{\Ahttps://github\.com/[\w.-]+/[\w.-]+\z}
    attr_reader :reference

    def self.retained_mobile_input(path)
      file = File.expand_path(path)
      owner = File.expand_path('../../../..', file)
      report, file, seal = AssessmentPacket.read(owner, file)
      rows = report.fetch('assessments').select { |row| row['assessment_started'] }
      row = rows.first
      resolution = row&.dig('stages', 'swift_resolution')
      unless !report['swift_mobile_rehearsal'] && report['rotation_fixture'] && report['swift_resolver_input'] &&
             report.fetch('operation_state') == 'assessment_packet_recorded' && rows.one? &&
             resolution&.dig('qualification', 'scope') == 'offline_xcode_package_resolution' &&
             resolution['qualification'] == row.dig('stages', 'qualification') &&
             AssessmentPacket.verify(owner, file).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Swift mobile rehearsal requires a verified controlled resolution packet'
      end

      references = report.values_at('rotation_fixture', 'swift_resolver_input', 'swift_solver_lock').map { |input| input.fetch('sha256') }
      binding = { 'report' => file, 'run_id' => report.fetch('run_id'), 'packet_sha256' => seal, 'fixture_sha256' => references[0],
        'resolver_sha256' => references[1], 'lock_sha256' => references[2], 'patch_sha256' => row.fetch('patch_sha256'),
        'component' => row.fetch('component'), 'selection' => resolution.fetch('selection') }
      directory = File.dirname(file)
      [binding, File.join(directory, 'rotation-fixture.json'), File.join(directory, FILE),
        JSON.parse(File.read(File.join(directory, 'swift-solver-lock.json'))).fetch('content')]
    end

    def self.local_package_environment(input, pins, config:, home:, temp:, developer: nil)
      archive = input.fetch('archive')
      AssessmentPacket.reference!(archive.fetch('path'), archive.fetch('sha256'))
      File.write(config, '')
      env = { 'HOME' => home, 'CFFIXED_USER_HOME' => home, 'TMPDIR' => temp,
        'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C', 'GIT_CONFIG_GLOBAL' => config, 'GIT_CONFIG_NOSYSTEM' => '1',
        'GIT_TERMINAL_PROMPT' => '0', 'GIT_ALLOW_PROTOCOL' => 'file' }
      env['DEVELOPER_DIR'] = developer if developer
      pins.each do |pin|
        mirror = input.fetch('mirrors').fetch(pin.fetch('identity'))
        remote = pin.fetch('location').delete_suffix('.git')
        raise Failure, 'Unsupported Swift package origin' unless remote.match?(GITHUB_PACKAGE)

        urls = [remote]
        urls << 'https://github.com/apple/swift-syntax' if remote == 'https://github.com/swiftlang/swift-syntax'
        urls.flat_map { |url| [url, url + '.git'] }.each do |url|
          local_git(env, 'config', '--file', config, '--add', "url.file://#{mirror}.insteadOf", url)
        end
        revision = pin.fetch('state').fetch('revision')
        unless revision.match?(DependencyPatch::COMMIT) && local_git(env, '-C', mirror, 'cat-file', '-t', revision).strip == 'commit'
          raise Failure, 'Swift mirror missing the selected commit'
        end
        next unless pin['identity'] == 'maplibre-gl-native-distribution'

        archive_manifest!(archive, local_git(env, '-C', mirror, 'show', "#{revision}:Package.swift"))
      end
      env
    end

    def self.archive_manifest!(archive, manifest)
      urls = manifest.scan(/url:\s*"(https:\/\/[^"]+\.zip)"/).flatten
      checksums = manifest.scan(/checksum:\s*"([0-9a-f]{64})"/).flatten
      unless urls.one? && File.basename(archive.fetch('path')) == urls.first.gsub(/[^a-zA-Z0-9]/, '_') &&
             checksums == [archive.fetch('sha256')]
        raise Failure, 'Pinned Swift binary archive does not match the retained package manifest'
      end

      { 'url' => urls.first, 'sha256' => archive.fetch('sha256') }
    end

    def self.locked_source_pins(bytes)
      pins = JSON.parse(bytes).fetch('pins')
      raise Failure, 'Unsupported Swift lock pin set' unless pins.is_a?(Array) && pins.size.between?(1, 64)

      selected = pins.to_h do |pin|
        identity, kind, location, state = pin.values_at('identity', 'kind', 'location', 'state')
        repository = location.to_s.delete_suffix('.git')
        version, revision = state.values_at('version', 'revision')
        unless identity.to_s.match?(/\A[\w][\w.-]*\z/) && kind == 'remoteSourceControl' && repository.match?(GITHUB_PACKAGE) &&
               version.to_s.match?(DependencyPatch::VERSION) && revision.to_s.match?(DependencyPatch::COMMIT)
          raise Failure, 'Unsupported Swift lock pin identity, repository or revision'
        end

        [identity, { 'repository' => repository, 'version' => version, 'revision' => revision }]
      end
      raise Failure, 'Duplicate Swift lock pin identity' unless selected.size == pins.size

      selected.sort.to_h
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError
      raise Failure, 'Malformed Swift lock pin set'
    end

    def self.local_git(env, *args)
      result, _diagnostics, status = Open3.capture3(env, '/usr/bin/git', *args, unsetenv_others: true)
      raise Failure, 'Retained Swift Git input unavailable' unless status.success?

      result
    end

    def self.capture(path, directory)
      bytes = DependencyPatch.input(path)
      File.binwrite(File.join(directory, FILE), bytes)
      new(directory, { 'file' => FILE, 'sha256' => Digest::SHA256.hexdigest(bytes) })
    end

    def initialize(directory, reference)
      raise Failure, 'Unsafe Swift resolver input reference' unless reference['file'] == FILE

      file = File.join(directory, FILE)
      AssessmentPacket.reference!(file, reference.fetch('sha256'))
      @input = JSON.parse(DependencyPatch.input(file))
      mirrors, archive = @input.values_at('mirrors', 'archive')
      unless @input['schema'] == 1 && mirrors.is_a?(Hash) && mirrors.size.between?(1, 64) &&
             mirrors.all? { |name, path| name.match?(/\A[\w.-]+\z/) && Pathname.new(path).absolute? && File.realpath(path) == path && File.directory?(path) } &&
             archive.is_a?(Hash) && archive['path'].is_a?(String) && Pathname.new(archive['path']).absolute? &&
             File.realpath(archive['path']) == archive['path']
        raise Failure, 'Invalid retained Swift resolver inputs'
      end
      AssessmentPacket.reference!(archive.fetch('path'), archive.fetch('sha256'))
      @directory, @reference = directory, reference
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError, ArgumentError, Errno::ENOENT
      raise Failure, 'Invalid retained Swift resolver inputs'
    end

    def solve(source, selection, run_id:, deadline:)
      identity, baseline, version, revision = selection.values_at('identity', 'baseline', 'version', 'revision')
      raise Failure, 'Swift resolution requires a verified candidate commit' unless revision.to_s.match?(DependencyPatch::COMMIT)

      rows = DependencyPatch.assessed_swift_rows(source, identity, baseline)
      declarations = DependencyPatch.swift_manifests(source, rows, { "pointfreeco/#{identity}" => { 'version' => version } })
      manifest = declarations.find { |edit| edit.fetch('path').end_with?('/Package.swift') }
      raise Failure, 'Swift resolution requires one candidate manifest' unless manifest

      pins = JSON.parse(File.read(File.join(source.root, LOCK))).fetch('pins')
      unless pins.map { |pin| pin.fetch('identity') }.sort == @input.fetch('mirrors').keys.sort
        raise Failure, 'Swift resolver mirrors must cover the committed lock'
      end
      spec = @input.merge('selection' => selection, 'manifest' => manifest.fetch('path'),
        'lock_sha256' => source.files.fetch(LOCK).fetch('sha256'),
        'declarations' => declarations.to_h { |edit| [edit.fetch('path'), edit.slice('before_sha256', 'after_sha256')] })
      spec_path = File.join(@directory, SPEC)
      if File.exist?(spec_path) || File.symlink?(spec_path)
        raise Failure, 'Interrupted Swift resolver specification changed' unless JSON.parse(DependencyPatch.input(spec_path)) == spec
      else
        RunStore.atomic(spec_path, spec)
      end

      root = source.root
      check = File.join(root, 'scripts/maintenance/assessment_swift_resolver_check.rb')
      adapter = Struct.new(:plan, :code_files).new(
        { 'schema' => 1, 'id' => CHECK, 'scope' => 'offline_xcode_package_resolution',
          'resource_types' => %w[filesystem process-group], 'phase_workspace_retention' => 'evidence_only',
          'baseline_checkpoint' => true, 'missing_capabilities' => %w[app_qualification live_release_assessment],
          'edits' => declarations, 'checks' => [{ 'id' => CHECK, 'required' => true, 'timeout_seconds' => 180,
            'argv' => [File.realpath(RbConfig.ruby), check, '{source}', '{output}', spec_path] }] },
        [__FILE__, check, spec_path, File.join(@directory, FILE), @input.dig('archive', 'path'), '/usr/bin/xcodebuild'])
      store = RunStore.new(File.join(root, '.maintenance', 'runs-release-assessment'))
      checkpoint = AssessmentNativeCheckpoint.new(File.join(@directory, CHECKPOINT), run_id: run_id, checkpoint_baseline: true)
      qualification, cleanup = AssessmentQualification.local_pair(source, adapter, store, deadline: deadline, native_checkpoint: checkpoint)
      raise Failure, 'Xcode Swift resolution did not pass; inspect resolver check receipts' unless qualification['state'] == 'complete' && cleanup['state'] == 'complete'

      bundle = AssessmentBundle.export(root, @directory, qualification)
      raise Failure, 'Swift resolver evidence could not be retained' unless bundle['state'] == 'complete'

      lock = bundle.fetch('files').keys.find { |path| path.end_with?("/candidate-#{CHECK}/#{RESOLVED}") }
      raise Failure, 'Candidate Swift resolver lock unavailable' unless lock

      [File.binread(File.join(@directory, lock)), { 'state' => 'complete', 'selection' => selection,
        'qualification' => qualification, 'cleanup' => cleanup, 'evidence' => bundle, 'lock_file' => lock }]
    rescue JSON::ParserError, KeyError, TypeError
      raise Failure, 'Malformed Swift resolver specification or lock'
    end
  end
end
