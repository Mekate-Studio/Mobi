# frozen_string_literal: true

require_relative 'assessment_metro_delegated_gradle'

module Maintenance
  # Recompute local Android JVM evidence against retained phase archive identities.
  class AssessmentMetroJvmObserver < AssessmentMetroDelegatedGradle
    AGENT = 'MobiRuntimeObserver'
    GRADLE_DAEMON = 'org.gradle.launcher.daemon.bootstrap.GradleDaemon'
    TOOLCHAIN_MAIN = 'org.jetbrains.amper.cli.MainKt'
    MARKER = AGENT + '$Marker'
    NONCE_PROPERTY = 'mobi.maintenance.runtime.nonce'
    RECORD = /\A([1-9]\d{0,8})-([1-9]\d{8,15})\.tsv\z/
    MAX_RECORDINGS = 24
    MAX_RECORDING_BYTES = 4 * 1024 * 1024
    MAX_PHASE_BYTES = 48 * 1024 * 1024

    def verify_prior!(reference, inputs)
      path = reference.fetch('file')
      AssessmentPacket.reference!(path, reference.fetch('sha256'))
      owner = File.expand_path('../../../..', path)
      previous, _, seal = AssessmentPacket.read(owner, path)
      manifest = previous.dig('selection', 'input')
      unless previous.dig('selection', 'mode') == 'retained_metro_security_pair' && manifest['file'] == 'metro-ownership-input.json' &&
             previous.values_at('native_qualification', 'policy_sha256') == [@native, @parent.fetch('policy_sha256')]
        raise Failure, "Metro #{self.class::LIBRARY} replay requires the matching retained delegated Gradle packet"
      end
      raw = File.join(File.dirname(path), manifest.fetch('file'))
      AssessmentPacket.reference!(raw, manifest.fetch('sha256'))
      input = JSON.parse(File.read(raw))
      @prior_phases = previous.dig('assessments', 0, 'stages', 'impact', 'compiler_service_replay', 'phases')
      unless input['inputs'] == inputs && input['delegated_gradle_replay'] && !input['bouncy_castle_replay'] && !input['netty_replay'] &&
             @prior_phases.keys == PHASES && @prior_phases.values.all? { |phase| phase.dig('delegated_gradle_replay', 'state') == 'verified' } &&
             AssessmentPacket.verify(owner, path).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Metro retained delegated Gradle packet could not be verified'
      end
      @donor_workspace = File.join(File.dirname(path), 'delegated-gradle-replay')
      @prior = { 'run_id' => previous.fetch('run_id'), 'packet_sha256' => seal }
    end

    def prior_source_impact(phase, service)
      previous = @prior_phases.fetch(phase)
      claims = %w[direct_jvm_class_origin protobuf_replay build_selection_replay factory_return_replay]
      unless previous.except(*claims, 'delegated_gradle_replay') == service
        raise Failure, 'Retained Metro service observations changed before provider replay'
      end
      previous.slice(*claims)
    end

    def phase(phase, provider:, saved:)
      if saved
        raise Failure, "Metro #{self.class::LIBRARY} checkpoint is missing provider observations" unless saved.dig(self.class::KEY, 'state') == 'verified'
      end
      prepare_agent(provider, verify_only: provider.nil? || !saved.nil?)
      super
    end

    def prepare_agent(provider, verify_only:)
      return if @agent

      dir = @workspace
      FileUtils.mkdir_p(dir, mode: 0o700) unless verify_only
      raise Failure, "Metro #{self.class::LIBRARY} observer directory missing or unsafe" unless File.realpath(dir) == dir

      agent = File.join(dir, "#{self.class::SLUG}-observer.jar")
      source = File.join(@source.root, "scripts/maintenance/#{AGENT}.java")
      source_sha = @source.files.fetch("scripts/maintenance/#{AGENT}.java").fetch('sha256')
      AssessmentPacket.reference!(source, source_sha)
      tools = @row.dig('stages', 'qualification', 'binding', 'execution_files').to_h { |entry| entry.values_at('name', 'sha256') }
      %w[java javac jar].each { |tool| AssessmentPacket.reference!(File.join(@java, 'bin', tool), tools.fetch(tool)) }
      Dir.mktmpdir("mobi-#{self.class::SLUG}-agent-") do |work|
        classes = File.join(work, 'classes')
        Dir.mkdir(classes)
        manifest = File.join(work, 'manifest')
        File.write(manifest, "Premain-Class: #{AGENT}\n\n")
        File.write(File.join(classes, 'mobi-observer-watches.tsv'), self.class::WATCHES.sort.map { |name, method| "#{name}\t#{method}\n" }.join)
        built = File.join(work, 'observer.jar')
        args = [[File.join(@java, 'bin/javac'), '-d', classes, source],
          [File.join(@java, 'bin/jar'), '--create', '--date=2026-01-01T12:00:00Z', '--file', built, '--manifest', manifest, '-C', classes, '.']]
        args.each do |argv|
          timeout = provider ? deadline(provider, 20) : 20
          status = Maintenance.run(argv, cwd: work, env: {}, log: File.join(work, 'tool.log'), timeout: timeout)
          raise Failure, "Metro #{self.class::LIBRARY} observer could not be compiled" unless status.success?
        end
        FileUtils.cp(built, agent) unless verify_only || File.exist?(agent) || File.symlink?(agent)
        AssessmentPacket.reference!(agent, Maintenance.file_sha(built))
      end
      @agent = agent
    rescue Errno::ENOENT
      raise Failure, "Metro #{self.class::LIBRARY} observer evidence missing"
    end

    def stage_maven(attempt, home)
      template = File.join(@workspace, 'maven-template')
      unless File.exist?(template)
        donor = File.join(@donor_workspace, 'maven-template')
        raise Failure, 'Unsafe retained Metro Maven template' unless File.realpath(donor) == donor

        Dir.mktmpdir('metro-maven-clone-', @workspace) do |work|
          staged = File.join(work, 'template')
          _, status = Open3.capture2e('/bin/cp', '-cR', donor, staged)
          raise Failure, 'Could not clone the Metro Maven template' unless status.success?

          File.rename(staged, template)
        end
      end
      # The ordinary staging path checks every cloned file against the sealed
      # donor receipt before the disposable build reads it.
      super
    end

    def run_local(attempt, files, provider)
      @recordings = File.join(attempt, "#{self.class::SLUG}-observations")
      Dir.mkdir(@recordings, 0o700)
      super
    ensure
      @recordings = nil
    end

    def execution_env(files, nonce)
      env = super
      env['JAVA_TOOL_OPTIONS'] = observer_options(nonce, @recordings, files.fetch('tmp')).join(' ') if @recordings
      env
    end

    def observer_options(nonce, output, tmp)
      if [@agent, output, tmp].any? { |path| path.match?(/[\s\x00"']/) }
        raise Failure, "Metro #{self.class::LIBRARY} observer paths must be safely representable in Java options"
      end
      ["-Djava.io.tmpdir=#{tmp}", "-D#{NONCE_PROPERTY}=#{nonce}", "-javaagent:#{@agent}=#{output}"]
    end

    def read_phase(phase, attempt)
      proof = super
      pids = proof.fetch('delegated_builds').values.flatten.map { |build| build.fetch('daemon_pid') }.uniq.sort
      captures = runtime_capture(phase, attempt, "#{self.class::SLUG}-observations")
      actual_daemons = captures.select { |capture| capture.fetch('roles').include?(GRADLE_DAEMON) }.map { |capture| capture.fetch('pid') }.sort
      unless actual_daemons == pids && captures.any? { |capture| capture.fetch('roles').include?(TOOLCHAIN_MAIN) }
        raise Failure, "#{self.class::LIBRARY} observer did not cover the delegated Gradle daemons and Kotlin Toolchain JVM"
      end
      details = additional_scope(phase, captures)
      findings = self.class::FINDINGS.to_h do |id, names|
        definitions = details.dig('advisory_definitions', id)
        classes = 0
        methods = 0
        captures.each do |capture|
          origins = capture.fetch('classes').select { |row| names.include?(row.fetch('name')) }.group_by { |row| row.fetch('name') }
          if origins.values.any? { |rows| rows.size > 1 }
            raise Failure, "#{self.class::LIBRARY} method origin is ambiguous in a captured JVM"
          end
          matching = origins.keys.select do |name|
            !definitions || origins.fetch(name).first.values_at('archive', 'identity') == definitions.fetch(name).values_at('jar', 'identity')
          end
          classes += matching.size
          methods += capture.fetch('methods').sum { |event| matching.include?(event.fetch('name')) ? event.fetch('count') : 0 }
        end
        verdict = if methods.positive?
                    'method_observed'
                  elsif classes.positive?
                    'class_loaded_method_unobserved'
                  else
                    'required_classes_unobserved_in_captured_jvms'
                  end
        [id, { 'class_observations' => classes, 'method_observations' => methods, 'state' => verdict }]
      end
      scope = { 'state' => 'verified', 'scope' => 'local_delegated_android_debug_jvms', 'observer_sha256' => Maintenance.file_sha(@agent),
        'prior_delegated_phase_sha256' => Maintenance.digest(@prior_phases.fetch(phase).fetch('delegated_gradle_replay')),
        'jvms' => captures, 'delegated_daemons' => actual_daemons, 'findings' => findings }
      scope['positive_control'] = verified_positive(attempt) if phase == 'baseline'
      proof.merge(self.class::KEY => scope.merge(details))
    end

    def additional_scope(_phase, _captures)
      {}
    end

    def validate_origin!(_name, _path); end

    def runtime_capture(phase, attempt, kind, nonce: File.basename(attempt))
      directory = File.join(attempt, kind)
      unless File.directory?(directory) && File.realpath(directory) == directory
        raise Failure, "#{self.class::LIBRARY} recording or class receipt missing"
      end
      files = Dir.children(directory).sort
      rows = files.grep(RECORD)
      recordings = rows.map { |name| name.delete_suffix('.tsv') + '.jfr' }
      unless rows.size.between?(1, MAX_RECORDINGS) && files == (rows + recordings).sort
        raise Failure, "#{self.class::LIBRARY} recording or class receipt missing"
      end
      paths = recordings.map { |name| File.join(directory, name) }
      sizes = paths.map do |path|
        unless File.file?(path) && File.realpath(path) == path && File.size(path).between?(128, MAX_RECORDING_BYTES)
          raise Failure, "#{self.class::LIBRARY} recording is invalid or exceeds its bound"
        end
        File.size(path)
      end
      raise Failure, "#{self.class::LIBRARY} phase recording byte limit" if sizes.sum > MAX_PHASE_BYTES

      decoded = decode(paths)
      unless decoded.keys.sort == recordings.sort
        raise Failure, "#{self.class::LIBRARY} recording inventory changed during decoding"
      end
      parsed = rows.zip(paths).map do |name, path|
        file = File.join(directory, name)
        parsed = parse_jvm(phase, nonce, file, path, decoded.fetch(File.basename(path)))
        parsed
      end
      pids = parsed.map { |row| row.fetch('pid') }
      if pids.uniq.size != pids.size || !(parsed.flat_map { |row| row.fetch('java_children') }.uniq - pids).empty?
        raise Failure, "#{self.class::LIBRARY} observer missed a recorded Java child or JVM identities overlap"
      end
      parsed.sort_by { |row| row.fetch('pid') }
    end

    def decode(paths)
      Dir.mktmpdir("mobi-#{self.class::SLUG}-decode-") do |work|
        out = File.join(work, 'decoded.tsv')
        status = Maintenance.run([File.join(@java, 'bin/java'), '-Xmx128m', '-cp', @agent, AGENT, *paths],
          cwd: work, env: {}, log: out, stderr_log: File.join(work, 'error.log'), timeout: 35)
        raise Failure, "#{self.class::LIBRARY} JFR verification could not decode the retained recordings" unless status.success?

        decoded = {}; current = nil
        AssessmentPublicationQueue.read_range_file(out, 2 * 1024 * 1024).lines(chomp: true).each do |line|
          row = line.split("\t", -1)
          if row.first == 'recording' && row.size == 2 && !decoded.key?(row.last)
            current = row.last
            decoded[current] = []
          elsif current && %w[vm method java-child].include?(row.first)
            decoded.fetch(current) << row
          else
            raise Failure, "#{self.class::LIBRARY} JFR output is missing or malformed"
          end
        end
        decoded
      end
    end

    def parse_jvm(phase, nonce, path, recording, decoded)
      match = RECORD.match(File.basename(path))
      pid, start = match.captures.map(&:to_i)
      rows = AssessmentPublicationQueue.read_range_file(path, 64 * 1024).lines(chomp: true).map { |line| line.split("\t", -1) }
      unless rows.first == ['start', pid.to_s, start.to_s, nonce] && rows.last == ['shutdown'] && rows.size <= 100 &&
             rows[1...-1].all? { |row| (row.first == 'class' && row.size == 5) || (row.first == 'role' && row.size == 2) }
        raise Failure, "#{self.class::LIBRARY} JVM class observation is incomplete"
      end
      classes = rows.select { |row| row.first == 'class' }.map do |_, name, source, bytes, sha|
        if source.start_with?('jrt:')
          jdk_origin(name, source.delete_prefix('jrt:'), bytes, sha)
        elsif name != MARKER && !name.start_with?('sun.')
          identity = expected_identity(phase, source)
          unless [sha, bytes] == [identity.fetch('sha256'), identity.fetch('bytes').to_s]
            raise Failure, "#{self.class::LIBRARY} defining JAR differs from the observed class receipt"
          end
          validate_origin!(name, source)
          { 'name' => name, 'archive' => File.basename(source), 'identity' => identity, 'local_path' => source.delete_prefix(@workspace + '/') }
        else
          raise Failure, "#{self.class::LIBRARY} JDK or readiness observation origin is invalid" unless [source, bytes, sha] == ['-', '-', '-']

          { 'name' => name }
        end
      end
      unless decoded.select { |row| row.first == 'vm' }.uniq == [['vm', pid.to_s, "-D#{NONCE_PROPERTY}=#{nonce}"]] &&
             decoded.include?(['method', MARKER, 'ready']) && classes.any? { |row| row['name'] == MARKER }
        raise Failure, "#{self.class::LIBRARY} JVM startup or method-trace readiness was not proven"
      end
      counts = decoded.select { |row| row.first == 'method' }.tally
      unless counts.keys.all? { |_, name, _| name.start_with?('sun.') || classes.any? { |row| row['name'] == name } }
        raise Failure, "#{self.class::LIBRARY} recorded method has no observed class origin"
      end
      { 'pid' => pid, 'started_millis' => start, 'roles' => rows.select { |row| row.first == 'role' }.map(&:last).sort,
        'classes' => classes, 'methods' => counts.sort.map { |(_, name, method), count| { 'name' => name, 'method' => method, 'count' => count } },
        'java_children' => decoded.filter_map { |row| Integer(row.last) if row.first == 'java-child' }.uniq.sort,
        'observations_sha256' => Maintenance.file_sha(path), 'recording_sha256' => Maintenance.file_sha(recording) }
    end

    def jdk_origin(_name, _module_name, _bytes, _sha)
      raise Failure, "#{self.class::LIBRARY} unexpected JDK module observation"
    end

    def expected_identity(phase, path)
      unless path.start_with?(@workspace + '/') && self.class::JAR_NAME.match?(File.basename(path)) && File.realpath(path) == path && File.file?(path)
        raise Failure, "#{self.class::LIBRARY} defining JAR lies outside the owned replay inputs"
      end
      @archive_identities ||= {}
      expected = @archive_identities[phase] ||= phase_archive_identities(phase)
      sha = Maintenance.file_sha(path)
      size = File.size(path)
      identity = { 'sha256' => sha, 'bytes' => size }
      unless expected.fetch(File.basename(path), []).include?(identity)
        raise Failure, "#{self.class::LIBRARY} defining JAR does not match the retained phase archive"
      end
      identity
    end

    def phase_archive_identities(phase)
      evidence = "native/#{@native.fetch('run_id')}/steps/#{phase}-toolchain-mobile/assessment-provenance.json"
      data = AssessmentClasspathReplay.native_json(@native_directory, evidence, @row.dig('stages', 'evidence', 'files'))
      archives = data.fetch('archives').select { |row| self.class::JAR_NAME.match?(File.basename(row.fetch('path'))) }
      archives.group_by { |row| File.basename(row.fetch('path')) }.transform_values { |rows| rows.map { |row| row.fetch('identity') }.uniq }
    end
  end
end
