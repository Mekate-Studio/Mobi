# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'release_assessment'
require_relative 'assessment_publication_queue'

module Maintenance
  module AssessmentKotlinArtifactReplay
    CHANNELS = AssessmentKotlinBuildChannels
    BINDING = AssessmentKotlinBuildArtifactBinding
    ARTIFACTS = { 'artifact_binding' => BINDING::ARTIFACT,
      'swift_export_artifact_binding' => BINDING::SWIFT_EXPORT, BINDING::COMPILER_PROOF => BINDING::COMPILER }.freeze
    MATCHED = BINDING::MATCHED

    # The live recognizers receive only exact, bounded packet receipts here.
    # This reader has no transport or fallback when a capture is missing.
    class Receipts
      def initialize(directory, entries, capture_window)
        unless entries.is_a?(Array) && entries.size <= AssessmentPublicationQueue::ASSESSMENT_REQUESTS &&
            entries.all? { |entry| entry.is_a?(Hash) }
          raise Failure, 'Invalid retained Kotlin provider receipts'
        end
        @directory, @capture_window = directory, capture_window
        request_digest = Maintenance.digest(nil)
        @by_url = entries.select { |entry| entry['request_sha256'] == request_digest }.group_by { |entry| entry['url'] }
      end

      def get(url, json: false, max_bytes:, **)
        body = read(url, max_bytes, 'https')
        json ? JSON.parse(body) : body
      end

      def tags
        read("https://github.com/#{CHANNELS::REPOSITORY}.git", AssessmentHTTP::MAX_BYTES, 'git_ls_remote_tags')
      end

      def read(url, limit, transport)
        rows = @by_url.fetch(url, [])
        raise Failure, 'Retained Kotlin provider receipt is missing or ambiguous' unless rows.size == 1
        receipt = rows.first
        sha, size = receipt.values_at('sha256', 'bytes')
        unless receipt['transport'] == transport && sha.is_a?(String) && sha.match?(AssessmentPacket::SHA) &&
            size.is_a?(Integer) && size.between?(1, limit) && @capture_window.cover?(Time.iso8601(receipt.fetch('retrieved_at')))
          raise Failure, 'Invalid retained Kotlin provider receipt'
        end
        if receipt.key?('redirect')
          path = CHANNELS.redirect_path(url)
          expected = { 'status' => 307, 'host' => AssessmentJetBrainsDelivery::HOST, 'path' => path, 'physical_requests' => 2 }
          raise Failure, 'Invalid retained Kotlin delivery scope' unless path && receipt['redirect'] == expected
        end

        body_path = File.join(@directory, sha + '.body')
        unless File.file?(body_path) && !File.symlink?(body_path) && File.realpath(@directory) == @directory
          raise Failure, 'Retained Kotlin provider body is missing or unsafe'
        end
        body = File.binread(body_path, limit + 1)
        unless body.bytesize == size && Digest::SHA256.hexdigest(body) == sha
          raise Failure, 'Retained Kotlin provider bytes differ from the receipt'
        end
        body
      end
    end

    module_function

    def verify(root, path, now: Time.now.utc)
      report, path, digest = AssessmentPacket.read(File.realpath(root), path)
      run = report.fetch('run_id')
      source = report.fetch('source_sha256')
      git = report.fetch('git')
      captured_at = Time.iso8601(report.fetch('created_at'))
      unless run == File.basename(File.dirname(path)) && source.match?(AssessmentPacket::SHA) &&
          git.fetch('head').match?(AssessmentReleaseIdentity::SHA) && git.fetch('index_sha256').match?(AssessmentPacket::SHA) &&
          report['operation_state'] == 'assessment_packet_recorded' && captured_at <= now
        raise Failure, 'Invalid retained Kotlin assessment identity'
      end
      catalog = report.dig('catalogs', 'kotlin')
      inventory = catalog && catalog['tag_inventory']
      channel = inventory && inventory.dig('blocked_build_group', 'build_channel_coverage')
      attempts = channel && channel.fetch('descriptor_attempts') || []
      unless attempts.is_a?(Array) && attempts.size <= CHANNELS::MAX_DESCRIPTORS &&
          attempts.all? { |attempt| attempt.is_a?(Hash) } &&
          attempts.map { |attempt| attempt['version_lead'] }.uniq.size == attempts.size &&
          attempts.count { |attempt| attempt.key?('swift_export_artifact_binding') } <= CHANNELS::LIMITS.fetch('swift_export_artifact_attempts') &&
          attempts.count { |attempt| attempt.key?(BINDING::COMPILER_PROOF) } <= CHANNELS::LIMITS.fetch('compiler_artifact_attempts')
        raise Failure, 'Invalid retained Kotlin artifact attempt bounds'
      end

      compiler = attempts.find { |attempt| attempt.dig(BINDING::COMPILER_PROOF, 'state') == MATCHED }
      if compiler && (!compiler.equal?(attempts.first) || compiler['version_lead'] != channel.dig('descriptor_selection', 'priority_version') ||
          !CHANNELS.companion_bytes_matched?(compiler))
        raise Failure, 'Retained Kotlin compiler proof scope changed'
      end

      claims = attempts.sum { |attempt| ARTIFACTS.keys.count { |key| attempt.key?(key) } }
      matched = attempts.select { |attempt| ARTIFACTS.keys.any? { |key| attempt.dig(key, 'state') == MATCHED } }
      rows = matched.empty? ? [] : replay(report, path, catalog, channel, matched, captured_at..now)
      { 'schema' => 1, 'state' => rows.empty? ? 'incomplete' : 'historical_artifacts_verified',
        'authority' => 'captured_kotlin_dev_artifact_bytes_only', 'packet_sha256' => digest, 'run_id' => run,
        'source_sha256' => source, 'git' => git.slice('head', 'index_sha256'), 'assessment_started_at' => report['created_at'],
        'assessment_state' => report['state'], 'verified' => rows, 'unverified_artifact_checks' => claims - rows.size,
        'provider_requests' => 0, 'freshness_renewed' => false, 'adoption_authorized' => false,
        'retirement_authorized' => false, 'pr_creation_authorized' => false }
    rescue KeyError, TypeError, NoMethodError, ArgumentError, JSON::ParserError, REXML::ParseException, Errno::ENOENT
      raise Failure, 'Malformed or missing retained Kotlin assessment evidence'
    end

    def replay(report, path, catalog, channel, attempts, capture_window)
      reader = Receipts.new(File.join(File.dirname(path), 'evidence'), report.fetch('provider_evidence'), capture_window)
      inventory = catalog.fetch('tag_inventory')
      raw = reader.tags
      unless catalog['repository'] == CHANNELS::REPOSITORY && channel['repository'] == CHANNELS::REPOSITORY &&
          inventory['sha256'] == channel['inventory_sha256'] && Digest::SHA256.hexdigest(raw) == inventory['sha256']
        raise Failure, 'Retained Kotlin tag inventory changed'
      end
      tags = AssessmentCatalog.tag_records(raw).to_h { |row| [row.fetch('name'), row] }

      attempts.flat_map do |attempt|
        version, tag = attempt.values_at('version_lead', 'tag')
        unless AssessmentKotlinBuildRecords.eligible?(version) && tag == 'build-' + version && tags.key?(tag)
          raise Failure, 'Retained Kotlin artifact tag is unproven'
        end
        target = tags.fetch(tag).fetch('peeled_sha') { tags.fetch(tag).fetch('object_sha') }
        raise Failure, 'Retained Kotlin artifact tag target changed' unless target == attempt['advertised_target']

        checkout = CHANNELS.observe_checkout(reader, { 'evidence' => [] }, tag, version, target)
        unless checkout['state'] == 'checkout_revision_corroborated' && checkout == attempt['build_record']
          raise Failure, 'Retained Kotlin checkout proof did not reproduce'
        end

        ARTIFACTS.filter_map do |key, artifact|
          proof = attempt[key]
          next unless proof && proof['state'] == MATCHED
          source, versions = CHANNELS.listing(reader, 'dev', artifact)
          recorded = channel.fetch('sources').select { |entry| entry['id'] == source['id'] }
          unless recorded == [source] && source['state'] == 'complete' && versions.key?(version)
            raise Failure, 'Retained Kotlin dev listing proof did not reproduce'
          end

          reproduced = BINDING.observe(reader, version, checkout, source, artifact: artifact)
          raise Failure, 'Retained Kotlin artifact proof did not reproduce' unless reproduced == proof
          proof.slice('version', 'coordinate', 'build_id', 'revision', 'ci_artifact')
        end
      end
    end
  end
end
