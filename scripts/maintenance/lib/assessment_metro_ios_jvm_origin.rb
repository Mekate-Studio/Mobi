# frozen_string_literal: true

require_relative 'assessment_metro_jvm_origin'

module Maintenance
  # The same direct class-origin witness as the JVM compiler replay, driven by
  # the captured Kotlin/Native java-exec and simulator library compilation.
  class AssessmentMetroIosJvmOrigin < AssessmentMetroJvmOrigin
    ORIGIN = 'shared_core_ios_simulator_compiler_jvm_factory_code_source'
    MAVEN_INPUT = %r{\A\{home\}/Library/Caches/JetBrains/Kotlin/\.m2\.cache/([A-Za-z0-9._/-]+\.(?:jar|klib))\z}
    MAIN = 'org.jetbrains.kotlin.cli.utilities.MainKt'
    TARGET = 'ios_simulator_arm64'
    DIST_ROOT = 'kotlin-native-prebuilt-macos-aarch64-2.5.0'
    DIST_IDENTITY = { 'bytes' => 291_209_946, 'sha256' => '70c5e9fd067b3f687ab9f176842b353972cbd675945cf2ed4a1f298c21112d19' }.freeze
    NATIVE_JAR = 'konan/lib/kotlin-native-compiler-embeddable.jar'
    TROVE = 'konan/lib/trove4j.jar'
    DIST_MEMBERS = ['konan/konan.properties', 'konan/lib', 'konan/nativelib', "konan/targets/#{TARGET}",
      'klib/common/stdlib', "klib/platform/#{TARGET}"].freeze
    PLATFORM = %r{\Aklib/platform/ios_simulator_arm64/org\.jetbrains\.kotlin\.native\.platform\.[A-Za-z0-9_]{1,80}\z}

    def initialize(source, output, metro_report, row, metro_directory, kotlin_path, config)
      @archive = config.fetch('distribution')
      @maven_seed = config['maven_seed']
      @distribution = File.join(output, 'ios-jvm-origin-native')
      @home = File.join(output, 'ios-jvm-origin-home')
      verify_file!(@archive, DIST_IDENTITY)
      super(source, output, metro_report, row, metro_directory, kotlin_path, File.dirname(@archive))
    end

    def phase_plan(phase)
      prefix = "native/#{@native}/steps/#{phase}-toolchain-mobile/"
      traces = native_file(prefix, 'compiler-traces.json')
      classpaths = native_file(prefix, 'compiler-classpaths.json')
      downloads = native_file(prefix, 'downloaded-artifacts.json')
      resources = native_file(prefix, 'native-resources.json')
      calls = BuildInputs.invocations(traces, compiler_version: SERVICE::VERSION, include_arguments: true, include_timing: true)
      matches = calls.select do |call|
        call.values_at('module', 'platform', 'producer') == [compilation_module, 'iosSimulatorArm64', 'konanc'] &&
          call.fetch('arguments').include?(native_output)
      end
      raise Failure, 'Metro iOS replay has no unique Mobi main compilation' unless matches.one?

      call = matches.first
      args = call.fetch('arguments')
      captured = classpaths.fetch('invocations').find { |item| item['span_id'] == call['span_id'] }
      unless classpaths['traces_sha256'] == Maintenance.digest(traces) && captured &&
             captured.values_at('arguments_sha256', 'plugins', 'input_errors', 'input_gaps') == [call['arguments_sha256'], call['plugins'], [], []] &&
             args.include?('-produce=library') && args.include?("-target=#{TARGET}") && args.count(native_output) == 1
        raise Failure, 'Metro iOS replay arguments differ from the selected Mobi simulator compilation'
      end

      native = SERVICE::NATIVE.derive(classpaths.fetch('native_compiler_defining_jar'), traces, downloads, SERVICE::VERSION)
      native_event = native.fetch('bindings', []).find { |entry| entry['span_id'] == call['span_id'] }
      unless native['state'] == SERVICE::NATIVE::MATCHED && native_event && native_event['operation'] == 'library_compilation'
        raise Failure, 'Metro iOS replay has no verified Kotlin/Native compiler JAR'
      end
      name = native.fetch('distribution_jar').delete_suffix('/' + NATIVE_JAR)
      bundled = bundled_libraries(classpaths, native_event, name, args)
      child = java_child(traces, call, name, resources)
      captured_jdk = classpaths.dig('native_compiler_runtime_jdk', native_event.fetch('command'))
      java_home = resources.fetch('java_home')
      java = File.join(java_home, 'bin/java')
      jdk = classpaths.dig('native_compiler_runtime_jdk', native_event.fetch('command'), 'before')
      jdk_event = captured_jdk.fetch('events').select { |event| event['pid'] == native_event.fetch('pid') }
      unless jdk['home_sha256'] == Digest::SHA256.hexdigest(java_home) && jdk_event.one? &&
             jdk_event.first.fetch('files').transform_values { |row| row.slice('sha256','bytes') } ==
               jdk.fetch('files').transform_values { |row| row.slice('sha256','bytes') }
        raise Failure, 'Metro iOS replay Java runtime differs from the native invocation'
      end
      version = phase == 'baseline' ? @row.fetch('baseline') : @row.dig('release', 'version')
      plugin = "dev/zacsweers/metro/compiler/#{version}/compiler-#{version}.jar"
      unless call.fetch('plugins').map { |path| maven_path(path) } == [plugin]
        raise Failure, 'Metro iOS replay selected an unexpected plugin'
      end
      archives = args.grep(/\A-library=/).filter_map do |arg|
        path = arg.delete_prefix('-library=')
        maven_path(path) unless local_library?(path)
      end
      raise Failure, 'Metro iOS replay has an unsupported explicit library selection' unless archives.size.between?(1, 32) && args.none? { |arg| arg.start_with?('@') }

      maven = (archives + [plugin]).uniq.to_h do |path|
        identity = downloads.dig('home', 'Library/Caches/JetBrains/Kotlin/.m2.cache/' + path)
        AssessmentOwnership.identity!(identity)
        [path, identity]
      end
      bound = @row.dig('stages', 'qualification', 'binding', 'execution_files').to_h { |file| file.values_at('name', 'sha256') }
      { 'span' => call.slice('span_id', 'trace_id', 'arguments_sha256').merge('target' => TARGET, 'java_exec_span_id' => child.fetch('span_id')),
        'arguments' => args, 'maven' => maven, 'sources' => native_sources(args),
        'java' => java, 'java_sha256' => bound.fetch('java'),
        'jdk_inputs' => jdk.fetch('files').transform_keys { |path| File.join(java_home, path) }.transform_values { |row| row.slice('sha256','bytes') },
        'decoder_sha256' => bound.fetch('assessment_provider_trace.java'), 'plugin' => plugin,
        'native_jar' => native.fetch('identity'), 'bundled' => bundled, 'developer_dir' => resources.fetch('developer_dir'),
        'distribution_archive' => DIST_IDENTITY, 'native_launcher_arguments' => child.fetch('jvm_args') }
    end

    def compilation_module
      MODULE
    end

    def native_output
      "-output={work}/build/tasks/_#{compilation_module}_compileIosSimulatorArm64Debug/#{compilation_module}.klib"
    end

    def local_library?(_path)
      false
    end

    def native_sources(args)
      paths = args.grep(%r{\A\{work\}/#{Regexp.escape(compilation_module)}/src/[A-Za-z0-9_/-]+\.kt\z})
      fragments = args.grep(/\A-Xfragment-sources=/).map { |value| value.delete_prefix('-Xfragment-sources=common:') }
      unless paths.size.between?(1, 100) && paths.uniq == paths && paths.sort == fragments.sort
        raise Failure, 'Metro iOS replay source selection differs from the captured Mobi fragments'
      end
      paths.to_h do |path|
        relative = path.delete_prefix('{work}/')
        [relative, @source.files.fetch(relative).fetch('sha256')]
      end
    end

    def bundled_libraries(classpaths, binding, distribution, args)
      window = classpaths.dig('native_bundled_library_inputs', binding.fetch('command'))
      events = window.fetch('events').select { |event| event['pid'] == binding.fetch('pid') }
      hash = Digest::SHA256.hexdigest(args.join("\0") + "\0")
      unless events.one? && events.first['arguments_sha256'] == hash
        raise Failure, 'Metro iOS replay simulator libraries are missing or ambiguous'
      end
      rows = events.first.fetch('libraries')
      unless rows.size.between?(2, AssessmentSimulatorStdlib::MAX_PLATFORMS + 1) &&
             rows.map { |row| row.fetch('path') }.uniq.size == rows.size &&
             rows.first.fetch('path') == distribution + '/klib/common/stdlib'
        raise Failure, 'Metro iOS replay simulator library inventory changed'
      end
      rows.to_h do |entry|
        path = entry.fetch('path').delete_prefix(distribution + '/')
        unless path == 'klib/common/stdlib' || path.match?(PLATFORM)
          raise Failure, 'Metro iOS replay library is outside the simulator target'
        end
        [path, entry.slice('sha256', 'bytes', 'files')]
      end
    end

    def java_child(traces, call, distribution, resources)
      spans = traces.flat_map { |file| file.fetch('payloads').flat_map { |payload| payload.fetch('resourceSpans') } }
        .flat_map { |resource| resource.fetch('scopeSpans').flat_map { |scope| scope.fetch('spans') } }
      children = spans.select do |span|
        span.values_at('name','traceId','parentSpanId') == ['java-exec', call.fetch('trace_id'), call.fetch('span_id')]
      end
      raise Failure, 'Metro iOS replay has no unique captured Java launcher' unless children.one?

      child = children.first
      attributes = child.fetch('attributes').to_h { |item| [item.fetch('key'), BuildInputs.attribute(item.fetch('value'))] }
      jvm = ['-ea', '-Xmx3G', '-XX:TieredStopAtLevel=1', '-Dfile.encoding=UTF-8', "-Dkonan.home=#{distribution}",
        '--enable-native-access=ALL-UNNAMED']
      launcher = [NATIVE_JAR, TROVE].map { |path| distribution + '/' + path }.join(File::PATH_SEPARATOR)
      unless attributes.values_at('java-executable', 'main-class', 'classpath', 'jvm-args', 'exit-code') ==
               [File.join(resources.fetch('java_home'), 'bin/java'), MAIN, launcher, jvm, 0] &&
             attributes.fetch('program-args').size == 2 && attributes.fetch('program-args').first == 'konanc' &&
             attributes.fetch('program-args').last.match?(%r{\A@\{work\}/build/temp/kotlin-args-\d+\.txt\z})
        raise Failure, 'Metro iOS replay Java launcher differs from the captured Kotlin/Native JVM'
      end
      { 'span_id' => child.fetch('spanId'), 'jvm_args' => jvm }
    end

    def observation_prefix
      'ios-jvm-origin'
    end

    def phase(phase, service, provider:, verify_only: false)
      prepare_distribution(verify_only)
      super
    end

    def retained_body(path, identity)
      retained = super
      return retained if retained || !@maven_seed

      file = File.join(@maven_seed, path)
      return unless File.exist?(file) || File.symlink?(file)

      verify_file!(file, identity)
      RANGE.read_range_file(file, AssessmentHTTP::MAX_BYTES, exact: identity.fetch('bytes'))
    end

    def prepare_distribution(verify_only)
      return if @prepared_distribution

      if verify_only && !File.directory?(@distribution)
        raise Failure, 'Metro iOS JVM replay has no retained Kotlin Native distribution'
      end

      verify_file!(@archive, DIST_IDENTITY)
      Dir.mktmpdir('mobi-native-distribution-') do |work|
        home = File.join(work, 'distribution')
        Dir.mkdir(home, 0o700)
        args = ['/usr/bin/tar', '-xzf', @archive, '-C', home, '--strip-components', '1',
          *DIST_MEMBERS.map { |path| "#{DIST_ROOT}/#{path}" }]
        status = Maintenance.run(args, cwd: work, env: {}, log: File.join(work, 'tar.log'), timeout: 90)
        raise Failure, 'Could not extract the retained Kotlin Native distribution inputs' unless status.success?

        @prepared_distribution = tree_manifest(home)
        if File.directory?(@distribution)
          raise Failure, 'Metro iOS JVM distribution files changed' unless tree_manifest(@distribution) == @prepared_distribution
        else
          # The verified source archive is shared read-only. Only the selected
          # distribution subset is materialized in this assessment.
          FileUtils.cp_r(home, @distribution)
        end
      end
    end

    def tree_manifest(root)
      root = File.realpath(root)
      paths = (Dir.glob('**/*', File::FNM_DOTMATCH, base: root) - ['.']).sort
      raise Failure, 'Metro iOS JVM distribution file limit exceeded' if paths.size > 24_000

      paths.to_h do |name|
        file = File.join(root, name)
        raise Failure, 'Unsafe Metro iOS JVM distribution member' unless File.realpath(file) == file

        [name, File.directory?(file) ? nil : { 'sha256' => Maintenance.file_sha(file), 'bytes' => File.size(file) }]
      end
    end

    def library_identity(path)
      paths = @prepared_distribution.select { |name, _| name == path || name.start_with?(path + '/') }
      digest = Digest::SHA256.new
      files = 0
      bytes = 0
      paths.each do |name, id|
        relative = name == path ? '' : name.delete_prefix(path + '/')
        if id
          files += 1
          bytes += id.fetch('bytes')
          digest.update("file\t#{relative}\t#{id.fetch('sha256')}\t#{id.fetch('bytes')}\n")
        else
          digest.update("dir\t#{relative}\n")
        end
      end
      { 'sha256' => digest.hexdigest, 'bytes' => bytes, 'files' => files }
    end

    def verify_inputs!(plan)
      AssessmentPacket.reference!(plan.fetch('java'), plan.fetch('java_sha256'))
      plan.fetch('jdk_inputs').each { |path, identity| verify_file!(path, identity) }
      plan.fetch('maven').each { |path, identity| verify_file!(input_path(path, identity), identity) }
      plan.fetch('sources').each { |path, sha| AssessmentPacket.reference!(File.join(@source.root, path), sha) }
      unless tree_manifest(@distribution) == @prepared_distribution &&
             @prepared_distribution.fetch(NATIVE_JAR) == plan.fetch('native_jar') &&
             plan.fetch('bundled').all? { |path, identity| library_identity(path) == identity }
        raise Failure, 'Metro iOS JVM compiler or bundled KLibs differ from the retained native inputs'
      end
    end

    def execution_environment(plan)
      FileUtils.mkdir_p(@home)
      NO_ENV.merge('HOME' => @home, 'PATH' => '/usr/bin:/bin', 'DEVELOPER_DIR' => plan.fetch('developer_dir'))
    end

    def jvm_arguments(plan)
      plan.fetch('native_launcher_arguments').map do |arg|
        arg.start_with?('-Dkonan.home=') ? "-Dkonan.home=#{@distribution}" : arg
      end + ["-Duser.home=#{@home}", '-Djava.io.tmpdir=.']
    end

    def compiler_launcher(plan)
      paths = [NATIVE_JAR, TROVE].map { |path| File.join(@distribution, path) }.join(File::PATH_SEPARATOR)
      args = plan.fetch('arguments').map do |arg|
        if arg == native_output
          '-output=compiled.klib'
        elsif arg.start_with?('-library=', '-Xplugin=')
          option, captured = arg.split('=', 2)
          "#{option}=#{resolved_library(captured, plan)}"
        else
          arg.sub('{work}/', @source.root + '/')
        end
      end
      raise Failure, 'Unresolved placeholder in Metro iOS compiler invocation' if args.any? { |arg| arg.match?(/\{[a-z]+\}/) }

      ['-cp', paths, MAIN, 'konanc', '-Xoverride-konan-properties=airplaneMode=true', *args]
    end

    def resolved_library(captured, plan)
      relative = maven_path(captured)
      input_path(relative, plan.dig('maven', relative))
    end

    def compiled_outputs(directory)
      name = 'compiled.klib'
      file = File.join(directory, name)
      bytes = RANGE.read_range_file(file, AssessmentHTTP::MAX_BYTES)
      out, _, status = Open3.capture3({}, '/usr/bin/unzip', '-p', file, 'default/manifest', unsetenv_others: true)
      unless status.success? && out.bytesize <= 16 * 1024 && out.lines(chomp: true).include?("native_targets=#{TARGET}") &&
             out.lines(chomp: true).include?("unique_name=#{compilation_module}")
        raise Failure, 'Metro iOS JVM replay did not produce the captured simulator KLib'
      end
      { name => Digest::SHA256.hexdigest(bytes) }
    end
  end
end
