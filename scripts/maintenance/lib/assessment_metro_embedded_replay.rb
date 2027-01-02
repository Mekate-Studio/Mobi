# frozen_string_literal: true

require_relative 'assessment_metro_classpath_replay'

module Maintenance
  # Close the recorded embedded ownership conflicts only after revalidating the
  # selected outer archives, their members and the captured classpath closure.
  class AssessmentMetroEmbeddedReplay
    PHASES = AssessmentMetroClasspathReplay::PHASES
    BOOTSTRAP = AssessmentToolchainBootstrapReplay
    CLASSPATHS = AssessmentClasspathReplay
    EMBEDDED = AssessmentEmbeddedClasses
    ANTLR = AssessmentEmbeddedAntlr
    STORE = '.maintenance/metro-embedded-replays'
    CONFLICT = 'embedded_claim_conflict'

    attr_reader :binding, :prior_classpaths

    def initialize(root, metro_path, attribution_path, kotlin_path, refresh_path, classpath_path)
      @root = root
      @classpath = AssessmentMetroClasspathReplay.new(root, metro_path, attribution_path, kotlin_path, refresh_path)
      @prior_classpaths = @classpath.retained_phases(classpath_path)
      binding = @classpath.binding
      @binding = binding.merge('classpath_checkpoint_sha256' => Maintenance.file_sha(classpath_path))
      metro = binding.fetch('metro_report')
      owner = File.expand_path('../../../..', metro)
      report, file, seal = AssessmentPacket.read(owner, metro)
      raise Failure, 'Metro embedded replay source changed' unless seal == binding.fetch('parent_packet_sha256')

      @directory = File.dirname(file)
      @native = binding.fetch('native_run_id')
      @row = BOOTSTRAP.metro_pair!(report)
      @files = @row.dig('stages', 'evidence', 'files')
      @tools = @row.dig('stages', 'qualification', 'binding', 'execution_files').to_h { |tool| tool.values_at('name', 'sha256') }
      @capture_time = AssessmentMetroSecurityReplay.capture_time(report)
      policy = JSON.parse(File.read(File.join(owner, 'maintenance-policy.json')))
      @max_age = policy.fetch('release_evidence_max_age_hours') * 3600
      @provider = RetainedPublisher.new(@directory, report.fetch('provider_evidence'), @capture_time, @max_age)
      @ledger_path = File.join(File.dirname(File.expand_path(refresh_path)), AssessmentMetroSecurityRefresh::LEDGER)
      @ledger_sha = Maintenance.file_sha(@ledger_path)
      @selected_archives = JSON.parse(File.read(refresh_path)).fetch('selected_archives')
      @phases = PHASES.to_h { |phase| [phase, phase_inputs(owner, phase)] }
      @registry = retained_registry
      @comparisons = {}
    end

    def replay
      store = RunStore.new(File.join(@root, STORE))
      id = @binding.fetch('run_id')
      store.lock(id) do
        file = store.path(id, '.json')
        phases = BOOTSTRAP.read_checkpoint(file, @binding)
        reused = phases.keys
        PHASES.each do |phase|
          receipt = verify_phase(phase)
          AssessmentPacket.reference!(@ledger_path, @ledger_sha)
          if phases.key?(phase)
            raise Failure, 'Metro embedded phase checkpoint changed' unless phases.fetch(phase) == receipt
            next
          end

          phases[phase] = receipt
          BOOTSTRAP.write_checkpoint(file, @binding, phases)
        end
        { 'state' => 'metro_embedded_ownership_replayed', 'file' => file, 'run_id' => id, 'reused_phases' => reused,
          'patch_sha256' => @binding.fetch('patch_sha256'), 'parent_packet_sha256' => @binding.fetch('parent_packet_sha256'),
          'budget' => @binding.fetch('budget'), 'retained_publisher_responses_read' => @provider.responses,
          'phases' => phases.transform_values { |phase| phase.except('comparison') }, 'adoption_authorized' => false }
      end
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Metro embedded replay evidence is missing or malformed'
    end

    def retained_phases(path)
      file = File.expand_path(path)
      original = AssessmentBootstrapOwnership.read_json(file, 8 * 1024 * 1024, Maintenance.file_sha(file))
      publisher = @binding.fetch('kotlin_publisher').merge('file' => original.dig('kotlin_publisher', 'file'))
      binding = @binding.merge('metro_report' => original.fetch('metro_report'), 'kotlin_publisher' => publisher)
      phases = BOOTSTRAP.read_checkpoint(file, binding)
      raise Failure, 'Both Metro embedded phase checkpoints are required' unless phases.keys == PHASES

      phases
    end

    def phase_inputs(owner, phase)
      self.class.capture_phase(owner, @directory, @native, @row, phase, @tools)
    end

    def self.capture_phase(owner, directory, native, row, phase, tools)
      prefix = "native/#{native}/steps/#{phase}-toolchain-mobile/"
      files = row.dig('stages', 'evidence', 'files')
      capture = ->(name) { CLASSPATHS.native_json(directory, prefix + name + '.json', files) }
      resources = capture.call('native-resources')
      home = resources.fetch('java_home')
      verify_tools!(home, tools)
      provenance = capture.call('assessment-provenance')
      controls = File.join(owner, '.maintenance', 'runs-release-assessment', native, 'steps', phase + '-toolchain-mobile')
      ownership = AssessmentOwnership.derive(provenance)
      explicit = provenance.dig('owner_inputs', 'compiler_classpaths', 'inputs').values
      context = { 'java_home' => home, 'directory' => File.join(controls, EMBEDDED::DIRECTORY) }
      if files.key?(prefix + 'embedded-publisher-tools.json')
        unless capture.call('embedded-publisher-tools') == AssessmentEmbeddedPublisher::GRADLE_JARS
          raise Failure, 'Embedded signature verifier manifest changed'
        end
        context['publisher_tools'] = File.join(controls, AssessmentEmbeddedPublisher::TOOL_DIRECTORY)
      end
      { 'capture' => capture.call('embedded-classes'), 'provenance' => provenance, 'ownership' => ownership,
        'selection' => EMBEDDED.selection(provenance.fetch('archives'), ownership, explicit),
        'antlr_capture' => { 'manifest' => capture.call('embedded-antlr-inputs'), 'directory' => File.join(controls, ANTLR::CAPTURE_DIRECTORY) },
        'antlr_selection' => ANTLR.selection(provenance, ownership),
        'context' => context,
        'advisory' => AssessmentMetroSecurityReplay.phase_receipts(directory, row, native, phase).first }
    end

    def self.verify_tools!(home, tools)
      paths = [EMBEDDED::SOURCE, EMBEDDED::RELOCATION_SOURCE, File.expand_path('../MobiAntlrRelocationProof.java', __dir__),
        File.join(__dir__, 'assessment_embedded_classes.rb'), File.join(__dir__, 'assessment_embedded_packaging.rb'),
        File.join(__dir__, 'assessment_embedded_antlr.rb'), '/usr/bin/python3', *%w[java javac jar].map { |name| File.join(home, 'bin', name) }]
      if tools.key?(File.basename(AssessmentEmbeddedPublisher::VERIFIER))
        paths.concat([AssessmentEmbeddedPublisher::VERIFIER, File.join(__dir__, 'assessment_embedded_publisher.rb')])
      end
      paths.each { |path| AssessmentPacket.reference!(path, tools.fetch(File.basename(path))) }
    end

    def verify_phase(phase, &advisory_inputs)
      # Use the captured publisher route when replaying the original comparison.
      # The comparator and selection logic are bound to the native evidence.
      variable = 'KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'
      previous = ENV[variable]
      ENV[variable] = @registry
      verify_selected_phase(phase, &advisory_inputs)
    ensure
      ENV[variable] = previous
    end

    def retained_registry
      urls = @phases.values.map { |phase| phase.dig('advisory', 'embedded_antlr_provenance', 'publisher_receipt', 'url') }.uniq
      url = urls.first
      unless urls.one? && url.is_a?(String) && url.end_with?('/' + ANTLR::PUBLISHER_PATH)
        raise Failure, 'Metro embedded publisher route differs across the native phases'
      end

      AssessmentQualification.maven_endpoint(url.delete_suffix('/' + ANTLR::PUBLISHER_PATH))
    end

    def verify_selected_phase(phase, &advisory_inputs)
      classpath = @classpath.verify_phase(phase, &advisory_inputs)
      unless classpath == @prior_classpaths.fetch(phase) && classpath['state'] == 'complete'
        raise Failure, "Metro classpath checkpoint changed for #{phase}"
      end

      input = @phases.fetch(phase)
      required = input.fetch('selection')
      snapshot = input.fetch('capture')
      verify_container_members!(input)
      antlr = rederive_antlr.fetch(phase)
      key = Maintenance.digest([required, snapshot, antlr.fetch('comparison_sha256')])
      comparison = @comparisons[key] ||= EMBEDDED.compare(@provider, { phase => snapshot }, { phase => required },
        { phase => antlr }, relocation_context: { phase => input.fetch('context') }).fetch(phase)
      advisory = input.fetch('advisory')
      unless comparison['state'] == 'complete' && comparison == advisory.fetch('embedded_class_attribution')
        raise Failure, "Metro embedded member comparison is incomplete or changed for #{phase}"
      end

      conflicts = reconcile(input, comparison)
      saved_provenance = @row.dig('stages', 'security', 'provenance', phase)
      checked = AssessmentQualification.phase_provenance(saved_provenance, advisory.fetch('compiler_library_ownership'),
        receipt: { 'selected_archive_ownership' => @selected_archives.fetch(phase),
          'compiler_classpath_closure' => classpath, 'embedded_class_attribution' => comparison })
      unless saved_provenance.fetch('gaps').include?(CONFLICT) && !checked.fetch('gaps').include?(CONFLICT)
        raise Failure, "Metro aggregate embedded ownership conflict remains unresolved for #{phase}"
      end
      claims = comparison.fetch('archives').flat_map { |archive| archive.fetch('claims') }
      { 'state' => 'complete', 'containers_verified' => comparison.fetch('verified'), 'claims_verified' => claims.size,
        'verified_class_matches' => claims.sum { |claim| claim.fetch('verified_classes') }, 'resolved_conflicts' => conflicts,
        'cleared_provenance_gaps' => saved_provenance.fetch('gaps') - checked.fetch('gaps'),
        'remaining_provenance_gaps' => checked.fetch('gaps'), 'comparison' => comparison,
        'antlr_comparison_sha256' => antlr.fetch('comparison_sha256') }
    end

    def verify_container_members!(input)
      self.class.verify_container_members!(input)
    end

    def self.verify_container_members!(input)
      selection = input.fetch('selection')
      snapshot = input.fetch('capture')
      archives = snapshot.fetch('archives')
      unless snapshot.values_at('selection_sha256', 'selected') == [Maintenance.digest(selection), selection.size] &&
             archives.map { |archive| archive.except('classes', 'archive_retained') } == selection && selection.any?
        raise Failure, 'Metro embedded archive selection or member snapshot changed'
      end
      directory = input.dig('context', 'directory')
      ANTLR::ASM.each { |name, identity| verify_blob!(File.join(directory, name), identity) }
      archives.each do |row|
        identity = row.fetch('identity')
        path = File.join(directory, identity.fetch('sha256') + '.jar')
        verify_blob!(path, identity)
        unless row['archive_retained'] && EMBEDDED.inventory(path: path, identity: identity) == row.fetch('classes')
          raise Failure, 'Metro embedded container member inventory changed'
        end
      end
    end

    def self.verify_blob!(path, identity)
      raise Failure, 'Metro embedded container or comparison input bytes changed' unless EMBEDDED.safe_blob?(path, identity)
    end

    def rederive_antlr
      return @antlr if @antlr

      homes = @phases.values.map { |phase| phase.dig('context', 'java_home') }.uniq
      raise Failure, 'Metro embedded comparison JDK changed between phases' unless homes.one?

      captures = @phases.transform_values { |phase| phase.fetch('antlr_capture') }
      selected = @phases.transform_values { |phase| phase.fetch('antlr_selection') }
      proof = ANTLR.acquire(@provider, captures, selected, java_home: homes.first, max_age_seconds: @max_age, now: @capture_time)
      unless proof.all? { |phase, result| result['state'] == ANTLR::MATCH && result == @phases.dig(phase, 'advisory', 'embedded_antlr_provenance') }
        raise Failure, 'Metro embedded ANTLR comparison changed'
      end
      @antlr = proof
    end

    def reconcile(input, comparison)
      self.class.reconcile(input, comparison)
    end

    def self.reconcile(input, comparison, require_conflict: true)
      conflicts = input.dig('ownership', 'archives').select { |archive| archive['state'] == CONFLICT }
      raise Failure, 'No selected Metro embedded conflicts were recorded' if require_conflict && conflicts.empty?

      conflicts.map do |conflict|
        keys = conflict.values_at('scope', 'path', 'identity')
        archive = input.dig('provenance', 'archives').find { |entry| entry.values_at('scope', 'path', 'identity') == keys }
        proof = comparison.fetch('archives').find { |entry| entry.values_at('scope', 'path', 'identity') == keys }
        outer = conflict.fetch('components').map { |component| component.except('kind') }
        inner = archive.fetch('metadata').map { |item| item.fetch('component') }.uniq - outer
        matched = Array(proof&.fetch('claims')).select { |claim| claim['state'] == 'matched' && claim.fetch('verified_classes').positive? }
        unless conflict['selection_observed'] && outer.one? && inner.any? && (inner - matched.map { |claim| claim.fetch('component') }).empty?
          raise Failure, 'Selected Metro embedded conflict lacks matching publisher members'
        end
        { 'path' => conflict.fetch('path'), 'outer_component' => outer.first, 'embedded_components' => inner }
      end
    end

    class RetainedPublisher
      attr_reader :output, :receipts

      def initialize(directory, receipts, capture, max_age)
        @output = File.join(directory, 'evidence')
        @receipts = receipts
        @capture, @max_age = capture, max_age
        @reader = CLASSPATHS::RetainedBodies.new(@output, receipts)
        @clock_limit = Process.clock_gettime(Process::CLOCK_MONOTONIC) + QUEUE_SECONDS
        @responses = {}
      end

      QUEUE_SECONDS = AssessmentPublicationQueue::ASSESSMENT_SECONDS

      def evidence_time
        @capture
      end

      def remaining_seconds
        [@clock_limit - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max
      end

      def responses
        @responses.size
      end

      def get(url, json: false, max_bytes: AssessmentHTTP::MAX_BYTES)
        accept = URI(url).host == 'api.github.com' ? 'application/vnd.github+json' : '*/*'
        redirect = AssessmentEmbeddedPackaging::JETBRAINS_RECEIPT if url == AssessmentEmbeddedPackaging::JETBRAINS_REGISTRY
        transport = Maintenance.file_sha('/usr/bin/curl')
        matches = receipts.select do |row|
          row.values_at('url', 'request_sha256', 'request_accept', 'transport', 'transport_sha256', 'redirect') ==
            [url, Maintenance.digest(nil), accept, 'https', transport, redirect] &&
            (@capture - Time.iso8601(row.fetch('retrieved_at'))).between?(0, @max_age)
        end
        unless matches.one? && remaining_seconds.positive?
          raise Failure, 'Retained Metro embedded publisher receipt unavailable or ambiguous'
        end
        receipt = matches.first
        body = @reader.body(receipt, max_bytes)
        @responses[url] = receipt.fetch('sha256')
        json ? JSON.parse(body) : body
      end
    end
  end
end
