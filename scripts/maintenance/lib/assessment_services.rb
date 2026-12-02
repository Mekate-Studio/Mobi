# frozen_string_literal: true

require_relative 'assessment_ownership'

module Maintenance
  module AssessmentServices
    MAX_TEXT = 8 * 1024 * 1024
    MAX_OUTPUT = 4 * 1024 * 1024
    MAX_CHANGES = 64
    MAX_ROWS = 512
    module_function

    def inventory(body, seconds: 10)
      raise Failure, 'service_archive_body_limit' unless body.is_a?(String) && body.bytesize.positive? && body.bytesize <= 8 * 1024 * 1024
      raise Failure, 'service_archive_inspection_deadline' unless seconds.is_a?(Numeric) && seconds.positive? && seconds.finite?
      helper = File.expand_path('../assessment_services.py', __dir__)
      out, _err, status = Open3.capture3({ 'PYTHONDONTWRITEBYTECODE' => '1', 'PATH' => '/usr/bin:/bin' }, '/usr/bin/python3', helper, [seconds, 10].min.to_s, stdin_data: body, binmode: true, unsetenv_others: true)
      raise Failure, 'service_archive_inspection_failed_or_timed_out' unless status.success? && out.bytesize <= 2 * 1024 * 1024
      data = JSON.parse(out)
      raise Failure, data.fetch('reason') unless data['state'] == 'collected'
      raise Failure, 'service_archive_identity_mismatch' unless data['artifact_identity'] == { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }
      data
    rescue Failure, JSON::ParserError, KeyError, SystemCallError => error
      { 'state' => 'incomplete', 'services' => [], 'reason' => error.is_a?(Failure) ? error.message : 'service_archive_inspection_unavailable' }
    end

    def limits!
      { 'execution_proven' => false, 'complete_classloader_proven' => false, 'source_publication_correspondence_proven' => false }
    end

    def selected(bindings, references)
      result = limits!.merge('state' => 'incomplete', 'artifacts' => [], 'gaps' => [])
      raise Failure, 'service_selected_input_limit' if JSON.generate([bindings, references]).bytesize > MAX_TEXT || bindings.size > 32 || references.size > 16
      artifacts = []; gaps = []; bytes = 0
      bindings.each do |binding|
        identity = binding.fetch('identity').slice('sha256', 'bytes')
        AssessmentOwnership.identity!(identity)
        components = binding.fetch('components'); calls = binding.fetch('invocations')
        unless binding['state'] == 'published_plugin_bytes_match' && components.size == 1 && !calls.empty? &&
               calls.all? { |call| call['matching_components'] == components && call['arguments_sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) }
          gaps << 'service_selected_plugin_owner_unproven'; next
        end
        matches = references.select { |ref| ref['state'] == 'collected' && ref['component'] == components.first && ref['identity'] == identity }
        raise Failure, 'service_published_reference_ambiguous' unless matches.size == 1
        reference = matches.first; data = reference.fetch('services')
        if data['state'] == 'collected' && data['artifact_identity'] != identity
          raise Failure, 'service_archive_identity_mismatch'
        end
        gaps << data.fetch('reason', 'service_archive_unavailable') unless data['state'] == 'collected'
        artifact = { 'path' => binding.fetch('path'), 'identity' => identity, 'component' => components.first,
          'reference_sha256' => Maintenance.digest(reference), 'invocations' => calls, 'inventory' => data }
        bytes += JSON.generate(artifact).bytesize
        raise Failure, 'service_selected_output_limit' if bytes > MAX_OUTPUT
        artifacts << artifact
      end
      result.merge('state' => gaps.empty? ? 'observed' : 'incomplete', 'artifacts' => artifacts, 'gaps' => gaps.uniq.sort)
    rescue Failure, KeyError, TypeError, NoMethodError => error
      result.merge('gaps' => [error.is_a?(Failure) ? error.message : 'malformed_selected_service_evidence'])
    end

    def relate(impact, security)
      changes = impact.fetch('changed_files').select { |fact| fact['kind'] == 'service_registration' && fact.dig('format_analysis', 'structural_change') }
      return impact if changes.empty?
      result = limits!.merge('state' => 'incomplete', 'phases' => {}, 'gaps' => [], 'source_impact_sha256' => Maintenance.digest(impact))
      raise Failure, 'service_changed_source_limit' if changes.size > MAX_CHANGES || JSON.generate(changes).bytesize > MAX_TEXT
      count = 0; bytes = 0
      charge = lambda do |value|
        bytes += JSON.generate(value).bytesize
        raise Failure, 'service_membership_output_limit' if bytes > MAX_OUTPUT
        value
      end
      phases = %w[baseline candidate].to_h do |phase|
        selected = security.dig('advisories', phase, 'compiler_service_artifacts')
        raise Failure, 'selected_service_phase_unavailable' unless selected && JSON.generate(selected).bytesize <= MAX_TEXT
        rows = changes.map do |fact|
          parsed = fact.fetch('format_analysis')
          raise Failure, 'service_source_analysis_incomplete' unless parsed['state'] == 'complete'
          expected = parsed.fetch(phase + '_providers')
          expected_names = expected.to_h { |name| [name, true] }
          artifacts = selected.fetch('artifacts').filter_map do |artifact|
            inventory = artifact.fetch('inventory')
            next unless inventory['state'] == 'collected'
            descriptor = inventory.fetch('services').find { |entry| entry['service'] == parsed['service'] }
            next unless descriptor
            count += 1
            raise Failure, 'service_membership_row_limit' if count > MAX_ROWS
            # A source descriptor may be one contribution to a merged resource.
            # Name membership is a lead, never source-to-publication equivalence.
            charge.call(artifact.slice('path', 'identity', 'component', 'reference_sha256', 'invocations').merge(
              'descriptor_identity' => descriptor.fetch('identity'), 'descriptor_providers' => descriptor.fetch('providers'),
              'matched_providers' => expected & descriptor['providers'], 'unmatched_providers' => expected - descriptor['providers'],
              'same_archive_provider_members' => descriptor.fetch('provider_members').select { |provider, _| expected_names[provider] }))
          end
          charge.call({ 'upstream_path' => fact.fetch('path'), 'service' => parsed.fetch('service'), 'expected_providers' => expected,
            'unobserved_providers' => expected - artifacts.flat_map { |artifact| artifact['matched_providers'] }.uniq }).merge('artifacts' => artifacts)
        end
        gaps = selected.fetch('gaps').dup
        gaps << 'service_provider_membership_unobserved' if rows.any? { |row| !row['unobserved_providers'].empty? }
        gaps << 'service_same_archive_provider_member_unobserved' if rows.any? do |row|
          (row['expected_providers'] - row['artifacts'].flat_map { |artifact| artifact['same_archive_provider_members'].keys }).any?
        end
        [phase, { 'state' => selected['state'] == 'observed' && gaps.empty? ? 'observed' : 'incomplete', 'selected_evidence_sha256' => Maintenance.digest(selected),
          'gaps' => gaps.uniq.sort, 'changes' => rows }]
      end
      result.merge!('state' => phases.values.all? { |value| value['state'] == 'observed' } ? 'observed' : 'incomplete', 'phases' => phases)
      raise Failure, 'service_membership_output_limit' if JSON.generate(result).bytesize > MAX_OUTPUT
      impact.merge('selected_service_membership' => result)
    rescue Failure, KeyError, TypeError, NoMethodError => error
      result ||= limits!
      impact.merge('selected_service_membership' => result.merge('state' => 'incomplete', 'phases' => {},
        'gaps' => [error.is_a?(Failure) ? error.message : 'malformed_service_membership_input']))
    end
  end
end
