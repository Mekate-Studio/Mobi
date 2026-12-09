# frozen_string_literal: true

require_relative 'assessment_release_identity'
require 'uri'

module Maintenance
  module AssessmentToolchainBuildInfo
    REGISTRY = 'https://packages.jetbrains.team/maven/p/amper/amper'
    ARTIFACT_PATH = '/org/jetbrains/amper/amper-build-info'
    DELIVERY_HOST = 'db2uklzeiyqq6.cloudfront.net'
    DELIVERY_ROOT = '/1104134873431408896/maven/5273713366136766454'
    MAX_BYTES = 64 * 1024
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

    def redirect_target(url, headers)
      version = source_version(url)
      locations = headers.lines.filter_map { |line| line[/\ALocation:[ \t]*([^\r\n]+)\r?\n?\z/i, 1] }
      raise Failure, 'toolchain_build_info_redirect_scope' unless version && locations.size == 1

      target = URI(locations.first)
      unless target.is_a?(URI::HTTPS) && target.host == DELIVERY_HOST && target.port == 443 && !target.userinfo && !target.fragment &&
          target.path == DELIVERY_ROOT + artifact_path(version) && target.query&.bytesize.to_i.between?(1, 2048) &&
          target.query.match?(/\A[A-Za-z0-9._~%&=+-]+\z/)
        raise Failure, 'toolchain_build_info_redirect_scope'
      end
      pairs = URI.decode_www_form(target.query)
      keys = pairs.map(&:first).sort
      unless [%w[Expires Key-Pair-Id Signature], %w[Expires Key-Pair-Id Signature v]].include?(keys) && pairs.all? { |_, value| !value.empty? }
        raise Failure, 'toolchain_build_info_redirect_scope'
      end
      target
    rescue URI::InvalidURIError, ArgumentError
      raise Failure, 'toolchain_build_info_redirect_scope'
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
