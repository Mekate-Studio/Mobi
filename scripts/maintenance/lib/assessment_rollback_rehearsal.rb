# frozen_string_literal: true

require_relative 'assessment_adoption_preview'
require_relative 'run_store'

module Maintenance
  # The only writable source here is the checkout allocated for this fixture.
  # The owning assessment remains the authority for the diff and its inputs.
  class AssessmentRollbackRehearsal
    class ForcedFailure < Failure; end

    STORE = '.maintenance/adoption-rollback-rehearsals'
    SCOPE = 'controlled_maven_apply_rollback'
    CHECK = 'scripts/maintenance/assessment_maven_check.rb'
    WORKER = 'scripts/maintenance/worker.rb'
    CHECK_TIMEOUT = 120
    STARTUP_TIMEOUT = 5
    GIT_ENV = { 'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C', 'GIT_CONFIG_GLOBAL' => File::NULL,
      'GIT_CONFIG_NOSYSTEM' => '1', 'GIT_OPTIONAL_LOCKS' => '0', 'GIT_ALLOW_PROTOCOL' => 'file' }.freeze

    def initialize(root, packet_path = nil, decision_path = nil)
      @source = Source.new(root)
      @packet_path, @decision_path = [packet_path, decision_path].map { |file| File.expand_path(file, @source.root) if file }
    end

    def run(interrupt_after_write: false, retain_diff: false)
      raise Failure, 'Choose either interruption or a retained diff' if interrupt_after_write && retain_diff

      preview = verify_preview
      report, path, = AssessmentPacket.read(@source.root, @packet_path)
      row = AssessmentAdoptionPreview.candidate!(report, path)
      patch = AssessmentPacket.candidate_patch!(@source, File.dirname(path), row)
      @edit = patch.first
      raise Failure, 'Rollback rehearsal requires one exact Maven declaration edit' unless patch.one?

      @git = preview.fetch('binding').fetch('git')
      raise Failure, 'Rollback rehearsal requires a source commit' unless @git.fetch('head').to_s.match?(/\A[0-9a-f]{40}\z/)

      load_check_inputs(row, File.dirname(path))
      git!(@source.root, 'check-ignore', '-q', '--', STORE + '/')
      @store = RunStore.new(File.join(@source.root, STORE))
      id = SecureRandom.hex(16)
      @store.lock(id) do
        @journal = @store.allocate(id, preview.slice('binding', 'review_sha256', 'diff_sha256'), { 'automatic_adoption' => false })
        record = record_header.merge('files' => preview.fetch('files'))
        rehearse(preview, record, interrupt_after_write: interrupt_after_write, retain_diff: retain_diff)
        finish(record)
      end
    end

    def recover(id)
      path = File.join(@source.root, STORE)
      raise Failure, 'No controlled rehearsal store' unless File.directory?(path)

      @store = RunStore.new(path)
      @store.lock(id, create: false) do
        @journal = @store.load(id)
        unless @journal.dig('pending_write', 'scope') == SCOPE && @journal['hold'] == false
          raise Failure, 'No recoverable controlled write for this run'
        end
        evidence = @store.resource_path(@journal, resource!('evidence'))
        result_path = @store.path(id, '.result.json')
        return completed_result(result_path, evidence) if File.exist?(result_path)

        diff, intent = load_pending_write(evidence)
        record = record_header.merge('files' => [@edit], 'failure' => 'coordinator_interrupted',
          'checks' => { 'baseline' => intent.fetch('baseline_check') },
          'baseline_source_sha256' => Maintenance.digest(@baseline), 'git_before' => @git)
        phase = @journal.fetch('write_phase')
        unless %w[planned written candidate_check_running candidate_quiescent restored].include?(phase)
          return refuse_recovery(record, 'Candidate JVM process state is uncertain')
        end

        workspace_resource = resource!('workspace')
        @workspace = @store.resource_path(@journal, workspace_resource)
        @checkout = @store.safe_path(@journal, 'workspace/checkout')
        if phase == 'candidate_check_running'
          begin
            stop_candidate_process
          rescue Failure, SystemCallError => error
            return refuse_recovery(record, error.message)
          end
        end
        record['candidate_process'] = @journal['candidate_process_stop'] if @journal.key?('candidate_process_stop')
        if phase == 'restored'
          record.merge!(restored_receipt!(evidence))
          begin
            verify_checkout!(@baseline) if File.exist?(@workspace)
          rescue Failure, Errno::ENOENT => error
            return refuse_recovery(record, error.message)
          end
        else
          rollback(diff, evidence, record)
          return record.merge('state' => 'rollback_incomplete') unless record['rollback'] == 'verified'

          remember_rollback(record)
        end

        record['state'] = 'rollback_verified'
        record['workspace_cleanup'] = @store.remove_resources!(@journal, [workspace_resource])
        return record.merge('state' => 'rollback_incomplete') unless record['workspace_cleanup'] == 'cleaned'

        finish(record)
      end
    end

    private

    def record_header
      @journal.fetch('binding').merge('schema' => 1, 'run_id' => @journal.fetch('id'), 'scope' => SCOPE,
        'adoption_authorized' => false, 'pr_creation_authorized' => false, 'retirement_authorized' => false, 'live_provider_requests' => 0)
    end

    def finish(record)
      @store.result(@journal, record.merge('ended_at' => Time.now.utc.iso8601,
        'result_file' => @store.path(@journal.fetch('id'), '.result.json').delete_prefix(@source.root + '/')))
    end

    def resource!(name)
      resources = @journal.fetch('resources').select { |entry| entry['path'] == name }
      raise Failure, "Missing or ambiguous rehearsal resource #{name}" unless resources.one? && resources.first['disposable'] == (name == 'workspace')

      resources.first
    end

    def refuse_recovery(record, reason)
      @store.event(@journal, 'rollback_refused', 'reason' => reason)
      record.merge!('state' => 'rollback_incomplete', 'rollback' => 'refused', 'rollback_error' => reason)
    end

    def completed_result(path, evidence)
      result = JSON.parse(File.read(path))
      unless result.values_at('scope', 'run_id', 'state', 'rollback', 'adoption_authorized', 'pr_creation_authorized') ==
             [SCOPE, @journal.fetch('id'), 'rollback_verified', 'verified', false, false] &&
             result['binding'] == @journal.dig('binding', 'binding') && result['workspace_cleanup'] == 'cleaned' &&
             resource!('workspace')['state'] == 'removed' && !File.exist?(@store.safe_path(@journal, 'workspace'))
        raise Failure, 'Rehearsal result is not a completed rollback'
      end

      AssessmentPacket.reference!(File.join(evidence, 'restored-preimage'), result.fetch('restored_file_sha256'))
      result
    end

    def load_pending_write(evidence)
      intent = @journal.fetch('pending_write')
      plans = events('candidate_write_planned')
      unless plans.one? && plans.first['intent_sha256'] == Maintenance.digest(intent)
        raise Failure, 'Controlled write intent changed'
      end

      check = intent.fetch('baseline_check')
      AssessmentPacket.reference!(File.join(evidence, 'baseline', 'evidence.json'), check.fetch('evidence_sha256'))
      identity = @journal.dig('binding', 'binding')
      @git = identity.fetch('git')
      @edit = intent.fetch('file')
      @baseline = JSON.parse(File.read(File.join(evidence, 'baseline-manifest.json')))
      unless Maintenance.digest(@baseline) == identity.fetch('source_sha256') &&
             @baseline.dig(@edit.fetch('path'), 'sha256') == @edit.fetch('before_sha256')
        raise Failure, 'Controlled recovery baseline changed'
      end
      @candidate = @baseline.merge(@edit.fetch('path') => @baseline.fetch(@edit.fetch('path')).merge('sha256' => @edit.fetch('after_sha256')))
      @preimage = evidence_bytes(evidence, 'baseline-preimage', @edit.fetch('before_sha256'))
      [evidence_bytes(evidence, 'approved.diff', @journal.dig('binding', 'diff_sha256')), intent]
    end

    def events(name)
      File.foreach(@store.path(@journal.fetch('id'), '.events.jsonl')).filter_map do |line|
        event = JSON.parse(line)
        event if event['event'] == name
      end
    end

    def evidence_bytes(directory, name, sha)
      file = File.join(directory, name)
      AssessmentPacket.reference!(file, sha)
      bytes = File.binread(file)
      raise Failure, 'Controlled recovery evidence changed' unless Digest::SHA256.hexdigest(bytes) == sha

      bytes
    end

    def remember_rollback(record)
      @journal['restoration'] = record.slice('rollback', 'restored_file_sha256', 'restored_source_sha256', 'git_after_rollback')
      @journal['write_phase'] = 'restored'
      @store.save(@journal)
    end

    def restored_receipt!(evidence)
      receipt = @journal.fetch('restoration')
      unless receipt.values_at('rollback', 'restored_file_sha256', 'restored_source_sha256', 'git_after_rollback') ==
             ['verified', @edit.fetch('before_sha256'), Maintenance.digest(@baseline), @git]
        raise Failure, 'Recorded restoration does not match the baseline'
      end

      AssessmentPacket.reference!(File.join(evidence, 'restored-preimage'), @edit.fetch('before_sha256'))
      receipt
    end

    def verify_preview
      AssessmentAdoptionPreview.preview(@source.root, @packet_path, @decision_path, rehearsal: true)
    end

    def load_check_inputs(row, directory)
      qualification = row.fetch('stages').fetch('qualification')
      unless qualification['scope'] == 'controlled_maven_leaf_jvm_consumer' &&
             qualification.dig('binding', 'adapter') == 'maven-fixture'
        raise Failure, 'Rollback rehearsal requires the controlled Maven checks'
      end

      @input = File.join(directory, 'maven-qualification-input.json')
      @input_sha = qualification.fetch('maven_input').fetch('sha256')
      AssessmentPacket.reference!(@input, @input_sha)
      input = JSON.parse(File.read(@input))
      @artifacts = row.dig('stages', 'upstream', 'fixture_verified_artifacts')
      unless input.values_at('coordinate', 'manifest', 'artifacts') == [row.fetch('coordinate'), @edit.fetch('path'), @artifacts]
        raise Failure, 'Maven check inputs differ from the approved patch'
      end

      @execution_files = qualification.fetch('binding').fetch('execution_files')
      @check_files = [File.realpath(RbConfig.ruby), File.join(@source.root, CHECK), *input.fetch('java').values]
      @check_files += [WORKER, *%w[core process_group resource_handlers run_store].map { |file| "scripts/maintenance/lib/#{file}.rb" }]
        .map { |file| File.join(@source.root, file) }
      @check_files << '/bin/ps'
      @artifacts.each do |phase, artifact|
        sha = artifact.dig('jar', 'sha256')
        raise Failure, 'Invalid selected JAR digest' unless sha.is_a?(String) && sha.match?(AssessmentPacket::SHA)

        jar = File.join(directory, 'evidence', sha + '.body')
        raise Failure, 'Unexpected Maven JAR path' unless input.fetch('jars').fetch(phase) == jar

        @check_files << jar
      end
      @probe_sha = Digest::SHA256.hexdigest(input.fetch('probe'))
      verify_check_inputs!
    end

    def verify_check_inputs!
      AssessmentPacket.reference!(@input, @input_sha)
      @check_files.each do |file|
        identity = { 'name' => File.basename(file), 'sha256' => Maintenance.file_sha(file) }
        unless File.file?(file) && File.realpath(file) == file && @execution_files.include?(identity)
          raise Failure, 'Maven qualification tool or byte identity changed'
        end
      end
    end

    def rehearse(preview, record, interrupt_after_write:, retain_diff:)
      @workspace = @store.directory(@journal, 'workspace')
      evidence = @store.directory(@journal, 'evidence', disposable: false)
      @checkout = File.join(@workspace, 'checkout')
      diff = preview.fetch('diff')
      write_file(File.join(evidence, 'approved.diff'), diff, 0o600)
      record['checks'] = {}
      attempted = false
      applied = false
      begin
        git!(@source.root, 'clone', '--quiet', '--shared', '--no-checkout', '--', @source.root, @checkout)
        git!(@checkout, 'checkout', '--quiet', '--detach', @git.fetch('head'))
        @source.copy_to(@checkout)
        @baseline = @source.files
        @candidate = @baseline.merge(@edit.fetch('path') => @baseline.fetch(@edit.fetch('path')).merge('sha256' => @edit.fetch('after_sha256')))
        verify_checkout!(@baseline)
        record['baseline_source_sha256'] = Maintenance.digest(@baseline)
        record['git_before'] = @git
        record['checks']['baseline'] = run_check('baseline', @workspace, evidence, @edit.fetch('before_sha256'))

        git!(@checkout, 'apply', '--check', '--whitespace=nowarn', input: diff)
        verify_review!
        verify_checkout!(@baseline)
        record_write_intent(evidence, record.fetch('checks').fetch('baseline'))
        attempted = true
        replace_file(@edit.fetch('content'), @edit.fetch('before_sha256'), @edit.fetch('after_sha256'))
        verify_checkout!(@candidate)
        record['applied_source_sha256'] = Maintenance.digest(@candidate)
        @store.event(@journal, 'candidate_verified', 'source_sha256' => record['applied_source_sha256'])
        write_phase('written')
        # Exercise a real process death before starting any candidate child.
        Process.kill('KILL', Process.pid) if interrupt_after_write

        record['checks']['candidate'] = run_check('candidate', @workspace, evidence, @edit.fetch('after_sha256'))
        verify_checkout!(@candidate)
        if retain_diff
          verify_review!
          retain_applied_diff(diff, evidence, record)
          applied = true
        else
          raise ForcedFailure, 'controlled_failure_after_candidate_checks'
        end
      rescue StandardError, Interrupt => error
        record['failure'] = error.message
        @store.event(@journal, 'rehearsal_failure', 'reason' => error.message)
        forced = error.is_a?(ForcedFailure)
      ensure
        if attempted && !applied
          if @journal['write_phase'] == 'candidate_check_running'
            refuse_recovery(record, 'Candidate JVM process state is uncertain')
          else
            rollback(diff, evidence, record)
            remember_rollback(record) if record['rollback'] == 'verified'
          end
        end
      end
      record['state'] = if applied
                          'apply_verified'
                        elsif record['rollback'] == 'refused'
                          'rollback_incomplete'
                        elsif forced && record['rollback'] == 'verified'
                          'rollback_verified'
                        else
                          'rehearsal_incomplete'
                        end
      @source.verify!
      raise Failure, 'Owning checkout Git identity changed' unless @source.git_identity == @git

      record['owner_source_unchanged'] = true
      # Keep a disputed workspace if reverse application or identity checks
      # fail. Otherwise preserve receipts and remove the disposable checkout.
      if record['rollback'] != 'refused'
        record['workspace_cleanup'] = @store.remove_resources!(@journal, @journal.fetch('resources').select { |entry| entry['disposable'] })
        record['state'] = 'rehearsal_incomplete' unless record['workspace_cleanup'] == 'cleaned'
      end
    end

    def verify_review!
      unless verify_preview.slice('binding', 'review_sha256', 'diff_sha256') == @journal.fetch('binding')
        raise Failure, 'Review identity changed during apply rehearsal'
      end
    end

    def retain_applied_diff(approved, evidence, record)
      actual = git!(@checkout, 'diff', '--no-ext-diff', '--no-textconv', '--no-color', '--binary',
        '--src-prefix=a/', '--dst-prefix=b/', '--', @edit.fetch('path'))
      raise Failure, 'Final checkout diff differs from the approved patch' unless actual.b == approved.b

      final_git = verify_checkout!(@candidate)
      path = File.join(evidence, 'applied.diff')
      expected_sha = @journal.dig('binding', 'diff_sha256')
      write_file(path, actual, 0o600)
      AssessmentPacket.reference!(path, expected_sha)
      record.merge!('applied_diff_sha256' => expected_sha, 'applied_diff_file' => path.delete_prefix(@source.root + '/'),
        'git_after_apply' => final_git)
      @store.event(@journal, 'applied_diff_verified', 'sha256' => expected_sha)
    end

    def verify_checkout!(files)
      checkout = Source.new(@checkout)
      git = checkout.git_identity
      unless checkout.files == files && git == @git
        raise Failure, 'Disposable checkout differs from the expected source or Git identity'
      end
      git
    end

    def record_write_intent(evidence, baseline_check)
      @preimage = File.binread(File.join(@checkout, @edit.fetch('path')))
      raise Failure, 'Controlled preimage changed before write' unless Digest::SHA256.hexdigest(@preimage) == @edit.fetch('before_sha256')

      write_file(File.join(evidence, 'baseline-preimage'), @preimage, 0o600)
      RunStore.atomic(File.join(evidence, 'baseline-manifest.json'), @baseline)
      intent = { 'scope' => SCOPE, 'file' => @edit.slice('path', 'before_sha256', 'after_sha256'), 'baseline_check' => baseline_check }
      @journal['pending_write'] = intent
      write_phase('planned')
      @store.event(@journal, 'candidate_write_planned', 'intent_sha256' => Maintenance.digest(intent))
    end

    def write_phase(phase)
      @journal['write_phase'] = phase
      @store.save(@journal)
    end

    def write_file(file, bytes, mode)
      File.open(file, File::WRONLY | File::CREAT | File::EXCL, mode) do |out|
        out.binmode
        out.write(bytes)
        out.flush
        out.fsync
      end
    end

    def replace_file(bytes, before_sha, after_sha)
      target = File.join(@checkout, @edit.fetch('path'))
      staging = File.join(@workspace, "stage-#{SecureRandom.hex(8)}")
      unless Digest::SHA256.hexdigest(bytes) == after_sha && File.realpath(target) == target
        raise Failure, 'Controlled write content or destination changed'
      end

      mode = File.stat(target).mode & 0o777
      write_file(staging, bytes, mode)
      File.chmod(mode, staging)
      AssessmentPacket.reference!(target, before_sha)
      File.rename(staging, target)
    ensure
      File.unlink(staging) if staging && File.file?(staging)
    end

    def rollback(diff, evidence, record)
      @store.event(@journal, 'rollback_planned')
      snapshot = Source.new(@checkout)
      unless snapshot.git_identity == @git && [@baseline, @candidate].include?(snapshot.files)
        raise Failure, 'Rollback refused to overwrite unexpected checkout changes'
      end

      if snapshot.files == @candidate
        git!(@checkout, 'apply', '--reverse', '--check', '--whitespace=nowarn', input: diff)
        replace_file(@preimage, @edit.fetch('after_sha256'), @edit.fetch('before_sha256'))
      end
      restored_git = verify_checkout!(@baseline)
      restored = File.binread(File.join(@checkout, @edit.fetch('path')))
      unless restored == @preimage
        raise Failure, 'Rollback did not restore the original bytes'
      end

      File.binwrite(File.join(evidence, 'restored-preimage'), restored)
      record.merge!('rollback' => 'verified', 'restored_file_sha256' => Digest::SHA256.hexdigest(restored),
        'restored_source_sha256' => Maintenance.digest(@baseline), 'git_after_rollback' => restored_git)
      @store.event(@journal, 'rollback_verified', 'source_sha256' => record['restored_source_sha256'])
    rescue StandardError, Interrupt => error
      record.merge!('rollback' => 'refused', 'rollback_error' => error.message)
      @store.event(@journal, 'rollback_refused', 'reason' => error.message)
    end

    def run_candidate_process(argv, env, control)
      worker = File.join(@source.root, WORKER)
      nonce = SecureRandom.hex(16)
      coordinator = ProcessGroup.identity(Process.pid)
      raise Failure, 'Candidate coordinator identity unavailable' unless coordinator

      config = { 'argv' => argv, 'cwd' => @checkout, 'env' => env, 'coordinator' => coordinator,
        'lifetime_seconds' => CHECK_TIMEOUT + STARTUP_TIMEOUT + 2, 'grace_seconds' => 1,
        'coordinator_loss_grace_seconds' => 15 }
      RunStore.atomic(File.join(control, 'command.json'), config)
      @journal['candidate_process'] = { 'nonce' => nonce }
      write_phase('candidate_check_running')

      begin
        pid = Process.spawn(env, argv.first, worker, control, nonce, pgroup: true, unsetenv_others: true,
          close_others: true, in: File::NULL, out: File.join(control, 'supervisor.log'), err: [:child, :out], umask: 0o077)
        owner = wait_candidate_receipt(control, 'started.json', pid, STARTUP_TIMEOUT)
        unless owner['pid'] == pid && owner['nonce'] == nonce && ProcessGroup.owned?(owner, ProcessGroup.identity(pid))
          raise Failure, 'Candidate supervisor identity mismatch'
        end
        @journal['candidate_process']['owner'] = owner
        @store.save(@journal)
        @store.event(@journal, 'candidate_process_owned', 'pgid' => pid, 'owner_sha256' => Maintenance.digest(owner))
        write_file(File.join(control, 'grant'), nonce, 0o600)

        finished = wait_candidate_receipt(control, 'finished.json', pid, CHECK_TIMEOUT)
        unless finished.values_at('schema', 'nonce') == [1, nonce]
          raise Failure, 'Candidate JVM exit receipt is invalid'
        end
        if ProcessGroup.members(pid) == [pid]
          write_file(File.join(control, 'release'), nonce, 0o600)
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 1
          until Process.waitpid(pid, Process::WNOHANG) || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
            sleep 0.02
          end
        end
        finished.values_at('exit', 'signal') == [0, nil]
      ensure
        begin
          stop_candidate_process
        ensure
          begin
            Process.waitpid(pid, Process::WNOHANG) if pid
          rescue Errno::ECHILD
            # The wait loop already collected the supervisor.
          end
        end
      end
    end

    def wait_candidate_receipt(control, name, pid, timeout)
      file = File.join(control, name)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      until File.file?(file)
        if Process.waitpid(pid, Process::WNOHANG) || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
          raise Failure, "Candidate supervisor did not publish #{name}"
        end
        sleep 0.02
      end
      candidate_receipt(file)
    end

    def candidate_receipt(file)
      raise Failure, 'Candidate supervisor receipt unavailable' unless File.file?(file) && !File.symlink?(file) && File.size(file) <= 16_384

      receipt = JSON.parse(File.read(file))
      raise Failure, 'Candidate supervisor receipt is invalid' unless receipt.is_a?(Hash)

      receipt
    rescue JSON::ParserError
      raise Failure, 'Candidate supervisor receipt is invalid'
    end

    def stop_candidate_process
      control = @store.safe_path(@journal, 'evidence/candidate')
      step = @journal.fetch('candidate_process', {})
      owner = step['owner']
      ownership = events('candidate_process_owned')
      unless owner.is_a?(Hash) && owner['nonce'] == step['nonce'] && owner['nonce'].to_s.match?(RunStore::ID) &&
             owner['host'] == ProcessGroup.host && owner['uid'] == Process.uid && owner['pgid'] == owner['pid'] &&
             owner['pid'].is_a?(Integer) && owner['pid'] > 1 && owner['pid'] != Process.getpgrp &&
             ownership.one? && ownership.first.values_at('pgid', 'owner_sha256') == [owner['pgid'], Maintenance.digest(owner)] &&
             candidate_receipt(File.join(control, 'started.json')) == owner
        raise Failure, 'Candidate JVM process ownership is uncertain'
      end

      @store.event(@journal, 'candidate_stop_planned', 'pgid' => owner['pgid'])
      outcome = ProcessGroup.stop(owner)
      @journal['candidate_process_stop'] = { 'pgid' => owner['pgid'], 'outcome' => outcome }
      write_phase('candidate_quiescent')
      @store.event(@journal, 'candidate_process_quiescent', @journal.fetch('candidate_process_stop'))
    end

    def run_check(phase, workspace, evidence, manifest_sha)
      verify_check_inputs!
      control = File.join(evidence, phase)
      work = File.join(workspace, phase)
      %w[output home tmp].each { |name| FileUtils.mkdir_p(File.join(work, name)) }
      Dir.mkdir(control)
      receipt = File.join(control, 'check.json')
      env = { 'PATH' => '/usr/bin:/bin', 'HOME' => File.join(work, 'home'), 'TMPDIR' => File.join(work, 'tmp'),
        'MOBI_PHASE' => phase, 'MOBI_RESULT_PATH' => receipt }
      argv = [File.realpath(RbConfig.ruby), File.join(@source.root, CHECK), @checkout, File.join(work, 'output'), @input]
      passed = if phase == 'candidate'
                 run_candidate_process(argv, env, control)
               else
                 Maintenance.run(argv, cwd: @checkout, env: env, log: File.join(control, 'check.log'), timeout: CHECK_TIMEOUT).success?
               end
      raise Failure, "#{phase} Maven qualification failed" unless passed

      result = JSON.parse(File.read(receipt))
      result_file = File.join(control, 'evidence.json')
      AssessmentPacket.reference!(result_file, result.fetch('evidence_sha256'))
      evidence_data = JSON.parse(File.read(result_file))
      unless result.values_at('check', 'phase', 'status') == ['maven-fixture', phase, 'passed'] &&
             evidence_data.values_at('manifest_sha256', 'jar_sha256', 'probe_sha256') ==
               [manifest_sha, @artifacts.dig(phase, 'jar', 'sha256'), @probe_sha]
        raise Failure, 'Maven qualification receipt does not bind the rehearsal bytes'
      end

      verify_check_inputs!
      @store.event(@journal, 'qualification_passed', 'phase' => phase, 'sha256' => result['evidence_sha256'])
      { 'state' => 'passed', 'manifest_sha256' => manifest_sha, 'jar_sha256' => evidence_data.fetch('jar_sha256'),
        'evidence_file' => result_file.delete_prefix(@source.root + '/'), 'evidence_sha256' => result.fetch('evidence_sha256') }
    end

    def git!(directory, *args, input: '')
      output, _, status = Open3.capture3(GIT_ENV, '/usr/bin/git', '-c', 'core.hooksPath=/dev/null', *args,
        stdin_data: input, chdir: directory, unsetenv_others: true)
      raise Failure, "Controlled Git #{args.first} failed" unless status.success?

      output
    end
  end
end
