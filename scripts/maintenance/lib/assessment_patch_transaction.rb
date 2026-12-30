# frozen_string_literal: true

require_relative 'assessment_rollback_rehearsal'
require_relative 'assessment_publication_queue'

module Maintenance
  # Apply and recover an approved patch in a checkout owned by the run.
  class AssessmentPatchTransaction < AssessmentRollbackRehearsal
    def initialize(root, packet_path = nil, decision_path = nil, clock: -> { Time.now.utc })
      super(root, packet_path, decision_path)
      @clock = clock
      @owner_git = @source.git_identity
    end

    def run(interrupt_after_write: false, retain_diff: false)
      raise Failure, 'Choose either interruption or a retained diff' if interrupt_after_write && retain_diff
      raise Failure, 'Apply rehearsal requires exact-packet approval' unless @packet_path && @decision_path

      preview = verify_preview
      prepare(preview)
      @git = preview.fetch('binding').fetch('git')
      raise Failure, 'Apply rehearsal requires a source commit' unless @git.fetch('head').to_s.match?(/\A[0-9a-f]{40}\z/)

      @baseline = @preimage_source.files
      @candidate = snapshot_after(@edits.size)
      git!(@source.root, 'check-ignore', '-q', '--', STORE + '/')
      @store = RunStore.new(File.join(@source.root, STORE))
      id = SecureRandom.hex(16)
      @store.lock(id) do
        @journal = @store.allocate(id, review_binding(preview), { 'automatic_adoption' => false })
        record = header.merge('files' => preview.fetch('files'), 'checks' => {}, 'baseline_source_sha256' => Maintenance.digest(@baseline))
        perform(preview, record, interrupt_after_write: interrupt_after_write, retain_diff: retain_diff)
        finish(record)
      end
    end

    def recover(id)
      @store = RunStore.new(File.join(@source.root, STORE))
      @store.lock(id, create: false) do
        @journal = @store.load(id)
        intent = @journal.fetch('pending_write', {})
        unless intent['scope'] == self.class::SCOPE && @journal['hold'] == false && %w[planned written candidate_check_running candidate_quiescent restored].include?(@journal['write_phase'])
          raise Failure, 'No recoverable controlled patch write for this run'
        end

        evidence = @store.resource_path(@journal, resource!('evidence'))
        load_intent(evidence, intent)
        workspace_resource = resource!('workspace')
        @workspace = @store.resource_path(@journal, workspace_resource)
        @checkout = @store.safe_path(@journal, 'workspace/checkout')
        result_path = @store.path(id, '.result.json')
        if File.exist?(result_path)
          result = JSON.parse(File.read(result_path))
          unless result.values_at('scope', 'run_id', 'state', 'rollback', 'workspace_cleanup', 'adoption_authorized', 'pr_creation_authorized') ==
                 [self.class::SCOPE, id, 'rollback_verified', 'verified', 'cleaned', false, false] &&
                 !File.exist?(@workspace) && result.slice(*@journal.fetch('restoration').keys) == verified_restoration(evidence)
            raise Failure, 'Patch rollback result changed'
          end
          return result
        end

        record = header.merge('files' => @edits, 'checks' => { 'baseline' => intent.fetch('baseline_check') }, 'failure' => 'coordinator_interrupted')
        begin
          stop_candidate_process if @journal['write_phase'] == 'candidate_check_running'
          record['candidate_process'] = @journal['candidate_process_stop'] if @journal.key?('candidate_process_stop')
          if @journal['write_phase'] == 'restored'
            record.merge!(verified_restoration(evidence))
            verify_checkout!(@baseline) if File.exist?(@workspace)
          else
            restore(evidence, record)
          end
          cleanup(record, workspace_resource, 'rollback_verified')
        rescue Failure, SystemCallError => error
          refuse_recovery(record, error.message)
          return record
        end
        finish(record)
      end
    end

    private

    def header
      record_header.merge('scope' => self.class::SCOPE, 'native_check_source' => self.class::CHECK_SOURCE, 'git_before' => @git)
    end

    def review_binding(preview)
      preview.slice('binding', 'review_sha256', 'diff_sha256')
    end

    def verify_review!
      unless review_binding(verify_preview) == @journal.fetch('binding')
        raise Failure, 'Review identity changed during apply'
      end
    end

    def snapshot_after(count)
      @baseline.merge(@edits.take(count).to_h do |edit|
        path = edit.fetch('path')
        [path, @baseline.fetch(path).merge('sha256' => edit.fetch('after_sha256'))]
      end)
    end

    def perform(preview, record, interrupt_after_write:, retain_diff:)
      diff = preview.fetch('diff')
      @workspace = @store.directory(@journal, 'workspace')
      evidence = @store.directory(@journal, 'evidence', disposable: false)
      @checkout = File.join(@workspace, 'checkout')
      write_file(File.join(evidence, 'approved.diff'), diff, 0o600)
      git!(@preimage_source.root, 'clone', '--quiet', '--shared', '--no-checkout', '--', @preimage_source.root, @checkout)
      git!(@checkout, 'checkout', '--quiet', '--detach', @git.fetch('head'))
      @preimage_source.copy_to(@checkout)
      verify_checkout!(@baseline)
      record.fetch('checks')['baseline'] = verify_phase('baseline', evidence, @baseline)
      git!(@checkout, 'apply', '--check', '--whitespace=nowarn', input: diff)
      verify_review!
      verify_checkout!(@baseline)
      write_intent(evidence, record.fetch('checks').fetch('baseline'))
      @edits.each_with_index do |edit, index|
        replace_edit(edit, edit.fetch('content'), 'before_sha256', 'after_sha256')
        @store.event(@journal, 'candidate_file_written', 'path' => edit.fetch('path'), 'index' => index)
        Process.kill('KILL', Process.pid) if interrupt_after_write && index.zero?
      end
      verify_checkout!(@candidate)
      write_phase('written')
      record.fetch('checks')['candidate'] = verify_phase('candidate', evidence, @candidate)
      verify_checkout!(@candidate)
      verify_review!
      if retain_diff
        retain_outputs(evidence, preview, record)
        complete_apply(evidence, record)
      else
        restore(evidence, record)
        cleanup(record, resource!('workspace'), 'rollback_verified')
      end
    rescue StandardError, Interrupt => error
      record['state'] = 'rehearsal_incomplete'
      record['failure'] = error.message
      @store.event(@journal, 'rehearsal_failure', 'reason' => error.message)
      begin
        if @journal['write_phase'] == 'candidate_check_running'
          refuse_recovery(record, 'Candidate JVM process state is uncertain')
        else
          restore(evidence, record) if @journal['pending_write'] && @journal['write_phase'] != 'restored'
          cleanup(record, resource!('workspace'), 'rehearsal_incomplete') if @workspace && File.exist?(@workspace)
        end
      rescue Failure, SystemCallError => recovery_error
        refuse_recovery(record, recovery_error.message)
      end
    end

    def complete_apply(_evidence, record)
      cleanup(record, resource!('workspace'), 'apply_verified')
    end

    def write_intent(evidence, baseline_check)
      @edits.each_with_index do |edit, index|
        bytes = evidence_bytes(@checkout, edit.fetch('path'), edit.fetch('before_sha256'))
        write_file(File.join(evidence, "preimage-#{index}"), bytes, 0o600)
      end
      RunStore.atomic(File.join(evidence, 'baseline-manifest.json'), @baseline)
      RunStore.atomic(File.join(evidence, 'approved-patch.json'), @edits)
      intent = { 'scope' => self.class::SCOPE, 'files' => @edits.map { |edit| edit.except('content') },
        'baseline_check' => baseline_check, 'baseline_check_sha256' => Maintenance.file_sha(File.join(evidence, 'baseline-checks.json')) }
      @journal['pending_write'] = intent
      write_phase('planned')
      @store.event(@journal, 'candidate_write_planned', 'intent_sha256' => Maintenance.digest(intent))
    end

    def load_intent(evidence, intent)
      plans = events('candidate_write_planned')
      unless plans.one? && plans.first['intent_sha256'] == Maintenance.digest(intent)
        raise Failure, 'Controlled patch write intent changed'
      end
      check = JSON.parse(evidence_bytes(evidence, 'baseline-checks.json', intent.fetch('baseline_check_sha256')))
      identity = @journal.fetch('binding').fetch('binding')
      @git = identity.fetch('git')
      @baseline = JSON.parse(File.binread(File.join(evidence, 'baseline-manifest.json')))
      @edits = intent.fetch('files')
      patch_path = File.join(evidence, 'approved-patch.json')
      approved = JSON.parse(AssessmentPublicationQueue.read_range_file(patch_path, AssessmentAdoptionPreview::MAX_DIFF_INPUT_BYTES))
      paths = @edits.map { |edit| edit.fetch('path') }
      unless paths.any? && paths.uniq == paths &&
             Maintenance.digest(@baseline) == identity.fetch('source_sha256') && check == intent.fetch('baseline_check') &&
             Maintenance.digest(approved) == identity.fetch('patch_sha256') && approved.map { |edit| edit.except('content') } == @edits &&
             @edits.all? { |edit| @baseline.dig(edit.fetch('path'), 'sha256') == edit.fetch('before_sha256') }
        raise Failure, 'Controlled patch recovery baseline changed'
      end
      evidence_bytes(evidence, 'approved.diff', @journal.dig('binding', 'diff_sha256'))
    end

    def replace_edit(edit, bytes, before, after)
      @edit = edit
      replace_file(bytes, edit.fetch(before), edit.fetch(after))
    end

    def restore(evidence, record)
      preimages = @edits.each_with_index.map { |edit, index| evidence_bytes(evidence, "preimage-#{index}", edit.fetch('before_sha256')) }
      snapshot = Source.new(@checkout)
      prefix = (0..@edits.size).find { |count| snapshot.files == snapshot_after(count) } if snapshot.git_identity == @git
      raise Failure, 'Patch rollback refused an unexpected checkout change' unless prefix

      @store.event(@journal, 'rollback_planned', 'written_files' => prefix)
      (0...prefix).reverse_each do |index|
        replace_edit(@edits.fetch(index), preimages.fetch(index), 'after_sha256', 'before_sha256')
      end
      git = verify_checkout!(@baseline)
      hashes = @edits.each_with_index.to_h do |edit, index|
        path = edit.fetch('path')
        bytes = evidence_bytes(@checkout, path, edit.fetch('before_sha256'))
        raise Failure, 'Patch rollback did not restore the original bytes' unless bytes == preimages.fetch(index)

        restored = File.join(evidence, "restored-#{index}")
        File.exist?(restored) ? AssessmentPacket.reference!(restored, edit.fetch('before_sha256')) : write_file(restored, bytes, 0o600)
        [path, edit.fetch('before_sha256')]
      end
      receipt = { 'rollback' => 'verified', 'restored_files' => hashes, 'written_files_at_recovery' => prefix,
        'restored_source_sha256' => Maintenance.digest(@baseline), 'git_after_rollback' => git }
      @journal['restoration'] = receipt
      write_phase('restored')
      @store.event(@journal, 'rollback_verified', 'source_sha256' => receipt.fetch('restored_source_sha256'))
      record.merge!(receipt)
    end

    def verified_restoration(evidence)
      receipt = @journal.fetch('restoration')
      expected = @edits.each_with_index.to_h do |edit, index|
        sha = edit.fetch('before_sha256')
        AssessmentPacket.reference!(File.join(evidence, "restored-#{index}"), sha)
        [edit.fetch('path'), sha]
      end
      unless receipt.values_at('rollback', 'restored_files', 'restored_source_sha256', 'git_after_rollback') ==
             ['verified', expected, Maintenance.digest(@baseline), @git]
        raise Failure, 'Recorded patch restoration does not match the baseline'
      end
      receipt
    end

    def retain_outputs(evidence, preview, record)
      # Compare actual file bytes against the approved working snapshot. The
      # Git index can already contain the candidate bytes in a historical replay.
      changes = @edits.map do |edit|
        bytes = evidence_bytes(@checkout, edit.fetch('path'), edit.fetch('after_sha256'))
        edit.merge('content' => bytes.force_encoding(Encoding::UTF_8))
      end
      @preimage_source.verify!
      actual = AssessmentAdoptionPreview.render_diff(@preimage_source, changes)
      raise Failure, 'Final checkout diff differs from the approved patch' unless actual.b == preview.fetch('diff').b

      file = File.join(evidence, 'applied.diff')
      write_file(file, actual, 0o600)
      sha = @journal.dig('binding', 'diff_sha256')
      AssessmentPacket.reference!(file, sha)
      record.merge!('applied_diff_sha256' => sha, 'applied_diff_file' => file.delete_prefix(@source.root + '/'),
        'applied_source_sha256' => Maintenance.digest(@candidate), 'git_after_apply' => @git)
      @store.event(@journal, 'applied_diff_verified', 'sha256' => sha)
    end

    def verify_owner!(record)
      @source.verify!
      raise Failure, 'Owning checkout Git identity changed' unless @source.git_identity == @owner_git

      record['owner_source_unchanged'] = true
    end

    def cleanup(record, workspace_resource, state)
      verify_owner!(record)
      record['workspace_cleanup'] = @store.remove_resources!(@journal, [workspace_resource])
      record['state'] = record['workspace_cleanup'] == 'cleaned' ? state : 'rehearsal_incomplete'
    end
  end
end
