# frozen_string_literal: true

require_relative 'release_assessment'
require_relative 'assessment_swift_security'

module Maintenance
  # Read-only provider evidence for the committed Swift lock. This does not
  # enumerate releases, synthesize a candidate or qualify an app build.
  module AssessmentAdoptedSwift
    STORE = 'adopted-swift-providers'
    SECONDS = 600
    module_function

    def run(root, input_path)
      source = Source.new(root)
      binding, pins = lock(source)
      parent = File.join(root, '.maintenance', STORE)
      raise Failure, 'Symlinked adopted Swift evidence store' if File.symlink?(File.dirname(parent)) || File.symlink?(parent)

      FileUtils.mkdir_p(parent)
      directory = File.join(parent, SecureRandom.hex(16))
      Dir.mkdir(directory, 0o700)
      resolver = AssessmentSwiftResolver.capture(input_path, directory)
      binding['resolver_sha256'] = resolver.reference.fetch('sha256')
      evidence = File.join(directory, 'evidence')
      Dir.mkdir(evidence, 0o700)
      http = AssessmentHTTP.new(evidence, max_requests: AssessmentPublicationQueue::ASSESSMENT_REQUESTS,
        max_total_bytes: AssessmentPublicationQueue::ASSESSMENT_BYTES, seconds: SECONDS,
        checkpoint: File.join(evidence, 'provider-budget.json'), checkpoint_binding: binding)
      result = collect(http, pins, resolver_input(directory, resolver.reference))
      assert_source!(source, binding)
      report = { 'schema' => 1, 'kind' => 'adopted_swift_provider_check', 'binding' => binding, 'resolver_input' => resolver.reference,
        'result' => result, 'provider_requests' => http.requests, 'provider_charged_bytes' => http.charged_bytes,
        'provider_evidence' => http.receipts, 'provider_failures' => http.failures, 'adoption_authorized' => false }
      path = File.join(directory, 'packet.json')
      RunStore.atomic(path, report.merge('packet_sha256' => Maintenance.digest(report)))
      verify(root, path)
    end

    def verify(root, path, now: Time.now.utc)
      source = Source.new(root)
      path = File.expand_path(path, root)
      directory = File.dirname(path)
      unless path.match?(%r{\A#{Regexp.escape(File.join(root, '.maintenance', STORE))}/[0-9a-f]{32}/packet\.json\z})
        raise Failure, 'Adopted Swift provider check requires an owned packet'
      end

      report = JSON.parse(DependencyPatch.input(path))
      packet_sha = report.delete('packet_sha256')
      unless packet_sha == Maintenance.digest(report) && report.values_at('schema', 'kind', 'adoption_authorized') == [1, 'adopted_swift_provider_check', false]
        raise Failure, 'Adopted Swift provider packet changed'
      end

      binding, pins = lock(source)
      resolver = report.fetch('resolver_input')
      binding['resolver_sha256'] = resolver.fetch('sha256')
      raise Failure, 'Adopted Swift lock, source or policy changed' unless binding == report.fetch('binding')

      evidence = File.join(directory, 'evidence')
      budget = JSON.parse(DependencyPatch.input(File.join(evidence, 'provider-budget.json')))
      unless budget.delete('sha256') == Maintenance.digest(budget) && budget['binding'] == binding &&
             budget.values_at('request_limit', 'byte_limit') == [AssessmentPublicationQueue::ASSESSMENT_REQUESTS, AssessmentPublicationQueue::ASSESSMENT_BYTES] &&
             budget.values_at('requests', 'charged_bytes', 'receipts', 'failures') ==
               report.values_at('provider_requests', 'provider_charged_bytes', 'provider_evidence', 'provider_failures') &&
             budget.fetch('requests').between?(0, budget.fetch('request_limit')) && budget.fetch('charged_bytes').between?(0, budget.fetch('byte_limit'))
        raise Failure, 'Adopted Swift provider ledger changed'
      end

      policy = JSON.parse(File.read(File.join(root, 'maintenance-policy.json')))
      receipts = budget.fetch('receipts').to_h do |receipt|
        url, request, sha = receipt.values_at('url', 'request_sha256', 'sha256')
        host = URI(url).host
        ttl = policy.fetch(host == 'api.osv.dev' ? 'advisory_max_age_hours' : 'release_evidence_max_age_hours') * 3600
        unless receipt.values_at('transport', 'transport_sha256') == ['https', Maintenance.file_sha('/usr/bin/curl')] &&
               now - Time.iso8601(receipt.fetch('retrieved_at')) <= ttl && Time.iso8601(receipt.fetch('retrieved_at')) <= now
          raise Failure, 'Adopted Swift provider receipt is stale, future-dated or changed'
        end
        AssessmentPacket.reference!(File.join(evidence, sha + '.body'), sha)
        [[url, request], receipt]
      end
      raise Failure, 'Duplicate adopted Swift provider receipt' unless receipts.size == budget.fetch('receipts').size

      used = []
      reader = Struct.new(:read) { def packet(url, payload) = read.call(url, payload) }.new(lambda do |url, payload|
        key = [url, Maintenance.digest(payload)]
        receipt = receipts[key]
        unless receipt
          failure = budget.fetch('failures').reverse.find { |entry| entry.values_at('url', 'request_sha256') == key }
          raise Failure, failure ? failure.fetch('reason') : 'adopted_swift_provider_response_missing'
        end
        used << key
        sha = receipt.fetch('sha256')
        { 'url' => url, 'request' => payload, 'status' => 200, 'retrieved_at' => receipt.fetch('retrieved_at'),
          'response_sha256' => sha, 'body' => File.binread(File.join(evidence, sha + '.body')) }
      end)
      result = collect(reader, pins, resolver_input(directory, resolver))
      unless result == report.fetch('result') && used.uniq.sort == receipts.keys.sort
        raise Failure, 'Adopted Swift provider result differs from the retained responses'
      end
      assert_source!(source, binding)
      result.merge('packet' => path, 'packet_sha256' => packet_sha, 'provider_requests' => budget['requests'],
        'request_limit' => budget['request_limit'], 'adoption_authorized' => false)
    end

    def lock(source)
      git = source.git_identity
      path = AssessmentSwiftResolver::LOCK
      committed = AssessmentSwiftResolver.local_git(AssessmentSwiftSecurity::LOCAL_GIT,
        '-C', source.root, 'show', "#{git.fetch('head')}:#{path}")
      digest = Digest::SHA256.hexdigest(committed)
      raise Failure, 'Swift provider check requires the committed app lock' unless source.files.dig(path, 'sha256') == digest

      [{ 'git' => git, 'lock_sha256' => digest, 'policy_sha256' => Maintenance.file_sha(File.join(source.root, 'maintenance-policy.json')) },
       AssessmentSwiftResolver.locked_source_pins(committed)]
    end

    def assert_source!(source, binding)
      source.verify!
      raise Failure, 'Source Git identity changed during the adopted Swift provider check' unless source.git_identity == binding.fetch('git')
    end

    def resolver_input(directory, reference)
      AssessmentSwiftResolver.new(directory, reference)
      JSON.parse(File.read(File.join(directory, AssessmentSwiftResolver::FILE)))
    end

    def collect(http, pins, input)
      mirrors = input.fetch('mirrors')
      raise Failure, 'Retained mirrors do not match the adopted Swift lock' unless mirrors.keys.sort == pins.keys

      sources = pins.to_h do |identity, pin|
        revision = pin.fetch('revision')
        response = http.packet(AssessmentSwiftProvider.source_url(pin), nil)
        mirror = mirrors.fetch(identity)
        git = AssessmentSwiftSecurity::LOCAL_GIT
        tree = AssessmentSwiftResolver.local_git(git, '-C', mirror, 'rev-parse', '--verify', revision + '^{tree}').strip
        manifest = AssessmentSwiftResolver.local_git(git, '-C', mirror, 'show', revision + ':Package.swift')
        proof = AssessmentSwiftProvider.verify_source(response, pin.merge('tree' => tree, 'manifest_sha256' => Digest::SHA256.hexdigest(manifest)))
        proof['state'] = 'verified'
        proof['binary_archive'] = AssessmentSwiftResolver.archive_manifest!(input.fetch('archive'), manifest) if identity == 'maplibre-gl-native-distribution'
        [identity, proof]
      rescue Failure, JSON::ParserError => error
        [identity, pin.merge('state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'malformed_official_commit_response')]
      end
      inputs = AssessmentSwiftProvider.query_inputs(pins)
      queries = inputs.fetch('queries')
      batch, ids = AssessmentSecurity.query_receipt(http, inputs, now: nil)
      gaps = batch.fetch('reasons').dup
      findings = ids.keys.sort.filter_map do |id|
        entry = AssessmentSecurity.finding_record(http, id, now: nil)
        gaps.concat(entry.fetch('errors'))
        next unless entry['finding']

        revisions = ids.fetch(id).map { |query| query.fetch('commit') }.uniq.sort
        entry.fetch('finding').merge('queried_commits' => revisions,
          'pins' => pins.filter_map { |identity, pin| identity if revisions.include?(pin.fetch('revision')) },
          'record_sha256' => entry.fetch('packet').fetch('response_sha256'))
      end
      verified = sources.count { |_identity, proof| proof['state'] == 'verified' }
      state = gaps.empty? && verified == pins.size ? 'complete' : 'incomplete'
      { 'state' => state, 'scope' => 'adopted_swift_lock_sources_and_commit_advisories', 'locked_pins' => pins.size,
        'verified_sources' => verified, 'advisory_checked_pins' => batch.fetch('reasons').empty? ? pins.size : 0,
        'source_proofs' => sources, 'advisory_queries' => queries, 'advisory_findings' => findings,
        'advisory_batch_sha256' => batch.fetch('batches').map { |packet| packet.fetch('response_sha256') }, 'advisory_gaps' => gaps.uniq }
    end
  end
end
