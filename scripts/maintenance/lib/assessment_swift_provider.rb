# frozen_string_literal: true

require 'base64'
require_relative 'assessment_swift_resolver'

module Maintenance
  # Connect the lock to the phase-owned Xcode checkouts and exact provider
  # responses. Keep checkout gaps separate from provider and app failures.
  module AssessmentSwiftProvider
    FILE = 'swift-selected-checkouts.json'
    CHECKS = %w[ios-test ios-build-debug].freeze
    SOURCE_MAX_BYTES = 256 * 1024
    RETRYABLE = /\Aprovider_(?:network_failure|retry_after_active|http_(?:429|502|503|504))\z/
    class ProviderInterrupted < Interrupt
      attr_accessor :qualification, :phases
    end
    LOCAL_GIT = { 'PATH' => '/usr/bin:/bin', 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1',
      'GIT_NO_REPLACE_OBJECTS' => '1', 'GIT_ALLOW_PROTOCOL' => 'file' }.freeze
    module_function

    def lock(bytes)
      { 'sha256' => Digest::SHA256.hexdigest(bytes), 'pins' => AssessmentSwiftResolver.locked_source_pins(bytes) }
    end

    def observe(expected, packages, current_lock_sha)
      pins = expected.fetch('pins')
      if current_lock_sha != expected.fetch('sha256')
        return { 'lock_sha256' => current_lock_sha, 'pins' => {}, 'gaps' => ['swift_lock_changed_during_xcode_checks'] }
      end

      checkouts = File.join(packages, 'checkouts')
      observed = pins.to_h do |name, pin|
        path = File.join(checkouts, name)
        unless File.directory?(path) && File.realpath(path) == path && File.exist?(File.join(path, '.git'))
          next [name, { 'reason' => 'swift_checkout_missing' }]
        end
        git = AssessmentSwiftResolver.method(:local_git)
        head = git.call(LOCAL_GIT, '-C', path, 'rev-parse', '--verify', 'HEAD').strip
        next [name, { 'reason' => 'swift_checkout_revision_mismatch', 'observed_revision' => head }] unless head == pin['revision']

        tree = git.call(LOCAL_GIT, '-C', path, 'rev-parse', '--verify', 'HEAD^{tree}').strip
        manifest = git.call(LOCAL_GIT, '-C', path, 'show', 'HEAD:Package.swift')
        file = File.join(path, 'Package.swift')
        digest = Digest::SHA256.hexdigest(manifest)
        unless tree.match?(DependencyPatch::COMMIT) && File.file?(file) && File.realpath(file) == file && Maintenance.file_sha(file) == digest
          next [name, { 'reason' => 'swift_checkout_manifest_mismatch' }]
        end
        [name, pin.merge('tree' => tree, 'manifest_sha256' => digest)]
      rescue Failure, SystemCallError
        [name, { 'reason' => 'swift_checkout_source_unavailable' }]
      end
      { 'lock_sha256' => current_lock_sha, 'pins' => observed, 'gaps' => [] }
    end

    def selection(phase, witness, expected)
      pins = expected.fetch('pins')
      proof = { 'state' => 'incomplete', 'phase' => phase, 'lock_sha256' => expected.fetch('sha256'), 'locked_pins' => pins.size,
        'pins' => {}, 'rejected_pins' => {}, 'gaps' => [] }
      unless witness&.values_at('schema', 'phase', 'lock_sha256') == [1, phase, expected.fetch('sha256')]
        return proof.merge('gaps' => [witness ? 'swift_checkout_witness_lock_mismatch' : 'swift_checkout_witness_missing'])
      end

      observations = witness.fetch('observations')
      unless observations.keys.sort == CHECKS.sort && observations.values.all? { |check| check['lock_sha256'] == expected['sha256'] }
        return proof.merge('gaps' => ['swift_checkout_witness_checks_incomplete'])
      end
      pins.each do |name, pin|
        samples = CHECKS.map { |check| observations.fetch(check).fetch('pins')[name] }
        selected = samples.first
        if selected && samples.all? { |sample| sample == selected } && selected.slice(*pin.keys) == pin &&
           selected['tree'].to_s.match?(DependencyPatch::COMMIT) && selected['manifest_sha256'].to_s.match?(AssessmentPacket::SHA)
          proof.fetch('pins')[name] = selected
        else
          reasons = samples.filter_map { |sample| sample&.fetch('reason', nil) }
          proof.fetch('rejected_pins')[name] = reasons.empty? ? ['swift_checkout_phase_mismatch'] : reasons.uniq.sort
        end
      end
      proof['gaps'] = (observations.values.flat_map { |check| check.fetch('gaps') } + proof.fetch('rejected_pins').values.flatten).uniq.sort
      proof['state'] = 'complete' if proof['gaps'].empty? && proof['pins'].size == pins.size
      proof
    end

    def read_selection(phase, control, evidence, expected)
      ref = evidence[File.basename(FILE, '.json')]
      return selection(phase, nil, expected) unless ref
      raise Failure, 'Unsafe Swift checkout witness reference' unless ref['file'] == FILE

      path = File.join(control, FILE)
      AssessmentPacket.reference!(path, ref.fetch('sha256'))
      selection(phase, JSON.parse(DependencyPatch.input(path)), expected).merge('witness_sha256' => ref.fetch('sha256'))
    end

    def phase_locks(source, edits)
      path = AssessmentSwiftResolver::LOCK
      before = File.binread(File.join(source.root, path))
      edit = edits.find { |entry| entry['path'] == path }
      { 'baseline' => lock(before), 'candidate' => lock(edit ? edit.fetch('content') : before) }
    end

    def qualification_selections(root, source, edits, qualification)
      expected = phase_locks(source, edits)
      id = qualification.fetch('run_id')
      references = qualification.fetch('evidence_refs').group_by { |entry| entry.fetch('file') }
      raise Failure, 'Invalid Swift checkout qualification reference' unless id.match?(/\A[0-9a-f]{32}\z/) && references.size == expected.size

      store = File.join(root, '.maintenance', 'runs-release-assessment')
      result_file = File.join(store, id + '.result.json')
      AssessmentPacket.reference!(result_file, qualification.fetch('result_sha256'))
      result = JSON.parse(DependencyPatch.input(result_file))
      unless result.values_at('run_id', 'state') == [id, 'checks_passed']
        raise Failure, 'Swift checkout evidence requires a passing native pair'
      end

      expected.to_h do |phase, lock|
        relative = ".maintenance/runs-release-assessment/#{id}/steps/#{phase}-toolchain-mobile/evidence.json"
        rows = references.fetch(relative, [])
        raise Failure, 'Missing or duplicate Swift checkout phase evidence' unless rows.one?

        file = File.join(root, relative)
        AssessmentPacket.reference!(file, rows.first.fetch('sha256'))
        control = File.dirname(file)
        step = result.fetch('steps').select { |entry| entry.values_at('phase', 'check', 'status') == [phase, 'toolchain-mobile', 'passed'] }
        raise Failure, 'Missing or duplicate Swift checkout check result' unless step.one?

        check_file = File.join(control, 'check.json')
        AssessmentPacket.reference!(check_file, step.first.fetch('output_sha256').fetch('check.json'))
        check = JSON.parse(DependencyPatch.input(check_file))
        unless check.values_at('phase', 'status', 'evidence_sha256') == [phase, 'passed', rows.first.fetch('sha256')]
          raise Failure, 'Swift checkout phase evidence differs from the native check receipt'
        end
        [phase, read_selection(phase, control, JSON.parse(DependencyPatch.input(file)), lock)]
      end
    end

    def query_inputs(pins)
      queries = pins.values.map { |pin| { 'commit' => pin.fetch('revision') } }.uniq
      { 'queries' => queries, 'origins' => queries.to_h { |query| [Maintenance.digest(query), ['swift_locked_commit']] } }
    end

    def source_url(pin)
      repo = pin.fetch('repository').delete_prefix('https://github.com/')
      "https://api.github.com/repos/#{repo}/git/commits/#{pin.fetch('revision')}"
    end

    def verify_source(packet, pin, raw_commit: nil)
      data = JSON.parse(packet.fetch('body'))
      unless data.is_a?(Hash) && data['sha'] == pin.fetch('revision') && data['tree'].is_a?(Hash) && data['tree']['sha'] == pin.fetch('tree') &&
             (!raw_commit || data['content_base64'] == Base64.strict_encode64(raw_commit))
        raise Failure, 'swift_official_commit_or_tree_mismatch'
      end

      pin.merge('source_response_sha256' => packet.fetch('response_sha256'))
    rescue JSON::ParserError
      raise Failure, 'swift_official_commit_response_malformed'
    end

    def reserve_sources(http, selections)
      urls = selections.values.flat_map { |phase| phase.fetch('pins').values.map { |pin| source_url(pin) } }.uniq
      cached = http.receipts.filter_map do |receipt|
        receipt['url'] if receipt['request_sha256'] == Maintenance.digest(nil) &&
          receipt.fetch('bytes').between?(1, SOURCE_MAX_BYTES)
      end
      pending = urls - cached
      bytes = pending.size * SOURCE_MAX_BYTES
      http.require_capacity!(requests: pending.size, bytes: bytes) if pending.any?
      { 'state' => pending.empty? ? 'not_required' : 'reserved', 'selected_urls' => urls.size,
        'requests' => pending.size, 'bytes' => bytes }
    end

    def collect_sources(http, selections, max_bytes: nil)
      cached = {}
      selections.transform_values do |phase|
        sources = phase.fetch('pins').transform_values do |pin|
          url = source_url(pin)
          unless cached.key?(url)
            cached[url] = begin
              max_bytes ? http.packet(url, nil, max_bytes: max_bytes) : http.packet(url, nil)
            rescue Failure => error
              error
            end
          end
          response = cached.fetch(url)
          raise response if response.is_a?(Failure)

          verify_source(response, pin).merge('state' => 'verified')
        rescue Failure => error
          pin.merge('state' => 'incomplete', 'reason' => error.message)
        end
        gaps = (phase.fetch('gaps') + sources.values.filter_map { |pin| pin['reason'] }).uniq.sort
        phase.merge('state' => gaps.empty? ? 'complete' : 'incomplete', 'pins' => sources, 'gaps' => gaps)
      end
    end

    def replay_sources(directory, report, selections)
      receipts = report.fetch('provider_evidence').group_by { |receipt| receipt.values_at('url', 'request_sha256') }
      failures = report.fetch('provider_failures').group_by { |failure| failure.values_at('url', 'request_sha256') }
      reader = Struct.new(:read) { def packet(url, payload) = read.call(url, payload) }.new(lambda do |url, payload|
        key = [url, Maintenance.digest(payload)]
        matches = receipts.fetch(key, [])
        raise Failure, (failures[key]&.last&.fetch('reason') || 'swift_source_response_missing') if matches.empty?
        raise Failure, 'swift_source_response_ambiguous' unless matches.one?

        sha = matches.first.fetch('sha256')
        file = File.join(directory, 'evidence', sha + '.body')
        AssessmentPacket.reference!(file, sha)
        { 'response_sha256' => sha, 'body' => File.binread(file) }
      end)
      collect_sources(reader, selections)
    end

    def retryable_advisory_gaps(http, advisories)
      endpoint = 'https://api.osv.dev/v1/querybatch'
      advisories.filter_map do |phase, receipt|
        batches = receipt.fetch('queries').each_slice(100).select { |batch| batch.any? { |query| query.key?('commit') } }
        keys = batches.map { |batch| Maintenance.digest('queries' => batch) }
        successful = http.receipts.filter_map { |entry| entry['request_sha256'] if entry['url'] == endpoint }
        match = http.failures.reverse.find do |failure|
          failure['url'] == endpoint && (keys - successful).include?(failure['request_sha256']) && failure['reason'].match?(RETRYABLE)
        end
        [phase, match['reason']] if match
      end.to_h
    end

    def pause_if_retryable!(http, phases)
      return if phases.empty? || http.requests >= AssessmentPublicationQueue::ASSESSMENT_REQUESTS || !http.remaining_seconds.positive?

      interruption = ProviderInterrupted.new(phases.values.first)
      interruption.phases = phases
      raise interruption
    end
  end
end
