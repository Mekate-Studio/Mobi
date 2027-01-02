# frozen_string_literal: true

require_relative 'core'

module Maintenance
  # This is an evidence index, never a second assessment or approval gate.
  module AssessmentCompletion
    COMPONENTS = %w[metro tca clocks concurrency_extras toolchain kotlin].freeze
    SUPPORT = %w[impact constraints qualification cleanup evidence].freeze
    PROVENANCE_GAPS = %w[android_app_aar_selected_owners_unproven android_app_aar_compiler_member_bytes_unproven android_app_checksum_jar_selected_owners_unproven android_geojson_compiler_bytes_unproven
      android_app_runtime_jar_selected_owners_unproven android_app_stdlib_selected_owners_unproven android_app_jvm_system_image_bytes_unproven
      android_output_directory_compile_time_bytes_unproven android_resource_jar_compile_time_bytes_unproven android_sdk_platform_compile_time_bytes_unproven
      android_sdk_platform_publisher_binding_unproven archive_count_limit archive_inspection_byte_limit compiler_directory_or_empty_input_owner_unproven
      compiler_library_archive_owner_unverified compiler_library_input_fingerprint_unavailable
      complete_selected_classpaths_unproven delegated_transform_or_agp_conditions_unproven
      delegated_uncollected_configurations embedded_claims_need_independent_byte_attribution
      implicit_compiler_inputs_not_enumerated jvm_compiler_defining_jar_bytes_unproven native_compiler_defining_jar_bytes_unproven native_compiler_runtime_jdk_bytes_unproven shared_android_jvm_system_image_bytes_unproven swift_export_app_archive_bytes_unproven ios_app_link_driver_bytes_unproven ios_app_linker_bytes_unproven ios_app_libsystem_stub_bytes_unproven ios_app_libcpp_stub_bytes_unproven
      ios_app_libobjc_stub_bytes_unproven ios_app_sdk_stub_inventory_unproven swift_export_native_stdlib_bytes_unproven
      swift_export_platform_klib_bytes_unproven swift_export_skparagraph_members_unproven
      swift_exporter_compile_classpath_owners_unproven swift_exporter_runtime_classpath_owners_unproven swift_exporter_jvm_system_image_bytes_unproven swift_exporter_runtime_jdk_bytes_unproven
      local_klib_compile_time_bytes_unproven local_klib_trace_binding_mismatch
      maplibre_android_compiler_member_bytes_unproven maplibre_android_transform_bytes_unproven
      simulator_test_link_stdlib_bytes_unproven simulator_test_link_executable_bytes_unproven simulator_test_executable_output_bytes_unproven simulator_test_link_platform_klib_bytes_unproven
      non_jar_downloaded_artifact_owner_provenance_unassigned
      selected_build_owner_classpaths_unproven selected_maven_owner_unassigned unassigned_archive_metadata
      swift_checkout_manifest_mismatch swift_checkout_missing swift_checkout_phase_mismatch swift_checkout_revision_mismatch swift_checkout_source_unavailable
      swift_checkout_witness_checks_incomplete swift_checkout_witness_lock_mismatch swift_checkout_witness_missing swift_lock_changed_during_xcode_checks
      swift_official_commit_or_tree_mismatch
      unsupported_library_cache_layout unsupported_library_classifier_or_member unverified_maven_reference_bytes].freeze
    PROVIDER_GAPS = %w[maven_reference_budget archive_references_deferred_for_publications pagination_incomplete publication_archive_size_hint_insufficient publication_compact_checksum_response_limit publication_icu4j_jar_attempt_unconfirmed publication_maplibre_archive_attempt_unconfirmed publication_selected_input_reserve publication_swift_exporter_jar_attempt_unconfirmed publication_total_byte_budget publication_whole_file_exceeds_body_limit].freeze
    PHASES = %w[baseline candidate].freeze
    SCHEMA = 2
    TCA_HANDOFF = {
      'scope' => 'historical_workflow_capability',
      'component' => 'tca', 'baseline' => '1.26.2', 'candidate' => '1.27.1',
      'packet_sha256' => 'ef1a36652d7c5835503e474f4217fb6130988a3a1f777630b3e7e8cc0663eb02',
      'patch_sha256' => 'b296da2b8a65cf22a988fe00a1ebe956e6ea5b4f43c2718eb7011face01fcfa4',
      'diff_sha256' => 'cf03a494346122defb9715b617f209f520d67f01c0e6bef384e071e9416165ce',
      'pull_request' => 'https://github.com/Mekate-Studio/Mobi/pull/255'
    }.freeze
    module_function

    def provider_gap?(gap)
      PROVIDER_GAPS.include?(gap) || gap.match?(/\Aprovider_[a-z0-9_]+\z/)
    end

    def blocker(path, value, expected)
      gaps = Array(value && value['gaps'])
      return if value && value['state'] == expected && gaps.empty?
      { 'path' => path, 'state' => value ? value['state'] : 'missing', 'gaps' => gaps }
    end

    def milestone(id, title, blockers, code)
      { 'id' => id, 'title' => title, 'state' => blockers.empty? ? 'complete' : 'incomplete',
        'blockers' => blockers, 'code' => code, 'acceptance' => 'docs/maintenance/maintenance-completion.md#' + id.downcase }
    end

    def build(report, components:, schema: SCHEMA)
      raise Failure, 'Unsupported completion index schema' unless [1, SCHEMA].any? { |supported| supported.eql?(schema) }

      started = report.fetch('assessments').each_with_index.select { |row, _| row['assessment_started'] }
      upstream = components.filter_map { |name| blocker('catalogs.' + name, report.fetch('catalogs')[name], 'collected') }
      provenance = []; providers = []; support = []; candidates = []
      started.each do |row, index|
        path = 'assessments[' + index.to_s + '].stages.'
        stages = row.fetch('stages'); security = stages['security'] || {}
        upstream << blocker(path + 'upstream', stages['upstream'], 'complete')
        SUPPORT.each do |stage|
          result = stages[stage] || {}
          support << { 'path' => path + stage, 'stage' => stage, 'state' => result.fetch('state', 'missing'),
            'gaps' => Array(result['gaps']), 'reason' => result['reason'] }
        end
        gaps = Array(security['gaps']) + PHASES.flat_map do |phase|
          Array(security.dig('provenance', phase, 'gaps')) + Array(security.dig('advisories', phase, 'reasons'))
        end
        gaps = gaps.uniq.sort
        known = gaps.select { |gap| PROVENANCE_GAPS.include?(gap) }
        provider = gaps.select { |gap| provider_gap?(gap) }
        # New requirements stay blocking until their meaning is deliberately mapped.
        unknown = gaps - known - provider
        absent_provenance = PHASES.reject do |phase|
          evidence = security.dig('provenance', phase)
          evidence.is_a?(Hash) && evidence['gaps'].is_a?(Array) && evidence['provenance_sha256'].to_s.match?(/\A[0-9a-f]{64}\z/)
        end
        if known.any? || unknown.any? || absent_provenance.any?
          provenance << { 'path' => path + 'security', 'gaps' => known, 'unmapped_gaps' => unknown, 'missing_or_incomplete_phases' => absent_provenance }
        end
        advisory_phases = PHASES.to_h { |phase| [phase, security.dig('advisories', phase, 'advisory_state') || 'missing'] }
        comparison = security.dig('finding_delta', 'state') || 'missing'
        if security['state'] != 'complete' || gaps.any? || advisory_phases.values.any? { |state| state != 'complete' } || comparison != 'complete'
          providers << { 'path' => path + 'security', 'state' => security.fetch('state', 'missing'), 'gaps' => provider,
            'unmapped_gaps' => unknown, 'advisory_phases' => advisory_phases, 'comparison_state' => comparison }
        end
        candidates << { 'component' => row['component'], 'version' => row.dig('release', 'version'), 'path' => path.delete_suffix('.stages.'),
          'decision' => row['decision'], 'advisory_phases' => advisory_phases, 'blocking_finding_count' => Array(security['blocking_findings']).size }
      end
      if started.empty?
        [upstream, provenance, providers].each { |rows| rows << { 'path' => 'assessments', 'gaps' => ['no_started_candidate'] } }
      end
      milestones = [
        milestone('MNT-01', 'Official release and interval evidence', upstream.compact, ['scripts/maintenance/lib/release_assessment.rb', 'scripts/maintenance/lib/assessment_release_identity.rb', 'scripts/maintenance/lib/assessment_authorities.rb']),
        milestone('MNT-02', 'Selected-input provenance', provenance, ['scripts/maintenance/assessment_provenance.py', 'scripts/maintenance/lib/assessment_ownership.rb', 'scripts/maintenance/lib/assessment_classpaths.rb', 'scripts/maintenance/lib/assessment_compiler_libraries.rb', 'scripts/maintenance/lib/assessment_android_app_ownership.rb']),
        milestone('MNT-03', 'Security and provider coverage', providers, ['scripts/maintenance/lib/assessment_security.rb', 'scripts/maintenance/lib/assessment_publication_queue.rb'])
      ]
      milestones[2]['blocked_by'] = provenance.empty? ? [] : ['MNT-02']
      handoff_blockers = schema == 1 ? [{ 'path' => 'workflow', 'gaps' => ['live_exact_packet_apply_and_pr_unproven'] }] : []
      handoff = milestone('MNT-04', 'Approval-to-adoption handoff', handoff_blockers,
        ['scripts/maintenance/dependencies.rb', 'scripts/maintenance/lib/assessment_adoption_apply.rb'])
      handoff['workflow_evidence'] = TCA_HANDOFF.dup if schema == SCHEMA
      handoff['controlled_apply_scope'] = report['controlled_apply'].slice('state', 'check_scope') if report['controlled_apply']
      milestones << handoff
      report_blockers = Array(report['gaps']).dup
      report_blockers << 'no_started_candidate' if started.empty?
      report_blockers << 'assessment_operation_failed' if report['operation_state'] == 'assessment_operation_failed'
      binding = report.slice('run_id', 'source_sha256', 'policy_sha256', 'git')
      bound = binding['run_id'].to_s.match?(/\A[0-9a-f]{32}\z/) &&
        %w[source_sha256 policy_sha256].all? { |key| binding[key].to_s.match?(/\A[0-9a-f]{64}\z/) } &&
        binding.dig('git', 'head').to_s.match?(/\A[0-9a-f]{40}\z/) && binding.dig('git', 'index_sha256').to_s.match?(/\A[0-9a-f]{64}\z/)
      report_blockers << 'source_binding_missing' unless bound
      complete = milestones.all? { |row| row['state'] == 'complete' } && report_blockers.empty? &&
        support.any? && support.all? { |row| row['state'] == 'complete' } && report['state'] == 'complete'
      { 'schema' => schema, 'state' => complete ? 'complete' : 'incomplete', 'role' => 'informational_completion_index', 'source_binding' => binding,
        'reported_assessment_state' => report.fetch('state', 'running'),
        'reported_assessment_prerequisite_complete' => report['assessment_prerequisite_complete'] == true,
        'report_blockers' => report_blockers.uniq.sort, 'milestones' => milestones, 'supporting_stages' => support, 'candidates' => candidates,
        'human_decisions' => %w[adoption age_risk_exceptions merge signing_delivery workaround_retirement] }
    end

    def summary(value)
      handoff_status = if value['schema'] == SCHEMA
                         "The live TCA handoff is documented in [PR #255](#{TCA_HANDOFF.fetch('pull_request')}). Each candidate still requires its own apply and PR approvals."
                       else
                         'The approval-to-adoption handoff has a controlled apply path. Live application and PR creation remain open.'
                       end
      lines = ['', '## Maintenance completion', '', 'Informational index; criteria: [maintenance completion](../../../docs/maintenance/maintenance-completion.md).',
        handoff_status,
        '', '| Milestone | State | Blocker groups |', '| --- | --- | --- |']
      value.fetch('milestones').each { |row| lines << '| ' + [row['id'] + ' ' + row['title'], row['state'], row['blockers'].size.to_s].join(' | ') + ' |' }
      support = value.fetch('supporting_stages')
      lines << '' << "Supporting candidate stages complete: #{support.count { |row| row['state'] == 'complete' }}/#{support.size}; report blockers: #{value['report_blockers'].size}. Full paths, gaps and decisions remain in report.json."
      lines
    end
  end
end
