# frozen_string_literal: true

require_relative 'assessment_patch_transaction'
require_relative 'assessment_clocks_apply_checks'

module Maintenance
  # Rehearse the retained two-file Clocks transaction with its sealed native receipts.
  class AssessmentClocksRehearsal < AssessmentPatchTransaction
    SCOPE = 'retained_clocks_apply_rollback'
    CHECK_SOURCE = 'retained_verified_phase_receipts'

    private

    def prepare(preview)
      @preimage_source = Source.new(AssessmentAdoptionPreview.packet_owner(@source.root, @packet_path))
      report, path, sha = AssessmentPacket.read(@preimage_source.root, @packet_path)
      raise Failure, 'Approved Clocks packet changed' unless sha == preview.dig('binding', 'packet_sha256')

      row = AssessmentAdoptionPreview.candidate!(report, path)
      @edits = AssessmentPacket.candidate_patch!(@preimage_source, File.dirname(path), row)
      @refs = row.dig('stages', 'qualification', 'evidence_refs')
      @endpoints = report.dig('clocks_rotation_upstream', 'endpoints')
    end

    def verify_preview
      AssessmentAdoptionPreview.preview(@source.root, @packet_path, @decision_path, retained_clocks: true, clock: @clock)
    end

    def verify_phase(phase, evidence, manifest)
      verify_checkout!(manifest)
      proof = AssessmentClocksApplyChecks.phase(@preimage_source.root, phase, manifest, @refs, @endpoints,
        store: 'runs-release-assessment', source: 'retained_native_receipt')
      RunStore.atomic(File.join(evidence, "#{phase}-checks.json"), proof)
      proof
    end
  end
end
