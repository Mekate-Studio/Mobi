# frozen_string_literal: true

require_relative 'assessment_selected_archive_replay'
require_relative 'assessment_retained_provider'

module Maintenance
  # Carry fresh publisher responses into an ordinary exact Swift assessment.
  # The normal resolver, native checks and evidence consumers still run.
  class AssessmentSwiftEvidence
    PATCH_REFUSAL = 'Named Swift evidence requires the same qualified patch'
    attr_reader :reference, :primary, :provider

    def initialize(source, path, component:, version:, now: Time.now.utc)
      file = File.realpath(File.expand_path(path, source.root))
      owner = Source.new(File.expand_path('../../../..', file))
      report, _, seal = AssessmentPacket.read(owner.root, file)
      row, extra = report.fetch('assessments').select { |candidate| candidate['assessment_started'] }
      policy = Maintenance.file_sha(File.join(source.root, 'maintenance-policy.json'))
      unless row && !extra && row.values_at('component', 'patch_sha256') == [component, report.dig('binding', 'patch_sha256')] &&
        row.dig('release', 'version') == version && report.dig('binding', 'policy_sha256') == policy &&
        report.dig('selection', 'mode') == AssessmentSelectedArchiveReplay::MODE &&
        report['selected_owner_advisories'] && row.dig('stages', 'security', 'state') == 'complete' &&
        source.git_identity == owner.git_identity && self.class.app_inputs(source) == self.class.app_inputs(owner) &&
        AssessmentPacket.verify(owner.root, file, now: now).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Swift evidence requires a verified replay of the exact official candidate and app inputs'
      end

      runner = AssessmentSelectedArchiveReplay.new(owner, File.dirname(file), report.fetch('run_id'), now: now)
      @primary = runner.primary_reference
      primary_source = Source.new(File.expand_path('../../../..', @primary.fetch('file')))
      old_report, = AssessmentPacket.read(primary_source.root, @primary.fetch('file'))
      old_row = old_report.fetch('assessments').find { |entry| entry['assessment_started'] }
      @patch = AssessmentPacket.candidate_patch!(primary_source, File.dirname(@primary.fetch('file')), old_row)
      @references = report.fetch('selected_archive_replay').fetch('receipts').values
      @max_age = JSON.parse(File.read(File.join(source.root, 'maintenance-policy.json'))).fetch('release_evidence_max_age_hours') * 3600
      @sources = runner.receipt_sources + [runner.embedded_receipt_source]
      @provider = AssessmentRetainedProvider.new(nil, policy_sha256: policy, verified_sources: @sources)
      @reference = { 'file' => file, 'packet_sha256' => seal, 'patch_sha256' => row.fetch('patch_sha256') }
    rescue ArgumentError, KeyError, TypeError, SystemCallError
      raise Failure, 'Swift assessment evidence is missing or malformed'
    end

    def load(now: Time.now.utc)
      @references.filter_map do |row|
        next unless fresh?(row, now)

        url = row.fetch('url').delete_suffix('.sha256')
        # Range receipts keep their original ledger and chunk identities in the
        # verified donor. Other retained proofs are named by exact body receipt.
        [url, row]
      end.to_h
    end

    def self.same_swift_inputs?(expected, proposed)
      return true if expected == proposed
      return false unless expected.size == proposed.size

      expected.zip(proposed).all? do |old, current|
        next true if old == current
        next false unless old['path'] == AssessmentSwiftResolver::LOCK &&
          old.except('after_sha256', 'content') == current.except('after_sha256', 'content')

        before, after = [old, current].map { |edit| JSON.parse(edit.fetch('content')) }
        [before, after].all? { |lock| AssessmentPacket::SHA.match?(lock['originHash'].to_s) } &&
          before.except('originHash') == after.except('originHash')
      end
    rescue ArgumentError, KeyError, TypeError, JSON::ParserError
      false
    end

    def validate_patch!(edits)
      raise Failure, PATCH_REFUSAL unless self.class.same_swift_inputs?(@patch, edits)
    end

    def embedded_sources
      transport = Maintenance.file_sha('/usr/bin/curl')
      @sources.map do |source|
        receipts = source.fetch('receipts').filter_map do |url, rows|
          direct = rows.select do |row|
            row.values_at('transport', 'transport_sha256', 'request_sha256') == ['https', transport, Maintenance.digest(nil)] &&
              !row['retained_provider_packet_sha256']
          end
          [url, direct.first] if direct.one?
        end.to_h
        { 'directory' => source.fetch('directory'), 'receipts' => receipts,
          'reference' => { 'packet_sha256' => source.fetch('seal') } }
      end
    end

    def self.app_inputs(source)
      source.files.reject { |file, _| file.start_with?('scripts/maintenance/', 'docs/maintenance/') }
    end

    private

    def fresh?(row, now)
      row['retained_from_packet_sha256'] && row['retrieved_at'] &&
        (now - Time.iso8601(row.fetch('retrieved_at'))).between?(0, @max_age)
    end
  end

  # Carry the official ledger across a correction before mobile qualification
  # began. The retry re-runs normal collection and qualification in its own
  # checkout, without changing the prior sealed refusal.
  class AssessmentSwiftEvidenceRetry
    attr_reader :reference, :run_id, :created_at

    def initialize(source, path, component:, version:)
      file = File.realpath(File.expand_path(path, source.root))
      owner = Source.new(File.expand_path('../../../..', file))
      report, _, seal = AssessmentPacket.read(owner.root, file)
      row, extra = report.fetch('assessments').select { |candidate| candidate['assessment_started'] }
      unless owner.root != source.root && source.git_identity == owner.git_identity &&
        AssessmentSwiftEvidence.app_inputs(source) == AssessmentSwiftEvidence.app_inputs(owner) &&
        report.fetch('selection').values_at('mode', 'component', 'version') == ['exact_version', component, version] &&
        report.values_at('operation_state', 'state') == %w[assessment_packet_recorded incomplete] &&
        row && !extra && row.dig('stages', 'qualification', 'reason') == AssessmentSwiftEvidence::PATCH_REFUSAL &&
        row.dig('stages', 'upstream', 'state') == 'complete' && row.dig('stages', 'swift_resolution', 'state') == 'complete' &&
        !report['native_candidate'] && !report['swift_evidence_retry'] && report['swift_evidence_from'] &&
        report['source_sha256'] == Maintenance.digest(owner.files) &&
        report['policy_sha256'] == Maintenance.file_sha(File.join(source.root, 'maintenance-policy.json'))
        raise Failure, 'Swift evidence retry requires the exact recorded pre-qualification refusal'
      end

      @directory = File.dirname(file)
      @ledger = AssessmentMetroGate.budget(report, @directory)
      @run_id, @created_at = report.values_at('run_id', 'created_at')
      lookup = @ledger.fetch('binding')
      unless lookup['swift_evidence_from'] == report['swift_evidence_from'] &&
        lookup['swift_resolver_input_sha256'] == report.dig('swift_resolver_input', 'sha256')
        raise Failure, 'Swift evidence retry inputs changed'
      end
      @reference = { 'file' => file, 'packet_sha256' => seal, 'budget_sha256' => @ledger.fetch('sha256') }
    rescue ArgumentError, KeyError, TypeError, SystemCallError
      raise Failure, 'Swift evidence retry packet or ledger is missing or malformed'
    end

    def seed(output, binding)
      raise Failure, 'Swift evidence retry deadline exhausted' unless Time.now.utc < Time.iso8601(@ledger.fetch('deadline_at'))

      check_binding!(binding)
      @ledger.fetch('receipts').map { |receipt| receipt.fetch('sha256') }.uniq.each do |sha|
        original = File.join(@directory, 'evidence', sha + '.body')
        AssessmentPacket.reference!(original, sha)
        FileUtils.cp(original, File.join(output, sha + '.body'))
      end
      ledger = @ledger.except('sha256').merge('binding' => binding)
      RunStore.atomic(File.join(output, 'provider-budget.json'), ledger.merge('sha256' => Maintenance.digest(ledger)))
    end

    def verify!(report, ledger)
      check_binding!(ledger.fetch('binding'))
      unless report.values_at('run_id', 'created_at', 'swift_evidence_retry') == [run_id, created_at, reference] &&
        ledger.values_at('request_limit', 'byte_limit', 'deadline_at') == @ledger.values_at('request_limit', 'byte_limit', 'deadline_at') &&
        %w[requests charged_bytes].all? { |key| ledger.fetch(key) >= @ledger.fetch(key) } &&
        %w[receipts failures].all? { |key| ledger.fetch(key).take(@ledger.fetch(key).size) == @ledger.fetch(key) }
        raise Failure, 'Swift evidence retry must carry the original receipts and budget'
      end
    end

    private

    def check_binding!(binding)
      keys = %w[run_id git policy_sha256 swift_evidence_from swift_resolver_input_sha256 maven_endpoint]
      unless binding.values_at(*keys) == @ledger.fetch('binding').values_at(*keys) && binding['swift_evidence_retry'] == reference
        raise Failure, 'Swift evidence retry cannot change the run or provider inputs'
      end
    end
  end
end
