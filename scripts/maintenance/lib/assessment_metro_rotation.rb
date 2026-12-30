# frozen_string_literal: true

require_relative 'assessment_metro_gate'

module Maintenance
  # Official archive receipts and controlled attestation responses are kept
  # separate. The test trust root can only be used by a controlled rotation.
  class AssessmentMetroRotation
    HISTORY = AssessmentMetroHistory
    GATE = AssessmentMetroGate
    ATTESTATION = AssessmentMetroAttestations
    attr_reader :responses, :trusted_bytes

    def initialize(input)
      unless input.is_a?(Hash) && input.keys.sort == %w[file packet_sha256 trusted_root_base64] && input['file'].is_a?(String)
        raise Failure, 'Invalid historical Metro rotation reference'
      end

      file = input.fetch('file')
      owner = File.expand_path('../../../..', file)
      @report, file, @seal = AssessmentPacket.read(owner, file)
      @original = @report.fetch('metro_historical_interval')
      unless @seal == input['packet_sha256'] && @original['state'] == 'complete' &&
             @original.fetch('releases').keys == HISTORY::VERSIONS &&
             AssessmentPacket.verify(owner, file).values_at('state', 'packet_sha256') == ['packet_verified', @seal]
        raise Failure, 'Historical Metro rotation requires the verified archive packet'
      end

      @trusted_bytes = Base64.strict_decode64(input.fetch('trusted_root_base64'))
      raise Failure, 'Controlled Metro trust root is empty or oversized' unless @trusted_bytes.bytesize.between?(1, 64 * 1024)

      @responses = @report.fetch('provider_evidence').to_h do |receipt|
        url, request, sha = receipt.values_at('url', 'request_sha256', 'sha256')
        unless HISTORY.official_receipt?(receipt) && request == Maintenance.digest(nil)
          raise Failure, 'Historical Metro rotation route changed'
        end
        path = File.join(File.dirname(file), 'evidence', sha + '.body')
        AssessmentPacket.reference!(path, sha)
        [[url, nil], File.binread(path)]
      end
      targets = GATE.targets(@original.fetch('archives'))
      @signed = ATTESTATION.lookup_url(targets.find { |row| row.values_at('artifact', 'version') == ['compiler', HISTORY::VERSIONS.last] })
      @retry = ATTESTATION.lookup_url(targets.find { |row| row['artifact'] == 'runtime' })
      @missing = targets.map { |row| ATTESTATION.lookup_url(row) }.uniq - [@signed]
    end

    def response_failure(url, failures)
      return unless @missing.include?(url)
      if url == @retry && failures.none? { |record| record.values_at('url_sha256', 'reason') == [Digest::SHA256.hexdigest(url), 'provider_network_failure'] }
        raise Failure, 'provider_network_failure'
      end

      raise Failure, 'provider_http_404'
    end

    def check_routes!(routes)
      listings = routes.keys.filter_map { |url, request| url if request.nil? && url.start_with?(HISTORY::API + '/attestations/') }
      raise Failure, 'Controlled Metro attestation listing differs from the signed fixture scope' unless listings == [@signed] && routes.key?([HISTORY::API, nil])
    end

    def rehearse(source, http, inventory, policy, directory, verifier, now:)
      mobi = AssessmentMetroArchives.retained_mobi(source, @report.fetch('selection').fetch('mobi_qualification').fetch('report'), now: now)
      history = HISTORY.collect(http, inventory, now: now, mobi: mobi)
      unless history == @original
        reason = history.fetch('gaps').find { |gap| gap.match?(ATTESTATION::RETRYABLE) }
        raise GATE::ProviderInterrupted, reason if reason

        raise Failure, 'Historical Metro release, interval or archive evidence changed'
      end

      gate = GATE.assess(http, history.fetch('releases'), directory, verifier, policy: policy, archives: history.fetch('archives'))
      { 'state' => gate.fetch('state'), 'authority' => 'historical_publication_and_controlled_attestation',
        'retained_packet_sha256' => @seal, 'baseline' => HISTORY::VERSIONS.first, 'candidate' => HISTORY::VERSIONS.last,
        'interval' => history.fetch('interval'), 'mobi_qualification' => history.fetch('mobi_qualification'),
        'gate' => gate }
    end

    def assessment(result)
      gate = result.fetch('gate')
      { 'component' => 'metro', 'baseline' => result.fetch('baseline'),
        'release' => { 'version' => result.fetch('candidate'), 'channel' => 'stable' },
        'assessment_started' => true, 'adoption_authorized' => false,
        'stages' => { 'upstream' => gate.slice('state', 'gaps').merge('metro_gate' => gate) },
        'decision' => GATE.decision(gate) || { 'recommendation' => 'defer', 'reason' => 'historical_controlled_evidence_only',
          'adoption_authorized' => false } }
    end

    def verify!(source, report, directory, policy)
      urls = @responses.keys.map(&:first) + [HISTORY::API, @signed.split('?', 2).first] + @missing.map { |url| url.split('?', 2).first }
      http = GATE.reader(report, directory, urls: urls)
      now = Time.iso8601(report.fetch('created_at'))
      binding = GATE.verifier(directory, trusted_bytes: trusted_bytes)
      result = rehearse(source, http, AssessmentInventory.capture(source), policy, directory, binding, now: now)
      unless binding == report['metro_verifier'] && http.replayed? && result == report['metro_rotation_upstream'] &&
             report.fetch('assessments') == [assessment(result)]
        raise Failure, 'Historical Metro rotation evidence does not replay'
      end
    end
  end
end
