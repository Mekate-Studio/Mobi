# frozen_string_literal: true

require_relative 'lib/tools'
require_relative 'lib/policy'
require_relative 'adapters/elixir'

module Maintenance
  def self.adoption_rehearsal(retained_clocks)
    if retained_clocks
      require_relative 'lib/assessment_clocks_rehearsal'
      AssessmentClocksRehearsal
    else
      require_relative 'lib/assessment_rollback_rehearsal'
      AssessmentRollbackRehearsal
    end
  end

  def self.shift_swift_resolver_input(args)
    return unless args.first == '--swift-resolver-input'

    args.shift
    args.shift || raise(Failure, 'Missing relocated Swift resolver input')
  end

  def self.local_discovery(source)
    require_relative 'lib/assessment_inventory'
    inventory = AssessmentInventory.capture(source)
    declarations = inventory.slice('source_sha256', 'baseline', 'delegated_android', 'required_groupings',
      'constraint_evidence', 'dependency_occurrences', 'gaps').merge('discovery_source' => 'repository_declarations')
    components = inventory.fetch('dependency_occurrences').map do |row|
      row.slice('id', 'name', 'version', 'manager', 'datasource', 'locked_version', 'field', 'requires_toolchain_review')
        .merge('source' => row.fetch('file'), 'kind' => 'declared', 'ceilings' => [])
    end
    coverage = inventory.fetch('gaps').map do |gap|
      reason = gap.is_a?(Hash) ? gap.values_at('file', 'reason').join(':') : gap
      { 'id' => reason, 'state' => 'incomplete', 'reason' => reason, 'required' => true }
    end
    adapter = { 'adapter' => 'kotlin', 'modules' => inventory.fetch('modules'), 'components' => inventory.fetch('components') + components,
      'coverage' => inventory.fetch('coverage') + coverage.uniq, 'resolved_inputs' => inventory.fetch('resolved_inputs') }
    [adapter, declarations]
  end
  private_class_method :local_discovery

  def self.discover(root, tools: nil)
    tools&.verify!
    source = Source.new(root)
    native = NativeExtraction.run(source, tools) if tools
    declarations = {}
    if source.files.key?('project.yaml') && source.files.key?('kotlin')
      if tools
        require_relative 'adapters/kotlin'
        config = JSON.parse(File.read(File.join(root, 'renovate.json')))
        adapter = Kotlin.new(root, source.files, native, config).inventory
      else
        adapter, declarations = local_discovery(source)
      end
    else
      adapter = { 'adapter' => 'kotlin', 'state' => 'not_applicable', 'components' => [], 'coverage' => [], 'resolved_inputs' => [] }
    end
    backend = Elixir.inventory(source.files)
    adapter['coverage'] << { 'id' => 'elixir:activation', 'state' => 'incomplete', 'reason' => backend['reason'], 'required' => true } if backend['state'] == 'incomplete'
    policy = JSON.parse(File.read(File.join(root, 'maintenance-policy.json')))
    Policy.new(policy)
    support = if source.files.key?('maintenance-support-policy.json')
                require_relative 'adapters/mobile_support'
                MobileSupport.new(root).assess(source: source)
              else
                { 'state' => 'not_configured', 'adoption_authorized' => false }
              end
    source.verify!
    result = { 'schema' => 1, 'created_at' => Time.now.utc.iso8601, 'state' => 'inventory_recorded',
               'source' => source.public_identity, 'tools' => tools && { 'identity' => tools.identity, 'pins' => tools.pins },
               'policy' => policy, 'policy_sha256' => Maintenance.digest(policy),
               'native_extraction' => native, 'adapters' => { 'kotlin' => adapter.reject { |key, _| %w[components coverage resolved_inputs].include?(key) }, 'elixir' => backend },
               'components' => adapter['components'], 'coverage' => adapter['coverage'], 'resolved_inputs' => adapter['resolved_inputs'],
               'release_discovery' => 'not_requested', 'support_assessment' => support,
               'architecture_assessment' => { 'state' => 'manual_review_required', 'automatic_migration' => false },
               'vulnerability_status' => 'incomplete', 'adoption_authorized' => false }.merge(declarations)
    result['id'] = Maintenance.digest(result)
    result
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    root = File.expand_path('../..', __dir__)
    trap('TERM') { raise Interrupt }
    command = ARGV.shift || 'discover'
    case command
    when 'install'
      raise Maintenance::Failure, 'Usage: install [--repair]' unless ARGV.empty? || ARGV == ['--repair']
      puts JSON.pretty_generate('state' => 'installed', 'identity' => Maintenance::Tools.new(root).install!(repair: ARGV == ['--repair']))
    when 'verify'
      raise Maintenance::Failure, 'Usage: verify' unless ARGV.empty?
      puts JSON.pretty_generate('state' => 'verified', 'identity' => Maintenance::Tools.new(root).verify!)
    when 'discover'
      raise Maintenance::Failure, 'Usage: discover [--with-renovate] (redirect JSON outside source inputs)' unless ARGV.empty? || ARGV == ['--with-renovate']
      tools = Maintenance::Tools.new(root) unless ARGV.empty?
      puts JSON.pretty_generate(Maintenance.discover(root, tools: tools))
    when 'shadow-renovate'
      require_relative 'lib/renovate_shadow'
      evaluate = ARGV.first == '--evaluate-rules'
      without_renovate = ARGV.first == '--without-renovate'
      ARGV.shift if evaluate || without_renovate
      raise Maintenance::Failure, 'Usage: shadow-renovate [--evaluate-rules | --without-renovate] BASELINE_JSON' unless ARGV.size == 1
      baseline = JSON.parse(File.read(ARGV.first))
      source = Maintenance::Source.new(root)
      rules = Maintenance::RenovateShadow.evaluate_rules(root, ARGV.first) if evaluate
      result = Maintenance::RenovateShadow.compare(source, baseline, rules: rules, without_renovate: without_renovate)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'declaration_parity_observed' ? 0 : 2)
    when 'prepare-dependency-update'
      require_relative 'lib/dependency_patch'
      raise Maintenance::Failure, 'Usage: prepare-dependency-update SPEC_JSON' unless ARGV.size == 1

      spec = JSON.parse(Maintenance::DependencyPatch.input(ARGV.first))
      puts JSON.pretty_generate(Maintenance::DependencyPatch.prepare(Maintenance::Source.new(root), spec))
    when 'assess-support'
      raise Maintenance::Failure, 'Usage: assess-support' unless ARGV.empty?
      require_relative 'adapters/mobile_support'
      result = Maintenance::MobileSupport.new(root).assess
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'assessed' ? 0 : 2)
    when 'assess-compatibility'
      raise Maintenance::Failure, 'Usage: assess-compatibility' unless ARGV.empty?
      require_relative 'adapters/compatibility'
      puts JSON.pretty_generate(Maintenance::Compatibility.new(root).assessment)
    when 'assess-interop-workarounds'
      raise Maintenance::Failure, 'Usage: assess-interop-workarounds (no release discovery or retirement probes)' unless ARGV.empty?
      require_relative 'lib/interop_workarounds'
      source = Maintenance::Source.new(root)
      result = Maintenance::InteropWorkarounds.observe(root, releases: {}, source_files: source.files)
      source.verify!
      puts JSON.pretty_generate(result)
    when 'verify-release-assessment'
      raise Maintenance::Failure, 'Usage: verify-release-assessment REPORT_JSON' unless ARGV.size == 1
      require_relative 'lib/assessment_packet'
      result = Maintenance::AssessmentPacket.verify(root, ARGV.first)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'packet_verified' ? 0 : 2)
    when 'rehearse-android-transforms'
      unless [2, 3].include?(ARGV.size) && %w[--record --verify].include?(ARGV.first)
        raise Maintenance::Failure, 'Usage: rehearse-android-transforms --record|--verify EVIDENCE_DIR [RETAINED_REPORT_JSON]'
      end

      require_relative 'lib/assessment_transform_coverage'
      verifying = ARGV.first == '--verify'
      result = Maintenance::AssessmentTransformCoverage.packet(root, ARGV[1], retained: ARGV[2], verify_only: verifying)
      puts JSON.pretty_generate(result)
      exit(verifying || result['state'] == 'complete' ? 0 : 2)
    when 'rehearse-android-maven-reuse'
      unless ARGV.size == 2 && %w[--record --verify].include?(ARGV.first)
        raise Maintenance::Failure, 'Usage: rehearse-android-maven-reuse --record|--verify EVIDENCE_DIR'
      end

      require_relative 'lib/assessment_android_maven_reuse'
      verifying = ARGV.first == '--verify'
      result = Maintenance::AssessmentAndroidMavenReuse.packet(root, ARGV[1], verify_only: verifying)
      puts JSON.pretty_generate(result)
      exit(verifying || result['state'] == 'complete' ? 0 : 2)
    when 'preview-release-adoption'
      require_relative 'lib/assessment_adoption_preview'
      rehearsal = ARGV.first == '--rehearsal'
      apply_rehearsal = ARGV.first == '--apply-rehearsal'
      ARGV.shift if rehearsal || apply_rehearsal
      retained_clocks = !rehearsal && ARGV.first == '--retained-clocks'
      ARGV.shift if retained_clocks
      swift_resolver_input = Maintenance.shift_swift_resolver_input(ARGV) if retained_clocks
      unless ARGV.size.between?(1, 2)
        raise Maintenance::Failure, 'Usage: preview-release-adoption [--rehearsal | --retained-clocks | --apply-rehearsal [--retained-clocks [--swift-resolver-input FILE]]] REPORT_JSON [DECISION_JSON]'
      end

      result = Maintenance::AssessmentAdoptionPreview.preview(root, *ARGV, rehearsal: rehearsal, retained_clocks: retained_clocks,
        apply_rehearsal: apply_rehearsal, swift_resolver_input: swift_resolver_input)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'deferred' ? 2 : 0)
    when 'apply-release-adoption'
      if ARGV.first == '--check-live'
        ARGV.shift
        unless ARGV.size.between?(1, 2)
          raise Maintenance::Failure, 'Usage: apply-release-adoption --check-live REPORT_JSON [PREVIEW_DECISION_JSON]'
        end

        require_relative 'lib/assessment_adoption_preview'
        result = Maintenance::AssessmentAdoptionPreview.preview(root, *ARGV, live_gate: true)
        puts JSON.pretty_generate(result)
        exit(result['state'] == 'deferred' ? 2 : 0)
      end

      if %w[--live --rehearse-live].include?(ARGV.first)
        rehearsal = ARGV.shift == '--rehearse-live'
        interrupt = rehearsal && ARGV.first == '--interrupt-after-write'
        ARGV.shift if interrupt
        unless ARGV.size == 3 && ARGV.none? { |arg| arg.start_with?('--') }
          raise Maintenance::Failure, 'Usage: apply-release-adoption (--live | --rehearse-live [--interrupt-after-write]) REPORT_JSON PREVIEW_DECISION_JSON APPLY_APPROVAL_JSON'
        end

        require_relative 'lib/assessment_live_apply'
        paths = ARGV.map { |path| File.expand_path(path, root) }
        owner = Maintenance::AssessmentAdoptionPreview.packet_owner(root, paths.first)
        result = Maintenance::AssessmentLiveApply.new(owner, *paths, rehearsal: rehearsal).run(interrupt_after_write: interrupt)
        puts JSON.pretty_generate(result)
        exit(result['state'] == (rehearsal ? 'rollback_verified' : 'apply_verified') ? 0 : 2)
      end

      rehearsal = ARGV.shift == '--rehearsal'
      retained_clocks = ARGV.first == '--retained-clocks'
      ARGV.shift if retained_clocks
      swift_resolver_input = Maintenance.shift_swift_resolver_input(ARGV) if retained_clocks
      unless rehearsal && ARGV.size == 2
        raise Maintenance::Failure, 'Usage: apply-release-adoption --check-live REPORT_JSON [PREVIEW_DECISION_JSON] or apply-release-adoption --rehearsal [--retained-clocks [--swift-resolver-input FILE]] REPORT_JSON APPLY_APPROVAL_JSON'
      end

      require_relative 'lib/assessment_adoption_apply'
      result = Maintenance::AssessmentAdoptionApply.new(root, *ARGV, retained_clocks: retained_clocks,
        swift_resolver_input: swift_resolver_input).run(retain_diff: true)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'apply_verified' ? 0 : 2)
    when 'rehearse-adoption-apply'
      retained_clocks = ARGV.first == '--retained-clocks'
      ARGV.shift if retained_clocks
      raise Maintenance::Failure, 'Usage: rehearse-adoption-apply [--retained-clocks] REPORT_JSON DECISION_JSON' unless ARGV.size == 2

      result = Maintenance.adoption_rehearsal(retained_clocks).new(root, *ARGV).run(retain_diff: true)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'apply_verified' ? 0 : 2)
    when 'rehearse-adoption-rollback'
      retained_clocks = ARGV.first == '--retained-clocks'
      ARGV.shift if retained_clocks
      interrupt = ARGV.first == '--interrupt-after-write'
      ARGV.shift if interrupt
      unless ARGV.size == 2
        raise Maintenance::Failure, 'Usage: rehearse-adoption-rollback [--retained-clocks] [--interrupt-after-write] REPORT_JSON DECISION_JSON'
      end

      result = Maintenance.adoption_rehearsal(retained_clocks).new(root, *ARGV).run(interrupt_after_write: interrupt)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'rollback_verified' ? 0 : 2)
    when 'recover-adoption-rollback'
      if ARGV.first == '--live'
        ARGV.shift
        unless ARGV.size.between?(1, 2)
          raise Maintenance::Failure, 'Usage: recover-adoption-rollback --live RUN_ID [REPORT_JSON]'
        end

        require_relative 'lib/assessment_live_apply'
        owner = ARGV[1] ? Maintenance::AssessmentAdoptionPreview.packet_owner(root, ARGV[1]) : root
        result = Maintenance::AssessmentLiveApply.new(owner).recover(ARGV.first)
        puts JSON.pretty_generate(result)
        exit(result['state'] == 'rollback_verified' ? 0 : 2)
      end

      retained_clocks = ARGV.first == '--retained-clocks'
      apply_rehearsal = ARGV.first == '--apply-rehearsal'
      ARGV.shift if retained_clocks || apply_rehearsal
      raise Maintenance::Failure, 'Usage: recover-adoption-rollback [--retained-clocks | --apply-rehearsal] RUN_ID' unless ARGV.size == 1

      executor = if apply_rehearsal
                   require_relative 'lib/assessment_adoption_apply'
                   Maintenance::AssessmentAdoptionApply
                 else
                   Maintenance.adoption_rehearsal(retained_clocks)
                 end
      result = executor.new(root).recover(ARGV.first)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'rollback_verified' ? 0 : 2)
    when 'verify-kotlin-dev-artifacts'
      raise Maintenance::Failure, 'Usage: verify-kotlin-dev-artifacts REPORT_JSON' unless ARGV.size == 1
      require_relative 'lib/assessment_kotlin_artifact_replay'
      result = Maintenance::AssessmentKotlinArtifactReplay.verify(root, ARGV.first)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'historical_artifacts_verified' ? 0 : 2)
    when 'verify-android-sdk-platform'
      raise Maintenance::Failure, 'Usage: verify-android-sdk-platform REPORT_JSON' unless ARGV.size == 1
      require_relative 'lib/release_assessment'
      result = Maintenance::AssessmentAndroidSDKPlatform.verify(root, ARGV.first)
      puts JSON.pretty_generate(result)
      exit(result['state'] == Maintenance::AssessmentAndroidSDKPlatform::MATCHED ? 0 : 2)
    when 'assess-releases'
      require_relative 'assessment_cli'
      exit Maintenance::AssessmentCLI.call(root, ARGV)
    when 'check-adopted-swift-providers'
      verify = ARGV.first == '--verify'
      ARGV.shift if verify
      raise Maintenance::Failure, 'Usage: check-adopted-swift-providers SWIFT_RESOLVER_INPUT_JSON | --verify PACKET_JSON' unless ARGV.size == 1

      require_relative 'lib/assessment_adopted_swift'
      checker = Maintenance::AssessmentAdoptedSwift
      result = verify ? checker.verify(root, ARGV.first) : checker.run(root, ARGV.first)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'complete' ? 0 : 2)
    when 'release-assessment-status'
      require_relative 'lib/assessment_packet'
      raise Maintenance::Failure, 'Usage: release-assessment-status RUN_ID' unless ARGV.size == 1
      puts JSON.pretty_generate(Maintenance::AssessmentPacket.status(root, ARGV.first))
    when 'resume-release-assessment'
      require_relative 'assessment_cli'
      exit Maintenance::AssessmentCLI.resume(root, ARGV)
    when 'replay-toolchain-publication'
      require_relative 'lib/assessment_toolchain_binding'
      unless ARGV.size == 3
        raise Maintenance::Failure, 'Usage: replay-toolchain-publication REPORT_JSON PINNED_RELEASE_JSON ARCHIVE_TGZ'
      end

      result = Maintenance::AssessmentToolchainBinding.replay(root, *ARGV)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'historical_toolchain_publication_bound' ? 0 : 2)
    when 'replay-release-assessment'
      require_relative 'lib/assessment_retrospective'
      retrospective = Maintenance::AssessmentRetrospective
      usage = 'Usage: replay-release-assessment [--source-impact] REPORT_JSON or ' \
        '--toolchain-source-impact REPORT_JSON or --verify-toolchain-source-impact REPORT_JSON or ' \
        '--toolchain-publisher-notes REPORT_JSON or --toolchain-launch-announcement REPORT_JSON or ' \
        '--toolchain-bootstrap REPORT_JSON TOOLCHAIN_ATTRIBUTION_JSON or ' \
        '--metro-security-evidence REPORT_JSON TOOLCHAIN_ATTRIBUTION_JSON BOOTSTRAP_CHECKPOINT_JSON RETAINED_KOTLIN_REPORT_JSON or ' \
        '--refresh-metro-security REPLAY_CHECKPOINT_JSON TOOLCHAIN_ATTRIBUTION_JSON BOOTSTRAP_CHECKPOINT_JSON [--resume RUN_ID] or ' \
        '--verify-metro-security-refresh REPLAY_CHECKPOINT_JSON TOOLCHAIN_ATTRIBUTION_JSON BOOTSTRAP_CHECKPOINT_JSON RUN_ID or ' \
        '--metro-classpaths REPORT_JSON TOOLCHAIN_ATTRIBUTION_JSON RETAINED_KOTLIN_REPORT_JSON REFRESH_REPORT_JSON or ' \
        '--metro-embedded-content REPORT_JSON TOOLCHAIN_ATTRIBUTION_JSON RETAINED_KOTLIN_REPORT_JSON REFRESH_REPORT_JSON CLASSPATH_CHECKPOINT_JSON or ' \
        '--metro-owner-advisories REPORT_JSON TOOLCHAIN_ATTRIBUTION_JSON RETAINED_KOTLIN_REPORT_JSON REFRESH_REPORT_JSON CLASSPATH_CHECKPOINT_JSON EMBEDDED_CHECKPOINT_JSON or ' \
        '--metro-attestations REPORT_JSON [--trusted-root FILE] or --verify-metro-attestations REPORT_JSON or ' \
        '--selected-classpaths REPORT_JSON COMPILER_RANGE_RESULT_JSON or --advisories REPORT_JSON COMPILER_RANGE_RESULT_JSON TOOLCHAIN_ATTRIBUTION_JSON'
      result = case ARGV.first
               when '--metro-owner-advisories'
                 raise Maintenance::Failure, usage unless ARGV.size == 7

                 require_relative 'assessment_cli'
                 require_relative 'lib/assessment_metro_owner_advisories'
                 Maintenance::AssessmentMetroOwnerAdvisories.new(root, *ARGV.drop(1)).run
               when '--metro-embedded-content'
                 raise Maintenance::Failure, usage unless ARGV.size == 6

                 require_relative 'assessment_cli'
                 require_relative 'lib/assessment_metro_embedded_replay'
                 Maintenance::AssessmentMetroEmbeddedReplay.new(root, *ARGV.drop(1)).replay
               when '--metro-classpaths'
                 raise Maintenance::Failure, usage unless ARGV.size == 5

                 require_relative 'assessment_cli'
                 require_relative 'lib/assessment_metro_classpath_replay'
                 Maintenance::AssessmentMetroClasspathReplay.new(root, *ARGV.drop(1)).replay
               when '--refresh-metro-security', '--verify-metro-security-refresh'
                 verify = ARGV.first == '--verify-metro-security-refresh'
                 unless (verify && ARGV.size == 5) || (!verify && (ARGV.size == 4 || (ARGV.size == 6 && ARGV[4] == '--resume')))
                   raise Maintenance::Failure, usage
                 end

                 require_relative 'assessment_cli'
                 require_relative 'lib/assessment_metro_security_refresh'
                 refresh = Maintenance::AssessmentMetroSecurityRefresh.new(root, *ARGV[1, 3])
                 refresh.run(resume_id: verify ? ARGV[4] : ARGV[5], verify: verify)
               when '--metro-security-evidence'
                 raise Maintenance::Failure, usage unless ARGV.size == 5

                 require_relative 'assessment_cli'
                 require_relative 'lib/assessment_metro_security_replay'
                 Maintenance::AssessmentMetroSecurityReplay.replay(root, *ARGV.drop(1))
               when '--toolchain-bootstrap'
                 raise Maintenance::Failure, usage unless ARGV.size == 3

                 require_relative 'assessment_cli'
                 require_relative 'lib/assessment_toolchain_bootstrap_replay'
                 Maintenance::AssessmentToolchainBootstrapReplay.replay(root, ARGV[1], ARGV[2])
               when '--toolchain-source-impact', '--verify-toolchain-source-impact'
                 raise Maintenance::Failure, usage unless ARGV.size == 2

                 require_relative 'lib/assessment_toolchain_source_impact'
                 Maintenance::AssessmentToolchainSourceImpact.replay(ARGV[1], verify_only: ARGV.first == '--verify-toolchain-source-impact')
               when '--toolchain-publisher-notes'
                 raise Maintenance::Failure, usage unless ARGV.size == 2

                 require_relative 'assessment_cli'
                 Maintenance::AssessmentToolchainStableHistory.replay_publisher_notes(ARGV[1])
               when '--toolchain-launch-announcement', '--verify-toolchain-launch-announcement'
                 raise Maintenance::Failure, usage unless ARGV.size == 2

                 require_relative 'assessment_cli'
                 require_relative 'lib/assessment_toolchain_launch_announcement'
                 Maintenance::AssessmentToolchainLaunchAnnouncement.replay(ARGV[1], verify_only: ARGV.first == '--verify-toolchain-launch-announcement')
               when '--metro-attestations', '--verify-metro-attestations'
                 verify = ARGV.first == '--verify-metro-attestations'
                 unless ARGV.size == 2 || (!verify && ARGV.size == 4 && ARGV[2] == '--trusted-root')
                   raise Maintenance::Failure, usage
                 end

                 require_relative 'lib/assessment_metro_attestations'
                 Maintenance::AssessmentMetroAttestations.replay(root, ARGV[1], trusted_root: ARGV[3], verify_only: verify)
               when '--advisories'
                 raise Maintenance::Failure, usage unless ARGV.size == 4

                 retrospective.replay(ARGV[1], classpath_root: root, compiler_range_path: ARGV[2], advisory_attribution_path: ARGV[3])
               when '--selected-classpaths'
                 raise Maintenance::Failure, usage unless ARGV.size == 3

                 retrospective.replay(ARGV[1], classpath_root: root, compiler_range_path: ARGV[2])
               when '--source-impact'
                 raise Maintenance::Failure, usage unless ARGV.size == 2

                 retrospective.source_impact(root, ARGV[1])
               else
                 raise Maintenance::Failure, usage unless ARGV.size == 1

                 retrospective.replay(ARGV.first)
               end
      puts JSON.pretty_generate(result)
      exit(%w[incomplete paused_for_provider].include?(result['state']) ? 2 : 0)
    when 'resume-release-publications'
      raise Maintenance::Failure, 'Usage: resume-release-publications QUEUE_JSON' unless ARGV.size == 1
      require_relative 'assessment_cli'
      puts JSON.pretty_generate(Maintenance::AssessmentPublicationQueue.resume(root, ARGV.first))
      exit 2
    when 'watch-compatibility'
      require_relative 'watch_cli'
      exit Maintenance::WatchCLI.call(root, ARGV)
    when 'compatibility-watch-history'
      raise Maintenance::Failure, 'Usage: compatibility-watch-history (Actions environment required)' unless ARGV.empty?
      require_relative 'lib/watch_history'
      Maintenance::WatchHistory.from_environment!
    when 'rehearse-fixture', 'rehearse-kotlin', 'rehearse-support', 'rehearse-compatibility', 'rehearse-upstream', 'compatibility-report', 'rehearse-plugin-attribution', 'plugin-report', 'review-advisories', 'attribute-bundled', 'bundled-report', 'review-bundled-advisories', 'prepare-kotlin', 'recover', 'cleanup'
      require_relative 'execution_cli'
      result, code = Maintenance::ExecutionCLI.call(root, command, ARGV)
      puts JSON.pretty_generate(result)
      exit code
    when 'review-toolchain-risk'
      if ARGV.empty?
        require_relative 'lib/toolchain_risk_review'
        result = Maintenance::ToolchainRiskReview.review(root)
      else
        unless [2, 4].include?(ARGV.size) && ARGV[0] == '--packet' && (ARGV.size == 2 || ARGV[2] == '--decision')
          raise Maintenance::Failure, 'Usage: review-toolchain-risk [--packet FILE [--decision FILE]]'
        end
        require_relative 'lib/toolchain_risk_packet'
        result = Maintenance::ToolchainRiskPacket.review(root, ARGV[1], decision_path: ARGV[3])
      end
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'accepted_risk_for_scoped_manual_use' ? 0 : 2)
    when 'evaluate'
      raise Maintenance::Failure, 'Usage: evaluate <inventory.json> <evidence.json>' unless ARGV.size == 2
      inventory, evidence = ARGV.map { |path| JSON.parse(File.read(path)) }
      policy = JSON.parse(File.read(File.join(root, 'maintenance-policy.json')))
      raise Maintenance::Failure, 'Policy changed since inventory capture; rerun discovery' unless inventory['policy_sha256'] == Maintenance.digest(policy)
      result = Maintenance::Policy.new(policy).evaluate(inventory, evidence)
      puts JSON.pretty_generate(result)
      exit(result['state'] == 'checks_passed' ? 0 : 2)
    else
      raise Maintenance::Failure, 'Usage: dependency_updates.sh [discover [--with-renovate]|shadow-renovate [--evaluate-rules | --without-renovate] BASELINE_JSON|prepare-dependency-update SPEC_JSON|assess-support|assess-compatibility|assess-interop-workarounds|assess-releases|release-assessment-status RUN_ID|resume-release-assessment RUN_ID|replay-toolchain-publication REPORT_JSON PINNED_RELEASE_JSON ARCHIVE_TGZ|replay-release-assessment [--source-impact] REPORT_JSON|replay-release-assessment --selected-classpaths REPORT_JSON COMPILER_RANGE_RESULT_JSON|replay-release-assessment --advisories REPORT_JSON COMPILER_RANGE_RESULT_JSON TOOLCHAIN_ATTRIBUTION_JSON|resume-release-publications QUEUE_JSON|verify-release-assessment REPORT_JSON|check-adopted-swift-providers SWIFT_RESOLVER_INPUT_JSON|check-adopted-swift-providers --verify PACKET_JSON|preview-release-adoption [--rehearsal or --retained-clocks or --apply-rehearsal] REPORT_JSON [DECISION_JSON]|apply-release-adoption --check-live REPORT_JSON [PREVIEW_DECISION_JSON]|apply-release-adoption (--live or --rehearse-live) REPORT_JSON PREVIEW_DECISION_JSON APPLY_APPROVAL_JSON|apply-release-adoption --rehearsal [--retained-clocks] REPORT_JSON APPLY_APPROVAL_JSON|rehearse-adoption-apply [--retained-clocks] REPORT_JSON DECISION_JSON|rehearse-adoption-rollback [--retained-clocks] [--interrupt-after-write] REPORT_JSON DECISION_JSON|recover-adoption-rollback [--retained-clocks or --apply-rehearsal] RUN_ID|recover-adoption-rollback --live RUN_ID [REPORT_JSON]|verify-kotlin-dev-artifacts REPORT_JSON|verify-android-sdk-platform REPORT_JSON|watch-compatibility [--previous FILE] [--output DIR]|compatibility-watch-history|verify|evaluate <inventory.json> <evidence.json>|prepare-kotlin|rehearse-kotlin <version> <inputs|mobile> [current|apple-silicon]|rehearse-support <inputs|mobile>|rehearse-compatibility <bridge-compile|bridge-mobile|bridge-review|direct-facade|direct-roundtrip|direct-resolution|direct-build-inputs|direct-mobile|direct-ios-release|direct-ios-archive>|rehearse-upstream [--experimental] [--compile-sdk 37] [--profile build-inputs|mobile|android-packaging|ios-release|ios-archive]|compatibility-report RUN_ID|rehearse-plugin-attribution BUILD_RUN_ID|plugin-report RUN_ID|review-advisories RUN_ID|review-toolchain-risk|attribute-bundled RUN_ID|bundled-report RUN_ID|review-bundled-advisories RUN_ID|rehearse-fixture <kotlin|elixir> [case]|recover RUN_ID [--stop|--hold|--release-hold]|cleanup RUN_ID [--apply] [--discard]] (execution commands accept trailing --store NAME)'
    end
  rescue StandardError, Interrupt => error
    warn JSON.generate('schema' => 1, 'state' => 'failed', 'message' => error.message)
    exit 1
  end
end
