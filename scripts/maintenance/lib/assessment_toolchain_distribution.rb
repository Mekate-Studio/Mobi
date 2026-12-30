# frozen_string_literal: true

require_relative 'assessment_toolchain_build_info'

module Maintenance
  module AssessmentToolchainDistribution
    ROOT = AssessmentToolchainDelivery::REGISTRY + '/org/jetbrains/kotlin/kotlin-cli'
    WRAPPERS = { 'kotlin' => '-wrapper', 'kotlin.bat' => '-wrapper.bat' }.freeze
    LIMITS = { 'versions' => 1, 'provider_reads' => 5, 'seconds_per_read' => 10,
      'wrapper_bytes' => AssessmentToolchainDelivery::MAX_BYTES, 'checksum_bytes' => 4096 }.freeze
    module_function

    def base_url(version)
      raise Failure, 'toolchain_distribution_invalid_version' unless AssessmentReleaseNames.strict?(version)
      ROOT + "/#{version}/kotlin-cli-#{version}"
    end

    # These are literal published pins, not an interpretation of the scripts.
    def literal(content, variable, windows:)
      prefix = windows ? 'set ' : ''
      values = content.scan(/^#{prefix}#{variable}=([^\r\n]*)$/).flatten
      values.delete("%parsed_#{variable}%") if windows
      values.first if values.size == 1
    end

    def wrapper(http, version, path, evidence)
      url = base_url(version) + WRAPPERS.fetch(path)
      body = read(http, evidence, url, 'wrapper_bytes')
      wrapper_pins(body, version, path)
    end

    def wrapper_pins(body, version, path)
      content = body.dup.force_encoding(Encoding::UTF_8)
      raise Failure, 'published_wrapper_text_invalid' unless content.valid_encoding? && !content.include?("\0")
      content = content.gsub("\r\n", "\n")
      windows = path == 'kotlin.bat'
      unless literal(content, 'kotlin_cli_version', windows: windows) == version
        raise Failure, 'published_wrapper_version_mismatch'
      end
      checksum = literal(content, 'kotlin_cli_sha256', windows: windows)
      unless checksum&.match?(AssessmentReleaseIdentity::DIGEST)
        raise Failure, 'published_wrapper_checksum_missing_or_ambiguous'
      end
      { 'content' => content, 'sha256' => checksum }
    end

    def wrapper_pair(http, version, evidence = [])
      wrappers = WRAPPERS.keys.to_h { |path| [path, wrapper(http, version, path, evidence)] }
      raise Failure, 'published_wrapper_distributions_disagree' unless wrappers.values.map { |value| value['sha256'] }.uniq.size == 1
      wrappers
    end

    def collect(http, companion)
      return { 'state' => 'not_requested', 'reason' => 'no_corroborated_dev_companion' } unless companion
      result = { 'state' => 'incomplete', 'version' => companion['version'], 'revision' => companion['revision'],
        'companion_observation_sha256' => Maintenance.digest(companion), 'evidence' => [],
        'archive_bytes_verified' => false, 'source_to_archive_binding_established' => false }
      unless companion['state'] == 'build_info_revision_resolved' &&
          AssessmentToolchainBuildInfo::DEV_VERSION.match?(companion['version'].to_s) &&
          AssessmentReleaseIdentity::SHA.match?(companion['revision'].to_s)
        raise Failure, 'toolchain_distribution_companion_unproven'
      end

      observe(http, result)
    rescue Failure => error
      result.merge('reason' => error.message)
    end

    def observe(http, result)
      version = result.fetch('version')
      archive_url = base_url(version) + '-dist.tgz'
      result['archive_url'] = archive_url
      wrappers = wrapper_pair(http, version, result.fetch('evidence'))
      body = read(http, result.fetch('evidence'), archive_url + '.sha256', 'checksum_bytes')
      match = body.b.match(/\A([0-9a-f]{64})(?:\r?\n)?\z/)
      raise Failure, 'toolchain_distribution_checksum_invalid' unless match
      raise Failure, 'toolchain_distribution_checksum_disagrees' unless match[1] == wrappers.fetch('kotlin').fetch('sha256')

      result.merge('state' => 'declared_checksum_corroborated', 'declared_sha256' => match[1],
        'authority' => 'exact_registry_and_wrapper_checksum_declarations_only')
    end

    def read(http, evidence, url, limit)
      entry = { 'url' => url }
      evidence << entry
      body = http.get(url, json: false, max_bytes: LIMITS.fetch(limit), seconds: LIMITS['seconds_per_read'])
      unless body.is_a?(String) && body.bytesize <= LIMITS.fetch(limit)
        raise Failure, 'toolchain_distribution_response_invalid'
      end
      entry['sha256'] = Digest::SHA256.hexdigest(body)
      body
    end
  end
end
