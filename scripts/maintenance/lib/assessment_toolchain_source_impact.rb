# frozen_string_literal: true

require_relative 'assessment_toolchain_history'
require 'base64'
require 'yaml'

module Maintenance
  module AssessmentToolchainSourceImpact
    HISTORY = AssessmentToolchainHistory
    ANDROID = 'sources/amper-cli/src/org/jetbrains/amper/tasks/android/'
    PATHS = {
      'versions' => 'libs.versions.toml',
      'task_builder' => ANDROID + 'taskBuilderAndroid.kt',
      'launcher' => ANDROID + 'AndroidDelegatedGradleTask.kt',
      'installer' => ANDROID + 'InstallGradleDistributionTask.kt',
      'previous_launcher' => ANDROID + 'LastPhaseAndroidDelegatedGradleTask.kt',
      'plugin' => 'sources/android-integration/amper-android-gradle-plugin/src/org/jetbrains/amper/android/gradle/plugin.kt',
      'downloader' => 'sources/core/src/org/jetbrains/amper/core/downloader/downloader.kt'
    }.freeze
    STORAGE = 'toolchain-source-impact'
    LEDGER = 'provider-budget.json'
    MAX_BLOB_BYTES = 192 * 1024
    MAX_RESPONSE_BYTES = 384 * 1024
    BLOB_ROUTE = HISTORY::PUBLICATIONS::API + '/git/blobs/'
    MOBI_CALLS = {
      'debug_build' => ['scripts/ci/run_job.sh', %r{run_kotlin_with_logs\.sh build -m android-app -p android -v debug}],
      'fastlane_debug' => ['fastlane/Fastfile', /kotlin!\("build -m android-app -p android -v debug"\)/],
      'build_wrapper' => ['scripts/ci/run_kotlin_with_logs.sh', %r{ruby .*scripts/ci/delegated_kotlin\.rb}],
      'android_test' => ['scripts/dev/android_test.sh', %r{delegated_kotlin\.rb test -m .* -p android}],
      'android_bundle' => ['scripts/ci/build_android_aab.sh', %r{run_kotlin_with_logs\.sh package -m android-app}],
      'validation_maven_endpoint' => ['scripts/dev/validate.rb', /ENV_KEYS = %w\[.*\b(KOTLIN_DEFAULT_MAVEN_CENTRAL_URL)\]/],
      'gradle_pin' => ['scripts/ci/delegated_kotlin.rb', /^  VERSION = '([\d.]+)'$/],
      'archive_check' => ['scripts/ci/delegated_kotlin.rb', /sha\.hexdigest == SHA256/],
      'gradle_home_boundary' => ['scripts/ci/delegated_kotlin.rb', /mode 0700/],
      'gradle_url_override' => ['scripts/ci/delegated_kotlin.rb', /KOTLIN_TOOLCHAIN_GRADLE_DISTRIBUTION_URL' => URL/],
      'download_cache_key' => ['scripts/ci/delegated_kotlin.rb', /CACHE_KEY = Digest::SHA256\.hexdigest\(URL \+ 'V1'\)\[0, 10\]/],
      'android_product' => ['android-app/module.yaml', %r{^product: android/app$}],
      'compile_sdk' => ['android-app/module.yaml', /^    compileSdk: (\d+)$/],
      'target_sdk' => ['android-app/module.yaml', /^    targetSdk: (\d+)$/]
    }.freeze
    module_function

    def parent(path)
      file = File.expand_path(path)
      root = File.realpath(File.expand_path('../../../..', file))
      report, file, seal = AssessmentPacket.read(root, file)
      directory = File.dirname(file)
      initial = ledger(File.join(directory, 'evidence', LEDGER))
      deadline = Time.iso8601(initial.fetch('deadline_at'))
      unless report['selection'] == HISTORY::SELECTION && report.dig('toolchain_historical_interval', 'state') == 'complete' &&
             report['run_id'] == File.basename(directory) && AssessmentPacket.verify(root, file, now: [deadline, Time.now.utc].min)['state'] == 'packet_verified'
        raise Failure, 'Source impact requires a verified historical Toolchain packet'
      end

      [root, report, directory, seal, initial]
    end

    def ledger(path)
      value = JSON.parse(DependencyPatch.input(path))
      unless value['sha256'] == Maintenance.digest(value.reject { |key, _| key == 'sha256' })
        raise Failure, 'Toolchain source-impact provider budget changed'
      end
      value
    end

    def plan(report, directory, initial)
      retained = AssessmentToolchainCatalog::RetainedResponses.new(directory, initial)
      versions = report.fetch('toolchain_historical_interval').fetch('releases')
      trees = HISTORY::VERSIONS.to_h { |version| [version, HISTORY.tree(retained, versions.fetch(version).fetch('source').fetch('tree'))] }
      PATHS.to_h do |name, path|
        refs = trees.transform_values do |entries|
          mode, sha = entries[path]
          raise Failure, 'Toolchain source-impact path is not a regular Git blob' if sha && !%w[100644 100755].include?(mode)

          sha
        end
        raise Failure, 'Toolchain source-impact path is missing from every endpoint' if refs.values.all?(&:nil?)

        [name, { 'path' => path, 'blobs' => refs }]
      end
    end

    def blob_ids(plan)
      plan.values.flat_map { |entry| entry.fetch('blobs').values }.compact.uniq
    end

    def blob(http, sha)
      url = BLOB_ROUTE + sha
      data = http.get(url, max_bytes: MAX_RESPONSE_BYTES)
      size = data['size'] if data.is_a?(Hash)
      unless size.is_a?(Integer) && size.between?(1, MAX_BLOB_BYTES) &&
             data.values_at('sha', 'url', 'encoding') == [sha, url, 'base64'] && data['content'].is_a?(String)
        raise Failure, 'Toolchain source blob metadata changed'
      end
      bytes = Base64.strict_decode64(data.fetch('content').delete("\n"))
      unless bytes.bytesize == size && Digest::SHA1.hexdigest("blob #{size}\0" + bytes) == sha
        raise Failure, 'Toolchain source blob does not match the verified Git tree'
      end
      text = bytes.force_encoding(Encoding::UTF_8)
      raise Failure, 'Toolchain source blob is not supported UTF-8 text' unless text.valid_encoding? && !text.include?("\0")

      text
    rescue ArgumentError
      raise Failure, 'Invalid Toolchain source blob encoding'
    end

    def binding(initial, seal, plan)
      initial.fetch('binding').merge('toolchain_source_impact' => { 'parent_packet_sha256' => seal, 'plan_sha256' => Maintenance.digest(plan) })
    end

    def start(storage, directory, initial, bound)
      Dir.mkdir(storage, 0o700)
      evidence = File.join(storage, 'evidence')
      Dir.mkdir(evidence, 0o700)
      initial.fetch('receipts').map { |receipt| receipt.fetch('sha256') }.uniq.each do |sha|
        body = File.join(directory, 'evidence', sha + '.body')
        AssessmentPacket.reference!(body, sha)
        FileUtils.cp(body, evidence)
      end
      seed = initial.reject { |key, _| key == 'sha256' }.merge('binding' => bound)
      RunStore.atomic(File.join(evidence, LEDGER), seed.merge('sha256' => Maintenance.digest(seed)))
    end

    def checked_ledger(storage, initial, bound, plan)
      evidence = File.join(storage, 'evidence')
      state = ledger(File.join(evidence, LEDGER))
      unless state.values_at('deadline_at', 'request_limit', 'byte_limit') == initial.values_at('deadline_at', 'request_limit', 'byte_limit') &&
             state['binding'] == bound && state['requests'].is_a?(Integer) && state['requests'].between?(initial['requests'], initial['request_limit']) &&
             state['charged_bytes'].is_a?(Integer) && state['charged_bytes'].between?(initial['charged_bytes'], initial['byte_limit']) &&
             state.fetch('receipts').take(initial['receipts'].size) == initial['receipts'] &&
             state.fetch('failures').take(initial['failures'].size) == initial['failures']
        raise Failure, 'Toolchain source impact must extend the original provider budget'
      end

      extra = state.fetch('receipts').drop(initial.fetch('receipts').size)
      urls = blob_ids(plan).map { |sha| BLOB_ROUTE + sha }
      earliest = initial.fetch('receipts').map { |receipt| receipt.fetch('retrieved_at') }.max
      deadline = Time.iso8601(initial.fetch('deadline_at'))
      unless extra.map { |receipt| receipt['url'] }.uniq.size == extra.size &&
             extra.all? { |receipt| urls.include?(receipt['url']) && receipt.values_at('transport', 'transport_sha256', 'request_sha256') ==
               ['https', Maintenance.file_sha('/usr/bin/curl'), Maintenance.digest(nil)] &&
               Time.iso8601(receipt.fetch('retrieved_at')).between?(Time.iso8601(earliest), deadline) &&
               receipt['bytes'].is_a?(Integer) && receipt['bytes'].between?(1, MAX_RESPONSE_BYTES) } &&
             extra.size <= state['requests'] - initial['requests'] && extra.sum { |receipt| receipt['bytes'] } <= state['charged_bytes'] - initial['charged_bytes']
        raise Failure, 'Toolchain source-impact provider evidence does not fit the plan or budget'
      end

      state.fetch('receipts').each do |receipt|
        sha = receipt.fetch('sha256')
        body = File.join(evidence, sha + '.body')
        AssessmentPacket.reference!(body, sha)
        raise Failure, 'Toolchain source-impact response size changed' unless File.size(body) == receipt.fetch('bytes')
      end
      [state, extra]
    end

    def capture(storage, directory, initial, bound, plan)
      return if File.exist?(storage) && checked_ledger(storage, initial, bound, plan).last.size == blob_ids(plan).size

      token = ENV['MOBI_WATCH_GITHUB_TOKEN']
      raise Failure, 'Toolchain source-impact replay requires the configured GitHub credential' if token.to_s.empty?
      raise Failure, 'Toolchain source-impact parent assessment deadline exhausted' if Time.now.utc >= Time.iso8601(initial.fetch('deadline_at'))

      start(storage, directory, initial, bound) unless File.exist?(storage) || File.symlink?(storage)
      checked_ledger(storage, initial, bound, plan)
      evidence = File.join(storage, 'evidence')
      http = AssessmentHTTP.new(evidence, token: token, max_requests: initial.fetch('request_limit'), max_total_bytes: initial.fetch('byte_limit'),
        checkpoint: File.join(evidence, LEDGER), checkpoint_binding: bound, resume: true)
      blob_ids(plan).each { |sha| blob(http, sha) }
    end

    def anchor(text, path, pattern)
      matches = text.lines.each_with_index.filter_map do |line, index|
        match = pattern.match(line.chomp)
        next unless match

        { 'path' => path, 'line' => index + 1, 'line_sha256' => Digest::SHA256.hexdigest(line), 'value' => match[1] }.compact
      end
      raise Failure, "Toolchain source-impact anchor missing or ambiguous in #{path}" unless matches.one?

      matches.first
    end

    def upstream_anchor(plan, blobs, role, version, pattern)
      entry = plan.fetch(role)
      sha = entry.fetch('blobs').fetch(version)
      raise Failure, "Toolchain source-impact endpoint absent for #{entry.fetch('path')}" unless sha

      anchor(blobs.fetch(sha), entry.fetch('path'), pattern).merge('git_blob' => sha)
    end

    def call_sites(source)
      MOBI_CALLS.transform_values do |path, pattern|
        file = File.join(source.root, path)
        sha = source.files.fetch(path).fetch('sha256')
        AssessmentPacket.reference!(file, sha)
        anchor(File.read(file), path, pattern).merge('source_sha256' => sha)
      end
    end

    def upstream_versions(plan, blobs)
      HISTORY::VERSIONS.to_h do |version|
        facts = {
          'gradle_tooling_api' => /^gradle-toolingApi\s*=\s*"([\d.]+)"$/,
          'agp' => /^agp\s*=\s*"([\d.]+)"$/,
          'agp_coordinate' => /^android-gradle-plugin\s*=\s*\{ module = "(com\.android\.tools\.build:gradle)", version\.ref = "agp" \}$/
        }.transform_values { |pattern| upstream_anchor(plan, blobs, 'versions', version, pattern) }
        [version, facts]
      end
    end

    def installer_dependencies(plan, blobs, version)
      entry = plan.fetch('task_builder')
      sha = entry.fetch('blobs').fetch(version)
      lines = blobs.fetch(sha).lines
      %w[AndroidBuildTask AndroidMockablePlatformJarTask AndroidBundleTask].to_h do |task|
        reference = anchor(blobs.fetch(sha), entry.fetch('path'), /^\s*task = #{task}\($/)
        section = lines.drop(reference.fetch('line')).take_while { |line| !line.include?('tasks.registerTask(') }
        dependency = section.index { |line| line.match?(/^\s*AndroidGlobalTaskType\.InstallGradleDistribution,$/) }
        unless dependency
          raise Failure, "Toolchain source-impact install dependency missing for #{task}"
        end

        [task, reference.merge('install_dependency_line' => reference.fetch('line') + dependency + 1, 'git_blob' => sha)]
      end
    end

    def trace(source, plan, blobs)
      before, intermediate, after = HISTORY::VERSIONS
      versions = upstream_versions(plan, blobs)
      candidate_anchor = ->(role, pattern) { upstream_anchor(plan, blobs, role, after, pattern) }
      upstream = {
        'legacy_delegation' => upstream_anchor(plan, blobs, 'launcher', before, /^\s*runAndroidBuild\($/),
        'legacy_final_phase' => upstream_anchor(plan, blobs, 'previous_launcher', before, /^abstract class (LastPhaseAndroidDelegatedGradleTask)\($/),
        'gradle_installer_registration' => candidate_anchor.call('task_builder', /tasks\.registerTask\(InstallGradleDistributionTask\(/),
        'gradle_install_dependencies' => installer_dependencies(plan, blobs, after),
        'gradle_distribution_override' => candidate_anchor.call('installer', /private const val GRADLE_DISTRIBUTION_URL_ENV = "([A-Z_]+)"/),
        'gradle_default_version' => candidate_anchor.call('installer', /val currentGradleVersion = (GradleVersion\.current\(\)\.version)/),
        'gradle_archive_download' => candidate_anchor.call('installer', /Downloader\.downloadFileToCacheLocation\(distributionUrl, userCacheRoot\)/),
        'gradle_archive_extraction' => candidate_anchor.call('installer', /extractFileToCacheLocation\(archive, userCacheRoot, ExtractOptions\.STRIP_ROOT\)/),
        'gradle_home_cache_input' => candidate_anchor.call('launcher', /"gradle\.home" to gradleHome\.pathString/),
        'gradle_explicit_installation' => candidate_anchor.call('launcher', /gradleInstallation = gradleHome,/),
        'downloader_schema' => candidate_anchor.call('downloader', /private const val DOWNLOAD_CODE_VERSION = (\d+)/),
        'downloader_cache_key' => candidate_anchor.call('downloader', /sha256String\(\)\.take\(10\)/),
        'downloader_cache_target' => candidate_anchor.call('downloader', /cacheRoot\.downloadCache\.resolve/),
        'agp_application' => candidate_anchor.call('plugin', /project\.plugins\.apply\("(com\.android\.application)"\)/),
        'agp_compile_sdk' => candidate_anchor.call('plugin', /version = release\(androidSettings\.compileSdk\.apiLevel\.versionNumber\)/),
        'agp_target_sdk' => candidate_anchor.call('plugin', /targetSdk = androidSettings\.targetSdk\.versionNumber/),
        'agp_resources_before' => upstream_anchor(plan, blobs, 'plugin', before, /\.res\.setSrcDirs\(setOf\(module\.buildDir\.resolve\("res"\)\)\)/),
        'agp_resources_after' => candidate_anchor.call('plugin', /\.res\.replaceDirectoriesWith\(module\.buildDir\.resolve\("res"\)\)/),
        'agp_assets_after' => candidate_anchor.call('plugin', /\.assets\.replaceDirectoriesWith\(module\.buildDir\.resolve\("assets"\)\)/),
        'agp_native_libraries_after' => candidate_anchor.call('plugin', /\.jniLibs\.replaceDirectoriesWith\(module\.buildDir\.resolve\("jniLibs"\)\)/),
        'agp_core_library_desugaring' => candidate_anchor.call('plugin', /androidExtension\.compileOptions\.isCoreLibraryDesugaringEnabled = true/),
        'agp_google_repository_override' => candidate_anchor.call('plugin', /repo\.setUrl\(GOOGLE_REPOSITORY_URL\.url\)/),
        'agp_central_repository_override' => candidate_anchor.call('plugin', /repo\.setUrl\(MavenCentralDefaultConfiguration\.url\)/)
      }
      calls = call_sites(source)
      module_file = File.join(source.root, calls.fetch('android_product').fetch('path'))
      android_settings = YAML.safe_load_file(module_file).fetch('settings').fetch('android')
      comparable = plan.values.select do |entry|
        start, finish = entry.fetch('blobs').values_at(intermediate, after)
        start == finish
      end

      { 'upstream_versions' => versions, 'upstream_call_sites' => upstream, 'mobi_call_sites' => calls,
        'app_declares_core_library_desugaring' => android_settings.key?('desugaring'),
        'same_git_id_or_absence_from_0_14_0_to_0_14_1' => comparable.map { |entry| entry.fetch('path') },
        'assessment' => {
          'gradle' => 'The installer owns download and extraction progress. The delegated task uses the extracted home and keys its incremental cache on that home.',
          'mobi_gradle' => 'Android build, test and bundle use the delegated wrapper. It pre-seeds the URL-keyed archive after verification and uses an owner-only Gradle user home.',
          'agp' => 'The plugin configures Android SDK levels, source directories for generated assets, resources and JNI libraries, and the resolved repository URLs. Desugaring is gated by its Android setting.',
          'qualification' => 'The trace establishes source applicability. Build timing, daemon and transform behavior, AGP output equivalence and desugaring execution require runtime evidence.'
        } }
    end

    def replay(path, verify_only: false)
      root, report, directory, seal, initial = parent(path)
      AssessmentPublicationQueue.with_assessment_lease(root) do
        selected = plan(report, directory, initial)
        bound = binding(initial, seal, selected)
        storage = File.join(directory, STORAGE)
        packet_path = File.join(storage, 'report.json')
        capture(storage, directory, initial, bound, selected) unless verify_only || File.exist?(packet_path)
        state, extra = checked_ledger(storage, initial, bound, selected)
        raise Failure, 'Toolchain source-impact blob receipts missing' unless extra.size == blob_ids(selected).size

        retained = AssessmentToolchainCatalog::RetainedResponses.new(storage, state.merge('receipts' => extra))
        bodies = blob_ids(selected).to_h { |sha| [sha, blob(retained, sha)] }
        raise Failure, 'Toolchain source-impact receipts do not replay' unless retained.replayed?

        source = Source.new(root)
        measured = trace(source, selected, bodies)
        source.verify!
        unless source.git_identity == report['git'] && Maintenance.digest(source.files) == report['source_sha256']
          raise Failure, 'Toolchain source-impact Mobi source changed'
        end

        packet = { 'schema' => 1, 'kind' => 'historical_toolchain_source_impact', 'state' => 'toolchain_source_impact_verified',
          'run_id' => report.fetch('run_id'), 'parent_packet_sha256' => seal, 'source_sha256' => report['source_sha256'],
          'git' => report['git'], 'intervals' => report.fetch('toolchain_historical_interval').fetch('intervals'),
          'source_plan' => selected, 'blob_receipts' => extra, 'source_impact' => measured,
          'budget' => state.slice('deadline_at', 'request_limit', 'byte_limit', 'requests', 'charged_bytes').merge(
            'original_requests' => initial.fetch('requests'), 'original_charged_bytes' => initial.fetch('charged_bytes'),
            'provider_budget_sha256' => state.fetch('sha256')),
          'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }
        sealed = packet.merge('packet_sha256' => Maintenance.digest(packet))
        if verify_only || File.exist?(packet_path)
          raise Failure, 'Toolchain source-impact packet changed' unless JSON.parse(DependencyPatch.input(packet_path)) == sealed
        else
          RunStore.atomic(packet_path, sealed)
        end
        sealed
      end
    end
  end
end
