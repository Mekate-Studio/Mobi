# frozen_string_literal: true

require_relative 'build_inputs'

module Maintenance
  # Join the class definition observation to the launcher, its output task,
  # and an independent file fingerprint captured at the command boundary.
  module AssessmentSwiftExporterLocalJar
    PATH = 'build/tasks/_swift-export_jarJvm/swift-export-jvm.jar'
    MAX_BYTES = 1024 * 1024
    MAX_LAUNCHES = 16
    TRACE_SOURCE = %r{\Abuild/logs/amper_\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}_([1-9]\d{0,8})-[1-9]\d{0,8}_run/telemetry/kotlin_cli_traces\.jsonl\z}
    SHA = /\A[a-f0-9]{64}\z/
    module_function

    def fingerprint(work)
      path = File.join(work, PATH)
      BuildInputs.safe_file!(path, work)
      return unless File.realpath(path) == path

      File.open(path, File::RDONLY | File::NOFOLLOW) do |file|
        before = file.stat
        return unless before.file? && before.size.between?(1, MAX_BYTES)

        bytes = file.read(before.size + 1)
        current = File.lstat(path)
        return unless bytes.bytesize == before.size && signature(before) == signature(file.stat) &&
          signature(before) == signature(current) && File.realpath(path) == path

        { 'kind' => 'file', 'sha256' => Digest::SHA256.hexdigest(bytes), 'bytes' => bytes.bytesize }
      end
    rescue Failure, SystemCallError
      nil
    end

    def signature(stat)
      [stat.dev, stat.ino, stat.size, stat.mtime, stat.ctime]
    end

    def capture(root, windows)
      return unless windows && windows.size.between?(1, MAX_LAUNCHES) && windows.keys.all? { |name| name.match?(/\A[a-z0-9-]{1,40}\z/) }

      windows.to_h do |name, window|
        dir = File.join(root, name)
        files = Dir.children(dir).sort
        return unless files.size <= MAX_LAUNCHES

        events = files.map do |file|
          pid = /\Aexporter-([1-9]\d{0,8})\.tsv\z/.match(file)
          return unless pid

          path = File.join(dir, file)
          BuildInputs.safe_file!(path, dir)
          body = File.binread(path, 256)
          row = /\A([1-9]\d{0,8})\t([1-9]\d{0,19})\t([1-9]\d{0,19})\t([a-f0-9]{64})\t([1-9]\d{0,6})\t([a-f0-9]{64})\n\z/.match(body)
          return unless row && File.size(path) == body.bytesize && row[5].to_i <= MAX_BYTES

          { 'pid' => pid[1].to_i, 'parent_pid' => row[1].to_i, 'start_ns' => row[2].to_i, 'end_ns' => row[3].to_i,
            'identity' => { 'kind' => 'file', 'sha256' => row[4], 'bytes' => row[5].to_i }, 'main_class_sha256' => row[6] }
        end
        [name, window.merge('events' => events)]
      end
    rescue Failure, SystemCallError
      nil
    end

    def bind(launches, windows)
      failed = { 'state' => 'incomplete', 'reason' => 'swift_exporter_runtime_local_jar_bytes_unproven' }
      return failed unless windows.is_a?(Hash) && windows.size.between?(1, MAX_LAUNCHES) &&
        windows.values.all? { |window| valid_window?(window) }
      ordered = windows.values.sort_by { |window| window.fetch('start_ns') }
      return failed unless ordered.each_cons(2).all? { |a, b| a.fetch('end_ns') <= b.fetch('start_ns') }

      events = windows.flat_map { |name, window| window.fetch('events').map { |event| [name, window, event] } }
      return failed unless launches.size == events.size && events.map { |_, _, event| event.fetch('pid') }.uniq.size == launches.size

      last_fresh = nil
      receipts = launches.sort_by { |launch| launch['launch_start_ns'].to_i }.map do |launch|
        matches = events.select { |_, window, event| event_matches?(launch, window, event) }
        return failed unless matches.one?

        command, window, event = matches.first
        output = window['producer_identity']
        return failed.merge('reason' => 'swift_exporter_runtime_local_jar_bytes_changed') unless event['identity'] == output

        producer_status = launch.fetch('local_jar_producer_status')
        receipt = launch.slice('trace_id', 'java_exec_span', 'local_jar_producer_span', 'local_jar_producer_status')
          .merge('command' => command, 'identity' => output, 'main_class_sha256' => event.fetch('main_class_sha256'),
            'read_receipt_sha256' => Maintenance.digest(event))
        case producer_status
        when 'NoPreviousState'
          last_fresh = receipt
        when 'CacheHit'
          unless last_fresh && last_fresh.values_at('identity', 'main_class_sha256') == receipt.values_at('identity', 'main_class_sha256')
            return failed.merge('reason' => 'swift_exporter_runtime_cached_local_jar_unbound')
          end
          receipt['fresh_read_receipt_sha256'] = last_fresh.fetch('read_receipt_sha256')
        else
          return failed.merge('reason' => 'swift_exporter_runtime_local_jar_producer_status_unbound')
        end
        receipt
      end
      return failed unless receipts.map { |receipt| receipt['read_receipt_sha256'] }.uniq.size == events.size && receipts.any?

      { 'state' => 'matched', 'launches' => receipts }
    rescue Failure, KeyError, TypeError, NoMethodError
      failed
    end

    def valid_window?(window)
      start, finish, events = window.values_at('start_ns', 'end_ns', 'events')
      start.is_a?(Integer) && finish.is_a?(Integer) && start.positive? && start < finish &&
        events.is_a?(Array) && events.size <= MAX_LAUNCHES
    end

    def event_matches?(launch, window, event)
      source = TRACE_SOURCE.match(launch.fetch('source'))
      producer, start, finish = launch.values_at('producer_end_ns', 'launch_start_ns', 'launch_end_ns')
      return false unless source && [producer, start, finish].all?(Integer) && window['start_ns'] <= producer && producer <= start &&
        start < finish && finish <= window['end_ns']

      from, to = event.values_at('start_ns', 'end_ns')
      parent = source[1].to_i
      event['parent_pid'] == parent && event['pid'].is_a?(Integer) && event['pid'] > 1 && event['pid'] != parent &&
        from.is_a?(Integer) && to.is_a?(Integer) && start <= from && from <= to && to <= finish &&
        SHA.match?(event['main_class_sha256'].to_s) && identity?(event.fetch('identity'))
    end

    def identity?(identity)
      identity['kind'] == 'file' && SHA.match?(identity['sha256'].to_s) && identity['bytes'].is_a?(Integer) &&
        identity['bytes'].between?(1, MAX_BYTES)
    end
  end
end
