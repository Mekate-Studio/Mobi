# frozen_string_literal: true

require_relative 'assessment_bootstrap_ownership'
require_relative 'assessment_metro_pair_replay'

module Maintenance
  # Rebind exact bootstrap members to each phase of the sealed native pair.
  # The replay uses the original ledger and never acquires provider evidence.
  module AssessmentToolchainBootstrapReplay
    PHASES = %w[baseline candidate].freeze
    STORE = '.maintenance/toolchain-bootstrap-replays'
    VERSION = '0.14.1'
    module_function

    def replay(root, report_path, attribution_path, now: Time.now.utc)
      report, directory, row, attribution, ledger, binding = inputs(report_path, attribution_path, now: now)
      id = report.fetch('run_id')
      ledger_path = File.join(directory, 'evidence', AssessmentToolchainSourceImpact::LEDGER)
      store = RunStore.new(File.join(root, STORE))
      store.lock(id) do
        checkpoint = store.path(id, '.json')
        phases = read_checkpoint(checkpoint, binding)
        reused = phases.keys
        PHASES.each do |phase|
          receipt = verify_phase(phase, directory, row, attribution, binding.fetch('native_run_id'))
          if phases.key?(phase)
            raise Failure, 'Toolchain bootstrap phase checkpoint changed' unless phases.fetch(phase) == receipt
            next
          end

          AssessmentPacket.reference!(File.expand_path(attribution_path), attribution.fetch('attribution_sha256'))
          unless AssessmentToolchainSourceImpact.ledger(ledger_path) == ledger
            raise Failure, 'Toolchain bootstrap replay provider ledger changed'
          end
          phases[phase] = receipt
          write_checkpoint(checkpoint, binding, phases)
        end
        { 'state' => 'toolchain_bootstrap_replayed', 'run_id' => id, 'parent_packet_sha256' => binding.fetch('parent_packet_sha256'),
          'patch_sha256' => row.fetch('patch_sha256'), 'checkpoint_file' => checkpoint, 'reused_phases' => reused,
          'budget' => binding.fetch('budget'), 'phases' => phases.transform_values { |phase| phase.except('members') }, 'adoption_authorized' => false }
      end
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Toolchain bootstrap replay evidence is missing or malformed'
    end

    def inputs(report_path, attribution_path, now:)
      file = File.expand_path(report_path)
      owner = File.expand_path('../../../..', file)
      report, file, seal = AssessmentPacket.read(owner, file)
      directory = File.dirname(file)
      row = metro_pair!(report)
      id = report.fetch('run_id')
      ledger_path = File.join(directory, 'evidence', AssessmentToolchainSourceImpact::LEDGER)
      ledger = AssessmentMetroGate.budget(report, directory)
      deadline = Time.iso8601(ledger.fetch('deadline_at'))
      verified = AssessmentPacket.verify(owner, file, now: [now, deadline].min)
      unless verified.values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Toolchain bootstrap replay requires the verified Metro assessment packet'
      end

      attribution = AssessmentBootstrapOwnership.references(Source.new(owner), VERSION, attribution_path: attribution_path)
      raise Failure, 'Toolchain bootstrap attribution missing or changed' unless attribution['state'] == 'collected'

      budget = ledger.slice('request_limit', 'byte_limit', 'requests', 'charged_bytes', 'deadline_at')
      budget.merge!('ledger_sha256' => ledger.fetch('sha256'), 'additional_requests' => 0, 'additional_charged_bytes' => 0)
      binding = { 'schema' => 1, 'run_id' => id, 'report' => file, 'parent_packet_sha256' => seal,
        'patch_sha256' => row.fetch('patch_sha256'), 'native_run_id' => row.dig('stages', 'qualification', 'run_id'),
        'attribution' => attribution.except('members'), 'budget' => budget, 'adoption_authorized' => false }
      [report, directory, row, attribution, ledger, binding]
    end

    def metro_pair!(report)
      rows = report.fetch('assessments').select { |row| row['assessment_started'] }
      row = rows.first
      unless rows.one? && report['operation_state'] == 'assessment_packet_recorded' &&
             report.dig('selection', 'metro_pair_from') && report.dig('inventory', 'baseline', 'kotlin') == '2.5.0' &&
             row.values_at('component', 'baseline') == ['metro', AssessmentMetroPairReplay::BASELINE] &&
             row.dig('release', 'version') == AssessmentMetroPairReplay::CANDIDATE &&
             row.dig('stages', 'qualification').to_h.values_at('state', 'baseline', 'candidate') == %w[complete passed passed] &&
             %w[cleanup evidence].all? { |stage| row.dig('stages', stage, 'state') == 'complete' }
        raise Failure, 'Toolchain bootstrap replay requires the sealed paired Metro assessment'
      end
      row
    end

    def read_checkpoint(file, binding)
      return {} unless File.exist?(file) || File.symlink?(file)

      unless File.file?(file) && !File.symlink?(file) && File.size(file) <= 8 * 1024 * 1024
        raise Failure, 'Unsafe Toolchain bootstrap replay checkpoint'
      end
      checkpoint = JSON.parse(File.read(file))
      digest = checkpoint.delete('sha256')
      phases = checkpoint.delete('phases')
      unless checkpoint == binding && phases.is_a?(Hash) && phases.keys == PHASES.take(phases.size) &&
             phases.size.positive? && digest == Maintenance.digest(binding.merge('phases' => phases))
        raise Failure, 'Toolchain bootstrap replay checkpoint binding changed'
      end
      phases
    end

    def write_checkpoint(file, binding, phases)
      payload = binding.merge('phases' => phases)
      RunStore.atomic(file, payload.merge('sha256' => Maintenance.digest(payload)))
    end

    def verify_phase(phase, directory, row, attribution, native)
      raise Failure, 'Unsafe Toolchain bootstrap phase' unless PHASES.include?(phase) && RunStore::ID.match?(native)

      files = row.dig('stages', 'evidence', 'files')
      step = "native/#{native}/steps/#{phase}-toolchain-mobile/"
      provenance_file = step + 'assessment-provenance.json'
      advisory_file = "native/#{native}/assessment-advisories-#{phase}.json"
      provenance = read_evidence(directory, provenance_file, files)
      advisory = read_evidence(directory, advisory_file, files)
      summary = row.dig('stages', 'security', 'advisories', phase)
      unless provenance.dig('owner_inputs', 'toolchain_version') == attribution.fetch('version') &&
             summary.values_at('receipt_sha256', 'queries_sha256') == [files.fetch(advisory_file), Maintenance.digest(advisory.fetch('queries'))]
        raise Failure, 'Toolchain bootstrap capture binding changed'
      end

      ownership = AssessmentOwnership.derive(provenance)
      selected = ownership.fetch('archives').select { |archive| archive['selection_observed'] }
      input = { 'bootstrap_archives' => [], 'selected_archive_inventory' => selected }
      evidence = advisory.values_at('compiler_library_ownership', 'byte_references')
      before = AssessmentSecurity.selected_archive_ownership(input, *evidence)
      unless before == summary.fetch('selected_archive_ownership') && before == advisory.fetch('selected_archive_ownership')
        raise Failure, 'Original selected archive ownership changed'
      end

      members = AssessmentBootstrapOwnership.bind(ownership, attribution)
      identities = members.map { |member| member.fetch('identity') }.uniq
      after = AssessmentSecurity.selected_archive_ownership(input.merge('bootstrap_archives' => identities), *evidence)
      prefix = "bootstrap/kotlin-cli-#{attribution.fetch('version')}/"
      pending = before.fetch('unverified_paths').select { |path| path.start_with?(prefix) }
      newly_verified = before.fetch('unverified_paths') - after.fetch('unverified_paths')
      unless pending.any? && (pending - members.map { |member| member.fetch('path') }).empty? && (pending - newly_verified).empty?
        raise Failure, 'Selected Toolchain bootstrap member is missing or has changed bytes'
      end

      added = members.map { |member| AssessmentCompilerLibraries.query(member.fetch('component')) }.uniq - advisory.fetch('queries')
      { 'verified_bootstrap_archives' => pending.size, 'selected_bootstrap_paths_matched' => members.size,
        'selected_bootstrap_identities_matched' => identities.size, 'selected_archives_before' => before,
        'selected_archives_after' => after, 'same_bytes_other_selected_paths' => newly_verified - pending,
        'additional_advisory_query_count' => added.size,
        'additional_advisory_queries_sha256' => Maintenance.digest(added.sort_by { |query| JSON.generate(query) }),
        'provenance_sha256' => files.fetch(provenance_file), 'advisory_sha256' => files.fetch(advisory_file), 'members' => members }
    end

    def read_evidence(directory, relative, files)
      path = File.join(directory, relative)
      AssessmentPacket.reference!(path, files.fetch(relative))
      JSON.parse(File.read(path))
    end
  end
end
