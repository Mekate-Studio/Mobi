# frozen_string_literal: true

require 'find'

module Maintenance
  # A completed baseline can outlive its disposable workspace and the process
  # that ran it. The journal binds the receipt before the candidate starts.
  module AssessmentBaseline
    FILE = 'baseline-receipt.json'
    MAX_FILES = 4096
    MAX_BYTES = 512 * 1024 * 1024
    module_function

    def record(store, journal, steps)
      dirs = steps.map { |step| 'steps/baseline-' + step.fetch('check') }
      files = manifest(journal.fetch('root'), dirs)
      receipt = { 'run_id' => journal.fetch('id'), 'binding' => journal.fetch('binding'), 'steps' => steps, 'files' => files }
      path = store.safe_path(journal, FILE)
      RunStore.atomic(path, receipt)
      store.event(journal, 'baseline_receipt_recorded', 'sha256' => Maintenance.file_sha(path))
    end

    def load(store, journal)
      history = store.path(journal.fetch('id'), '.events.jsonl')
      event = File.foreach(history).map { |line| JSON.parse(line) }.find { |entry| entry['event'] == 'baseline_receipt_recorded' }
      return unless event

      path = store.safe_path(journal, FILE)
      raise Failure, 'Saved baseline receipt changed' unless File.file?(path) && File.size(path) <= 1024 * 1024 && Maintenance.file_sha(path) == event.fetch('sha256')
      receipt = JSON.parse(File.read(path))
      steps = receipt.fetch('steps')
      unless receipt.values_at('run_id', 'binding') == journal.values_at('id', 'binding') &&
             steps.any? && steps.all? { |step| step.values_at('phase', 'status') == %w[baseline passed] && step.fetch('check').match?(/\A[a-z][a-z0-9-]*\z/) }
        raise Failure, 'Saved baseline identity changed'
      end
      dirs = steps.map { |step| 'steps/baseline-' + step.fetch('check') }
      raise Failure, 'Saved baseline evidence changed' unless receipt.fetch('files') == manifest(journal.fetch('root'), dirs)

      receipt.merge('sha256' => event.fetch('sha256'))
    rescue SystemCallError, JSON::ParserError, KeyError, TypeError
      raise Failure, 'Saved baseline evidence unavailable'
    end

    def restore(store, journal, receipt)
      original = store.load(receipt.fetch('run_id'))
      raise Failure, 'Saved baseline receipt changed' unless load(store, original) == receipt

      receipt.fetch('steps').each do |step|
        store.directory(journal, 'steps/baseline-' + step.fetch('check'), disposable: false)
      end
      receipt.fetch('files').each do |relative, sha|
        source = store.safe_path(original, relative)
        target = store.safe_path(journal, relative)
        FileUtils.mkdir_p(File.dirname(target))
        FileUtils.copy_file(source, target)
        raise Failure, 'Saved baseline evidence changed during restore' unless Maintenance.file_sha(target) == sha
      end
      store.event(journal, 'baseline_receipt_reused', 'from_run_id' => receipt.fetch('run_id'), 'sha256' => receipt.fetch('sha256'))
      receipt.fetch('steps')
    end

    def manifest(root, dirs)
      files = {}; bytes = 0
      dirs.each do |relative|
        Find.find(File.join(root, relative)) do |path|
          stat = File.lstat(path)
          next if stat.directory?
          raise Failure, 'Unsafe saved baseline evidence' unless stat.file? && File.realpath(path) == path
          next if path == File.join(root, relative, '.resource-owner.json')

          bytes += stat.size
          raise Failure, 'Saved baseline evidence limit exceeded' if files.size >= MAX_FILES || bytes > MAX_BYTES
          files[path.delete_prefix(root + '/')] = Maintenance.file_sha(path)
        end
      end
      files
    end
  end
end
