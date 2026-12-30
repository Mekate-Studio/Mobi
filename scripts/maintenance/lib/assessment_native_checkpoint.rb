# frozen_string_literal: true

require_relative 'recovery'

module Maintenance
  # The assessment owns the logical run and the provider budget. The executor
  # owns each native attempt and can only restart after its previous resources
  # have been accounted for and released.
  class AssessmentNativeCheckpoint
    INTERRUPTED = %w[interrupted coordinator_interrupted].freeze
    MAX_ATTEMPTS = 2

    attr_reader :reused, :retry_pending

    def initialize(path, run_id:, checkpoint_baseline: false)
      @path, @run_id = path, run_id
      @checkpoint_baseline = checkpoint_baseline
      @reused = false
    end

    def checkpoint_baseline?
      @checkpoint_baseline
    end

    def obtain(executor, store, deadline:)
      @expected = { 'schema' => 1, 'assessment_run_id' => @run_id, 'executor_binding' => executor.binding }
      state = load(@expected)
      id = state.fetch('attempts').last
      baseline = nil
      if id && File.exist?(store.path(id, '.json'))
        recovery = Recovery.new(store)
        journal = store.load(id)
        raise Failure, 'Native attempt binding changed' unless journal['binding'] == executor.binding
        raise Failure, 'Native attempt is held for review' if journal['hold']

        result = recover_result(recovery, store, id, executor)
        if checkpoint_baseline? && retryable_reason?(result)
          baseline = AssessmentBaseline.load(store, journal)
        end
        unless INTERRUPTED.include?(result.fetch('reason')) || (baseline && result['reason'] == 'check_timeout' && state['attempts'].size < MAX_ATTEMPTS)
          @reused = true
          return result
        end

        cleanup = recovery.cleanup(id, apply: true, discard: true)
        raise Failure, 'Native attempt cleanup is incomplete' unless cleanup['state'] == 'cleaned'
        id = nil
      end
      unless id
        raise Failure, 'Native attempt limit exhausted' if state.fetch('attempts').size >= MAX_ATTEMPTS
        id = SecureRandom.hex(16)
        state.fetch('attempts') << id
        RunStore.atomic(@path, state.merge('sha256' => Maintenance.digest(state)))
      end

      result = executor.run(id: id, deadline: deadline, baseline: baseline)
      @retry_pending = checkpoint_baseline? && state['attempts'].size < MAX_ATTEMPTS && result['reason'] == 'check_timeout' &&
                       result.fetch('steps').any? { |step| step.values_at('phase', 'status') == %w[baseline passed] }
      result
    end

    def evidence
      attempts = load(@expected).fetch('attempts')
      raise Failure, 'Native checkpoint has no recorded attempts' if attempts.empty?

      { 'file' => File.basename(@path), 'sha256' => Maintenance.file_sha(@path), 'attempts' => attempts }
    end

    private

    def retryable_reason?(result)
      INTERRUPTED.include?(result.fetch('reason')) || result['reason'] == 'check_timeout'
    end

    def load(expected)
      return expected.merge('attempts' => []) unless File.exist?(@path) || File.symlink?(@path)

      raise Failure, 'Invalid native checkpoint file' unless File.file?(@path) && !File.symlink?(@path) && File.size(@path) <= 64 * 1024
      state = JSON.parse(File.read(@path))
      attempts = state['attempts']
      unless state.delete('sha256') == Maintenance.digest(state) &&
             state.reject { |key, _| key == 'attempts' } == expected &&
             attempts.is_a?(Array) && attempts.size.between?(1, MAX_ATTEMPTS) &&
             attempts.uniq == attempts && attempts.all? { |id| id.is_a?(String) && RunStore::ID.match?(id) }
        raise Failure, 'Native checkpoint binding changed'
      end
      state
    rescue JSON::ParserError
      raise Failure, 'Invalid native checkpoint file'
    end

    def recover_result(recovery, store, id, executor)
      # Recover proves quiescence. It never trusts a PID alone and creates an
      # inconclusive result if the coordinator died before recording one.
      unless recovery.recover(id, action: 'stop')['state'] == 'quiescent'
        raise Failure, 'Native attempt ownership is uncertain'
      end
      executor.verify_inputs!
      result = JSON.parse(File.read(store.path(id, '.result.json')))
      unless result['run_id'] == id && result['binding'] == executor.binding && result['adoption_authorized'] == false
        raise Failure, 'Native result binding changed'
      end
      steps = result.fetch('steps')
      if result['state'] == 'checks_passed' &&
         (steps.map { |step| step['phase'] }.uniq != %w[baseline candidate] || steps.any? { |step| step['status'] != 'passed' })
        raise Failure, 'Saved native pair is incomplete'
      end
      steps.each do |step|
        raise Failure, 'Invalid saved native step' unless %w[baseline candidate].include?(step['phase']) &&
          step['check'].match?(/\A[a-z][a-z0-9-]*\z/)

        file = File.join(store.path(id), 'steps', "#{step['phase']}-#{step['check']}", 'check.json')
        unless File.file?(file) && File.realpath(file) == file && Maintenance.file_sha(file) == step.fetch('output_sha256').fetch('check.json')
          raise Failure, 'Saved native check receipt changed'
        end
        receipt = JSON.parse(File.read(file))
        unless receipt.values_at('phase', 'check', 'status') == step.values_at('phase', 'check', 'status')
          raise Failure, 'Saved native check identity changed'
        end
      end
      result
    rescue KeyError, JSON::ParserError
      raise Failure, 'Saved native result is incomplete'
    end
  end
end
