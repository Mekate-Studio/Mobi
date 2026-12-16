# frozen_string_literal: true

require_relative 'assessment_kotlin_build_records'

module Maintenance
  module AssessmentKotlinBuildArtifactBinding
    REGISTRY = 'https://packages.jetbrains.team/maven/p/kt'
    ARTIFACT = 'kotlin-native-utils'
    LISTING = 'dev/' + ARTIFACT
    SWIFT_EXPORT = 'swift-export-embeddable'
    SWIFT_EXPORT_LISTING = 'dev/' + SWIFT_EXPORT
    COMPILER = 'kotlin-compiler-embeddable'
    COMPILER_LISTING = 'dev/' + COMPILER
    COMPILER_PROOF = 'compiler_artifact_binding'
    MATCHED = 'published_bytes_match_checkout'
    MAVEN_PATH = '/org/jetbrains/kotlin/'
    ARCHIVE = 'maven.zip'
    MEMBER_ROOT = ARCHIVE + '!' + MAVEN_PATH
    METADATA_QUERY = 'fields=name%2CfullName%2Csize'
    EMPTY_METADATA = { 'name' => '', 'fullName' => '' }.freeze
    METADATA_BYTES = 16 * 1024
    ARTIFACT_BYTES = 1024 * 1024
    SWIFT_EXPORT_BYTES = 12 * 1024 * 1024
    COMPILER_BYTES = 56 * 1024 * 1024
    CONTENT_BYTES = { ARTIFACT => ARTIFACT_BYTES, SWIFT_EXPORT => SWIFT_EXPORT_BYTES, COMPILER => COMPILER_BYTES }.freeze
    SECONDS_PER_READ = 10
    COMPILER_CONTENT_SECONDS = 20
    READS_PER_BINDING = 4
    module_function

    def filename(version, artifact: ARTIFACT)
      "#{artifact}-#{version}.jar"
    end

    def member(version, artifact: ARTIFACT)
      "#{MEMBER_ROOT}#{artifact}/#{version}/#{filename(version, artifact: artifact)}"
    end

    def ci_artifacts_url(build_id)
      "https://#{AssessmentKotlinBuildRecords::HOST}#{AssessmentKotlinBuildRecords::PATH}/id:#{build_id}/artifacts"
    end

    def ci_url(build_id, version, kind, artifact: ARTIFACT)
      suffix = kind == 'metadata' ? '?' + METADATA_QUERY : ''
      path = member(version, artifact: artifact)
      "#{ci_artifacts_url(build_id)}/#{kind}/#{path}#{suffix}"
    end

    def archive_metadata_url(build_id)
      "#{ci_artifacts_url(build_id)}/metadata/#{ARCHIVE}?#{METADATA_QUERY}"
    end

    def ci_request_bytes(uri)
      prefix = AssessmentKotlinBuildRecords::PATH
      return unless uri.host == AssessmentKotlinBuildRecords::HOST && uri.path.start_with?(prefix + '/')
      path = uri.path.delete_prefix(prefix)
      if uri.query == METADATA_QUERY && path.match?(%r{\A/id:[1-9][0-9]{0,19}/artifacts/metadata/#{Regexp.escape(ARCHIVE)}\z})
        return METADATA_BYTES
      end

      pattern = %r{\A/id:[1-9][0-9]{0,19}/artifacts/(?<kind>metadata|content)/#{Regexp.escape(MEMBER_ROOT)}(?<artifact>[a-z-]+)/(?<version>[^/]+)/\k<artifact>-\k<version>\.jar\z}
      match = pattern.match(path)
      return unless match && AssessmentKotlinBuildRecords.eligible?(match[:version])
      content_bytes = CONTENT_BYTES[match[:artifact]]
      return unless content_bytes

      return METADATA_BYTES if match[:kind] == 'metadata' && uri.query == METADATA_QUERY
      content_bytes if match[:kind] == 'content' && uri.query.nil?
    end

    def valid_ci_request?(uri, max_bytes)
      limit = ci_request_bytes(uri)
      limit && max_bytes <= limit
    end

    def observe(http, version, checkout, listing, artifact: ARTIFACT)
      coordinate = 'org.jetbrains.kotlin:' + artifact
      base = REGISTRY + '/dev' + MAVEN_PATH + artifact
      result = { 'state' => 'incomplete', 'version' => version, 'coordinate' => coordinate,
        'checkout_sha256' => Maintenance.digest(checkout), 'listing_sha256' => listing['sha256'], 'evidence' => [] }
      build_id = checkout['build_id']
      unless checkout['state'] == 'checkout_revision_corroborated' && checkout['revision'] == checkout['resolved_git_target'] &&
          checkout['revision'].to_s.match?(AssessmentReleaseIdentity::SHA) &&
          build_id.is_a?(Integer) && build_id.positive? && build_id.to_s.size <= 20 &&
          AssessmentKotlinBuildRecords.eligible?(version) && CONTENT_BYTES.key?(artifact) &&
          listing['id'] == 'dev/' + artifact && listing['coordinate'] == coordinate &&
          listing['url'] == base + '/maven-metadata.xml' && listing['state'] == 'complete' &&
          listing['sha256'].to_s.match?(AssessmentReleaseIdentity::DIGEST)
        raise Failure, 'kotlin_ci_artifact_input_unproven'
      end
      result['build_id'] = build_id
      result['revision'] = checkout['revision']
      metadata_url = ci_url(build_id, version, 'metadata', artifact: artifact)
      metadata = JSON.parse(read(http, result, metadata_url, METADATA_BYTES))
      if metadata == EMPTY_METADATA
        # The guest API can return an empty object shape with HTTP 200. Only
        # this observed response warrants checking the enclosing archive.
        result['archive_metadata'] = observe_archive_metadata(http, result, build_id)
        raise Failure, 'kotlin_ci_artifact_metadata_unavailable'
      end
      jar = filename(version, artifact: artifact)
      unless metadata.is_a?(Hash) && metadata['fullName'] == member(version, artifact: artifact) && metadata['name'] == jar
        raise Failure, 'kotlin_ci_artifact_member_mismatch'
      end
      size = metadata['size']
      unless size.is_a?(Integer) && size.between?(4, CONTENT_BYTES.fetch(artifact))
        raise Failure, 'kotlin_ci_artifact_size_unavailable_or_out_of_scope'
      end

      yield size if block_given?
      seconds = artifact == COMPILER ? COMPILER_CONTENT_SECONDS : SECONDS_PER_READ
      result['ci_artifact'] = identity(http, result, ci_url(build_id, version, 'content', artifact: artifact), size, seconds: seconds)
      result['registry_artifact'] = identity(http, result, "#{base}/#{version}/#{jar}", size, seconds: seconds)
      unless result['ci_artifact'] == result['registry_artifact']
        raise Failure, 'kotlin_ci_artifact_digest_mismatch'
      end

      result.merge('state' => MATCHED, 'authority' => 'exact_dev_jar_bytes_and_verified_ci_checkout_only')
    rescue Failure => error
      result.merge('reason' => error.message)
    rescue JSON::ParserError
      result.merge('reason' => 'kotlin_ci_artifact_metadata_invalid')
    end

    def observe_archive_metadata(http, result, build_id)
      metadata = JSON.parse(read(http, result, archive_metadata_url(build_id), METADATA_BYTES))
      return { 'state' => 'unavailable' } if metadata == EMPTY_METADATA
      unless metadata.is_a?(Hash) && metadata['name'] == ARCHIVE && metadata['fullName'] == ARCHIVE &&
          metadata['size'].is_a?(Integer) && metadata['size'].between?(1, (1 << 63) - 1)
        raise Failure, 'kotlin_ci_archive_metadata_unproven'
      end

      { 'state' => 'observed', 'declared_bytes' => metadata['size'] }
    rescue Failure => error
      { 'state' => 'incomplete', 'reason' => error.message }
    rescue JSON::ParserError
      { 'state' => 'incomplete', 'reason' => 'kotlin_ci_archive_metadata_invalid' }
    end

    def identity(http, result, url, size, seconds:)
      body = read(http, result, url, size, seconds: seconds)
      unless body.bytesize == size && body.byteslice(0, 4) == "PK\x03\x04".b
        raise Failure, 'kotlin_ci_artifact_body_unproven'
      end
      result['evidence'].last.slice('sha256','bytes')
    end

    def read(http, result, url, limit, seconds: SECONDS_PER_READ)
      entry = { 'url' => url }
      result.fetch('evidence') << entry
      body = http.get(url, json: false, max_bytes: limit, seconds: seconds)
      unless body.is_a?(String) && body.bytesize <= limit
        raise Failure, 'kotlin_ci_artifact_response_invalid'
      end
      entry.merge!('sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize)
      body
    end
  end
end
