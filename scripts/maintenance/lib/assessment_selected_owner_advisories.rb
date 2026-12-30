# frozen_string_literal: true

require_relative 'assessment_metro_owner_advisories'
require_relative 'assessment_advisory_replay'

module Maintenance
  # Rebuild the paired advisory plan from the verified local selections.
  # Retained answers keep their original timestamps and query positions.
  module AssessmentSelectedOwnerAdvisories
    RESOLVER = AssessmentMetroOwnerAdvisories
    PLAN = 'selected-advisory-plan.json'
    module_function

    def phase_plan(input, libraries, compile, runtime, plugins, bootstrap, embedded, original)
      comparison = embedded.fetch('comparison')
      raise Failure, 'Selected embedded ownership is incomplete' unless comparison['state'] == 'complete'

      claims = comparison.fetch('archives').flat_map { |archive| archive.fetch('claims') }
      owners = {
        'verified_compiler_library' => libraries.fetch('bindings').filter_map { |row| row.dig('lead', 'component') if row['verified'] },
        'verified_compiler_plugin_publication' => plugins.fetch('references').map { |ref| ref.fetch('component') },
        'verified_swift_exporter_compile_library' => matched_components(compile),
        'verified_swift_exporter_runtime_library' => matched_components(runtime),
        'independently_reviewed_bootstrap_member' => bootstrap,
        'verified_embedded_member' => matched_components('bindings' => claims),
        'verified_embedded_publisher_overlay' => claims.filter_map { |claim| claim.dig('relocation', 'alternate_component') if claim['state'] == 'matched' },
        'verified_embedded_container' => embedded.fetch('conflicts').map { |conflict| conflict.fetch('outer_component') }
      }
      result = RESOLVER.merge_owners(input, owners)
      original_queries = original.fetch('queries')
      unless (original_queries - result.fetch('queries')).empty? &&
        result.fetch('queries').size <= AssessmentSecurity::ADVISORY_QUERY_LIMIT
        raise Failure, 'Regenerated advisory queries lost captured scope or exceeded the query limit'
      end
      result
    end

    def matched_components(proof)
      proof.fetch('bindings').filter_map { |row| row['component'] if row['state'] == 'matched' }
    end

    def collect(output, plan, parent, directory, original, budget, as_of:, max_age:, http:)
      checkpoint(output, plan, budget, verify: !http)
      captured = AssessmentMetroSecurityReplay.capture_time(parent)
      evidence = AssessmentAdvisoryReplay::RetainedAdvisories.new(File.join(directory, 'evidence'), parent.fetch('provider_evidence'),
        original, capture_end: captured, max_age: max_age)
      retained = AssessmentSecurity.collect_advisories(evidence, original.transform_values { |phase| phase.slice('queries', 'origins') }, now: captured)
      fields = %w[queries_sha256 batches records findings]
      unless retained.all? { |phase, receipt| receipt['advisory_state'] == 'complete' && receipt.values_at(*fields) == original.fetch(phase).values_at(*fields) }
        raise Failure, 'Retained advisory responses differ from their sealed capture'
      end

      result = RESOLVER.resolve_from_retained(plan, retained.values, as_of: as_of, max_age: max_age, include_phase_results: true) do
        http || AssessmentMetroSecurityRefresh::Reader.new(File.join(output, 'evidence'), budget.fetch('receipts'))
      end
      result['plan_sha256'] = Maintenance.digest(plan)
      result['retained_responses_verified'] = evidence.verified_count
      result
    rescue RESOLVER::ProviderInterrupted => error
      AssessmentSwiftProvider.pause_if_retryable!(http, plan.keys.to_h { |phase| [phase, error.message] }) if http
      raise
    end

    def checkpoint(output, plan, budget, verify:)
      path = File.join(output, PLAN)
      expected = { 'binding' => budget.slice('binding', 'deadline_at', 'request_limit', 'byte_limit'), 'phases' => plan }
      if File.exist?(path) || File.symlink?(path) || verify
        actual = AssessmentBootstrapOwnership.read_json(path, 8 * 1024 * 1024, Maintenance.file_sha(path))
        raise Failure, 'Selected advisory plan checkpoint changed' unless actual == expected
      else
        RunStore.atomic(path, expected)
      end
    end

    def reconcile_provider_diagnostics(security, original)
      remaining = security.fetch('swift_sources').values.flat_map { |phase| phase.fetch('gaps') }
      remaining.concat(security.fetch('paired_publisher_followup', {}).fetch('gaps', []))
      remaining << security.dig('android_sdk_platform', 'reason') if security.dig('android_sdk_platform', 'reason')&.start_with?('provider_')
      phases = security.fetch('advisories').to_h do |phase, receipt|
        provenance = security.fetch('provenance').fetch(phase)
        history = reconcile_phase(receipt, provenance, original.fetch(phase))
        remaining.concat(receipt.fetch('reasons'), provenance.fetch('gaps'))
        [phase, history]
      end
      cleared = phases.values.flat_map { |history| history.fetch('reconciled', []) }
      security['gaps'] = ((security.fetch('gaps') - cleared) | remaining).sort
      if security.fetch('gaps').empty? && security.fetch('advisories').values.all? { |phase| phase['state'] == 'provider_complete' } &&
        security.dig('finding_delta', 'state') == 'complete'
        security['state'] = 'complete'
      end
      phases
    end

    def reconcile_phase(receipt, provenance, original)
      return {} unless receipt['advisory_state'] == 'complete' &&
        AssessmentSecurity.complete_selected_scope?(receipt, provenance.fetch('observed_owner_inputs'))

      libraries = receipt.fetch('compiler_library_ownership')
      previous_libraries = original.fetch('compiler_library_ownership')
      runtime = AssessmentSwiftExporterRuntime::PROOF
      earlier_runtime = previous_libraries.fetch(runtime).fetch('gaps')
      earlier_archives = original.fetch('byte_references').fetch('gaps')
      other_library_gaps = previous_libraries.except(runtime).values.grep(Hash).flat_map { |proof| Array(proof['gaps']) }
      reconciled_runtime = []
      if libraries.dig(runtime, 'state') == 'matched' &&
        previous_libraries.fetch('references').all? { |reference| reference['state'] == 'collected' } &&
        previous_libraries.dig('publication_queue', 'pending_publications') == 0
        reconciled_runtime = earlier_runtime - other_library_gaps
        libraries['gaps'] -= reconciled_runtime
        libraries['selected_classpath_proven'] = libraries.fetch('gaps').empty?
      end

      protected_gaps = libraries.fetch('gaps') | provenance.fetch('gaps') |
        %w[compiler_plugin_ownership non_jar_ownership paired_publisher_followup].flat_map { |key| Array(original.dig(key, 'gaps')) }
      reconciled = ((earlier_archives | reconciled_runtime) & receipt.fetch('reasons')) - protected_gaps
      receipt['reasons'] = ((receipt.fetch('reasons') - reconciled) | protected_gaps).sort
      receipt['state'] = 'provider_complete' if receipt.fetch('reasons').empty?
      { 'archive_attempt_gaps' => earlier_archives, 'exporter_runtime_attempt_gaps' => earlier_runtime,
        'reconciled' => reconciled.sort }
    end
  end
end
