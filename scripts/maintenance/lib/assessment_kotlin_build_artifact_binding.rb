# frozen_string_literal: true

require_relative 'assessment_kotlin_build_records'

module Maintenance
  module AssessmentKotlinBuildArtifactBinding
    ARTIFACT = 'kotlin-native-utils'
    LISTING = 'dev/' + ARTIFACT
    MEMBER_ROOT = 'maven.zip!/org/jetbrains/kotlin/' + ARTIFACT
    METADATA_QUERY = 'fields=name%2CfullName%2Csize'
    METADATA_BYTES = 16 * 1024
    ARTIFACT_BYTES = 1024 * 1024
    SECONDS_PER_READ = 10
    READS_PER_BINDING = 4
    module_function

    def filename(version)
      "#{ARTIFACT}-#{version}.jar"
    end

    def member(version)
      "#{MEMBER_ROOT}/#{version}/#{filename(version)}"
    end

    def ci_url(build_id, version, kind)
      suffix = kind == 'metadata' ? '?' + METADATA_QUERY : ''
      "https://#{AssessmentKotlinBuildRecords::HOST}#{AssessmentKotlinBuildRecords::PATH}/id:#{build_id}/artifacts/#{kind}/#{member(version)}#{suffix}"
    end

    def valid_ci_request?(uri, max_bytes)
      return false unless uri.host == AssessmentKotlinBuildRecords::HOST
      prefix = AssessmentKotlinBuildRecords::PATH
      path = uri.path.delete_prefix(prefix)
      pattern = %r{\A/id:(?<id>[1-9][0-9]{0,19})/artifacts/(?<kind>metadata|content)/#{Regexp.escape(MEMBER_ROOT)}/(?<version>[^/]+)/#{ARTIFACT}-\k<version>\.jar\z}
      match = pattern.match(path)
      return false unless uri.path.start_with?(prefix + '/') && match && AssessmentKotlinBuildRecords.eligible?(match[:version])
      if match[:kind] == 'metadata'
        uri.query == METADATA_QUERY && max_bytes <= METADATA_BYTES
      else
        uri.query.nil? && max_bytes <= ARTIFACT_BYTES
      end
    end

    def observe(http, version, checkout, listing)
      result = { 'state' => 'incomplete', 'version' => version, 'coordinate' => 'org.jetbrains.kotlin:' + ARTIFACT,
        'checkout_sha256' => Maintenance.digest(checkout), 'listing_sha256' => listing['sha256'], 'evidence' => [] }
      build_id = checkout['build_id']
      unless checkout['state'] == 'checkout_revision_corroborated' && checkout['revision'] == checkout['resolved_git_target'] &&
          checkout['revision'].to_s.match?(AssessmentReleaseIdentity::SHA) &&
          build_id.is_a?(Integer) && build_id.positive? && build_id.to_s.size <= 20 &&
          AssessmentKotlinBuildRecords.eligible?(version) && listing['id'] == LISTING && listing['state'] == 'complete' &&
          listing['sha256'].to_s.match?(AssessmentReleaseIdentity::DIGEST)
        raise Failure, 'kotlin_ci_artifact_input_unproven'
      end
      result['build_id'] = build_id
      result['revision'] = checkout['revision']
      metadata = JSON.parse(read(http, result, ci_url(build_id, version, 'metadata'), METADATA_BYTES))
      unless metadata.is_a?(Hash) && metadata['fullName'] == member(version) && metadata['name'] == filename(version)
        raise Failure, 'kotlin_ci_artifact_member_mismatch'
      end
      size = metadata['size']
      unless size.is_a?(Integer) && size.between?(4, ARTIFACT_BYTES)
        raise Failure, 'kotlin_ci_artifact_size_unavailable_or_out_of_scope'
      end

      result['ci_artifact'] = identity(http, result, ci_url(build_id, version, 'content'), size)
      base = listing.fetch('url').delete_suffix('/maven-metadata.xml')
      result['registry_artifact'] = identity(http, result, "#{base}/#{version}/#{filename(version)}", size)
      unless result['ci_artifact'] == result['registry_artifact']
        raise Failure, 'kotlin_ci_artifact_digest_mismatch'
      end

      result.merge('state' => 'published_bytes_match_checkout', 'authority' => 'exact_dev_jar_bytes_and_verified_ci_checkout_only')
    rescue Failure => error
      result.merge('reason' => error.message)
    rescue JSON::ParserError
      result.merge('reason' => 'kotlin_ci_artifact_metadata_invalid')
    end

    def identity(http, result, url, size)
      body = read(http, result, url, size)
      unless body.bytesize == size && body.b.start_with?("PK\x03\x04".b)
        raise Failure, 'kotlin_ci_artifact_body_unproven'
      end
      result['evidence'].last.slice('sha256','bytes')
    end

    def read(http, result, url, limit)
      entry = { 'url' => url }
      result.fetch('evidence') << entry
      body = http.get(url, json: false, max_bytes: limit, seconds: SECONDS_PER_READ)
      unless body.is_a?(String) && body.bytesize <= limit
        raise Failure, 'kotlin_ci_artifact_response_invalid'
      end
      entry.merge!('sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize)
      body
    end
  end
end
