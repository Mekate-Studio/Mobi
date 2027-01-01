# frozen_string_literal: true

require_relative 'assessment_packet'

module Maintenance
  module AssessmentMetroArchives
    FILES = {
      'compiler' => 'jar', 'runtime' => 'jar', 'runtime-jvm' => 'jar',
      'runtime-iosarm64' => 'klib', 'runtime-iossimulatorarm64' => 'klib'
    }.freeze
    RUNTIMES = { 'android' => ['runtime-jvm', 'classpath'], 'iosSimulatorArm64' => ['runtime-iossimulatorarm64', 'library'] }.freeze
    CHECKS = %w[android-test android-build-debug ios-test ios-build-debug].freeze
    KOTLIN = '2.5.0'
    module_function

    def collect(http, history)
      history.fetch('releases').to_h do |version, release|
        root = metadata(http, 'runtime', version)
        archives = FILES.to_h do |artifact, extension|
          module_data = artifact == 'runtime' ? root : metadata(http, artifact, version)
          forward!(root, artifact, version) if artifact.start_with?('runtime-')
          [artifact, archive(http, module_data, artifact, version, extension)]
        end
        [version, { 'release_url' => release.fetch('publication').fetch('url'), 'tag' => release.fetch('tag'),
          'release_commit' => release.fetch('commit'), 'archives' => archives }]
      end
    end

    def artifact_url(artifact, version, extension)
      [AssessmentMetroHistory::REGISTRY, AssessmentMetroHistory::GROUP.tr('.', '/'), artifact,
        version, filename(artifact, version, extension)].join('/')
    end

    def filename(artifact, version, extension)
      "#{artifact}-#{version}.#{extension}"
    end

    def metadata(http, artifact, version)
      url = artifact_url(artifact, version, 'module')
      body = http.get(url, max_bytes: 256 * 1024, json: false)
      data = JSON.parse(body)
      component = data.fetch('component')
      platform = artifact.start_with?('runtime-')
      identity = [AssessmentMetroHistory::GROUP, platform ? 'runtime' : artifact, version]
      backlink = "../../runtime/#{version}/runtime-#{version}.module" if platform
      variants = data.fetch('variants')
      unless data['formatVersion'] == '1.1' && component.values_at('group', 'module', 'version', 'url') == [*identity, backlink] &&
             component.dig('attributes', 'org.gradle.status') == 'release' && variants.is_a?(Array) && variants.size.between?(1, 150) &&
             variants.all? { |variant| variant.is_a?(Hash) && variant['name'].is_a?(String) } &&
             variants.map { |variant| variant.fetch('name') }.uniq.size == variants.size
        raise Failure, 'historical_metro_module_identity_mismatch'
      end
      { 'url' => url, 'sha256' => Digest::SHA256.hexdigest(body), 'variants' => variants }
    end

    def forward!(root, artifact, version)
      refs = root.fetch('variants').filter_map { |variant| variant['available-at'] if variant.dig('available-at', 'module') == artifact }
      expected = { 'group' => AssessmentMetroHistory::GROUP, 'module' => artifact, 'version' => version,
        'url' => "../../#{artifact}/#{version}/#{filename(artifact, version, 'module')}" }
      raise Failure, 'historical_metro_runtime_variant_unbound' unless refs.uniq == [expected]
    end

    def archive_spec(metadata, artifact, version, extension)
      name = filename(artifact, version, extension)
      files = metadata.fetch('variants').flat_map { |variant| variant.fetch('files', []) }.select { |file| file.fetch('url') == name }
      size, checksum = files.uniq.one? ? files.first.values_at('size', 'sha256') : []
      unless size.is_a?(Integer) && size.between?(4, AssessmentHTTP::MAX_BYTES) && checksum.to_s.match?(AssessmentPacket::SHA)
        raise Failure, 'historical_metro_archive_checksum_unbound'
      end

      { 'coordinate' => [AssessmentMetroHistory::GROUP, artifact, version].join(':'), 'url' => artifact_url(artifact, version, extension),
        'bytes' => size, 'sha256' => checksum, 'module' => metadata.slice('url', 'sha256') }
    end

    def archive(http, metadata, artifact, version, extension)
      spec = archive_spec(metadata, artifact, version, extension)
      size, checksum = spec.values_at('bytes', 'sha256')
      body = http.get(spec.fetch('url'), max_bytes: size, json: false)
      unless body.bytesize == size && Digest::SHA256.hexdigest(body) == checksum && body.start_with?("PK\x03\x04".b)
        raise Failure, 'historical_metro_archive_bytes_mismatch'
      end
      spec
    end

    def retained_mobi(source, path, now:)
      file = File.expand_path(path, source.root)
      root = File.expand_path('../../../..', file)
      report, file, seal = AssessmentPacket.read(root, file)
      rows = report.fetch('assessments').select { |row| row['assessment_started'] }
      row = rows.first
      qualification = row&.dig('stages', 'qualification')
      unless report['git'] == source.git_identity && report['state'] == 'complete' && report.dig('selection', 'kotlin_rehearsal') &&
             report.dig('inventory', 'baseline', 'metro') == AssessmentMetroHistory::VERSIONS.last && rows.one? &&
             row.values_at('component', 'baseline') == %w[kotlin 2.5.0-RC] && row.dig('release', 'version') == KOTLIN &&
             qualification&.values_at('state', 'executor_state', 'baseline', 'candidate') == %w[complete checks_passed passed passed] &&
             row.dig('stages', 'cleanup', 'result') == 'cleaned' &&
             AssessmentPacket.verify(root, file, now: now).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Metro requires the verified retained Mobi Kotlin qualification packet'
      end

      directory = File.dirname(file)
      patch = AssessmentPacket.candidate_patch!(Source.new(root), directory, row)
      unless !patch.empty? && patch.all? { |edit| source.files.dig(edit.fetch('path'), 'sha256') == edit.fetch('after_sha256') }
        raise Failure, 'Retained Kotlin candidate patch differs from the adopted Mobi manifests'
      end
      native = qualification.fetch('run_id')
      files = row.fetch('stages').fetch('evidence').fetch('files')
      prefix = "native/#{native}/steps/candidate-toolchain-mobile/"
      result = retained_json(directory, files, "native/#{native}/result.json")
      check = retained_json(directory, files, prefix + 'check.json')
      evidence = retained_json(directory, files, prefix + 'evidence.json')
      step = result.fetch('steps').select { |entry| entry.values_at('phase', 'check', 'status') == %w[candidate toolchain-mobile passed] }
      unless step.one? && step.first.dig('output_sha256', 'check.json') == files.fetch(prefix + 'check.json') &&
             check.values_at('phase', 'status', 'evidence_sha256') == ['candidate', 'passed', files.fetch(prefix + 'evidence.json')] &&
             CHECKS.all? { |name| evidence.fetch('commands').count { |command| command.values_at('check', 'exit', 'classification') == [name, 0, 'passed'] } == 1 }
        raise Failure, 'Retained Mobi Android and iOS checks did not pass'
      end
      classpaths, plugins = %w[compiler-classpaths selected-plugin-artifacts].map do |name|
        relative = name + '.json'
        unless evidence.fetch(name).values_at('file', 'sha256') == [relative, files.fetch(prefix + relative)]
          raise Failure, 'Retained Mobi Metro input reference changed'
        end
        retained_json(directory, files, prefix + relative)
      end
      metro = AssessmentMetroHistory::VERSIONS.last
      compiler_path = metro_path('compiler', metro)
      platforms = RUNTIMES.to_h do |platform, (runtime, role)|
        runtime_path = metro_path(runtime, metro)
        calls = classpaths.fetch('invocations').select do |call|
          call.values_at('platform', 'version') == [platform, KOTLIN] && call['plugins'].include?(compiler_path) &&
            call.fetch('library_inputs').any? { |input| input.values_at('role', 'path') == [role, runtime_path] }
        end
        raise Failure, 'Retained Mobi Metro compiler and runtime selection missing' if calls.empty?
        input = classpaths.fetch('inputs').fetch(runtime_path)
        raise Failure, 'Retained Mobi Metro runtime was not fingerprinted' unless input['state'] == 'fingerprinted' && input.dig('identity', 'kind') == 'file'

        [platform, { 'invocations' => calls.size, 'modules' => calls.map { |call| call.fetch('module') }.uniq.sort,
          'runtime' => runtime, 'runtime_identity' => input.fetch('identity').slice('bytes', 'sha256') }]
      end
      { 'source_packet' => { 'report' => file, 'run_id' => report.fetch('run_id'), 'packet_sha256' => seal },
        'state' => 'retained_mobi_checks_passed', 'metro' => metro, 'kotlin' => KOTLIN, 'phase' => 'candidate',
        'git' => report.fetch('git'), 'patch_sha256' => row.fetch('patch_sha256'), 'native_run_id' => native,
        'checks' => CHECKS, 'compiler_identity' => plugins.fetch(compiler_path).slice('bytes', 'sha256'), 'platforms' => platforms }
    rescue ArgumentError, KeyError, TypeError, NoMethodError, SystemCallError, JSON::ParserError
      raise Failure, 'Retained Mobi Metro qualification evidence is missing or malformed'
    end

    def metro_path(artifact, version)
      "{home}/Library/Caches/JetBrains/Kotlin/.m2.cache/dev/zacsweers/metro/#{artifact}/#{version}/#{filename(artifact, version, FILES.fetch(artifact))}"
    end

    def retained_json(directory, files, name)
      path = File.join(directory, name)
      AssessmentPacket.reference!(path, files.fetch(name))
      JSON.parse(DependencyPatch.input(path))
    end

    def bind_mobi!(mobi, archived)
      archives = archived.fetch(mobi.fetch('metro')).fetch('archives')
      compiler = archives.fetch('compiler').slice('bytes', 'sha256')
      runtimes_match = mobi.fetch('platforms').values.all? do |phase|
        phase.fetch('runtime_identity') == archives.fetch(phase.fetch('runtime')).slice('bytes', 'sha256')
      end
      unless mobi['compiler_identity'] == compiler && runtimes_match
        raise Failure, 'Retained Mobi Metro selected bytes differ from the publisher archives'
      end
      mobi.merge('state' => 'retained_mobi_checks_and_selected_archives_verified')
    end
  end
end
