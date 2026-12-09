# frozen_string_literal: true

require_relative 'assessment_release_names'
require 'uri'

module Maintenance
  module AssessmentToolchainDelivery
    REGISTRY = 'https://packages.jetbrains.team/maven/p/amper/amper'
    DELIVERY_HOST = 'db2uklzeiyqq6.cloudfront.net'
    DELIVERY_ROOT = '/1104134873431408896/maven/5273713366136766454'
    MAX_BYTES = 64 * 1024
    module_function

    def redirect_path(url)
      return unless url.start_with?(REGISTRY + '/')

      path = url.delete_prefix(REGISTRY)
      match = %r{\A/org/jetbrains/amper/amper-build-info/(?<version>[^/]+)/amper-build-info-\k<version>-sources\.jar\z}.match(path)
      match ||= %r{\A/org/jetbrains/kotlin/kotlin-cli/(?<version>[^/]+)/kotlin-cli-\k<version>-wrapper(?:\.bat)?\z}.match(path)
      path if match && AssessmentReleaseNames.strict?(match[:version])
    end

    def redirect_target(url, headers)
      path = redirect_path(url)
      locations = headers.lines.filter_map { |line| line[/\ALocation:[ \t]*([^\r\n]+)\r?\n?\z/i, 1] }
      raise Failure, 'toolchain_artifact_redirect_scope' unless path && locations.size == 1

      target = URI(locations.first)
      unless target.is_a?(URI::HTTPS) && target.host == DELIVERY_HOST && target.port == 443 && !target.userinfo && !target.fragment &&
          target.path == DELIVERY_ROOT + path && target.query&.bytesize.to_i.between?(1, 2048) &&
          target.query.match?(/\A[A-Za-z0-9._~%&=+-]+\z/)
        raise Failure, 'toolchain_artifact_redirect_scope'
      end
      pairs = URI.decode_www_form(target.query)
      keys = pairs.map(&:first).sort
      unless [%w[Expires Key-Pair-Id Signature], %w[Expires Key-Pair-Id Signature v]].include?(keys) && pairs.all? { |_, value| !value.empty? }
        raise Failure, 'toolchain_artifact_redirect_scope'
      end
      target
    rescue URI::InvalidURIError, ArgumentError
      raise Failure, 'toolchain_artifact_redirect_scope'
    end

  end
end
