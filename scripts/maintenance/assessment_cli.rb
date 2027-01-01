# frozen_string_literal: true

require_relative 'lib/release_assessment'
require_relative 'adapters/assessment_qualification'
require_relative 'lib/assessment_authorities'
require_relative 'lib/assessment_git'
require_relative 'lib/assessment_bundle'
require_relative 'lib/assessment_completion'
require_relative 'lib/assessment_inventory'
require_relative 'lib/assessment_packet'
require_relative 'lib/assessment_candidate_plan'
require_relative 'lib/maintenance_queue'
require_relative 'lib/assessment_bundler'
require_relative 'lib/assessment_maven'
require_relative 'lib/assessment_controlled_apply'
require_relative 'lib/assessment_rotation_fixture'
require_relative 'lib/assessment_toolchain_stable_history'
require_relative 'lib/assessment_toolchain_catalog'
require_relative 'lib/assessment_toolchain_history'
require_relative 'lib/assessment_metro_history'
require_relative 'lib/assessment_metro_exact_pair'
require_relative 'lib/assessment_metro_gate'
require_relative 'lib/assessment_adopted_metro'
require_relative 'lib/assessment_swift_history'
require_relative 'lib/assessment_actions'
require_relative 'lib/assessment_swift_resolver'
require_relative 'lib/assessment_swift_security'
require_relative 'lib/assessment_maven_cache_seed'
require_relative 'lib/assessment_retained_provider'
require_relative 'lib/assessment_official_catalog_rotation'
require_relative 'lib/assessment_live_candidate_continuation'
require_relative 'lib/assessment_metro_pair_replay'
require_relative 'lib/assessment_metro_integrated'
require_relative 'lib/assessment_followup_replay'
require_relative 'lib/assessment_exclusion_checks'
require_relative 'lib/assessment_selected_archive_replay'
require_relative 'lib/assessment_swift_evidence'

