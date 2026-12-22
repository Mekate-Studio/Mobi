# frozen_string_literal: true

require_relative 'assessment_jvm_system_image'
require_relative 'assessment_swift_exporter_runtime'

module Maintenance
  module AssessmentSwiftExporterRuntimeJdk
    PROOF = 'swift_exporter_runtime_jdk'
    GAP = 'swift_exporter_runtime_jdk_bytes_unproven'
    MATCHED = 'selected_swift_exporter_runtime_jdk_bytes_matched'
    FILES = %w[bin/java lib/modules].freeze
    LIMITS = [1024 * 1024, 256 * 1024 * 1024].freeze
    COMMANDS = AssessmentLocalKlibs::COMMANDS
    SHA = /[a-f0-9]{64}/
    FILE_ROW = /([1-9]\d{0,19})\t([1-9]\d{0,19})\t(#{SHA})\t([1-9]\d{0,8})/
    ROW = /\A([1-9]\d{0,19})\t([1-9]\d{0,19})\t(#{SHA})\t#{FILE_ROW}\t#{FILE_ROW}\n\z/
    module_function

    def sample(java_home)
      home = File.realpath(java_home)
      capture = AssessmentJvmSystemImage.sample(home, files: FILES, file_keys: true)
      capture&.merge('java_executable_sha256' => Digest::SHA256.hexdigest(File.join(home, 'bin/java')))
    rescue SystemCallError
      nil
    end

    def capture(root, windows)
      return {} unless windows&.keys&.sort == COMMANDS.sort

      windows.to_h do |name, window|
        directory = File.join(root, name)
        files = Dir.children(directory)
        # Each command launches the exporter exactly once in this scope.
        return {} unless files.one?

        match = /\Aruntime-([1-9]\d{0,8})\.tsv\z/.match(files.first)
        return {} unless match

        path = File.join(directory, files.first)
        BuildInputs.safe_file!(path, directory)
        body = File.binread(path, 512)
        row = ROW.match(body)
        return {} unless row && File.size(path) == body.bytesize

        mapped = FILES.zip([row.captures[3, 4], row.captures[7, 4]]).to_h.transform_values do |dev, ino, sha, bytes|
          { 'device' => dev.to_i, 'inode' => ino.to_i, 'sha256' => sha, 'bytes' => bytes.to_i }
        end
        event = { 'pid' => match[1].to_i, 'start_ns' => row[1].to_i, 'end_ns' => row[2].to_i,
          'java_executable_sha256' => row[3], 'files' => mapped }
        [name, window.merge('event' => event)]
      end
    rescue Failure, SystemCallError
      {}
    end

    def valid_image?(image)
      image.is_a?(Hash) && image['java_executable_sha256'].to_s.match?(/\A#{SHA}\z/) &&
        image['home_sha256'].to_s.match?(/\A#{SHA}\z/) && image['files'].is_a?(Hash) &&
        image['files'].keys.sort == FILES.sort && FILES.zip(LIMITS).all? do |name, limit|
          file = image['files'][name]
          file['kind'] == 'file' && file['bytes'].is_a?(Integer) && file['bytes'].between?(1, limit) &&
            file.values_at('sha256', 'stat_sha256').all? { |value| value.to_s.match?(/\A#{SHA}\z/) } &&
            file.values_at('device', 'inode').all? { |value| value.is_a?(Integer) && value.positive? }
        end
    end

    def derive(traces, owners)
      result = { 'state' => 'incomplete', 'scope' => 'local_mapped_swift_exporter_jdk_files', 'gaps' => [GAP] }
      windows = owners.fetch(PROOF)
      jar_windows = owners.fetch('swift_exporter_local_jar')
      return result unless traces && Maintenance.digest(traces) == owners['compiler_traces_sha256'] &&
        windows.keys.sort == COMMANDS.sort && jar_windows.keys.sort == COMMANDS.sort

      launches = AssessmentSwiftExporterRuntime.launcher_calls(traces).sort_by { |row| row.fetch('launch_start_ns') }
      local = AssessmentSwiftExporterLocalJar.bind(launches, jar_windows)
      return result unless local['state'] == 'matched' && launches.size == COMMANDS.size

      image = windows.fetch(COMMANDS.first).fetch('before')
      return result unless valid_image?(image) && windows.values.all? { |window| window['before'] == image && window['after'] == image }

      matches = COMMANDS.zip(launches, local.fetch('launches'), %w[NoPreviousState CacheHit]).map do |command, launch, jar, producer|
        window = windows.fetch(command)
        jar_window = jar_windows.fetch(command)
        return result unless jar['command'] == command && jar['local_jar_producer_status'] == producer &&
          window.values_at('start_ns', 'end_ns') == jar_window.values_at('start_ns', 'end_ns')

        event = window.fetch('event')
        jar_event = jar_window.fetch('events').find { |row| Maintenance.digest(row) == jar['read_receipt_sha256'] }
        return result unless jar_event && event['pid'] == jar_event['pid'] &&
          event.values_at('start_ns', 'end_ns').all?(Integer) &&
          jar_event['end_ns'] <= event['start_ns'] && event['start_ns'] <= event['end_ns'] && event['end_ns'] <= launch['launch_end_ns']
        return result unless launch['java_version'].to_s.match?(/\A25(?:\.\d+){0,3}\z/) &&
          event['java_executable_sha256'] == launch['java_executable_sha256'] &&
          event['java_executable_sha256'] == image['java_executable_sha256'] &&
          event['files'] == image['files'].transform_values { |file| file.slice('device', 'inode', 'sha256', 'bytes') }

        jar.slice('trace_id', 'java_exec_span', 'local_jar_producer_status', 'command').merge(
          'jar_read_receipt_sha256' => jar.fetch('read_receipt_sha256'), 'mapped_read_receipt_sha256' => Maintenance.digest(event))
      end
      result.merge('state' => MATCHED, 'gaps' => [], 'launches' => matches,
        'files' => image.fetch('files').transform_values { |id| id.slice('sha256', 'bytes') })
    rescue Failure, KeyError, TypeError, NoMethodError, ArgumentError
      result
    end
  end
end
