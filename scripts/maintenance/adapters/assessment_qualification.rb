# frozen_string_literal: true

require_relative '../lib/executor'
require_relative '../lib/recovery'
require_relative '../lib/upgrade_graph'
require_relative '../lib/advisory_review'
require_relative '../lib/assessment_security'
require_relative '../lib/assessment_android_sdk_platform'
require_relative '../lib/assessment_publication_queue'
require_relative '../lib/assessment_provider_trace'
require_relative '../lib/assessment_kotlin_tuple'
require_relative '../lib/assessment_toolchain_distribution'
require_relative '../lib/assessment_bootstrap_ownership'

module Maintenance
  module AssessmentPatch
    module_function

    def prepare(source, name, baseline, release, interval, http: nil)
      version = AssessmentCatalog.version(release.fetch('version'))
      edits = []
      case name
      when 'toolchain'
        raise Failure, 'official_wrapper_provider_required' unless http
        raise Failure, 'current_wrapper_version_mismatch' unless File.read(File.join(source.root, 'kotlin'))[/^kotlin_cli_version=(\S+)/, 1] == baseline
        AssessmentToolchainDistribution.wrapper_pair(http, version).each do |path, wrapper|
          edits << edit(source, path, wrapper.fetch('content'))
        end
        # Keep the exporter/CI reviewed-version guards unchanged. A new owner
        # tuple must demonstrate compatibility; this patch cannot grant it.
      when 'kotlin'
        edits = AssessmentKotlinTuple.prepare(source, baseline, version)
      when 'metro'
        source.files.keys.grep(%r{(?:^|/)module\.yaml\z}).each do |path|
          before = File.read(File.join(source.root, path))
          after = before.gsub(/(dev\.zacsweers\.metro:[A-Za-z0-9_.-]+:)#{Regexp.escape(baseline)}(?=\s|$)/, '\\1' + version)
          edits << edit(source, path, after) unless before == after
        end
      when 'tca', 'clocks', 'concurrency_extras'
        identity = ReleaseWatch::SWIFT_PACKAGES.fetch(name)
        sha = interval.fetch('candidate_commit')
        raise Failure, 'candidate_commit_unavailable' unless sha&.match?(/\A[0-9a-f]{40}\z/)
        source.files.keys.grep(%r{(?:^|/)Package\.resolved\z}).each do |path|
          data = JSON.parse(File.read(File.join(source.root, path)))
          pins = data.fetch('pins').select { |pin| pin['identity'] == identity }
          next if pins.empty?
          raise Failure, 'swift_pin_mismatch' unless pins.size == 1 && pins.first.dig('state', 'version') == baseline && pins.first['location'].to_s.sub(/\.git$/, '') == 'https://github.com/pointfreeco/' + identity
          pins.first['state'] = { 'revision' => sha, 'version' => version }
          edits << edit(source, path, JSON.pretty_generate(data) + "\n")
        end
      else
        # A Toolchain/compiler tuple needs an owner-specific preparation adapter.
        # Never loosen exporter/version guards or forge a wrapper checksum here.
        raise Failure, 'unsupported_assessment_component'
      end
      raise Failure, 'no_matching_candidate_declarations' if edits.empty?
      edits
    end

    def edit(source, path, content)
      { 'path' => path, 'before_sha256' => source.files.fetch(path).fetch('sha256'),
        'content' => content, 'after_sha256' => Digest::SHA256.hexdigest(content) }
    end
  end

  class AssessmentQualification
    attr_reader :plan, :code_files

    def initialize(root, source:, edits:, provider_targets: nil)
      self.class.disk_preflight!(root)
      java = ENV['JAVA_HOME']; sdk = ENV['ANDROID_HOME'] || ENV['ANDROID_SDK_ROOT']
      raise Failure, 'qualification_requires_explicit_java_and_android_sdk' unless java && sdk && File.executable?(File.join(java, 'bin/java')) && File.directory?(File.join(sdk, 'platforms'))
      developer, status = Open3.capture2('/usr/bin/xcode-select', '-p')
      raise Failure, 'qualification_requires_xcode' unless status.success?
      host = { 'schema' => 1, 'ruby' => File.realpath(RbConfig.ruby), 'profile' => 'mobile', 'target_policy' => 'apple-silicon',
        'java_home' => File.realpath(java), 'android_sdk' => File.realpath(sdk), 'developer_dir' => File.realpath(developer.strip), 'macro_validation' => 'NO', 'maven_central_url' => self.class.maven_endpoint(ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL']) }
      if (archive = ENV['MOBI_GRADLE_DISTRIBUTION_ARCHIVE'])
        raise Failure, 'qualification_requires_regular_gradle_archive_seed' unless File.file?(archive) && !File.symlink?(archive)

        host['delegated_gradle_archive_seed'] = File.realpath(archive)
      end
      quality = host['ruby'].match(%r{\A(.+/\.quality)/[^/]+/[0-9a-f]{64}/ruby/bin/ruby\z})
      host['quality_store'] = quality[1] if quality
      if provider_targets
        raise Failure, 'provider_trace_target_invalid' unless provider_targets.is_a?(Array)
        host['provider_targets'] = provider_targets.empty? ? [] : AssessmentProviderTrace.targets!(provider_targets)
      end
      parent = File.join(root, '.maintenance', 'assessment-inputs')
      raise Failure, 'Symlinked assessment inputs' if File.symlink?(File.dirname(parent)) || File.symlink?(parent)
      FileUtils.mkdir_p(parent)
      host_path = File.join(parent, Maintenance.digest(host) + '.json')
      RunStore.atomic(host_path, host)
      @code_files = [__FILE__, host_path] + %w[assessment_check.rb assessment_provenance.py assessment_library_member.py kotlin_check.rb lib/kotlin_evidence.rb lib/build_inputs.rb lib/assessment_ownership.rb lib/assessment_compiler_plugins.rb lib/assessment_classpaths.rb lib/assessment_jvm_system_image.rb lib/assessment_android_sdk_platform.rb lib/assessment_android_outputs.rb lib/assessment_android_transform.rb lib/assessment_compiler_libraries.rb lib/assessment_publication_queue.rb lib/assessment_publication_checksum_cache.rb adapters/delegated_resolution.gradle adapters/kotlin_resources.rb].map { |path| File.join(root, 'scripts/maintenance', path) }
      @code_files += %w[assessment_services.py lib/assessment_services.rb].map { |path| File.join(root, 'scripts/maintenance', path) }
      @code_files += %w[assessment_provider_trace.java lib/assessment_provider_trace.rb].map { |path| File.join(root, 'scripts/maintenance', path) }
      @code_files << File.join(root, 'scripts/maintenance/lib/assessment_kotlin_tuple.rb')
      @code_files += %w[lib/assessment_embedded_antlr.rb MobiAntlrRelocationProof.java].map { |file| File.join(root, 'scripts/maintenance', file) }
      @code_files += %w[assessment_non_jar_ownership assessment_bootstrap_ownership].map { |file| File.join(root, 'scripts/maintenance/lib', file + '.rb') }
      @code_files += %w[assessment_embedded_classes.py MobiEmbeddedRelocationProof.java lib/assessment_embedded_classes.rb lib/assessment_embedded_packaging.rb lib/assessment_selected_archive_ranges.rb lib/release_assessment.rb].map { |file| File.join(root, 'scripts/maintenance', file) }
      @code_files += %w[run_xcode_tests_with_logs.sh run_xcodebuild_with_logs.sh].map { |path| File.join(root, 'scripts/ci', path) }
      @code_files += %w[swift_export_archive_evidence.rb native_stdlib_evidence.rb skparagraph_evidence.rb inspect_skparagraph.py].map { |path| File.join(root, 'scripts/ios', path) }
      @code_files += %w[MobiResourceJarAgent.java MobiResourceJarRead.java MobiOutputDirectoryRead.java MobiLocalKlibRead.java MobiNativeStdlibTrace.java MobiSimulatorStdlibRead.java MobiJvmSystemImageRead.java MobiCompilerJarRead.java MobiNativeCompilerJarRead.java lib/assessment_native_compiler_jar.rb lib/assessment_jvm_compiler_jar.rb MobiSwiftExporterJarRead.java MobiMappedJdkRead.java lib/assessment_swift_exporter_runtime_jdk.rb lib/assessment_mapped_jdk.rb lib/assessment_native_runtime_jdk.rb lib/assessment_android_resource_jar.rb lib/assessment_local_klibs.rb lib/assessment_simulator_stdlib.rb lib/assessment_simulator_test_output.rb lib/assessment_ios_app_link_driver.rb lib/assessment_ios_app_linker.rb lib/assessment_ios_sdk_stub.rb lib/assessment_ios_sdk_inventory.rb].map { |path| File.join(root, 'scripts/maintenance', path) }
      @code_files += %w[javac jar].map { |name| File.join(java, 'bin', name) }.select { |path| File.executable?(path) }
      @code_files += %w[java jfr].map { |name| File.join(java, 'bin', name) }.select { |path| File.executable?(path) }
      @code_files << '/usr/bin/python3' if File.executable?('/usr/bin/python3')
      @code_files << '/usr/sbin/lsof' if File.executable?('/usr/sbin/lsof')
      @plan = { 'schema' => 1, 'id' => 'release-assessment-mobile', 'scope' => 'local_development_candidate_assessment',
        'resource_types' => %w[filesystem process-group kotlin-native], 'phase_workspace_retention' => 'evidence_only',
        'missing_capabilities' => %w[complete_selected_build_owner_attribution signed_delivery device_exact_os_floor restoration_process_death shared_home_ui_runner],
        'edits' => edits, 'checks' => [{ 'id' => 'toolchain-mobile', 'required' => true, 'timeout_seconds' => 1500,
          'argv' => [File.realpath(RbConfig.ruby), File.join(root, 'scripts/maintenance/assessment_check.rb'), '{source}', '{output}', '{cache}', host_path, 'mobile'] }] }
    end

    MIN_FREE_KIB = 14 * 1024 * 1024

    def self.maven_endpoint(value)
      return nil unless value
      raise Failure, 'qualification_requires_supported_public_maven_endpoint' unless value.match?(%r{\Ahttps://(?:repo\.maven\.apache\.org|maven-central\.storage-download\.googleapis\.com)/maven2/?\z})
      value.delete_suffix('/')
    end

    def self.disk_preflight!(root, probe: nil)
      output, status = probe ? probe.call(root) : Open3.capture2('/bin/df', '-Pk', root)
      raise Failure, 'disk_preflight_unavailable' unless status.success?
      row = output.lines.last.to_s.split
      available = Integer(row[3], 10) rescue nil
      raise Failure, 'disk_preflight_unavailable' unless available && available >= 0
      raise Failure, 'qualification_requires_14_gib_free' if available < MIN_FREE_KIB
      available
    end

    def self.run(root, source, edits, store, deadline:, http:, provider_targets: nil)
      adapter = new(root, source: source, edits: edits, provider_targets: provider_targets)
      policy = JSON.parse(File.read(File.join(root, 'maintenance-execution-policy.json')))
      remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      raise Failure, 'assessment_deadline' unless remaining > 0
      policy['outer_timeout_seconds'] = [policy['outer_timeout_seconds'], remaining].min
      executor = Executor.new(source: source, adapter: adapter, store: store, policy: policy)
      result = executor.run
      phases = result.fetch('steps', [])
      summary = { 'state' => result['state'] == 'checks_passed' ? 'complete' : 'incomplete', 'run_id' => result['run_id'],
        'executor_state' => result['state'], 'result_sha256' => Maintenance.file_sha(store.path(result.fetch('run_id'), '.result.json')), 'reason' => result['reason'], 'binding' => result['binding'],
        'baseline' => phase_outcome(result, 'baseline'), 'candidate' => phase_outcome(result, 'candidate'),
        'gaps' => result['missing_capabilities'] }
      summary['evidence_refs'] = phases.map do |step|
        control = File.join(store.path(result.fetch('run_id')), 'steps', step.fetch('phase') + '-toolchain-mobile')
        evidence_path = File.join(control, 'evidence.json')
        { 'file' => evidence_path.delete_prefix(root + '/'), 'sha256' => Maintenance.file_sha(evidence_path) }
      end
      begin
        security = security(root, source, store, result, http: http)
      rescue StandardError => error
        security = { 'state' => 'incomplete', 'gaps' => [error.is_a?(Failure) ? error.message : error.class.name] }
      ensure
        recovery = Recovery.new(store)
        recovered = recovery.recover(result.fetch('run_id'), action: 'stop')
        cleaned = recovered['state'] == 'quiescent' ? recovery.cleanup(result['run_id'], apply: true, discard: true) : recovered
      end
      [summary, security, { 'state' => cleaned['state'] == 'cleaned' ? 'complete' : 'incomplete', 'result' => cleaned['state'] }]
    rescue Failure => error
      if executor && executor.journal
        recovery = Recovery.new(store)
        recovered = recovery.recover(executor.journal.fetch('id'), action: 'stop')
        cleaned = recovered['state'] == 'quiescent' ? recovery.cleanup(executor.journal['id'], apply: true, discard: true) : recovered
      end
      [{ 'state' => 'incomplete', 'reason' => error.message }, { 'state' => 'incomplete', 'gaps' => ['qualification_graph_unavailable'] },
        { 'state' => !executor || !executor.journal || cleaned['state'] == 'cleaned' ? 'complete' : 'incomplete',
          'reason' => executor && executor.journal ? cleaned['state'] : 'no_qualification_resources_allocated' }]
    end

    def self.phase_outcome(result, phase)
      return 'passed' if result.fetch('steps', []).any? { |step| step['phase'] == phase && step['status'] == 'passed' }
      return 'failed' if result['reason'] == (phase == 'baseline' ? 'baseline_failed' : 'candidate_regression')
      return 'inconclusive' if result.fetch('attempts', []).any? { |step| step['id'].start_with?(phase + '-') }
      'not_attempted'
    end

    def self.phase_provenance(inputs, libraries, receipt: {})
      sdk = AssessmentAndroidSDKPlatform
      sdk_gaps = [sdk::PUBLISHER_GAP, sdk::TIMING_GAP]
      # Use the final publisher/reader binding for this phase. The pre-provider
      # input gaps cannot describe the result of that later check.
      library_gaps = libraries['gaps']
      unresolved = if libraries.dig('coverage', 'android_sdk_platform_publisher_matches') == 1 && library_gaps.is_a?(Array)
                     library_gaps & sdk_gaps
                   else
                     [sdk::PUBLISHER_GAP]
                   end
      gaps = (inputs.fetch('gaps') - sdk_gaps) | unresolved
      gaps -= %w[implicit_compiler_inputs_not_enumerated complete_selected_classpaths_unproven] if receipt.dig('compiler_classpath_closure', 'state') == 'complete'
      gaps -= [AssessmentEmbeddedClasses::GAP] if receipt.dig('embedded_class_attribution', 'state') == 'complete'
      if receipt.dig('selected_archive_ownership', 'state') == 'complete' &&
          receipt.dig('compiler_classpath_closure', 'state') == 'complete' && inputs.dig('observed_owner_inputs', 'complete_target_graph') == true
        gaps -= %w[selected_maven_owner_unassigned selected_build_owner_classpaths_unproven unassigned_archive_metadata]
        gaps -= %w[embedded_claim_conflict] if receipt.dig('embedded_class_attribution', 'state') == 'complete'
      end
      inputs.slice('provenance_sha256', 'downloaded_archive_count', 'swift_locked_package_count', 'observed_owner_inputs')
        .merge('gaps' => gaps.sort)
    end

    def self.security(root, source, store, result, http:)
      return { 'state' => 'incomplete', 'gaps' => ['passing_resolution_pair_unavailable'] } unless result['state'] == 'checks_passed'
      id = result.fetch('run_id')
      phase_evidence = {}
      phase_traces = {}
      phase_downloads = {}
      sdk_captures = {}
      java_homes = {}
      antlr_captures = {}
      embedded_captures = {}
      relocation_context = {}
      bootstrap_refs = {}
      phase_inputs = %w[baseline candidate].to_h do |phase|
        control = File.join(store.path(id), 'steps', phase + '-toolchain-mobile')
        check = JSON.parse(File.read(File.join(control, 'check.json')))
        evidence_path = File.join(control, 'evidence.json')
        raise Failure, 'qualification_evidence_drift' unless check['evidence_sha256'] == Maintenance.file_sha(evidence_path)
        evidence = JSON.parse(File.read(evidence_path))
        read = lambda do |name, max_bytes: nil|
          ref = evidence.fetch(name)
          raise Failure, 'unsafe_security_evidence_reference' unless ref.fetch('file').match?(/\A[a-z][a-z0-9-]*\.json\z/)
          path = File.join(control, ref['file'])
          raise Failure, 'security_evidence_size_limit' if max_bytes && File.size(path) > max_bytes
          raise Failure, 'security_evidence_drift' unless File.file?(path) && !File.symlink?(path) && Maintenance.file_sha(path) == ref.fetch('sha256')
          JSON.parse(File.read(path))
        end
        graphs = read.call('resolved-graphs')
        provenance = read.call('assessment-provenance')
        phase_evidence[phase] = { 'file' => File.join(control, evidence.fetch('assessment-provenance').fetch('file')).delete_prefix(root + '/'),
          'sha256' => evidence.fetch('assessment-provenance').fetch('sha256') }
        owners = provenance.fetch('owner_inputs', {})
        sdk_captures[phase] = AssessmentAndroidSDKPlatform.native_capture(control, evidence, owners['compiler_classpaths'])
        if evidence['provider-method-capture']
          capture = read.call('provider-method-capture')
          # The runtime path is bound in the native resource receipt. Its
          # identity is checked again by the post-shutdown decoder.
          resources = JSON.parse(File.read(File.join(control, 'native-resources.json')))
          observed = %w[observed-jvms observed-native-children].flat_map do |name|
            path = File.join(control, name + '.json')
            File.file?(path) && !File.symlink?(path) ? JSON.parse(File.read(path)) : []
          end
          trace = AssessmentProviderTrace.decode(control, resources.fetch('java_home'), capture, observed, nonce: resources.fetch('nonce'), workspace: resources.fetch('workspace'))
          RunStore.atomic(File.join(control, 'provider-method-observations.json'), trace)
          owners = owners.merge('provider_method_observations' => trace)
        end
        authority = AssessmentCompilerPlugins.authority(http, owners['toolchain_version']) if owners['effective_settings']
        traces = nil
        if evidence.key?('compiler-traces')
          traces = read.call('compiler-traces')
          ref = evidence.fetch('compiler-traces')
          phase_traces[phase] = { 'file' => File.join(control, ref.fetch('file')).delete_prefix(root + '/'), 'sha256' => ref.fetch('sha256') }
        end
        downloads = evidence.key?('downloaded-artifacts') ? read.call('downloaded-artifacts', max_bytes: AssessmentClasspaths::MAX_TEXT) : nil
        if downloads
          ref = evidence.fetch('downloaded-artifacts')
          phase_downloads[phase] = { 'file' => File.join(control, ref.fetch('file')).delete_prefix(root + '/'), 'sha256' => ref.fetch('sha256') }
        end
        version = owners['toolchain_version']
        bootstrap = bootstrap_refs[version] ||= AssessmentBootstrapOwnership.references(source, version)
        inputs = AssessmentSecurity.queries(graphs, provenance, plugin_authority: authority, compiler_traces: traces,
          downloaded_artifacts: downloads, bootstrap: bootstrap)
        if evidence['embedded-classes']
          embedded_captures[phase] = read.call('embedded-classes', max_bytes: AssessmentEmbeddedClasses::MAX_CAPTURE_BYTES + 1024 * 1024)
          resources ||= JSON.parse(File.read(File.join(control, 'native-resources.json')))
          relocation_context[phase] = { 'java_home' => resources.fetch('java_home'),
            'directory' => File.join(control, AssessmentEmbeddedClasses::DIRECTORY) }
        end
        if inputs['embedded_antlr_selection']
          resources ||= JSON.parse(File.read(File.join(control, 'native-resources.json')))
          java_homes[phase] = resources.fetch('java_home')
          if evidence['embedded-antlr-inputs']
            antlr_captures[phase] = { 'manifest' => read.call('embedded-antlr-inputs'),
              'directory' => File.join(control, AssessmentEmbeddedAntlr::CAPTURE_DIRECTORY) }
          end
        end
        inputs['provider_method_observations'] = owners['provider_method_observations'] if owners['provider_method_observations']
        trace = inputs['provider_method_observations']
        inputs['gaps'] = (inputs.fetch('gaps') + trace.fetch('gaps')).uniq if trace && trace['state'] == 'incomplete'
        [phase, inputs.merge('graph_sha256' => Maintenance.digest(graphs), 'provenance_sha256' => Maintenance.digest(provenance))]
      end
      policy = JSON.parse(File.read(File.join(root, 'maintenance-policy.json')))
      publication_max_age_seconds = policy.fetch('release_evidence_max_age_hours') * 3600
      context = AssessmentPublicationQueue.source_binding(root).merge(
        'assessment_deadline' => (Time.now.utc + [http.remaining_seconds, 2700].min).iso8601(6),
        'qualification_result' => { 'file' => store.path(id, '.result.json').delete_prefix(root + '/'), 'sha256' => Maintenance.file_sha(store.path(id, '.result.json')) },
        'phase_provenance' => phase_evidence, 'phase_inputs_sha256' => Maintenance.digest(phase_inputs))
      context['phase_compiler_traces'] = phase_traces unless phase_traces.empty?
      context['phase_downloaded_artifacts'] = phase_downloads unless phase_downloads.empty?
      publication_cache = AssessmentPublicationChecksumCache.new(root, policy_sha256: context.fetch('policy_sha256'))
      queue = AssessmentPublicationQueue.new(path: File.join(http.output, 'publication-queue.json'), binding: context,
        max_age_seconds: publication_max_age_seconds, checksum_cache: publication_cache)
      sdk_platform = nil
      archive_cache = AssessmentArchiveJarCache.new(root, policy_sha256: context.fetch('policy_sha256'),
        max_age_seconds: publication_max_age_seconds)
      archive_ranges = AssessmentSelectedArchiveRanges.new(root, policy_sha256: context.fetch('policy_sha256'),
        max_age_seconds: publication_max_age_seconds)
      java_home = java_homes['baseline'] if java_homes['baseline'] == java_homes['candidate']
      antlr_selections = phase_inputs.transform_values { |inputs| inputs['embedded_antlr_selection'] }
      embedded_antlr = AssessmentEmbeddedAntlr.replay(File.join(root, '.maintenance', 'embedded-antlr'),
        antlr_selections, java_home: java_home, max_age_seconds: publication_max_age_seconds)
      receipts = AssessmentSecurity.collect_pair(http, phase_inputs, publication_queue: queue, archive_cache: archive_cache,
        publication_max_age_seconds: publication_max_age_seconds, embedded_antlr: embedded_antlr, embedded_captures: embedded_captures,
        relocation_context: relocation_context, embedded_publications: publication_cache.sources, archive_ranges: archive_ranges) do
        sdk_platform = AssessmentAndroidSDKPlatform.collect_pair(http, sdk_captures).merge('qualification_run_id' => id)
        if embedded_antlr.values.any? { |proof| proof['state'] != AssessmentEmbeddedAntlr::MATCH } && AssessmentEmbeddedAntlr.collected?(antlr_captures)
          embedded_antlr.replace(AssessmentEmbeddedAntlr.acquire(http, antlr_captures, antlr_selections,
            java_home: java_home, max_age_seconds: publication_max_age_seconds))
        end
        sdk_platform
      end
      summaries = %w[baseline candidate].to_h do |phase|
        receipt = receipts.fetch(phase)
        trace = phase_inputs.fetch(phase)['provider_method_observations']
        if trace
          trace['selected_artifact_name_leads'] = AssessmentProviderTrace.artifact_leads(trace, receipt.fetch('compiler_plugin_ownership').fetch('service_artifacts', {}))
          receipt['provider_method_observations'] = trace
        end
        path = File.join(store.path(id), 'assessment-advisories-' + phase + '.json')
        RunStore.atomic(path, receipt)
        plugin = receipt.fetch('compiler_plugin_ownership')
        libraries = receipt.fetch('compiler_library_ownership')
        library_summary = libraries.slice('state', 'coverage', 'gaps', 'selected_classpath_proven', 'publication_queue')
        (AssessmentAndroidAppOwnership::PROOFS.keys + [AssessmentSwiftExporterClasspath::PROOF, AssessmentSwiftExporterRuntime::PROOF]).each do |key|
          proof = libraries[key]
          next unless proof

          library_summary[key] = proof.slice('state', 'matched_bindings', 'selected_bindings', 'matched_by_graph', 'matched_by_member',
            'matched_without_local_aar', 'matched_by_authority', 'task_resolved_bindings', 'unmatched_reasons', 'compiler', 'resolver',
            'launch_count', 'fingerprinted_maven_inputs', 'runtime_publisher_matches', 'runtime_publications', 'local_jar', 'gaps', 'reason')
            .merge('sha256' => Maintenance.digest(proof))
        end
        [phase, receipt.slice('state', 'advisory_state', 'queries_sha256', 'findings', 'reasons').merge('query_count' => receipt['queries'].size, 'receipt_sha256' => Maintenance.file_sha(path),
          'compiler_plugin_ownership' => plugin.slice('state', 'selected_plugins', 'verified_plugins', 'gaps', 'selected_classpath_proven').merge('sha256' => Maintenance.digest(plugin)),
          'compiler_service_artifacts' => plugin['service_artifacts'] || AssessmentServices.limits!.merge('state' => 'incomplete', 'artifacts' => [], 'gaps' => ['selected_service_artifacts_unavailable']),
          'reused_archive_publications' => receipt.dig('byte_references', 'reused_compiler_publications'),
          'retained_archive_publications' => receipt.dig('byte_references', 'retained_archive_publications'),
          'paired_selected_archive_count' => receipt.dig('byte_references', 'paired_selected_archive_count'),
          'verified_paired_selected_archives' => receipt.dig('byte_references', 'verified_paired_selected_archives'),
          'non_jar_ownership' => receipt['non_jar_ownership'],
          'embedded_class_attribution' => receipt['embedded_class_attribution']&.slice('state', 'selected', 'verified', 'gaps'),
          'compiler_classpath_closure' => receipt['compiler_classpath_closure'],
          'selected_archive_ownership' => receipt['selected_archive_ownership'],
          'bootstrap_ownership' => phase_inputs.fetch(phase)['bootstrap_ownership'],
          'live_archive_fallback_matches' => receipt.dig('byte_references', 'references').count do |row|
            row.values_at('source', 'state') == %w[archive_jar_fallback published_artifact_bytes_match]
          end,
          'embedded_antlr_provenance' => receipt['embedded_antlr_provenance']&.slice('state', 'reason', 'container_identity',
            'verified_classes', 'publisher_receipt_sha256', 'comparison_sha256'),
          'provider_method_observations' => AssessmentProviderTrace.summary(receipt['provider_method_observations']),
          'compiler_library_ownership' => library_summary.merge('sha256' => Maintenance.digest(libraries)))]
      end
      provenance = phase_inputs.to_h do |phase, inputs|
        [phase, phase_provenance(inputs, summaries.fetch(phase).fetch('compiler_library_ownership'), receipt: receipts.fetch(phase))]
      end
      gaps = provenance.values.flat_map { |inputs| inputs['gaps'] }
      gaps += summaries.values.flat_map { |summary| summary['reasons'] }
      provider_reason = sdk_platform['reason']
      gaps << provider_reason if provider_reason&.start_with?('provider_')
      candidate_findings = summaries.fetch('candidate').fetch('findings')
      blocked = candidate_findings.select { |finding| policy.fetch('blocking_severities').include?(finding['severity']) || finding['severity'] == 'unknown' }
      { 'state' => gaps.empty? ? 'complete' : 'incomplete',
        'module_graphs' => phase_inputs.transform_values { |inputs| inputs['graph_sha256'] },
        'provenance' => provenance, 'android_sdk_platform' => sdk_platform,
        'advisories' => summaries, 'gaps' => gaps.uniq.sort, 'blocking_findings' => blocked,
        'finding_delta' => AssessmentSecurity.finding_delta(summaries),
        'advisory_query_comparison' => AssessmentSecurity.advisory_query_comparison(receipts),
        'scope' => 'named_module_graphs_embedded_archive_claims_and_locked_swift_commits',
        'retained_risk_approval_reused' => false, 'exploitation_or_reachability' => 'not_established' }
    end

  end
end
