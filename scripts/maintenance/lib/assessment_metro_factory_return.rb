# frozen_string_literal: true

require_relative 'assessment_metro_protobuf_replay'

module Maintenance
  # Replays one compiler per JVM. The return probe runs on the exact normal
  # return instruction and preserves the returned reference on the stack.
  module AssessmentMetroFactoryReturn
    AGENT = 'MobiMetroFactoryReturnAgent'
    MARKER = "MOBI_METRO_FACTORY_RETURN\t"

    def prepare_return_agent(phase, verify_only)
      return if @agent

      plan = @phases.fetch(phase).values.first
      java = plan.fetch('java')
      AssessmentPacket.reference!(java, plan.fetch('java_sha256'))
      source = File.join(@source.root, "scripts/maintenance/#{AGENT}.java")
      AssessmentPacket.reference!(source, @source.files.fetch("scripts/maintenance/#{AGENT}.java").fetch('sha256'))
      jar = File.join(@output, 'metro-factory-return-agent.jar')
      Dir.mktmpdir('mobi-metro-return-agent-') do |work|
        classes = File.join(work, 'classes')
        Dir.mkdir(classes)
        manifest = File.join(work, 'manifest')
        File.write(manifest, "Premain-Class: #{AGENT}\n\n")
        built = File.join(work, 'agent.jar')
        tools = File.dirname(java)
        tool_hashes = @row.dig('stages', 'qualification', 'binding', 'execution_files').to_h { |entry| entry.values_at('name', 'sha256') }
        %w[javac jar].each { |tool| AssessmentPacket.reference!(File.join(tools, tool), tool_hashes.fetch(tool)) }
        commands = [[File.join(tools, 'javac'), '-d', classes, source],
          [File.join(tools, 'jar'), '--create', '--date=2026-01-01T12:00:00Z', '--file', built, '--manifest', manifest, '-C', classes, '.']]
        commands.each do |argv|
          status = Maintenance.run(argv, cwd: work, env: AssessmentMetroJvmOrigin::NO_ENV, log: File.join(work, 'tool.log'), timeout: 20)
          raise Failure, 'Metro factory return probe could not be built' unless status.success?
        end
        FileUtils.cp(built, jar) unless verify_only || File.exist?(jar) || File.symlink?(jar)
        AssessmentPacket.reference!(jar, Maintenance.file_sha(built))
      end
      @agent = jar
    end

    def replay_invocation(phase, plan, service, provider:, verify_only:)
      @return_factory = observed_provider(service) unless plan['support_only']
      @return_targets = service.fetch('factory_trace_targets', [@return_factory].compact)
      super
    ensure
      @return_factory = nil
      @return_targets = nil
    end

    def command(plan, nonce)
      args = super
      return args unless @return_factory

      args.insert(1, "-javaagent:#{@agent}=#{@return_factory}")
    end

    def recording_profile(name)
      profile = super
      return profile unless @return_factory

      targets = AssessmentProviderTrace.targets!(@return_targets)
      raise Failure, 'Metro selected factory is missing from the historical filter' unless targets.include?(name)

      profile.sub("#{name}::create", targets.map { |target| target + '::create' }.join(';'))
    end

    def decode(plan, nonce, recording)
      decoded = super
      if @return_factory && AssessmentProviderTrace.executions(decoded.fetch('events'), @return_targets).any? { |event| event['owner'] != @return_factory }
        raise Failure, 'Metro replay observed another provider on the registrar selection path'
      end
      decoded
    end

    def witness(directory, plan, name, service)
      proof = super
      run = JSON.parse(AssessmentPublicationQueue.read_range_file(File.join(directory, 'run.json'), 16 * 1024))
      log = AssessmentPublicationQueue.read_range_file(File.join(directory, 'compiler.log'), AssessmentMetroJvmOrigin::MAX_LOG)
      expected = input_path(plan.fetch('plugin'), plan.dig('maven', plan.fetch('plugin')))
      members = service.fetch('source_descriptors').filter_map { |row| row.dig('class_members', name, 'sha256') }.uniq
      events = log.lines.grep(/\A#{Regexp.escape(MARKER)}/).map do |line|
        _, nonce, pid, owner, digest, factory, loader, selected, compatible, returned, origin = line.chomp.split("\t", -1)
        unless members.one? && [nonce, pid, owner, digest, compatible] ==
               [run.fetch('nonce'), proof.fetch('pid').to_s, name, members.first, 'true'] && %w[true false].include?(selected) &&
               loader.match?(/\A\d+\z/) && returned.start_with?('dev.zacsweers.metro.compiler.compat.') &&
               [factory, origin].all? { |location| code_source(location) == expected }
          raise Failure, 'Metro factory return or defining JAR differs from the verified invocation'
        end
        { 'factory_class_sha256' => digest, 'class_loader_identity' => loader, 'returned_class' => returned,
          'from_registrar_selection' => selected == 'true' }
      end
      unless events.size.between?(1, 32) && events.count { |event| event.fetch('from_registrar_selection') } == proof.fetch('factory_attempt_count') &&
             events.map { |event| event.fetch('class_loader_identity') }.uniq.one?
        raise Failure, 'Metro factory return recording is missing or incomplete'
      end
      proof.merge('normal_returns' => events, 'return_probe_sha256' => Maintenance.file_sha(@agent))
    end

    def code_source(location)
      uri = URI(location)
      return unless uri.is_a?(URI::File) && (uri.host.nil? || uri.host.empty?) && !uri.query && !uri.fragment

      URI::DEFAULT_PARSER.unescape(uri.path)
    rescue URI::InvalidURIError
      nil
    end
  end

  class AssessmentMetroIosFactoryReturns < AssessmentMetroProtobufReplay
    include AssessmentMetroFactoryReturn

    def phase(phase, service, provider:, verify_only: false)
      prepare_return_agent(phase, verify_only)
      super
    end
  end

  class AssessmentMetroAndroidFactoryReturns < AssessmentMetroJvmOrigin
    include AssessmentMetroFactoryReturn

    ORIGIN = 'captured_android_kotlin_compiler_replay_factory_return'
    PREFIX = '{home}/Library/Caches/JetBrains/Kotlin/.m2.cache/'
    LOCAL = %r{\A\{work\}/build/artifacts/CompiledJvmArtifact/([a-z-]+)androiddebug/kotlin-output\z}
    RESOURCE = AssessmentClasspaths::ANDROID_RESOURCE_JAR

    def initialize(source, output, report, row, directory, kotlin, sdk, seeds, resource_jar)
      @seeds, @resource_jar = seeds, resource_jar
      super(source, output, report, row, directory, kotlin, sdk)
    end

    def phase_plan(phase)
      prefix = "native/#{@native}/steps/#{phase}-toolchain-mobile/"
      traces = native_file(prefix, 'compiler-traces.json')
      classpaths = native_file(prefix, 'compiler-classpaths.json')
      downloads = native_file(prefix, 'downloaded-artifacts.json')
      resources = native_file(prefix, 'native-resources.json')
      java = File.join(resources.fetch('java_home'), 'bin/java')
      image = classpaths.dig('shared_android_jvm_system_image', 'reference_image')
      java_sha = @row.dig('stages', 'qualification', 'binding', 'execution_files').find { |row| row['name'] == 'java' }.fetch('sha256')
      decoder_sha = @row.dig('stages', 'qualification', 'binding', 'execution_files').find { |row| row['name'] == 'assessment_provider_trace.java' }.fetch('sha256')
      unless classpaths['traces_sha256'] == Maintenance.digest(traces) && image['home_sha256'] == Digest::SHA256.hexdigest(File.dirname(File.dirname(java)))
        raise Failure, 'Metro Android compiler trace or JDK changed'
      end
      version = phase == 'baseline' ? @row.fetch('baseline') : @row.dig('release', 'version')
      plugin = "dev/zacsweers/metro/compiler/#{version}/compiler-#{version}.jar"
      calls = BuildInputs.invocations(traces, compiler_version: SERVICE::VERSION, include_arguments: true, include_timing: true)
      android = calls.select { |call| call['platform'] == 'android' && call['module'] != 'swift-export' }
      raise Failure, 'Metro Android replay must cover the ten selected compiles and shared UI support compile' unless android.size == 11

      android.to_h do |call|
        captured = classpaths.fetch('invocations').find { |item| item['span_id'] == call['span_id'] }
        unless captured && captured.values_at('arguments_sha256', 'plugins', 'input_errors', 'input_gaps') == [call['arguments_sha256'], call['plugins'], [], []]
          raise Failure, 'Metro Android classpath capture changed'
        end
        args = call.fetch('arguments')
        support = call['module'] == 'shared-ui-home'
        plugins = call.fetch('plugins').map { |path| published_path(path) }
        unless (support ? !plugins.include?(plugin) : plugins.include?(plugin)) && args.count { |arg| arg.start_with?('-classpath=') } == 1 &&
               args.none? { |arg| arg.start_with?('@', '-d=', '-Xplugin:') || arg == '-d' }
          raise Failure, 'Metro Android selected plugin or compile arguments changed'
        end
        deps = captured.fetch('library_inputs').map { |item| item.fetch('path') }.uniq
        maven = LAUNCHER.to_h { |path| [path, downloads.fetch('home').fetch(PREFIX.delete_prefix('{home}/') + path)] }
        deps.grep(/\A#{Regexp.escape(PREFIX)}/).each do |path|
          fingerprint = classpaths.fetch('inputs').fetch(path)
          raise Failure, 'Metro Android selected archive lacks captured bytes' unless fingerprint['state'] == 'fingerprinted'

          maven[published_path(path)] = fingerprint.fetch('identity').slice('sha256', 'bytes')
        end
        plugins.each { |path| maven[path] = classpaths_plugin(downloads, path) }
        local = deps.filter_map { |path| LOCAL.match(path)&.captures&.first }
        unless (deps - [AssessmentMetroJvmOrigin::SDK_INPUT, RESOURCE] - deps.grep(/\A#{Regexp.escape(PREFIX)}/) - deps.grep(LOCAL)).empty?
          raise Failure, 'Metro Android selected an unsupported local dependency'
        end
        resource = deps.include?(RESOURCE) ? classpaths.fetch('inputs').fetch(RESOURCE).fetch('identity').slice('sha256', 'bytes') : nil
        module_id, = args.grep(/\A-module-name=/).map { |value| value.delete_prefix('-module-name=') }
        name = call.fetch('module')
        unless [name, "#{name}_test"].include?(module_id)
          raise Failure, 'Metro Android module name does not bind to selected sources'
        end
        [module_id, { 'span' => call.slice('trace_id', 'span_id', 'arguments_sha256').merge('module' => name), 'arguments' => args, 'maven' => maven,
          'sources' => sources(traces, call, module_name: name), 'java' => java, 'java_sha256' => java_sha,
          'jdk_inputs' => image.fetch('files').transform_keys { |path| File.join(File.dirname(File.dirname(java)), path) }.transform_values { |entry| entry.slice('sha256', 'bytes') },
          'sdk_identity' => @row.dig('stages', 'security', 'android_sdk_platform', 'phases', phase, 'jar'), 'plugin' => plugin,
          'decoder_sha256' => decoder_sha, 'local_modules' => local, 'resource' => resource, 'support_only' => support }]
      end.tap { |plans| raise Failure, 'Metro Android invocation keys overlap' unless plans.size == android.size }
    end

    def classpaths_plugin(downloads, path)
      downloads.fetch('home').fetch(PREFIX.delete_prefix('{home}/') + path)
    end

    def published_path(path)
      suffix = path.delete_prefix(PREFIX)
      unless path.start_with?(PREFIX) && suffix.match?(%r{\A[A-Za-z0-9._/-]+\.(?:jar|aar)\z}) && (suffix.split('/') & %w[. ..]).empty?
        raise Failure, 'Metro Android archive escaped Maven layout'
      end
      suffix
    end

    def phase(phase, service, provider:, verify_only: false)
      prepare_return_agent(phase, verify_only)
      outputs = {}
      proofs = @phases.fetch(phase).to_h do |name, plan|
        @compilation = name
        local = plan.fetch('local_modules').to_h { |dependency| [dependency, outputs.fetch(dependency)] }
        plan = plan.merge('local_inputs' => local)
        directory = File.join(@output, "#{observation_prefix}-#{phase}")
        proof = if plan['support_only']
                  support(phase, directory, plan, service, provider, verify_only)
                else
                  prepare_inputs(plan, verify_only)
                  replay_invocation(phase, plan, service, provider: provider, verify_only: verify_only)
                end
        outputs[name] = { 'path' => File.join(directory, 'compiled'), 'sha256' => proof.fetch('compiler_output_sha256') }
        [name, proof]
      end
      proofs
    ensure
      @compilation = nil
    end

    def support(_phase, directory, plan, service, provider, verify_only)
      prepare_inputs(plan, verify_only)
      record(directory, plan, observed_provider(service), provider.remaining_seconds) unless verify_only || File.directory?(directory)
      run_path = File.join(directory, 'run.json')
      run = JSON.parse(RANGE.read_range_file(run_path, 16 * 1024))
      nonce = run.fetch('nonce')
      unless run.values_at('schema', 'exit_status', 'argv_sha256') == [1, 0, Maintenance.digest(command(plan, nonce))] &&
             nonce.match?(/\A[0-9a-f]{32}\z/) && run.fetch('files').keys.sort == (WITNESS_FILES + ['compiler.log']).sort
        raise Failure, 'Metro Android support compiler receipt changed'
      end
      run.fetch('files').each { |file, sha| AssessmentPacket.reference!(File.join(directory, file), sha) }
      verify_inputs!(plan)
      { 'state' => 'support_only', 'captured_invocation' => plan.fetch('span'), 'execution_receipt_sha256' => Maintenance.file_sha(run_path),
        'compiler_output_sha256' => Maintenance.digest(compiled_outputs(directory)) }
    end

    def prepare_inputs(plan, verify_only)
      return if verify_only

      plan.fetch('maven').each do |path, identity|
        target = input_path(path, identity)
        next if File.exist?(target)
        if path == LAUNCHER.first
          stage_input(path, identity, nil)
          next
        end
        seed = @seeds.fetch(identity.fetch('sha256'))
        verify_file!(seed, identity)
        FileUtils.mkdir_p(File.dirname(target))
        Dir.mktmpdir('metro-android-input-', File.dirname(target)) do |work|
          staged = File.join(work, File.basename(path))
          FileUtils.cp(seed, staged)
          verify_file!(staged, identity)
          File.rename(staged, target)
        end
      end
    end

    def observation_prefix
      "android-metro-return-#{@compilation}"
    end

    def jvm_arguments(plan)
      super + ['-Djava.io.tmpdir=.']
    end

    def verify_inputs!(plan)
      super
      verify_file!(@resource_jar, plan.fetch('resource')) if plan['resource']
      plan.fetch('local_inputs').each_value do |entry|
        path = entry.fetch('path')
        unless Maintenance.digest(compiled_outputs(File.dirname(path))) == entry.fetch('sha256')
          raise Failure, 'Metro Android compiled dependency output changed'
        end
      end
    end

    def resolved_args(plan, output)
      resolved = plan.fetch('maven').to_h { |path, identity| [PREFIX + path, input_path(path, identity)] }
      resolved[SDK_INPUT] = @sdk
      resolved[RESOURCE] = @resource_jar if plan['resource']
      pattern = /\{(?:home|sdk|work)\}\/[^:\s,]+/
      args = plan.fetch('arguments').map do |arg|
        arg.gsub(pattern) do |path|
          dependency = LOCAL.match(path)&.captures&.first
          if dependency
            plan.fetch('local_inputs').fetch(dependency).fetch('path')
          elsif path.start_with?('{work}/') && path.end_with?('.kt')
            File.join(@source.root, path.delete_prefix('{work}/'))
          else
            resolved.fetch(path)
          end
        end
      end
      raise Failure, 'Unresolved placeholder in Metro Android compiler invocation' if args.any? { |arg| arg.match?(/\{[a-z]+\}/) }

      args + ['-d', output, *plan.fetch('sources').keys.map { |path| File.join(@source.root, path) }]
    end

    def compiled_outputs(directory)
      root = File.join(directory, 'compiled')
      paths = Dir.glob('compiled/**/*.{class,kotlin_module}', base: directory).sort
      unless File.realpath(root) == root && paths.size.between?(1, 2048) && paths.any? { |path| path.end_with?('.class') }
        raise Failure, 'Metro Android compiler emitted no scoped class output'
      end
      paths.to_h do |relative|
        path = File.join(directory, relative)
        raise Failure, 'Unsafe Metro Android compiler output' unless File.realpath(path) == path && File.file?(path)

        [relative, Maintenance.file_sha(path)]
      end
    end
  end
end
