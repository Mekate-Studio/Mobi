# frozen_string_literal: true

require 'open3'
require_relative '../../ci/delegated_kotlin'
require_relative 'assessment_metro_service_replay'

module Maintenance
  # Classify only the unsupported endpoints in the retained Metro interval.
  # Whole-file and member matches are scoped to observed build inputs.
  class AssessmentMetroBuildSelection
    GROUP = 'dev.zacsweers.metro'
    WRAPPER = %r{(?:\A|/)gradle/wrapper/gradle-wrapper\.jar\z}
    TOOLING_FILES = %w[compiler-tests/repl.js gradle-plugin/src/main/resources/dev/zacsweers/metro/gradle/analysis/graph-viewer.js
      idea-plugin/marketplace-description.html metrow renovate.json5 scripts/check-ci-status.py
      scripts/classify-ci-changes.py scripts/test-classify-ci-changes.py].freeze
    RESOLVED_RUNTIME = %w[runtime runtime-iosarm64 runtime-iossimulatorarm64 runtime-jvm].freeze
    DIRECT = %w[compiler runtime-iossimulatorarm64 runtime-jvm].freeze
    PHASES = AssessmentMetroServiceReplay::PHASES
    GRADLE = DelegatedKotlin
    DAEMON = "lib/gradle-daemon-main-#{GRADLE::VERSION}.jar"
    AGENT = "lib/agents/gradle-instrumentation-agent-#{GRADLE::VERSION}.jar"
    WRAPPER_MAIN = "lib/plugins/gradle-wrapper-main-#{GRADLE::VERSION}.jar"
    GRADLE_MEMBERS = [DAEMON, AGENT, "lib/gradle-wrapper-shared-#{GRADLE::VERSION}.jar", WRAPPER_MAIN].freeze
    DAEMON_CLASS = 'org.gradle.launcher.daemon.bootstrap.GradleDaemon'
    GIT_SHA = /\A[0-9a-f]{40}\z/

    def initialize(source, report, row, directory, native, input, original_inputs)
      @source, @report, @row, @directory, @native = source, report, row, directory, native
      @files = row.dig('stages', 'evidence', 'files')
      @provider = AssessmentClasspathReplay::RetainedBodies.new(File.join(directory, 'evidence'), report.fetch('provider_evidence'))
      @distribution = input.fetch('gradle_distribution').fetch('file')
      version_pin = File.read(File.join(source.root, 'kotlin'))
      unless version_pin.match?(GRADLE::TOOLCHAIN) && version_pin.match?(GRADLE::TOOLCHAIN_SHA) &&
             input.dig('gradle_distribution', 'sha256') == GRADLE::SHA256
        raise Failure, 'Metro build selection requires the pinned Toolchain Gradle distribution'
      end
      verify_prior!(input.fetch('prior_report'), original_inputs)
      @endpoints = endpoints!
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Metro build-selection input is missing or malformed'
    end

    def verify_prior!(reference, inputs)
      path = reference.fetch('file')
      AssessmentPacket.reference!(path, reference.fetch('sha256'))
      owner = File.expand_path('../../../..', path)
      prior, _, seal = AssessmentPacket.read(owner, path)
      input = prior.dig('selection', 'input')
      unless prior.dig('selection', 'mode') == 'retained_metro_security_pair' && input['file'] == 'metro-ownership-input.json' &&
             prior.values_at('native_qualification', 'policy_sha256') == [@native, @report.fetch('policy_sha256')]
        raise Failure, 'Metro build selection requires the matching retained protobuf packet'
      end
      manifest = File.join(File.dirname(path), input.fetch('file'))
      AssessmentPacket.reference!(manifest, input.fetch('sha256'))
      config = JSON.parse(File.read(manifest))
      @prior_phases = prior.dig('assessments', 0, 'stages', 'impact', 'compiler_service_replay', 'phases')
      unless config.values_at('inputs', 'protobuf_replay', 'build_selection_replay') == [inputs, true, nil] &&
             @prior_phases.keys == PHASES && @prior_phases.values.all? { |phase| phase.dig('protobuf_replay', 'state') == 'verified' } &&
             AssessmentPacket.verify(owner, path).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Metro retained protobuf packet could not be verified'
      end
      @prior = { 'run_id' => prior.fetch('run_id'), 'packet_sha256' => seal }
    end

    def endpoints!
      ref = @row.dig('stages', 'upstream', 'interval_reference')
      raise Failure, 'Unexpected Metro build-selection interval' unless ref['file'] == 'interval-metro-1.6.1.json'

      path = File.join(@directory, ref.fetch('file'))
      AssessmentPacket.reference!(path, ref.fetch('sha256'))
      interval = JSON.parse(AssessmentPublicationQueue.read_range_file(path, AssessmentClasspaths::MAX_TEXT))
      upstream = @row.dig('stages', 'upstream')
      unless interval.values_at('state', 'source_method', 'baseline_commit', 'candidate_commit') ==
             ['collected', 'git_endpoint_diff', *upstream.values_at('baseline_commit', 'candidate_commit')] &&
             interval.dig('source_identity', 'state') == 'verified_against_advertisement'
        raise Failure, 'Metro build selection requires verified source endpoints'
      end
      @interval_sha = ref.fetch('sha256')
      changes = @row.dig('stages', 'impact', 'changed_files').select { |row| row['kind'] == 'unsupported_change_format' }
      unsupported = changes.to_h { |row| [row.fetch('path'), row] }
      selected = interval.fetch('files').select { |row| unsupported.key?(row.fetch('filename')) }
      wrappers, other = selected.partition { |row| row['binary'] == true }
      unless selected.size == changes.size && selected.map { |row| row.fetch('filename') }.sort == unsupported.keys.sort &&
             wrappers.size == 6 && interval.fetch('files').count { |row| row['binary'] == true } == wrappers.size &&
             wrappers.all? { |row| WRAPPER.match?(row.fetch('filename')) } && other.map { |row| row.fetch('filename') }.sort == TOOLING_FILES.sort
        raise Failure, 'Metro build selection does not cover every unsupported and binary source change'
      end
      selected.each do |row|
        impact = unsupported.fetch(row.fetch('filename'))
        unless row.values_at('status', 'patch_sha256') == impact.values_at('status', 'patch_sha256') &&
               PHASES.all? { |phase| valid_endpoint?(row, phase) }
          raise Failure, 'Metro unsupported file endpoint identity changed'
        end
      end
      selected
    end

    def valid_endpoint?(row, phase)
      mode, blob = row.values_at("#{phase}_mode", "#{phase}_blob")
      GIT_SHA.match?(blob.to_s) && (mode == '000000' ? blob == '0' * 40 : %w[100644 100755].include?(mode) && blob != '0' * 40)
    end

    def prior_source_impact(phase, service)
      previous = @prior_phases.fetch(phase)
      unless previous.except('direct_jvm_class_origin', 'protobuf_replay') == service
        raise Failure, 'Metro retained service observation changed'
      end

      previous.slice('direct_jvm_class_origin', 'protobuf_replay')
    end

    def phase(phase)
      raise Failure, 'Unexpected Metro build-selection phase' unless PHASES.include?(phase)

      native = @native.fetch('run_id')
      prefix = "native/#{native}/steps/#{phase}-toolchain-mobile/"
      names = %w[assessment-provenance compiler-classpaths delegated-graphs downloaded-artifacts native-resources observed-jvms
        observed-native-children resolved-graphs]
      raw = names.to_h { |name| [name, AssessmentClasspathReplay.native_json(@directory, "#{prefix}#{name}.json", @files)] }
      version = phase == 'baseline' ? @row.fetch('baseline') : @row.dig('release', 'version')
      archives = metro_archives(raw, version)
      launch = delegated_launch(raw)
      result = inspect(phase, archives)
      verify_gradle_members!(result.fetch('gradle'), raw.fetch('downloaded-artifacts').fetch('home'), launch.fetch('installation'))
      dispositions = classify(phase, result, raw)
      { 'state' => dispositions.all? { |item| %w[outside_observed_selection absent].include?(item['state']) } ? 'verified' : 'incomplete',
        'prior_source_impact' => @prior, 'interval_sha256' => @interval_sha, 'source_files' => dispositions,
        'metro_archives' => archives.transform_values { |archive| archive.except('file') }.transform_keys { |key| File.basename(key) },
        'archive_inventories' => result.fetch('metro'),
        'delegated_launch' => launch.merge('distribution' => { 'url' => GRADLE::URL, 'sha256' => GRADLE::SHA256, 'bytes' => GRADLE::SIZE },
          'member_inventories' => result.fetch('gradle')),
        'capture_sha256' => names.to_h { |name| [name, @files.fetch("#{prefix}#{name}.json")] },
        'scope' => 'resolved Metro publications, captured Mobi compiler inputs and delegated Gradle process launches' }
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, "Metro build-selection capture is missing or malformed for #{phase}"
    end

    def metro_archives(raw, version)
      owner = raw.fetch('assessment-provenance').fetch('owner_inputs')
      unless owner.values_at('complete_target_graph', 'toolchain_version', 'compiler_classpaths', 'delegated_graphs') ==
             [true, '0.14.1', raw.fetch('compiler-classpaths'), raw.fetch('delegated-graphs')]
        raise Failure, 'Metro selected build graph changed or is incomplete'
      end
      direct = owner.fetch('invocations').flat_map do |invocation|
        paths = invocation.fetch('plugins') + invocation.fetch('library_inputs').map { |input| input.fetch('path') }
        paths.filter_map { |path| [path, invocation.fetch('platform')] if path.include?('/dev/zacsweers/metro/') }
      end.group_by(&:first)
      resolved = metro_nodes(raw.fetch('resolved-graphs')).uniq
      unless resolved.map { |node| node.fetch('name') }.sort == RESOLVED_RUNTIME &&
             resolved.all? { |node| node.values_at('requested', 'selected') == [version, version] } &&
             metro_nodes(raw.fetch('delegated-graphs')).empty? && !JSON.generate(raw.fetch('delegated-graphs')).match?(/zacsweers[.\/]metro/)
        raise Failure, 'Metro resolution or delegated plugin selection changed'
      end
      identities = owner.fetch('selected_plugin_artifacts').merge(raw.fetch('compiler-classpaths').fetch('inputs').transform_values do |input|
        input.fetch('identity', {}).slice('sha256', 'bytes')
      end)
      publication_paths = (['compiler'] + RESOLVED_RUNTIME).to_h do |name|
        extension = name.start_with?('runtime-ios') ? 'klib' : 'jar'
        basename = "#{name}-#{version}.#{extension}"
        [name, "dev/zacsweers/metro/#{name}/#{version}/#{basename}"]
      end
      platforms = { 'compiler' => %w[android iosSimulatorArm64], 'runtime-jvm' => %w[android],
        'runtime-iossimulatorarm64' => %w[iosSimulatorArm64] }
      qualified = DIRECT.all? do |name|
        paths = direct.select { |path, _| path.end_with?('/' + publication_paths.fetch(name)) }
        paths.one? && paths.values.first.map(&:last).uniq.sort == platforms.fetch(name)
      end
      unless direct.keys.size == DIRECT.size && qualified
        raise Failure, 'Metro compiler input paths or target coverage changed'
      end
      publication_paths.to_h do |name, path|
        url = "https://repo.maven.apache.org/maven2/#{path}"
        receipt = @provider.receipt(url)
        identity = receipt.slice('sha256', 'bytes')
        selected = direct.keys.find { |value| value.end_with?('/' + path) }
        if selected && identities.fetch(selected) != identity
          raise Failure, 'Metro selected archive differs from the retained publication'
        end
        [path, { 'identity' => identity, 'file' => File.join(@directory, 'evidence', identity.fetch('sha256') + '.body'),
          'publisher_url' => url, 'publisher_receipt_sha256' => Maintenance.digest(receipt),
          'selection' => selected ? 'observed_compiler_input' : 'resolved_coordinate_only', 'classpath' => selected,
          'platforms' => selected ? platforms.fetch(name) : [] }]
      end
    end

    def metro_nodes(value)
      case value
      when Hash
        return [value] if value['group'] == GROUP

        value.values.flat_map { |child| metro_nodes(child) }
      when Array
        value.flat_map { |child| metro_nodes(child) }
      else
        []
      end
    end

    def delegated_launch(raw)
      tasks = raw.fetch('delegated-graphs').map { |row| row.fetch('data') }
      unless tasks.map { |row| row.fetch('generated_task') }.sort == %w[_android-app_buildAndroidDebug _android-app_prepareAndroidDebug] &&
             tasks.all? { |row| complete_delegate?(row) }
        raise Failure, 'Metro build selection requires both passing delegated Android task graphs'
      end
      commands = raw.fetch('observed-jvms').map { |row| row.fetch('command').split }
      daemons = commands.select { |argv| argv.include?(DAEMON_CLASS) }
      home = File.join(raw.fetch('native-resources').fetch('workspace'), 'home') + '/'
      cache = "Library/Caches/JetBrains/Kotlin/extract.cache/#{GRADLE::CACHE_KEY}."
      installations = daemons.map do |argv|
        index = argv.index('-cp')
        path = argv[index + 1] if index
        install = path&.delete_prefix(home)&.delete_suffix('/' + DAEMON)
        unless install&.match?(%r{\A#{Regexp.escape(cache)}[a-zA-Z0-9]+\.d\z}) && path == home + install + '/' + DAEMON &&
               argv.last(2) == [DAEMON_CLASS, GRADLE::VERSION] && argv.grep(/\A-javaagent:/) == ["-javaagent:#{home}#{install}/#{AGENT}"]
          raise Failure, 'Metro delegated Gradle launch differs from the selected installation'
        end
        install
      end.uniq
      unless installations.one?
        raise Failure, 'Metro delegated Gradle launch is missing or ambiguous'
      end
      { 'gradle' => GRADLE::VERSION, 'installation' => installations.first, 'daemon_launches' => daemons.size,
        'launcher_class' => DAEMON_CLASS, 'launcher_classpath' => DAEMON, 'java_agent' => AGENT,
        'tasks' => tasks.map { |row| row.slice('generated_task', 'build_outcome', 'resolution_coverage') } }
    end

    def complete_delegate?(row)
      coverage = row.fetch('resolution_coverage')
      observed = coverage.fetch('observed')
      row.values_at('gradle', 'build_outcome') == [GRADLE::VERSION, 'passed'] &&
        coverage.values_at('state', 'completed', 'matched') == ['complete', observed, observed] &&
        observed.between?(1, coverage.fetch('limit'))
    end

    def inspect(phase, archives)
      distribution = { 'file' => @distribution, 'identity' => { 'sha256' => GRADLE::SHA256, 'bytes' => GRADLE::SIZE },
        'members' => GRADLE_MEMBERS.map { |member| "gradle-#{GRADLE::VERSION}/#{member}" } }
      request = { 'names' => @endpoints.map { |row| File.basename(row.fetch('filename')) }.uniq,
        'blobs' => @endpoints.map { |row| row.fetch("#{phase}_blob") }.uniq, 'metro' => archives, 'gradle' => distribution }
      helper = File.join(@source.root, 'scripts/maintenance/assessment_metro_build_selection.py')
      out, error, status = Open3.capture3({ 'PYTHONDONTWRITEBYTECODE' => '1', 'PATH' => '/usr/bin:/bin' }, '/usr/bin/python3', helper,
        stdin_data: JSON.generate(request), unsetenv_others: true)
      raise Failure, error.strip unless status.success?

      JSON.parse(out)
    end

    def verify_gradle_members!(inventory, downloads, install)
      zip = "Library/Caches/JetBrains/Kotlin/download.cache/#{GRADLE::CACHE_KEY}"
      matches = GRADLE_MEMBERS.all? do |member|
        inventory.fetch("gradle-#{GRADLE::VERSION}/#{member}").fetch('identity') == downloads.fetch("#{install}/#{member}")
      end
      unless downloads[zip] == { 'sha256' => GRADLE::SHA256, 'bytes' => GRADLE::SIZE } && matches
        raise Failure, 'Metro delegated Gradle members differ from the captured installation'
      end
    end

    def classify(phase, result, raw)
      metro = result.fetch('metro').values.flat_map { |item| item.fetch('matches') }
      gradle = result.fetch('gradle')
      commands = %w[observed-jvms observed-native-children].flat_map { |name| raw.fetch(name).map { |row| row.fetch('command') } }
      if commands.any? { |command| command.include?('org.gradle.wrapper.GradleWrapperMain') }
        raise Failure, 'A Gradle wrapper launch requires separate file-origin evidence'
      end
      embedded_wrapper = "gradle-#{GRADLE::VERSION}/#{WRAPPER_MAIN}!/gradle-wrapper.jar"
      @endpoints.map do |row|
        path = row.fetch('filename')
        blob, mode = row.values_at("#{phase}_blob", "#{phase}_mode")
        basename = File.basename(path)
        matches = metro.select { |item| item['git_blob'] == blob || File.basename(item.fetch('path')) == basename }
        independent = gradle.values.flat_map { |entry| entry.fetch('matches') }.select { |item| item['git_blob'] == blob }
        launches = commands.count { |command| command.match?(/(?:\A|[\s\/'"])#{Regexp.escape(basename)}(?=[\s'"]|\z)/) }
        state = if mode == '000000'
                  'absent'
                elsif matches.any? { |item| item['git_blob'] == blob }
                  'publication_match_requires_source_mapping'
                elsif !matches.empty? || launches.positive? || @source.files.key?(path) ||
                      independent.any? { |item| !row['binary'] || item['path'] != embedded_wrapper }
                  'selection_unresolved'
                else
                  'outside_observed_selection'
                end
        { 'path' => path, 'git_blob' => mode == '000000' ? nil : blob, 'mode' => mode, 'binary' => row.fetch('binary'),
          'state' => state, 'metro_publication_matches' => matches, 'observed_command_name_matches' => launches,
          'matching_bytes_in_gradle_distribution' => independent }
      end
    end
  end
end
