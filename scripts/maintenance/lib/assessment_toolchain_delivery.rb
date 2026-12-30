# frozen_string_literal: true

require_relative 'assessment_release_names'
require_relative 'assessment_jetbrains_delivery'

module Maintenance
  module AssessmentToolchainDelivery
    REGISTRY = 'https://packages.jetbrains.team/maven/p/amper/amper'
    DELIVERY_HOST = AssessmentJetBrainsDelivery::HOST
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
      AssessmentJetBrainsDelivery.signed_target(path && DELIVERY_ROOT + path, headers, failure: 'toolchain_artifact_redirect_scope')
    end

    def archive_path(url)
      return unless url.start_with?(REGISTRY + '/')

      path = url.delete_prefix(REGISTRY)
      match = %r{\A/org/jetbrains/kotlin/kotlin-cli/(?<version>[^/]+)/kotlin-cli-\k<version>-dist\.tgz\z}.match(path)
      path if match && AssessmentReleaseNames.strict?(match[:version])
    end

    def archive_redirect_target(url, headers)
      path = archive_path(url)
      AssessmentJetBrainsDelivery.signed_target(path && DELIVERY_ROOT + path, headers, failure: 'toolchain_archive_redirect_scope')
    end

  end
end
