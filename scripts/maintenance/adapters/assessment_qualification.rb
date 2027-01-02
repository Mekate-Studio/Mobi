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
require_relative '../lib/assessment_native_checkpoint'
require_relative '../lib/assessment_swift_provider'
require_relative '../lib/assessment_gradle_accessor_scope'
require_relative '../lib/release_assessment'
require_relative 'kotlin_resources'

module Maintenance
  module AssessmentPatch
    module_function

    def prepare(source, name, baseline, release, interval, http: nil, swift_lock: nil)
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
        require_relative '../lib/dependency_patch'
        edits = DependencyPatch.assessed_swift(source, identity, baseline, version, sha, swift_lock)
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
    PHASE_TIMEOUT_SECONDS = 1500

    def initialize(root, source:, edits:, provider_targets: nil, checkpoint_baseline: false, controlled_swift_seed: nil, maven_cache_seed: nil)
      self.class.disk_preflight!(root)
      java = ENV['JAVA_HOME']; sdk = ENV['ANDROID_HOME'] || ENV['ANDROID_SDK_ROOT']
      raise Failure, 'qualification_requires_explicit_java_and_android_sdk' unless java && sdk && File.executable?(File.join(java, 'bin/java')) && File.directory?(File.join(sdk, 'platforms'))
      developer, status = Open3.capture2('/usr/bin/xcode-select', '-p')
      raise Failure, 'qualification_requires_xcode' unless status.success?
      build_maven = controlled_swift_seed&.fetch('build_maven_endpoint', nil) || ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL']
      host = { 'schema' => 1, 'ruby' => File.realpath(RbConfig.ruby), 'profile' => 'mobile', 'target_policy' => 'apple-silicon',
        'java_home' => File.realpath(java), 'android_sdk' => File.realpath(sdk), 'developer_dir' => File.realpath(developer.strip), 'macro_validation' => 'NO', 'maven_central_url' => self.class.maven_endpoint(build_maven) }
      host.merge!(self.class.xcode_identity(host.fetch('developer_dir'))) if checkpoint_baseline
      host['controlled_swift_seed'] = controlled_swift_seed if controlled_swift_seed
      host['maven_cache_seed'] = maven_cache_seed if maven_cache_seed
      before = File.read(File.join(root, 'kotlin'))
      after = edits.find { |edit| edit['path'] == 'kotlin' }&.fetch('content') || before
      gradle_accessor_capture = [before, after].all? do |wrapper|
        wrapper.match?(DelegatedKotlin::TOOLCHAIN) && wrapper.match?(DelegatedKotlin::TOOLCHAIN_SHA)
      end
      host['gradle_accessor_capture'] = true if gradle_accessor_capture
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
      if gradle_accessor_capture
        @code_files += %w[adapters/delegated_gradle_controls.gradle lib/assessment_gradle_accessor_scope.rb].map do |file|
          File.join(root, 'scripts/maintenance', file)
        end
      end
      @code_files += %w[assessment_services.py lib/assessment_services.rb].map { |path| File.join(root, 'scripts/maintenance', path) }
      @code_files += %w[assessment_provider_trace.java lib/assessment_provider_trace.rb].map { |path| File.join(root, 'scripts/maintenance', path) }
      @code_files << File.join(root, 'scripts/maintenance/lib/assessment_kotlin_tuple.rb')
      @code_files += %w[lib/assessment_embedded_antlr.rb MobiAntlrRelocationProof.java].map { |file| File.join(root, 'scripts/maintenance', file) }
      @code_files += %w[assessment_non_jar_ownership assessment_bootstrap_ownership].map { |file| File.join(root, 'scripts/maintenance/lib', file + '.rb') }
      @code_files += %w[assessment_embedded_classes.py MobiEmbeddedRelocationProof.java MobiPublisherSignature.java lib/assessment_embedded_publisher.rb lib/assessment_embedded_classes.rb lib/assessment_embedded_packaging.rb lib/assessment_selected_archive_ranges.rb lib/release_assessment.rb].map { |file| File.join(root, 'scripts/maintenance', file) }
      @code_files << File.join(root, 'scripts/maintenance/lib/assessment_exclusion_checks.rb')
      @code_files += %w[run_xcode_tests_with_logs.sh run_xcodebuild_with_logs.sh].map { |path| File.join(root, 'scripts/ci', path) }
      @code_files += %w[assessment_swift_provider assessment_swift_resolver].map { |file| File.join(root, 'scripts/maintenance/lib', file + '.rb') }
      if maven_cache_seed
        @code_files += %w[lib/assessment_maven_cache_seed.rb lib/assessment_android_maven_reuse.rb seed_toolchain_maven_cache.py].map do |file|
          File.join(root, 'scripts/maintenance', file)
        end
      end
      if controlled_swift_seed
        path = controlled_swift_seed.fetch('path')
        AssessmentPacket.reference!(path, controlled_swift_seed.fetch('sha256'))
        archive = JSON.parse(File.read(path)).fetch('archive')
        AssessmentPacket.reference!(archive.fetch('path'), archive.fetch('sha256'))
        @code_files += [path, archive.fetch('path')]
      end
      @code_files += %w[swift_export_archive_evidence.rb native_stdlib_evidence.rb skparagraph_evidence.rb inspect_skparagraph.py].map { |path| File.join(root, 'scripts/ios', path) }
      @code_files += %w[MobiResourceJarAgent.java MobiResourceJarRead.java MobiOutputDirectoryRead.java MobiLocalKlibRead.java MobiNativeStdlibTrace.java MobiSimulatorStdlibRead.java MobiJvmSystemImageRead.java MobiCompilerJarRead.java MobiNativeCompilerJarRead.java lib/assessment_native_compiler_jar.rb lib/assessment_jvm_compiler_jar.rb MobiSwiftExporterJarRead.java MobiMappedJdkRead.java lib/assessment_swift_exporter_runtime_jdk.rb lib/assessment_mapped_jdk.rb lib/assessment_native_runtime_jdk.rb lib/assessment_android_resource_jar.rb lib/assessment_local_klibs.rb lib/assessment_simulator_stdlib.rb lib/assessment_simulator_test_output.rb lib/assessment_ios_app_link_driver.rb lib/assessment_ios_app_linker.rb lib/assessment_ios_sdk_stub.rb lib/assessment_ios_sdk_inventory.rb].map { |path| File.join(root, 'scripts/maintenance', path) }
      @code_files += %w[javac jar].map { |name| File.join(java, 'bin', name) }.select { |path| File.executable?(path) }
      @code_files += %w[java jfr].map { |name| File.join(java, 'bin', name) }.select { |path| File.executable?(path) }
      @code_files << '/usr/bin/python3' if File.executable?('/usr/bin/python3')
      @code_files << '/usr/sbin/lsof' if File.executable?('/usr/sbin/lsof')
      @plan = { 'schema' => 1, 'id' => 'release-assessment-mobile', 'scope' => 'local_development_candidate_assessment',
        'resource_types' => %w[filesystem process-group kotlin-native], 'phase_workspace_retention' => 'evidence_only',
        'missing_capabilities' => %w[complete_selected_build_owner_attribution signed_delivery device_exact_os_floor restoration_process_death shared_home_ui_runner],
        'edits' => edits, 'checks' => [{ 'id' => 'toolchain-mobile', 'required' => true, 'timeout_seconds' => PHASE_TIMEOUT_SECONDS,
          'argv' => [File.realpath(RbConfig.ruby), File.join(root, 'scripts/maintenance/assessment_check.rb'), '{source}', '{output}', '{cache}', host_path, 'mobile'] }] }
      @plan['baseline_checkpoint'] = true if checkpoint_baseline
    end

    MIN_FREE_KIB = 14 * 1024 * 1024

    def self.xcode_identity(developer)
      Dir.mktmpdir('mobi-assessment-xcode-') do |dir|
        env = { 'DEVELOPER_DIR' => developer, 'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C' }
        log = File.join(dir, 'xcode.log')
        status = Maintenance.run(%w[/usr/bin/xcodebuild -version], cwd: dir, env: env, log: log, timeout: 20)
        raise Failure, 'assessment_xcode_version_unavailable' unless status.success?
        version = File.read(log).strip
        status = Maintenance.run(%w[/usr/bin/xcrun simctl list runtimes --json], cwd: dir, env: env, log: log, timeout: 20)
        raise Failure, 'assessment_simulator_runtime_unavailable' unless status.success?
        runtime = KotlinResources.available_ios_runtime(JSON.parse(File.read(log)).fetch('runtimes'))
        raise Failure, 'assessment_simulator_runtime_unavailable' unless runtime

        { 'assessment_xcode_version' => version, 'assessment_ios_runtime' => KotlinResources.runtime_identity(runtime) }
      end
    rescue JSON::ParserError, KeyError
      raise Failure, 'assessment_simulator_runtime_unavailable'
    end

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

    def self.run(root, source, edits, store, deadline:, http:, provider_targets: nil, native_checkpoint: nil, retained_publications: nil,
                 controlled_swift_seed: nil, maven_cache_seed: nil, official_swift: false, prioritize_shared_publishers: false, swift_evidence: nil)
      checkpoint_baseline = native_checkpoint&.checkpoint_baseline?
      adapter = new(root, source: source, edits: edits, provider_targets: provider_targets, checkpoint_baseline: checkpoint_baseline,
        controlled_swift_seed: controlled_swift_seed, maven_cache_seed: maven_cache_seed)
      policy = JSON.parse(File.read(File.join(root, 'maintenance-execution-policy.json')))
      policy['outer_timeout_seconds'] = Executor::CHECKPOINTED_PAIR_TIMEOUT_SECONDS if checkpoint_baseline
      remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      raise Failure, 'assessment_deadline' unless remaining > 0
      executor = Executor.new(source: source, adapter: adapter, store: store, policy: policy)
      result = native_checkpoint ? native_checkpoint.obtain(executor, store, deadline: deadline) : executor.run(deadline: deadline)
      raise Interrupt if AssessmentNativeCheckpoint::INTERRUPTED.include?(result['reason'])
      raise Interrupt, 'Candidate qualification timed out. Resume the assessment to reuse its verified baseline.' if native_checkpoint&.retry_pending

      phases = result.fetch('steps', [])
      summary = { 'state' => result['state'] == 'checks_passed' ? 'complete' : 'incomplete', 'run_id' => result['run_id'],
        'executor_state' => result['state'], 'result_sha256' => Maintenance.file_sha(store.path(result.fetch('run_id'), '.result.json')), 'reason' => result['reason'], 'binding' => result['binding'],
        'baseline' => phase_outcome(result, 'baseline'), 'candidate' => phase_outcome(result, 'candidate'),
        'gaps' => result['missing_capabilities'] }
      if native_checkpoint
        summary['reused_native_result'] = native_checkpoint.reused
        summary['native_checkpoint'] = native_checkpoint.evidence
      end
      summary['reused_baseline'] = result['reused_baseline'] if result['reused_baseline']
      summary['evidence_refs'] = phases.map do |step|
        control = File.join(store.path(result.fetch('run_id')), 'steps', step.fetch('phase') + '-toolchain-mobile')
        evidence_path = File.join(control, 'evidence.json')
        { 'file' => evidence_path.delete_prefix(root + '/'), 'sha256' => Maintenance.file_sha(evidence_path) }
      end
      begin
        security = if controlled_swift_seed && !official_swift
                     { 'state' => 'incomplete', 'gaps' => ['controlled_swift_catalog_has_no_release_security_evidence'] }
                   else
                     security(root, source, store, result, edits: edits, http: http, retained_publications: retained_publications,
                       prioritize_shared_publishers: official_swift || prioritize_shared_publishers,
                       prioritize_selected: official_swift, swift_evidence: swift_evidence)
                   end
      rescue AssessmentSwiftProvider::ProviderInterrupted => error
        error.qualification = summary
        raise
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

    def self.local_pair(source, adapter, store, deadline:, native_checkpoint:)
      root = source.root
      policy = JSON.parse(File.read(File.join(root, 'maintenance-execution-policy.json')))
      executor = Executor.new(source: source, adapter: adapter, store: store, policy: policy)
      result = native_checkpoint.obtain(executor, store, deadline: deadline)
      raise Interrupt if AssessmentNativeCheckpoint::INTERRUPTED.include?(result.fetch('reason'))

      id = result.fetch('run_id')
      begin
        refs = result.fetch('steps').map do |step|
          file = File.join(store.path(id), 'steps', "#{step.fetch('phase')}-#{step.fetch('check')}", 'evidence.json')
          { 'file' => file.delete_prefix(root + '/'), 'sha256' => Maintenance.file_sha(file) }
        end
        summary = { 'state' => result['state'] == 'checks_passed' ? 'complete' : 'incomplete', 'scope' => result.fetch('scope'),
          'run_id' => id, 'executor_state' => result.fetch('state'), 'reason' => result.fetch('reason'),
          'baseline' => phase_outcome(result, 'baseline'), 'candidate' => phase_outcome(result, 'candidate'),
          'binding' => result.fetch('binding'), 'gaps' => result.fetch('missing_capabilities'),
          'result_sha256' => Maintenance.file_sha(store.path(id, '.result.json')), 'evidence_refs' => refs,
          'native_checkpoint' => native_checkpoint.evidence, 'reused_native_result' => native_checkpoint.reused }
      ensure
        recovery = Recovery.new(store)
        state = recovery.recover(id, action: 'stop')
        cleaned = state['state'] == 'quiescent' ? recovery.cleanup(id, apply: true, discard: true) : state
      end
      [summary, { 'state' => cleaned['state'] == 'cleaned' ? 'complete' : 'incomplete', 'result' => cleaned['state'] }]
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

    def self.security(root, source, store, result, edits:, http:, retained_publications: nil, prioritize_shared_publishers: false,
                      prioritize_selected: false, swift_evidence: nil)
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
      swift_locks = AssessmentSwiftProvider.phase_locks(source, edits)
      swift_selections = {}
      gradle_captures = {}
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
        accessor_file = AssessmentGradleAccessorScope::FILE
        gradle_captures[phase] = read.call(accessor_file) if evidence.key?(accessor_file)

        graphs = read.call('resolved-graphs')
        provenance = read.call('assessment-provenance')
        swift_selections[phase] = AssessmentSwiftProvider.read_selection(phase, control, evidence, swift_locks.fetch(phase))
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
          downloaded_artifacts: downloads, bootstrap: bootstrap, swift_selection: swift_selections.fetch(phase))
        if evidence['embedded-classes']
          embedded_captures[phase] = read.call('embedded-classes', max_bytes: AssessmentEmbeddedClasses::MAX_CAPTURE_BYTES + 1024 * 1024)
          resources ||= JSON.parse(File.read(File.join(control, 'native-resources.json')))
          relocation_context[phase] = { 'java_home' => resources.fetch('java_home'),
            'directory' => File.join(control, AssessmentEmbeddedClasses::DIRECTORY) }
          if evidence['embedded-publisher-tools'] && read.call('embedded-publisher-tools') == AssessmentEmbeddedPublisher::GRADLE_JARS
            relocation_context[phase]['publisher_tools'] = File.join(control, AssessmentEmbeddedPublisher::TOOL_DIRECTORY)
          end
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
        'assessment_deadline' => http.deadline_at.iso8601(6),
        'qualification_result' => { 'file' => store.path(id, '.result.json').delete_prefix(root + '/'), 'sha256' => Maintenance.file_sha(store.path(id, '.result.json')) },
        'phase_provenance' => phase_evidence, 'phase_inputs_sha256' => Maintenance.digest(phase_inputs))
      context['phase_compiler_traces'] = phase_traces unless phase_traces.empty?
      context['phase_downloaded_artifacts'] = phase_downloads unless phase_downloads.empty?
      if retained_publications
        whole = phase_inputs.values.flat_map do |inputs|
          inputs.dig('swift_exporter_classpath_selection', 'bindings').to_a.filter_map { |row| row.dig('lead', 'url') }
        end
        context.merge!('named_publications' => retained_publications, 'selected_whole_publications' => whole.uniq.sort)
      end
      publication_cache = AssessmentPublicationChecksumCache.new(root, policy_sha256: context.fetch('policy_sha256'), named_source: retained_publications)
      queue = AssessmentPublicationQueue.new(path: File.join(http.output, 'publication-queue.json'), binding: context,
        max_age_seconds: publication_max_age_seconds, checksum_cache: publication_cache)
      sdk_platform = nil
      archive_cache = AssessmentArchiveJarCache.new(root, policy_sha256: context.fetch('policy_sha256'),
        max_age_seconds: publication_max_age_seconds, named_source: swift_evidence&.primary, supplement: swift_evidence)
      archive_ranges = AssessmentSelectedArchiveRanges.new(root, policy_sha256: context.fetch('policy_sha256'),
        max_age_seconds: publication_max_age_seconds, named_source: retained_publications)
      java_home = java_homes['baseline'] if java_homes['baseline'] == java_homes['candidate']
      antlr_selections = phase_inputs.transform_values { |inputs| inputs['embedded_antlr_selection'] }
      embedded_antlr = AssessmentEmbeddedAntlr.replay(File.join(root, '.maintenance', 'embedded-antlr'),
        antlr_selections, java_home: java_home, max_age_seconds: publication_max_age_seconds)
      swift_capacity = AssessmentSwiftProvider.reserve_sources(http, swift_selections)
      swift_sources = AssessmentSwiftProvider.collect_sources(http, swift_selections, max_bytes: AssessmentSwiftProvider::SOURCE_MAX_BYTES)
      swift_source_gaps = swift_sources.filter_map do |phase, proof|
        gap = proof.fetch('pins').values.filter_map { |pin| pin['reason'] }.find { |reason| reason.match?(AssessmentSwiftProvider::RETRYABLE) }
        [phase, gap] if gap
      end.to_h
      AssessmentSwiftProvider.pause_if_retryable!(http, swift_source_gaps)
      embedded_sources = swift_evidence ? swift_evidence.embedded_sources : publication_cache.sources
      receipts = AssessmentSecurity.collect_pair(http, phase_inputs, publication_queue: queue, archive_cache: archive_cache,
        publication_max_age_seconds: publication_max_age_seconds, embedded_antlr: embedded_antlr, embedded_captures: embedded_captures,
        relocation_context: relocation_context, embedded_publications: embedded_sources, archive_ranges: archive_ranges,
        prioritize_selected: prioritize_selected || !retained_publications.nil?, prioritize_shared_publishers: prioritize_shared_publishers) do |advisories|
        AssessmentSwiftProvider.pause_if_retryable!(http, AssessmentSwiftProvider.retryable_advisory_gaps(http, advisories))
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
        [AssessmentAndroidAppOwnership::MAPLIBRE_COMPILER_PROOF, AssessmentAndroidAppOwnership::GEOJSON_COMPILER_PROOF].each do |key|
          proof = libraries[key]
          next unless proof

          library_summary[key] = proof.slice('state', 'component', 'member', 'identity', 'gaps')
            .merge('sha256' => Maintenance.digest(proof), 'selected_spans' => proof.dig('compiler_reads', 'selected_spans'))
        end
        key = AssessmentAndroidAppOwnership::AAR_COMPILER_PROOF
        if (proof = libraries[key])
          library_summary[key] = proof.slice('state', 'selected_members', 'matched_members', 'gaps')
            .merge('sha256' => Maintenance.digest(proof))
        end
        embedded = receipt['embedded_class_attribution']
        embedded_summary = embedded&.slice('state', 'selected', 'verified', 'gaps')
        if embedded&.key?('publisher_revalidations')
          embedded_summary['publisher_revalidations_sha256'] = Maintenance.digest(embedded.fetch('publisher_revalidations'))
        end
        [phase, receipt.slice('state', 'advisory_state', 'queries_sha256', 'findings', 'reasons').merge('query_count' => receipt['queries'].size, 'receipt_sha256' => Maintenance.file_sha(path),
          'compiler_plugin_ownership' => plugin.slice('state', 'selected_plugins', 'verified_plugins', 'gaps', 'selected_classpath_proven').merge('sha256' => Maintenance.digest(plugin)),
          'compiler_service_artifacts' => plugin['service_artifacts'] || AssessmentServices.limits!.merge('state' => 'incomplete', 'artifacts' => [], 'gaps' => ['selected_service_artifacts_unavailable']),
          'reused_archive_publications' => receipt.dig('byte_references', 'reused_compiler_publications'),
          'retained_archive_publications' => receipt.dig('byte_references', 'retained_archive_publications'),
          'paired_selected_archive_count' => receipt.dig('byte_references', 'paired_selected_archive_count'),
          'verified_paired_selected_archives' => receipt.dig('byte_references', 'verified_paired_selected_archives'),
          'non_jar_ownership' => receipt['non_jar_ownership'],
          'embedded_class_attribution' => embedded_summary,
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
      gaps += swift_sources.values.flat_map { |phase| phase.fetch('gaps') }
      provider_reason = sdk_platform['reason']
      gaps << provider_reason if provider_reason&.start_with?('provider_')
      candidate_findings = summaries.fetch('candidate').fetch('findings')
      blocked = candidate_findings.select { |finding| policy.fetch('blocking_severities').include?(finding['severity']) || finding['severity'] == 'unknown' }
      security = { 'state' => gaps.empty? ? 'complete' : 'incomplete',
        'module_graphs' => phase_inputs.transform_values { |inputs| inputs['graph_sha256'] },
        'provenance' => provenance, 'android_sdk_platform' => sdk_platform,
        'advisories' => summaries, 'swift_sources' => swift_sources, 'swift_source_capacity' => swift_capacity,
        'gaps' => gaps.uniq.sort, 'blocking_findings' => blocked,
        'finding_delta' => AssessmentSecurity.finding_delta(summaries),
        'advisory_query_comparison' => AssessmentSecurity.advisory_query_comparison(receipts),
        'scope' => 'named_module_graphs_embedded_archive_claims_and_locked_swift_commits',
        'retained_risk_approval_reused' => false, 'exploitation_or_reachability' => 'not_established' }
      unless gradle_captures.empty?
        gradle = AssessmentGradleAccessorScope.findings(gradle_captures, AssessmentFollowups.dispositions(blocked))
        security['gradle_accessor_followup'] = gradle if gradle
      end
      shared = receipts.dig('baseline', 'paired_publisher_followup')
      security['paired_publisher_followup'] = shared if shared
      if retained_publications && File.file?(queue.path)
        publication = AssessmentPublicationQueue.read(queue.path)
        current = publication['current_compiler_ranges']
        if current
          security['current_compiler_ranges'] = current.except('references')
          security['compiler_range_acquisition'] = publication.fetch('current_compiler_range_attempt')
        end
        gradle = receipts.dig('baseline', 'prioritized_gradle_compiler')
        security['prioritized_gradle_compiler'] = gradle if gradle && gradle['proof_file']
      end
      security
    end

  end
end
