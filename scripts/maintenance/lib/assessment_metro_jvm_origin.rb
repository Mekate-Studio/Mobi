# frozen_string_literal: true

require_relative 'assessment_metro_service_replay'

module Maintenance
  # Replay the captured shared-core Android compiler job on the two historical
  # tuples. The HotSpot class-load record and JFR factory call share one JVM.
  class AssessmentMetroJvmOrigin
    SERVICE = AssessmentMetroServiceReplay
    TRACE = AssessmentProviderTrace
    READER = AssessmentClasspathReplay
    RANGE = AssessmentPublicationQueue
    MAIN = 'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler'
    MODULE = 'shared-core'
    SDK_INPUT = '{sdk}/platforms/android-37.0/android.jar'
    MAVEN_INPUT = %r{\A\{home\}/Library/Caches/JetBrains/Kotlin/\.m2\.cache/([A-Za-z0-9._/-]+\.jar)\z}
    LAUNCHER = %w[
      org/jetbrains/kotlin/kotlin-compiler-embeddable/2.5.0/kotlin-compiler-embeddable-2.5.0.jar
      org/jetbrains/kotlin/kotlin-stdlib/2.5.0/kotlin-stdlib-2.5.0.jar
      org/jetbrains/kotlin/kotlin-reflect/1.6.10/kotlin-reflect-1.6.10.jar
      org/jetbrains/kotlin/kotlin-daemon-embeddable/2.5.0/kotlin-daemon-embeddable-2.5.0.jar
      org/jetbrains/kotlinx/kotlinx-coroutines-core-jvm/1.8.0/kotlinx-coroutines-core-jvm-1.8.0.jar
      org/jetbrains/annotations/23.0.0/annotations-23.0.0.jar
    ].freeze
    ORIGIN = 'shared_core_android_compiler_jvm_factory_code_source'
    WITNESS_FILES = %w[classes.log factory.jfr recording.jfc].freeze
    MAX_LOG = 8 * 1024 * 1024
    NO_ENV = %w[JAVA_TOOL_OPTIONS JDK_JAVA_OPTIONS _JAVA_OPTIONS CLASSPATH].to_h { |name| [name, nil] }.freeze

    def initialize(source, output, metro_report, row, metro_directory, kotlin_path, sdk_root)
      @source, @output, @row, @directory = source, output, row, metro_directory
      @native = row.dig('stages', 'qualification', 'run_id')
      @files = row.dig('stages', 'evidence', 'files')
      raise Failure, 'Metro JVM class origin requires a sealed native run' unless RunStore::ID.match?(@native)

      @sdk = File.join(sdk_root, 'platforms/android-37.0/android.jar')
      kotlin_owner = File.expand_path('../../../..', kotlin_path)
      kotlin_report, kotlin_path, = AssessmentPacket.read(kotlin_owner, kotlin_path)
      @kotlin_evidence = File.join(File.dirname(kotlin_path), 'evidence')
      kotlin_row = kotlin_report.fetch('assessments').find { |entry| entry['assessment_started'] }
      kotlin_phase, = AssessmentMetroSecurityReplay.phase_receipts(File.dirname(kotlin_path), kotlin_row, kotlin_row.dig('stages', 'qualification', 'run_id'), 'candidate')
      proof_sha = kotlin_phase.dig('compiler_library_ownership', 'publication_queue', 'retained_compiler_range_proof')
      @range = RANGE.read_compiler_range_proof(File.join(@kotlin_evidence, RANGE::CURRENT_RANGE_FILE), proof_sha,
        policy_sha256: metro_report.fetch('policy_sha256'))
      @publishers = [[File.join(metro_directory, 'evidence'), metro_report.fetch('provider_evidence')],
        [@kotlin_evidence, kotlin_report.fetch('provider_evidence')]]
      @phases = SERVICE::PHASES.to_h { |phase| [phase, phase_plan(phase)] }
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Metro JVM class-origin replay inputs are missing or malformed'
    end

    def allowed_urls
      @phases.values.flat_map { |plan| plan.fetch('maven').keys.map { |path| maven_url(path) } }.uniq
    end

    def phase_plan(phase)
      prefix = "native/#{@native}/steps/#{phase}-toolchain-mobile/"
      traces = native_file(prefix, 'compiler-traces.json')
      classpaths = native_file(prefix, 'compiler-classpaths.json')
      downloads = native_file(prefix, 'downloaded-artifacts.json')
      resources = native_file(prefix, 'native-resources.json')
      calls = BuildInputs.invocations(traces, compiler_version: SERVICE::VERSION, include_arguments: true, include_timing: true)
      matches = calls.select do |call|
        call.values_at('module', 'platform', 'producer') == [MODULE, 'android', 'kotlin-compilation'] &&
          call.fetch('arguments').include?("-module-name=#{MODULE}")
      end
      raise Failure, 'Metro JVM replay has no unique Mobi main compiler invocation' unless matches.one?

      call = matches.first
      normalized = classpaths.fetch('invocations').find { |item| item['span_id'] == call['span_id'] }
      unless classpaths['traces_sha256'] == Maintenance.digest(traces) && normalized &&
             normalized.values_at('arguments_sha256', 'plugins', 'input_errors', 'input_gaps') == [call['arguments_sha256'], call['plugins'], [], []]
        raise Failure, 'Metro JVM compiler arguments differ from the selected Mobi classpath'
      end
      version = phase == 'baseline' ? @row.fetch('baseline') : @row.dig('release', 'version')
      plugin = "dev/zacsweers/metro/compiler/#{version}/compiler-#{version}.jar"
      unless call.fetch('plugins').map { |path| maven_path(path) } == [plugin]
        raise Failure, 'Metro JVM compiler invocation selected an unexpected plugin'
      end
      args = call.fetch('arguments')
      classpath = args.grep(/\A-classpath=/)
      java_home = resources.fetch('java_home')
      unless classpath.one? && args.grep(/\A-jdk-home=/) == ["-jdk-home=#{java_home}"] &&
             args.none? { |arg| arg.start_with?('@', '-d=', '-Xplugin:') || arg == '-d' }
        raise Failure, 'Metro JVM replay cannot bind the captured classpath, JDK or output'
      end
      individual = classpath.first.delete_prefix('-classpath=').split(File::PATH_SEPARATOR)
      raise Failure, 'Metro JVM replay Android SDK selection changed' unless individual.count(SDK_INPUT) == 1

      captured = individual.reject { |item| item == SDK_INPUT }.map { |item| maven_path(item) }
      maven = (LAUNCHER + captured + [plugin]).uniq.to_h do |name|
        identity = downloads.dig('home', 'Library/Caches/JetBrains/Kotlin/.m2.cache/' + name)
        AssessmentOwnership.identity!(identity)
        [name, identity]
      end

      bound = @row.dig('stages', 'qualification', 'binding', 'execution_files').to_h { |file| file.values_at('name', 'sha256') }
      java = File.join(java_home, 'bin/java')
      image = classpaths.dig('shared_android_jvm_system_image', 'reference_image')
      sdk_identity = @row.dig('stages', 'security', 'android_sdk_platform', 'phases', phase, 'jar')
      unless image.fetch('home_sha256') == Digest::SHA256.hexdigest(java_home)
        raise Failure, 'Metro JVM replay Java system image changed'
      end
      { 'span' => call.slice('span_id', 'trace_id', 'arguments_sha256'), 'arguments' => args, 'maven' => maven,
        'sources' => sources(traces, call), 'java' => java, 'java_sha256' => bound.fetch('java'),
        'jdk_inputs' => image.fetch('files').transform_keys { |path| File.join(java_home, path) }.transform_values { |id| id.slice('sha256', 'bytes') },
        'sdk_identity' => sdk_identity, 'plugin' => plugin, 'decoder_sha256' => bound.fetch('assessment_provider_trace.java') }
    end

    def native_file(prefix, file)
      READER.native_json(@directory, prefix + file, @files)
    end

    def sources(traces, call, module_name: MODULE)
      spans = traces.flat_map { |file| file.fetch('payloads').flat_map { |payload| payload.fetch('resourceSpans') } }
        .flat_map { |resource| resource.fetch('scopeSpans').flat_map { |scope| scope.fetch('spans') } }
      match = spans.select { |span| span.values_at('traceId', 'spanId') == call.values_at('trace_id', 'span_id') }
      rows = match.first&.fetch('attributes')&.select { |attr| attr['key'] == 'source-files' }
      raise Failure, 'Metro JVM compiler source capture is ambiguous' unless match.one? && rows&.one?

      values = BuildInputs.attribute(rows.first.fetch('value'))
      unless values.is_a?(Array) && values.size.between?(1, 100) && values.uniq == values &&
             values.all? { |path| path.match?(%r{\A\{work\}/#{Regexp.escape(module_name)}/(?:src|test)/[A-Za-z0-9_/-]+\.kt\z}) }
        raise Failure, 'Metro JVM compiler Mobi source selection changed'
      end
      values.to_h do |path|
        relative = path.delete_prefix('{work}/')
        [relative, @source.files.fetch(relative).fetch('sha256')]
      end
    end

    def maven_path(value)
      path = self.class::MAVEN_INPUT.match(value)&.captures&.first
      unless path && path.split('/').size >= 4 && (path.split('/') & %w[. ..]).empty?
        raise Failure, 'Metro JVM replay Maven input escaped the reviewed layout'
      end
      path
    end

    def maven_url(path)
      @range.fetch('registry') + '/' + path
    end

    def input_path(path, identity)
      File.join(@output, 'jvm-origin-inputs', identity.fetch('sha256'), File.basename(path))
    end

    def verify_file!(path, identity)
      AssessmentOwnership.identity!(identity)
      unless File.file?(path) && File.realpath(path) == path && File.size(path) == identity.fetch('bytes') &&
             Maintenance.file_sha(path) == identity.fetch('sha256')
        raise Failure, 'Metro JVM replay input bytes are missing or changed'
      end
    end

    def stage_input(path, identity, provider)
      target = input_path(path, identity)
      return verify_file!(target, identity) if File.exist?(target) || File.symlink?(target)

      FileUtils.mkdir_p(File.dirname(target))
      Dir.mktmpdir('materialize-', File.dirname(target)) do |work|
        temporary = File.join(work, 'input.jar')
        if path == LAUNCHER.first
          materialize_compiler(temporary, identity)
        else
          body = retained_body(path, identity) || fetch_input(provider, path, identity)
          File.binwrite(temporary, body)
        end
        verify_file!(temporary, identity)
        File.rename(temporary, target)
      end
    end

    def fetch_input(provider, path, identity)
      provider.get(maven_url(path), json: false, max_bytes: identity.fetch('bytes'))
    rescue Failure => error
      raise AssessmentMetroOwnerAdvisories::ProviderInterrupted, error.message if error.message.match?(AssessmentSwiftProvider::RETRYABLE)

      raise
    end

    def retained_body(path, identity)
      @publishers.each do |directory, receipts|
        receipt = receipts.find { |entry| entry['url'] == maven_url(path) && entry.slice('sha256', 'bytes') == identity &&
          entry['transport'] == 'https' && entry['request_sha256'] == Maintenance.digest(nil) }
        return READER::RetainedBodies.new(directory, receipts).body(receipt, AssessmentHTTP::MAX_BYTES) if receipt
      end
      nil
    end

    def materialize_compiler(target, identity)
      phase = @range.dig('phases', 'candidate')
      unless phase.values_at('identity', 'observed', 'state', 'url') == [identity, identity, 'published_library_bytes_match', maven_url(LAUNCHER.first)]
        raise Failure, 'Kotlin compiler range proof differs from the selected JVM compiler'
      end
      offset = 0
      File.open(target, 'wb') do |out|
        phase.fetch('range_receipts').each do |receipt|
          length, sha = receipt.values_at('bytes', 'sha256')
          unless receipt['offset'] == offset && length.between?(1, AssessmentHTTP::MAX_BYTES) && AssessmentPacket::SHA.match?(sha)
            raise Failure, 'Kotlin compiler range order or identity changed'
          end
          bytes = RANGE.read_range_file(File.join(@kotlin_evidence, sha + '.body'), AssessmentHTTP::MAX_BYTES, exact: length)
          raise Failure, 'Kotlin compiler range chunk changed' unless Digest::SHA256.hexdigest(bytes) == sha

          out.write(bytes)
          offset += length
        end
      end
    end

    def observed_provider(service)
      names = service.fetch('observations').flat_map { |row| row.fetch('attempts').map { |attempt| attempt.fetch('owner') } }.uniq
      raise Failure, 'Metro class-origin replay requires one observed factory for the tuple' unless names.one?

      names.first
    end

    def resolved_args(plan, output)
      inputs = plan.fetch('maven').to_h do |path, identity|
        ["{home}/Library/Caches/JetBrains/Kotlin/.m2.cache/#{path}", input_path(path, identity)]
      end
      inputs[SDK_INPUT] = @sdk
      args = plan.fetch('arguments').map do |arg|
        arg.gsub(/\{home\}\/[^:]+\.jar|\{sdk\}\/[^:]+\.jar|\{work\}\/[^:]+\.kt/) do |path|
          path.start_with?('{work}/') ? File.join(@source.root, path.delete_prefix('{work}/')) : inputs.fetch(path)
        end
      end
      raise Failure, 'Unresolved placeholder in Metro JVM compiler invocation' if args.any? { |arg| arg.match?(/\{(?:work|home|sdk|cache)\}/) }

      paths = plan.fetch('sources').keys.map { |source| File.join(@source.root, source) }
      args + ['-d', output, *paths]
    end

    def phase(phase, service, provider:, verify_only: false)
      replay_invocation(phase, @phases.fetch(phase), service, provider: provider, verify_only: verify_only)
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, "Metro JVM class-origin evidence is missing or malformed for #{phase}"
    end

    def replay_invocation(phase, plan, service, provider:, verify_only:)
      name = observed_provider(service)
      directory = File.join(@output, "#{observation_prefix}-#{phase}")
      if !verify_only && !File.directory?(directory)
        plan.fetch('maven').each { |path, identity| stage_input(path, identity, provider) }
        record(directory, plan, name, provider.remaining_seconds)
      end
      witness(directory, plan, name, service)
    end

    def observation_prefix
      'jvm-origin'
    end

    def verify_inputs!(plan)
      AssessmentPacket.reference!(plan.fetch('java'), plan.fetch('java_sha256'))
      plan.fetch('jdk_inputs').each { |path, id| verify_file!(path, id) }
      verify_file!(@sdk, plan.fetch('sdk_identity'))
      plan.fetch('maven').each { |path, id| verify_file!(input_path(path, id), id) }
      plan.fetch('sources').each { |path, sha| AssessmentPacket.reference!(File.join(@source.root, path), sha) }
    end

    def record(directory, plan, name, seconds)
      raise Failure, 'Metro JVM compiler observation deadline exhausted' unless seconds.positive?
      verify_inputs!(plan)

      Dir.mktmpdir('jvm-origin-', @output) do |staging|
        work = File.join(staging, 'witness')
        Dir.mkdir(work, 0o700)
        nonce = SecureRandom.hex(16)
        File.write(File.join(work, 'recording.jfc'), recording_profile(name))
        argv = command(plan, nonce)
        status = Maintenance.run(argv, cwd: work, env: execution_environment(plan), log: File.join(work, 'compiler.log'), timeout: [90, seconds].min)
        unless status.success?
          FileUtils.cp(File.join(work, 'compiler.log'), directory + '-failed.log')
          raise Failure, 'Metro JVM replay compiler did not succeed'
        end

        verify_inputs!(plan)
        hashes = (WITNESS_FILES + ['compiler.log']).to_h { |file| [file, Maintenance.file_sha(File.join(work, file))] }
        RunStore.atomic(File.join(work, 'run.json'), { 'schema' => 1, 'nonce' => nonce, 'argv_sha256' => Maintenance.digest(argv),
          'exit_status' => status.exitstatus, 'files' => hashes })
        File.rename(work, directory)
      end
    end

    def recording_profile(name)
      TRACE.profile([name])
    end

    def command(plan, nonce)
      [plan.fetch('java'), *jvm_arguments(plan), "-Dmobi.maintenance.owner=#{nonce}",
        '-Xlog:class+load=info:file=classes.log:uptime,pid,tags:filecount=0',
        '-XX:FlightRecorderOptions=memorysize=2m,maxchunksize=1m,stackdepth=128',
        '-XX:StartFlightRecording=name=mobi-metro-origin,settings=recording.jfc,filename=factory.jfr,dumponexit=true,maxsize=2m',
        *compiler_launcher(plan)]
    end

    def execution_environment(_plan)
      NO_ENV
    end

    def jvm_arguments(_plan)
      ['-Xmx512m']
    end

    def compiler_launcher(plan)
      launcher = LAUNCHER.map { |path| input_path(path, plan.fetch('maven').fetch(path)) }.join(File::PATH_SEPARATOR)
      ['-cp', launcher, MAIN, *resolved_args(plan, 'compiled')]
    end

    def witness(directory, plan, name, service)
      verify_inputs!(plan)
      raise Failure, 'Unsafe Metro JVM class-origin output' unless File.realpath(directory) == directory

      run_path = File.join(directory, 'run.json')
      run = JSON.parse(RANGE.read_range_file(run_path, 16 * 1024))
      nonce = run.fetch('nonce')
      unless run.values_at('schema', 'exit_status') == [1, 0] && nonce.match?(/\A[0-9a-f]{32}\z/) &&
             run['argv_sha256'] == Maintenance.digest(command(plan, nonce)) &&
             run.fetch('files').keys.sort == (WITNESS_FILES + ['compiler.log']).sort
        raise Failure, 'Metro JVM class-origin execution receipt changed'
      end

      run.fetch('files').each { |file, sha| AssessmentPacket.reference!(File.join(directory, file), sha) }
      profile = RANGE.read_range_file(File.join(directory, 'recording.jfc'), 16 * 1024)
      raise Failure, 'Metro JVM class-origin recording profile changed' unless profile == recording_profile(name)

      recording = File.join(directory, 'factory.jfr')
      RANGE.read_range_file(recording, TRACE::MAX_FILE)
      decoded = decode(plan, nonce, recording)
      vm = decoded.fetch('jvms').uniq
      attempts = TRACE.executions(decoded.fetch('events'), [name])
      unless decoded['schema'] == 2 && vm.one? && vm.first['tagged'] == true && vm.first['pid'].to_i > 1 && !attempts.empty?
        raise Failure, 'Metro JVM class-origin witness lacks a factory invocation in the recorded JVM'
      end
      pid = vm.first.fetch('pid')
      path = input_path(plan.fetch('plugin'), plan.dig('maven', plan.fetch('plugin')))
      load = class_load(File.join(directory, 'classes.log'), name, pid, path)
      unless plan.dig('maven', plan.fetch('plugin')) == service.dig('archive', 'identity')
        raise Failure, 'Defining JVM plugin does not match the retained Metro publisher JAR'
      end
      classes = compiled_outputs(directory)
      { 'state' => 'verified', 'scope' => self.class::ORIGIN, 'captured_invocation' => plan.fetch('span'), 'source_sha256' => plan.fetch('sources'),
        'factory' => name, 'pid' => pid, 'factory_attempt_count' => attempts.size,
        'class_load_sha256' => Digest::SHA256.hexdigest(load), 'defining_jar' => plan.fetch('plugin'),
        'defining_jar_identity' => service.dig('archive', 'identity'), 'compiler_output_sha256' => Maintenance.digest(classes),
        'execution_receipt_sha256' => Maintenance.file_sha(run_path), 'jvm_input_plan_sha256' => Maintenance.digest(plan) }
        .merge(additional_witness(directory, decoded, pid, path))
    end

    def additional_witness(_directory, _decoded, _pid, _path)
      {}
    end

    def class_load(path, name, pid, expected)
      log = RANGE.read_range_file(path, MAX_LOG)
      rows = log.each_line.filter_map do |line|
        match = /\A\[([0-9.]+)s\]\[(\d+)\]\[class,load\] #{Regexp.escape(name)} source: ([^\r\n]+)\r?\n\z/.match(line)
        [line, match[2].to_i, match[3]] if match
      end
      raise Failure, 'Metro factory has missing or ambiguous JVM class origin' unless rows.one? && rows.first[1] == pid

      uri = URI(rows.first[2])
      unless uri.is_a?(URI::File) && (uri.host.nil? || uri.host.empty?) && !uri.query && !uri.fragment &&
             URI::DEFAULT_PARSER.unescape(uri.path) == expected
        raise Failure, 'Metro factory JVM class origin differs from the selected publisher JAR'
      end
      rows.first[0]
    rescue URI::InvalidURIError
      raise Failure, 'Metro factory JVM class origin is malformed'
    end

    def decode(plan, nonce, recording)
      helper = File.expand_path('../assessment_provider_trace.java', __dir__)
      AssessmentPacket.reference!(helper, plan.fetch('decoder_sha256'))
      Dir.mktmpdir('mobi-metro-jvm-decode-') do |work|
        out = File.join(work, 'decoded.json')
        java = plan.fetch('java')
        status = Maintenance.run([java, '-Xmx128m', helper, recording, nonce, java], cwd: work,
          env: NO_ENV, log: out, stderr_log: File.join(work, 'decoder.log'), timeout: 15)
        raise Failure, 'Metro JVM class-origin recording could not be decoded' unless status.success?

        JSON.parse(RANGE.read_range_file(out, TRACE::MAX_OUTPUT))
      end
    end

    def compiled_outputs(directory)
      paths = Dir.glob('compiled/**/*.class', base: directory).sort
      unless paths.size.between?(1, 256) && paths.any? { |path| File.basename(path) == 'CounterRepository.class' }
        raise Failure, 'Metro JVM replay did not compile the bound Mobi sources'
      end
      paths.to_h do |path|
        file = File.join(directory, path)
        raise Failure, 'Unsafe Metro JVM compiler output' unless File.realpath(file) == file

        [path, Maintenance.file_sha(file)]
      end
    end
  end
end
