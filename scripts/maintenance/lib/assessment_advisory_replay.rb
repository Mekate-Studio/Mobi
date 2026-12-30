# frozen_string_literal: true

require_relative 'assessment_classpath_replay'
require_relative 'assessment_bootstrap_ownership'

module Maintenance
  module AssessmentAdvisoryReplay
    PHASES = %w[baseline candidate].freeze
    API = AdvisoryReview::API
    module_function

    # Interpret only the requests recorded by the sealed paired receipts.
    # A missing response cannot fall back to the network or inline packet bytes.
    class RetainedAdvisories
      attr_reader :verified_count

      def initialize(directory, receipts, phases, capture_end:, max_age:)
        @provider = AssessmentClasspathReplay::RetainedBodies.new(directory, receipts)
        @capture_end, @max_age = capture_end, max_age
        @original = {}
        phases.each_value do |phase|
          batches, records = phase.values_at('batches', 'records')
          unless batches.is_a?(Array) && batches.size <= (AssessmentSecurity::ADVISORY_QUERY_LIMIT + 99) / 100 &&
                 records.is_a?(Array) && records.size <= AssessmentSecurity::ADVISORY_FINDING_LIMIT
            raise Failure, 'Historical advisory response coverage exceeds its bounds'
          end
          (batches + records).each do |packet|
            key = request_key(packet.fetch('url'), packet.fetch('request'))
            if @original.key?(key) && @original.fetch(key) != packet
              raise Failure, 'Historical advisory responses disagree for a shared request'
            end
            @original[key] = packet
          end
        end
        @verified = {}
        @verified_count = 0
      end

      def packet(url, payload)
        key = request_key(url, payload)
        return @verified.fetch(key) if @verified.key?(key)

        original = @original[key] || raise(Failure, 'advisory_phase_response_missing')
        receipt = @provider.receipt(url, payload: payload)
        raise Failure, 'advisory_transport_receipt_invalid' unless AssessmentPacket::SHA.match?(receipt['transport_sha256'].to_s)

        retrieved = Time.iso8601(receipt.fetch('retrieved_at'))
        raise Failure, 'advisory_response_stale_at_capture' if @capture_end - retrieved > @max_age
        raise Failure, 'advisory_response_outside_capture' if retrieved > @capture_end

        body = @provider.body(receipt, AssessmentHTTP::MAX_BYTES).force_encoding(Encoding::UTF_8)
        raise Failure, 'malformed_historical_advisory_response' unless body.valid_encoding?
        replayed = { 'url' => url, 'request' => payload, 'body' => body, 'status' => 200,
          'retrieved_at' => receipt.fetch('retrieved_at'), 'response_sha256' => receipt.fetch('sha256') }
        raise Failure, 'advisory_response_differs_from_phase_receipt' unless replayed == original

        @verified_count += 1
        @verified[key] = replayed
      rescue ArgumentError, KeyError, TypeError
        raise Failure, 'malformed_historical_advisory_response'
      rescue SystemCallError
        raise Failure, 'advisory_provider_body_missing'
      end

      def request_key(url, payload)
        valid = if url == API + 'querybatch'
                  payload.is_a?(Hash) && payload.keys == ['queries'] && payload['queries'].is_a?(Array) && payload['queries'].size.between?(1, 100)
                else
                  url.start_with?(API + 'vulns/') && AdvisoryReview::ID.match?(url.delete_prefix(API + 'vulns/')) && payload.nil?
                end
        raise Failure, 'Historical advisory request is outside the recorded scope' unless valid

        [url, Maintenance.digest(payload)]
      end
    end

    def bootstrap_references(root, packet, security, attribution_path)
      phases = PHASES.map { |phase| security.fetch('advisories').fetch(phase).fetch('bootstrap_ownership') }
      binding = phases.first
      keys = %w[state version distribution_sha256 attribution_sha256 source_receipt]
      unless binding['state'] == 'collected' && phases.last.values_at(*keys) == binding.values_at(*keys)
        raise Failure, 'Historical advisory Toolchain owner reference changed'
      end
      source = Struct.new(:root, :files).new(File.realpath(root), packet.fetch('source').fetch('files'))
      references = AssessmentBootstrapOwnership.references(source, binding.fetch('version'), attribution_path: attribution_path)
      unless references['state'] == 'collected' && references.values_at(*keys) == binding.values_at(*keys)
        raise Failure, 'Historical advisory Toolchain owner evidence missing or changed'
      end

      references
    end

    def replay(root, directory, packet, security, phases, inputs, now: Time.now.utc)
      policy_path = File.join(root, 'maintenance-policy.json')
      AssessmentPacket.reference!(policy_path, packet.fetch('policy_sha256'))
      policy = JSON.parse(File.read(policy_path))
      start = Time.iso8601(packet.fetch('created_at'))
      seconds = packet.dig('bounds', 'seconds')
      hours = policy.fetch('advisory_max_age_hours')
      unless start <= now && seconds.is_a?(Integer) && seconds.between?(1, 2700) && hours.is_a?(Integer) && hours.positive?
        raise Failure, 'Invalid historical advisory capture window'
      end
      capture_end = [start + seconds, now].min
      provider = RetainedAdvisories.new(File.join(directory, 'evidence'), packet.fetch('provider_evidence'), phases,
        capture_end: capture_end, max_age: hours * 3600)
      specs = PHASES.to_h do |phase|
        current = inputs.fetch(phase)
        retained = phases.fetch(phase)
        original = security.dig('advisories', phase)
        queries = current.fetch('queries')
        unless queries == retained.fetch('queries') && queries.size.between?(1, AssessmentSecurity::ADVISORY_QUERY_LIMIT) &&
          original.values_at('query_count', 'queries_sha256', 'bootstrap_ownership') ==
            [queries.size, Maintenance.digest(queries), current.fetch('bootstrap_ownership')]
          raise Failure, "Historical advisory query inputs differ for #{phase}"
        end
        [phase, current.slice('queries', 'origins')]
      end
      fresh_at_capture = AssessmentSecurity.collect_advisories(provider, specs, now: capture_end)
      fresh_at_capture.each do |phase, receipt|
        retained = phases.fetch(phase)
        unless receipt['advisory_state'] == 'complete'
          raise Failure, "Historical advisory responses incomplete for #{phase}: #{receipt.fetch('reasons').uniq.sort.join(', ')}"
        end
        fields = %w[queries_sha256 batches records findings]
        unless receipt.values_at(*fields) == retained.values_at(*fields) && retained['state'] == 'provider_complete' &&
          security.dig('advisories', phase, 'findings') == receipt['findings']
          raise Failure, "Historical advisory response coverage or findings changed for #{phase}"
        end
        receipt['state'] = 'provider_complete'
      end
      result = compare_findings(fresh_at_capture, security, policy)
      summaries = fresh_at_capture.transform_values do |receipt|
        receipt.slice('queries_sha256', 'advisory_state').merge('query_count' => receipt.fetch('queries').size,
          'batches' => receipt.fetch('batches').size, 'records' => receipt.fetch('records').size,
          'findings' => receipt.fetch('findings').size)
      end
      current = phases.values.flat_map { |phase| phase.fetch('batches') + phase.fetch('records') }.all? do |item|
        now - Time.iso8601(item.fetch('retrieved_at')) <= hours * 3600
      end
      result.merge('state' => 'complete', 'capture_deadline' => (start + seconds).iso8601,
        'verified_provider_responses' => provider.verified_count, 'phases' => summaries,
        'current_provider_freshness' => current ? 'fresh' : 'stale')
    rescue ArgumentError, KeyError, TypeError, NoMethodError, SystemCallError, JSON::ParserError
      raise Failure, 'Missing or malformed historical advisory evidence'
    end

    def compare_findings(receipts, security, policy)
      comparison = AssessmentSecurity.advisory_query_comparison(receipts)
      delta = AssessmentSecurity.finding_delta(receipts)
      blocking = receipts.fetch('candidate').fetch('findings').select do |finding|
        policy.fetch('blocking_severities').include?(finding['severity']) || finding['severity'] == 'unknown'
      end
      unless comparison['state'] == 'complete' && comparison == security.fetch('advisory_query_comparison') &&
        delta == security.fetch('finding_delta') && blocking == security.fetch('blocking_findings')
        raise Failure, 'Historical advisory finding delta or scope changed'
      end
      { 'query_comparison' => comparison, 'finding_delta' => delta,
        'blocking_findings_by_severity' => blocking.map { |finding| finding.fetch('severity') }.tally.sort.to_h }
    end
  end
end
