# frozen_string_literal: true

require_relative 'assessment_patch_transaction'

module Maintenance
  class AssessmentAdoptionApply < AssessmentPatchTransaction
    SCOPE = 'approved_patch_apply_rehearsal'
    CHECK_SOURCE = 'fresh_paired_checks'

    def initialize(root, packet_path = nil, decision_path = nil, retained_clocks: false, swift_resolver_input: nil, **options)
      super(root, packet_path, decision_path, **options)
      @retained_clocks = retained_clocks
      @swift_resolver_input = File.expand_path(swift_resolver_input, @source.root) if swift_resolver_input
    end

    private

    def verify_preview
      AssessmentAdoptionPreview.preview(@source.root, @packet_path, @decision_path, retained_clocks: @retained_clocks,
        apply_rehearsal: true, apply: true, swift_resolver_input: @swift_resolver_input, clock: @clock)
    end

    def prepare(preview)
      root = @retained_clocks ? AssessmentAdoptionPreview.packet_owner(@source.root, @packet_path) : @source.root
      @preimage_source = root == @source.root ? @source : Source.new(root)
      report, path, sha = AssessmentPacket.read(root, @packet_path)
      raise Failure, 'Approved packet changed' unless sha == preview.dig('binding', 'packet_sha256')

      directory = File.dirname(path)
      row = AssessmentAdoptionPreview.candidate!(report, path)
      @edits = AssessmentPacket.candidate_patch!(@preimage_source, directory, row)
      case preview.dig('controlled_scope', 'adapter')
      when 'maven-fixture'
        @edit = @edits.fetch(0)
        load_check_inputs(row, directory)
      when 'release-assessment-mobile'
        require_relative 'assessment_clocks_native_apply'
        @mobile = AssessmentClocksNativeApply.new(@source.root, @preimage_source, report, directory, row, @edits,
          resolver_input: @swift_resolver_input, resolver_sha: preview.dig('binding', 'swift_resolver_sha256')).qualify
        verify_review_snapshot!(preview)
      else
        raise Failure, 'Approved packet has no supported apply qualification adapter'
      end
    end

    def verify_review_snapshot!(preview)
      fields = %w[binding review_sha256 diff_sha256]
      unless verify_preview.slice(*fields) == preview.slice(*fields)
        raise Failure, 'Review identity changed during native qualification'
      end
    end

    def verify_phase(phase, evidence, manifest)
      verify_checkout!(manifest)
      result = if @mobile
                 @mobile.phase(phase, manifest)
               else
                 run_check(phase, @workspace, evidence, manifest.fetch(@edits.first.fetch('path')).fetch('sha256'))
               end
      RunStore.atomic(File.join(evidence, "#{phase}-checks.json"), result)
      result
    end

    def retain_outputs(evidence, preview, record)
      super
      check_scope = preview.fetch('controlled_scope').fetch('check_scope')
      diff_sha = record.fetch('applied_diff_sha256')
      path = File.join(evidence, 'draft-pr.json')
      scope = preview.fetch('binding').fetch('scope')
      name = scope['coordinate'] || scope.fetch('component')
      checks = record.fetch('checks')
      summary = if @mobile
                  'Android and iOS tests and Debug builds passed for both phases. Xcode resolved all locked pins in both phases. Live advisory reassessment remains open.'
                else
                  'Baseline and candidate leaf JVM checks passed. Official publication, app impact and live advisory evidence remain open.'
                end
      draft = { 'title' => "Rehearse #{name} #{scope.fetch('candidate')}",
        'body' => ["Baseline `#{scope.fetch('baseline')}` and candidate `#{scope.fetch('candidate')}`.",
          "Assessment `#{preview.dig('binding', 'run_id')}`, packet `#{preview.dig('binding', 'packet_sha256')}`.",
          "Verified diff SHA-256 `#{diff_sha}`.",
          "Controlled rehearsal scope `#{check_scope}`. #{summary}"].join("\n\n") + "\n",
        'applied_diff_sha256' => diff_sha, 'paired_checks' => checks, 'pr_creation_authorized' => false }
      RunStore.atomic(path, draft)
      sha = Maintenance.file_sha(path)
      AssessmentPacket.reference!(path, sha)
      record.merge!('draft_pr' => draft, 'draft_pr_file' => path.delete_prefix(@source.root + '/'), 'draft_pr_sha256' => sha)
      @store.event(@journal, 'draft_pr_recorded', 'sha256' => sha, 'diff_sha256' => diff_sha)
    end
  end
end
