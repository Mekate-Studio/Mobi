# frozen_string_literal: true

require_relative 'assessment_patch_transaction'

module Maintenance
  # Stage an authorized official patch in a checkout owned by the transaction.
  # The paired app checks in the packet qualify the exact source and edit bytes.
  class AssessmentLiveApply < AssessmentPatchTransaction
    SCOPE = 'official_patch_apply'
    CHECK_SOURCE = 'verified_official_paired_checks'
    MODE = 'live_apply'
    REHEARSAL_MODE = 'live_apply_rehearsal'

    def initialize(root, packet_path = nil, preview_path = nil, decision_path = nil, rehearsal: false, **options)
      super(root, packet_path, decision_path, **options)
      @preview_path = File.expand_path(preview_path, @source.root) if preview_path
      @mode = rehearsal ? REHEARSAL_MODE : MODE
    end

    def run(interrupt_after_write: false)
      raise Failure, 'Live apply requires the exact maintainer preview decision' unless @preview_path
      if interrupt_after_write && @mode != REHEARSAL_MODE
        raise Failure, 'Write interruption is available only in the live apply rehearsal'
      end

      super(interrupt_after_write: interrupt_after_write, retain_diff: !interrupt_after_write)
    end

    private

    def verify_preview
      report, path, sha = AssessmentPacket.read(@source.root, @packet_path)
      row = AssessmentAdoptionPreview.candidate!(report, path)
      identity = AssessmentAdoptionPreview.binding(report, row)
      preview_sha = AssessmentAdoptionPreview.review!(@preview_path, 'maintainer_review', identity, report, @clock.call)
      patch = AssessmentPacket.candidate_patch!(@source, File.dirname(path), row)
      paths = patch.map { |edit| edit.fetch('path') }
      raise Failure, 'Live apply requires distinct approved edit paths' unless paths.any? && paths.uniq == paths

      diff = AssessmentAdoptionPreview.render_diff(@source, patch)
      raise Failure, 'Live apply requires an actual diff' if diff.empty?

      binding = identity.merge('diff_sha256' => Digest::SHA256.hexdigest(diff))
      review_sha = AssessmentAdoptionPreview.review!(@decision_path, @mode, binding, report, @clock.call, apply: true)
      preview = AssessmentAdoptionPreview.preview(@source.root, path, @preview_path, live_gate: true, clock: @clock)
      unless preview.values_at('state', 'apply_binding', 'review_sha256') == ['live_apply_eligible', binding, preview_sha] &&
             preview.dig('binding', 'packet_sha256') == sha
        raise Failure, 'Live apply eligibility differs from the exact approved packet'
      end
      AssessmentPacket.reference!(@decision_path, review_sha)
      preview.merge('apply_review_sha256' => review_sha, 'apply_mode' => @mode)
    end

    def review_binding(preview)
      super.merge(preview.slice('apply_binding', 'apply_review_sha256', 'apply_mode'))
    end

    def prepare(preview)
      report, path, sha = AssessmentPacket.read(@source.root, @packet_path)
      identity = preview.fetch('binding')
      unless sha == identity.fetch('packet_sha256') && Maintenance.digest(@source.files) == identity.fetch('source_sha256') &&
             @owner_git == identity.fetch('git')
        raise Failure, 'Live apply packet or source changed before checkout allocation'
      end

      @preimage_source = @source
      row = AssessmentAdoptionPreview.candidate!(report, path)
      @edits = AssessmentPacket.candidate_patch!(@source, File.dirname(path), row)
      @paired_checks = AssessmentAdoptionPreview.verify_live_qualification!(@source.root, row)
    end

    def verify_phase(phase, evidence, manifest)
      verify_checkout!(manifest)
      proof = @paired_checks.fetch(phase)
      AssessmentPacket.reference!(File.join(@source.root, proof.fetch('check_file')), proof.fetch('check_sha256'))
      AssessmentPacket.reference!(File.join(@source.root, proof.fetch('evidence_file')), proof.fetch('evidence_sha256'))
      receipt = proof.merge('checkout_source_sha256' => Maintenance.digest(manifest))
      RunStore.atomic(File.join(evidence, "#{phase}-checks.json"), receipt)
      receipt
    end

    def complete_apply(evidence, record)
      if @mode == REHEARSAL_MODE
        restore(evidence, record)
        cleanup(record, resource!('workspace'), 'rollback_verified')
      else
        verify_owner!(record)
        record.merge!('state' => 'apply_verified', 'local_apply_authorized' => true, 'workspace_cleanup' => 'retained',
          'checkout' => @checkout.delete_prefix(@source.root + '/'))
      end
    end
  end
end
