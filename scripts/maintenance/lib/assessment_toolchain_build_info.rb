# frozen_string_literal: true

require_relative 'assessment_release_identity'
require_relative 'assessment_toolchain_delivery'

module Maintenance
  module AssessmentToolchainBuildInfo
    REGISTRY = AssessmentToolchainDelivery::REGISTRY
    ARTIFACT_PATH = '/org/jetbrains/amper/amper-build-info'
    MAX_BYTES = AssessmentToolchainDelivery::MAX_BYTES
    DEV_VERSION = /\A\d+\.\d+\.\d+-dev-\d+\z/
    HELPER = File.expand_path('../assessment_toolchain_build_info.py', __dir__).freeze
    module_function

    def artifact_path(version)
      ARTIFACT_PATH + "/#{version}/amper-build-info-#{version}-sources.jar"
    end

    def source_url(version)
      REGISTRY + artifact_path(version)
    end

    def source_version(url)
      return unless url.start_with?(REGISTRY + ARTIFACT_PATH + '/')
      version = url.delete_prefix(REGISTRY + ARTIFACT_PATH + '/').split('/', 2).first
      version if AssessmentReleaseNames.strict?(version) && url == source_url(version)
    end

    def revision(body, version)
      out, _err, status = Open3.capture3({ 'PYTHONDONTWRITEBYTECODE' => '1', 'PATH' => '/usr/bin:/bin' },
        '/usr/bin/python3', HELPER, version, stdin_data: body, binmode: true, unsetenv_others: true)
      raise Failure, 'toolchain_build_info_inspection_failed' unless status.success? && out.bytesize <= 1024
      result = JSON.parse(out)
      raise Failure, result.fetch('reason') unless result['state'] == 'collected'
      unless result['revision'].match?(AssessmentReleaseIdentity::SHA) && result['member_sha256'].match?(AssessmentReleaseIdentity::DIGEST)
        raise Failure, 'toolchain_build_info_inspection_failed'
      end
      result.slice('revision', 'member_sha256').merge('inspector_sha256' => Maintenance.file_sha(HELPER))
    rescue SystemCallError, JSON::ParserError, KeyError, NoMethodError
      raise Failure, 'toolchain_build_info_inspection_failed'
    end
  end
end
