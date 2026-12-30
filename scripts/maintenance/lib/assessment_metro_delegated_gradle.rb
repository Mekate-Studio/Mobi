# frozen_string_literal: true

require 'uri'
require_relative 'assessment_maven_cache_seed'
require_relative 'assessment_metro_build_selection'
require_relative 'assessment_gradle_accessor_scope'
require_relative '../assessment_check'

module Maintenance
  # Requalify the two captured delegated Android jobs in per-attempt Gradle
  # homes. A phase with no sealed checkpoint always starts a new attempt.
  class AssessmentMetroDelegatedGradle
    GRADLE = DelegatedKotlin
    VERSION = '0.14.1'
    BOOTSTRAP = AssessmentMavenCacheSeed::TOOLCHAIN
    INPUTS = %w[prior_report maven_report gradle_distribution toolchain_distribution android_sdk].freeze
    PHASES = AssessmentMetroServiceReplay::PHASES
    JOBS = %w[_android-app_buildAndroidDebug _android-app_prepareAndroidDebug].freeze
    NONCE = /\A[0-9a-f]{32}\z/
    OFFLINE = <<~GROOVY.freeze
      gradle.startParameter.offline = true
      def local = uri(System.getenv('MOBI_GRADLE_CONTROL_MAVEN'))
      def redirectLocal = { repositories ->
          repositories.withType(org.gradle.api.artifacts.repositories.MavenArtifactRepository).configureEach { repo ->
              if (repo.url?.scheme in ['http', 'https']) { repo.url = local }
          }
      }
      gradle.beforeSettings { settings ->
          redirectLocal(settings.pluginManagement.repositories)
          redirectLocal(settings.dependencyResolutionManagement.repositories)
          redirectLocal(settings.buildscript.repositories)
      }
      gradle.beforeProject { project ->
          redirectLocal(project.repositories)
          redirectLocal(project.buildscript.repositories)
      }
    GROOVY
    LOCAL_NETWORK = <<~PROFILE.freeze
      (version 1)
      (allow default)
      (deny network-outbound)
      (allow network-outbound (remote ip "localhost:*"))
    PROFILE
    PROPERTIES = "org.gradle.daemon=false\norg.gradle.configuration-cache=false\n".freeze
    CONTROL = {
      'settings.gradle.kts' => "rootProject.name = \"mobi-catalog-control\"\n",
      'gradle/libs.versions.toml' => "[versions]\nprobe = \"1.0\"\n",
      'src/main/kotlin/mobi.fixture.gradle.kts' => "plugins { base }\n",
      'build.gradle.kts' => <<~KOTLIN
        tasks.register("mobiCatalogControl") {
            val observed = libs.versions.probe.get()
            doLast { check(observed == "1.0"); println("mobi-catalog-control:$observed") }
        }
      KOTLIN
    }.freeze

    def initialize(source, directory, parent, row, native, patch, input, original_inputs)
      @source, @directory, @parent, @row, @native, @patch, @input = source, directory, parent, row, native, patch, input
      @native_directory = File.dirname(native.fetch('report'))
      @workspace = File.join(directory, 'delegated-gradle-replay')
      @observer = File.join(source.root, 'scripts/maintenance/adapters/delegated_gradle_controls.gradle')
      @observer_sha = source.files.fetch('scripts/maintenance/adapters/delegated_gradle_controls.gradle').fetch('sha256')
      verify_prior!(input.fetch('prior_report'), original_inputs)
      @maven = AssessmentMavenCacheSeed.bind(input.fetch('maven_report').fetch('file'), verify_cache: false)
      unless @maven['report_sha256'] == input.dig('maven_report', 'sha256') && @maven['toolchain'] == BOOTSTRAP
        raise Failure, 'Metro delegated Gradle Maven seed changed'
      end
      toolchain_sha = GRADLE::TOOLCHAIN_SHA.source[/[0-9a-f]{64}/]
      unless input.dig('gradle_distribution', 'sha256') == GRADLE::SHA256 && input.dig('toolchain_distribution', 'sha256') == toolchain_sha
        raise Failure, 'Metro delegated Gradle replay requires the pinned distributions'
      end
      @java = resources('baseline').fetch('java_home')
      raise Failure, 'Metro delegated Gradle phases require the same JDK' unless resources('candidate').fetch('java_home') == @java

      hashes = @row.dig('stages', 'qualification', 'binding', 'execution_files').to_h { |entry| entry.values_at('name', 'sha256') }
      @java_sha = hashes.fetch('java')
      @sdk = input.fetch('android_sdk').fetch('file')
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Metro delegated Gradle inputs are missing or malformed'
    end

    def verify_prior!(reference, inputs)
      path = reference.fetch('file')
      AssessmentPacket.reference!(path, reference.fetch('sha256'))
      owner = File.expand_path('../../../..', path)
      prior, _, seal = AssessmentPacket.read(owner, path)
      manifest = prior.dig('selection', 'input')
      unless prior.dig('selection', 'mode') == 'retained_metro_security_pair' && manifest['file'] == 'metro-ownership-input.json' &&
             prior.values_at('native_qualification', 'policy_sha256') == [@native, @parent.fetch('policy_sha256')]
        raise Failure, 'Metro delegated Gradle replay requires the matching retained factory-return packet'
      end
      input = File.join(File.dirname(path), manifest.fetch('file'))
      AssessmentPacket.reference!(input, manifest.fetch('sha256'))
      previous = JSON.parse(File.read(input))
      @prior_phases = prior.dig('assessments', 0, 'stages', 'impact', 'compiler_service_replay', 'phases')
      unless previous['inputs'] == inputs && previous['factory_return_replay'] && !previous['delegated_gradle_replay'] &&
             @prior_phases.keys == PHASES && @prior_phases.values.all? { |phase| phase.dig('factory_return_replay', 'state') == 'verified' } &&
             AssessmentPacket.verify(owner, path).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Metro retained factory-return packet could not be verified'
      end
      @prior = { 'run_id' => prior.fetch('run_id'), 'packet_sha256' => seal }
    end

    def prior_source_impact(phase, service)
      previous = @prior_phases.fetch(phase)
      coverage = %w[direct_jvm_class_origin protobuf_replay build_selection_replay factory_return_replay]
      raise Failure, 'Retained Metro service observations changed' unless previous.except(*coverage) == service

      previous.slice(*coverage)
    end

    def resources(phase)
      file = "native/#{@native.fetch('run_id')}/steps/#{phase}-toolchain-mobile/native-resources.json"
      AssessmentClasspathReplay.native_json(@native_directory, file, @row.dig('stages', 'evidence', 'files'))
    end

    def phase(phase, provider:, saved:)
      raise Failure, 'Unsafe Metro delegated Gradle phase' unless PHASES.include?(phase)

      if saved
        attempt = attempt_path(phase, saved.fetch('attempt'))
      elsif provider
        attempt = start_attempt(phase, provider)
      else
        raise Failure, 'Metro delegated Gradle verified checkpoint missing'
      end
      read_phase(phase, attempt)
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, "Metro delegated Gradle evidence is missing or malformed for #{phase}"
    end

    def attempt_path(phase, name)
      raise Failure, 'Unsafe Metro delegated Gradle attempt ID' unless NONCE.match?(name)

      dir = File.join(@workspace, phase, name)
      raise Failure, 'Unsafe Metro delegated Gradle evidence directory' unless File.realpath(dir) == dir && File.directory?(dir)

      dir
    end

    def registry_row(directory)
      home = File.join(directory, 'gradle')
      pref = File.join(home, "daemon/#{GRADLE::VERSION}")
      path = File.join(pref, 'registry.bin')
      stat = File.stat(path)
      home_stat = File.stat(home)
      unless File.realpath(path) == path && stat.file? && stat.uid == Process.uid && (stat.mode & 0o777) == 0o600 &&
             stat.size.between?(1, 64 * 1024) && home_stat.uid == Process.uid && home_stat.directory? && (home_stat.mode & 0o777) == 0o700
        raise Failure, 'Metro delegated Gradle registry is not private and owned'
      end
      { 'device' => stat.dev, 'inode' => stat.ino, 'mode' => '0600', 'sha256' => Maintenance.file_sha(path),
        'home_device' => home_stat.dev, 'home_inode' => home_stat.ino, 'home_mode' => '0700' }
    end

    def start_attempt(phase, provider)
      FileUtils.mkdir_p(File.join(@workspace, phase), mode: 0o700)
      previous = attempts(phase)
      raise Failure, 'Too many Metro delegated Gradle attempts' if previous.size >= 3

      retired = previous.map { |dir| retired_attempt(dir, phase, ensure_stopped: true) }
      attempt = File.join(@workspace, phase, SecureRandom.hex(16))
      Dir.mkdir(attempt, 0o700)
      run_files = provision(attempt, phase, retired, provider)
      status = run_local(attempt, run_files, provider)
      raise Failure, "Metro delegated Android Debug failed for #{phase}" unless status.success?

      stop_owned_daemons!(attempt, run_files, provider)
      RunStore.atomic(File.join(attempt, 'run.json'), { 'phase' => phase, 'exit' => 0, 'registry' => registry_row(attempt),
        'log_sha256' => Maintenance.file_sha(File.join(attempt, 'android.log')),
        'stop_sha256' => Maintenance.file_sha(File.join(attempt, 'stop.log')) })
      positive(attempt, run_files, provider) if phase == 'baseline'
      attempt
    end

    def attempts(phase)
      Dir.children(File.join(@workspace, phase)).sort.map { |name| attempt_path(phase, name) }
    end

    def retired_attempt(directory, phase, ensure_stopped: false)
      record = read(File.join(directory, 'run.json'))
      before = read(File.join(directory, 'before.json'))
      unless record['phase'] == phase && record['exit'] == 0 && before['phase'] == phase &&
             before['nonce'] == File.basename(directory) && record['registry'] == registry_row(directory)
        raise Failure, 'Cannot retire a Metro Gradle attempt without an owned, stopped daemon registry'
      end
      AssessmentPacket.reference!(File.join(directory, 'stop.log'), record.fetch('stop_sha256'))
      ensure_stopped!(captures(File.join(directory, 'observations')).map { |capture| capture.fetch('pid') }) if ensure_stopped
      { 'attempt' => File.basename(directory), 'registry' => record.fetch('registry'), 'run_sha256' => Maintenance.file_sha(File.join(directory, 'run.json')) }
    end

    def ensure_stopped!(pids)
      unless pids.all? { |pid| pid.is_a?(Integer) && pid > 1 }
        raise Failure, 'Metro Gradle daemon process identity unavailable'
      end
      pids.uniq.each do |pid|
        begin
          Process.kill(0, pid)
        rescue Errno::ESRCH
          next
        end
        raise Failure, 'Metro Gradle daemon PID still exists; registry retirement refused'
      end
    end

    def stop_owned_daemons!(attempt, files, provider)
      rows = captures(files.fetch('output'))
      home = files.fetch('gradle')
      paths = Dir.glob('daemon/9.8.1/daemon-*.out.log', base: home).sort
      pids = rows.map { |row| row.fetch('pid') }.uniq.sort
      unless paths == pids.map { |pid| "daemon/9.8.1/daemon-#{pid}.out.log" }.sort
        raise Failure, 'Metro Gradle home contains an unbound daemon log'
      end
      rows.each { |row| verify_registry_capture!(row.fetch('registry_start'), attempt, row.fetch('pid')) }
      argv = ['/usr/bin/sandbox-exec', '-f', files.fetch('profile'), files.fetch('dist'), '--stop', '-g', home]
      status = Maintenance.run(argv, cwd: attempt, env: execution_env(files, File.basename(attempt)),
        log: File.join(attempt, 'stop.log'), timeout: deadline(provider, 30))
      raise Failure, 'Could not stop the Metro replay Gradle daemons' unless status.success?

      expires = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
      loop do
        begin
          ensure_stopped!(pids)
          break
        rescue Failure
          raise if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= expires

          sleep 0.1
        end
      end
    end

    def provision(attempt, phase, retired, provider)
      root = File.join(attempt, 'source')
      home = File.join(attempt, 'home')
      gradle = File.join(attempt, 'gradle')
      tmp = File.join(attempt, 'tmp')
      output = File.join(attempt, 'observations')
      [root, home, gradle, tmp, output].each { |dir| Dir.mkdir(dir, 0o700) }
      @source.copy_to(root)
      @source.verify_copy!(root)
      if phase == 'candidate'
        @patch.each do |edit|
          file = File.join(root, edit.fetch('path'))
          AssessmentPacket.reference!(file, edit.fetch('before_sha256'))
          File.binwrite(file, edit.fetch('content'))
          AssessmentPacket.reference!(file, edit.fetch('after_sha256'))
        end
      end
      AssessmentCheck.prepare_index(root, @source.files.keys, attempt)
      for_phase = phase == 'baseline' ? @patch.to_h { |edit| edit.values_at('path', 'before_sha256') } : @patch.to_h { |edit| edit.values_at('path', 'after_sha256') }
      before = { 'phase' => phase, 'nonce' => File.basename(attempt), 'created_ns' => Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond),
        'home_mode' => '0700', 'home_inode' => File.stat(gradle).ino, 'home_device' => File.stat(gradle).dev,
        'empty' => Dir.empty?(gradle), 'patch_files' => for_phase, 'retired' => retired }
      raise Failure, 'Metro delegated Gradle replay requires an empty private home' unless before['empty'] && (File.stat(gradle).mode & 0o777) == 0o700

      RunStore.atomic(File.join(attempt, 'before.json'), before)
      maven = stage_maven(attempt, home)
      local_dist = prepare_distribution(provider)
      init = File.join(gradle, 'init.d')
      Dir.mkdir(init, 0o700)
      File.write(File.join(init, '10-offline.gradle'), OFFLINE)
      AssessmentPacket.reference!(@observer, @observer_sha)
      FileUtils.cp(@observer, File.join(init, '20-mobi-gradle-controls.gradle'))
      File.write(File.join(gradle, 'gradle.properties'), PROPERTIES)
      profile = File.join(attempt, 'local.sb')
      File.write(profile, LOCAL_NETWORK)
      { 'root' => root, 'home' => home, 'gradle' => gradle, 'tmp' => tmp, 'output' => output, 'maven' => maven,
        'dist' => local_dist, 'profile' => profile }
    end

    def stage_maven(attempt, home)
      parent = File.join(home, 'Library/Caches/JetBrains/Kotlin')
      FileUtils.mkdir_p(parent, mode: 0o700)
      destination = File.join(parent, '.m2.cache')
      donor = File.dirname(@maven.fetch('report'))
      manifest = File.join(donor, AssessmentMavenCacheSeed::FILES.first)
      receipt = File.join(donor, AssessmentMavenCacheSeed::FILES.last)
      references = @maven.fetch('inputs')
      AssessmentPacket.reference!(manifest, references.fetch(File.basename(manifest)).fetch('sha256'))
      AssessmentPacket.reference!(receipt, references.fetch(File.basename(receipt)).fetch('sha256'))
      expected = JSON.parse(File.read(receipt))
      cache = File.join(donor, AssessmentAndroidMavenReuse::CACHE)
      template = File.join(@workspace, 'maven-template')
      unless File.directory?(template)
        Dir.mktmpdir('metro-maven-', @workspace) do |work|
          staged = File.join(work, 'seed')
          AssessmentMavenCacheSeed.seed_cache(manifest, cache, staged, expected)
          File.rename(staged, template)
        end
      end
      raise Failure, 'Unsafe Metro delegated Gradle Maven template' unless File.realpath(template) == template

      _, cloned = Open3.capture2e('/bin/cp', '-cR', template, destination)
      raise Failure, 'Could not clone the verified Maven template into the Metro attempt' unless cloned.success?

      expected.fetch('files').each do |name, identity|
        file = File.join(destination, name)
        unless File.realpath(file) == file && File.size(file) == identity.fetch('bytes') &&
               File.read(file + '.sha512', 129) == identity.fetch('local_sha512')
          raise Failure, 'Metro delegated Gradle Maven seed or its checksum changed'
        end
        AssessmentPacket.reference!(file, identity.fetch('sha256'))
      end
      seed_metro!(destination, attempt)
      destination
    end

    def seed_metro!(destination, attempt)
      receipts = @parent.fetch('provider_evidence')
      source = AssessmentClasspathReplay::RetainedBodies.new(File.join(@native_directory, 'evidence'), receipts)
      inventory = {}
      receipts.each do |receipt|
        url = receipt.fetch('url')
        path = url[%r{\Ahttps://repo\.maven\.apache\.org/maven2/(dev/zacsweers/metro/[a-z0-9-]+/1\.6\.1/[a-z0-9.-]+\.(?:jar|klib|module|pom))\z}, 1]
        next unless path && !inventory.key?(path)

        body = source.body(source.receipt(url), AssessmentHTTP::MAX_BYTES)
        target = File.join(destination, path)
        FileUtils.mkdir_p(File.dirname(target), mode: 0o700)
        File.binwrite(target, body)
        File.write(target + '.sha512', Digest::SHA512.hexdigest(body))
        inventory[path] = receipt.slice('sha256', 'bytes').merge('publisher_url' => url)
      end
      %w[compiler runtime runtime-jvm].each do |name|
        raise Failure, 'Retained Metro candidate Maven metadata or artifact missing' unless %w[module jar].all? do |extension|
          inventory.key?("dev/zacsweers/metro/#{name}/1.6.1/#{name}-1.6.1.#{extension}")
        end
      end
      RunStore.atomic(File.join(attempt, 'metro-seed.json'), inventory)
    end

    def prepare_distribution(provider)
      direct = File.join(@workspace, 'dist')
      launcher = File.join(direct, "gradle-#{GRADLE::VERSION}/bin/gradle")
      gradle = @input.fetch('gradle_distribution')
      AssessmentPacket.reference!(gradle.fetch('file'), gradle.fetch('sha256'))
      unless File.executable?(launcher)
        FileUtils.mkdir_p(direct, mode: 0o700)
        status = Maintenance.run(['/usr/bin/unzip', '-q', gradle.fetch('file'), '-d', direct], cwd: direct,
          env: {}, log: File.join(direct, 'unzip.log'), timeout: deadline(provider, 45))
        raise Failure, 'Could not extract pinned Gradle for the positive control' unless status.success?
      end
      launcher
    end

    def deadline(provider, cap)
      seconds = provider.remaining_seconds
      raise Failure, 'Metro delegated Gradle provider deadline exhausted' unless seconds.positive?

      [seconds, cap].min
    end

    def run_local(attempt, files, provider)
      AssessmentPacket.reference!(File.join(@java, 'bin/java'), @java_sha)
      sdk = prepare_sdk(provider)
      archive = @input.fetch('toolchain_distribution')
      AssessmentPacket.reference!(archive.fetch('file'), archive.fetch('sha256'))
      repo = File.join(@workspace, 'bootstrap-repository')
      local = File.join(repo, "org/jetbrains/kotlin/kotlin-cli/#{VERSION}/kotlin-cli-#{VERSION}-dist.tgz")
      FileUtils.mkdir_p(File.dirname(local), mode: 0o700)
      File.link(archive.fetch('file'), local) unless File.exist?(local)
      AssessmentPacket.reference!(local, archive.fetch('sha256'))
      bootstrap = File.join(@workspace, 'bootstrap')
      env = execution_env(files, File.basename(attempt)).merge('CI_PROJECT_DIR' => files.fetch('root'), 'MOBI_VALIDATION' => '1',
        'ANDROID_HOME' => sdk, 'ANDROID_SDK_ROOT' => sdk, 'KOTLIN_CLI_JAVA_HOME' => @java,
        'KOTLIN_CLI_DOWNLOAD_ROOT' => "file://#{repo}", 'KOTLIN_CLI_BOOTSTRAP_CACHE_DIR' => bootstrap,
        'KOTLIN_CLI_USER_HOME' => files.fetch('home'), 'KOTLIN_CLI_TMP_DIR' => files.fetch('tmp'),
        'KOTLIN_DEFAULT_MAVEN_CENTRAL_URL' => "file://#{files.fetch('maven')}", 'KOTLIN_TOOLCHAIN_GOOGLE_REPOSITORY_URL' => "file://#{files.fetch('maven')}",
        'MOBI_GRADLE_DISTRIBUTION_ARCHIVE' => @input.dig('gradle_distribution', 'file'), 'KOTLIN_MISSING_ARTIFACT_RETRIES' => '1')
      argv = ['/usr/bin/sandbox-exec', '-f', files.fetch('profile'), './scripts/ci/run_job.sh', 'android-build-debug']
      Maintenance.run(argv, cwd: files.fetch('root'), env: env, log: File.join(attempt, 'android.log'), timeout: deadline(provider, 360))
    end

    def prepare_sdk(provider)
      sdk = File.join(@workspace, 'android-sdk')
      jar = 'platforms/android-37.0/android.jar'
      sha = @row.dig('stages', 'security', 'android_sdk_platform', 'phases', 'baseline', 'jar', 'sha256')
      AssessmentPacket.reference!(File.join(@sdk, jar), sha)
      unless File.directory?(sdk)
        Dir.mktmpdir('metro-sdk-', @workspace) do |work|
          copy = File.join(work, 'sdk')
          status = Maintenance.run(['/bin/cp', '-cR', @sdk, copy], cwd: work, env: {}, log: File.join(work, 'copy.log'), timeout: deadline(provider, 60))
          raise Failure, 'Could not clone the retained Android SDK for Metro Gradle' unless status.success?

          File.rename(copy, sdk)
        end
      end
      AssessmentPacket.reference!(File.join(sdk, jar), sha)
      sdk
    end

    def execution_env(files, nonce)
      { 'PATH' => "#{@java}/bin:/usr/bin:/bin:/usr/sbin:/sbin", 'JAVA_HOME' => @java, 'HOME' => files.fetch('home'),
        'TMPDIR' => files.fetch('tmp'), 'GRADLE_USER_HOME' => files.fetch('gradle'), 'MOBI_GRADLE_CONTROL_MAVEN' => "file://#{files.fetch('maven')}",
        'MOBI_GRADLE_CONTROL_WORK' => files.fetch('root'), 'MOBI_GRADLE_CONTROL_NONCE' => nonce,
        'MOBI_GRADLE_CONTROL_OUTPUT' => files.fetch('output'), 'LANG' => 'en_US.UTF-8', 'TERM' => 'dumb', 'NO_COLOR' => '1' }
    end

    def positive(attempt, files, provider)
      dir = File.join(attempt, 'positive')
      Dir.mkdir(dir, 0o700)
      root, home, output = %w[project gradle observations].map { |name| File.join(dir, name).tap { |path| Dir.mkdir(path, 0o700) } }
      CONTROL.each do |name, text|
        path = File.join(root, name)
        FileUtils.mkdir_p(File.dirname(path), mode: 0o700)
        File.write(path, text)
      end
      File.write(File.join(home, 'gradle.properties'), PROPERTIES)
      env = execution_env(files.merge('root' => root, 'gradle' => home, 'output' => output), File.basename(attempt))
      argv = ['/usr/bin/sandbox-exec', '-f', files.fetch('profile'), files.fetch('dist'), '--offline', '-I', @observer, 'mobiCatalogControl']
      status = Maintenance.run(argv, cwd: root, env: env, log: File.join(dir, 'control.log'), timeout: deadline(provider, 60))
      raise Failure, 'Metro Gradle accessor positive control failed' unless status.success?
    end

    def captures(path)
      raise Failure, 'Unsafe Metro Gradle observations directory' unless File.realpath(path) == path

      files = Dir.children(path).sort
      unless files.size.between?(1, 8) && files.all? { |name| name.match?(/\Agradle-\d+-[0-9a-f-]{36}\.json\z/) }
        raise Failure, 'Metro Gradle observations missing or out of bounds'
      end
      files.map do |name|
        record = read(File.join(path, name))
        raise Failure, 'Metro Gradle observation PID changed' unless name.start_with?("gradle-#{record.fetch('pid')}-")

        record.merge('file' => name, 'sha256' => Maintenance.file_sha(File.join(path, name)))
      end
    end

    def read(path)
      raise Failure, 'Unsafe Metro Gradle evidence path' unless File.realpath(path) == path && File.file?(path)

      JSON.parse(AssessmentPublicationQueue.read_range_file(path, 1024 * 1024))
    end

    def read_phase(phase, attempt)
      before = read(File.join(attempt, 'before.json'))
      run = read(File.join(attempt, 'run.json'))
      registry = registry_row(attempt)
      unless before.values_at('phase', 'nonce', 'home_mode', 'empty', 'home_device', 'home_inode') ==
             [phase, File.basename(attempt), '0700', true, *registry.values_at('home_device', 'home_inode')] &&
             run.values_at('phase', 'exit', 'registry') == [phase, 0, registry]
        raise Failure, 'Metro Gradle phase no longer matches an initially empty private home'
      end
      all = attempts(phase) - [attempt]
      retired = all.map { |dir| retired_attempt(dir, phase) }
      if before['retired'] != retired || retired.any? do |item|
        previous = item.fetch('registry')
        previous.values_at('device', 'inode') == registry.values_at('device', 'inode') ||
          previous.values_at('home_device', 'home_inode') == registry.values_at('home_device', 'home_inode')
      end
        raise Failure, 'Metro Gradle attempt reused a retired registry or changed attempt history'
      end
      root = File.join(attempt, 'source')
      expected = @patch.to_h { |edit| [edit.fetch('path'), edit.fetch(phase == 'baseline' ? 'before_sha256' : 'after_sha256')] }
      raise Failure, 'Metro delegated Gradle phase patch identities changed' unless expected == before.fetch('patch_files')

      expected.each { |path, sha| AssessmentPacket.reference!(File.join(root, path), sha) }
      log = File.join(attempt, 'android.log')
      AssessmentPacket.reference!(log, run.fetch('log_sha256'))
      AssessmentPacket.reference!(File.join(attempt, 'stop.log'), run.fetch('stop_sha256'))
      raise Failure, 'Metro delegated Gradle Android build lacks a passing result' unless AssessmentPublicationQueue.read_range_file(log, 8 * 1024 * 1024).lines.any? { |line| line.strip == 'Build successful' }

      rows = captures(File.join(attempt, 'observations'))
      grouped = rows.group_by { |row| delegated_job(row) }
      unless grouped.keys.sort == JOBS.sort
        raise Failure, 'Metro delegated Gradle preparation and Debug build captures are required'
      end
      calls = grouped.sort.to_h.transform_values do |captures|
        captures.map do |capture|
          result = validate_capture(capture, root, attempt, File.basename(attempt))
          expected_pid_outside_retired!(capture.fetch('pid'), all)
          result
        end
      end
      apk_path = Dir.glob('build/tasks/_android-app_buildAndroidDebug/gradle-project/build/_android-app/outputs/apk/debug/*.apk', base: root)
      unless apk_path.one?
        raise Failure, 'Metro delegated Gradle Debug APK missing or ambiguous'
      end
      apk = File.join(root, apk_path.first)
      raise Failure, 'Unsafe Metro delegated Gradle Debug APK' unless File.realpath(apk) == apk && File.file?(apk)

      observations = calls.values.flatten
      catalog = observations.any? { |capture| !capture['catalogs'].empty? || !capture['catalog_generation'].empty? }
      precompiled = observations.any? do |capture|
        capture.dig('settings', 'build_src_directory') || %w[included_builds precompiled_sources precompiled_tasks precompiled_generation].any? do |key|
          !capture.fetch(key).empty?
        end
      end
      { 'state' => 'verified', 'attempt' => File.basename(attempt), 'prior_packet' => @prior, 'registry' => registry,
        'retired' => retired, 'delegated_builds' => calls, 'compiler_plugin' => verify_compiler_plugin(root, attempt, phase),
        'accessor_evidence' => { 'version_catalog' => catalog ? 'observed' : 'absent_in_captured_builds',
          'precompiled_kotlin_dsl_inputs' => precompiled ? 'observed' : 'absent_in_captured_builds' },
        'apk' => { 'sha256' => Maintenance.file_sha(apk), 'bytes' => File.size(apk) }, 'log_sha256' => run.fetch('log_sha256'),
        'stop_sha256' => run.fetch('stop_sha256'), 'positive_control' => phase == 'baseline' ? read_positive(attempt) : nil }
    end

    def delegated_job(capture)
      directory = capture.dig('settings', 'directory')
      match = %r{\Abuild/tasks/(_android-app_[A-Za-z]+AndroidDebug)/gradle-project\z}.match(directory)
      raise Failure, 'Metro Gradle capture is outside the generated Android project' unless match

      match[1]
    end

    def expected_pid_outside_retired!(pid, previous)
      if previous.any? { |dir| captures(File.join(dir, 'observations')).any? { |entry| entry['pid'] == pid } }
        raise Failure, 'Metro delegated Gradle reused a retired daemon PID'
      end
    end

    def validate_capture(capture, root, scope, nonce)
      expected_home = File.join(scope, 'gradle')
      registry_metadata = capture.fetch('registry_start')
      if capture.values_at('schema', 'nonce', 'gradle', 'gradle_home', 'outcome', 'home_mode_at_finish') !=
         [1, nonce, GRADLE::VERSION, expected_home, 'passed', 'rwx------'] || registry_metadata['home_mode'] != 'rwx------' ||
         capture.fetch('overrides') != %w[gradle.user.home org.gradle.daemon.registry.base].to_h { |key| [key, { 'jvm' => nil, 'gradle' => nil }] }
        raise Failure, 'Metro Gradle capture has an unexpected home, result or registry override'
      end
      settings = capture.fetch('settings')
      verify_registry_capture!(registry_metadata, scope, capture.fetch('pid'))
      files = settings.fetch('files')
      unless files.size.between?(1, 3) && files.any? { |entry| entry.fetch('path').match?(%r{(?:\A|/)settings\.gradle(?:\.kts)?\z}) }
        raise Failure, 'Metro Gradle settings capture incomplete'
      end
      files.each do |entry|
        file = File.expand_path(entry.fetch('path'), root)
        raise Failure, 'Metro Gradle settings escaped the source workspace' unless file.start_with?(root + '/') && File.realpath(file) == file

        AssessmentPacket.reference!(file, entry.fetch('sha256'))
      end
      validate_model(capture)
    end

    def verify_registry_capture!(metadata, scope, pid)
      raise Failure, 'Metro Gradle capture PID malformed' unless pid.is_a?(Integer) && pid > 1

      paths = { 'registry' => 'registry.bin', 'log' => "daemon-#{pid}.out.log" }
      paths.each do |name, basename|
        row = metadata.fetch(name)
        path = "daemon/#{GRADLE::VERSION}/#{basename}"
        full = File.join(scope, 'gradle', path)
        stat = File.stat(full)
        key = "(dev=#{stat.dev.to_s(16)},ino=#{stat.ino})"
        unless row.values_at('path', 'file_key', 'mode') == [path, key, 'rw-------'] &&
               stat.file? && stat.uid == Process.uid && File.realpath(full) == full && (stat.mode & 0o777) == 0o600
          raise Failure, 'Metro Gradle capture cannot bind its effective daemon directory'
        end
      end
      home = File.join(scope, 'gradle', 'daemon')
      log = File.join(home, GRADLE::VERSION, "daemon-#{pid}.out.log")
      unless AssessmentPublicationQueue.read_range_file(log, 8 * 1024 * 1024).lines.any? do |line|
        line.include?('DefaultDaemonContext[') && line.include?("daemonRegistryDir=#{home},") && line.include?("pid=#{pid},")
      end
        raise Failure, 'Metro Gradle daemon startup did not record the effective registry directory'
      end
    end

    def validate_model(capture)
      AssessmentGradleAccessorScope.observation(capture)
    rescue Failure
      raise Failure, 'Metro Gradle accessor observation did not finish'
    end

    def read_positive(attempt)
      dir = File.join(attempt, 'positive')
      root = File.join(dir, 'project')
      CONTROL.each { |name, text| AssessmentPacket.reference!(File.join(root, name), Digest::SHA256.hexdigest(text)) }
      rows = captures(File.join(dir, 'observations'))
      raise Failure, 'Metro Gradle catalog positive control capture missing' unless rows.one?

      capture = validate_capture(rows.first, root, dir, File.basename(attempt))
      log = File.join(dir, 'control.log')
      unless capture['catalogs'] == ['libs'] && capture['precompiled_sources'] == ['src/main/kotlin/mobi.fixture.gradle.kts'] &&
             capture['catalog_generation'].any? { |name| name.start_with?('Executing generation of dependency accessors for libs') } &&
             AssessmentPublicationQueue.read_range_file(log, 1024 * 1024).lines.any? { |line| line.strip == 'mobi-catalog-control:1.0' }
        raise Failure, 'Metro Gradle version-catalog positive control did not observe a generated accessor'
      end
      capture.merge('log_sha256' => Maintenance.file_sha(log))
    end

    def verify_compiler_plugin(root, attempt, phase)
      home = File.join(attempt, 'home')
      traces = BuildInputs.compiler_traces(root, { '{work}' => root, '{home}' => home, '{sdk}' => File.join(@workspace, 'android-sdk') })
      calls = BuildInputs.invocations(traces, compiler_version: '2.5.0', include_arguments: true)
      version = phase == 'baseline' ? @row.fetch('baseline') : @row.dig('release', 'version')
      path = "Library/Caches/JetBrains/Kotlin/.m2.cache/dev/zacsweers/metro/compiler/#{version}/compiler-#{version}.jar"
      selected = calls.select { |call| call.fetch('plugins').any? { |plugin| plugin.include?('/metro/compiler/') } }
      expected = @prior_phases.dig(phase, 'archive', 'identity')
      unless selected.any? { |call| call['module'] == 'android-app' } && selected.all? do |call|
        call['platform'] == 'android' && call.fetch('plugins').grep(%r{/metro/compiler/}) == ["{home}/#{path}"]
      end
        raise Failure, 'Metro Kotlin compiler trace did not select the expected candidate phase publisher JAR'
      end
      jar = File.join(home, path)
      AssessmentPacket.reference!(jar, expected.fetch('sha256'))
      raise Failure, 'Metro Kotlin compiler JAR size changed' unless File.size(jar) == expected.fetch('bytes')

      runtime = "Library/Caches/JetBrains/Kotlin/.m2.cache/dev/zacsweers/metro/runtime-jvm/#{version}/runtime-jvm-#{version}.jar"
      runtime_key = "{home}/#{runtime}"
      runtime_identity = @row.dig('stages', 'upstream', 'metro_gate', 'archives', version, 'archives', 'runtime-jvm').slice('sha256', 'bytes')
      unless selected.any? do |call|
        call.fetch('arguments').grep(/\A-classpath=/).any? { |value| value.delete_prefix('-classpath=').split(':').include?(runtime_key) }
      end
        raise Failure, 'Metro JVM runtime is absent from the captured Android compiler classpaths'
      end
      runtime_file = File.join(home, runtime)
      AssessmentPacket.reference!(runtime_file, runtime_identity.fetch('sha256'))
      raise Failure, 'Metro JVM runtime archive size changed' unless File.size(runtime_file) == runtime_identity.fetch('bytes')

      { 'version' => version, 'identity' => expected, 'runtime_jvm_identity' => runtime_identity,
        'trace_sha256' => Maintenance.digest(traces), 'invocations' => selected.size }
    end
  end
end
