# frozen_string_literal: true

require_relative 'assessment_jvm_system_image'

module Maintenance
  module AssessmentMappedJdk
    FILES = %w[bin/java lib/modules].freeze
    LIMITS = [1024 * 1024, 256 * 1024 * 1024].freeze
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

    def event(directory, file)
      match = /\Aruntime-([1-9]\d{0,8})\.tsv\z/.match(file)
      return unless match

      path = File.join(directory, file)
      BuildInputs.safe_file!(path, directory)
      body = File.binread(path, 512)
      row = ROW.match(body)
      return unless row && File.size(path) == body.bytesize

      mapped = FILES.zip([row.captures[3, 4], row.captures[7, 4]]).to_h.transform_values do |dev, ino, sha, bytes|
        { 'device' => dev.to_i, 'inode' => ino.to_i, 'sha256' => sha, 'bytes' => bytes.to_i }
      end
      { 'pid' => match[1].to_i, 'start_ns' => row[1].to_i, 'end_ns' => row[2].to_i,
        'java_executable_sha256' => row[3], 'files' => mapped }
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

    def same_mapping?(event, image)
      event['java_executable_sha256'] == image['java_executable_sha256'] &&
        event['files'] == image.fetch('files').transform_values { |file| file.slice('device', 'inode', 'sha256', 'bytes') }
    end

    def fingerprints(image)
      image.fetch('files').transform_values { |id| id.slice('sha256', 'bytes') }
    end
  end
end
