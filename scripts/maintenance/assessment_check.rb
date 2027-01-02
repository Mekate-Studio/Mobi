# frozen_string_literal: true

require_relative 'kotlin_check'
require_relative '../ios/swift_export_archive_evidence'
require_relative 'lib/build_inputs'
require_relative 'lib/assessment_ownership'
require_relative 'lib/assessment_classpaths'
require_relative 'lib/assessment_jvm_system_image'
require_relative 'lib/assessment_jvm_compiler_jar'
require_relative 'lib/assessment_native_compiler_jar'
require_relative 'lib/assessment_native_runtime_jdk'
require_relative 'lib/assessment_swift_exporter_runtime_jdk'
require_relative 'lib/assessment_simulator_stdlib'
require_relative 'lib/assessment_simulator_test_output'
require_relative 'lib/assessment_ios_app_link_driver'
require_relative 'lib/assessment_ios_app_linker'
require_relative 'lib/assessment_ios_sdk_stub'
require_relative 'lib/assessment_embedded_classes'
require_relative 'lib/assessment_non_jar_ownership'
require_relative 'lib/assessment_android_app_ownership'
require_relative 'lib/assessment_ios_sdk_inventory'
require_relative 'lib/assessment_provider_trace'
require_relative 'lib/assessment_swift_provider'
require_relative 'lib/assessment_maven_cache_seed'
require_relative 'lib/assessment_gradle_accessor_scope'
require_relative 'lib/assessment_exclusion_checks'
require_relative 'adapters/assessment_qualification'
require 'base64'
require 'etc'

