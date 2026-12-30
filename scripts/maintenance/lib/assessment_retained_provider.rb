# frozen_string_literal: true

require_relative 'assessment_packet'

module Maintenance
  # Look up fresh responses only for exact requests issued by the current
  # assessment. The current consumer still validates provider semantics.
  class AssessmentRetainedProvider
    ORIGIN = 'retained_provider_packet_sha256'
    OSV = %r{\Ahttps://api\.osv\.dev/v1/(?:querybatch|vulns/[A-Za-z0-9._-]{1,128})\z}
    SWIFT = %r{\Ahttps://api\.github\.com/repos/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/git/commits/[0-9a-f]{40}\z}
    SDK = %r{\Ahttps://dl\.google\.com/android/repository/(?:repository2-[0-9]{1,2}\.xml|platform-37\.0_r[0-9]{2}\.zip)\z}
    MAVEN = %r{\Ahttps://(?:(?:maven-central\.storage-download\.googleapis\.com|repo\.maven\.apache\.org)/maven2|dl\.google\.com/dl/android/maven2)/(?:[A-Za-z0-9_.+-]+/){3,}[A-Za-z0-9_.+-]+\.(?:jar|aar|klib|pom|module)(?:\.sha256)?\z}
    METRO_ATTESTATION = %r{\Ahttps://api\.github\.com/repos/ZacSweers/metro/attestations/sha256:[0-9a-f]{64}\z}
    class Missing < Failure; end

    def initialize(reference, policy_sha256:, reuse_metro_missing: false, verified_sources: [])
      @entries = {}
      @missing = {}
      seen = []
      while reference && seen.size < 4
        path = reference.fetch('file')
        report, _, seal = AssessmentPacket.read(File.expand_path('../../../..', path), path)
        unless !seen.include?(seal) && report.values_at('run_id', 'policy_sha256', 'operation_state') ==
               [reference['run_id'], policy_sha256, 'assessment_packet_recorded'] && seal == reference['packet_sha256']
          raise Failure, 'Retained provider source binding changed'
        end

        seen << seal
        directory = File.join(File.dirname(path), 'evidence')
        raise Failure, 'Retained provider directory changed' unless File.realpath(directory) == directory

        report.fetch('provider_evidence').each do |receipt|
          next unless eligible?(receipt)

          key = receipt.values_at('url', 'request_sha256', 'request_accept')
          entry = [receipt, directory, seal]
          @entries[key] ||= []
          @entries[key] << entry
        end
        if reuse_metro_missing
          report.fetch('provider_failures').each do |failure|
            next unless reusable_missing?(failure)

            key = failure.values_at('url_sha256', 'request_sha256', 'request_accept')
            @missing[key] = failure.merge(ORIGIN => seal)
          end
        end
        reference = report.dig('selection', 'kotlin_publications')
      end
      verified_sources.each do |source|
        source.fetch('receipts').each_value do |rows|
          rows.each do |receipt|
            next unless eligible?(receipt)

            key = receipt.values_at('url', 'request_sha256', 'request_accept')
            (@entries[key] ||= []) << [receipt, source.fetch('directory'), source.fetch('seal')]
          end
        end
      end
    end

    def lookup(key, now:, max_age:, max_bytes:)
      @entries.fetch(key, []).sort_by { |receipt, _, _| receipt.fetch('retrieved_at') }.reverse_each do |receipt, directory, seal|
        next unless (now - Time.iso8601(receipt.fetch('retrieved_at'))).between?(0, max_age) &&
                    receipt.fetch('bytes').between?(1, max_bytes)

        path = File.join(directory, receipt.fetch('sha256') + '.body')
        return [receipt.merge(ORIGIN => seal), path]
      end
      nil
    end

    def verify!(receipt)
      origin = receipt.fetch(ORIGIN)
      key = receipt.values_at('url', 'request_sha256', 'request_accept')
      unless @entries.fetch(key, []).any? { |original, _, seal| seal == origin && original == receipt.except(ORIGIN) }
        raise Failure, 'Retained provider response binding changed'
      end
    end

    def lookup_missing(key, now:, max_age:)
      failure = @missing[key]
      return unless failure && (now - Time.iso8601(failure.fetch('retrieved_at'))).between?(0, max_age)

      failure
    end

    def verify_missing!(failure)
      unless @missing[failure.values_at('url_sha256', 'request_sha256', 'request_accept')] == failure
        raise Failure, 'Retained provider absence binding changed'
      end
    end

    private

    def reusable_missing?(failure)
      return false unless failure['reason'] == 'provider_http_404' && failure['request_sha256'] == Maintenance.digest(nil) &&
        !failure[ORIGIN] && !failure['retry_after'] && (url = failure['url']).is_a?(String)

      return false unless METRO_ATTESTATION.match?(url)

      route = url + "?per_page=#{AssessmentMetroAttestations::MAX_ENTRIES + 1}"
      failure['request_accept'] == 'application/vnd.github+json' && failure['url_sha256'] == Digest::SHA256.hexdigest(route)
    end

    def eligible?(receipt)
      url = receipt['url']
      url.is_a?(String) && [OSV, SWIFT, SDK, MAVEN].any? { |route| route.match?(url) } &&
        receipt['transport'] == 'https' && receipt['transport_sha256'] == Maintenance.file_sha('/usr/bin/curl') &&
        !receipt['redirect'] && !receipt[ORIGIN] && !receipt['retained_from_packet_sha256'] &&
        AssessmentPacket::SHA.match?(receipt['sha256'].to_s) && receipt['bytes'].is_a?(Integer)
    end
  end
end
