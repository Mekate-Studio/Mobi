# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'assessment_publication_queue'
require_relative 'release_assessment'

module Maintenance
  module AssessmentToolchainBinding
    PUBLICATIONS = AssessmentToolchainPublications
    PINS = 'maintenance-kotlin-toolchains.json'
    INSPECTOR = File.expand_path('../assessment_toolchain_archive.py', __dir__)
    ARCHIVE_BYTES = 512 * 1024 * 1024
    module_function

    def replay(root, report_path, pinned_release_path, archive_path, now: Time.now.utc)
      report_path = File.expand_path(report_path)
      retained, file, seal = AssessmentPacket.read(File.expand_path('../../../..', report_path), report_path)
      start = Time.iso8601(retained.fetch('created_at'))
      seconds, limit, byte_limit = retained.fetch('bounds').values_at('seconds', 'official_evidence_api_requests', 'official_response_bytes')
      spent = retained.fetch('provider_requests')
      unless retained['operation_state'] == 'assessment_packet_recorded' &&
             retained['run_id'] == File.basename(File.dirname(file)) && start <= now &&
             seconds.is_a?(Integer) && seconds.between?(1, 2700) &&
             limit == AssessmentPublicationQueue::ASSESSMENT_REQUESTS && byte_limit == AssessmentPublicationQueue::ASSESSMENT_BYTES &&
             spent.is_a?(Integer) && spent.between?(retained.fetch('provider_evidence').size, limit)
        raise Failure, 'Invalid retained Toolchain assessment budget or run identity'
      end

      source = Source.new(root)
      git = source.git_identity
      policy_path = File.join(source.root, 'maintenance-policy.json')
      max_age = JSON.parse(File.read(policy_path)).fetch('release_evidence_max_age_hours') * 3600
      version, pin = baseline_pin(source)
      packet = { 'schema' => 1, 'kind' => 'toolchain_publication_replay', 'state' => 'incomplete', 'version' => version,
        'run_id' => retained.fetch('run_id'), 'retained_packet_sha256' => seal, 'source_sha256' => Maintenance.digest(source.files),
        'git' => git, 'policy_sha256' => source.files.fetch('maintenance-policy.json').fetch('sha256'), 'pin_sha256' => source.files.fetch(PINS).fetch('sha256'),
        'request_limit' => limit, 'provider_byte_limit' => byte_limit, 'provider_seconds_limit' => seconds,
        'provider_requests_spent_in_original_run' => spent, 'provider_requests_this_replay' => 0,
        'provider_bytes_this_replay' => 0, 'local_archive_byte_limit' => ARCHIVE_BYTES, 'freshness_renewed' => false,
        'assessment_prerequisite_complete' => false, 'adoption_authorized' => false, 'pr_creation_authorized' => false,
        'retirement_authorized' => false, 'evidence' => [] }
      begin
        pinned_body = read_pinned_release(pinned_release_path, pin)
        tag = 'v' + version
        read = lambda do |url, transport|
          read_receipt(retained, File.dirname(file), url, transport, start, start + seconds, now, max_age, packet.fetch('evidence'))
        end
        publication = bind_publication(pinned_body, pin, tag, version, start, read)
        packet['publication'] = publication
        raw_tags = read.call("https://github.com/#{PUBLICATIONS::REPOSITORY}.git", 'git_ls_remote_tags')
        groups = AssessmentReleaseIdentity.tag_groups(AssessmentCatalog.tag_records(raw_tags))
        identity = AssessmentReleaseIdentity.bind(PUBLICATIONS::REPOSITORY, version, tag, publication,
          groups, Digest::SHA256.hexdigest(raw_tags))
        AssessmentReleaseIdentity.validate!(identity, PUBLICATIONS::REPOSITORY, tag)
        commit = JSON.parse(read.call(PUBLICATIONS::API + '/commits/' + CGI.escape(tag), 'https'))
        revision = identity.fetch('expected_object_sha')
        unless commit.is_a?(Hash) && commit.values_at('sha', 'html_url') == [revision, PUBLICATIONS::SOURCE + '/commit/' + revision]
          raise Failure, 'toolchain_tag_commit_mismatch'
        end

        packet['upstream_source'] = identity.merge('commit' => revision)
        packet['archive'] = bind_archive(archive_path, pin.fetch('distribution_sha256'), version, revision)
        packet['archive']['url'] = AssessmentToolchainDistribution.base_url(version) + '-dist.tgz'
        end_at = packet.fetch('evidence').map { |ref| Time.iso8601(ref.fetch('retrieved_at')) }.max
        packet['observed_at'] = end_at.iso8601
        packet['current_provider_freshness'] = packet.fetch('evidence').all? { |ref| now - Time.iso8601(ref.fetch('retrieved_at')) <= max_age } ? 'fresh' : 'stale'
        packet['state'] = 'historical_toolchain_publication_bound'
      rescue Failure => error
        packet['reason'] = error.message
      rescue KeyError, TypeError, ArgumentError, JSON::ParserError
        packet['reason'] = 'toolchain_publication_evidence_invalid'
      end
      source.verify!
      raise Failure, 'Toolchain replay checkout Git identity changed' unless source.git_identity == git

      packet.merge('packet_sha256' => Maintenance.digest(packet))
    end

    def baseline_pin(source)
      pins = JSON.parse(File.read(File.join(source.root, PINS)))
      version = pins.fetch('baseline')
      pin = pins.fetch('versions').fetch(version)
      unless AssessmentReleaseNames.strict?(version) && !version.include?('-') && pins['automatic_adoption'] == false &&
             pin['release_api'] == PUBLICATIONS::API + '/releases/tags/v' + version &&
             pin['release_url'] == PUBLICATIONS::SOURCE + '/releases/tag/v' + version &&
             %w[release_response_sha256 distribution_sha256].all? { |key| pin[key].to_s.match?(AssessmentPacket::SHA) }
        raise Failure, 'Toolchain replay requires the exact adopted stable pin'
      end
      AssessmentToolchainDistribution::WRAPPERS.each_key do |path|
        body = File.binread(File.join(source.root, path), AssessmentToolchainDistribution::LIMITS.fetch('wrapper_bytes') + 1)
        unless body.bytesize <= AssessmentToolchainDistribution::LIMITS.fetch('wrapper_bytes') &&
               AssessmentToolchainDistribution.wrapper_pins(body, version, path)['sha256'] == pin['distribution_sha256']
          raise Failure, 'Toolchain adopted wrappers do not agree with the archive pin'
        end
      end
      [version, pin]
    end

    def read_pinned_release(path, pin)
      path = File.expand_path(path)
      raise Failure, 'toolchain_pinned_release_missing' unless File.file?(path) && File.realpath(path) == path && File.size(path) <= PUBLICATIONS::LIMITS.fetch('github_bytes')

      raw = File.binread(path, PUBLICATIONS::LIMITS.fetch('github_bytes') + 1)
      record = JSON.parse(raw)
      if record.is_a?(Hash) && record.keys.sort == %w[body url] && record['url'] == pin['release_api'] && record['body'].is_a?(String)
        raw = record.fetch('body')
        record = JSON.parse(raw)
      end
      raise Failure, 'toolchain_pinned_release_digest_mismatch' unless Digest::SHA256.hexdigest(raw) == pin['release_response_sha256']

      record
    end

    def read_receipt(retained, directory, url, transport, start, deadline, now, max_age, evidence)
      receipts = retained.fetch('provider_evidence').select { |row| row['url'] == url && row['request_sha256'] == Maintenance.digest(nil) }
      raise Failure, 'toolchain_retained_receipt_missing_or_ambiguous' unless receipts.one?

      receipt = receipts.first
      sha = receipt.fetch('sha256')
      timestamp = Time.iso8601(receipt.fetch('retrieved_at'))
      unless receipt['transport'] == transport && receipt['transport_sha256'].to_s.match?(AssessmentPacket::SHA) &&
             sha.to_s.match?(AssessmentPacket::SHA) && receipt['bytes'].is_a?(Integer) && receipt['bytes'].between?(1, AssessmentHTTP::MAX_BYTES)
        raise Failure, 'toolchain_retained_receipt_invalid'
      end
      raise Failure, 'toolchain_retained_receipt_stale' if timestamp < start || [deadline, now].min - timestamp > max_age
      raise Failure, 'toolchain_retained_receipt_outside_run' if timestamp > deadline || timestamp > now

      path = File.join(directory, 'evidence', sha + '.body')
      unless File.file?(path) && File.realpath(path) == path && File.size(path) == receipt['bytes']
        raise Failure, 'toolchain_retained_body_missing_or_changed'
      end
      raw = File.binread(path, receipt['bytes'] + 1)
      unless raw.bytesize == receipt['bytes'] && Digest::SHA256.hexdigest(raw) == sha
        raise Failure, 'toolchain_retained_body_missing_or_changed'
      end

      evidence << receipt.slice('url', 'retrieved_at', 'sha256', 'bytes', 'transport')
      raw
    end

    def bind_publication(pinned_body, pin, tag, version, start, read)
      pinned = AssessmentReleaseIdentity.publication(pinned_body, PUBLICATIONS::REPOSITORY, now: start)
      unless pinned.values_at('tag', 'published_at', 'url') == [tag, pin['published_at'], pin['release_url']] && pinned_body['prerelease'] == false
        raise Failure, 'toolchain_pinned_publication_mismatch'
      end

      rows = []
      complete = (1..4).any? do |index|
        page = JSON.parse(read.call(PUBLICATIONS::API + "/releases?per_page=100&page=#{index}", 'https'))
        unless page.is_a?(Array) && page.size <= 100 && page.all? { |row| row.is_a?(Hash) }
          raise Failure, 'toolchain_retained_release_catalog_invalid'
        end
        rows.concat(page)
        page.size < 100
      end
      raise Failure, 'toolchain_retained_release_catalog_incomplete' unless complete

      records = rows.select { |row| row['draft'] == false && row['tag_name'] == tag }
      raise Failure, 'toolchain_retained_publication_missing_or_ambiguous' unless records.one?

      record = records.first
      publication = AssessmentReleaseIdentity.publication(record, PUBLICATIONS::REPOSITORY, now: start)
      notes = record['body']
      if PUBLICATIONS.conflict?(PUBLICATIONS.snapshot(rows), publication, version) ||
         publication.values_at('tag', 'published_at', 'url', 'release_id') != pinned.values_at('tag', 'published_at', 'url', 'release_id') ||
         record['prerelease'] != false || !notes.is_a?(String) || notes.strip.empty? || notes != pinned_body['body']
        raise Failure, 'toolchain_retained_publication_mismatch'
      end
      publication.merge('pinned_release_response_sha256' => pin.fetch('release_response_sha256'), 'notes_sha256' => Digest::SHA256.hexdigest(notes))
    end

    def bind_archive(path, checksum, version, revision)
      env = { 'PATH' => '/usr/bin:/bin', 'PYTHONDONTWRITEBYTECODE' => '1' }
      out, _, status = Open3.capture3(env, '/usr/bin/python3', INSPECTOR, File.expand_path(path), checksum, unsetenv_others: true)
      raise Failure, 'toolchain_archive_inspection_unavailable_or_timed_out' unless status.success? && out.bytesize <= 4096

      result = JSON.parse(out)
      raise Failure, result.fetch('reason') unless result['state'] == 'inspected'
      unless result.values_at('sha256', 'version', 'revision') == [checksum, version, revision]
        raise Failure, 'toolchain_archive_build_info_version_or_revision_mismatch'
      end

      result.merge('state' => 'archive_bytes_and_embedded_source_bound', 'inspector_sha256' => Maintenance.file_sha(INSPECTOR),
        'build_info_reader_sha256' => Maintenance.file_sha(AssessmentToolchainBuildInfo::HELPER))
    rescue SystemCallError, JSON::ParserError, KeyError
      raise Failure, 'toolchain_archive_inspection_unavailable_or_timed_out'
    end

    def prove_development_archive(http, build, local_file: nil)
      result = { 'state' => 'incomplete', 'version' => build.fetch('version'), 'gaps' => [],
        'input' => local_file ? 'authorized_local_file' : 'publisher_archive' }
      checksum = build['archive_checksum']
      unless build['state'] == 'source_and_checksum_observed' && checksum&.fetch('state') == 'declared_checksum_corroborated'
        raise Failure, 'toolchain_archive_checksum_or_source_unproven'
      end

      url = result['url'] = checksum.fetch('archive_url')
      digest = checksum.fetch('declared_sha256')
      path = local_file
      unless path
        metadata = http.toolchain_archive_metadata(url)
        bytes = metadata.is_a?(Hash) && metadata.keys == ['content_length'] && metadata['content_length']
        raise Failure, 'toolchain_archive_content_length_unavailable' unless bytes.is_a?(Integer) && bytes.positive?

        result['publisher_bytes'] = bytes
        if bytes > AssessmentPublicationQueue::ASSESSMENT_BYTES
          raise Failure, 'toolchain_archive_exceeds_assessment_byte_limit'
        end

        body = http.toolchain_archive_body(url, bytes)
        raise Failure, 'toolchain_archive_size_changed' unless body.bytesize == bytes
        raise Failure, 'toolchain_archive_digest_mismatch' unless Digest::SHA256.hexdigest(body) == digest

        path = File.join(http.output, digest + '.body')
      end

      evidence = bind_archive(path, digest, result.fetch('version'), checksum.fetch('revision'))
      result.merge('state' => evidence.fetch('state'), 'archive' => evidence)
    rescue Failure => error
      result.merge('gaps' => [error.message])
    end
  end
end