module Maintenance
  class AssessmentCheck < KotlinCheck
    def initialize(source, output, cache, host_file, profile)
      super
      host = JSON.parse(File.read(host_file))
      @assessment_host = host
      @env['JAVA_HOME'] = host.fetch('java_home')
      @env['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'] = host['maven_central_url'] if host['maven_central_url']
      @env['MOBI_GRADLE_DISTRIBUTION_ARCHIVE'] = host['delegated_gradle_archive_seed'] if host['delegated_gradle_archive_seed']
      @env['KOTLIN_MISSING_ARTIFACT_RETRIES'] = '2' if host['controlled_swift_seed']
    end

    def self.prepare_index(work, paths, control)
      spec = File.join(control, 'assessment-source-paths')
      File.binwrite(spec, paths.join("\0") + "\0")
      env = { 'PATH' => '/usr/bin:/bin', 'HOME' => File.dirname(work), 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }
      [ ['/usr/bin/git', 'init', '--quiet', work],
        ['/usr/bin/git', '--literal-pathspecs', '-C', work, 'add', '--force', '--pathspec-from-file=' + spec, '--pathspec-file-nul'] ].each do |argv|
        _out, error, status = Open3.capture3(env, *argv, unsetenv_others: true)
        raise Failure, 'owned_assessment_index_preparation_failed' unless status.success?
      end
    end

    ARCHIVE_READ_ENV = %w[KOTLIN_CLI_JAVA_OPTIONS MOBI_RESOURCE_JAR_PATH MOBI_RESOURCE_JAR_OUTPUT
      MOBI_ANDROID_AAR_CACHE MOBI_ANDROID_AAR_OUTPUT
      MOBI_MAPLIBRE_COMPILER_JAR_PATH MOBI_MAPLIBRE_COMPILER_JAR_OUTPUT
      MOBI_GEOJSON_COMPILER_JAR_PATH MOBI_GEOJSON_COMPILER_JAR_OUTPUT
      MOBI_ANDROID_SDK_JAR_PATH MOBI_ANDROID_SDK_JAR_OUTPUT MOBI_OUTPUT_DIRECTORY_WORK MOBI_OUTPUT_DIRECTORY_EVIDENCE MOBI_JVM_IMAGE_EVIDENCE].freeze

    def command(name, argv)
      if @native && AssessmentLocalKlibs::COMMANDS.include?(name)
        return with_controlled_swift_packages do
          text = observe_local_klibs(name) { super }
          record_selected_swift_checkouts(name)
          record_controlled_swift_checkout(name) if @controlled_swift_environment
          text
        end
      end

      sdk = @env['ANDROID_SDK_ROOT']
      return super unless @native && sdk && AssessmentAndroidSDKPlatform::ANDROID_COMMANDS.include?(name)

      if @resource_jar_agent
        output = File.join(File.dirname(@resource_jar_agent), name)
        sdk_output = File.join(File.dirname(@resource_jar_agent), 'sdk-' + name)
        maplibre_output = File.join(File.dirname(@resource_jar_agent), 'maplibre-' + name)
        geojson_output = File.join(File.dirname(@resource_jar_agent), 'geojson-' + name)
        aar_output = File.join(File.dirname(@resource_jar_agent), 'aar-' + name)
        dirs_output = File.join(File.dirname(@resource_jar_agent), 'directories-' + name)
        image_output = File.join(File.dirname(@resource_jar_agent), 'jvm-image-' + name)
        FileUtils.mkdir_p([output, sdk_output, maplibre_output, geojson_output, aar_output, dirs_output, image_output], mode: 0o700)
        prior = @env.slice(*ARCHIVE_READ_ENV)
        @env['KOTLIN_CLI_JAVA_OPTIONS'] = [prior['KOTLIN_CLI_JAVA_OPTIONS'], "-javaagent:#{@resource_jar_agent}"].compact.join(' ')
        @env['MOBI_RESOURCE_JAR_PATH'] = File.join(@work, AssessmentClasspaths::ANDROID_RESOURCE_JAR.delete_prefix('{work}/'))
        @env['MOBI_RESOURCE_JAR_OUTPUT'] = output
        @env['MOBI_ANDROID_SDK_JAR_PATH'] = File.join(sdk, AssessmentAndroidSDKPlatform::SELECTED_JAR.delete_prefix('{sdk}/'))
        @env['MOBI_ANDROID_SDK_JAR_OUTPUT'] = sdk_output
        @env['MOBI_MAPLIBRE_COMPILER_JAR_PATH'] = File.join(
          @env.fetch('KOTLIN_CLI_USER_HOME'), AssessmentCompilerLibraries::MAPLIBRE_MEMBER_PATH.delete_prefix('{home}/'))
        @env['MOBI_MAPLIBRE_COMPILER_JAR_OUTPUT'] = maplibre_output
        @env['MOBI_GEOJSON_COMPILER_JAR_PATH'] = File.join(
          @env.fetch('KOTLIN_CLI_USER_HOME'), AssessmentAndroidAppOwnership::GEOJSON_PATH.delete_prefix('{home}/'))
        @env['MOBI_GEOJSON_COMPILER_JAR_OUTPUT'] = geojson_output
        @env['MOBI_ANDROID_AAR_CACHE'] = File.join(
          @env.fetch('KOTLIN_CLI_USER_HOME'), AssessmentCompilerLibraries::CACHE.delete_prefix('{home}/').delete_suffix('/'))
        @env['MOBI_ANDROID_AAR_OUTPUT'] = aar_output
        @env['MOBI_OUTPUT_DIRECTORY_WORK'] = @work
        @env['MOBI_OUTPUT_DIRECTORY_EVIDENCE'] = dirs_output
        @env['MOBI_JVM_IMAGE_EVIDENCE'] = image_output
      end
      before = AssessmentAndroidSDKPlatform.command_sample(sdk)
      java = @env.fetch('JAVA_HOME')
      image_before = AssessmentJvmSystemImage.sample(java) if image_output
      start_ns = Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond)
      text = with_gradle_accessor_capture(name) { super }
      end_ns = Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond)
      after = AssessmentAndroidSDKPlatform.command_sample(sdk)
      (@sdk_command_windows ||= {})[name] = { 'before' => before, 'after' => after, 'start_ns' => start_ns, 'end_ns' => end_ns }
      if image_output
        (@jvm_image_windows ||= {})[name] = { 'before' => image_before, 'after' => AssessmentJvmSystemImage.sample(java),
          'start_ns' => start_ns, 'end_ns' => end_ns }
      end
      text
    ensure
      if prior
        ARCHIVE_READ_ENV.each { |key| @env.delete(key) }
        @env.merge!(prior)
      end
    end

    def with_gradle_accessor_capture(name)
      return yield unless @assessment_host['gradle_accessor_capture'] && AssessmentAndroidSDKPlatform::ANDROID_COMMANDS.include?(name)

      gradle = @env.fetch('GRADLE_USER_HOME')
      unless @gradle_accessor_directory
        directory = File.join(@control, 'delegated-gradle-accessor-observations')
        Dir.mkdir(directory, 0o700)
        @gradle_accessor_directory = directory
      end
      script = File.join(gradle, 'init.d', 'mobi-gradle-accessors.gradle')
      raise Failure, 'Gradle accessor observer target already exists' if File.exist?(script) || File.symlink?(script)

      FileUtils.cp(File.join(@work, 'scripts', 'maintenance', 'adapters', 'delegated_gradle_controls.gradle'), script)
      keys = %w[MOBI_GRADLE_CONTROL_OUTPUT MOBI_GRADLE_CONTROL_WORK MOBI_GRADLE_CONTROL_NONCE]
      prior = @env.slice(*keys)
      nonce = @native.nonce
      @env.merge!(keys.zip([@gradle_accessor_directory, @work, nonce]).to_h)
      text = yield
      if name == 'android-build-debug'
        proof = AssessmentGradleAccessorScope.capture(@work, gradle, @gradle_accessor_directory, nonce)
        write_evidence(AssessmentGradleAccessorScope::FILE, proof)
      end
      text
    ensure
      if prior
        keys.each { |key| @env.delete(key) }
        @env.merge!(prior)
        File.unlink(script)
      end
    end

    def observe_local_klibs(name)
      keys = %w[JAVA_TOOL_OPTIONS MOBI_KLIB_WORK MOBI_KLIB_CACHE MOBI_KLIB_HOME MOBI_KLIB_EVIDENCE MOBI_SWIFT_ARCHIVE_EVIDENCE
        MOBI_NATIVE_COMPILER_JAR_EVIDENCE MOBI_NATIVE_COMPILER_JDK_EVIDENCE MOBI_NATIVE_BUNDLED_LIBRARY_EVIDENCE MOBI_SIM_TEST_STDLIB_EVIDENCE MOBI_SIM_TEST_DEVELOPER_DIR MOBI_SWIFT_EXPORTER_JAR_EVIDENCE MOBI_SWIFT_EXPORTER_JDK_EVIDENCE MOBI_JVM_IMAGE_EVIDENCE MOBI_XCODE_APP_LINKER_TRACE]
      prior = @env.slice(*keys)
      @env['MOBI_SWIFT_ARCHIVE_EVIDENCE'] = '1'
      @env['MOBI_XCODE_APP_LINKER_TRACE'] = '1'
      if @resource_jar_agent
        output = File.join(@control, 'ios-klibs', name)
        native_compiler_output = File.join(@control, 'ios-native-compiler-jar', name)
        native_jdk_output = File.join(@control, 'ios-native-compiler-jdk', name)
        bundled_output = File.join(@control, 'ios-native-bundled-libraries', name)
        exporter_output = File.join(@control, 'swift-exporter-jar', name)
        image_output = File.join(File.dirname(@resource_jar_agent), 'jvm-image-' + name)
        @exporter_jdk_root = File.join(File.dirname(@resource_jar_agent), 'swift-exporter-runtime-jdk')
        runtime_jdk_output = File.join(@exporter_jdk_root, name)
        FileUtils.mkdir_p([output, native_compiler_output, native_jdk_output, bundled_output, exporter_output, image_output, runtime_jdk_output], mode: 0o700)
        @env.merge!('JAVA_TOOL_OPTIONS' => [prior['JAVA_TOOL_OPTIONS'], "-javaagent:#{@resource_jar_agent}"].compact.join(' '),
          'MOBI_KLIB_WORK' => @work, 'MOBI_KLIB_CACHE' => @cache, 'MOBI_KLIB_HOME' => @env.fetch('HOME'), 'MOBI_KLIB_EVIDENCE' => output,
          'MOBI_NATIVE_COMPILER_JAR_EVIDENCE' => native_compiler_output, 'MOBI_NATIVE_COMPILER_JDK_EVIDENCE' => native_jdk_output,
          'MOBI_NATIVE_BUNDLED_LIBRARY_EVIDENCE' => bundled_output,
          'MOBI_SWIFT_EXPORTER_JAR_EVIDENCE' => exporter_output, 'MOBI_JVM_IMAGE_EVIDENCE' => image_output,
          'MOBI_SWIFT_EXPORTER_JDK_EVIDENCE' => runtime_jdk_output)
        if name == 'ios-test'
          stdlib_output = File.join(@control, 'ios-simulator-stdlib')
          FileUtils.mkdir_p(stdlib_output, mode: 0o700)
          @env['MOBI_SIM_TEST_STDLIB_EVIDENCE'] = stdlib_output
          @env['MOBI_SIM_TEST_DEVELOPER_DIR'] = @assessment_host.fetch('developer_dir')
        end
      end
      java = @env.fetch('JAVA_HOME') if image_output
      image_before = AssessmentJvmSystemImage.sample(java) if image_output
      runtime_before = AssessmentMappedJdk.sample(java) if runtime_jdk_output
      test_output_before = AssessmentSimulatorTestOutput.snapshot(@work)
      developer = @assessment_host.fetch('developer_dir')
      driver_before = AssessmentIosAppLinkDriver.snapshot(developer)
      linker_before = AssessmentIosAppLinker.snapshot(developer)
      simulator_sdk = (@ios_simulator_sdk ||= AssessmentIosSdkStub.sdk_path(developer))
      sdk_stubs_before = AssessmentIosSdkStub.snapshots(developer, simulator_sdk)
      sdk_inventory_before = AssessmentIosSdkInventory.snapshot(developer, simulator_sdk)
      start_ns = Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond)
      text = yield
      (@klib_command_windows ||= {})[name] = { 'start_ns' => start_ns, 'end_ns' => Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond) }
      sdk_stubs_after = AssessmentIosSdkStub.snapshots(developer, simulator_sdk)
      linker_after = AssessmentIosAppLinker.snapshot(developer)
      driver_after = AssessmentIosAppLinkDriver.snapshot(developer)
      (@simulator_test_output_windows ||= {})[name] = @klib_command_windows.fetch(name).merge(
        'before' => test_output_before, 'after' => AssessmentSimulatorTestOutput.snapshot(@work))
      if image_output
        (@exporter_image_windows ||= {})[name] = @klib_command_windows.fetch(name).merge('before' => image_before,
          'after' => AssessmentJvmSystemImage.sample(java))
      end
      if runtime_jdk_output
        (@runtime_jdk_windows ||= {})[name] = @klib_command_windows.fetch(name).merge('before' => runtime_before,
          'after' => AssessmentMappedJdk.sample(java))
      end
      if exporter_output
        (@swift_exporter_jar_windows ||= {})[name] = @klib_command_windows.fetch(name).merge(
          'producer_identity' => AssessmentSwiftExporterLocalJar.fingerprint(@work))
      end
      archive = MobiSwiftExport::ArchiveEvidence.linked_archive(@work, name, start_ns)
      (@swift_archive_links ||= {})[name] = archive
      log_sha256 = @report.fetch('commands').last.fetch('sha256')
      driver_selection = AssessmentIosAppLinkDriver.selection(text, @work, name, developer)
      driver = @klib_command_windows.fetch(name).merge('before' => driver_before, 'after' => driver_after, 'log_sha256' => log_sha256,
        'selection' => driver_selection, 'archive_link_receipt_sha256' => Maintenance.digest(archive))
      (@ios_app_link_drivers ||= {})[name] = driver
      linker = { 'before' => linker_before, 'after' => linker_after, 'log_sha256' => log_sha256,
        'selection' => AssessmentIosAppLinker.selection(text, @work, name, developer, driver_selection),
        'driver_observation_sha256' => Maintenance.digest(driver) }
      (@ios_app_linkers ||= {})[name] = linker
      (@ios_sdk_inventories ||= {})[name] = AssessmentIosSdkInventory.observe(@work, name, developer, simulator_sdk,
        sdk_inventory_before, archive, linker)
      stub_inputs = AssessmentIosSdkStub.dependencies(@work, name, developer, simulator_sdk, archive)
      @ios_sdk_stubs ||= {}
      AssessmentIosSdkStub::LIBRARIES.each_key do |library|
        windows = (@ios_sdk_stubs[AssessmentIosSdkStub.proof(library)] ||= {})
        windows[name] = { 'before' => sdk_stubs_before.fetch(library), 'after' => sdk_stubs_after.fetch(library),
          'dependency_input' => stub_inputs[library], 'linker_observation_sha256' => Maintenance.digest(linker) }
      end
      text
    ensure
      keys.each { |key| @env.delete(key) }
      @env.merge!(prior)
    end

    def classify_command(name, text, code)
      # These qualify the harness and its historical fixtures, not the changed
      # library's runtime behavior. A broken prerequisite is inconclusive.
      return 'infrastructure' if name == 'maintenance-contracts' && code != 0
      return 'infrastructure' if code != 0 && text.match?(/(?:Error occurred during initialization of (?:VM|boot layer)|Could not start recording|Failure when starting JFR|Unrecognized VM option)/)
      super
    end

    def self.prerequisite_environment(environment)
      environment.reject { |name, _value| name.start_with?('MOBI_') }
    end

    def self.archive_inspection_priority(owners)
      result = { 'schema' => 1, 'state' => 'incomplete', 'scope' => 'inspection_priority_not_ownership',
        'references' => [], 'gaps' => [] }
      return result.merge('gaps' => ['archive_priority_capture_unavailable']) unless owners['state'] == 'collected'
      capture = owners.fetch('compiler_classpaths'); plugins = owners.fetch('selected_plugin_artifacts')
      inputs = capture.fetch('inputs')
      raise Failure, 'archive_priority_capture_limit' unless inputs.is_a?(Hash) && inputs.size <= AssessmentClasspaths::MAX_INPUTS &&
        plugins.is_a?(Hash) && plugins.size <= AssessmentOwnership::MAX_PLUGINS &&
        JSON.generate([capture, plugins]).bytesize <= AssessmentClasspaths::MAX_TEXT
      references = []
      add = lambda do |path, identity|
        AssessmentClasspaths.token!(path)
        AssessmentOwnership.identity!(identity)
        # Source/SDK inputs retain their own attribution paths. A downloaded-byte
        # hint only allocates inspection; it does not certify a Maven owner.
        if path.match?(%r{\A\{(?:cache|home)\}/.+\.jar\z})
          references << { 'path' => path, 'identity' => identity.slice('sha256', 'bytes') }
        end
      end
      inputs.each do |path, input|
        raise Failure, 'archive_priority_capture_invalid' unless input.is_a?(Hash) && %w[fingerprinted incomplete].include?(input['state'])
        next unless input['state'] == 'fingerprinted' && input.dig('identity', 'kind') == 'file'
        next if input['identity']['bytes'] == 0
        add.call(path, input['identity'])
      end
      plugins.each { |path, identity| add.call(path, identity) }
      result.merge('state' => 'collected', 'references' => references.uniq.sort_by { |row| [row['path'], Maintenance.digest(row['identity'])] },
        'source_bindings' => { 'compiler_classpaths_sha256' => Maintenance.digest(capture), 'selected_plugins_sha256' => Maintenance.digest(plugins) })
    rescue KeyError, TypeError, NoMethodError
      raise Failure, 'archive_priority_capture_invalid'
    end

    def native_setup(simulator: true)
      super
      # This cache is owned and removed with this phase. Do not share candidate
      # packages with the baseline or reuse test DerivedData for the Debug build.
      @env['MOBI_XCODE_PACKAGES_DIR'] = File.join(@cache, 'swiftpm-checkouts')
      @env['MOBI_ASSESS_SWIFT_LOCK'] = '1'
      @report['environment']['swift_package_checkouts'] = 'phase_owned_test_and_build_only'
      lock_path = File.join(@work, AssessmentSwiftResolver::LOCK)
      begin
        @assessment_swift_lock = AssessmentSwiftProvider.lock(File.binread(lock_path))
      rescue Failure, Errno::ENOENT => error
        @report['swift_checkout_capture_gap'] = error.is_a?(Failure) ? error.message : 'swift_checkout_lock_missing'
      end
      prepare_controlled_swift_packages if @assessment_host['controlled_swift_seed']
      # Reuse the existing observer in the owned Gradle home. Its unsupported
      # transform/AGP APIs keep their explicit gaps; version guards stay intact.
      init = File.join(@env.fetch('GRADLE_USER_HOME'), 'init.d')
      FileUtils.mkdir_p(init)
      FileUtils.cp(File.join(@work, 'scripts/maintenance/adapters/delegated_resolution.gradle'), File.join(init, 'mobi-evidence.gradle'))
      @env['MOBI_ASSESS_ANDROID_TRANSFORM'] = '1'
      @env['MOBI_ASSESS_DELEGATED_SELECTION'] = '1'
      @resource_jar_agent = AssessmentAndroidResourceJar.prepare(@control, @env.fetch('JAVA_HOME'))
      capture = AssessmentProviderTrace.start(@control, @env.fetch('JAVA_HOME'), @assessment_host['provider_targets'])
      options = capture.delete('java_tool_options')
      @provider_capture = capture
      write_evidence('provider-method-capture', capture)
      @env['JAVA_TOOL_OPTIONS'] = [@env['JAVA_TOOL_OPTIONS'], @native.tag, options].compact.join(' ') if options
    end

    def prepare_controlled_swift_packages
      require_relative 'lib/assessment_swift_resolver'
      seed = @assessment_host.fetch('controlled_swift_seed')
      @report['environment']['swift_mobile_build_maven'] = @assessment_host['maven_central_url'] if seed['build_maven_endpoint']
      path = seed.fetch('path')
      AssessmentPacket.reference!(path, seed.fetch('sha256'))
      input = JSON.parse(File.read(path))
      lock = File.join(@work, AssessmentSwiftResolver::LOCK)
      bytes = File.binread(lock)
      pins = JSON.parse(bytes).fetch('pins')
      if seed['verify_all_pins']
        @controlled_swift_pins = AssessmentSwiftResolver.locked_source_pins(bytes)
        @controlled_swift_lock_sha256 = Digest::SHA256.hexdigest(bytes)
      end
      selection = seed.fetch('selection')
      @controlled_swift_pin = pins.find { |pin| pin['identity'] == selection.fetch('identity') }
      version = selection.fetch(@report['phase'] == 'candidate' ? 'version' : 'baseline')
      unless @controlled_swift_pin&.dig('state', 'version') == version &&
             (@report['phase'] != 'candidate' || @controlled_swift_pin.dig('state', 'revision') == selection.fetch('revision'))
        raise Failure, 'Controlled Swift lock does not bind the selected phase'
      end
      @controlled_swift_environment = AssessmentSwiftResolver.local_package_environment(input, pins,
        config: File.join(@cache, 'swift-git-config'), home: @env.fetch('HOME'), temp: @env.fetch('TMPDIR'),
        developer: @assessment_host.fetch('developer_dir')).reject { |key, _| %w[PATH LC_ALL].include?(key) }
      package_cache = File.join(@cache, 'swiftpm-artifacts')
      FileUtils.mkdir_p(File.join(package_cache, 'artifacts'))
      FileUtils.cp(input.fetch('archive').fetch('path'), File.join(package_cache, 'artifacts'))
      @controlled_swift_environment['MOBI_XCODE_LOCAL_PACKAGE_CACHE'] = package_cache
      @controlled_swift_checks = []
      with_controlled_swift_packages do
        command('swift-lock-resolution', ['/usr/bin/xcodebuild', '-resolvePackageDependencies', '-project',
          File.join(@work, 'ios-app/module.xcodeproj'), '-scheme', 'app', '-scmProvider', 'system',
          '-packageCachePath', package_cache, '-clonedSourcePackagesDirPath', @env.fetch('MOBI_XCODE_PACKAGES_DIR'),
          '-derivedDataPath', File.join(@output, 'swift-lock-derived'), '-onlyUsePackageVersionsFromResolvedFile'])
        record_controlled_swift_checkout('swift-lock-resolution')
      end
    end

    def with_controlled_swift_packages
      prior = @env
      @env = @env.merge(@controlled_swift_environment) if @controlled_swift_environment
      yield
    ensure
      @env = prior
    end

    def record_selected_swift_checkouts(check)
      return unless AssessmentSwiftProvider::CHECKS.include?(check) && @assessment_swift_lock

      path = File.join(@work, AssessmentSwiftResolver::LOCK)
      sha = Maintenance.file_sha(path) if File.file?(path) && !File.symlink?(path)
      @assessment_swift_observations ||= {}
      @assessment_swift_observations[check] = AssessmentSwiftProvider.observe(@assessment_swift_lock, @env.fetch('MOBI_XCODE_PACKAGES_DIR'), sha)
      write_evidence(File.basename(AssessmentSwiftProvider::FILE, '.json'), { 'schema' => 1, 'phase' => @report.fetch('phase'),
        'lock_sha256' => @assessment_swift_lock.fetch('sha256'), 'observations' => @assessment_swift_observations })
    end

    def record_controlled_swift_checkout(check)
      pin = @controlled_swift_pin
      identity = pin.fetch('identity')
      lock_sha = Maintenance.file_sha(File.join(@work, AssessmentSwiftResolver::LOCK))
      witness = { 'phase' => @report.fetch('phase'), 'identity' => identity, 'version' => pin.dig('state', 'version'), 'lock_sha256' => lock_sha }
      if @controlled_swift_pins
        raise Failure, 'Generated workspace changed the Swift lock during qualification' unless lock_sha == @controlled_swift_lock_sha256

        witness['pins'] = @controlled_swift_pins.to_h do |name, locked|
          [name, locked.merge('revision' => verified_swift_checkout(name, locked.fetch('revision')))]
        end
        witness['checkout_revision'] = witness['pins'].fetch(identity).fetch('revision')
      else
        witness['checkout_revision'] = verified_swift_checkout(identity, pin.dig('state', 'revision'))
      end
      @controlled_swift_checks << check
      write_evidence('swift-locked-input', witness.merge('checks' => @controlled_swift_checks))
    end

    def verified_swift_checkout(identity, locked_revision)
      path = File.join(@env.fetch('MOBI_XCODE_PACKAGES_DIR'), 'checkouts', identity)
      revision = AssessmentSwiftResolver.local_git(@controlled_swift_environment.merge('PATH' => '/usr/bin:/bin', 'GIT_NO_REPLACE_OBJECTS' => '1'),
        '-C', path, 'rev-parse', '--verify', 'HEAD').strip
      raise Failure, "Generated workspace changed the selected Swift checkout for #{identity}" unless revision == locked_revision

      revision
    end

    def observe_native!
      super
      AssessmentProviderTrace.files!(@control) if @provider_capture && @provider_capture['state'] == 'enabled'
    end

    def capture_owner_inputs
      producers = Dir.glob(File.join(@work, 'build', '**', 'kotlin_cli_traces.jsonl')) +
        Dir.glob(File.join(@cache, 'gradle/mobi-delegated-evidence/*.json'))
      raise Failure, 'build_input_producer_limit' if producers.size > 256 || producers.sum { |path| File.size(path) } > 16 * 1024 * 1024
      # Preserve bounded raw producers before interpretation so unsupported
      # schemas remain diagnosable after successful workspace cleanup.
      bytes = 0
      raw = producers.sort.map do |path|
        prefix = path.start_with?(@work + '/') ? @work : @cache
        BuildInputs.safe_file!(path, prefix)
        body = File.binread(path); bytes += body.bytesize
        raise Failure, 'build_input_producer_limit' if bytes > 16 * 1024 * 1024
        { 'source' => (prefix == @work ? '{work}' : '{cache}') + path.delete_prefix(prefix),
          'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize, 'base64' => Base64.strict_encode64(body) }
      end
      write_evidence('owner-producers', { 'scope' => 'raw_owned_producers_not_interpretation_or_approval', 'files' => raw })
      settings = JSON.parse(File.read(File.join(@control, 'effective-settings.json')))
      versions = settings.values.flat_map { |fragments| fragments.values.map { |fragment| fragment.dig('kotlin', 'version') } }.compact.uniq
      raise Failure, 'ambiguous_executed_compiler_version' unless versions.size == 1 && versions.first.is_a?(String)
      raise Failure, 'executed_toolchain_version_unavailable' unless @version.is_a?(String) && @report['toolchain_version'] == @version
      extra = {}
      if (sdk = @env['ANDROID_SDK_ROOT'])
        raise Failure, 'compiler_input_sdk_not_private' unless @output && !File.symlink?(sdk) && File.realpath(sdk).start_with?(File.realpath(@output) + '/')
        extra['{sdk}'] = sdk
      end
      BuildInputs.capture(@work, @cache, @env.fetch('HOME'), @control, compiler_version: versions.first, extra_roots: extra)
      traces = JSON.parse(File.read(File.join(@control, 'compiler-traces.json')))
      plugins = JSON.parse(File.read(File.join(@control, 'selected-plugin-artifacts.json')))
      delegated = JSON.parse(File.read(File.join(@control, 'delegated-graphs.json')))
      delegated.each { |packet| BuildInputs.delegated!(packet.fetch('data')) }
      %w[compiler-traces selected-plugin-artifacts delegated-graphs].each do |name|
        write_evidence(name, JSON.parse(File.read(File.join(@control, name + '.json'))))
      end
      classpaths = AssessmentClasspaths.capture(traces, settings, { '{work}' => @work, '{cache}' => @cache, '{home}' => @env.fetch('HOME') }.merge(extra), compiler_version: versions.first)
      classpaths['android_sdk_command_stability'] = AssessmentAndroidSDKPlatform.command_stability(classpaths, traces,
        @sdk_command_windows, compiler_version: versions.first)
      resource_reads = AssessmentAndroidResourceJar.capture(@resource_jar_agent, @sdk_command_windows)
      classpaths['android_resource_jar_reads'] = resource_reads if resource_reads
      sdk_reads = AssessmentAndroidResourceJar.capture(@resource_jar_agent, @sdk_command_windows, scope: :sdk)
      classpaths['android_sdk_jar_reads'] = sdk_reads if sdk_reads
      if @native
        classpaths[AssessmentAndroidResourceJar::MAPLIBRE_CAPTURE] = AssessmentAndroidResourceJar.capture(
          @resource_jar_agent, @sdk_command_windows, scope: :maplibre)
        classpaths[AssessmentAndroidResourceJar::GEOJSON_CAPTURE] = AssessmentAndroidResourceJar.capture(
          @resource_jar_agent, @sdk_command_windows, scope: :geojson)
        classpaths[AssessmentAndroidResourceJar::AAR_CAPTURE] = AssessmentAndroidResourceJar.capture_aar_members(
          @resource_jar_agent, @sdk_command_windows)
      end
      output_snapshots = AssessmentAndroidOutputs.capture(@resource_jar_agent, @sdk_command_windows)
      classpaths['android_output_directory_snapshots'] = output_snapshots if output_snapshots
      if @native
        java = @env.fetch('JAVA_HOME')
        classpaths.merge!(AssessmentJvmSystemImage.capture_android(@resource_jar_agent, java, @jvm_image_windows))
        classpaths[AssessmentJvmCompilerJar::CAPTURE] = true
        classpaths[AssessmentSimulatorTestOutput::PROOF] = @simulator_test_output_windows
        classpaths[AssessmentNativeCompilerJar::PROOF] = AssessmentNativeCompilerJar.capture(
          File.join(@control, 'ios-native-compiler-jar'), @klib_command_windows)
        classpaths[AssessmentNativeRuntimeJdk::PROOF] = AssessmentNativeRuntimeJdk.capture(
          File.join(@control, 'ios-native-compiler-jdk'), @runtime_jdk_windows)
        classpaths[AssessmentSimulatorStdlib::BUNDLED_PROOF] = AssessmentSimulatorStdlib.capture_bundled(
          File.join(@control, 'ios-native-bundled-libraries'), @klib_command_windows)
        classpaths[AssessmentJvmSystemImage::EXPORTER_PROOF] = AssessmentJvmSystemImage.capture(@resource_jar_agent, java, @exporter_image_windows,
          modules: [AssessmentJvmSystemImage::EXPORTER_MODULE], commands: AssessmentJvmSystemImage::EXPORTER_COMMANDS)
      end
      klib_snapshots = AssessmentLocalKlibs.capture(File.join(@control, 'ios-klibs'), @klib_command_windows)
      classpaths['ios_local_klib_snapshots'] = klib_snapshots if klib_snapshots
      test_stdlib = AssessmentSimulatorStdlib.capture(File.join(@control, 'ios-simulator-stdlib'), @klib_command_windows&.fetch('ios-test', nil))
      classpaths['ios_simulator_test_stdlib'] = test_stdlib if test_stdlib
      if @swift_archive_links
        classpaths['swift_export_archive_links'] = @swift_archive_links
        classpaths[AssessmentIosAppLinkDriver::PROOF] = @ios_app_link_drivers
        classpaths[AssessmentIosAppLinker::PROOF] = @ios_app_linkers
        classpaths.merge!(@ios_sdk_stubs)
        classpaths[AssessmentIosSdkInventory::PROOF] = @ios_sdk_inventories
        complete_archive_links = @swift_archive_links.keys.sort == AssessmentLocalKlibs::COMMANDS.sort &&
          @swift_archive_links.values.all? { |row| row['state'] == 'app_linked_archive_bytes_matched' && row['kotlin'] == versions.first }
        unless complete_archive_links
          classpaths['gaps'] = Array(classpaths['gaps']) | ['swift_export_app_archive_bytes_unproven']
        end
        unless complete_archive_links && @swift_archive_links.values.all? { |row| row.dig('implicit_stdlib', 'state') == 'matched' }
          classpaths['gaps'] = Array(classpaths['gaps']) | ['swift_export_native_stdlib_bytes_unproven']
        end
        unless complete_archive_links && @swift_archive_links.values.all? { |row| row.dig('platform_klibs', 'state') == 'matched' }
          classpaths['gaps'] = Array(classpaths['gaps']) | ['swift_export_platform_klib_bytes_unproven']
        end
        unless complete_archive_links && @swift_archive_links.values.all? { |row| row.dig('skparagraph', 'state') == 'matched' }
          classpaths['gaps'] = Array(classpaths['gaps']) | ['swift_export_skparagraph_members_unproven']
        end
      end
      write_evidence('compiler-classpaths', classpaths)
      owners = { 'state' => 'collected', 'compiler_version' => versions.first, 'toolchain_version' => @version,
        'effective_settings' => settings, 'effective_settings_sha256' => Maintenance.digest(settings),
        'invocations' => classpaths.fetch('invocations'), 'compiler_classpaths' => classpaths, 'compiler_traces_sha256' => Maintenance.digest(traces),
        'swift_exporter_local_jar' => AssessmentSwiftExporterLocalJar.capture(File.join(@control, 'swift-exporter-jar'), @swift_exporter_jar_windows),
        'selected_plugin_artifacts' => plugins,
        'delegated_graphs' => delegated, 'complete_target_graph' => BuildInputs.delegated_complete?(delegated) }
      owners['local_android_archive_outputs'] = AssessmentNonJarOwnership.capture_local(@work, traces, owners)
      if @native
        owners[AssessmentSwiftExporterRuntimeJdk::PROOF] = AssessmentSwiftExporterRuntimeJdk.capture(@exporter_jdk_root, @runtime_jdk_windows)
      end
      owners
    rescue Failure, KeyError, TypeError, NoMethodError, JSON::ParserError, Errno::ENOENT => error
      { 'state' => 'incomplete', 'gaps' => [error.is_a?(Failure) ? error.message : 'build_input_capture_unavailable'] }
    end

    def run
      AssessmentQualification.disk_preflight!(@output)
      # Static/contract validation belongs to the same candidate packet. Managed
      # tools are cloned, not installed from PATH or shared as mutable state.
      quality = @assessment_host['quality_store']
      raise Failure, 'managed_quality_store_unavailable' unless quality && File.directory?(quality) && !File.symlink?(quality)
      target = File.join(@work, '.quality')
      _, copied = Open3.capture2e('/bin/cp', '-cR', quality, target)
      unless copied.success?
        raise Failure, 'unsafe_partial_quality_snapshot' if File.symlink?(target)
        FileUtils.remove_entry_secure(target) if File.exist?(target)
        FileUtils.cp_r(quality, target)
      end
      self.class.prepare_index(@work, @manifest.keys, @control)
      @report['assessment_source_index'] = { 'scope' => 'owned_staged_source_copy', 'source_sha256' => Maintenance.digest(@manifest) }
      native = @native
      native_environment = @env
      begin
        # Contracts own synthetic process/resource fixtures; they run before
        # native setup, outside the native JVM observer's workspace prefix scan.
        @native = nil
        # Nested contract executors own their control paths and nonces. They
        # must never inherit this outer executor's result/control variables.
        @env = self.class.prerequisite_environment(native_environment)
        prerequisite = catch(:outcome) do
          command('static-quality', [File.join(@work, 'scripts/ci/run_job.sh'), 'quality-check'])
          command('maintenance-contracts', [File.join(@work, 'scripts/ci/run_job.sh'), 'quality-contracts'])
          'passed'
        end
      ensure
        @native = native
        @env = native_environment
      end
      if prerequisite != 'passed'
        @report['assessment_prerequisite_outcome'] = prerequisite
        RunStore.atomic(File.join(@control, 'evidence.json'), @report)
        return prerequisite
      end
      if (seed = @assessment_host['maven_cache_seed'])
        AssessmentMavenCacheSeed.stage(seed, toolchain: @version, home: @env.fetch('HOME'), cache: @cache)
        write_evidence('maven-cache-seed', AssessmentMavenCacheSeed.phase_receipt(seed, @report.fetch('phase')))
      end
      outcome = super
      begin
        # Capture once before inspection, so incidental cache files cannot spend
        # the entire bounded allowance ahead of fingerprinted compiler inputs.
        owners = capture_owner_inputs
        priority = self.class.archive_inspection_priority(owners)
        write_evidence('archive-inspection-inputs', priority)
        fingerprints = File.join(@control, 'downloaded-artifacts.json')
        text, error, status = Open3.capture3('/usr/bin/python3', File.expand_path('assessment_provenance.py', __dir__),
          @cache, ENV.fetch('HOME'), fingerprints, File.join(@control, 'archive-inspection-inputs.json'))
        raise Failure, 'archive_metadata_scanner_failed' unless status.success? && text.bytesize <= 32 * 1024 * 1024
        data = JSON.parse(text)
        inspection = data.fetch('archive_inspection')
        raise Failure, 'archive_priority_manifest_binding_failed' unless inspection['manifest_sha256'] == @report.fetch('archive-inspection-inputs').fetch('sha256') &&
          inspection['manifest_sha256'] == Maintenance.file_sha(File.join(@control, 'archive-inspection-inputs.json')) &&
          inspection['source_bindings'] == priority.fetch('source_bindings', {})
        data['owner_inputs'] = owners
        data['selected_artifact_bindings'] = AssessmentOwnership.derive(data)
        if owners['state'] == 'collected' && data['selected_artifact_bindings']['scopes'].any?
          explicit = owners.fetch('compiler_classpaths').fetch('inputs').values
          selections = AssessmentEmbeddedClasses.selection(data.fetch('archives'), data.fetch('selected_artifact_bindings'), explicit)
          capture = AssessmentEmbeddedClasses.capture({ 'cache' => @cache, 'home' => @env.fetch('HOME') }, selections,
            controls: @control, toolchain: @version)
          write_evidence('embedded-classes', capture)
          if selections.any? && (tools = AssessmentEmbeddedPublisher.capture_tools(@cache, @control))
            write_evidence('embedded-publisher-tools', tools)
          end
        end
        antlr = AssessmentEmbeddedAntlr.selection(data, data.fetch('selected_artifact_bindings'))
        if antlr
          write_evidence('embedded-antlr-inputs', AssessmentEmbeddedAntlr.capture(@cache, @control, JSON.parse(File.read(fingerprints)), antlr))
        end
        locks = @manifest.keys.grep(%r{(?:^|/)Package\.resolved\z}).to_h do |path|
          body = File.read(File.join(@work, path))
          parsed = JSON.parse(body)
          raise Failure, 'unsupported_swift_lock_format' unless parsed['version'] == 3 && parsed['pins'].is_a?(Array)
          [path, { 'sha256' => Digest::SHA256.hexdigest(body), 'pins' => parsed['pins'] }]
        end
        data['swift_locks'] = locks
        write_evidence('assessment-provenance', data)
        debug_passed = @report.fetch('commands').any? { |job| job.values_at('check', 'classification', 'exit') == ['android-build-debug', 'passed', 0] }
        roots = { 'cache' => @cache, 'home' => @env.fetch('HOME') }
        exclusion_inputs = AssessmentExclusionChecks.capture(@report.fetch('phase'), data, platform: Etc.uname.fetch(:sysname),
          debug_passed: debug_passed) do |carrier|
          root = roots.fetch(carrier.fetch('scope'))
          path = File.join(root, carrier.fetch('path'))
          BuildInputs.safe_file!(path, root)
          path
        end
        write_evidence(AssessmentExclusionChecks::FILE, exclusion_inputs)
      rescue StandardError => error
        @report['provenance_failure'] = error.is_a?(Failure) ? error.message : error.class.name
      ensure
        RunStore.atomic(File.join(@control, 'evidence.json'), @report)
      end
      outcome
    rescue Failure => error
      @report['failure'] = error.message
      RunStore.atomic(File.join(@control, 'evidence.json'), @report)
      'missing'
    end
  end
end

if $PROGRAM_NAME == __FILE__
  # Preserve the explicitly selected supported repository endpoint. This is never
  # an automatic retry fallback and is part of the bound host-input receipt.
  source, output, cache, host_file, profile = ARGV
  check = Maintenance::AssessmentCheck.new(source, output, cache, host_file, profile)
  status = check.run
  status = 'infrastructure' if check.report['evidence_failure']
  evidence = File.join(File.dirname(ENV.fetch('MOBI_RESULT_PATH')), 'evidence.json')
  Maintenance::RunStore.atomic(ENV.fetch('MOBI_RESULT_PATH'), { 'schema' => 1, 'check' => 'toolchain-mobile', 'phase' => ENV.fetch('MOBI_PHASE'),
    'status' => status, 'evidence_sha256' => File.file?(evidence) ? Maintenance.file_sha(evidence) : nil })
  exit(status == 'passed' ? 0 : 1)
end