module Maintenance
  class ReleaseAssessment
    COMPONENTS = AssessmentCompletion::COMPONENTS
    METRO_PLANNING_KOTLIN_COMMITS = %w[4eeec3a1fba47a3fbd807dcb0f482535fa8503ce 9e595e8c8769c928d75875e38cf9daa27f10105e].freeze
    METRO_PLANNING_READINESS = 'controlled_compatibility_and_upstream_only'
    FINAL_EVIDENCE_SECONDS = 600
    LIVE_ROTATION_REHEARSAL = { 'mode' => 'rotation', 'live_candidate_rehearsal' => true }.freeze
    attr_reader :output

    def initialize(root, http: nil, qualifier: AssessmentQualification.method(:run), now: Time.now.utc, previous: nil, output: nil, component: nil, version: nil, candidate_set: nil, resume_id: nil, swift_lock: nil, bundler_input: nil, maven_fixture: nil, kotlin_pair_from: nil, kotlin_publications_from: nil, rotation_fixture: nil, actions_fixture: nil, swift_resolver_input: nil, swift_mobile_from: nil, swift_mobile_build_maven: nil, swift_security_fixture: nil, toolchain_catalog_fixture: nil, toolchain_history: false, maven_cache_from: nil, toolchain_catalog_only: false, toolchain_historical_build: nil, toolchain_verify_archive: false, toolchain_archive_file: nil, metro_history: false, metro_mobi_from: nil, official_catalogs: false, live_candidate_rehearsal: false, live_candidate_from: nil, metro_pair_from: nil, metro_ownership_from: nil, selected_archive_input: nil, swift_evidence_from: nil, swift_evidence_retry_from: nil)
      raise Failure, 'Unknown assessment component' unless component.nil? || COMPONENTS.include?(component) || component == AssessmentBundler::COMPONENT
      if version && (!component || !AssessmentReleaseNames.strict?(version))
        raise Failure, 'Use --component and a canonical release version with --version'
      end
      @root, @http, @qualifier, @now = File.realpath(root), http, qualifier, now
      @official_catalogs = official_catalogs
      @live_candidate_rehearsal = live_candidate_rehearsal
      @live_candidate_from = live_candidate_from
      @metro_pair_path = metro_pair_from
      @metro_ownership_from = metro_ownership_from
      @selected_archive_input = selected_archive_input
      @swift_evidence_path = swift_evidence_from
      @swift_evidence_retry_path = swift_evidence_retry_from
      @previous, @requested_output = previous, output
      @component, @version = component, version
      raise Failure, 'Choose either a component or a candidate set' if candidate_set && component
      @candidate_set = candidate_set && AssessmentCandidatePlan.parse(candidate_set)
      @resume_id = resume_id
      if swift_lock && (!version || !ReleaseWatch::SWIFT_PACKAGES.key?(component))
        raise Failure, 'Use --swift-lock with an exact TCA, Clocks or Concurrency Extras selection'
      end
      if swift_lock
        @swift_lock = DependencyPatch.input(swift_lock)
      end
      if bundler_input || component == AssessmentBundler::COMPONENT
        unless component == AssessmentBundler::COMPONENT && version && bundler_input
          raise Failure, 'Use --bundler-input with an exact Fastlane selection'
        end

        @bundler_spec = JSON.parse(DependencyPatch.input(bundler_input))
        raise Failure, 'Bundler input must be a JSON object' unless @bundler_spec.is_a?(Hash)
      end
      if maven_fixture
        if component || version || candidate_set || resume_id || http || swift_lock || bundler_input
          raise Failure, 'Use --maven-fixture as a standalone controlled assessment selection'
        end

        @component = AssessmentMaven::COMPONENT
        @maven_path = maven_fixture
      end
      if kotlin_pair_from
        if component || version || candidate_set || resume_id || http || swift_lock || bundler_input || maven_fixture
          raise Failure, 'Use --kotlin-pair-from as a standalone assessment selection'
        end
        @component, @version = %w[kotlin 2.5.0] unless rotation_fixture
        load_kotlin_pair(kotlin_pair_from)
      end
      raise Failure, 'Use --kotlin-publications-from with --kotlin-pair-from' if kotlin_publications_from && !@kotlin_pair

      @kotlin_publications_path = kotlin_publications_from
      raise Failure, 'Use --maven-cache-from with --kotlin-pair-from' if maven_cache_from && !@kotlin_pair

      @maven_cache_path = maven_cache_from && File.expand_path(maven_cache_from, @root)
      if rotation_fixture && (component || version || candidate_set || resume_id || http || swift_lock || bundler_input || maven_fixture)
        raise Failure, 'Use --rotation-fixture with default assessment selection'
      end
      @rotation_path = rotation_fixture
      if actions_fixture
        if @component || version || candidate_set || resume_id || http || swift_lock || bundler_input || rotation_fixture
          raise Failure, 'Use --actions-fixture as a standalone controlled assessment selection'
        end
        @component = AssessmentActions::COMPONENT
        @actions_path = actions_fixture
      end
      if swift_resolver_input && (swift_lock || candidate_set || resume_id || bundler_input || maven_fixture ||
                                  kotlin_pair_from || actions_fixture || (component && !ReleaseWatch::SWIFT_PACKAGES.key?(component)))
        raise Failure, 'Use --swift-resolver-input with the rotation or a Swift component'
      end
      @swift_resolver_path = swift_resolver_input
      raise Failure, 'Use --swift-mobile-build-maven with --swift-mobile-from' if swift_mobile_build_maven && !swift_mobile_from

      if swift_mobile_from
        if @component || @candidate_set || @resume_id || @http || @rotation_path || @swift_resolver_path
          raise Failure, 'Use --swift-mobile-from as a standalone controlled assessment selection'
        end
        @swift_mobile, @rotation_path, @swift_resolver_path, @swift_lock = AssessmentSwiftResolver.retained_mobile_input(swift_mobile_from)
        @swift_mobile_build_maven = AssessmentQualification.maven_endpoint(swift_mobile_build_maven)
      end
      if swift_security_fixture && @swift_mobile&.fetch('component') != 'clocks'
        raise Failure, 'Use --swift-security-fixture with the controlled Clocks mobile rehearsal'
      end
      @swift_security_path = swift_security_fixture
      if toolchain_catalog_fixture
        if @component || @candidate_set || @resume_id || @http || @rotation_path || @swift_resolver_path || @swift_mobile || @kotlin_pair
          raise Failure, 'Use --toolchain-catalog-fixture as a standalone controlled assessment selection'
        end
        @component = 'toolchain'
        @toolchain_catalog = true
        @rotation_path = toolchain_catalog_fixture
      end
      if toolchain_history
        if @component || @candidate_set || @resume_id || @http || @rotation_path || @swift_resolver_path
          raise Failure, 'Use --toolchain-history as a standalone historical selection'
        end
        @component = 'toolchain'
        @toolchain_history = true
      end
      if metro_history
        if @component || @candidate_set || @resume_id || @http || @rotation_path || @swift_resolver_path
          raise Failure, 'Use --metro-history as a standalone historical selection'
        end
        @component = 'metro'
        @metro_history = true
        @metro_exact_pair = metro_history == :exact_pair
        @metro_candidate_planning = metro_history == :candidate_planning
        @metro_mobi_path = metro_mobi_from
      end
      if toolchain_catalog_only
        if @component || @candidate_set || @rotation_path || @resume_id || @http
          raise Failure, 'Use --toolchain-catalog-only as a standalone catalog selection'
        end

        @component = 'toolchain'
        @toolchain_catalog_only = true
      end
      if toolchain_historical_build
        raise Failure, 'Historical Toolchain build inspection requires catalog-only mode' unless @toolchain_catalog_only

        AssessmentToolchainCatalog.live_selection(toolchain_historical_build)
        @toolchain_historical_build = toolchain_historical_build
      end
      if toolchain_verify_archive
        raise Failure, 'Archive verification requires an exact historical Toolchain build' unless @toolchain_historical_build

        @toolchain_archive_proof = if toolchain_archive_file
                                     { 'mode' => 'local_file', 'file' => File.expand_path(toolchain_archive_file, @root) }
                                   else
                                     { 'mode' => 'publisher' }
                                   end
      end
    end

    def load_kotlin_pair(path)
      require_relative 'lib/assessment_retrospective'
      @kotlin_pair, @kotlin_interval = AssessmentRetrospective.kotlin_rehearsal_input(path)
    end

    private :load_kotlin_pair

    def run
      AssessmentPublicationQueue.with_assessment_lease(@root) { |parent| assess(parent) }
    end

    def assess(parent)
      AssessmentQualification.maven_endpoint(ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'])
      source = Source.new(@root)
      policy_path = File.join(@root, 'maintenance-policy.json')
      policy = JSON.parse(File.read(policy_path))
      raise Failure, 'Automatic adoption must stay disabled' unless policy['automatic_adoption'] == false
      if @live_candidate_from
        @live_continuation = AssessmentLiveCandidateContinuation.new(source, @live_candidate_from)
        @now = Time.iso8601(@live_continuation.report.fetch('created_at'))
      end
      if @swift_evidence_retry_path
        @swift_evidence_retry = AssessmentSwiftEvidenceRetry.new(source, @swift_evidence_retry_path, component: @component, version: @version)
        @now = Time.iso8601(@swift_evidence_retry.created_at)
      end
      run_id = @resume_id || @swift_evidence_retry&.run_id || @live_continuation&.report&.fetch('run_id') || SecureRandom.hex(16)
      reports = File.join(parent, 'release-assessments')
      raise Failure, 'Symlinked assessment reports' if File.symlink?(reports)
      FileUtils.mkdir_p(reports)
      @output = @requested_output ? File.expand_path(@requested_output, @root) : File.join(reports, run_id)
      raise Failure, 'Assessment output must be a new ignored report directory' unless
        @output.start_with?(reports + '/') || @output.start_with?(File.join(parent, 'watch-reports') + '/')
      relative = @output.delete_prefix(@root + '/')
      parts = relative.split('/')
      raise Failure, 'Symlinked assessment output' if parts.each_index.any? { |i| File.symlink?(File.join(@root, *parts.take(i + 1))) }
      evidence = File.join(@output, 'evidence')
      lock_path = File.join(@output, 'swift-solver-lock.json')
      interrupted, _, = AssessmentPacket.read(@root, File.join(@output, 'report.json')) if @resume_id
      if @selected_archive_input || interrupted&.dig('selection', 'mode') == AssessmentSelectedArchiveReplay::MODE
        replay = AssessmentSelectedArchiveReplay.new(source, @output, run_id, manifest: @selected_archive_input, now: @now)
        return replay.run(resume: !!interrupted) { |report, provider| checkpoint(report, provider) }
      end
      if @metro_ownership_from || interrupted&.dig('selection', 'mode') == AssessmentMetroIntegrated::MODE
        replay = AssessmentMetroIntegrated.new(source, @output, run_id, manifest: @metro_ownership_from, interrupted: interrupted)
        return replay.run { |report, provider| checkpoint(report, provider) }
      end
      if @resume_id
        selection = interrupted.fetch('selection')
        unless interrupted['run_id'] == run_id && interrupted['operation_state'] != 'assessment_packet_recorded' &&
               %w[provider_collection swift_resolution_started qualification_started].include?(interrupted['resume_phase']) && interrupted['git'] == source.git_identity &&
               interrupted['source_sha256'] == Maintenance.digest(source.files) && interrupted['policy_sha256'] == Maintenance.file_sha(policy_path) &&
               File.directory?(evidence) && !File.symlink?(evidence)
          raise Failure, 'Assessment resume requires a matching interrupted assessment'
        end
        @component, @version = selection.values_at('component', 'version')
        @candidate_set = selection['candidates']
        @metro_pair_path = selection.dig('metro_pair_from', 'file') if selection.key?('metro_pair_from')
        if selection['live_candidate_rehearsal']
          unless selection == LIVE_ROTATION_REHEARSAL && !interrupted['rotation_fixture'] && !@http
            raise Failure, 'Live candidate resume requires the exact default rotation'
          end

          @live_candidate_rehearsal = true
          if (reference = interrupted['live_candidate_continuation'])
            @live_continuation = AssessmentLiveCandidateContinuation.new(source, reference.fetch('report'))
            unless @live_continuation.reference == reference && @live_continuation.report['run_id'] == run_id
              raise Failure, 'Live candidate continuation changed before resume'
            end
          end
        end
        if selection['mode'] == AssessmentOfficialCatalogRotation::MODE
          if @http || interrupted['rotation_fixture'] || @component || @version || @candidate_set
            raise Failure, 'Official catalog resume requires the isolated six-catalog selection'
          end

          @official_catalogs = true
        end
        if selection['mode'] == AssessmentToolchainCatalog::LIVE_SELECTION['mode']
          build = selection['historical_build']
          archive = selection['archive_proof']
          unless selection == AssessmentToolchainCatalog.live_selection(build, archive_proof: archive) && !@http && !interrupted['rotation_fixture']
            raise Failure, 'Live Toolchain catalog resume requires the exact catalog selection'
          end
          @toolchain_catalog_only = true
          @toolchain_historical_build = build
          @toolchain_archive_proof = archive
        end
        if selection['mode'] == AssessmentToolchainHistory::SELECTION['mode']
          unless selection == AssessmentToolchainHistory::SELECTION && !@http && !interrupted['rotation_fixture']
            raise Failure, 'Historical Toolchain resume requires the exact pinned interval'
          end
          @toolchain_history = true
        end
        if selection['mode'] == AssessmentMetroHistory::SELECTION['mode']
          unless selection.except('mobi_qualification') == AssessmentMetroHistory::SELECTION && !@http && !interrupted['rotation_fixture']
            raise Failure, 'Historical Metro resume requires the exact pinned interval'
          end
          @metro_history = true
          @metro_mobi_path = selection.dig('mobi_qualification', 'report')
        end
        if selection['mode'] == AssessmentMetroExactPair::SELECTION['mode']
          unless selection == AssessmentMetroExactPair::SELECTION && !@http && !interrupted['rotation_fixture']
            raise Failure, 'Historical Metro exact pair resume requires the exact pinned selection'
          end
          @metro_history = @metro_exact_pair = true
        end
        if selection['mode'] == AssessmentMetroCandidateCompatibility::SELECTION['mode']
          unless selection == AssessmentMetroCandidateCompatibility::SELECTION && !@http && !interrupted['rotation_fixture']
            raise Failure, 'Historical Metro candidate planning requires the exact pinned selection'
          end
          @metro_history = @metro_candidate_planning = true
        end
        if (pair = selection['kotlin_rehearsal'])
          load_kotlin_pair(pair.fetch('report'))
          expected_selection = if interrupted['rotation_fixture']
                                 selection['mode'] == 'rotation' && !@component && !@version && !@candidate_set
                               else
                                 [@component, @version] == %w[kotlin 2.5.0]
                               end
          raise Failure, 'Retained Kotlin rehearsal input changed' unless @kotlin_pair == pair && expected_selection
        end
        if (reference = interrupted['maven_cache_seed'])
          raise Failure, 'Interrupted Maven cache seed changed' unless @kotlin_pair && AssessmentMavenCacheSeed.bind(reference.fetch('report')) == reference

          @maven_cache_seed = reference
        end
        if (reference = selection['kotlin_publications'])
          @kotlin_publications_path = reference.fetch('file')
        end
        @now = Time.iso8601(interrupted.fetch('created_at'))
        @previous = interrupted.fetch('history_input').fetch('file')
        # Refuse a changed solver input before touching the interrupted packet
        # or restoring its provider budget. The owner can restore the bytes.
        if (reference = interrupted['swift_solver_lock'])
          AssessmentPacket.reference!(lock_path, reference.fetch('sha256'))
          @swift_lock = JSON.parse(File.read(lock_path)).fetch('content')
        end
        if (reference = interrupted['swift_resolver_input'])
          @swift_resolver = AssessmentSwiftResolver.new(@output, reference)
        end
        if (reference = interrupted['swift_mobile_rehearsal'])
          @swift_mobile, _, _, lock = AssessmentSwiftResolver.retained_mobile_input(reference.fetch('report'))
          unless @swift_mobile == reference && lock == @swift_lock && !@http
            raise Failure, 'Retained Swift mobile rehearsal input changed during resume'
          end
          @swift_mobile_build_maven = AssessmentQualification.maven_endpoint(interrupted['swift_mobile_build_maven'])
        end
        if @component == AssessmentBundler::COMPONENT
          @bundler_reference = interrupted.fetch('bundler_input')
          @bundler_input = AssessmentBundler.load(@output, @bundler_reference)
        end
        if @component == AssessmentMaven::COMPONENT
          raise Failure, 'Controlled Maven resume requires its fixture transport' if @http

          @maven = AssessmentMaven.new(@output, interrupted.fetch('maven_fixture'))
        end
        if @component == AssessmentActions::COMPONENT
          raise Failure, 'Controlled Actions resume requires its fixture transport' if @http || selection['mode'] != 'controlled_actions'

          @actions = AssessmentActions.new(@output, interrupted.fetch('actions_fixture'))
          raise Failure, 'Interrupted Actions selection changed' unless selection['action'] == @actions.action
        end
        if (reference = interrupted['rotation_fixture'])
          @toolchain_catalog = selection == { 'mode' => AssessmentToolchainCatalog::MODE, 'component' => 'toolchain' }
          raise Failure, 'Controlled catalog resume requires a matching selection' unless (selection['mode'] == 'rotation' || @toolchain_catalog) && !@http

          @rotation = AssessmentRotationFixture.new(@output, reference, catalog_only: !!(@kotlin_pair || @swift_resolver), toolchain_only: @toolchain_catalog)
        end
        if (reference = interrupted['swift_security_fixture'])
          raise Failure, 'Controlled Swift security resume requires the Clocks mobile rehearsal' unless @swift_mobile&.fetch('component') == 'clocks' && @rotation

          @swift_security = AssessmentSwiftSecurity.new(@output, reference, rotation: @rotation, policy: policy)
          saved = interrupted.fetch('assessments').find { |row| row.dig('stages', 'security', 'controlled_checks') == 'passed' }
          paused = interrupted['operation_state'] == 'assessment_paused_for_provider'
          @swift_security.verify_ledger!(report: interrupted) if saved || paused
        end
        if interrupted['operation_state'] == 'assessment_paused_for_provider' && interrupted['swift_checkout_providers']
          row = interrupted.fetch('assessments').find { |entry| entry['assessment_started'] }
          edits = AssessmentPacket.candidate_patch!(source, @output, row)
          selections = AssessmentSwiftProvider.qualification_selections(@root, source, edits, row.fetch('stages').fetch('qualification'))
          unless selections.values.all? { |selection| selection['state'] == 'complete' }
            raise Failure, 'Interrupted Swift checkout coverage changed before provider resume'
          end
        end
      else
        raise Failure, 'Existing assessment output' if File.exist?(@output)

        @maven_cache_seed = AssessmentMavenCacheSeed.bind(@maven_cache_path) if @maven_cache_path
        FileUtils.mkdir_p(File.dirname(@output))
        Dir.mkdir(@output, 0o700)
        Dir.mkdir(evidence, 0o700)
      end
      @maven = AssessmentMaven.capture(@maven_path, @output) if @maven_path
      @swift_resolver = AssessmentSwiftResolver.capture(@swift_resolver_path, @output) if @swift_resolver_path
      @rotation = AssessmentRotationFixture.capture(@rotation_path, @output,
        catalog_only: !!(@kotlin_pair || @swift_resolver), toolchain_only: @toolchain_catalog) if @rotation_path
      if @metro_pair_path
        if @rotation || @http || @candidate_set || @kotlin_pair || @metro_history || @swift_resolver || @live_candidate_rehearsal
          raise Failure, 'Metro pair replay requires the standalone exact selection'
        end

        @metro_pair = AssessmentMetroPairReplay.new(source, @metro_pair_path)
        @component, @version = ['metro', AssessmentMetroPairReplay::CANDIDATE]
        if interrupted && interrupted.fetch('selection') != { 'mode' => 'exact_version', 'component' => @component,
            'version' => @version, 'metro_pair_from' => @metro_pair.reference }
          raise Failure, 'Metro pair replay packet changed before resume'
        end
        @metro_catalog_max_age = policy.fetch('release_evidence_max_age_hours') * 3600
      end
      @clocks_paired = @rotation&.swift_upstream&.component == 'clocks' && @rotation.swift_upstream.paired_qualification?
      @metro_policy = policy
      AssessmentMetroGate.required?(policy)
      if @rotation&.metro_upstream
        @metro_verifier = AssessmentMetroGate.verifier(@output, trusted_bytes: @rotation.metro_upstream.trusted_bytes, create: !interrupted)
      elsif !@official_catalogs && !@rotation && !@metro_history && !@maven && !@actions && [nil, 'metro'].include?(@component)
        trusted = ENV['MOBI_METRO_TRUSTED_ROOT']
        bytes = DependencyPatch.input(trusted) if trusted
        @metro_verifier = AssessmentMetroGate.verifier(@output, trusted_bytes: bytes, create: !interrupted)
      end
      if interrupted && interrupted['metro_verifier'] != @metro_verifier
        raise Failure, 'Metro attestation verifier changed before resume'
      end
      if @swift_security_path
        @swift_security = AssessmentSwiftSecurity.capture(@swift_security_path, @output, rotation: @rotation, policy: policy)
      end
      @actions = AssessmentActions.capture(@actions_path, @output) if @actions_path
      if @kotlin_publications_path
        @kotlin_publications = AssessmentPublicationChecksumCache.named_kotlin_source(@kotlin_publications_path,
          patch_sha256: @kotlin_pair.fetch('patch_sha256'), policy_sha256: Maintenance.file_sha(policy_path))
        if interrupted && interrupted.dig('selection', 'kotlin_publications') != @kotlin_publications
          raise Failure, 'Named publication packet changed during resume'
        end
      end
      provider_binding = { 'run_id' => run_id, 'git' => source.git_identity, 'source_sha256' => Maintenance.digest(source.files),
        'policy_sha256' => Maintenance.file_sha(policy_path), 'maven_endpoint' => AssessmentQualification.maven_endpoint(ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL']) }
      provider_binding['live_candidate_rehearsal'] = true if @live_candidate_rehearsal
      provider_binding['live_candidate_continuation'] = @live_continuation.reference if @live_continuation
      provider_binding['metro_pair_from'] = @metro_pair.reference if @metro_pair
      if @official_catalogs
        if @http || @rotation || @maven || @actions || @component || @candidate_set || @toolchain_history || @metro_history ||
           @toolchain_catalog_only || @kotlin_pair || @swift_resolver
          raise Failure, 'Official catalog rotation requires the standalone six-catalog selection'
        end

        inventory = AssessmentInventory.capture(source)
        @official_catalog_scope = AssessmentOfficialCatalogRotation.selection(inventory)
        if interrupted && interrupted.fetch('selection') != @official_catalog_scope
          raise Failure, 'Official catalog pin scope changed before resume'
        end
        if interrupted&.key?('official_catalog_checkpoint')
          @official_catalog_capture = AssessmentOfficialCatalogRotation.verify_capture!(interrupted, @output, @official_catalog_scope,
            policy, now: Time.now.utc)
        end
        provider_binding['official_catalog_selection'] = @official_catalog_scope
      end
      provider_binding['fixture_sha256'] = @maven.reference.fetch('sha256') if @maven
      provider_binding['fixture_sha256'] = @rotation.reference.fetch('sha256') if @rotation
      provider_binding['metro_verifier'] = @metro_verifier if @metro_verifier
      provider_binding['fixture_sha256'] = @actions.reference.fetch('sha256') if @actions
      provider_binding['toolchain_history'] = AssessmentToolchainHistory::SELECTION if @toolchain_history
      if @metro_history
        @metro_mobi = AssessmentMetroArchives.retained_mobi(source, @metro_mobi_path, now: @now) if @metro_mobi_path
        @metro_selection = if @metro_candidate_planning
          AssessmentMetroCandidateCompatibility::SELECTION
        elsif @metro_exact_pair
          AssessmentMetroExactPair::SELECTION
        else
          AssessmentMetroHistory.selection(@metro_mobi)
        end
        if interrupted && interrupted.fetch('selection') != @metro_selection
          raise Failure, 'Retained Mobi Metro input changed since interruption'
        end
        provider_binding['metro_history'] = @metro_selection
      end
      provider_binding['toolchain_catalog_only'] = true if @toolchain_catalog_only
      if @toolchain_historical_build
        AssessmentToolchainCatalog.historical_build!(source, @toolchain_historical_build)
        provider_binding['toolchain_historical_build'] = @toolchain_historical_build
      end
      provider_binding['toolchain_archive_proof'] = @toolchain_archive_proof if @toolchain_archive_proof
      provider_binding['swift_resolver_input_sha256'] = @swift_resolver.reference.fetch('sha256') if @swift_resolver
      if (evidence_path = @swift_evidence_path || interrupted&.dig('swift_evidence_from', 'file'))
        if @http || !exact_official_swift? || @metro_pair || @kotlin_publications || @live_continuation
          raise Failure, 'Named Swift evidence requires a normal exact official Swift assessment'
        end
        @swift_evidence = AssessmentSwiftEvidence.new(source, evidence_path, component: @component, version: @version)
        if interrupted && interrupted['swift_evidence_from'] != @swift_evidence.reference
          raise Failure, 'Swift evidence changed before resume'
        end
        provider_binding['swift_evidence_from'] = @swift_evidence.reference
      end
      if (retry_from = interrupted&.dig('swift_evidence_retry', 'file'))
        @swift_evidence_retry = AssessmentSwiftEvidenceRetry.new(source, retry_from, component: @component, version: @version)
        raise Failure, 'Swift evidence retry changed before resume' unless interrupted['swift_evidence_retry'] == @swift_evidence_retry.reference
      end
      if @swift_evidence_retry
        raise Failure, 'Swift evidence retry requires the normal named evidence and resolver inputs' unless @swift_evidence

        provider_binding['swift_evidence_retry'] = @swift_evidence_retry.reference
        @swift_evidence_retry.seed(evidence, provider_binding) unless @resume_id
      end
      provider_binding['swift_mobile_rehearsal'] = @swift_mobile if @swift_mobile
      provider_binding['swift_mobile_build_maven'] = @swift_mobile_build_maven if @swift_mobile_build_maven
      provider_binding['swift_security_fixture_sha256'] = @swift_security.reference.fetch('sha256') if @swift_security
      if @kotlin_pair
        provider_binding.merge!('kotlin_rehearsal' => @kotlin_pair, 'assessment_seconds' => assessment_seconds)
      end
      provider_binding['kotlin_publications'] = @kotlin_publications if @kotlin_publications
      provider_binding['maven_cache_seed'] = @maven_cache_seed if @maven_cache_seed
      @live_continuation.seed(evidence, provider_binding) if @live_candidate_from
      http = @http || build_http(evidence, policy, provider_binding)
      if @official_catalog_capture && http.receipts != interrupted.fetch('provider_evidence')
        raise Failure, 'Official catalog ledger did not restore all captured receipts'
      end
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + http.remaining_seconds
      report = { 'schema' => 1, 'run_id' => run_id, 'created_at' => @now.iso8601, 'kind' => 'local_release_assessment',
        'source' => source.public_identity, 'source_sha256' => Maintenance.digest(source.files), 'git' => source.git_identity, 'policy_sha256' => Maintenance.file_sha(policy_path),
        'bounds' => { 'seconds' => assessment_seconds, 'official_evidence_api_requests' => AssessmentPublicationQueue::ASSESSMENT_REQUESTS,
          'official_request_accounting' => 'http_requests_plus_git_inventory_acquisitions', 'official_response_bytes' => AssessmentPublicationQueue::ASSESSMENT_BYTES, 'publication_queue' => AssessmentPublicationQueue::LIMITS,
          'release_pages_per_provider' => 4, 'release_name_records' => AssessmentReleaseNames::MAX_RECORDS, 'release_name_proofs' => AssessmentReleaseNames::MAX_PROOFS, 'source_aliases_per_version' => AssessmentReleaseIdentity::MAX_ALIASES, 'tag_inventory_seconds' => 30, 'tag_inventory_records' => AssessmentCatalog::MAX_TAG_RECORDS, 'tag_inventory_bytes' => AssessmentHTTP::MAX_BYTES, 'tag_inventory_acquisitions_per_repository' => 1, 'qualified_candidates' => 1, 'concurrency' => 1, 'source_git_seconds' => 120, 'source_git_storage_bytes' => AssessmentGit::MAX_STORAGE, 'source_git_changed_file_limit' => AssessmentGit::MAX_FILES, 'cache' => 'fresh_per_run_with_bound_publication_recovery_and_fresh_local_checksum_reuse',
          'retained_publication_checksums' => AssessmentPublicationChecksumCache::MAX_SIDECARS },
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false,
        'assessment_prerequisite_complete' => false, 'catalogs' => {}, 'assessments' => [], 'gaps' => [] }
      if @kotlin_pair || @swift_mobile || @clocks_paired || @live_candidate_rehearsal || @metro_pair || exact_official_swift?
        report['bounds'].merge!('native_phase_seconds' => AssessmentQualification::PHASE_TIMEOUT_SECONDS,
          'native_attempt_seconds' => Executor::CHECKPOINTED_PAIR_TIMEOUT_SECONDS, 'final_evidence_reserve_seconds' => FINAL_EVIDENCE_SECONDS)
      end
      report['maven_fixture'] = @maven.reference if @maven
      report['maven_cache_seed'] = @maven_cache_seed if @maven_cache_seed
      report['rotation_fixture'] = @rotation.reference if @rotation
      report['live_candidate_continuation'] = @live_continuation.reference if @live_continuation
      report['metro_verifier'] = @metro_verifier if @metro_verifier
      report['actions_fixture'] = @actions.reference if @actions
      report['swift_resolver_input'] = @swift_resolver.reference if @swift_resolver
      report['swift_evidence_from'] = @swift_evidence.reference if @swift_evidence
      report['swift_evidence_retry'] = @swift_evidence_retry.reference if @swift_evidence_retry
      report['swift_mobile_rehearsal'] = @swift_mobile if @swift_mobile
      report['swift_mobile_build_maven'] = @swift_mobile_build_maven if @swift_mobile_build_maven
      report['swift_security_fixture'] = @swift_security.reference if @swift_security
      if @swift_security&.full_lock? && (!interrupted || interrupted['swift_checkout_providers'])
        report['swift_checkout_providers'] = true
      end
      report['bounds']['android_sdk_platform'] = {
        'requests' => AssessmentAndroidSDKPlatform::REQUEST_LIMIT, 'catalog_bytes' => AssessmentAndroidSDKPlatform::CATALOG_LIMIT,
        'archive_bytes' => AssessmentAndroidSDKPlatform::ARCHIVE_LIMIT }
      report['bounds']['authority_documents'] = AssessmentAuthorityDocuments.limits
      report['bounds']['historical_namespace_families'] = AssessmentHistoricalFamilies.limits
      report['bounds']['kotlin_build_channels'] = AssessmentKotlinBuildChannels::LIMITS
      report['bounds']['toolchain_publication_recovery'] = AssessmentToolchainPublications::LIMITS
      report['bounds']['toolchain_distribution_checksum'] = AssessmentToolchainDistribution::LIMITS
      inventory ||= AssessmentInventory.capture(source)
      inventory_path = File.join(@output, 'inventory.json')
      RunStore.atomic(inventory_path, inventory)
      report['inventory'] = inventory.slice('state', 'baseline', 'delegated_android', 'gaps').merge(
        'file' => 'inventory.json', 'sha256' => Maintenance.file_sha(inventory_path))
      pins = inventory.fetch('baseline')
      if @kotlin_pair && pins['kotlin'] != '2.5.0-RC'
        raise Failure, 'Kotlin rehearsal requires the exact RC baseline in the owning checkout'
      end
      if @maven
        @maven_declaration = @maven.declaration(inventory)
        pins = pins.merge(@maven.coordinate => @maven_declaration.fetch('version'))
      end
      if @component == AssessmentBundler::COMPONENT
        @bundler_rows = AssessmentBundler.candidates(inventory)
        fastlane = @bundler_rows.select { |row| row['name'] == AssessmentBundler::COMPONENT }
        raise Failure, 'Fastlane must have one declared and locked version' unless fastlane.one? && fastlane.first['version']

        pins = pins.merge(AssessmentBundler::COMPONENT => fastlane.first.fetch('version'))
        if @bundler_spec
          @bundler_reference = AssessmentBundler.capture(@bundler_spec, @output, source)
          @bundler_input = AssessmentBundler.load(@output, @bundler_reference)
        end
        report['bundler_input'] = @bundler_reference
      end
      plan = AssessmentCandidatePlan.build(inventory, @candidate_set) if @candidate_set
      report['candidate_plan'] = plan if plan
      scope = { 'adapter' => 'local-release-assessment-v1', 'tuple_sha256' => Maintenance.digest(pins),
        'policy_sha256' => report['policy_sha256'], 'channel' => ENV.fetch('MOBI_WATCH_SCOPE', 'local') }
      # Focused verification uses the same pipeline and budgets, but cannot
      # consume or advance the scheduled/default rotation's history.
      scope['component'] = @component if @component
      scope['version'] = @version if @version
      scope['candidates'] = @candidate_set if @candidate_set
      scope['rotation_fixture_sha256'] = @rotation.reference.fetch('sha256') if @rotation
      scope['toolchain_history'] = AssessmentToolchainHistory::VERSIONS if @toolchain_history
      if @metro_history
        scope['metro_history'] = @metro_exact_pair || @metro_candidate_planning ? @metro_selection : AssessmentMetroHistory::VERSIONS
      end
      scope['metro_mobi_qualification'] = @metro_mobi.fetch('source_packet') if @metro_mobi
      scope['toolchain_catalog_only'] = true if @toolchain_catalog_only
      scope['official_catalog_selection'] = @official_catalog_scope if @official_catalogs
      scope['live_candidate_rehearsal'] = true if @live_candidate_rehearsal
      scope['metro_pair_from'] = @metro_pair.reference if @metro_pair
      scope['toolchain_historical_build'] = @toolchain_historical_build if @toolchain_historical_build
      scope['toolchain_archive_proof'] = @toolchain_archive_proof if @toolchain_archive_proof
      scope['swift_mobile_packet_sha256'] = @swift_mobile.fetch('packet_sha256') if @swift_mobile
      history_suffix = [@component, @version && Maintenance.digest(@version)].compact.join('-')
      history_suffix = 'set-' + Maintenance.digest(@candidate_set) if @candidate_set
      history_suffix = 'maven-fixture-' + Maintenance.digest(@maven.coordinate) if @maven
      history_suffix = 'actions-fixture-' + @actions.reference.fetch('sha256') if @actions
      history_suffix = 'rotation-fixture-' + @rotation.reference.fetch('sha256') if @rotation
      history_suffix = 'toolchain-historical-interval' if @toolchain_history
      history_suffix = @metro_exact_pair ? 'metro-exact-kotlin-pair' : 'metro-historical-interval' if @metro_history
      history_suffix = 'metro-candidate-planning' if @metro_candidate_planning
      history_suffix += '-archives' if @metro_mobi
      history_suffix = 'toolchain-catalog-only' if @toolchain_catalog_only
      history_suffix = 'official-catalog-rotation' if @official_catalogs
      history_suffix = 'live-candidate-rehearsal' if @live_candidate_rehearsal
      history_suffix = 'metro-pair-' + @metro_pair.reference.fetch('packet_sha256') if @metro_pair
      history_suffix = 'toolchain-historical-build-' + @toolchain_historical_build if @toolchain_historical_build
      history_suffix += '-archive' if @toolchain_archive_proof
      history_suffix = 'swift-mobile-' + @swift_mobile.fetch('packet_sha256') if @swift_mobile
      history_name = history_suffix.empty? ? 'release-assessment-state.json' : "release-assessment-#{history_suffix}-state.json"
      history_path = File.join(parent, history_name)
      previous_path = @previous ? File.expand_path(@previous, @root) : history_path
      raise Failure, 'Assessment history must be inside ignored maintenance storage' unless previous_path.start_with?(parent + '/')
      raise Failure, 'Symlinked assessment history' if File.exist?(previous_path) && File.realpath(previous_path) != previous_path
      history_input = { 'file' => previous_path.delete_prefix(@root + '/'),
        'sha256' => File.file?(previous_path) ? Maintenance.file_sha(previous_path) : nil,
        'channel' => scope.fetch('channel'), 'restore_state' => ENV['MOBI_WATCH_HISTORY'] }
      if interrupted && interrupted.fetch('history_input') != history_input
        report = nil
        raise Failure, 'Assessment history or channel changed since interruption'
      end
      report['history_input'] = history_input
      prior, continuity = Watch.previous(previous_path, scope, now: @now)
      if ENV['MOBI_WATCH_HISTORY'] == 'incomplete'
        prior = nil; continuity = 'restore_incomplete'
      end
      report['history_state'] = continuity
      order = @candidate_set ? @candidate_set.keys : @component ? [@component] : COMPONENTS.dup
      cursor = prior && prior.dig('observation', 'selection_cursor')
      cursor = {} unless cursor.is_a?(Hash)
      last_component = cursor['last_component']
      order = order.rotate(order.index(last_component) + 1) if order.include?(last_component)
      order = [@live_continuation.reference.fetch('candidate').fetch('component')] if @live_continuation&.swift?
      descriptor_after = AssessmentKotlinBuildChannels.descriptor_cursor(cursor['kotlin_build_descriptor_after'])
      report['selection_order'] = order
      report['selection'] = @component ? { 'mode' => 'component', 'component' => @component } : { 'mode' => 'rotation' }
      report['selection'].merge!('mode' => 'exact_version', 'version' => @version) if @version
      report['selection']['kotlin_rehearsal'] = @kotlin_pair if @kotlin_pair
      report['selection']['kotlin_publications'] = @kotlin_publications if @kotlin_publications
      report['selection']['metro_pair_from'] = @metro_pair.reference if @metro_pair
      report['selection'] = { 'mode' => 'coupled_set', 'candidates' => @candidate_set } if @candidate_set
      report['selection'].merge!('mode' => 'controlled_maven', 'coordinate' => @maven.coordinate) if @maven
      report['selection'].merge!('mode' => 'controlled_actions', 'action' => @actions.action) if @actions
      report['selection']['mode'] = AssessmentToolchainCatalog::MODE if @toolchain_catalog
      report['selection'] = AssessmentToolchainHistory::SELECTION if @toolchain_history
      report['selection'] = @metro_selection if @metro_history
      report['selection'] = @official_catalog_scope if @official_catalogs
      report['selection'] = LIVE_ROTATION_REHEARSAL if @live_candidate_rehearsal
      if @toolchain_catalog_only
        report['selection'] = AssessmentToolchainCatalog.live_selection(@toolchain_historical_build, archive_proof: @toolchain_archive_proof)
      end
      if @swift_lock && !interrupted
        RunStore.atomic(lock_path, { 'content' => @swift_lock })
      end
      report['swift_solver_lock'] = { 'sha256' => Maintenance.file_sha(lock_path) } if @swift_lock
      report['resume_phase'] = interrupted&.fetch('resume_phase') || 'provider_collection'
      report['native_candidate'] = interrupted['native_candidate'] if interrupted && interrupted['native_candidate']
      report['swift_resolution_candidate'] = interrupted['swift_resolution_candidate'] if interrupted && interrupted['swift_resolution_candidate']
      if @official_catalog_capture
        report['catalogs'] = @official_catalog_capture
        report['official_catalog_checkpoint'] = interrupted.fetch('official_catalog_checkpoint')
      end
      checkpoint(report, http)

      compiler_sample = nil
      repositories = AssessmentOfficialCatalogRotation.repositories
      repositories = repositories.slice(*order) if @component || @candidate_set
      repositories = {} if plan && plan['state'] == 'blocked'
      repositories = {} if @toolchain_history || @metro_history
      collect_catalogs = lambda do
        repositories.each do |name, repository|
          report['catalogs'][name] = collect_catalog(http, name, repository, pins[name], descriptor_after) do |sample|
            compiler_sample = sample
          end
          checkpoint(report, http)
        end
      end
      unless @official_catalog_capture
        @rotation && (@kotlin_pair || @rotation.official_history) ? http.with_catalog_fixture(&collect_catalogs) : collect_catalogs.call
      end
      if @official_catalogs
        report['official_catalog_checkpoint'] = AssessmentOfficialCatalogRotation.checkpoint(report.fetch('catalogs'))
        checkpoint(report, http)
        order = []
      end
      if @rotation && (@kotlin_pair || @swift_mobile) && report['catalogs'].values.any? { |catalog| catalog['state'] != 'collected' }
        raise Failure, 'Historical rotation requires all six controlled catalogs'
      end
      age_cutoff = @now - policy.fetch('minimum_release_age_days') * 86_400
      qualified = 0
      store = nil
      if @toolchain_catalog
        result = AssessmentToolchainCatalog.rehearse(source, http, report.fetch('catalogs').fetch('toolchain'), now: @now)
        report['toolchain_catalog_rehearsal'] = result
        report['gaps'].concat(result.fetch('gaps').map { |gap| 'toolchain:' + gap })
        order = []
      end
      if @rotation&.metro_planning?
        rehearse_metro_planning(report, source, inventory, http, age_cutoff, interrupted) { checkpoint(report, http) }
        order = []
      end
      if @toolchain_catalog_only
        catalog = report.fetch('catalogs').fetch('toolchain')
        baseline = AssessmentToolchainCatalog.check_live_baseline(source, http, catalog, now: @now)
        report['toolchain_catalog_only'] = baseline
        historical_gaps = []
        if @toolchain_historical_build
          observation = AssessmentToolchainCatalog.check_historical_build(http, catalog, @toolchain_historical_build)
          report['toolchain_historical_build'] = observation
          historical_gaps = observation.fetch('gaps')
          if @toolchain_archive_proof
            archive = AssessmentToolchainBinding.prove_development_archive(http, observation, local_file: @toolchain_archive_proof['file'])
            report['toolchain_archive_proof'] = archive
            historical_gaps |= archive.fetch('gaps')
          end
        end
        gaps = catalog.fetch('gaps') | baseline.fetch('gaps') | historical_gaps
        if gaps.any? { |gap| gap.match?(/\Aprovider_(?:network_failure|rate_limit_backoff|retry_after_active|http_(?:429|5\d\d))\z/) }
          report.merge!('state' => 'incomplete', 'operation_state' => 'assessment_paused_for_provider', 'gaps' => gaps)
          return report
        end
        report['gaps'].concat((baseline.fetch('gaps') | historical_gaps).map { |gap| 'toolchain:' + gap })
        order = []
      end
      if @rotation&.toolchain_upstream
        result = @rotation.toolchain_upstream.rehearse(source, http, report.fetch('catalogs').fetch('toolchain'), now: @now)
        report['toolchain_rotation_upstream'] = result
        report['gaps'].concat(result.fetch('gaps').map { |gap| 'toolchain:' + gap })
        order = []
      end
      if @rotation&.metro_upstream
        rehearsal = @rotation.metro_upstream
        result = rehearsal.rehearse(source, http, inventory, policy, @output, @metro_verifier, now: @now)
        report['metro_rotation_upstream'] = result
        report.fetch('assessments') << rehearsal.assessment(result)
        report['last_component'] = 'metro'
        order = []
      end
      if (history = @rotation&.swift_upstream)
        result = history.collect(source, http, inventory, now: @now)
        report[history.report_key] = result
        row = history.assessment(result)
        report.fetch('assessments') << row
        report['last_component'] = history.component
        if @clocks_paired && result['state'] == 'complete'
          assess_historical_clocks(history, result, report, row, source, http, deadline, age_cutoff, interrupted)
        end
        order = []
      end
      if (history = @rotation&.toolchain_stable_history)
        result = history.collect(http, inventory, now: @now)
        report[history.report_key] = result
        report['gaps'].concat(result.fetch('gaps').map { |gap| 'toolchain:' + gap })
        order = []
      end
      if @toolchain_history
        result = AssessmentToolchainHistory.collect(source, http, now: @now)
        report['toolchain_historical_interval'] = result
        report.fetch('catalogs')['toolchain'] = AssessmentToolchainHistory.catalog(result)
        if result.fetch('gaps').any? { |gap| gap.match?(/\Aprovider_(?:network_failure|rate_limit_backoff|http_(?:429|5\d\d))\z/) }
          report.merge!('state' => 'incomplete', 'operation_state' => 'assessment_paused_for_provider', 'gaps' => result.fetch('gaps'))
          return report
        end
        order = []
      end
      if @metro_history
        if @metro_candidate_planning
          result = AssessmentMetroCandidateCompatibility.rehearse(http, inventory, now: @now)
          report['metro_candidate_planning'] = result
          report.fetch('catalogs')['metro'] = AssessmentMetroCandidateCompatibility.catalog(result)
        elsif @metro_exact_pair
          result = AssessmentMetroExactPair.collect(http, inventory, now: @now)
          report['metro_exact_pair'] = result
          report.fetch('catalogs')['metro'] = AssessmentMetroExactPair.catalog(result)
        else
          result = AssessmentMetroHistory.collect(http, inventory, now: @now, mobi: @metro_mobi)
          report['metro_historical_interval'] = result
          report.fetch('catalogs')['metro'] = AssessmentMetroHistory.catalog(result)
        end
        if result.fetch('gaps').any? { |gap| gap.match?(AssessmentMetroExactPair::RETRYABLE) }
          report.merge!('state' => 'incomplete', 'operation_state' => 'assessment_paused_for_provider', 'gaps' => result.fetch('gaps'))
          return report
        end
        order = []
      end
      if plan
        assess_set(report, source, store, http, deadline, age_cutoff, interrupted)
        order = []
      end
      if @bundler_input
        assess_bundler(report, source, pins.fetch(AssessmentBundler::COMPONENT), http, deadline, interrupted)
        order = []
      end
      if @maven
        assess_maven(report, source, http, deadline, age_cutoff, interrupted)
        order = []
      end
      if @actions
        assess_actions(report, source, http, deadline, interrupted, inventory)
        order = []
      end
      # Newest eligible supported leads first; every other version stays visible
      # as budget-deferred, never silently passed or dropped from the packet.
      order.each do |name|
        catalog = report.fetch('catalogs').fetch(name)
        releases = catalog.fetch('releases')
        if name == 'toolchain' && @version &&
           (development = AssessmentToolchainPrereleases.release_for(catalog['prerelease_eligibility'], @version))
          eligibility = AssessmentToolchainPrereleases.assess(catalog.fetch('prerelease_eligibility'), development)
          report['assessments'] << { 'component' => name, 'baseline' => pins[name], 'release' => development,
            'stages' => { 'upstream' => { 'state' => 'incomplete', 'gaps' => eligibility.fetch('gaps'), 'prerelease_eligibility' => eligibility } },
            'decision' => AssessmentToolchainPrereleases.decision(eligibility), 'adoption_authorized' => false }
          next
        end
        if @version
          releases = releases.select { |release| release.fetch('version') == @version }
          report['gaps'] << "#{name}:#{@version}:requested_release_not_in_catalog" if releases.empty?
        end
        releases.reverse_each do |release|
          age_eligible = release['published_at'] && Time.iso8601(release['published_at']) <= age_cutoff
          row = { 'component' => name, 'baseline' => pins[name], 'release' => release.reject { |key, _| key == 'notes' },
            'age_eligible' => age_eligible, 'stages' => {}, 'adoption_authorized' => false }
          report['assessments'] << row
          if name == 'kotlin' && AssessmentCatalog.kotlin_age_deferred?(release, age_cutoff)
            row['decision'] = { 'recommendation' => 'defer', 'reason' => 'release_age_blocked', 'adoption_authorized' => false }
            next
          end
          unless Array(release['gaps']).empty?
            row['decision'] = { 'recommendation' => 'incomplete', 'reason' => 'official_release_metadata_missing', 'gaps' => release['gaps'], 'adoption_authorized' => false }
            next
          end
          if !age_eligible || qualified >= 1 || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
            row['decision'] = { 'recommendation' => 'defer', 'reason' => !age_eligible ? 'release_age_blocked' : 'candidate_budget_deferred', 'adoption_authorized' => false }
            next
          end
          if @rotation && @kotlin_pair && [name, pins[name], release['version']] != %w[kotlin 2.5.0-RC 2.5.0]
            raise Failure, 'Controlled rotation did not select the retained Kotlin pair'
          end
          if @rotation && @swift_resolver && !ReleaseWatch::SWIFT_PACKAGES.key?(name)
            raise Failure, 'Controlled Swift rotation did not select a Swift component'
          end
          gate = plan_metro_pair(pins, { name => release.fetch('version') }, http)
          if gate && block_metro_pair?(row, gate, report)
            checkpoint(report, http)
            next
          end
          @live_continuation&.candidate!(row)
          qualified += 1
          row['assessment_started'] = true
          report['last_component'] = name
          interval = collect_member(row, source, name, catalog, release, http, age_cutoff)
          if (@live_candidate_rehearsal || @metro_pair) && row.dig('stages', 'upstream', 'state') != 'complete'
            row['decision'] = { 'recommendation' => 'incomplete', 'reason' => 'live_candidate_upstream_incomplete',
              'gaps' => row.fetch('stages').fetch('upstream').fetch('gaps'), 'adoption_authorized' => false }
            checkpoint(report, http)
            next
          end
          execute_candidate(report, row, source, store, http, deadline, interrupted, age_eligible) do
            if @swift_mobile
              selection = @swift_mobile.fetch('selection')
              unless name == @swift_mobile.fetch('component') &&
                     [pins[name], release['version'], interval['candidate_commit']] == selection.values_at('baseline', 'version', 'revision')
                raise Failure, 'Controlled rotation did not select the retained Swift revision'
              end
            elsif @swift_resolver && ReleaseWatch::SWIFT_PACKAGES.key?(name)
              resolve_swift(report, row, source, http, interval, deadline, lock_path)
            end
            edits = AssessmentPatch.prepare(source, name, pins[name], release, interval, http: http, swift_lock: @swift_lock)
            leads = interval['provider_filter_leads']
            [edits, leads && leads['state'] != 'not_requested' ? leads.fetch('targets', []) : nil]
          end
          checkpoint(report, http)
        end
      end
      # This independent development sample uses only the capacity left after
      # the selected candidate, including its paired security evidence.
      compiler_sample&.call unless @live_candidate_rehearsal ||
        @rotation && (@kotlin_pair || @rotation.toolchain_upstream || @rotation.metro_upstream || @rotation.official_history)
      source.verify!
      raise Failure, 'Source Git identity changed during assessment' unless source.git_identity == report['git']
      report['coverage'] = { 'components' => repositories.keys.sort, 'release_channels' => %w[stable prerelease],
        'catalog_source' => 'official_github_releases_tags_and_selected_maven_metadata', 'outside_scope' => %w[unpublished_nightlies additional_dependency_families],
        'qualification_limit' => 1, 'adoption_readiness' => 'per_candidate_exact_packet_only' }
      report['coverage']['outside_scope'] << 'unselected_declared_components' if @component || @candidate_set
      if @kotlin_pair
        report['coverage']['catalog_source'] = 'official_selected_tags_and_paired_maven_listings'
        report['coverage']['outside_scope'] << 'other_kotlin_publications'
      end
      if @bundler_input
        report['coverage'].merge!('components' => [AssessmentBundler::COMPONENT], 'release_channels' => [],
          'catalog_source' => 'offline_bundler_input', 'adoption_readiness' => 'requires_official_release_and_security_evidence')
      end
      if @maven
        report['coverage'].merge!('components' => [@maven.coordinate], 'release_channels' => [],
          'catalog_source' => 'controlled_maven_fixture', 'adoption_readiness' => 'controlled_evidence_only',
          'live_provider_requests' => 0)
      end
      if @rotation
        report['coverage'].merge!('catalog_source' => 'controlled_default_rotation_fixture', 'adoption_readiness' => 'controlled_evidence_only')
        report['coverage']['live_provider_requests'] = 0 unless @kotlin_pair || @rotation.official_history
      end
      if @toolchain_catalog
        report['coverage'].merge!('catalog_source' => AssessmentToolchainCatalog::MODE, 'qualification_limit' => 0)
      end
      if @toolchain_catalog_only
        report['coverage'].merge!('catalog_source' => 'official_toolchain_release_pages_tags_and_maven_listing',
          'qualification_limit' => 0, 'adoption_readiness' => 'catalog_evidence_only')
      end
      if @official_catalogs
        report['coverage'].merge!('catalog_source' => 'official_release_pages_scoped_tag_refs_and_maven_listings',
          'qualification_limit' => 0, 'adoption_readiness' => 'catalog_evidence_only')
      end
      if @rotation&.toolchain_upstream
        report['coverage'].merge!('qualification_limit' => 0, 'adoption_readiness' => 'historical_toolchain_upstream_only')
      end
      if @rotation&.metro_upstream
        report['coverage'].merge!('qualification_limit' => 0, 'adoption_readiness' => 'historical_metro_upstream_only',
          'live_provider_requests' => 0)
      end
      if @rotation&.metro_planning?
        report['coverage'].merge!('qualification_limit' => 0, 'adoption_readiness' => METRO_PLANNING_READINESS)
      end
      if (history = @rotation&.swift_upstream)
        report['coverage'].merge!('qualification_limit' => 0, 'adoption_readiness' => history.readiness)
        report['coverage']['qualification_limit'] = 1 if @clocks_paired
      end
      if @rotation&.toolchain_stable_history
        report['coverage'].merge!('qualification_limit' => 0, 'adoption_readiness' => 'historical_toolchain_stable_notes_only')
      end
      if @toolchain_history
        report['coverage'].merge!('components' => ['toolchain'], 'release_channels' => ['stable'],
          'catalog_source' => 'official_exact_pinned_toolchain_tags', 'qualification_limit' => 0,
          'adoption_readiness' => 'historical_publication_and_source_only')
      end
      if @metro_history
        report['coverage'].merge!('components' => ['metro'], 'release_channels' => ['stable'],
          'catalog_source' => 'official_exact_pinned_metro_releases_tags_and_maven', 'qualification_limit' => 0,
          'adoption_readiness' => @metro_mobi ? 'historical_archives_and_retained_mobi_qualification_only' : 'historical_publication_source_and_compatibility_only')
      end
      if @metro_exact_pair
        report['coverage']['adoption_readiness'] = 'historical_exact_publisher_compatibility_only'
      end
      if @metro_candidate_planning
        report['coverage']['adoption_readiness'] = 'historical_publisher_range_planning_only'
      end
      if @actions
        report['coverage'].merge!('components' => [@actions.action], 'release_channels' => [],
          'catalog_source' => 'controlled_actions_fixture', 'adoption_readiness' => 'controlled_evidence_only',
          'live_provider_requests' => 0)
      end
      report['catalogs'].each { |name, catalog| catalog['gaps'].each { |gap| report['gaps'] << name + ':' + gap } }
      if @version && (requested = report['assessments'].first) && !requested['assessment_started']
        report['gaps'] << "#{@component}:#{@version}:#{requested.fetch('decision').fetch('reason')}"
      end
      report['assessments'].each do |row|
        if row.dig('decision', 'reason') == 'official_release_metadata_missing' && !row['assessment_started']
          report['gaps'] << row['component'] + ':' + row['release']['version'] + ':official_release_metadata_missing'
        end
      end
      started = report['assessments'].select { |row| row['assessment_started'] }
      started.each do |row|
        row['stages'].each do |stage, result|
          next if result['state'] == 'complete'
          report['gaps'] << row['component'] + ':' + row['release']['version'] + ':' + stage
        end
      end
      report['gaps'] = report['gaps'].uniq.sort
      report['state'] = report['gaps'].empty? ? 'complete' : 'incomplete'
      # A recorded run is useful evidence even when blocked. It cannot close the
      # operational prerequisite while implemented coverage still has gaps.
      report['assessment_prerequisite_complete'] = !@rotation && @component.nil? && @candidate_set.nil? && report['state'] == 'complete' && !started.empty?
      next_descriptor = report.dig('catalogs', 'kotlin', 'tag_inventory', 'blocked_build_group',
        'build_channel_coverage', 'descriptor_selection', 'next_after') || descriptor_after
      next_cursor = { 'last_component' => report['last_component'] }
      next_cursor['kotlin_build_descriptor_after'] = next_descriptor if next_descriptor
      observation = {
        'assessment_state' => report['state'], 'selection_cursor' => next_cursor,
        'catalogs' => report['catalogs'].transform_values { |catalog| catalog.slice('state', 'baseline', 'gaps').merge('versions' => catalog['releases'].map { |release| release.slice('version', 'channel') }) },
        'decisions' => report['assessments'].map { |row| [row['component'], row.dig('release', 'version'), row['decision']] }
      }
      field = AssessmentAdoptedMetro::FIELD
      if history_suffix.empty? && !ENV['MOBI_WATCH_SCOPE'].to_s.empty?
        status, receipts = AssessmentAdoptedMetro.refresh(http, inventory.fetch('baseline').fetch('metro'),
          prior&.dig('observation', field, 'receipts'), now: [@now, Time.now.utc].max,
          max_age: policy.fetch('release_evidence_max_age_hours') * 3600)
        report[field] = status
        observation[field] = { 'status' => status, 'receipts' => receipts }
      end
      snapshot = Watch.snapshot(scope, observation, now: @now)
      report['notification'] = Watch.compare(watch_semantics(snapshot), watch_semantics(prior), continuity: continuity)
      report['operation_state'] = 'assessment_packet_recorded'
      report.delete('resume_phase')
      queue = MaintenanceQueue.build(source, inventory: inventory, report: report)
      queue_path = File.join(@output, 'queue.json')
      RunStore.atomic(queue_path, queue)
      report['review_queue'] = { 'file' => 'queue.json', 'sha256' => Maintenance.file_sha(queue_path) }
      snapshot_path = File.join(@output, 'snapshot.json')
      RunStore.atomic(snapshot_path, snapshot)
      if report[field]
        report['adopted_metro_snapshot'] = { 'sha256' => Maintenance.file_sha(snapshot_path),
          'observed_at' => [@now, Time.now.utc].max.iso8601 }
      end
      RunStore.atomic(history_path, snapshot)
      checkpoint(report, http, queue: queue)
      AssessmentPublicationChecksumCache.new(@root, policy_sha256: report.fetch('policy_sha256')).remember(@output, report)
      AssessmentArchiveJarCache.new(@root, policy_sha256: report.fetch('policy_sha256'),
        max_age_seconds: policy.fetch('release_evidence_max_age_hours') * 3600).remember_assessment(@output, report)
      report
    rescue AssessmentMetroGate::ProviderInterrupted, AssessmentSwiftHistory::ProviderInterrupted,
           AssessmentToolchainStableHistory::ProviderInterrupted, AssessmentToolchainIntervalNotes::ProviderInterrupted,
           AssessmentMetroCandidateCompatibility::ProviderInterrupted => error
      report.merge!('state' => 'incomplete', 'operation_state' => 'assessment_paused_for_provider', 'gaps' => [error.message])
    rescue AssessmentSwiftSecurity::ProviderInterrupted => error
      row = report.fetch('assessments').find { |entry| entry['assessment_started'] }
      row.fetch('stages')['security'] = { 'state' => 'incomplete', 'gaps' => [error.message] }
      row['stages']['security']['provider_phases'] = error.phases if error.phases
      row['stages']['qualification'] = error.qualification if error.qualification
      row['decision'] = { 'recommendation' => 'incomplete', 'reason' => 'security_provider_paused',
        'gaps' => [error.message], 'adoption_authorized' => false }
      report.merge!('state' => 'incomplete', 'operation_state' => 'assessment_paused_for_provider', 'gaps' => [error.message])
    rescue StandardError, Interrupt => error
      if report
        report['state'] = 'incomplete'
        report['operation_state'] = 'assessment_operation_failed'
        report['gaps'] << 'operation_' + error.class.name
        report['assessments'].each do |row|
          row['decision'] ||= { 'recommendation' => 'incomplete', 'reason' => 'assessment_operation_failed', 'adoption_authorized' => false }
        end
      end
      raise
    ensure
      checkpoint(report, http, queue: queue) if report && http && @output
    end

    def collect_catalog(http, name, repository, pin, descriptor_after, &sample)
      return { 'state' => 'incomplete', 'repository' => repository, 'releases' => [], 'gaps' => ['current_declaration_missing_or_ambiguous'] } unless pin

      return @metro_pair.catalog(pin, now: @now, max_age: @metro_catalog_max_age) if @metro_pair

      if @official_catalogs
        return AssessmentOfficialCatalogRotation.collect(http, name, repository, pin, @official_catalog_scope, now: @now)
      end
      if @kotlin_pair && name == 'kotlin'
        return AssessmentCatalog.kotlin_rehearsal_catalog(http, pin, '2.5.0', commits: @kotlin_pair.fetch('commits'), now: @now)
      end
      if @rotation&.metro_planning? && name == 'kotlin'
        return AssessmentCatalog.kotlin_rehearsal_catalog(http, pin, '2.5.0', commits: METRO_PLANNING_KOTLIN_COMMITS, now: @now)
      end
      if name == 'toolchain'
        release_scope = !@rotation && !@toolchain_catalog_only || @rotation&.toolchain_upstream&.prerelease_controls
        return AssessmentToolchainCatalog.collect(http, pin, now: @now, catalog_only: !!@toolchain_catalog_only,
          interval_notes: release_scope, prerelease_eligibility: release_scope, verify_source_refs: @live_candidate_rehearsal)
      end

      catalog = AssessmentCatalog.collect(http, repository, pin, now: @now, verify_source_refs: @live_candidate_rehearsal)
      coordinates = if name == 'metro' && !@rotation&.metro_upstream
                      %w[dev.zacsweers.metro:runtime dev.zacsweers.metro:compiler]
                    else
                      []
                    end
      AssessmentCatalog.channels(http, repository, pin, catalog, maven: coordinates, kotlin_tuple: name == 'kotlin',
        kotlin_descriptor_after: descriptor_after, now: @now, &sample)
    end

    def collect_member(row, source, name, catalog, release, http, age_cutoff, replay: false)
      if name == 'toolchain' && (prereleases = catalog['prerelease_eligibility'])
        eligibility = AssessmentToolchainPrereleases.assess(prereleases, release)
        if eligibility['state'] != 'complete'
          row['stages'].merge!('upstream' => { 'state' => 'incomplete', 'gaps' => eligibility.fetch('gaps'),
            'prerelease_eligibility' => eligibility }, 'impact' => { 'state' => 'incomplete', 'gaps' => ['toolchain_release_eligibility_blocked'] })
          return
        end
      end
      if name == 'toolchain' && (inventory = catalog['notes_inventory'])
        notes = AssessmentToolchainIntervalNotes.assess(http, inventory, row.fetch('baseline'), release.fetch('version'))
        if notes['state'] != 'complete'
          row['stages'].merge!('upstream' => { 'state' => 'incomplete', 'gaps' => notes.fetch('gaps'), 'notes_interval' => notes },
            'impact' => { 'state' => 'incomplete', 'gaps' => ['toolchain_interval_notes_blocked'] })
          row['stages'].fetch('upstream')['prerelease_eligibility'] = eligibility if eligibility
          return
        end
      end
      source_diff = if @metro_pair
                      @metro_pair.method(:interval)
                    elsif @live_continuation
                      @live_continuation.method(:interval)
                    elsif @kotlin_pair
                      lambda do |repository, before, after, seconds:|
                        if repository != AssessmentReleaseNames::REPOSITORY || [before, after] != @kotlin_pair.fetch('commits') || seconds <= 0
                          raise Failure, 'Retained Kotlin rehearsal source interval cannot be reused'
                        end

                        @kotlin_interval.merge('retained_interval_sha256' => @kotlin_pair.fetch('interval_sha256'))
                      end
                    elsif @rotation&.metro_planning?
                      nil
                    elsif @rotation
                      ->(*, **) { raise Failure, 'controlled_fixture_source_diff_unavailable' }
                    else
                      AssessmentGit.method(:collect)
                    end
      interval = AssessmentCatalog.interval(http, catalog['repository'], catalog['baseline_tag'] || row['baseline'], release,
        baseline_identity: catalog['baseline_source_identity'], git_fallback: source_diff)
      authorities = if %w[kotlin toolchain].include?(name)
        AssessmentAuthorities.collect(http, baseline_published: catalog['baseline_published_at'], candidate_published: release['published_at'])
      else
        { 'state' => 'complete', 'role' => 'not_a_swift_export_owner_update', 'gaps' => [] }
      end
      authority_file = 'authorities-' + name + '-' + release['version'] + '.json'
      interval_file = 'interval-' + name + '-' + release['version'] + '.json'
      authority_reference = member_evidence(authority_file, authorities, replay: replay)
      interval_reference = member_evidence(interval_file, interval, replay: replay)
      publication_coverage = if name == 'kotlin'
        AssessmentCatalog.kotlin_publication_coverage(catalog, release, age_cutoff: age_cutoff)
      end
      catalog_gaps = publication_coverage ? publication_coverage.fetch('gaps') : catalog.fetch('gaps')
      row['stages']['upstream'] = { 'state' => interval['state'] == 'collected' && catalog['state'] == 'collected' &&
          catalog_gaps.empty? && authorities['state'] == 'complete' ? 'complete' : 'incomplete',
        'interval_reference' => interval_reference, 'authorities_reference' => authority_reference,
        'baseline_commit' => interval['baseline_commit'], 'candidate_commit' => interval['candidate_commit'], 'gaps' => catalog_gaps + interval['gaps'] + authorities['gaps'], 'authorities' => authorities.reject { |key, _| %w[primary_document supporting_sample].include?(key) } }
      row['stages']['upstream']['publication_coverage'] = publication_coverage if publication_coverage
      upstream = row['stages'].fetch('upstream')
      upstream['notes_interval'] = notes if notes
      upstream['prerelease_eligibility'] = eligibility if eligibility
      if name == 'metro' && (!@rotation || @rotation.metro_planning?) && upstream['state'] == 'complete'
        releases = AssessmentMetroGate.endpoints(catalog, release.fetch('version'), release, interval)
        gate = AssessmentMetroGate.assess(http, releases, @output, @metro_verifier, policy: @metro_policy)
        upstream['metro_gate'] = gate
        upstream['state'] = gate.fetch('state')
        upstream.fetch('gaps').concat(gate.fetch('gaps'))
      end
      row['stages']['impact'] = AssessmentImpact.analyze(@root, source, name, interval)
      interval
    end

    def member_evidence(file, data, replay:)
      path = File.join(@output, file)
      if replay
        unless JSON.parse(DependencyPatch.input(path)) == data
          raise Failure, 'Controlled Metro planning member evidence changed'
        end
      else
        RunStore.atomic(path, data)
      end
      { 'file' => file, 'sha256' => Maintenance.file_sha(path) }
    end

    def execute_candidate(report, row, source, store, http, deadline, interrupted, age_eligible)
      upstream = row.fetch('stages').fetch('upstream')
      eligibility = upstream['prerelease_eligibility'] || upstream.dig('members', 'toolchain', 'prerelease_eligibility')
      if eligibility && (decision = AssessmentToolchainPrereleases.decision(eligibility))
        row['decision'] = decision
        return
      end
      notes = upstream['notes_interval'] || upstream.dig('members', 'toolchain', 'notes_interval')
      if notes && (decision = AssessmentToolchainIntervalNotes.decision(notes))
        row['decision'] = decision
        return
      end
      metro = upstream['metro_gate'] || upstream.dig('members', 'metro', 'metro_gate')
      if metro && (decision = AssessmentMetroGate.decision(metro))
        row['decision'] = decision
        return
      end
      row['stages']['constraints'] = { 'state' => 'complete', 'source' => 'maintenance-policy.json',
        'sha256' => report.fetch('policy_sha256'), 'gaps' => [] }
      begin
        edits, targets = yield
        row['patch_sha256'] = Maintenance.digest(edits)
        @swift_evidence&.validate_patch!(edits)
        if @metro_pair && @metro_pair.row.fetch('patch_sha256') != row['patch_sha256']
          raise Failure, 'Metro pair replay patch differs from the qualified bytes'
        end
        if @kotlin_pair && @kotlin_pair.fetch('patch_sha256') != row['patch_sha256']
          raise Failure, 'Kotlin rehearsal candidate patch differs from retained evidence'
        end
        if @swift_mobile && @swift_mobile.fetch('patch_sha256') != row['patch_sha256']
          raise Failure, 'Swift mobile patch differs from the retained Xcode resolution'
        end
        row['patch_file'] = "candidate-patch-#{row.fetch('component')}-#{row.dig('release', 'version')}.json"
        qualification, security, cleanup = qualify(report, row, edits, store, source, http, deadline,
          interrupted: interrupted, provider_targets: targets)
        row['stages'].merge!('qualification' => qualification, 'security' => security, 'cleanup' => cleanup)
        impact = row['stages'].fetch('impact')
        row['stages']['impact'] = if impact['members']
          impact.merge('members' => impact.fetch('members').transform_values { |member| AssessmentServices.relate(member, security) })
        else
          AssessmentServices.relate(impact, security)
        end
        row['stages']['evidence'] = AssessmentBundle.export(@root, @output, qualification, security: security)
        exposure = AssessmentExposure.review(source, @output, row, edits, files: row.dig('stages', 'evidence', 'files'), retained: false)
        security['exposure_review'] = exposure if exposure
      rescue Failure => error
        row['stages']['qualification'] = { 'state' => 'incomplete', 'reason' => error.message }
        row['stages']['security'] = { 'state' => 'incomplete', 'gaps' => ['selected_graph_pair_unavailable'] }
        row['stages']['cleanup'] = { 'state' => 'incomplete', 'reason' => 'qualification_cleanup_unconfirmed' }
        row['stages']['evidence'] = { 'state' => 'incomplete', 'files' => {}, 'bytes' => 0 }
      end
      review_exclusions(row)
      source.verify!
      row['decision'] = AssessmentDecision.evaluate(row['stages'], age_eligible: age_eligible, source_verified: true,
        channel: row.dig('release', 'channel'))
      row['next_slices'] = AssessmentDecision.next_slices(row)
      if @live_candidate_rehearsal || exact_official_swift?
        security = row.dig('stages', 'security')
        findings = security.fetch('blocking_findings', [])
        blockers = row.fetch('decision').fetch('missing_stages') + security.fetch('gaps', [])
        blockers << 'security_decision_required' if AssessmentExposure.blocking?(security)
        row['assessment_followups'] = AssessmentFollowups.recommendation(row.fetch('decision'), blockers.uniq).merge(
          'publisher_capacity' => security.dig('paired_publisher_followup', 'capacity'),
          'finding_followups' => AssessmentFollowups.dispositions(findings),
          'gradle_accessors' => security['gradle_accessor_followup'])
      end
    end

    def review_exclusions(row)
      security = row.dig('stages', 'security')
      plans = AssessmentExclusionChecks.plans(security.fetch('blocking_findings', []))
      return if plans.empty?

      security['exclusion_review'] = AssessmentExclusionChecks.evaluate(plans, exclusion_phase_inputs(row), security['gradle_accessor_followup'])
    end

    def exclusion_phase_inputs(row)
      AssessmentExclusionChecks.phase_inputs(@output, row)
    end

    def plan_metro_pair(baseline, changes, http, document: nil)
      return if (@rotation && !document) || !AssessmentCandidatePlan.changes_metro_pair?(baseline, changes)

      document ||= AssessmentMetroCandidateCompatibility.latest(http, cutoff: @now)
      AssessmentCandidatePlan.plan_pair(baseline, changes, document).fetch('metro_compatibility')
    end

    def block_metro_pair?(row, gate, report)
      row.fetch('stages')['metro_compatibility'] = gate
      decision = AssessmentMetroCandidateCompatibility.decision(gate)
      return false unless decision

      row['decision'] = decision
      report.fetch('gaps').concat(gate.fetch('gaps').map { |gap| "#{row.fetch('component')}:#{gap}" })
      true
    end

    def set_releases(report, requested, blocked, age_cutoff)
      requested.filter_map do |name, version|
        catalog = report.fetch('catalogs').fetch(name)
        release = catalog.fetch('releases').find { |entry| entry.fetch('version') == version }
        if !release
          reason = if name == 'toolchain' && AssessmentToolchainPrereleases.development?(catalog['prerelease_eligibility'], version)
            AssessmentToolchainPrereleases::DEVELOPMENT_ONLY
          else
            'requested_release_not_in_catalog'
          end
          blocked << "#{name}:#{version}:#{reason}"
        elsif (name == 'kotlin' && AssessmentCatalog.kotlin_age_deferred?(release, age_cutoff)) ||
              !release['published_at'] || Time.iso8601(release['published_at']) > age_cutoff
          blocked << "#{name}:#{version}:release_age_blocked"
        elsif !Array(release['gaps']).empty?
          blocked.concat(release.fetch('gaps').map { |gap| "#{name}:#{version}:#{gap}" })
        end
        [name, release] if release
      end.to_h
    end

    def assess_set(report, source, store, http, deadline, age_cutoff, interrupted)
      plan = report.fetch('candidate_plan')
      blocked = plan.fetch('blockers').dup
      requested = blocked.empty? ? @candidate_set : {}
      releases = set_releases(report, requested, blocked, age_cutoff)
      row = { 'component' => 'coupled', 'baseline' => plan.fetch('baseline'),
        'release' => { 'version' => Maintenance.digest(@candidate_set), 'channel' => releases.values.any? { |r| r['channel'] == 'prerelease' } ? 'prerelease' : 'stable' },
        'members' => @candidate_set, 'stages' => {}, 'adoption_authorized' => false }
      report.fetch('assessments') << row
      unless blocked.empty?
        row['decision'] = { 'recommendation' => 'incomplete', 'reason' => 'candidate_set_blocked', 'gaps' => blocked, 'adoption_authorized' => false }
        report.fetch('gaps').concat(blocked)
        return
      end

      if (gate = plan_metro_pair(plan.fetch('baseline'), @candidate_set, http))
        report['candidate_plan'] = AssessmentCandidatePlan.bind_metro_compatibility(plan, gate)
        return if block_metro_pair?(row, gate, report)
      end

      row['assessment_started'] = true
      entries = collect_set_members(row, report, source, plan, releases, http, age_cutoff)
      execute_candidate(report, row, source, store, http, deadline, interrupted, true) do
        [AssessmentCandidatePlan.prepare(source, entries, http: http), entries.dig('kotlin', 'interval', 'provider_filter_leads', 'targets')]
      end
    end

    def collect_set_members(row, report, source, plan, releases, http, age_cutoff, replay: false)
      entries = releases.to_h do |name, release|
        member = { 'baseline' => plan.fetch('baseline').fetch(name), 'release' => release, 'stages' => {} }
        member['interval'] = collect_member(member, source, name, report.fetch('catalogs').fetch(name), release, http, age_cutoff, replay: replay)
        [name, member]
      end
      %w[upstream impact].each do |stage|
        members = entries.transform_values { |entry| entry.fetch('stages').fetch(stage) }
        gaps = members.flat_map { |name, evidence| Array(evidence['gaps']).map { |gap| "#{name}:#{gap}" } }
        row['stages'][stage] = { 'state' => members.values.all? { |entry| entry['state'] == 'complete' } ? 'complete' : 'incomplete',
          'members' => members, 'gaps' => gaps }
      end
      entries
    end

    def rehearse_metro_planning(report, source, inventory, http, age_cutoff, interrupted, replay: false, compatibility_http: http)
      compatibility = AssessmentMetroCandidateCompatibility
      baseline = inventory.fetch('baseline')
      catalogs = report.fetch('catalogs')
      unless baseline.values_at('metro', 'kotlin') == [compatibility::METRO, '2.5.0-RC'] &&
             catalogs.keys.sort == COMPONENTS.sort && catalogs.values.all? { |catalog| catalog['state'] == 'collected' }
        raise Failure, 'Metro planning rehearsal requires the RC baseline and all six catalogs'
      end

      document = compatibility.latest(compatibility_http, cutoff: Time.iso8601(compatibility::THROUGH))
      unless document['commit'] == compatibility::HISTORICAL_DOC
        raise Failure, 'Historical Metro compatibility document changed'
      end

      requested = { 'kotlin' => compatibility::KOTLIN, 'metro' => compatibility::BOUNDARY }
      plan = AssessmentCandidatePlan.build(inventory, requested)
      blockers = plan.fetch('blockers').dup
      releases = set_releases(report, requested, blockers, age_cutoff)
      raise Failure, 'Metro planning rehearsal requires both eligible catalog releases' unless blockers.empty?

      historical = { 'component' => 'kotlin', 'baseline' => baseline.fetch('kotlin'),
        'release' => releases.fetch('kotlin').except('notes'), 'stages' => {}, 'adoption_authorized' => false }
      retained_metro = plan_metro_pair(baseline, requested.slice('kotlin'), http, document: document)
      unless block_metro_pair?(historical, retained_metro, report) && retained_metro['gaps'] == ['metro_outside_publisher_range']
        raise Failure, 'Metro planning historical refusal control changed'
      end

      controlled = { 'component' => 'coupled', 'baseline' => plan.fetch('baseline'),
        'release' => { 'version' => Maintenance.digest(requested), 'channel' => 'stable' },
        'members' => requested, 'stages' => {}, 'adoption_authorized' => false }
      gate = plan_metro_pair(baseline, requested, http, document: document)
      raise Failure, 'Metro planning compatible control did not pass' if block_metro_pair?(controlled, gate, report)

      plan = AssessmentCandidatePlan.bind_metro_compatibility(plan, gate)
      capture = { 'state' => 'compatibility_captured', 'controlled_plan' => plan,
        'historical_pair' => retained_metro, 'patch_preparation' => 'outside_rehearsal_scope' }
      previous = interrupted&.dig('metro_planning_rotation')
      if previous && previous.except('state', 'gaps') != capture.except('state')
        raise Failure, 'Metro planning compatibility changed after checkpoint'
      end

      report['metro_planning_rotation'] = capture
      report.fetch('assessments').concat([historical, controlled])
      yield unless replay
      controlled['assessment_started'] = true
      collect = lambda do
        collect_set_members(controlled, report, source, plan, releases, http, age_cutoff, replay: replay)
      end
      replay ? collect.call : http.with_catalog_fixture(&collect)
      upstream = controlled.fetch('stages').fetch('upstream')
      controlled['decision'] = if upstream['state'] == 'complete'
        { 'recommendation' => 'defer', 'reason' => 'controlled_upstream_checks_passed_qualification_pending',
          'adoption_authorized' => false }
      else
        { 'recommendation' => 'incomplete', 'reason' => 'controlled_upstream_checks_incomplete',
          'gaps' => upstream.fetch('gaps'), 'adoption_authorized' => false }
      end
      report.fetch('gaps').concat(upstream.fetch('gaps'))
      capture.merge!('state' => upstream['state'], 'gaps' => upstream.fetch('gaps'))
    end

    def self.verify_metro_planning_rotation!(source, report, directory, rotation, policy)
      ledger = AssessmentMetroGate.budget(report, directory)
      compatibility = AssessmentMetroCandidateCompatibility
      official = ledger.fetch('receipts').reject { |receipt| receipt['transport'] == 'controlled_fixture' }
      unless official.any? && official.all? { |receipt| compatibility::HISTORY.official_receipt?(receipt) } &&
             report.dig('coverage', 'qualification_limit') == 0 &&
             report.dig('coverage', 'adoption_readiness') == METRO_PLANNING_READINESS &&
             report['selection_order'].sort == COMPONENTS.sort &&
             !report.key?('metro_verifier') && !report.key?('native_candidate')
        raise Failure, 'Metro planning rotation evidence scope changed'
      end

      now = Time.iso8601(report.fetch('created_at'))
      new(source.root, now: now).replay_metro_planning_rotation!(source, report, directory, rotation, policy, ledger)
    end

    def replay_metro_planning_rotation!(source, report, directory, rotation, policy, ledger)
      @rotation, @output, @metro_policy = rotation, directory, policy
      inventory = AssessmentInventory.capture(source)
      controlled, official = ledger.fetch('receipts').partition { |receipt| receipt['transport'] == 'controlled_fixture' }
      http = AssessmentToolchainCatalog::RetainedResponses.new(directory, ledger.merge('receipts' => controlled))
      compatibility_http = AssessmentToolchainCatalog::RetainedResponses.new(directory, ledger.merge('receipts' => official))
      repositories = ReleaseWatch::REPOSITORIES.reject { |key, _| key == 'skie' }.merge(
        ReleaseWatch::SWIFT_PACKAGES.transform_values { |value| 'pointfreeco/' + value })
      catalogs = repositories.to_h do |name, repository|
        [name, collect_catalog(http, name, repository, inventory.fetch('baseline')[name], nil)]
      end
      replay = { 'catalogs' => catalogs, 'assessments' => [], 'gaps' => [] }
      cutoff = @now - policy.fetch('minimum_release_age_days') * 86_400
      rehearse_metro_planning(replay, source, inventory, http, cutoff, nil, replay: true, compatibility_http: compatibility_http)
      unless http.replayed? && compatibility_http.replayed? &&
             report.slice('catalogs', 'assessments', 'metro_planning_rotation') == replay.except('gaps') &&
             (replay.fetch('gaps') - report.fetch('gaps')).empty?
        raise Failure, 'Metro planning rotation evidence does not replay'
      end
    end

    def assess_bundler(report, source, baseline, http, deadline, interrupted)
      name = AssessmentBundler::COMPONENT
      upstream = { 'state' => 'incomplete', 'gaps' => ['official_rubygems_provenance_unavailable'] }
      report.fetch('catalogs')[name] = upstream.merge('releases' => [], 'baseline' => baseline)
      row = { 'component' => name, 'baseline' => baseline, 'release' => { 'version' => @version, 'channel' => 'supplied_lock' },
        'age_eligible' => false, 'adoption_authorized' => false,
        'stages' => { 'upstream' => upstream, 'impact' => { 'state' => 'incomplete', 'changed_files' => [],
          'gaps' => ['official_source_interval_unavailable'] } } }
      report.fetch('assessments') << row
      unless Gem::Version.new(@version) > Gem::Version.new(baseline)
        row['decision'] = { 'recommendation' => 'incomplete', 'reason' => 'bundler_candidate_must_be_newer', 'adoption_authorized' => false }
        return
      end

      row['assessment_started'] = true
      execute_candidate(report, row, source, nil, http, deadline, interrupted, false) do
        [AssessmentBundler.prepare(source, @bundler_rows, @version, @bundler_input.fetch('lock')), nil]
      end
    end

    def assess_maven(report, source, http, deadline, age_cutoff, interrupted)
      baseline = @maven_declaration.fetch('version')
      catalog = @maven.discover(http, baseline, now: @now, cutoff: age_cutoff)
      report.fetch('catalogs')[AssessmentMaven::COMPONENT] = catalog
      selected = catalog.fetch('releases').reverse.find { |release| release.fetch('age_eligible') }
      unless selected
        report.fetch('gaps') << 'controlled_maven_no_age_eligible_candidate'
        return
      end

      row = { 'component' => AssessmentMaven::COMPONENT, 'coordinate' => @maven.coordinate,
        'baseline' => baseline, 'release' => selected, 'assessment_started' => true, 'age_eligible' => true,
        'adoption_authorized' => false, 'stages' => {
          'upstream' => { 'state' => 'incomplete', 'gaps' => ['official_publication_provenance_unavailable'] },
          'impact' => { 'state' => 'incomplete', 'changed_files' => [], 'gaps' => ['selected_app_impact_unavailable'] }
        } }
      report.fetch('assessments') << row
      execute_candidate(report, row, source, nil, http, deadline, interrupted, true) do
        artifacts = { 'baseline' => @maven.artifacts(http, baseline), 'candidate' => @maven.artifacts(http, selected.fetch('version')) }
        row['stages']['upstream']['fixture_verified_artifacts'] = artifacts
        row['stages']['security'] = @maven.advisories(http, artifacts)
        spec = { 'schema' => 1, 'source_sha256' => report.fetch('source_sha256'), 'manager' => 'regex', 'group' => @maven.coordinate,
          'targets' => { @maven.coordinate => { 'version' => selected.fetch('version') } } }
        [DependencyPatch.prepare(source, spec).fetch('edits'), nil]
      end
    end

    def assess_historical_clocks(history, result, report, row, source, http, deadline, age_cutoff, interrupted)
      version = row.fetch('release').fetch('version')
      blockers = []
      set_releases(report, { 'clocks' => version }, blockers, age_cutoff)
      unless blockers.empty? && report.fetch('catalogs').values.all? { |catalog| catalog['state'] == 'collected' }
        raise Failure, 'Historical Clocks paired qualification requires six collected catalogs and the eligible candidate'
      end

      binding, edits = history.qualification_inputs(source, result)
      if interrupted && interrupted['clocks_historical_native'] && interrupted['clocks_historical_native'] != binding
        raise Failure, 'Interrupted historical Clocks patch binding changed'
      end

      report['clocks_historical_native'] = binding
      row['stages']['impact'] = { 'state' => 'complete', 'changed_files' => edits.map { |edit| edit.fetch('path') },
        'scope' => 'exact_historical_clocks_manifest_and_lock_change', 'gaps' => [] }
      execute_candidate(report, row, source, nil, http, deadline, interrupted, true) { [edits, nil] }
    end

    def assess_actions(report, source, http, deadline, interrupted, inventory)
      declarations = inventory.fetch('dependency_occurrences').select do |row|
        row.values_at('manager', 'group', 'name') == [AssessmentActions::COMPONENT, AssessmentActions::COMPONENT, @actions.action]
      end
      unless declarations.map { |row| row.fetch('version') }.uniq == [@actions.baseline]
        raise Failure, 'Controlled Actions baseline must match every declared occurrence'
      end

      selected = { 'version' => @actions.candidate, 'channel' => 'controlled_fixture' }
      report.fetch('catalogs')[AssessmentActions::COMPONENT] = { 'state' => 'collected', 'scope' => 'controlled_actions_revisions',
        'baseline' => @actions.baseline, 'releases' => [selected], 'gaps' => [] }
      row = { 'component' => AssessmentActions::COMPONENT, 'action' => @actions.action, 'baseline' => @actions.baseline,
        'release' => selected, 'assessment_started' => true, 'adoption_authorized' => false, 'stages' => {
          'upstream' => { 'state' => 'incomplete', 'gaps' => ['official_action_release_unavailable'] },
          'impact' => { 'state' => 'incomplete', 'changed_files' => [], 'gaps' => ['hosted_action_behavior_unverified'] }
        } }
      report.fetch('assessments') << row
      execute_candidate(report, row, source, nil, http, deadline, interrupted, false) do
        row['stages']['upstream']['fixture_revisions'] = @actions.revisions(http)
        spec = { 'schema' => 1, 'source_sha256' => report.fetch('source_sha256'), 'manager' => AssessmentActions::COMPONENT,
          'group' => AssessmentActions::COMPONENT, 'targets' => { @actions.action => { 'version' => @actions.candidate } } }
        edits = DependencyPatch.prepare(source, spec).fetch('edits')
        row['stages']['impact']['local_workflows'] = edits.map { |edit| edit.fetch('path') }
        [edits, nil]
      end
    end

    def resolve_swift(report, row, source, http, interval, deadline, lock_path)
      selection = { 'identity' => ReleaseWatch::SWIFT_PACKAGES.fetch(row.fetch('component')), 'baseline' => row.fetch('baseline'),
        'version' => row.dig('release', 'version'), 'revision' => interval.fetch('candidate_commit') }
      if report['swift_resolution_candidate'] && report['swift_resolution_candidate'] != selection
        raise Failure, 'Interrupted Swift resolution candidate changed'
      end
      report['swift_resolution_candidate'] = selection
      report['resume_phase'] = 'swift_resolution_started'
      checkpoint(report, http)
      if @live_continuation&.swift?
        require_relative 'lib/assessment_swift_git'
        locator = File.join(@output, AssessmentSwiftResolver::FILE)
        report['swift_git'] = AssessmentSwiftGit.prepare(http, locator, @output, selection, owner: File.dirname(File.dirname(@output)))
        checkpoint(report, http)
      end
      lock, resolution = @swift_resolver.solve(source, selection, run_id: report.fetch('run_id'), deadline: deadline)
      if @swift_lock
        raise Failure, 'Retained Swift solver lock differs from resolved bytes' unless @swift_lock == lock
      else
        RunStore.atomic(lock_path, { 'content' => lock })
      end
      @swift_lock = lock
      report['swift_solver_lock'] = { 'sha256' => Maintenance.file_sha(lock_path) }
      row['stages']['swift_resolution'] = resolution
      checkpoint(report, http)
    end

    def build_http(evidence, policy, binding)
      catalog = @rotation if @kotlin_pair || @rotation&.official_history
      fixture = @swift_security || (@rotation unless catalog) || @maven || @actions
      fixture_sha = @swift_security&.transport_sha256 || fixture&.reference&.fetch('sha256')
      if (@toolchain_history || @toolchain_catalog_only) && ENV['MOBI_WATCH_GITHUB_TOKEN'].to_s.empty?
        raise Failure, 'Official Toolchain evidence requires the configured GitHub credential'
      end
      if @official_catalogs && !@official_catalog_capture && ENV['MOBI_WATCH_GITHUB_TOKEN'].to_s.empty?
        raise Failure, 'Official catalog evidence requires the configured GitHub credential'
      end
      if (@live_candidate_rehearsal || @metro_pair) && ENV['MOBI_WATCH_GITHUB_TOKEN'].to_s.empty?
        raise Failure, 'Live candidate evidence requires the configured GitHub credential'
      end
      if @metro_history && ENV['MOBI_WATCH_GITHUB_TOKEN'].to_s.empty?
        raise Failure, 'Official Metro evidence requires the configured GitHub credential'
      end
      if (history = @rotation&.official_history) && ENV['MOBI_WATCH_GITHUB_TOKEN'].to_s.empty?
        raise Failure, "Official #{history.label} evidence requires the configured GitHub credential"
      end
      http = nil
      transport = if @swift_security
                    ->(url, request = nil) { @swift_security.response(url, request, failures: http.failures) }
                  elsif @rotation&.metro_upstream
                    ->(url, request = nil) { @rotation.response(url, request, failures: http.failures) }
                  else
                    fixture&.method(:response)
                  end
      retained_provider = if @metro_pair
                            AssessmentRetainedProvider.new(@metro_pair.reference, policy_sha256: binding.fetch('policy_sha256'), reuse_metro_missing: true)
                          elsif @kotlin_publications
                            AssessmentRetainedProvider.new(@kotlin_publications, policy_sha256: binding.fetch('policy_sha256'))
                          elsif @swift_evidence
                            @swift_evidence.provider
                          end
      http = AssessmentHTTP.new(evidence, token: fixture ? nil : ENV['MOBI_WATCH_GITHUB_TOKEN'], retained_provider: retained_provider,
        transport: transport, fixture_sha256: fixture_sha,
        tag_transport: catalog ? nil : @rotation&.method(:tags), catalog_fixture: catalog,
        max_requests: AssessmentPublicationQueue::ASSESSMENT_REQUESTS, max_total_bytes: AssessmentPublicationQueue::ASSESSMENT_BYTES,
        seconds: assessment_seconds,
        checkpoint: File.join(evidence, 'provider-budget.json'), checkpoint_binding: binding,
        resume: !!(@resume_id || @live_candidate_from || @swift_evidence_retry),
        release_max_age: policy.fetch('release_evidence_max_age_hours') * 3600,
        advisory_max_age: policy.fetch('advisory_max_age_hours') * 3600)
    end

    def assessment_seconds
      if @kotlin_pair || @swift_mobile || @clocks_paired || @live_candidate_rehearsal || @metro_pair || exact_official_swift?
        AssessmentPublicationQueue::CHECKPOINTED_ASSESSMENT_SECONDS
      else
        AssessmentPublicationQueue::ASSESSMENT_SECONDS
      end
    end

    private :assessment_seconds, :build_http

    def exact_official_swift?
      @version && @swift_resolver && !@rotation && ReleaseWatch::SWIFT_PACKAGES.key?(@component)
    end

    def qualify(report, row, edits, store, source, http, deadline, interrupted:, provider_targets: nil)
      candidate = row.slice('component', 'release', 'patch_sha256', 'members')
      if interrupted && interrupted['native_candidate'] && interrupted['native_candidate'] != candidate
        raise Failure, 'Interrupted native candidate identity changed'
      end

      patch_path = File.join(@output, row.fetch('patch_file'))
      if (@kotlin_pair || @rotation || @actions || @swift_resolver || @live_candidate_rehearsal || @metro_pair) && interrupted && interrupted['native_candidate']
        saved = AssessmentPacket.candidate_patch!(source, @output, row)
        raise Failure, 'Interrupted native patch changed' unless saved == edits
      else
        RunStore.atomic(patch_path, edits)
      end
      report['resume_phase'] = 'qualification_started'
      report['native_candidate'] = candidate
      checkpoint(report, http)
      if @swift_security && !report['swift_checkout_providers']
        security = @swift_security.assess(http, source: source, row: row, edits: edits, resolver_input: @swift_resolver.reference)
        saved = interrupted&.fetch('assessments')&.find { |item| item['assessment_started'] }&.dig('stages', 'security')
        if saved&.fetch('controlled_checks', nil) == 'passed' && saved != security
          raise Failure, 'Interrupted Clocks security evidence changed'
        end

        row['stages']['security'] = security
        checkpoint(report, http)
      end
      if @rotation && @swift_resolver && !@swift_mobile && !@clocks_paired
        resolution = row.fetch('stages').fetch('swift_resolution')
        return [resolution.fetch('qualification'), { 'state' => 'incomplete', 'gaps' => ['controlled_swift_catalog_has_no_release_security_evidence'] },
          resolution.fetch('cleanup')]
      end
      store ||= RunStore.new(File.join(@root, '.maintenance', 'runs-release-assessment'))
      if @live_continuation&.swift? || exact_official_swift?
        resolution = row.fetch('stages').fetch('swift_resolution')
        seed = @swift_resolver.reference.merge('path' => File.join(@output, AssessmentSwiftResolver::FILE),
          'selection' => resolution.fetch('selection'), 'verify_all_pins' => true)
        native = AssessmentNativeCheckpoint.new(File.join(@output, 'native-checkpoint.json'), run_id: report.fetch('run_id'),
          checkpoint_baseline: true)
        return AssessmentQualification.run(@root, source, edits, store, deadline: deadline - FINAL_EVIDENCE_SECONDS, http: http,
          native_checkpoint: native, controlled_swift_seed: seed, official_swift: true, swift_evidence: @swift_evidence,
          retained_publications: @swift_evidence&.primary)
      end
      swift_binding = @swift_mobile || report['clocks_historical_native']
      native = AssessmentNativeCheckpoint.new(File.join(@output, 'native-checkpoint.json'), run_id: report.fetch('run_id'),
        checkpoint_baseline: !!(@kotlin_pair || @actions || swift_binding || @live_candidate_rehearsal || @metro_pair))
      deadline -= FINAL_EVIDENCE_SECONDS if @kotlin_pair || swift_binding || @live_candidate_rehearsal || @metro_pair
      if swift_binding
        seed = @swift_resolver.reference.merge('path' => File.join(@output, AssessmentSwiftResolver::FILE),
          'selection' => swift_binding.fetch('selection'))
        seed['build_maven_endpoint'] = @swift_mobile_build_maven if @swift_mobile_build_maven
        seed['verify_all_pins'] = true if @clocks_paired || @swift_security&.full_lock?
        qualification, retained_security, cleanup = AssessmentQualification.run(@root, source, edits, store, deadline: deadline, http: http,
          native_checkpoint: native, controlled_swift_seed: seed)
        if @clocks_paired && qualification['state'] == 'complete'
          retained_security = { 'state' => 'incomplete', 'gaps' => ['historical_clocks_advisory_reassessment_outside_scope'] }
        end
        if report['swift_checkout_providers'] && qualification['state'] == 'complete'
          row['stages'].merge!('qualification' => qualification, 'cleanup' => cleanup)
          checkpoint(report, http)
          selections = AssessmentSwiftProvider.qualification_selections(@root, source, edits, qualification)
          incomplete = selections.reject { |_phase, proof| proof['state'] == 'complete' }
          security = if incomplete.empty?
                       @swift_security.assess(http, source: source, row: row, edits: edits, resolver_input: @swift_resolver.reference, selections: selections)
                     else
                       { 'state' => 'incomplete', 'gaps' => incomplete.values.flat_map { |proof| proof.fetch('gaps') }.uniq.sort, 'swift_sources' => selections }
                     end
        end
        return [qualification, security || retained_security, cleanup]
      end
      return @rotation.qualify(source, row, edits, store, http: http, deadline: deadline, native_checkpoint: native) if @rotation && !@kotlin_pair

      if @bundler_input
        return AssessmentBundler.qualify(@root, source, edits, store, directory: @output, reference: @bundler_reference,
          deadline: deadline, native_checkpoint: native)
      end
      if @maven
        qualification, cleanup = @maven.qualify(source, edits, store, declaration: @maven_declaration,
          artifacts: row.dig('stages', 'upstream', 'fixture_verified_artifacts'), deadline: deadline, native_checkpoint: native)
        return [qualification, row.fetch('stages').fetch('security'), cleanup]
      end
      if @actions
        qualification, cleanup = @actions.qualify(source, edits, store, revisions: row.dig('stages', 'upstream', 'fixture_revisions'),
          deadline: deadline, native_checkpoint: native)
        return [qualification, { 'state' => 'incomplete', 'gaps' => ['official_action_security_unavailable'] }, cleanup]
      end
      @qualifier.call(@root, source, edits, store, deadline: deadline, http: http,
        provider_targets: provider_targets, native_checkpoint: native,
        **(@maven_cache_seed ? { maven_cache_seed: @maven_cache_seed } : {}),
        **(@live_candidate_rehearsal && !@http && !@metro_pair && !@kotlin_pair ? { prioritize_shared_publishers: true } : {}),
        **((publications = @metro_pair&.reference || @kotlin_publications) ? { retained_publications: publications } : {}))
    end

    def watch_semantics(snapshot)
      return unless snapshot

      field = AssessmentAdoptedMetro::FIELD
      observation = snapshot.fetch('observation').reject { |key, _| key == 'selection_cursor' || key == field }
      status = snapshot.dig('observation', field, 'status')
      observation[field] = status.except('checked_at', 'last_checked_at', 'receipt_state') if status
      snapshot.merge('observation' => observation)
    end

    def checkpoint(report, http, queue: nil)
      report['provider_evidence'] = http.receipts
      report['provider_requests'] = http.requests
      report['provider_charged_bytes'] = http.charged_bytes
      report['provider_failures'] = http.failures
      if @maven && report['operation_state'] == 'assessment_packet_recorded'
        row = report.fetch('assessments').find { |entry| entry['assessment_started'] }
        if row && row.dig('stages', 'qualification', 'state') == 'complete'
          report['controlled_apply'] = controlled_apply_scope(report, row)
        end
      end
      report['completion'] = AssessmentCompletion.build(report, components: COMPONENTS)
      report['packet_sha256'] = Maintenance.digest(report.reject { |key, _| key == 'packet_sha256' })
      RunStore.atomic(File.join(@output, 'report.json'), report)
      File.write(File.join(@output, 'summary.md'), render_summary(report, review_queue: queue))
    end

    def controlled_apply_scope(report, row)
      AssessmentControlledApply.project(Source.new(@root), @output, report, row)
    rescue Failure => error
      { 'state' => 'incomplete', 'mode' => AssessmentControlledApply::MODE, 'reason' => error.message }
    end

    def render_summary(report, review_queue: nil)
      lines = ['# Local release assessment', '', 'State: ' + report.fetch('state', 'running') + '. Adoption is not authorized.',
        '', '| Component | Candidate | Recommendation | Reason |', '| --- | --- | --- | --- |']
      visible = report.fetch('assessments').select { |row| row['assessment_started'] } + report.fetch('assessments').reject { |row| row['assessment_started'] }.take(40)
      visible.each do |row|
        decision = row['decision'] || { 'recommendation' => 'running', 'reason' => 'assessment_in_progress' }
        version = row['members']&.map { |name, value| "#{name} #{value}" }&.join(', ') || row.dig('release', 'version')
        lines << '| ' + [row['component'], version, decision['recommendation'], decision['reason']].join(' | ') + ' |'
      end
      exposure = visible.first&.dig('stages', 'security', 'exposure_review')
      if exposure
        lines += ['', '## Security exposure review', '',
          '| Disposition | Advisory severity | Findings |', '| --- | --- | ---: |']
        Array(exposure['findings']).group_by { |finding| finding.values_at('disposition', 'severity') }.sort.each do |(disposition, severity), findings|
          lines << "| #{disposition.tr('_', ' ')} | #{severity} | #{findings.size} |"
        end
        lines << '' << 'Inherited findings remain open for baseline review. The exact update requires maintainer approval.'
        lines << 'Scope covers paired local Android/iOS tests and Debug builds. Release packaging and credentialed jobs require separate evidence.'
      end
      exclusions = visible.flat_map do |row|
        (row.dig('stages', 'security', 'exclusion_review') || []).map { |check| [row.fetch('component'), check] }
      end
      unless exclusions.empty?
        lines += ['', '## Scoped exclusion review', '', 'All findings remain subject to maintainer approval.',
          '', '| Component | Finding | Check | Baseline | Candidate | Disposition |', '| --- | --- | --- | --- | --- | --- |']
        exclusions.each do |component, check|
          lines << '| ' + [component, check.fetch('id'), check.fetch('check'), *check.fetch('phases').values,
            check.fetch('disposition')].map { |value| value.tr('_', ' ') }.join(' | ') + ' |'
        end
      end
      if (archive_replay = report['selected_archive_replay'])
        lines += ['', '## Reused selected archive receipts', '', '| Phase | Before | Verified |', '| --- | ---: | ---: |']
        archive_replay.fetch('phases').each do |phase, evidence|
          lines << "| #{phase} | #{evidence.dig('before', 'verified')}/#{evidence.dig('before', 'selected')} | " +
            "#{evidence.dig('after', 'verified')}/#{evidence.dig('after', 'selected')} |"
        end
        reused = archive_replay.fetch('receipts').values.count { |receipt| receipt['retained_from_packet_sha256'] }
        lines += ['', "#{reused} retained publisher receipts matched the paired selection. The review remains deferred."]
      end
      if (classpath_replay = report['selected_classpath_replay'])
        lines += ['', '## Selected compiler and Swift exporter classpaths', '',
          '| Phase | Verified explicit paths | Implicit inputs | Exporter runtime bindings |',
          '| --- | ---: | --- | ---: |']
        classpath_replay.fetch('phases').each do |phase, evidence|
          closure = evidence.fetch('after')
          paths = closure.fetch('explicit_paths') - closure.fetch('unverified_paths').size
          implicit = closure.fetch('implicit_inputs_matched') ? 'matched' : 'open'
          runtime = evidence.fetch('runtime')
          lines << "| #{phase} | #{paths}/#{closure.fetch('explicit_paths')} | #{implicit} | " +
            "#{runtime.fetch('matched_bindings')}/#{runtime.fetch('selected_bindings')} |"
        end
      end
      if (embedded_replay = report['selected_embedded_replay'])
        lines += ['', '## Selected embedded ownership', '', '| Phase | Verified containers | Matched classes | Open owner queries |',
          '| --- | ---: | ---: | ---: |']
        embedded_replay.fetch('phases').each do |phase, evidence|
          comparison = evidence.fetch('comparison')
          lines << "| #{phase} | #{comparison.fetch('verified')}/#{comparison.fetch('selected')} | " +
            "#{evidence.fetch('verified_classes')} | #{evidence.fetch('queries_missing').size} |"
        end
      end
      if (advisories = report['selected_owner_advisories'])
        refresh = advisories.fetch('refresh')
        delta = advisories.fetch('finding_delta')
        lines += ['', '## Regenerated advisory queries', '',
          "Reused #{refresh.fetch('retained_queries')} exact queries. Refreshed #{refresh.fetch('stale_queries')} stale queries and " +
            "fetched #{refresh.fetch('new_queries')} missing queries and #{refresh.fetch('refreshed_finding_records')} finding records.",
          "Finding delta: #{delta.fetch('introduced_ids').size} introduced, #{delta.fetch('resolved_ids').size} resolved, " +
            "#{delta.fetch('retained_ids').size} retained."]
        diagnostics = visible.first.dig('stages', 'security', 'earlier_provider_gaps')
        if diagnostics
          codes = diagnostics.values.flat_map { |phase| phase.fetch('reconciled', []) }.uniq.sort
          lines << "Earlier archive and runtime gaps resolved by selected-input evidence: `#{codes.join('`, `')}`." if codes.any?
        end
      end
      if (native = report['native_qualification'])
        lines += ['', '## Retained Metro qualification', '',
          "Verified the sealed Android and iOS checks from native run `#{native.fetch('run_id')}` for the exact candidate patch."]
        security = visible.first.fetch('stages').fetch('security')
        if security['state'] == 'complete'
          lines += ['', '| Phase | Verified archives | Verified explicit classpath paths | Embedded containers | OSV queries |',
            '| --- | ---: | ---: | ---: | ---: |']
          security.fetch('provenance').each do |phase, scope|
            archives = scope.fetch('selected_archives')
            classpath = scope.fetch('classpath')
            lines << "| #{phase} | #{archives.fetch('verified')}/#{archives.fetch('selected')} | " +
              "#{classpath.fetch('verified_explicit_paths')}/#{classpath.fetch('explicit_paths')} | " +
              "#{scope.dig('embedded', 'containers_verified')} | #{security.dig('advisories', phase, 'queries').size} |"
          end
          delta = security.fetch('finding_delta')
          lines += ['', "OSV reported #{delta.fetch('retained_ids').size} retained, #{delta.fetch('introduced_ids').size} introduced, " +
            "and #{delta.fetch('resolved_ids').size} resolved findings. #{security.fetch('blocking_findings').size} candidate findings meet the policy's blocking criteria."]
        end
      end
      if report['official_catalog_checkpoint']
        lines += ['', '## Official scoped catalogs', '', '| Family | Pin | Channel | Evidence | Gaps |',
          '| --- | --- | --- | --- | --- |']
        report.fetch('catalogs').each do |name, catalog|
          catalog.fetch('pins').each do |version, pin|
            lines << '| ' + [name, version, pin.fetch('channel', 'unproven'), pin['state'], pin.fetch('gaps').join(', ')].join(' | ') + ' |'
          end
        end
      end
      if (catalog = report['toolchain_catalog_rehearsal'])
        lines += ['', '## Controlled Toolchain catalog', '', '| Version | Channel | Publication and interval | Evidence gaps |',
          '| --- | --- | --- | --- |']
        catalog.fetch('versions').each do |entry|
          lines << '| ' + [entry['version'], entry['channel'], entry['state'], entry.fetch('gaps').join(', ')].join(' | ') + ' |'
        end
      end
      if (upstream = report['toolchain_rotation_upstream']) && upstream.key?('maven_only_development')
        lines += ['', '## Historical Toolchain prerelease eligibility', '',
          '| Control | Version | Eligibility |', '| --- | --- | --- |']
        { 'Maven-only build' => 'maven_only_development', 'Publisher-backed fixture' => 'controlled_prerelease',
          'Adjacent stable upgrade' => 'adjacent_stable' }.each do |label, key|
          control = upstream.fetch(key)
          lines << "| #{label} | #{control.fetch('version')} | #{control.fetch('state')} |"
        end
      elsif (upstream = report['toolchain_rotation_upstream']) && upstream.key?('versions')
        lines += ['', '## Toolchain upstream rotation', '', '| Version | Channel | Authority | Result | Evidence gaps |',
          '| --- | --- | --- | --- | --- |']
        upstream.fetch('versions').each do |entry|
          lines << '| ' + (entry.values_at('version', 'channel', 'authority', 'state') + [entry.fetch('gaps').join(', ')]).join(' | ') + ' |'
        end
      end
      if (history = report['toolchain_historical_interval'])
        lines += ['', '## Historical Toolchain intervals', '', '| Baseline | Candidate | State | Changed paths |', '| --- | --- | --- | --- |']
        history.fetch('intervals').each do |interval|
          lines << '| ' + interval.values_at('baseline', 'candidate', 'state', 'changed_paths').join(' | ') + ' |'
        end
      end
      if (history = report['metro_historical_interval'])
        lines += ['', '## Historical Metro release interval', '',
          "Metro 1.4.5 → 1.5.0 evidence is `#{history.fetch('state')}`."]
        if (interval = history['interval'])
          lines << "The two release trees contain #{interval.fetch('changed_paths')} changed paths."
        end
        if (archives = history['archives'])
          lines << "Maven Central byte checks matched #{archives.values.sum { |release| release.fetch('archives').size }} compiler and runtime archives."
        end
        if (mobi = history['mobi_qualification'])
          lines << "Retained Mobi checks passed for Metro #{mobi.fetch('metro')} and Kotlin #{mobi.fetch('kotlin')} on Android and the iOS simulator."
        end
        if (compatibility = history['compatibility'])
          lines += ['', '| Metro | Kotlin | Publisher guidance |', '| --- | --- | --- |']
          (compatibility.fetch('historical_pairs').values + [compatibility.fetch('current_declared_pair')]).each do |row|
            lines << '| ' + row.values_at('metro', 'kotlin', 'state').join(' | ') + ' |'
          end
        end
      end
      if (plans = report.dig('metro_candidate_planning', 'plans'))
        lines += ['', '## Historical Metro candidate planning', '',
          '| Control | Metro | Kotlin | Planning result |', '| --- | --- | --- | --- |']
        plans.each do |name, plan|
          gate = plan.fetch('metro_compatibility')
          lines << "| #{name.tr('_', ' ')} | #{gate.fetch('metro')} | #{gate.fetch('kotlin')} | #{plan.fetch('state')} |"
        end
      end
      if (claim = report.dig('metro_exact_pair', 'publisher_claim'))
        lines += ['', '## Historical Metro exact publisher compatibility', '',
          "Metro #{claim.fetch('metro')} with Kotlin #{claim.fetch('kotlin')}: `#{claim.fetch('state')}`."]
      end
      metro = report.dig('metro_rotation_upstream', 'gate') || report.fetch('assessments').filter_map do |row|
        row.dig('stages', 'upstream', 'metro_gate') || row.dig('stages', 'upstream', 'members', 'metro', 'metro_gate')
      end.first
      if metro&.key?('attestation_state')
        outcome = metro.fetch('policy_outcomes').fetch(metro['required'] ? 'required' : 'optional')
        lines += ['', '## Metro publisher attestation', '',
          "Metro #{metro.fetch('candidate')} publisher attestation is `#{metro.fetch('attestation_state')}`. The applicable policy result is `#{outcome}`."]
      end
      if (history = @rotation&.swift_upstream) && (swift = report[history.report_key]) && swift['state'] == 'complete'
        lines += ['', "## Historical #{history.label} Xcode inputs", '',
          '| Phase | Package | Release | Selected manifest | Swift tools |', '| --- | --- | --- | --- | --- |']
        swift.fetch('endpoints').each do |phase, endpoint|
          endpoint.fetch('packages', { history.component => endpoint }).each do |identity, package|
            lines << '| ' + ([phase, identity] + package.values_at('version', 'selected_manifest', 'tools')).join(' | ') + ' |'
          end
        end
        lines << ''
        lines << "#{swift.fetch('unchanged_pins')} other Xcode pins stayed identical."
        intervals = swift.fetch('intervals', { history.component => swift['interval'] })
        intervals.each do |identity, interval|
          lines << "- #{identity}: #{interval.fetch('changed_paths')} paths changed across #{interval.dig('comparison', 'candidate_only_commits')} commits."
        end
      end
      if (controls = report.dig('toolchain_stable_history', 'controls'))
        lines += ['', '## Historical Toolchain interval notes controls', '',
          '| Baseline | Candidate | Notes gate |', '| --- | --- | --- |']
        controls.each do |control|
          notes = control.fetch('notes_interval')
          lines << "| #{notes.fetch('baseline')} | #{notes.fetch('candidate')} | #{notes.fetch('state')} |"
        end
      elsif (history = report['toolchain_stable_history']) && history.key?('releases')
        lines += ['', '## Historical Toolchain stable releases', '',
          '| Release | Source commit | Notes |', '| --- | --- | --- |']
        history.fetch('releases').each do |row|
          lines << "| #{row.fetch('tag')} | #{row.dig('source', 'commit') || 'Unresolved'} | #{row.dig('notes', 'state') || row.fetch('gaps').join(', ')} |"
        end
        tag = history.fetch('unrecognized_tag')
        lines += ['', "The tag `#{tag.fetch('tag')}` has disposition `#{tag.fetch('state')}`."]
      end
      if (catalog = report.dig('catalogs', 'toolchain', 'notes_inventory') ||
                    report.dig('toolchain_stable_history', 'catalog_notes'))
        missing = catalog.fetch('releases').select { |record| record['state'] == 'missing' }.map { |record| record.fetch('tag') }
        lines += ['', "Toolchain catalog releases with missing notes: #{missing.join(', ')}."] if missing.any?
      end
      if (eligibility = report.dig('catalogs', 'toolchain', 'prerelease_eligibility'))
        count = eligibility.fetch('maven_only_development_versions').size
        unresolved = eligibility.fetch('unresolved_maven_prerelease_versions').size
        lines += ['', "Toolchain catalog lists #{count} Maven-only development builds and #{unresolved} unresolved Maven prerelease entries."]
      end
      recovery = report.dig('catalogs', 'toolchain', 'toolchain_publication_recovery')
      if (coverage = report.dig('catalogs', 'toolchain', 'channel_coverage'))
        lines += ['', '## Official Toolchain catalog coverage', '', '| Channel | GitHub publications | With release notes and matching tags | Maven versions | Maven-only versions |',
          '| --- | ---: | ---: | ---: | ---: |']
        coverage.fetch('channels').each do |channel, counts|
          lines << '| ' + ([channel] + counts.values_at('github_publications', 'github_publications_with_advertised_tags', 'maven_versions', 'maven_only_versions')).join(' | ') + ' |'
        end
      end
      if (build = report['toolchain_historical_build'])
        lines += ['', '## Historical Toolchain development build', '',
          "- Version `#{build.fetch('version')}` has result `#{build.fetch('state')}`."]
        lines << "- Build-info resolves to `#{build.dig('build_info', 'revision')}`." if build.dig('build_info', 'revision')
        if (digest = build.dig('archive_checksum', 'declared_sha256'))
          lines << "- The two wrappers and publisher sidecar declare SHA-256 `#{digest}`."
        end
        build.fetch('gaps').each { |gap| lines << "- Evidence gap `#{gap}`." }
      end
      if (archive = report['toolchain_archive_proof'])
        lines += ['', '## Historical Toolchain archive', '', "- Archive evidence result `#{archive.fetch('state')}`."]
        lines << "- The publisher reports #{archive.fetch('publisher_bytes')} bytes." if archive['publisher_bytes']
        archive.fetch('gaps').each { |gap| lines << "- Evidence gap `#{gap}`." }
      end
      if recovery
        recovered = recovery.fetch('attempts').count { |attempt| attempt['state'] == 'canonical_publication_recovered' }
        lines += ['', "Toolchain publication recovery: #{recovery.fetch('attempted_count')} attempted, #{recovered} canonical records recovered, " +
          "#{recovery.fetch('deferred_count')} deferred."]
        checksum = recovery.fetch('distribution_checksum')
        detail = checksum['version'] ? " for #{checksum['version']}" : ''
        lines << "Toolchain distribution declaration#{detail}: #{checksum.fetch('state')}. Archive bytes remain unverified."

      end
      inventory = report.dig('catalogs', 'kotlin', 'tag_inventory')
      if inventory && inventory['state'] == 'collected' && inventory.key?('diagnostic_gaps')
        lines += ['', "Wider Kotlin tag inventory (diagnostic): #{inventory.fetch('unrecognized_tags')} unrecognized tags, " +
          "#{inventory.dig('blocked_build_group', 'count')} build tags without publication binding."]
      end
      historical = report.dig('catalogs', 'kotlin', 'tag_inventory', 'historical_publications')
      if historical
        lines += ['', "Kotlin historical publication targets: #{historical.fetch('classified_records')} corroborated, " +
          "#{historical.fetch('unreadable_records_remaining')} unreadable records remaining."]
      end
      coverage = report.dig('catalogs', 'kotlin', 'tag_inventory', 'blocked_build_group', 'listing_coverage', 'counts')
      if coverage
        lines += ['', "Unbound Kotlin build tags in checked listings: #{coverage.fetch(AssessmentKotlinListings::LISTED)} listed, " +
          "#{coverage.fetch(AssessmentKotlinListings::UNLISTED)} absent from checked sources, #{coverage.fetch(AssessmentKotlinListings::UNAVAILABLE)} without complete coverage."]
      end
      channels = report.dig('catalogs', 'kotlin', 'tag_inventory', 'blocked_build_group', 'build_channel_coverage')
      if channels
        counts = channels.fetch('counts')
        corroborated = channels.fetch('descriptor_attempts').count { |attempt| attempt['state'] == 'descriptor_source_corroborated' }
        lines << "Kotlin dev/bootstrap evidence: #{counts.fetch(AssessmentKotlinBuildChannels::LISTED)} listed, " +
          "#{counts.fetch(AssessmentKotlinBuildChannels::UNLISTED)} absent from checked scopes, " +
          "#{counts.fetch(AssessmentKotlinBuildChannels::UNAVAILABLE)} without complete coverage. #{corroborated} descriptor source claims corroborated."
        selection = channels.fetch('descriptor_selection')
        lines << "Kotlin descriptor rotation attempted #{channels.fetch('descriptor_attempts').size} leads and deferred " +
          "#{channels.fetch('descriptor_deferred')} in this run. Cursor #{selection.fetch('state')} " +
          "(#{selection['after'] || 'start'} to #{selection['next_after'] || 'start'})."
        if selection['priority_version']
          lines << "Kotlin dev artifact priority sample used one descriptor for #{selection.fetch('priority_version')}."
        end
        checks = channels.fetch('descriptor_attempts').filter_map { |attempt| attempt['build_record'] }
        if checks.any?
          tags = checks.count { |record| record['resolved_git_target'] }
          checkouts = checks.count { |record| record['state'] == 'checkout_revision_corroborated' }
          lines << "Kotlin public CI build evidence: #{tags} exact Git targets verified, #{checkouts} checkouts corroborated across #{checks.size} attempts."
        end
        bindings = channels.fetch('descriptor_attempts').filter_map { |attempt| attempt['artifact_binding'] }
        if bindings.any?
          matches = bindings.count { |entry| entry['state'] == 'published_bytes_match_checkout' }
          lines << "Kotlin/Native utility artifacts: #{matches} exact published JARs matched CI bytes across #{bindings.size} attempts."
        end
        exporter = channels.fetch('descriptor_attempts').filter_map { |attempt| attempt['swift_export_artifact_binding'] }.first
        if exporter
          detail = exporter['reason'] || exporter.fetch('state')
          lines << "Kotlin Swift exporter dev artifact #{exporter.fetch('version')} reported #{detail}."
        end
        compiler = channels.fetch('descriptor_attempts').first&.dig(AssessmentKotlinBuildArtifactBinding::COMPILER_PROOF)
        if compiler
          detail = compiler['reason'] || compiler.fetch('state')
          lines << "Kotlin embeddable compiler dev artifact #{compiler.fetch('version')} reported #{detail}."
        end
        archive_states = (bindings + [exporter, compiler]).compact.filter_map { |entry| entry.dig('archive_metadata', 'state') }.tally
        if archive_states.any?
          lines << "Kotlin CI archive metadata for empty member responses was observed for #{archive_states.fetch('observed', 0)} checks, " +
            "unavailable for #{archive_states.fetch('unavailable', 0)} and incomplete for #{archive_states.fetch('incomplete', 0)}."
        end
      end
      omitted = report['assessments'].size - visible.size
      lines << '' << "#{omitted} additional version decisions are retained in report.json." if omitted.positive?
      report.fetch('assessments').select { |row| row['assessment_started'] }.each do |row|
        lines += ['', row['component'] + ' ' + row['release']['version'] + ':']
        row['stages'].each do |stage, result|
          reasons = Array(result['gaps']) + Array(result['reason'])
          lines << '- ' + stage + ': ' + result['state'].to_s + (reasons.empty? ? '' : ' (' + reasons.join(', ') + ')')
        end
        checks = row.dig('stages', 'qualification')
        primary = row.dig('stages', 'upstream', 'authorities', 'primary_document_summary')
        if primary
          lines << '- Primary guide: acquisition ' + primary.fetch('acquisition_state') + ', assessment ' + primary.fetch('state') +
            ', retained history snapshots ' + primary.fetch('retained_history_snapshots').to_s + '; acquisition alone grants no applicability or retirement credit.'
        end
        lines << '- Native comparison: baseline ' + checks.fetch('baseline', 'unavailable') + ', candidate ' + checks.fetch('candidate', 'unavailable') + '.' if checks
        if (baseline = checks&.fetch('reused_baseline', nil))
          lines << "- Baseline evidence reused from native attempt `#{baseline.fetch('run_id')}`."
        end
        sdk_platform = row.dig('stages', 'security', 'android_sdk_platform')
        if sdk_platform
          phases = sdk_platform.fetch('phases').map { |phase, capture| phase + ' ' + capture.fetch('state') }
          cost = sdk_platform.fetch('provider_cost')
          detail = sdk_platform['reason'] ? " (#{sdk_platform['reason']})" : ''
          lines << "- Android SDK platform publication: #{phases.join(', ')}#{detail}; #{cost.fetch('requests')} requests, #{cost.fetch('charged_bytes')} charged bytes."
          bindings = %w[baseline candidate].map do |phase|
            libraries = row.dig('stages', 'security', 'advisories', phase, 'compiler_library_ownership')
            publisher = libraries&.dig('coverage', 'android_sdk_platform_publisher_matches') == 1 ? 'matched' : 'unproven'
            span_count = libraries&.dig('coverage', 'android_sdk_platform_window_spans').to_i
            windows = span_count.positive? ? "#{span_count} spans enclosed" : 'unproven'
            exact_reads = libraries&.dig('coverage', 'android_sdk_platform_compiler_read_spans')
            selected_spans = libraries&.dig('coverage', 'android_sdk_platform_selected_spans')
            reads = exact_reads && selected_spans ? ", exact compiler reads #{exact_reads}/#{selected_spans}" : ''
            "#{phase} #{publisher}, command-window coverage #{windows}#{reads}"
          end
          lines << "- Android SDK compiler input binding: #{bindings.join(', ')}." unless report['native_qualification']
        end
        klib_coverage = %w[baseline candidate].filter_map do |phase|
          coverage = row.dig('stages', 'security', 'advisories', phase, 'compiler_library_ownership', 'coverage')
          selected = coverage&.fetch('local_klib_producer_observations', 0).to_i
          next unless selected.positive?

          verified = coverage.fetch('local_klib_snapshot_matches', 0)
          consumers = coverage.fetch('local_klib_snapshot_consumer_pairs', 0)
          links = coverage.fetch('local_klib_simulator_test_link_pairs', 0)
          "#{phase} #{verified}/#{selected} KLib snapshots across #{consumers} consumer pairs (#{links} in the simulator test link)"
        end
        lines << "- Local iOS simulator KLibs: #{klib_coverage.join(', ')}." if klib_coverage.any?
        directory_coverage = %w[baseline candidate].filter_map do |phase|
          coverage = row.dig('stages', 'security', 'advisories', phase, 'compiler_library_ownership', 'coverage')
          selected = coverage&.fetch('android_output_directory_producer_observations', 0).to_i
          next unless selected.positive?

          verified = coverage.fetch('android_output_directory_snapshot_matches', 0)
          consumers = coverage.fetch('android_output_directory_snapshot_consumer_pairs', 0)
          "#{phase} #{verified}/#{selected} directory snapshots across #{consumers} consumer pairs"
        end
        lines << "- Android compiler output directories: #{directory_coverage.join(', ')}." if directory_coverage.any?
        publications = row.dig('stages', 'security', 'advisories', 'baseline', 'compiler_library_ownership', 'publication_queue')
        if publications
          lines << "- Library publications: #{publications.fetch('finished_publications')} processed, #{publications.fetch('pending_publications')} pending, " +
            "with #{publications.fetch('byte_deferred_publications')} explicitly deferred by the aggregate byte limit. " +
            "Reused #{publications.fetch('retained_checksum_publications', 0)} fresh local checksum receipts."
        end
        advisory_comparison = row.dig('stages', 'security', 'advisory_query_comparison')
        if advisory_comparison && advisory_comparison['state'] == 'complete'
          counts = advisory_comparison.fetch('query_counts')
          lines << "- Recorded OSV query comparison: #{counts.fetch('shared')} shared queries, #{counts.fetch('baseline_only')} baseline only, " +
            "#{counts.fetch('candidate_only')} candidate only, #{advisory_comparison.fetch('differences').size} advisories with differences."
        elsif advisory_comparison
          lines << "- Recorded OSV query comparison: incomplete (#{advisory_comparison.fetch('gaps').join(', ')})."
        end
        reused_archives = (row.dig('stages', 'security', 'advisories') || {}).filter_map do |phase, advisory|
          count = advisory['reused_archive_publications']
          "#{phase} #{count}" if count&.positive?
        end
        lines << "- Archive claims evaluated with existing JAR receipts: #{reused_archives.join(', ')}." if reused_archives.any?
        membership = row.dig('stages', 'impact', 'selected_service_membership')
        service_replay = row.dig('stages', 'impact', 'compiler_service_replay')
        if service_replay
          service_replay.fetch('phases').each do |phase, result|
            calls = result.fetch('observations')
            modules = calls.map { |call| call.fetch('module') }.uniq.sort.join(', ')
            lines << "- Metro compiler provider (#{phase}): #{calls.size} invocation-bound observations across #{modules}. " +
              "#{result.fetch('unjoined_attempts')} further attempts lack an exact invocation join."
            if (origin = result['direct_jvm_class_origin'])
              platform = origin.dig('captured_invocation', 'target') == 'ios_simulator_arm64' ? 'iOS simulator' : 'Android'
              lines << "- Metro factory JVM origin (#{phase}, shared-core #{platform}): " +
                "`#{origin.fetch('factory')}` was defined by `#{File.basename(origin.fetch('defining_jar'))}`."
            end
            if (protobuf = result['protobuf_replay'])
              classes = protobuf.fetch('generated_classes').size
              lines << "- Metro protobuf (#{phase}): #{classes} generated classes matched the source schema. " +
                "The simulator replay observed metadata writes from `shared-core` and reads from `shared-di`."
            end
          end
        end
        if membership
          phases = membership.fetch('phases').map { |phase, value| phase + ' ' + value.fetch('state') }
          lines << '- Selected compiler service metadata: ' + membership.fetch('state') + ' (' + phases.join(', ') + '); membership alone establishes no execution or complete classloader coverage.'
        end
        %w[baseline candidate].each do |phase|
          trace = row.dig('stages', 'security', 'advisories', phase, 'provider_method_observations')
          next unless trace
          attempts = trace.fetch('executions', []).sum { |event| event.fetch('attempts') }
          lines << '- Provider selection-path method observation (' + phase + '): ' + trace.fetch('state') + ' (' + attempts.to_s + ' create attempts); successful return, defining bytes and complete classloader coverage remain unproven.'
        end
        ids = row.dig('stages', 'impact', 'workarounds').to_a.map { |entry| entry['id'] }
        lines << '- Workaround rechecks: ' + ids.join(', ') + '; retirement remains unqualified.' unless ids.empty?
        Array(row['next_slices']).each { |slice| lines << '- Proposed next slice: ' + slice['action'] + ' (`' + slice['code'].join('`, `') + '`).' }
      end
      lines += ['', 'The automation prerequisite remains open while required assessment stages are incomplete.',
        'No assessment PR is created. Complete local assessment precedes exact-packet human approval and one adoption PR.']
      lines += AssessmentCompletion.summary(report.fetch('completion'))
      lines += ['', MaintenanceQueue.markdown(review_queue).rstrip] if review_queue && report['review_queue']
      lines += ['', 'Packet: `' + report['packet_sha256'] + '`.']
      lines.join("\n") + "\n"
    end
  end

  module AssessmentCLI
    module_function

    def call(root, args)
      if args.size == 2 && args.first == '--selected-archive-replay'
        return print_result(root, ReleaseAssessment.new(root, selected_archive_input: args.last))
      end
      if args.size == 2 && args.first == '--followup-replay'
        return followups(root, manifest: args.last)
      end

      if [['--queue-only'], ['--queue-only', '--markdown']].include?(args)
        source = Source.new(root)
        queue = MaintenanceQueue.build(source, inventory: AssessmentInventory.capture(source))
        puts args.last == '--markdown' ? MaintenanceQueue.markdown(queue) : JSON.pretty_generate(queue)
        return 0
      end

      if args.size == 2 && args.first == '--plan-candidate-set'
        inventory = AssessmentInventory.capture(Source.new(root))
        plan = AssessmentCandidatePlan.build(inventory, AssessmentCandidatePlan.parse(args.last))
        puts JSON.pretty_generate(plan)
        return plan['state'] == 'blocked' ? 2 : 0
      end

      if args == ['--inventory-only']
        puts JSON.pretty_generate(AssessmentInventory.capture(Source.new(root)))
        return 0
      end

      if args == ['--toolchain-history']
        return print_result(root, ReleaseAssessment.new(root, toolchain_history: true))
      end
      if args == %w[--metro-history --candidate-planning]
        return print_result(root, ReleaseAssessment.new(root, metro_history: :candidate_planning))
      end
      if args == %w[--metro-history --exact-kotlin-pair]
        return print_result(root, ReleaseAssessment.new(root, metro_history: :exact_pair))
      end
      if args.first == '--metro-history'
        unless args.size == 1 || (args.size == 3 && args[1] == '--mobi-from')
          raise Failure, 'Usage: assess-releases --metro-history [--mobi-from REPORT_JSON | --exact-kotlin-pair | --candidate-planning]'
        end
        return print_result(root, ReleaseAssessment.new(root, metro_history: true, metro_mobi_from: args[2]))
      end

      if args == ['--toolchain-catalog-only']
        return print_result(root, ReleaseAssessment.new(root, toolchain_catalog_only: true))
      end
      if args == ['--official-catalogs-only']
        return print_result(root, ReleaseAssessment.new(root, official_catalogs: true))
      end
      if args == ['--live-candidate-rehearsal']
        return print_result(root, ReleaseAssessment.new(root, live_candidate_rehearsal: true))
      end
      if args.size == 2 && args.first == '--metro-pair-from'
        return print_result(root, ReleaseAssessment.new(root, metro_pair_from: args.last))
      end
      if args.size == 2 && args.first == '--metro-ownership-from'
        return print_result(root, ReleaseAssessment.new(root, metro_ownership_from: args.last))
      end
      if args.size == 2 && args.first == '--continue-live-candidate'
        return print_result(root, ReleaseAssessment.new(root, live_candidate_rehearsal: true, live_candidate_from: args.last))
      end
      if args.size == 4 && args.first == '--continue-live-candidate' && args[2] == '--swift-resolver-input'
        return print_result(root, ReleaseAssessment.new(root, live_candidate_rehearsal: true, live_candidate_from: args[1],
          swift_resolver_input: args[3]))
      end
      if args.size == 3 && args.take(2) == %w[--toolchain-catalog-only --historical-build]
        return print_result(root, ReleaseAssessment.new(root, toolchain_catalog_only: true, toolchain_historical_build: args.last))
      end
      if args.take(2) == %w[--toolchain-catalog-only --historical-build] && args[3] == '--verify-archive' &&
         (args.size == 4 || args.size == 6 && args[4] == '--archive-file')
        return print_result(root, ReleaseAssessment.new(root, toolchain_catalog_only: true, toolchain_historical_build: args[2],
          toolchain_verify_archive: true, toolchain_archive_file: args[5]))
      end

      options = {}
      until args.empty?
        flag = args.shift
        raise Failure, 'Usage: assess-releases [--inventory-only | --queue-only [--markdown] | --actions-fixture FILE | --maven-fixture FILE | --toolchain-catalog-fixture FILE | --swift-mobile-from REPORT_JSON [--swift-mobile-build-maven URL] [--swift-security-fixture FILE] | --rotation-fixture FILE [--kotlin-pair-from REPORT_JSON [--kotlin-publications-from REPORT_JSON] [--maven-cache-from REPORT_JSON] | --swift-resolver-input FILE] | --kotlin-pair-from REPORT_JSON [--kotlin-publications-from REPORT_JSON] [--maven-cache-from REPORT_JSON] | [--previous FILE] [--output DIR] [--component NAME [--version VERSION [--swift-lock FILE | --bundler-input FILE]] | --candidate-set NAME=VERSION,NAME=VERSION] [--swift-resolver-input FILE] [--swift-evidence-from REPORT_JSON] [--swift-evidence-retry-from REPORT_JSON]]' unless %w[--previous --output --component --version --candidate-set --swift-lock --swift-resolver-input --swift-mobile-from --swift-mobile-build-maven --swift-security-fixture --bundler-input --rotation-fixture --maven-fixture --actions-fixture --kotlin-pair-from --kotlin-publications-from --toolchain-catalog-fixture --maven-cache-from --swift-evidence-from --swift-evidence-retry-from].include?(flag) && args.first && !options.key?(flag)
        options[flag] = args.shift
      end
      runner = ReleaseAssessment.new(root, previous: options['--previous'], output: options['--output'],
        component: options['--component'], version: options['--version'], candidate_set: options['--candidate-set'],
        swift_lock: options['--swift-lock'], bundler_input: options['--bundler-input'], maven_fixture: options['--maven-fixture'],
        kotlin_pair_from: options['--kotlin-pair-from'], kotlin_publications_from: options['--kotlin-publications-from'],
        rotation_fixture: options['--rotation-fixture'], actions_fixture: options['--actions-fixture'],
        swift_resolver_input: options['--swift-resolver-input'], swift_mobile_from: options['--swift-mobile-from'],
        swift_mobile_build_maven: options['--swift-mobile-build-maven'], swift_security_fixture: options['--swift-security-fixture'],
        toolchain_catalog_fixture: options['--toolchain-catalog-fixture'], maven_cache_from: options['--maven-cache-from'],
        swift_evidence_from: options['--swift-evidence-from'], swift_evidence_retry_from: options['--swift-evidence-retry-from'])
      print_result(root, runner)
    end

    def resume(root, args)
      unless args.size == 1 && RunStore::ID.match?(args.first)
        raise Failure, 'Usage: resume-release-assessment RUN_ID'
      end

      run_id = args.first
      if File.exist?(File.join(root, '.maintenance', 'release-assessments', run_id, AssessmentFollowupReplay::INPUT))
        return followups(root, run_id: run_id)
      end

      print_result(root, ReleaseAssessment.new(root, resume_id: args.first))
    end

    def followups(root, **options)
      AssessmentPublicationQueue.with_assessment_lease(root) do |base|
        parent = File.join(base, 'release-assessments')
        FileUtils.mkdir_p(parent)
        runner = AssessmentFollowupReplay.new(root, parent, **options)
        report = runner.run
        puts JSON.pretty_generate(report.slice('run_id', 'state', 'operation_state', 'packet_sha256', 'provider_budget', 'decision').merge(
          'report' => File.join(runner.output, 'report.json'), 'reused_followups' => runner.reused))
        report.dig('decision', 'recommendation') == 'propose' ? 0 : 2
      end
    end

    def print_result(root, runner)
      report = runner.run
      if ENV['GITHUB_STEP_SUMMARY']
        File.open(ENV.fetch('GITHUB_STEP_SUMMARY'), 'a') { |file| file.write(File.read(File.join(runner.output, 'summary.md'))) }
      end
      puts JSON.pretty_generate(report.slice('run_id', 'state', 'operation_state', 'packet_sha256', 'gaps', 'provider_requests',
        'assessment_prerequisite_complete', 'adoption_authorized', 'pr_creation_authorized', 'candidate_plan', 'review_queue', 'controlled_apply').merge(
          'report_directory' => runner.output.delete_prefix(root + '/'),
          'decision_counts' => report['assessments'].group_by { |row| row.dig('decision', 'recommendation') }.transform_values(&:size),
          'assessments' => report['assessments'].select { |row| row['assessment_started'] }.map { |row| row.slice('component', 'baseline', 'release', 'decision', 'members') }))
      report['state'] == 'complete' ? 0 : 2
    end
  end
end
