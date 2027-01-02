# frozen_string_literal: true

require_relative 'core'
require 'uri'

module Maintenance
  module AssessmentPacket
    SHA = /\A[0-9a-f]{64}\z/
    STEP_PATH = %r{steps/(?:baseline|candidate)-(?:toolchain-mobile|bundler-local|maven-fixture|actions-local|swift-resolver)}
    module_function

    def reference!(path, sha)
      raise Failure, 'Invalid assessment evidence digest' unless sha.is_a?(String) && sha.match?(SHA)
      raise Failure, 'Assessment evidence missing, symlinked or changed' unless File.file?(path) && !File.symlink?(path) && Maintenance.file_sha(path) == sha
    end

    def read(root, path)
      path = File.expand_path(path, root)
      parent = File.join(root, '.maintenance', 'release-assessments')
      relative = path.delete_prefix(parent + '/')
      raise Failure, 'Assessment packet must be an owned local report' unless path.start_with?(parent + '/') && relative.match?(%r{\A[0-9a-f]{32}/report\.json\z})
      raise Failure, 'Symlinked assessment packet directory' unless File.realpath(File.dirname(path)) == File.dirname(path)
      raise Failure, 'Invalid assessment packet file' unless File.file?(path) && !File.symlink?(path) && File.size(path) <= 32 * 1024 * 1024
      report = JSON.parse(File.read(path))
      expected = Maintenance.digest(report.reject { |key, _| key == 'packet_sha256' })
      raise Failure, 'Assessment packet digest changed' unless report['schema'] == 1 && report['kind'] == 'local_release_assessment' && report['packet_sha256'] == expected
      raise Failure, 'Assessment packet cannot authorize adoption or publication' unless %w[adoption_authorized retirement_authorized pr_creation_authorized].all? { |key| report[key] == false }
      [report, path, expected]
    end

    def candidate_patch!(source, directory, row)
      patch_file = row.fetch('patch_file', 'candidate-patch.json')
      raise Failure, 'Unsafe assessment patch reference' unless patch_file.is_a?(String) && patch_file.match?(/\Acandidate-patch(?:-[A-Za-z0-9_.-]+)?\.json\z/)
      patch_path = File.join(directory, patch_file)
      raise Failure, 'Invalid assessment patch file' unless File.file?(patch_path) && !File.symlink?(patch_path) && File.size(patch_path) <= 8 * 1024 * 1024
      patch = JSON.parse(File.read(patch_path))
      raise Failure, 'Assessment candidate patch changed' unless patch.is_a?(Array) && Maintenance.digest(patch) == row.fetch('patch_sha256')

      patch.each do |edit|
        original = source.files[edit.fetch('path')]
        raise Failure, 'Assessment patch preimage changed' unless original && original['sha256'] == edit['before_sha256']
        raise Failure, 'Assessment patch content changed' unless Digest::SHA256.hexdigest(edit.fetch('content')) == edit['after_sha256']
      end
      patch
    end

    def verify(root, path, now: Time.now.utc)
      root = File.realpath(root)
      report, path, expected = read(root, path)
      if report.dig('selection', 'mode') == 'retained_selected_archive_replay'
        require_relative 'assessment_selected_archive_replay'
        runner = AssessmentSelectedArchiveReplay.new(Source.new(root), File.dirname(path), report.fetch('run_id'), now: now)
        verified = runner.run(resume: false, verify: true)
        raise Failure, 'Selected archive replay packet changed' unless verified == report

        return { 'state' => 'packet_verified', 'packet_sha256' => expected, 'assessment_state' => report['state'],
          'reasons' => [], 'adoption_authorized' => false, 'pr_creation_authorized' => false }
      end
      if report.dig('selection', 'mode') == 'retained_security_followups'
        require_relative 'assessment_followup_replay'
        runner = AssessmentFollowupReplay.new(root, File.dirname(File.dirname(path)), run_id: report.fetch('run_id'), now: now, verify: true)
        raise Failure, 'Retained follow-up checkpoint is missing' unless File.file?(File.join(File.dirname(path), 'followup-checkpoint.json'))

        verified = runner.run
        raise Failure, 'Historical follow-up packet changed' unless verified == report

        return { 'state' => 'packet_verified', 'packet_sha256' => expected, 'assessment_state' => report['state'],
          'reasons' => [], 'adoption_authorized' => false, 'pr_creation_authorized' => false }
      end
      source = Source.new(root)
      raise Failure, 'Assessment source changed; reassess before approval' unless report['source_sha256'] == Maintenance.digest(source.files)
      binding = report['git'] || report.fetch('assessments').filter_map { |row| row.dig('stages', 'qualification', 'binding', 'git') }.first
      raise Failure, 'Assessment source Git identity changed or is missing' unless binding && source.git_identity == binding
      policy = JSON.parse(File.read(File.join(root, 'maintenance-policy.json')))
      raise Failure, 'Assessment policy changed' unless report['policy_sha256'] == Maintenance.file_sha(File.join(root, 'maintenance-policy.json'))
      directory = File.dirname(path)
      if report.dig('selection', 'mode') == 'retained_metro_security_pair'
        require_relative 'assessment_metro_integrated'
        return AssessmentMetroIntegrated.verify(source, directory, report, now: now)
      end
      reasons = []
      report.fetch('assessments').each do |row|
        if (exposure = row.dig('stages', 'security', 'exposure_review'))
          require_relative 'assessment_exposure'
          security = row.dig('stages', 'security')
          levels = policy.fetch('blocking_severities') + ['unknown']
          expected_blockers = security.dig('advisories', 'candidate', 'findings').select { |finding| levels.include?(finding['severity']) }
          patch = candidate_patch!(source, directory, row)
          actual = AssessmentExposure.review(source, directory, row, patch, files: row.dig('stages', 'evidence', 'files'), retained: false)
          unless actual == exposure && expected_blockers == security['blocking_findings']
            raise Failure, 'Assessment exposure review differs from the verified paired inputs'
          end
        end
        followup = row.dig('stages', 'security', 'paired_publisher_followup')
        if followup&.key?('proof')
          require_relative 'assessment_paired_publishers'
          AssessmentPairedPublishers.verify_recorded!(directory, followup, report, now: now)
        end
        gradle = row.dig('stages', 'security', 'gradle_accessor_followup')
        if gradle
          require_relative 'assessment_gradle_accessor_scope'
          native = row.dig('stages', 'qualification', 'run_id')
          files = row.dig('stages', 'evidence', 'files')
          raise Failure, 'Unsafe Gradle accessor evidence run' unless RunStore::ID.match?(native.to_s)

          captures = AssessmentFollowups::PHASES.to_h do |phase|
            name = "native/#{native}/steps/#{phase}-toolchain-mobile/#{AssessmentGradleAccessorScope::FILE}.json"
            path = File.join(directory, name)
            reference!(path, files.fetch(name)) if files.key?(name)
            [phase, files.key?(name) ? JSON.parse(File.read(path)) : nil]
          end
          findings = AssessmentFollowups.dispositions(row.dig('stages', 'security', 'blocking_findings'))
          raise Failure, 'Gradle accessor scope changed' unless AssessmentGradleAccessorScope.findings(captures, findings) == gradle
        end
        review = row.dig('stages', 'security', 'exclusion_review')
        if review || source.files.key?('scripts/maintenance/lib/assessment_exclusion_checks.rb')
          require_relative 'assessment_exclusion_checks'
          plans = AssessmentExclusionChecks.plans(row.dig('stages', 'security', 'blocking_findings') || [])
          unless plans.empty? && review.nil?
            phases = AssessmentExclusionChecks.phase_inputs(directory, row)
            raise Failure, 'Assessment exclusion dispositions changed' unless AssessmentExclusionChecks.evaluate(plans, phases, gradle) == review
          end
        end
      end
      if (maven_cache_seed = report['maven_cache_seed'])
        require_relative 'assessment_maven_cache_seed'
        unless report.dig('selection', 'kotlin_rehearsal') &&
               AssessmentMavenCacheSeed.bind(maven_cache_seed.fetch('report'), verify_cache: false) == maven_cache_seed
          raise Failure, 'Assessment Maven cache seed binding changed'
        end
      end
      if (inventory = report['inventory'])
        raise Failure, 'Unsafe assessment inventory reference' unless inventory['file'] == 'inventory.json'

        reference!(File.join(directory, 'inventory.json'), inventory.fetch('sha256'))
      end
      if report['adopted_metro_provenance'] || report['adopted_metro_snapshot']
        require_relative 'assessment_adopted_metro'
        AssessmentAdoptedMetro.verify!(directory, report, policy)
      end
      if (queue = report['review_queue'])
        raise Failure, 'Unsafe assessment review queue reference' unless queue['file'] == 'queue.json'

        queue_path = File.join(directory, 'queue.json')
        reference!(queue_path, queue.fetch('sha256'))
        review = JSON.parse(File.read(queue_path))
        unless review.values_at('run_id', 'source_sha256', 'adoption_authorized') == [report['run_id'], report['source_sha256'], false] &&
               review['adopted_metro_provenance'] == report['adopted_metro_provenance']
          raise Failure, 'Assessment review queue binding changed'
        end
      end
      if (lock = report['swift_solver_lock'])
        reference!(File.join(directory, 'swift-solver-lock.json'), lock.fetch('sha256'))
      end
      if (resolver_input = report['swift_resolver_input'])
        require_relative 'assessment_swift_resolver'
        raise Failure, 'Unsafe Swift resolver input reference' unless resolver_input['file'] == AssessmentSwiftResolver::FILE

        reference!(File.join(directory, AssessmentSwiftResolver::FILE), resolver_input.fetch('sha256'))
      end
      if (swift_mobile = report['swift_mobile_rehearsal'])
        require_relative 'assessment_swift_resolver'
        retained, = AssessmentSwiftResolver.retained_mobile_input(swift_mobile.fetch('report'))
        unless swift_mobile == retained && report['assessment_prerequisite_complete'] == false &&
               [report.dig('rotation_fixture', 'sha256'), resolver_input&.fetch('sha256'), report.dig('swift_solver_lock', 'sha256')] ==
                 retained.values_at('fixture_sha256', 'resolver_sha256', 'lock_sha256')
          raise Failure, 'Retained Swift mobile rehearsal binding changed'
        end
      end
      if (bundler = report['bundler_input'])
        require_relative 'assessment_bundler'
        AssessmentBundler.load(directory, bundler)
      end
      if (fixture = report['maven_fixture'])
        raise Failure, 'Unsafe Maven fixture reference' unless fixture['file'] == 'maven-fixture.json'

        reference!(File.join(directory, fixture.fetch('file')), fixture.fetch('sha256'))
      end
      if (actions_reference = report['actions_fixture'])
        require_relative 'assessment_actions'
        unless !fixture && !report['rotation_fixture'] && report['assessment_prerequisite_complete'] == false &&
               report.dig('selection', 'mode') == 'controlled_actions'
          raise Failure, 'Controlled Actions packet cannot establish readiness'
        end
        actions = AssessmentActions.new(directory, actions_reference)
        raise Failure, 'Controlled Actions selection changed' unless report.dig('selection', 'action') == actions.action

        fixture = actions_reference
      end
      if (rotation = report['rotation_fixture'])
        require_relative 'assessment_rotation_fixture'
        selection = report.fetch('selection')
        historical = selection['kotlin_rehearsal']
        selection_fields = historical ? %w[mode kotlin_rehearsal kotlin_publications] : %w[mode]
        rotation_selection = selection['mode'] == 'rotation' && (selection.keys - selection_fields).empty?
        toolchain_catalog = selection == { 'mode' => 'controlled_toolchain_catalog', 'component' => 'toolchain' }
        unless !fixture && (rotation_selection || toolchain_catalog) &&
               report['assessment_prerequisite_complete'] == false
          raise Failure, 'Controlled rotation packet cannot establish readiness'
        end
        if historical
          require_relative 'assessment_retrospective'
          historical_binding, = AssessmentRetrospective.kotlin_rehearsal_input(historical.fetch('report'))
          rows = report.fetch('assessments').select { |row| row['assessment_started'] }
          unless historical == historical_binding && rows.one? && rows.first.values_at('component', 'baseline', 'patch_sha256') ==
                 ['kotlin', '2.5.0-RC', historical_binding.fetch('patch_sha256')] && rows.first.dig('release', 'version') == '2.5.0'
            raise Failure, 'Controlled rotation does not bind the historical Kotlin candidate'
          end
        end
        rotation_input = AssessmentRotationFixture.new(directory, rotation, catalog_only: !!(historical || resolver_input), toolchain_only: toolchain_catalog)
        fixture = rotation unless historical || rotation_input.official_history
      end
      if (swift_security_reference = report['swift_security_fixture'])
        require_relative 'assessment_swift_security'
        unless swift_mobile&.fetch('component') == 'clocks' && rotation_input
          raise Failure, 'Controlled Swift security evidence requires the Clocks mobile rehearsal'
        end
        swift_security = AssessmentSwiftSecurity.new(directory, swift_security_reference, rotation: rotation_input, policy: policy, now: now)
        swift_security.verify_ledger!(report: report)
      end
      retained_provider = nil
      metro_pair = report.dig('selection', 'metro_pair_from')
      named = metro_pair || report.dig('selection', 'kotlin_publications')
      if (swift = report['swift_evidence_from'])
        require_relative 'assessment_swift_evidence'
        kind, component, version = report.fetch('selection').values_at('mode', 'component', 'version')
        candidate, extra = report.fetch('assessments').select { |row| row['assessment_started'] }
        raise Failure, 'Named Swift evidence requires an official exact assessment' unless
          kind == 'exact_version' && !fixture && !named && report['swift_resolver_input'] && candidate && !extra

        reuse = AssessmentSwiftEvidence.new(source, swift.fetch('file'), component: component, version: version, now: now)
        ledger = AssessmentToolchainSourceImpact.ledger(File.join(directory, 'evidence', 'provider-budget.json'))
        unless reuse.reference == swift && ledger.dig('binding', 'swift_evidence_from') == swift &&
          ledger.fetch('receipts') == report.fetch('provider_evidence')
          raise Failure, 'Named Swift evidence differs from the exact patch or provider ledger'
        end
        reuse.validate_patch!(candidate_patch!(source, directory, candidate))
        if (retry_from = report['swift_evidence_retry'])
          AssessmentSwiftEvidenceRetry.new(source, retry_from.fetch('file'), component: component, version: version).verify!(report, ledger)
        end

        named = swift
        retained_provider = reuse.provider
      end
      if report['swift_evidence_retry'] && !report['swift_evidence_from']
        raise Failure, 'Swift evidence retry requires named Swift evidence'
      end
      if metro_pair
        require_relative 'assessment_metro_pair_replay'
        replay = AssessmentMetroPairReplay.new(source, metro_pair.fetch('file'))
        replay.verify!(report, directory, source, now: now, max_age: policy.fetch('release_evidence_max_age_hours') * 3600)
        retained_provider = AssessmentRetainedProvider.new(named, policy_sha256: report.fetch('policy_sha256'), reuse_metro_missing: true)
        report.fetch('provider_failures').each do |failure|
          next unless failure[AssessmentRetainedProvider::ORIGIN]

          retained_provider.verify_missing!(failure)
          age = now - Time.iso8601(failure.fetch('retrieved_at'))
          reasons << 'provider_evidence_stale' unless age.between?(0, policy.fetch('release_evidence_max_age_hours') * 3600)
        end
      end
      report.fetch('provider_evidence').each do |receipt|
        if receipt['retained_provider_packet_sha256']
          require_relative 'assessment_retained_provider'
          raise Failure, 'Retained provider response requires a named publication source' unless named

          retained_provider ||= AssessmentRetainedProvider.new(named, policy_sha256: report.fetch('policy_sha256'))
          retained_provider.verify!(receipt)
        end
        if fixture || receipt['transport'] == 'controlled_fixture'
          reference = rotation || fixture
          transport_sha = swift_security&.transport_sha256 || reference&.fetch('sha256')
          unless transport_sha && receipt.values_at('transport', 'transport_sha256') == ['controlled_fixture', transport_sha]
            raise Failure, 'Controlled provider evidence binding changed'
          end
          (swift_security || rotation_input)&.verify_receipt!(receipt)
          actions&.verify_receipt!(receipt)
        end
        reference!(File.join(directory, 'evidence', receipt.fetch('sha256') + '.body'), receipt['sha256'])
        uri = URI(receipt.fetch('url'))
        raise Failure, 'Invalid assessment provider URL' unless uri.scheme == 'https' && !uri.userinfo
        age = now - Time.iso8601(receipt.fetch('retrieved_at'))
        raise Failure, 'Assessment evidence timestamp is in the future' if age.negative?
        max_age = uri.host == 'api.osv.dev' ? policy.fetch('advisory_max_age_hours') : policy.fetch('release_evidence_max_age_hours')
        reasons << 'provider_evidence_stale' if age > max_age * 3600
      end
      if toolchain_catalog
        require_relative 'assessment_toolchain_catalog'
        AssessmentToolchainCatalog.verify!(source, report, directory, rotation_input)
      elsif report['toolchain_catalog_rehearsal'] || report.dig('selection', 'mode') == 'controlled_toolchain_catalog'
        raise Failure, 'Toolchain catalog rehearsal requires its sealed fixture'
      end
      if rotation_input&.toolchain_upstream
        rotation_input.toolchain_upstream.verify!(source, report, directory, rotation_input)
      elsif report['toolchain_rotation_upstream']
        raise Failure, 'Historical Toolchain rotation requires its sealed fixture'
      end
      if rotation_input&.metro_upstream
        rotation_input.metro_upstream.verify!(source, report, directory, policy)
      elsif report['metro_rotation_upstream']
        raise Failure, 'Historical Metro rotation requires its sealed fixture'
      end
      if rotation_input&.metro_planning?
        require_relative '../assessment_cli'
        ReleaseAssessment.verify_metro_planning_rotation!(source, report, directory, rotation_input, policy)
      elsif report['metro_planning_rotation']
        raise Failure, 'Metro planning rotation requires its sealed fixture'
      end
      swift_history = rotation_input&.swift_upstream
      swift_keys = %w[clocks_rotation_upstream concurrency_extras_rotation_upstream tca_rotation_upstream].select { |key| report.key?(key) }
      if swift_history && swift_keys == [swift_history.report_key]
        swift_history.verify!(source, report, directory)
      elsif swift_history || swift_keys.any? || report['clocks_historical_native']
        raise Failure, 'Historical Swift rotation requires its matching sealed fixture'
      end
      stable_history = rotation_input&.toolchain_stable_history
      if stable_history && report.key?(stable_history.report_key)
        stable_history.verify!(report, directory)
      elsif stable_history || report.key?('toolchain_stable_history')
        raise Failure, 'Historical Toolchain stable notes require the matching sealed fixture'
      end
      if report['toolchain_historical_interval'] || report.dig('selection', 'mode') == 'historical_toolchain_interval'
        require_relative 'assessment_toolchain_history'
        AssessmentToolchainHistory.verify!(source, report, directory)
      end
      if report['metro_exact_pair'] || report.dig('selection', 'mode') == 'historical_metro_exact_pair'
        require_relative 'assessment_metro_exact_pair'
        AssessmentMetroExactPair.verify!(source, report, directory)
      end
      if report['metro_candidate_planning'] || report.dig('selection', 'mode') == 'historical_metro_candidate_planning'
        require_relative 'assessment_metro_candidate_compatibility'
        AssessmentMetroCandidateCompatibility.verify_historical!(source, report, directory)
      end
      if report['metro_historical_interval'] || report.dig('selection', 'mode') == 'historical_metro_interval'
        require_relative 'assessment_metro_history'
        AssessmentMetroHistory.verify!(source, report, directory)
      end
      if report['toolchain_catalog_only'] || report.dig('selection', 'mode') == 'toolchain_catalog_only'
        require_relative 'assessment_toolchain_catalog'
        AssessmentToolchainCatalog.verify_live!(source, report, directory)
      end
      if report['official_catalog_checkpoint'] || report.dig('selection', 'mode') == 'official_catalog_rotation'
        require_relative 'assessment_official_catalog_rotation'
        AssessmentOfficialCatalogRotation.verify!(source, report, directory, policy, now: now)
      end
      if (live = report['live_candidate_continuation'])
        require_relative 'assessment_live_candidate_continuation'
        AssessmentLiveCandidateContinuation.new(source, live.fetch('report')).verify!(report, directory)
      end
      if report.dig('catalogs', 'toolchain', 'baseline') && !rotation_input &&
         %w[rotation component exact_version coupled_set].include?(report.dig('selection', 'mode')) &&
         source.files.key?('scripts/maintenance/lib/assessment_toolchain_interval_notes.rb') &&
         !report.dig('catalogs', 'toolchain', 'notes_inventory')
        raise Failure, 'Toolchain notes inventory is missing from the assessed catalog'
      end
      if !rotation_input && report.dig('catalogs', 'toolchain', 'notes_inventory')
        require_relative 'assessment_toolchain_interval_notes'
        AssessmentToolchainIntervalNotes.verify!(report, directory)
      end
      if !rotation_input && report.dig('catalogs', 'toolchain', 'notes_inventory') &&
         source.files.key?('scripts/maintenance/lib/assessment_toolchain_prereleases.rb') &&
         !report.dig('catalogs', 'toolchain', 'prerelease_eligibility')
        raise Failure, 'Toolchain prerelease eligibility inventory is missing'
      end
      if !rotation_input && report.dig('catalogs', 'toolchain', 'prerelease_eligibility')
        require_relative 'assessment_toolchain_prereleases'
        AssessmentToolchainPrereleases.verify!(report, directory)
      end
      if !rotation_input && source.files.key?('scripts/maintenance/lib/assessment_metro_candidate_compatibility.rb') &&
         %w[rotation component exact_version coupled_set].include?(report.dig('selection', 'mode'))
        require_relative 'assessment_metro_candidate_compatibility'
        AssessmentMetroCandidateCompatibility.verify_assessments!(report, directory, required: true)
      end
      report.fetch('assessments').each do |row|
        row.dig('stages', 'evidence', 'files').to_h.each do |file, sha|
          raise Failure, 'Unsafe bundled evidence reference' unless file.match?(%r{\Anative/[0-9a-f]{32}/(?:#{STEP_PATH}/[a-zA-Z0-9_.-]+|result\.json|assessment-advisories-(?:baseline|candidate)\.json)\z})
          full = File.join(directory, file)
          raise Failure, 'Symlinked bundled evidence directory' unless File.realpath(File.dirname(full)) == File.dirname(full)
          reference!(full, sha)
        end
        upstream = row.dig('stages', 'upstream')
        if upstream
          stages = upstream['members'] ? upstream.fetch('members').values : [upstream]
          stages.each do |stage|
            %w[interval_reference authorities_reference].each do |name|
              next unless (ref = stage[name])
              file = ref.fetch('file')
              raise Failure, 'Unsafe upstream assessment reference' unless file.is_a?(String) && file.match?(/\A[a-zA-Z0-9_.-]+\.json\z/)
              reference!(File.join(directory, file), ref.fetch('sha256'))
            end
          end
          if !rotation_input && (metro = upstream['metro_gate'] ? upstream : upstream.dig('members', 'metro'))
            if metro['metro_gate']
              require_relative 'assessment_metro_gate'
              release = if row['component'] == 'metro'
                          row.fetch('release')
                        else
                          version = row.fetch('members').fetch('metro')
                          report.fetch('catalogs').fetch('metro').fetch('releases').find { |entry| entry['version'] == version }
                        end
              AssessmentMetroGate.verify_selected!(report, directory, policy, 'metro', release, metro)
            end
          end
        end
        next unless row['patch_sha256']
        patch = candidate_patch!(source, directory, row)
        if swift_security && row.dig('stages', 'security', 'controlled_checks') == 'passed'
          retained = swift_security.retained_reader(report.fetch('provider_evidence'))
          selections = if report['swift_checkout_providers']
                         AssessmentSwiftProvider.qualification_selections(root, source, patch, row.fetch('stages').fetch('qualification'))
                       end
          checked = swift_security.assess(retained, source: source, row: row, edits: patch, resolver_input: resolver_input, selections: selections)
          raise Failure, 'Controlled Swift security result differs from the sealed responses' unless checked == row.dig('stages', 'security')
        elsif swift_security && row.dig('stages', 'qualification', 'state') == 'complete'
          pending = report['operation_state'] == 'assessment_paused_for_provider' && report['swift_checkout_providers']
          missing = row.dig('stages', 'security', 'swift_sources')
          if report['swift_checkout_providers'] && (pending || missing)
            selections = AssessmentSwiftProvider.qualification_selections(root, source, patch, row.fetch('stages').fetch('qualification'))
            pending = if pending
                        selections.values.all? { |phase| phase['state'] == 'complete' }
                      else
                        missing == selections && selections.values.any? { |phase| phase['state'] == 'incomplete' }
                      end
          end
          raise Failure, 'Paired Clocks qualification lacks the controlled security result' unless pending
        elsif (swift_sources = row.dig('stages', 'security', 'swift_sources')) && !swift_security
          require_relative 'assessment_swift_provider'
          verify_swift_source_security!(root, source, directory, report, row, patch, swift_sources)
        end
        if (resolution = row.dig('stages', 'swift_resolution'))
          verify_swift_resolution!(report, row, directory, patch, resolution, resolver_input: resolver_input)
        end
      end
      report.fetch('assessments').each do |row|
        if (range = row.dig('stages', 'security', 'current_compiler_ranges'))
          require_relative 'release_assessment'
          require_relative 'assessment_publication_queue'
          directory_evidence = File.join(directory, 'evidence')
          queue = AssessmentPublicationQueue.read(File.join(directory_evidence, 'publication-queue.json'))
          checked = AssessmentPublicationQueue.current_range_proof(directory_evidence, range.fetch('sha256'),
            policy_sha256: report.fetch('policy_sha256'), registry: queue.fetch('binding').fetch('registry'),
            specifications: queue.fetch('specifications'), now: now, max_age: policy.fetch('release_evidence_max_age_hours') * 3600)
          unless checked == queue['current_compiler_ranges'] && checked.except('references') == range &&
                 queue.dig('binding', 'named_publications') == named &&
                 queue.dig('binding', 'source_sha256') == report['source_sha256'] &&
                 queue.dig('binding', 'qualification_result', 'sha256') == row.dig('stages', 'qualification', 'result_sha256')
            raise Failure, 'Assessment compiler range evidence changed'
          end
        end
        qualification = row.dig('stages', 'qualification')
        next unless qualification && qualification['run_id']
        if actions
          input = qualification.fetch('actions_input')
          unless input['file'] == AssessmentActions::CHECK_INPUT &&
                 [row['component'], row['action'], row['baseline'], row.dig('release', 'version')] ==
                   [AssessmentActions::COMPONENT, actions.action, actions.baseline, actions.candidate]
            raise Failure, 'Controlled Actions qualification scope changed'
          end
          file = File.join(directory, input.fetch('file'))
          reference!(file, input.fetch('sha256'))
          revisions = actions.retained_revisions(report.fetch('provider_evidence'))
          unless revisions == row.dig('stages', 'upstream', 'fixture_revisions') &&
                 JSON.parse(File.read(file)) == actions.check_input(source, candidate_patch!(source, directory, row), revisions)
            raise Failure, 'Controlled Actions qualification binding changed'
          end
        end
        if (input = qualification['maven_input'])
          raise Failure, 'Unsafe Maven qualification input reference' unless fixture && input['file'] == 'maven-qualification-input.json'

          reference!(File.join(directory, input.fetch('file')), input.fetch('sha256'))
        end
        id = qualification['run_id']
        raise Failure, 'Invalid qualification run ID' unless id.match?(/\A[0-9a-f]{32}\z/)
        if reasons.empty? && row.dig('stages', 'security', 'advisories')
          require_relative 'assessment_embedded_publisher_verification'
          AssessmentEmbeddedPublisherVerification.verify!(root, directory, row, report, now: now,
            max_age: policy.fetch('release_evidence_max_age_hours') * 3600)
        end
        if (range = row.dig('stages', 'security', 'prioritized_gradle_compiler'))
          require_relative 'release_assessment'
          require_relative 'assessment_security'
          checker = AssessmentSelectedArchiveRanges.new(root, policy_sha256: report.fetch('policy_sha256'),
            max_age_seconds: policy.fetch('release_evidence_max_age_hours') * 3600)
          checked = checker.verify_packet_proof(File.join(directory, 'evidence'), identity: range.fetch('identity'), now: now)
          raise Failure, 'Assessment Gradle compiler range evidence changed' unless checked == range

          %w[baseline candidate].each do |phase|
            relative = "native/#{id}/assessment-advisories-#{phase}.json"
            sha = row.dig('stages', 'evidence', 'files', relative)
            file = File.join(directory, relative)
            reference!(file, sha)
            receipt = JSON.parse(File.read(file))
            selected = receipt.fetch('byte_references').fetch('references').any? do |entry|
              entry['build_selected'] == true && entry.slice(*checked.keys) == checked
            end
            unless selected && receipt['prioritized_gradle_compiler'] == checked && sha == row.dig('stages', 'security', 'advisories', phase, 'receipt_sha256')
              raise Failure, 'Assessment Gradle compiler does not match both selected phases'
            end
          end
        end
        if (native = qualification['native_checkpoint'])
          file = if rotation && resolver_input && qualification == row.dig('stages', 'swift_resolution', 'qualification')
                   AssessmentSwiftResolver::CHECKPOINT
                 else
                   'native-checkpoint.json'
                 end
          verify_native_checkpoint!(directory, report.fetch('run_id'), qualification, native, file)
        end
        result = File.join(root, '.maintenance', 'runs-release-assessment', id + '.result.json')
        reference!(result, qualification.fetch('result_sha256'))
        refs = qualification.fetch('evidence_refs')
        full_swift_lock = swift_security&.full_lock? && qualification['state'] == 'complete'
        if (full_swift_lock || maven_cache_seed && qualification['state'] == 'complete') &&
           refs.map { |ref| File.basename(File.dirname(ref.fetch('file'))) }.sort != %w[baseline-toolchain-mobile candidate-toolchain-mobile]
          raise Failure, 'Mobile qualification requires both phase receipts'
        end
        refs.each do |ref|
          relative = ref.fetch('file')
          raise Failure, 'Unsafe qualification evidence reference' unless relative.match?(%r{\A\.maintenance/runs-release-assessment/#{id}/#{STEP_PATH}/evidence\.json\z})
          file = File.join(root, relative)
          reference!(file, ref.fetch('sha256'))
          evidence = JSON.parse(File.read(file))
          evidence.values.grep(Hash).select { |value| value.key?('file') && value.key?('sha256') }.each do |value|
            name = value.fetch('file')
            raise Failure, 'Unsafe native evidence reference' unless name.match?(/\A[a-z][a-z0-9-]*\.json\z/)
            reference!(File.join(File.dirname(file), name), value.fetch('sha256'))
          end
          evidence.fetch('commands', []).each do |command|
            name = command.fetch('log')
            raise Failure, 'Unsafe native command log reference' unless name.match?(/\A[a-z][a-z0-9-]*\.log\z/)
            reference!(File.join(File.dirname(file), name), command.fetch('sha256'))
          end
          if maven_cache_seed && qualification['state'] == 'complete'
            phase = File.basename(File.dirname(file)).delete_suffix('-toolchain-mobile')
            receipt = evidence.fetch('maven-cache-seed')
            unless receipt['file'] == 'maven-cache-seed.json' &&
                   JSON.parse(File.read(File.join(File.dirname(file), receipt['file']))) == AssessmentMavenCacheSeed.phase_receipt(maven_cache_seed, phase)
              raise Failure, 'Maven cache seed phase receipt changed'
            end
          end
          official_swift = if report['swift_git']
                             { 'component' => row['component'], 'patch_sha256' => row['patch_sha256'],
                               'selection' => report.fetch('swift_resolution_candidate') }
                           end
          if (swift_binding = swift_mobile || report['clocks_historical_native'] || official_swift) && qualification['state'] == 'complete'
            bound_security = row.dig('stages', 'security', 'controlled_checks') == 'passed'
            verify_swift_mobile_check!(swift_binding, row, source, directory, evidence, File.dirname(file),
              full_lock: full_swift_lock && bound_security, verify_lock_pins: report.key?('clocks_historical_native') || !!official_swift)
            if report['swift_mobile_build_maven'] && evidence.dig('environment', 'swift_mobile_build_maven') != report['swift_mobile_build_maven']
              raise Failure, 'Swift mobile build Maven endpoint changed'
            end
          end
        end
      end
      if report.dig('controlled_apply', 'state') == 'complete' && reasons.empty?
        require_relative 'assessment_controlled_apply'
        rows = report.fetch('assessments').select { |row| row['assessment_started'] }
        unless rows.one? && AssessmentControlledApply.project(source, directory, report, rows.first) == report['controlled_apply']
          raise Failure, 'Controlled apply scope differs from the sealed evidence'
        end
      end
      source.verify!
      raise Failure, 'Assessment source Git identity changed during verification' unless source.git_identity == binding
      { 'schema' => 1, 'state' => reasons.empty? ? 'packet_verified' : 'incomplete', 'packet_sha256' => expected,
        'assessment_state' => report['state'], 'reasons' => reasons.uniq, 'adoption_authorized' => false, 'pr_creation_authorized' => false }
    rescue KeyError, TypeError, JSON::ParserError, URI::InvalidURIError, ArgumentError, Errno::ENOENT
      raise Failure, 'Malformed or missing assessment packet/evidence'
    end

    def verify_native_checkpoint!(directory, run_id, qualification, native, file)
      raise Failure, 'Unsafe native checkpoint reference' unless native['file'] == file

      path = File.join(directory, file)
      reference!(path, native.fetch('sha256'))
      data = JSON.parse(File.read(path))
      attempts = native.fetch('attempts')
      unless data.delete('sha256') == Maintenance.digest(data) &&
             data.values_at('schema', 'assessment_run_id', 'executor_binding', 'attempts') ==
               [1, run_id, qualification.fetch('binding'), attempts] &&
             attempts.is_a?(Array) && attempts.size.between?(1, 2) && attempts.uniq == attempts &&
             attempts.all? { |attempt| attempt.is_a?(String) && attempt.match?(/\A[0-9a-f]{32}\z/) } &&
             attempts.last == qualification.fetch('run_id')
        raise Failure, 'Native checkpoint does not match the qualification result'
      end
    end

    def verify_swift_source_security!(root, source, directory, report, row, patch, recorded)
      qualification = row.fetch('stages').fetch('qualification')
      selections = AssessmentSwiftProvider.qualification_selections(root, source, patch, qualification)
      unless AssessmentSwiftProvider.replay_sources(directory, report, selections) == recorded
        raise Failure, 'Swift selected source verification differs from the retained responses'
      end
      selections.each do |phase, selection|
        advisory = row.fetch('stages').fetch('security').fetch('advisories').fetch(phase)
        file = File.join(root, '.maintenance', 'runs-release-assessment', qualification.fetch('run_id'), "assessment-advisories-#{phase}.json")
        reference!(file, advisory.fetch('receipt_sha256'))
        receipt = JSON.parse(File.read(file))
        queries = receipt.fetch('queries').select { |query| query.key?('commit') }
        inputs = AssessmentSwiftProvider.query_inputs(selection.fetch('pins'))
        unless queries.sort_by { |query| query.fetch('commit') } == inputs.fetch('queries').sort_by { |query| query.fetch('commit') } &&
               receipt.fetch('origins').slice(*inputs.fetch('origins').keys) == inputs.fetch('origins')
          raise Failure, 'Swift advisory query coverage differs from the selected checkouts'
        end
      end
    end

    def verify_swift_mobile_check!(binding, row, source, directory, evidence, step_directory, full_lock: false, verify_lock_pins: false)
      selected = binding.fetch('selection')
      phase = evidence.fetch('phase')
      lock = candidate_patch!(source, directory, row).find { |edit| edit['path'] == AssessmentSwiftResolver::LOCK }
      receipt = evidence.fetch('swift-locked-input')
      unless %w[baseline candidate].include?(phase) && lock && receipt['file'] == 'swift-locked-input.json' &&
             row.values_at('component', 'baseline', 'patch_sha256') == [binding['component'], selected['baseline'], binding['patch_sha256']] &&
             row.dig('release', 'version') == selected['version'] &&
             row.dig('stages', 'upstream', 'candidate_commit') == selected['revision']
        raise Failure, 'Swift mobile check scope changed'
      end
      path = File.join(step_directory, receipt.fetch('file'))
      reference!(path, receipt.fetch('sha256'))
      selection = JSON.parse(File.read(path))
      revision = phase == 'candidate' ? selected.fetch('revision') : row.dig('stages', 'upstream', 'baseline_commit')
      version = selected.fetch(phase == 'candidate' ? 'version' : 'baseline')
      digest = lock.fetch(phase == 'candidate' ? 'after_sha256' : 'before_sha256')
      checks = evidence.fetch('commands').select { |command| command.values_at('exit', 'classification') == [0, 'passed'] }
      unless selection.values_at('phase', 'identity', 'version', 'checkout_revision', 'lock_sha256', 'checks') ==
               [phase, selected.fetch('identity'), version, revision, digest, %w[swift-lock-resolution ios-test ios-build-debug]] &&
             (%w[android-test android-build-debug swift-lock-resolution ios-test ios-build-debug] - checks.map { |command| command['check'] }).empty?
        raise Failure, 'Swift mobile lock, checkout or paired check receipt changed'
      end
      return unless full_lock || verify_lock_pins

      bytes = phase == 'candidate' ? lock.fetch('content') : File.binread(File.join(source.root, lock.fetch('path')))
      pins = AssessmentSwiftResolver.locked_source_pins(bytes)
      unless selection['pins'] == pins && File.basename(step_directory) == "#{phase}-toolchain-mobile"
        raise Failure, 'Swift lock source coverage differs from the selected checkout set'
      end
      return unless full_lock

      security = row.fetch('stages').fetch('security').fetch('fixture_advisories').fetch(phase)
      security_pins = security.fetch('pins').transform_values { |proof| proof.slice('repository', 'version', 'revision') }
      unless security_pins == pins
        raise Failure, 'Swift lock source and advisory coverage differ from the selected checkout set'
      end
    end

    def verify_swift_resolution!(report, row, directory, patch, resolution, resolver_input:)
      selection = resolution.fetch('selection')
      qualification = resolution.fetch('qualification')
      id = qualification.fetch('run_id')
      unless resolver_input && id.match?(/\A[0-9a-f]{32}\z/) && selection == report['swift_resolution_candidate'] &&
             selection.values_at('identity', 'baseline', 'version', 'revision') ==
               [ReleaseWatch::SWIFT_PACKAGES[row['component']], row['baseline'], row.dig('release', 'version'), row.dig('stages', 'upstream', 'candidate_commit')] &&
             qualification.values_at('baseline', 'candidate', 'state') == %w[passed passed complete]
        raise Failure, 'Swift resolution selection or qualification changed'
      end
      verify_native_checkpoint!(directory, report.fetch('run_id'), qualification, qualification.fetch('native_checkpoint'), AssessmentSwiftResolver::CHECKPOINT)
      lock_path = "native/#{id}/steps/candidate-swift-resolver/#{AssessmentSwiftResolver::RESOLVED}"
      raise Failure, 'Unsafe Swift resolver lock reference' unless resolution['lock_file'] == lock_path

      files = resolution.fetch('evidence').fetch('files')
      files.each do |file, sha|
        unless file.match?(%r{\Anative/#{id}/(?:result\.json|steps/(?:baseline|candidate)-swift-resolver/[a-zA-Z0-9_.-]+)\z})
          raise Failure, 'Unsafe Swift resolver evidence reference'
        end
        reference!(File.join(directory, file), sha)
      end
      %w[baseline candidate].each do |phase|
        ref = qualification.fetch('evidence_refs').find { |entry| entry.fetch('file').end_with?("/#{phase}-swift-resolver/evidence.json") }
        name = "native/#{id}/steps/#{phase}-swift-resolver/evidence.json"
        raise Failure, 'Swift resolver check receipt changed' unless ref && files.fetch(name) == ref.fetch('sha256')
      end
      lock = JSON.parse(File.read(File.join(directory, 'swift-solver-lock.json'))).fetch('content')
      unless files.fetch("native/#{id}/result.json") == qualification.fetch('result_sha256') &&
             files.fetch(lock_path) == Digest::SHA256.hexdigest(lock) &&
             qualification.dig('binding', 'patch_sha256') == Maintenance.digest(patch.reject { |edit| edit['path'] == AssessmentSwiftResolver::LOCK }) &&
             patch.any? { |edit| edit.values_at('path', 'content') == [AssessmentSwiftResolver::LOCK, lock] }
        raise Failure, 'Swift resolver output does not match the candidate patch'
      end
    end

    def status(root, id)
      raise Failure, 'Invalid assessment run ID' unless id.match?(/\A[0-9a-f]{32}\z/)

      file = File.join('.maintenance', 'release-assessments', id, 'report.json')
      unless File.file?(File.join(root, file))
        folder = File.join(root, File.dirname(file))
        checkpoint_path = File.join(folder, 'followup-checkpoint.json')
        if File.file?(checkpoint_path) && File.realpath(checkpoint_path) == checkpoint_path && File.size(checkpoint_path) <= 4 * 1024 * 1024
          checkpoint = JSON.parse(File.read(checkpoint_path))
          raise Failure, 'Follow-up status checkpoint changed' unless checkpoint.delete('sha256') == Maintenance.digest(checkpoint)

          return { 'run_id' => id, 'state' => 'running', 'operation_state' => 'assessment_followups_checkpointed',
            'completed_followups' => checkpoint.fetch('completed').keys, 'adoption_authorized' => false }
        end
      end
      report, _, = read(File.realpath(root), file)
      raise Failure, 'Assessment run identity changed' unless report['run_id'] == id

      report.slice('run_id', 'created_at', 'selection', 'inventory', 'candidate_plan', 'bundler_input', 'maven_fixture', 'rotation_fixture', 'actions_fixture', 'review_queue', 'operation_state', 'resume_phase', 'packet_sha256', 'gaps',
        'provider_requests', 'provider_charged_bytes', 'provider_deadline_at', 'provider_budget', 'decision', 'assessment_prerequisite_complete', 'adoption_authorized', 'controlled_apply').merge(
          'state' => report.fetch('state', 'running'),
          'request_limit' => report.dig('bounds', 'official_evidence_api_requests'),
          'report' => file,
          'candidates' => report.fetch('assessments').filter_map do |row|
            next unless row['assessment_started'] || %w[exact_version coupled_set].include?(report.dig('selection', 'mode'))

            row.slice('component', 'baseline', 'release', 'decision', 'members').merge('stages' => row.fetch('stages').transform_values { |stage| stage['state'] })
          end)
    rescue SystemCallError, JSON::ParserError, KeyError
      raise Failure, 'Assessment checkpoint is missing or malformed'
    end
  end
end
