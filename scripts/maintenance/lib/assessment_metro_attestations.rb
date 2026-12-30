# frozen_string_literal: true

require_relative 'assessment_metro_history'
require_relative 'assessment_toolchain_source_impact'

module Maintenance
  module AssessmentMetroAttestations
    HISTORY = AssessmentMetroHistory
    ROOT_FILE = 'trusted-root.jsonl'
    MAX_ENTRIES = 4
    MAX_LIST_BYTES = 512 * 1024
    PREDICATE = 'https://slsa.dev/provenance/v1'
    RETRYABLE = /\Aprovider_(?:network_failure|rate_limit_backoff|http_(?:429|5\d\d))\z/
    module_function

    def replay(root, parent_path, trusted_root: nil, verify_only: false, now: Time.now.utc)
      parent_path = File.expand_path(parent_path, root)
      owner = File.expand_path('../../../..', parent_path)
      origin, parent_path, seal = AssessmentPacket.read(owner, parent_path)
      directory = File.dirname(parent_path)
      initial = AssessmentToolchainSourceImpact.ledger(ledger_path(directory))
      source = Source.new(root)
      unless origin['run_id'] == File.basename(directory) && origin.dig('selection', 'mobi_qualification') &&
             origin.dig('metro_historical_interval', 'state') == 'complete' &&
             origin['git'] == source.git_identity && origin['policy_sha256'] == Maintenance.file_sha(File.join(root, 'maintenance-policy.json')) &&
             AssessmentPacket.verify(owner, parent_path, now: [now, Time.iso8601(initial.fetch('deadline_at'))].min)
               .values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Metro attestation replay requires the verified historical archive packet'
      end

      targets = archive_plan(origin)
      AssessmentPublicationQueue.with_assessment_lease(root) do |local|
        storage = File.join(local, 'metro-attestations-' + origin.fetch('run_id'))
        packet_path = File.join(storage, 'report.json')
        raise Failure, 'Symlinked Metro attestation evidence' if File.symlink?(storage) || File.symlink?(File.join(storage, 'evidence'))

        binding = initial.fetch('binding').merge('metro_attestations' => {
          'parent_packet_sha256' => seal, 'source_sha256' => Maintenance.digest(source.files), 'plan_sha256' => Maintenance.digest(targets),
          'verifier' => verifier_binding(storage, trusted_root) })
        if !File.exist?(storage) && !verify_only
          require_provider!
          raise Failure, 'Metro archive assessment deadline exhausted' if now >= Time.iso8601(initial.fetch('deadline_at'))

          AssessmentToolchainSourceImpact.start(storage, directory, initial, binding)
          File.write(File.join(storage, ROOT_FILE), DependencyPatch.input(trusted_root)) if trusted_root
        end
        ledger, extra = checked_ledger(storage, initial, binding, targets)
        verifier = lambda do |entry, bundles, repository_id|
          verify_bundle(storage, binding.fetch('metro_attestations').fetch('verifier'), entry, bundles, repository_id)
        end

        if !verify_only && !File.exist?(packet_path)
          http = AssessmentHTTP.new(File.join(storage, 'evidence'), token: require_provider!,
            max_requests: initial.fetch('request_limit'), max_total_bytes: initial.fetch('byte_limit'),
            checkpoint: ledger_path(storage), checkpoint_binding: binding, resume: true)
          live = evaluate(http, targets, verifier)
          ledger, extra = checked_ledger(storage, initial, binding, targets)
          if live.any? { |row| row['state'] == 'provider_retry_required' }
            return result(origin, seal, initial, ledger, live, 'paused_for_provider')
          end
        end

        raise Failure, 'Metro attestation continuation has no sealed report' if verify_only && !File.file?(packet_path)
        raise Failure, 'Metro attestation evidence is stale' if extra.any? { |receipt| now - Time.iso8601(receipt.fetch('retrieved_at')) > 86_400 }

        retained = Retained.new(storage, ledger.merge('receipts' => extra))
        observations = evaluate(retained, targets, verifier)
        raise Failure, 'Metro attestation provider evidence does not replay' unless retained.replayed?

        source.verify!
        packet = result(origin, seal, initial, ledger, observations,
          observations.all? { |row| row['state'] == 'verified' } ? 'verified' : 'incomplete')
        if File.exist?(packet_path)
          raise Failure, 'Metro attestation packet changed' unless JSON.parse(DependencyPatch.input(packet_path)) == packet
        else
          RunStore.atomic(packet_path, packet)
        end
        packet
      end
    end

    def ledger_path(storage)
      File.join(storage, 'evidence', 'provider-budget.json')
    end

    def require_provider!
      token = ENV['MOBI_WATCH_GITHUB_TOKEN']
      raise Failure, 'Official Metro attestation evidence requires the configured GitHub credential' if token.to_s.empty?

      token
    end

    def archive_plan(origin)
      releases = origin.fetch('metro_historical_interval').fetch('archives')
      AssessmentMetroArchives::FILES.keys.flat_map do |artifact|
        HISTORY::VERSIONS.map do |version|
          release = releases.fetch(version)
          release.fetch('archives').fetch(artifact).slice('coordinate', 'sha256', 'bytes').merge(
            'artifact' => artifact, 'version' => version, 'source_commit' => release.fetch('release_commit'),
            'source_ref' => 'refs/tags/' + release.fetch('tag'))
        end
      end
    end

    def lookup_url(entry)
      HISTORY::API + '/attestations/sha256:' + entry.fetch('sha256') + "?per_page=#{MAX_ENTRIES + 1}"
    end

    def checked_ledger(storage, initial, binding, targets)
      ledger = AssessmentToolchainSourceImpact.ledger(ledger_path(storage))
      inherited = initial.fetch('receipts')
      unless ledger['binding'] == binding && ledger.fetch('receipts').take(inherited.size) == inherited &&
             ledger.fetch('failures').take(initial.fetch('failures').size) == initial.fetch('failures') &&
             ledger.values_at('deadline_at', 'request_limit', 'byte_limit') == initial.values_at('deadline_at', 'request_limit', 'byte_limit') &&
             ledger.values_at('request_limit', 'byte_limit') == [384, 256 * 1024 * 1024] &&
             ledger['requests'].is_a?(Integer) && ledger['requests'].between?(initial.fetch('requests'), ledger.fetch('request_limit')) &&
             ledger['charged_bytes'].is_a?(Integer) && ledger['charged_bytes'].between?(initial.fetch('charged_bytes'), ledger.fetch('byte_limit'))
        raise Failure, 'Metro attestation continuation must preserve the archive ledger and budget'
      end
      extra = ledger.fetch('receipts').drop(inherited.size)
      allowed = targets.map { |target| lookup_url(target) } << HISTORY::API
      window = Time.iso8601(inherited.last.fetch('retrieved_at'))..Time.iso8601(ledger.fetch('deadline_at'))
      unless extra.map { |receipt| receipt.values_at('url', 'request_sha256') }.uniq.size == extra.size &&
             extra.all? { |receipt| valid_receipt?(receipt, allowed, window) } &&
             extra.size <= ledger.fetch('requests') - initial.fetch('requests') &&
             extra.sum { |receipt| receipt.fetch('bytes') } <= ledger.fetch('charged_bytes') - initial.fetch('charged_bytes')
        raise Failure, 'Metro attestation receipts outside the sealed lookup plan or budget'
      end

      ledger.fetch('receipts').each do |receipt|
        file = File.join(storage, 'evidence', receipt.fetch('sha256') + '.body')
        AssessmentPacket.reference!(file, receipt.fetch('sha256'))
        raise Failure, 'Metro attestation response size changed' unless File.size(file) == receipt.fetch('bytes')
      end
      [ledger, extra]
    end

    def valid_receipt?(receipt, allowed, window)
      return false unless receipt.values_at('transport', 'transport_sha256') == ['https', Maintenance.file_sha('/usr/bin/curl')] &&
                          !receipt['redirect'] && window.cover?(Time.iso8601(receipt.fetch('retrieved_at')))

      url = receipt.fetch('url')
      uri = URI(url)
      if allowed.include?(url)
        receipt['request_sha256'] == Maintenance.digest(nil) && receipt.fetch('bytes').between?(0, MAX_LIST_BYTES)
      else
        uri.is_a?(URI::HTTPS) && uri.host == AssessmentAttestationDelivery::HOST && uri.path.match?(AssessmentAttestationDelivery::PATH) &&
          !uri.query && !uri.userinfo && !uri.fragment && uri.port == 443 &&
          receipt.fetch('bytes').between?(0, AssessmentAttestationDelivery::MAX_BYTES)
      end
    end

    def evaluate(http, targets, verifier)
      results = []
      targets.each do |entry|
        begin
          results << lookup(http, entry, verifier)
        rescue Failure => error
          retryable = error.message.match?(RETRYABLE)
          results << entry.merge('state' => retryable ? 'provider_retry_required' : 'evidence_unavailable', 'reason' => error.message)
          break if retryable
        end
      end
      results
    end

    def lookup(http, entry, verifier)
      raw = http.get(lookup_url(entry), max_bytes: MAX_LIST_BYTES, json: false)
      data = JSON.parse(raw)
      attestations = data['attestations'] if data.is_a?(Hash)
      observation = entry.merge('listing_sha256' => Digest::SHA256.hexdigest(raw))
      return observation.merge('state' => 'malformed_listing') unless attestations.is_a?(Array)
      return observation.merge('state' => 'no_publisher_attestation_listed') if attestations.empty?
      return observation.merge('state' => 'lookup_limit_exceeded') if attestations.size > MAX_ENTRIES

      current = http.get(HISTORY::API, max_bytes: MAX_LIST_BYTES)
      repository_id = current.fetch('id')
      unless current['full_name'] == HISTORY::REPOSITORY && repository_id.is_a?(Integer) && repository_id.positive? &&
             attestations.all? { |row| row.is_a?(Hash) && row['repository_id'] == repository_id }
        return observation.merge('state' => 'publisher_repository_mismatch')
      end

      bundles = attestations.map { |row| bundle(http, row, repository_id) }
      if bundles.any?(&:nil?)
        return observation.merge('state' => 'malformed_bundle')
      end

      observation.merge('bundle_sha256s' => bundles.map { |record| Maintenance.digest(record) },
        'state' => verifier.call(entry, bundles, repository_id))
    rescue JSON::ParserError, TypeError, KeyError
      entry.merge('state' => 'malformed_provider_response')
    end

    def bundle(http, row, repository_id)
      object = if row['bundle_url'] && !row['bundle']
                 JSON.parse(http.attestation_bundle(row['bundle_url'], repository_id))
               elsif !row['bundle_url']
                 row['bundle']
               end
      object if object.is_a?(Hash) && object['dsseEnvelope'].is_a?(Hash) && object['verificationMaterial'].is_a?(Hash)
    end

    def verifier_binding(storage, trusted_root)
      stored = File.join(storage, ROOT_FILE)
      available = File.exist?(stored) || File.symlink?(stored)
      return nil unless trusted_root || available

      path = trusted_root || stored
      digest = Digest::SHA256.hexdigest(DependencyPatch.input(path))
      AssessmentPacket.reference!(stored, digest) if available
      binary = %w[/opt/homebrew/bin/gh /usr/local/bin/gh /usr/bin/gh].find { |entry| File.file?(entry) && File.executable?(entry) }
      raise Failure, 'GitHub CLI is unavailable for offline attestation verification' unless binary

      { 'trusted_root_sha256' => digest, 'binary' => File.realpath(binary), 'binary_sha256' => Maintenance.file_sha(binary) }
    end

    def verification_args(binary, artifact, bundle_path, trusted_root, entry)
      [binary, 'attestation', 'verify', artifact, '--repo', HISTORY::REPOSITORY, '--signer-repo', HISTORY::REPOSITORY,
        '--source-ref', entry.fetch('source_ref'), '--source-digest', entry.fetch('source_commit'),
        '--predicate-type', PREDICATE, '--bundle', bundle_path, '--custom-trusted-root', trusted_root,
        '--format', 'json', '--jq', '.[].verificationResult.signature.certificate.sourceRepositoryIdentifier']
    end

    def verify_bundle(storage, binding, entry, bundles, repository_id)
      return 'trusted_root_unavailable' unless binding

      root = File.join(storage, ROOT_FILE)
      binary = binding.fetch('binary')
      artifact = File.join(storage, 'evidence', entry.fetch('sha256') + '.body')
      AssessmentPacket.reference!(artifact, entry.fetch('sha256'))
      AssessmentPacket.reference!(root, binding.fetch('trusted_root_sha256'))
      AssessmentPacket.reference!(binary, binding.fetch('binary_sha256'))

      Dir.mktmpdir('verify-', storage) do |temp|
        bundle_path = File.join(temp, 'bundles.jsonl')
        File.write(bundle_path, bundles.map { |bundle| JSON.generate(bundle) }.join("\n") + "\n")
        log = File.join(temp, 'stdout')
        # A local bundle and trust roots keep gh offline. The isolated config
        # and proxy also prevent credential lookup and unbudgeted HTTP fallback.
        env = { 'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C', 'HOME' => temp, 'GH_CONFIG_DIR' => temp,
          'GH_PROMPT_DISABLED' => '1', 'HTTPS_PROXY' => 'http://127.0.0.1:1', 'HTTP_PROXY' => 'http://127.0.0.1:1' }
        args = verification_args(binary, artifact, bundle_path, root, entry)
        launcher = [File.realpath(RbConfig.ruby), '-e', 'Process.setrlimit(:FSIZE, 262144); exec(*ARGV)', *args]
        status = Maintenance.run(launcher, cwd: temp, env: env, log: log, timeout: 25, stderr_log: File.join(temp, 'stderr'))
        return 'attestation_verification_refused' unless status.success?

        ids = File.read(log).split
        ids.any? && ids.all? { |id| id == repository_id.to_s } ? 'verified' : 'publisher_repository_mismatch'
      end
    rescue SystemCallError
      'attestation_verification_unavailable'
    end

    def result(origin, seal, initial, ledger, observations, state)
      packet = { 'schema' => 1, 'kind' => 'historical_metro_publisher_attestations', 'state' => state,
        'run_id' => origin.fetch('run_id'), 'parent_packet_sha256' => seal, 'archives' => observations,
        'budget' => ledger.slice('deadline_at', 'request_limit', 'byte_limit', 'requests', 'charged_bytes').merge(
          'original_requests' => initial.fetch('requests'), 'original_charged_bytes' => initial.fetch('charged_bytes'),
          'provider_budget_sha256' => ledger.fetch('sha256')),
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }
      packet.merge('packet_sha256' => Maintenance.digest(packet))
    end

    class Retained < AssessmentToolchainCatalog::RetainedResponses
      def attestation_bundle(signed_url, repository_id)
        url, request = AssessmentAttestationDelivery.request(signed_url, repository_id)
        body(url, AssessmentAttestationDelivery::MAX_BYTES, request)
      end
    end
  end
end
