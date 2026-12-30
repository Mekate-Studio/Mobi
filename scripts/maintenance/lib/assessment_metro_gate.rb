# frozen_string_literal: true

require_relative 'assessment_metro_attestations'

module Maintenance
  # The same publisher-attestation policy is applied to selected Metro updates
  # and to the historical rehearsal. The absence of proof is always visible.
  module AssessmentMetroGate
    POLICY = 'metro_publisher_attestation_required'
    BLOCKER = 'metro_publisher_attestation_required_unverified'
    ATTESTATION = AssessmentMetroAttestations
    HISTORY = AssessmentMetroHistory

    class ProviderInterrupted < Failure; end

    module_function

    def targets(archives)
      AssessmentMetroArchives::FILES.keys.flat_map do |artifact|
        archives.map do |version, release|
          release.fetch('archives').fetch(artifact).slice('coordinate', 'sha256', 'bytes').merge(
            'artifact' => artifact, 'version' => version, 'source_commit' => release.fetch('release_commit'),
            'source_ref' => 'refs/tags/' + release.fetch('tag'))
        end
      end
    end

    def required?(policy)
      value = policy.fetch(POLICY, false)
      raise Failure, "Invalid boolean policy #{POLICY}" unless [true, false].include?(value)

      value
    end

    def verifier(directory, trusted_bytes: nil, create: false)
      path = File.join(directory, ATTESTATION::ROOT_FILE)
      if trusted_bytes
        sha = Digest::SHA256.hexdigest(trusted_bytes)
        if create && !File.exist?(path) && !File.symlink?(path)
          File.open(path, 'wx', 0o600) { |file| file.write(trusted_bytes) }
        end
        AssessmentPacket.reference!(path, sha)
      end
      ATTESTATION.verifier_binding(directory, nil)
    end

    def assess(http, releases, directory, verifier, policy:, archives: nil)
      archives ||= AssessmentMetroArchives.collect(http, 'releases' => releases)
      observations = ATTESTATION.evaluate(http, targets(archives), lambda do |entry, bundles, repository_id|
        ATTESTATION.verify_bundle(directory, verifier, entry, bundles, repository_id)
      end)
      paused = observations.find { |row| row['state'] == 'provider_retry_required' }
      raise ProviderInterrupted, paused.fetch('reason') if paused

      # Required provenance is an update admission rule. Keep the two
      # release endpoints visible while assessing the proposed version.
      candidate = releases.keys.last
      missing = observations.select { |entry| entry['version'] == candidate && entry['state'] != 'verified' }
      required = required?(policy)
      gaps = required && missing.any? ? [BLOCKER] : []
      { 'state' => gaps.empty? ? 'complete' : 'incomplete', 'gaps' => gaps, 'archives' => archives,
        'attestations' => observations, 'candidate' => candidate, 'required' => required,
        'attestation_state' => missing.empty? ? 'verified' : 'open',
        'policy_outcomes' => { 'optional' => 'eligible_for_next_stage',
          'required' => missing.empty? ? 'eligible_for_next_stage' : 'blocked' } }
    rescue Failure => error
      raise if error.is_a?(ProviderInterrupted)
      raise ProviderInterrupted, error.message if error.message.match?(ATTESTATION::RETRYABLE)

      { 'state' => 'incomplete', 'gaps' => [error.message] }
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError
      { 'state' => 'incomplete', 'gaps' => ['metro_archive_evidence_invalid'] }
    end

    def endpoints(catalog, version, release, interval)
      baseline = catalog.fetch('baseline')
      { baseline => { 'tag' => catalog.fetch('baseline_tag'), 'commit' => interval.fetch('baseline_commit'),
        'publication' => catalog.fetch('baseline_publication') },
        version => { 'tag' => release.fetch('tag'), 'commit' => interval.fetch('candidate_commit'),
          'publication' => release.fetch('publication') } }
    end

    def decision(result)
      blocked = result.fetch('gaps')
      return if blocked.empty?

      { 'recommendation' => 'incomplete', 'reason' => blocked.include?(BLOCKER) ? BLOCKER : 'metro_archive_evidence_incomplete',
        'gaps' => blocked, 'adoption_authorized' => false }
    end

    def budget(report, directory)
      ledger = AssessmentToolchainSourceImpact.ledger(ATTESTATION.ledger_path(directory))
      binding = ledger.fetch('binding')
      requests, bytes = report.values_at('provider_requests', 'provider_charged_bytes')
      charged = ledger.fetch('receipts').reject do |receipt|
        receipt['retained_provider_packet_sha256'] || receipt['retained_from_packet_sha256']
      end
      unless binding.values_at('run_id', 'git', 'source_sha256', 'policy_sha256', 'fixture_sha256', 'metro_verifier') ==
             [*report.values_at('run_id', 'git', 'source_sha256', 'policy_sha256'), report.dig('rotation_fixture', 'sha256'), report['metro_verifier']] &&
             binding['metro_pair_from'] == report.dig('selection', 'metro_pair_from') &&
             ledger.values_at('request_limit', 'byte_limit', 'requests', 'charged_bytes', 'receipts', 'failures') ==
               [AssessmentPublicationQueue::ASSESSMENT_REQUESTS, AssessmentPublicationQueue::ASSESSMENT_BYTES,
                requests, bytes, report['provider_evidence'], report['provider_failures']] &&
             requests.is_a?(Integer) && requests.between?(charged.size, ledger.fetch('request_limit')) &&
             bytes.is_a?(Integer) && bytes.between?(charged.sum { |receipt| receipt.fetch('bytes') }, ledger.fetch('byte_limit'))
        raise Failure, 'Metro assessment provider budget changed'
      end

      ledger
    end

    def reader(report, directory, urls:, include_delivery: false)
      ledger = budget(report, directory)
      paths = urls.map { |url| url.split('?', 2).first }
      selected = lambda do |route|
        paths.include?(route&.split('?', 2)&.first) ||
          include_delivery && route.to_s.start_with?("https://#{AssessmentAttestationDelivery::HOST}/attestations/")
      end
      ATTESTATION::Retained.new(directory, ledger.merge(
        'receipts' => ledger.fetch('receipts').select { |row| selected.call(row.fetch('url')) },
        'failures' => ledger.fetch('failures').select { |row| selected.call(row.fetch('url')) }))
    end

    def verify_selected!(report, directory, policy, member, release, stage)
      observed = stage.fetch('metro_gate')
      catalog = report.fetch('catalogs').fetch(member)
      releases = endpoints(catalog, release.fetch('version'), release, stage)
      archive_urls = releases.keys.flat_map do |version|
        AssessmentMetroArchives::FILES.flat_map do |artifact, extension|
          ['module', extension].map { |type| AssessmentMetroArchives.artifact_url(artifact, version, type) }
        end
      end
      lookups = Array(observed['attestations']).map { |entry| ATTESTATION.lookup_url(entry).split('?', 2).first }
      http = reader(report, directory, urls: archive_urls + lookups + [HISTORY::API], include_delivery: true)
      bound = verifier(directory)
      replayed = assess(http, releases, directory, bound, policy: policy)
      unless bound == report['metro_verifier'] && http.replayed? && replayed == observed &&
             (decision(replayed).nil? || stage['state'] == 'incomplete' && (replayed.fetch('gaps') - stage.fetch('gaps')).empty?)
        raise Failure, 'Selected Metro attestation policy evidence does not replay'
      end
    end
  end
end
