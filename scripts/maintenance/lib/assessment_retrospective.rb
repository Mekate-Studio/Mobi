# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'assessment_bundle'
require_relative 'assessment_security'
require_relative 'assessment_kotlin_tuple'
require_relative 'assessment_release_identity'

module Maintenance
  module AssessmentRetrospective
    PHASES = %w[baseline candidate].freeze
    NATIVE_PATH = %r{\Anative/[0-9a-f]{32}/(?:steps/(?:baseline|candidate)-toolchain-mobile/[A-Za-z0-9_.-]+|result\.json|assessment-advisories-(?:baseline|candidate)\.json)\z}
    module_function

    def historical_input(path)
      file = File.expand_path(path)
      packet, file, seal = AssessmentPacket.read(File.expand_path('../../../..', file), file)
      rows = packet.fetch('assessments').select { |row| row['assessment_started'] }
      unless rows.one? && rows.first['component'] == 'kotlin' && packet['operation_state'] == 'assessment_packet_recorded'
        raise Failure, 'Replay requires one completed Kotlin assessment packet'
      end

      [packet, rows.first, File.dirname(file), seal]
    end

    def kotlin_rehearsal_input(path)
      file = File.expand_path(path)
      packet, row, directory, seal = historical_input(file)
      upstream = row.fetch('stages').fetch('upstream')
      version = row.dig('release', 'version')
      interval = read_upstream(directory, upstream, 'interval', version)
      commits = interval.values_at('baseline_commit', 'candidate_commit')
      unless [row['baseline'], version] == %w[2.5.0-RC 2.5.0] && interval['state'] == 'collected' && interval['gaps'] == [] &&
        commits == upstream.values_at('baseline_commit', 'candidate_commit') &&
        commits.all? { |commit| AssessmentReleaseIdentity::SHA.match?(commit.to_s) } &&
        row.dig('release', 'source_identity', 'expected_object_sha') == commits.last &&
        packet.fetch('adoption_authorized') == false && AssessmentPacket::SHA.match?(row['patch_sha256'].to_s)
        raise Failure, 'Kotlin rehearsal requires the retained exact source interval and patch'
      end
      { 'report' => file, 'retained_packet_sha256' => seal, 'interval_sha256' => upstream.fetch('interval_reference').fetch('sha256'),
        'commits' => commits, 'patch_sha256' => row.fetch('patch_sha256') }.then { |binding| [binding, interval] }
    end

    def source_impact(root, path)
      require_relative 'release_assessment'
      require_relative 'assessment_inventory'

      packet, candidate, directory, seal = historical_input(path)
      version = candidate.fetch('release').fetch('version')
      source = Source.new(root)
      unless AssessmentInventory.capture(source).dig('baseline', 'kotlin') == version
        raise Failure, 'The checkout must select the recorded Kotlin compiler and exporter tuple'
      end

      upstream = candidate.fetch('stages').fetch('upstream')
      interval = read_upstream(directory, upstream, 'interval', version)
      authorities = read_upstream(directory, upstream, 'authorities', version)
      unless interval['state'] == 'collected' && interval.values_at('baseline_commit', 'candidate_commit') ==
          upstream.values_at('baseline_commit', 'candidate_commit') &&
          candidate.dig('release', 'source_identity', 'expected_object_sha') == interval['candidate_commit']
        raise Failure, 'Historical source interval binding changed or is incomplete'
      end

      impact = AssessmentImpact.analyze(source.root, source, 'kotlin', interval)
      registry = InteropWorkarounds.observe(source.root, releases: {}, source_files: source.files)
      checklist = registry.fetch('entries').select { |_, entry| entry['disposition'] == 'active' }
      source.verify!
      { 'state' => impact['state'] == 'complete' ? 'historical_source_impact_replayed' : 'incomplete',
        'run_id' => packet.fetch('run_id'), 'packet_sha256' => seal, 'source_sha256' => Maintenance.digest(source.files),
        'git' => source.git_identity, 'baseline' => candidate.fetch('baseline'), 'candidate' => version,
        'upstream_commits' => interval.slice('baseline_commit', 'candidate_commit'), 'upstream_references' => upstream.slice('interval_reference', 'authorities_reference'),
        'authority_state' => authorities.fetch('state'), 'impact' => impact,
        'workaround_checklist' => checklist, 'registry_sha256' => registry.fetch('registry_sha256'),
        'provider_requests_this_replay' => 0, 'retirement_authorized' => false, 'adoption_authorized' => false }
    rescue SystemCallError, JSON::ParserError, KeyError, TypeError
      raise Failure, 'Historical source evidence is missing or malformed'
    end

    def read_upstream(directory, upstream, kind, version)
      ref = upstream.fetch(kind + '_reference')
      unless version.match?(/\A[A-Za-z0-9.-]+\z/) && ref.fetch('file') == "#{kind}-kotlin-#{version}.json"
        raise Failure, 'Invalid historical upstream evidence path'
      end

      path = bound_file(directory, ref.fetch('file'), 64 * 1024 * 1024)
      AssessmentPacket.reference!(path, ref.fetch('sha256'))
      JSON.parse(File.read(path))
    end

    def replay(path, classpath_root: nil, compiler_range_path: nil, advisory_attribution_path: nil)
      packet, candidate, directory, seal = historical_input(path)
      bound = packet.fetch('bounds')
      limit, used = bound.fetch('official_evidence_api_requests'), packet.fetch('provider_requests')
      unless limit == AssessmentPublicationQueue::ASSESSMENT_REQUESTS && used.is_a?(Integer) && used.between?(0, limit)
        raise Failure, 'Historical request accounting is invalid'
      end
      budget = { 'provider_requests_spent_in_original_run' => used, 'request_limit' => limit, 'provider_requests_this_replay' => 0 }

      provider = packet.fetch('provider_evidence').to_h { |receipt| [receipt.fetch('sha256'), receipt.fetch('bytes')] }
      raise Failure, 'Historical provider bodies exceed byte limit' if provider.values.sum > bound.fetch('official_response_bytes')
      provider.each do |sha, bytes|
        name = File.join(directory, 'evidence', sha + '.body')
        unless sha.match?(AssessmentPacket::SHA) && File.realpath(name) == name && File.size(name) == bytes
          raise Failure, 'Historical provider body identity changed'
        end
        AssessmentPacket.reference!(name, sha)
      end

      patch_name = candidate.fetch('patch_file')
      raise Failure, 'Invalid historical patch path' unless patch_name.match?(/\Acandidate-patch-kotlin-[A-Za-z0-9.-]+\.json\z/)
      patch = JSON.parse(File.read(bound_file(directory, patch_name, 8 * 1024 * 1024)))
      unless Maintenance.digest(patch) == candidate.fetch('patch_sha256') &&
             patch.all? { |edit| packet.dig('source', 'files', edit.fetch('path'), 'sha256') == edit['before_sha256'] &&
               Digest::SHA256.hexdigest(edit.fetch('content')) == edit['after_sha256'] }
        raise Failure, 'Historical candidate patch binding changed'
      end
      exporter = patch.find { |edit| edit['path'] == AssessmentKotlinTuple::EXPORTER }
      version = candidate.dig('release', 'version')
      dependencies = YAML.safe_load(exporter.fetch('content')).fetch('dependencies')
      companions = AssessmentKotlinTuple::COMPANIONS.map { |name| "org.jetbrains.kotlin:#{name}:#{version}" }
      raise Failure, 'Historical compiler companions differ' unless (companions - dependencies).empty?

      stages = candidate.fetch('stages')
      native_files = stages.fetch('evidence').fetch('files')
      native_bytes = 0
      native_files.each do |name, sha|
        raise Failure, 'Invalid historical native evidence path' unless NATIVE_PATH.match?(name)

        path = bound_file(directory, name, AssessmentBundle::MAX_BYTES)
        native_bytes += File.size(path)
        raise Failure, 'Historical native evidence exceeds byte limit' if native_bytes > AssessmentBundle::MAX_BYTES

        AssessmentPacket.reference!(path, sha)
      end
      info = stages.fetch('qualification')
      native = 'native/' + info.fetch('run_id')
      result_file = native + '/result.json'
      unless native_files.fetch(result_file) == info.fetch('result_sha256')
        raise Failure, 'Historical native result reference changed'
      end
      result = JSON.parse(File.read(File.join(directory, result_file)))
      unless result['state'] == 'checks_passed' && result['run_id'] == info.fetch('run_id') &&
             result['binding'] == info.fetch('binding') &&
             result.dig('binding', 'patch_sha256') == candidate.fetch('patch_sha256') &&
             result.dig('binding', 'source_sha256') == packet.fetch('source_sha256') &&
             result.fetch('steps').select { |step| step['status'] == 'passed' }.map { |step| step['phase'] }.uniq == PHASES
        raise Failure, 'Historical native pair did not match the candidate'
      end

      advisories = PHASES.to_h do |phase|
        name = "#{native}/assessment-advisories-#{phase}.json"
        unless native_files.fetch(name) == stages.dig('security', 'advisories', phase, 'receipt_sha256')
          raise Failure, 'Historical advisory reference changed'
        end
        [phase, JSON.parse(File.read(File.join(directory, name)))]
      end
      comparison = AssessmentSecurity.advisory_query_comparison(advisories)
      unless comparison['state'] == 'complete' && comparison == stages.dig('security', 'advisory_query_comparison')
        raise Failure, 'Historical advisory comparison differs'
      end

      replay = { 'state' => 'historical_pair_replayed', 'run_id' => packet.fetch('run_id'), 'packet_sha256' => seal,
        'baseline' => candidate.fetch('baseline'), 'candidate' => version, 'compiler_companions' => companions,
        'native_run_id' => info.fetch('run_id'), 'native_evidence_files_verified' => native_files.size,
        'phase_results' => PHASES.to_h { |phase| [phase, { 'native' => info.fetch(phase),
          'observed_tuple' => observed_tuple(directory, native, native_files, phase),
          'queries' => advisories.fetch(phase).fetch('queries').size,
          'selected_archives' => stages.dig('security', 'advisories', phase, 'selected_archive_ownership') }] },
        'freshness_renewed' => false, 'adoption_authorized' => false }.merge(budget)
      if compiler_range_path
        require_relative 'assessment_classpath_replay'
        bootstrap = {}
        if advisory_attribution_path
          require_relative 'assessment_advisory_replay'
          bootstrap = AssessmentAdvisoryReplay.bootstrap_references(classpath_root, packet, stages.fetch('security'), advisory_attribution_path)
        end
        replay['selected_classpaths'] = AssessmentClasspathReplay.replay(classpath_root, compiler_range_path, packet, candidate, directory,
          native, native_files, result, advisories, bootstrap: bootstrap) do |inputs|
          if advisory_attribution_path
            replay['advisory_replay'] = AssessmentAdvisoryReplay.replay(classpath_root, directory, packet, stages.fetch('security'), advisories, inputs)
          end
        end
        replay['retirement_authorized'] = false
        replay['pr_creation_authorized'] = false
        replay['replay_sha256'] = Maintenance.digest(replay)
      end
      replay
    rescue Failure, SystemCallError, JSON::ParserError, Psych::Exception, KeyError, TypeError, NoMethodError => error
      reason = error.is_a?(Failure) ? error.message : 'Historical assessment evidence is missing or malformed'
      raise Failure, reason unless compiler_range_path && budget

      key = advisory_attribution_path ? 'advisory_replay' : 'selected_classpaths'
      result = { 'state' => 'incomplete', 'run_id' => packet.fetch('run_id'), 'packet_sha256' => seal,
        key => { 'state' => 'incomplete', 'reason' => reason }, 'freshness_renewed' => false,
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }.merge(budget)
      result.merge('replay_sha256' => Maintenance.digest(result))
    end

    def bound_file(directory, name, limit)
      path = File.join(directory, name)
      unless File.file?(path) && File.realpath(path) == path && File.size(path) <= limit
        raise Failure, "Invalid historical evidence file: #{name}"
      end
      path
    end

    def observed_tuple(directory, native, files, phase)
      prefix = "#{native}/steps/#{phase}-toolchain-mobile/"
      provenance = prefix + 'assessment-provenance.json'
      graph_path = prefix + 'resolved-graphs.json'
      raise Failure, 'Historical selected graph is missing' unless files.key?(provenance) && files.key?(graph_path)

      owner = JSON.parse(File.read(File.join(directory, provenance))).fetch('owner_inputs')
      graph = JSON.parse(File.read(File.join(directory, graph_path)))
      metro = UpgradeGraph.toolchain_queries(graph).fetch('queries').filter_map do |query|
        query['version'] if query.dig('package', 'name') == 'dev.zacsweers.metro:runtime'
      end
      plugin = owner.fetch('selected_plugin_artifacts').keys.filter_map do |path|
        path[%r{/dev/zacsweers/metro/compiler/([^/]+)/compiler-\1\.jar\z}, 1]
      end.uniq
      android = owner.fetch('delegated_graphs').map { |packet| packet.fetch('data') }
      raise Failure, 'Historical Metro pair differs' unless metro.one? && metro == plugin

      { 'toolchain' => owner.fetch('toolchain_version'), 'kotlin' => owner.fetch('compiler_version'),
        'metro_runtime' => metro, 'metro_compiler' => plugin,
        'gradle' => android.map { |graph| graph.fetch('gradle') }.uniq,
        'agp' => android.flat_map { |graph| graph.dig('jetifier_conditions', 'projects').to_a.map { |row| row['agp_version'] } }.compact.uniq }
    end
  end
end
