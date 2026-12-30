# frozen_string_literal: true

require_relative 'assessment_metro_gate'

module Maintenance
  # Carry a sealed pre-patch refusal forward after the assessment code learns
  # to classify reviewed source-only refs. Source of the app, policy, selected
  # publication, run ID and provider charges stay bound to the first attempt.
  class AssessmentLiveCandidateContinuation
    TOOLING = %w[assessment_cli.rb lib/assessment_live_candidate_continuation.rb lib/assessment_packet.rb
      lib/assessment_toolchain_catalog.rb lib/release_assessment.rb].map { |file| 'scripts/maintenance/' + file }.freeze
    SWIFT_TOOLING = (TOOLING + %w[adapters/assessment_qualification.rb assessment_swift_resolver_check.rb
      lib/assessment_swift_resolver.rb lib/assessment_swift_git.rb lib/dependency_patch.rb].map { |file| 'scripts/maintenance/' + file }).freeze
    attr_reader :reference, :report, :initial

    def initialize(source, path)
      owner = File.expand_path('../../../..', File.realpath(path))
      original = Source.new(owner)
      @report, file, seal = AssessmentPacket.read(owner, path)
      @directory = File.dirname(file)
      rows = report.fetch('assessments').select { |row| row['assessment_started'] }
      selected = rows.first
      @swift = selected && selected.values_at('component', 'baseline') == %w[tca 1.26.2] &&
        selected.dig('release', 'version') == '1.27.1' &&
        selected.dig('stages', 'qualification', 'reason') == 'swift_solver_lock_required' &&
        selected.dig('stages', 'upstream', 'state') == 'complete'
      reason = selected&.dig('stages', 'qualification', 'reason').to_s
      if report['live_candidate_continuation'] &&
         reason.start_with?('Bounded official Swift Git fetch failed', 'Xcode Swift resolution did not pass')
        previous = self.class.new(original, report.fetch('live_candidate_continuation').fetch('report'))
        @swift = previous.swift? && previous.reference == report['live_candidate_continuation'] &&
          previous.candidate_identity(selected) == previous.reference.fetch('candidate')
      end
      metro = selected && selected['component'] == 'metro' &&
        selected.dig('decision', 'reason') == 'live_candidate_upstream_incomplete' &&
        selected.dig('stages', 'upstream', 'gaps') == ['unrecognized_tag_catalog_entry']
      unless owner != source.root && source.git_identity == original.git_identity &&
             report['selection'] == { 'mode' => 'rotation', 'live_candidate_rehearsal' => true } &&
             report.values_at('operation_state', 'state') == %w[assessment_packet_recorded incomplete] &&
             (swift? || !report['live_candidate_continuation']) && !report['native_candidate'] && rows.one? &&
             (metro || swift?) &&
             !selected['patch_sha256'] &&
             AssessmentPacket.verify(owner, file).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Live continuation requires a supported verified pre-patch refusal'
      end

      changes = (original.files.keys | source.files.keys).sort.filter_map do |name|
        before, after = original.files[name], source.files[name]
        [name, { 'before' => before, 'after' => after }] unless before == after
      end.to_h
      unless changes.any? && (changes.keys - (swift? ? SWIFT_TOOLING : TOOLING)).empty?
        raise Failure, 'Live continuation requires the same app inputs and policy'
      end

      @initial = AssessmentMetroGate.budget(report, @directory)
      @selected = selected
      @reference = { 'report' => file, 'packet_sha256' => seal, 'source_changes' => changes,
        'provider_budget_sha256' => @initial.fetch('sha256'), 'candidate' => candidate_identity(selected) }
    rescue ArgumentError, KeyError, TypeError, Errno::ENOENT
      raise Failure, 'Live candidate continuation evidence is missing or malformed'
    end

    def swift?
      @swift
    end

    def candidate_identity(row)
      row.slice('component', 'baseline', 'release', 'age_eligible')
    end

    def candidate!(row)
      unless candidate_identity(row) == reference.fetch('candidate')
        raise Failure, 'Live continuation cannot select another candidate'
      end
    end

    def interval(repository, before, after, seconds:)
      upstream = @selected.fetch('stages').fetch('upstream')
      ref = upstream.fetch('interval_reference')
      component = @selected.fetch('component')
      name = "interval-#{component}-#{@selected.fetch('release').fetch('version')}.json"
      publisher = swift? ? 'pointfreeco/swift-composable-architecture' : AssessmentMetroHistory::REPOSITORY
      unless seconds.positive? && repository.casecmp?(publisher) && ref['file'] == name &&
             [before, after] == upstream.values_at('baseline_commit', 'candidate_commit')
        raise Failure, 'Live candidate interval scope changed'
      end

      path = File.join(@directory, name)
      AssessmentPacket.reference!(path, ref.fetch('sha256'))
      result = JSON.parse(File.read(path))
      unless result.values_at('state', 'baseline_commit', 'candidate_commit') == ['collected', before, after] && result['gaps'] == []
        raise Failure, 'Live continuation requires the sealed complete source interval'
      end

      result.merge('retained_interval_sha256' => ref.fetch('sha256'))
    end

    def seed(evidence, binding)
      if Time.now.utc >= Time.iso8601(initial.fetch('deadline_at'))
        raise Failure, 'Live candidate assessment deadline exhausted'
      end
      unless initial.fetch('binding')['maven_endpoint'] == binding['maven_endpoint']
        raise Failure, 'Live candidate Maven endpoint changed after capture'
      end

      initial.fetch('receipts').map { |receipt| receipt.fetch('sha256') }.uniq.each do |sha|
        path = File.join(@directory, 'evidence', sha + '.body')
        AssessmentPacket.reference!(path, sha)
        FileUtils.cp(path, evidence)
      end
      ledger = initial.except('sha256').merge('binding' => binding)
      RunStore.atomic(File.join(evidence, 'provider-budget.json'), ledger.merge('sha256' => Maintenance.digest(ledger)))
    end

    def verify!(report, directory)
      rows = report.fetch('assessments').select { |row| row['assessment_started'] }
      current = AssessmentMetroGate.budget(report, directory)
      unless rows.one? && report['live_candidate_continuation'] == reference &&
             report['run_id'] == self.report['run_id'] && report['created_at'] == self.report['created_at'] &&
             current.dig('binding', 'live_candidate_continuation') == reference &&
             current.values_at('deadline_at', 'request_limit', 'byte_limit') == initial.values_at('deadline_at', 'request_limit', 'byte_limit') &&
             current['requests'] >= initial['requests'] && current['charged_bytes'] >= initial['charged_bytes'] &&
             current.fetch('receipts').take(initial.fetch('receipts').size) == initial.fetch('receipts') &&
             current.fetch('failures').take(initial.fetch('failures').size) == initial.fetch('failures')
        raise Failure, 'Live continuation must retain the candidate and original provider budget'
      end

      candidate!(rows.first)
      if swift? && report['swift_git']
        require_relative 'assessment_swift_git'
        AssessmentSwiftGit.verify!(report, directory, initial, current)
      end
    end
  end
end
