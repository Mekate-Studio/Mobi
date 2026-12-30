# frozen_string_literal: true

require 'base64'
require_relative 'assessment_swift_resolver'
require_relative 'assessment_security'
require_relative 'assessment_swift_provider'

module Maintenance
  # Security rehearsal attached to the controlled Swift mobile run.
  # The fixture and catalog share one provider ledger and remain offline.
  class AssessmentSwiftSecurity
    FILE = 'swift-security-fixture.json'
    PHASES = %w[baseline candidate].freeze
    REPOSITORY = 'https://github.com/pointfreeco/swift-clocks'
    SOURCE_API = 'https://api.github.com/repos/pointfreeco/swift-clocks/git/commits/'
    GITHUB_API = %r{\Ahttps://api\.github\.com/repos/[\w.-]+/[\w.-]+/git/commits/[a-f0-9]{40}\z}
    ADVISORY_API = AdvisoryReview::API
    CONTROLLED_ID = /\AMOBI-FIXTURE-[A-Z0-9-]+\z/
    ProviderInterrupted = AssessmentSwiftProvider::ProviderInterrupted
    LOCAL_GIT = AssessmentSwiftProvider::LOCAL_GIT

    attr_reader :reference, :transport_sha256

    def self.capture(path, directory, **options)
      bytes = DependencyPatch.input(path)
      File.binwrite(File.join(directory, FILE), bytes)
      new(directory, { 'file' => FILE, 'sha256' => Digest::SHA256.hexdigest(bytes) }, **options)
    end

    def initialize(directory, reference, rotation:, policy:, now: Time.now.utc)
      raise Failure, 'Unsafe controlled Swift security fixture reference' unless reference['file'] == FILE

      file = File.join(directory, FILE)
      AssessmentPacket.reference!(file, reference.fetch('sha256'))
      fixture = JSON.parse(DependencyPatch.input(file))
      @schema = fixture.fetch('schema')
      responses = fixture.fetch('responses')
      unless [1, 2].include?(@schema) && responses.is_a?(Array) && responses.size.between?(4, full_lock? ? 160 : 12)
        raise Failure, 'Invalid controlled Swift security fixture'
      end

      source_pattern = full_lock? ? GITHUB_API : /\A#{Regexp.escape(SOURCE_API)}[a-f0-9]{40}\z/
      @routes = responses.to_h do |route|
        url, request, body, captured_at = route.values_at('url', 'request', 'body', 'captured_at')
        valid_route = case url
                      when source_pattern, /\A#{Regexp.escape(ADVISORY_API)}vulns\/MOBI-FIXTURE-[A-Z0-9-]+\z/
                        request.nil?
                      when ADVISORY_API + 'querybatch'
                        queries = request['queries'] if request.is_a?(Hash) && request.keys == ['queries']
                        queries.is_a?(Array) && queries.size.between?(1, full_lock? ? 64 : 1) && queries.uniq == queries &&
                          queries.all? { |query| query.is_a?(Hash) && query.keys == ['commit'] && query['commit'].to_s.match?(DependencyPatch::COMMIT) }
                      end
        unless valid_route && body.is_a?(String) && body.bytesize.between?(1, 128 * 1024) && JSON.parse(body).is_a?(Hash)
          raise Failure, 'Invalid controlled Swift security route'
        end
        ttl = policy.fetch(url.start_with?(ADVISORY_API) ? 'advisory_max_age_hours' : 'release_evidence_max_age_hours') * 3600
        age = now - Time.iso8601(captured_at)
        raise Failure, 'Controlled Swift security capture is stale or in the future' unless age.between?(0, ttl)

        [[url, Maintenance.digest(request)], [body, captured_at, ttl]]
      end
      raise Failure, 'Duplicate controlled Swift security route' unless @routes.size == responses.size

      if (fault = fixture['fail_once'])
        url, request, status = fault.values_at('url', 'request', 'status')
        @fault_route = [url, Maintenance.digest(request)]
        unless full_lock? && url == ADVISORY_API + 'querybatch' && status == 503 && @routes.key?(@fault_route)
          raise Failure, 'Invalid controlled Swift provider failure'
        end
      end
      @directory, @reference, @rotation, @now = directory, reference, rotation, now
      @transport_sha256 = Maintenance.digest('catalog' => rotation.reference.fetch('sha256'), 'swift_security' => reference.fetch('sha256'))
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError, ArgumentError
      raise Failure, 'Invalid controlled Swift security fixture'
    end

    def full_lock?
      @schema == 2
    end

    def response(url, request = nil, failures: [])
      key = [url, Maintenance.digest(request)]
      if key == @fault_route && failures.none? { |failure| failure.values_at('url', 'request_sha256', 'reason') == key + ['provider_http_503'] }
        raise Failure, 'provider_http_503'
      end

      route = @routes[key]
      route ? route.first : @rotation.response(url, request)
    end

    def verify_receipt!(receipt)
      route = @routes[receipt.values_at('url', 'request_sha256')]
      return @rotation.verify_receipt!(receipt) unless route

      body, captured_at, ttl = route
      unless receipt.values_at('transport', 'transport_sha256', 'sha256', 'bytes') ==
             ['controlled_fixture', @transport_sha256, Digest::SHA256.hexdigest(body), body.bytesize]
        raise Failure, 'Controlled Swift security response differs from the sealed fixture'
      end
      age = @now - Time.iso8601(receipt.fetch('retrieved_at'))
      unless age.between?(0, ttl) && Time.iso8601(receipt.fetch('retrieved_at')) >= Time.iso8601(captured_at).floor
        raise Failure, 'Controlled Swift security response is stale or outside its capture'
      end

      AssessmentPacket.reference!(File.join(@directory, 'evidence', receipt.fetch('sha256') + '.body'), receipt.fetch('sha256'))
    end

    def verify_ledger!(report: nil)
      path = File.join(@directory, 'evidence', 'provider-budget.json')
      budget = JSON.parse(DependencyPatch.input(path))
      unless budget.delete('sha256') == Maintenance.digest(budget) && budget['schema'] == 1 &&
             budget.values_at('request_limit', 'byte_limit') == [AssessmentPublicationQueue::ASSESSMENT_REQUESTS, AssessmentPublicationQueue::ASSESSMENT_BYTES] &&
             budget.dig('binding', 'swift_security_fixture_sha256') == @reference.fetch('sha256') &&
             budget.fetch('requests').between?(0, budget.fetch('request_limit')) &&
             budget.fetch('charged_bytes').between?(0, budget.fetch('byte_limit'))
        raise Failure, 'Controlled Swift security provider ledger changed'
      end
      receipts = budget.fetch('receipts')
      if report && (budget.dig('binding', 'run_id') != report.fetch('run_id') ||
                    budget.values_at('requests', 'charged_bytes', 'receipts', 'failures') !=
                      report.values_at('provider_requests', 'provider_charged_bytes', 'provider_evidence', 'provider_failures'))
        raise Failure, 'Controlled Swift security provider ledger differs from the packet'
      end
      receipts.each { |receipt| verify_receipt!(receipt) if @routes.key?(receipt.values_at('url', 'request_sha256')) }
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError, ArgumentError
      raise Failure, 'Invalid controlled Swift security provider ledger'
    end

    def retained_reader(receipts)
      read = lambda do |url, request|
        matching = receipts.select { |receipt| receipt.values_at('url', 'request_sha256') == [url, Maintenance.digest(request)] }
        raise Failure, 'Controlled Swift security response missing or duplicated' unless matching.one? && @routes.key?([url, Maintenance.digest(request)])

        chosen = matching.first
        verify_receipt!(chosen)
        { 'url' => url, 'request' => request, 'status' => 200, 'retrieved_at' => chosen.fetch('retrieved_at'),
          'response_sha256' => chosen.fetch('sha256'), 'body' => File.binread(File.join(@directory, 'evidence', chosen.fetch('sha256') + '.body')) }
      end
      Struct.new(:reader) { def packet(url, request) = reader.call(url, request) }.new(read)
    end

    def assess(http, source:, row:, edits:, resolver_input:, selections: nil)
      lock_path = AssessmentSwiftResolver::LOCK
      lock = edits.find { |edit| edit['path'] == lock_path }
      raise Failure, 'Controlled Swift security requires the Clocks lock patch' unless row['component'] == 'clocks' && lock

      upstream = row.fetch('stages').fetch('upstream')
      locks = [File.binread(File.join(source.root, lock_path)), lock.fetch('content')]
      versions = [row.fetch('baseline'), row.dig('release', 'version')]
      revisions = upstream.values_at('baseline_commit', 'candidate_commit')
      resolver = File.join(@directory, AssessmentSwiftResolver::FILE)
      AssessmentPacket.reference!(resolver, resolver_input.fetch('sha256'))
      input = JSON.parse(File.read(resolver))
      mirrors = input.fetch('mirrors')
      archive = input.fetch('archive') if full_lock?
      AssessmentPacket.reference!(archive.fetch('path'), archive.fetch('sha256')) if archive
      acquired = []
      verified_sources = {}
      phases = PHASES.each_with_index.to_h do |phase, index|
        bytes = locks.fetch(index)
        pins = AssessmentSwiftResolver.locked_source_pins(bytes)
        clocks = pins.fetch('swift-clocks')
        unless clocks.values_at('repository', 'version', 'revision') == [REPOSITORY, versions.fetch(index), revisions.fetch(index)]
          raise Failure, 'Controlled Swift security pin differs from the app lock or release identity'
        end
        if full_lock? && pins.keys != mirrors.keys.sort
          raise Failure, 'Controlled Swift security mirrors do not cover the complete app lock'
        end
        observed = selections&.fetch(phase)
        if observed && (observed['state'] != 'complete' || observed.fetch('pins').transform_values { |pin| pin.slice('repository', 'version', 'revision') } != pins)
          raise Failure, "Controlled Swift source and advisory coverage require the Xcode checkout witness for #{phase}"
        end
        pins = pins.slice('swift-clocks') unless full_lock?

        sources = pins.to_h do |identity, pin|
          pin_archive = identity == 'maplibre-gl-native-distribution' ? archive : nil
          selected = observed&.dig('pins', identity)
          key = [identity, pin, selected]
          verified_sources[key] ||= source_proof(http, pin, mirrors.fetch(identity), pin_archive, acquired, selected: selected)
          [identity, pin.merge(verified_sources.fetch(key))]
        end
        details = advisory_proof(http, observed ? observed.fetch('pins') : pins, acquired)
        findings = details.fetch('findings')
        if full_lock?
          sources = sources.to_h do |identity, pin|
            [identity, pin.merge('finding_ids' => findings.filter_map { |finding| finding['id'] if finding.fetch('pins').include?(identity) })]
          end
          payload = { 'pins' => sources, 'queries' => details.fetch('queries'), 'coverage' => { 'locked_pins' => pins.size,
                       'verified_sources' => sources.size, 'advisory_checked_pins' => pins.size } }
          payload['checkout_witness_sha256'] = observed.fetch('witness_sha256') if observed
        else
          payload = sources.fetch('swift-clocks').except('repository').merge('query' => details.fetch('queries').first)
          findings = findings.map { |finding| finding.except('pins') }
        end
        [phase, payload.merge('state' => 'provider_complete', 'lock_sha256' => Digest::SHA256.hexdigest(bytes),
          'response_sha256' => details.fetch('response_sha256'), 'findings' => findings)]
      rescue ProviderInterrupted => error
        error.phases = { phase => error.message }
        raise
      end
      raise Failure, 'Controlled Swift security routes do not match the pinned query set' unless acquired.uniq.sort == @routes.keys.sort

      scope = full_lock? ? 'controlled_swift_lock_sources_and_commit_advisories' : 'controlled_clocks_source_and_commit_advisories'
      { 'state' => 'incomplete', 'controlled_checks' => 'passed', 'scope' => scope,
        'gaps' => ['live_release_security_evidence_unavailable'], 'fixture_advisories' => phases,
        'fixture_delta' => AssessmentSecurity.finding_delta(phases) }
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError, ArgumentError
      raise Failure, 'Invalid controlled Swift security evidence'
    end

    private

    def source_proof(http, pin, mirror, archive, acquired, selected:)
      revision = pin.fetch('revision')
      url = AssessmentSwiftProvider.source_url(pin)
      packet = http.packet(url, nil)
      acquired << [url, Maintenance.digest(nil)]
      local_commit = AssessmentSwiftResolver.local_git(LOCAL_GIT, '-C', mirror, 'cat-file', 'commit', revision)
      tree = AssessmentSwiftResolver.local_git(LOCAL_GIT, '-C', mirror, 'rev-parse', '--verify', revision + '^{tree}').strip
      manifest = AssessmentSwiftResolver.local_git(LOCAL_GIT, '-C', mirror, 'show', revision + ':Package.swift')
      mirror_source = pin.merge('tree' => tree, 'manifest_sha256' => Digest::SHA256.hexdigest(manifest))
      if selected && selected != mirror_source
        raise Failure, 'Controlled Swift source differs from the Xcode checkout witness'
      end

      proof = AssessmentSwiftProvider.verify_source(packet, selected || mirror_source, raw_commit: local_commit)
      proof['binary_archive'] = AssessmentSwiftResolver.archive_manifest!(archive, manifest) if archive
      proof
    rescue Failure => error
      raise ProviderInterrupted, error.message if error.message.match?(AssessmentSwiftProvider::RETRYABLE)

      raise
    end

    def advisory_proof(http, pins, acquired)
      input = AssessmentSwiftProvider.query_inputs(pins)
      queries = input.fetch('queries')
      receipt, ids = AssessmentSecurity.query_receipt(http, input, now: nil)
      check_provider_result!(receipt.fetch('reasons'), 'Controlled Swift security advisory query was incomplete')

      acquired << [ADVISORY_API + 'querybatch', Maintenance.digest('queries' => queries)]
      findings = ids.keys.sort.map do |id|
        raise Failure, 'Controlled Swift advisory must use a synthetic identifier' unless id.match?(CONTROLLED_ID)

        record = AssessmentSecurity.finding_record(http, id, now: nil)
        check_provider_result!(record.fetch('errors'), 'Controlled Swift security advisory detail was incomplete')

        affected = JSON.parse(record.fetch('packet').fetch('body')).fetch('affected')
        reported = ids.fetch(id).map { |query| query.fetch('commit') }.uniq.sort
        applies = pins.select do |_identity, pin|
          reported.include?(pin.fetch('revision')) && affected.any? do |item|
            Array(item['versions']).include?(pin['version']) && Array(item['ranges']).any? do |range|
              range.values_at('type', 'repo') == ['GIT', pin['repository']]
            end
          end
        end
        unless applies.values.map { |pin| pin.fetch('revision') }.uniq.sort == reported
          raise Failure, 'Controlled Swift advisory record does not bind each reported locked commit'
        end

        acquired << [ADVISORY_API + 'vulns/' + id, Maintenance.digest(nil)]
        record.fetch('finding').merge('record_sha256' => record.fetch('packet').fetch('response_sha256'), 'pins' => applies.keys)
      end
      { 'queries' => queries, 'response_sha256' => receipt.fetch('batches').first.fetch('response_sha256'), 'findings' => findings }
    end

    def check_provider_result!(reasons, message)
      return if reasons.empty?
      raise ProviderInterrupted, reasons.first if reasons.one? && reasons.first.match?(AssessmentSwiftProvider::RETRYABLE)

      raise Failure, message + ': ' + reasons.join(', ')
    end
  end
end
