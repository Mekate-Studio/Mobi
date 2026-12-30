# frozen_string_literal: true

require_relative 'assessment_followups'
require_relative 'assessment_publication_queue'
require_relative 'assessment_toolchain_source_impact'

module Maintenance
  # The two phases may use the same Kotlin compiler and exporter even when
  # the selected upgrade is a Swift dependency. Verify each publication once.
  module AssessmentPairedPublishers
    FILE = 'paired-publisher-checkpoint.json'
    VERSION = '2.5.0'
    PHASE = 'candidate'
    QUEUE = AssessmentPublicationQueue
    LIBRARIES = AssessmentCompilerLibraries
    module_function

    def plan(phases, registry)
      return [] unless phases.keys.sort == AssessmentFollowups::PHASES

      targets = AssessmentFollowups::PUBLISHERS.map do |name|
        component = { 'group' => 'org.jetbrains.kotlin', 'name' => name, 'version' => VERSION }
        url = AssessmentCompilerPlugins.artifact_url(component, registry)
        inputs = phases.values.map do |phase|
          matches = phase.dig('library_requirements', 'inputs').to_a.select do |input|
            input['state'] == 'reference_lead' && input.dig('lead', 'url') == url
          end
          matches.first if matches.one? && matches.first.dig('lead', 'component') == component &&
            matches.first.fetch('lead').values_at('extension', 'classifier', 'member') == ['jar', nil, nil]
        end
        return [] if inputs.any?(&:nil?)

        identities = inputs.map { |input| input.fetch('identity').slice('sha256', 'bytes') }.uniq
        return [] unless identities.one?

        identity = identities.first
        AssessmentOwnership.identity!(identity)
        compiler = name == 'kotlin-compiler-embeddable'
        expected = compiler ? LIBRARIES::KOTLIN_COMPILER_JARS[PHASE].fetch('bytes') : LIBRARIES::SWIFT_EXPORTER_JARS[PHASE].fetch('max_bytes')
        return [] unless identity['bytes'] == expected

        requests = compiler ? (expected + AssessmentHTTP::MAX_BYTES - 1) / AssessmentHTTP::MAX_BYTES : 1
        { 'component' => component, 'url' => url, 'identity' => identity, 'input_path' => inputs.last.fetch('path'),
          'requests' => requests, 'method' => compiler ? 'ranges' : 'whole' }
      end
      targets
    end

    def collect(http, phases, now:, max_age:, registry:)
      targets = plan(phases, registry)
      return {} if targets.empty?

      binding = { 'targets' => targets, 'registry' => registry, 'deadline_at' => http.deadline_at.iso8601(6),
        'phase_inputs_sha256' => Maintenance.digest(phases.transform_values { |phase| phase.fetch('library_requirements') }) }
      path = File.join(http.output, FILE)
      checkpoint = read_checkpoint(path, binding)
      done = checkpoint.fetch('completed')
      references = targets.filter_map do |target|
        capture = done[target.fetch('url')]
        reference(http, target, capture, binding, now, max_age) if capture
      end
      pending = targets.reject { |target| done.key?(target.fetch('url')) }
      capacity = AssessmentFollowups.reserve_publishers(http, pending)
      unless %w[reserved not_required].include?(capacity['state'])
        return { 'state' => 'incomplete', 'capacity' => capacity, 'targets' => targets, 'references' => references,
          'gaps' => [capacity.fetch('reason')] }
      end

      # The assessment lease serializes requests. Run this mandatory group
      # immediately after preflight and checkpoint each completed publication.
      pending.each do |target|
        capture = acquire(http, phases, target)
        refs = reference(http, target, capture, binding, Time.now.utc, max_age)
        done[target.fetch('url')] = capture
        RunStore.atomic(path, checkpoint.merge('sha256' => Maintenance.digest(checkpoint)))
        references << refs
      end
      { 'state' => 'complete', 'capacity' => capacity, 'targets' => targets, 'references' => references,
        'gaps' => [], 'proof' => { 'file' => FILE, 'sha256' => Maintenance.file_sha(path) } }
    rescue Failure => error
      raise if error.message.start_with?('paired_publisher_checkpoint', 'paired_publisher_evidence')

      result = { 'state' => 'incomplete', 'capacity' => capacity, 'targets' => targets, 'references' => references || [], 'gaps' => [error.message] }
      result['proof'] = { 'file' => FILE, 'sha256' => Maintenance.file_sha(path) } if path && File.file?(path)
      result
    end

    def verify_recorded!(directory, recorded, report, now:)
      evidence = File.join(directory, 'evidence')
      proof = recorded.fetch('proof')
      raise Failure, 'paired_publisher_evidence_path_changed' unless proof['file'] == FILE

      path = File.join(evidence, FILE)
      AssessmentPacket.reference!(path, proof.fetch('sha256'))
      binding = JSON.parse(QUEUE.read_range_file(path, 256 * 1024)).fetch('binding')
      saved = read_checkpoint(path, binding)
      ledger = AssessmentToolchainSourceImpact.ledger(File.join(evidence, 'provider-budget.json'))
      unless binding.values_at('targets', 'deadline_at') == [recorded.fetch('targets'), ledger.fetch('deadline_at')] &&
             binding['registry'] == (ledger.dig('binding', 'maven_endpoint') || 'https://repo.maven.apache.org/maven2')
        raise Failure, 'paired_publisher_evidence_binding_changed'
      end

      reader = Struct.new(:output, :receipts).new(evidence, report.fetch('provider_evidence'))
      ttl = JSON.parse(File.read(File.join(File.expand_path('../../..', directory), 'maintenance-policy.json'))).fetch('release_evidence_max_age_hours') * 3600
      binding.fetch('targets').each do |target|
        capture = saved.dig('completed', target.fetch('url'))
        raise Failure, 'paired_publisher_evidence_missing' if !capture && recorded['state'] == 'complete'

        reference(reader, target, capture, binding, now, ttl) if capture
      end
    end

    def read_checkpoint(path, binding)
      return { 'binding' => binding, 'completed' => {} } unless File.exist?(path) || File.symlink?(path)

      value = JSON.parse(QUEUE.read_range_file(path, 256 * 1024))
      urls = binding.fetch('targets').map { |target| target.fetch('url') }
      unless value.delete('sha256') == Maintenance.digest(value) && value['binding'] == binding &&
             value.fetch('completed').keys == urls.take(value['completed'].size)
        raise Failure, 'paired_publisher_checkpoint_changed'
      end
      value
    rescue JSON::ParserError, KeyError, TypeError
      raise Failure, 'paired_publisher_checkpoint_malformed'
    end

    def acquire(http, phases, target)
      if target['method'] == 'ranges'
        result = QUEUE.collect_compiler_jar_ranges(http, { PHASE => target }, retain_chunks: true).fetch(PHASE)
        raise Failure, result.fetch('reason') unless result['state'] == 'published_library_bytes_match'

        return result
      end

      url = target.fetch('url')
      inputs = phases.fetch('candidate').dig('library_requirements', 'inputs').select { |input| input.dig('lead', 'url') == url }
      LIBRARIES.reference(http, url, inputs, fetch: ->(request, max) { http.get(request, json: false, max_bytes: max) },
        jar_fallback: target.fetch('identity'), retained_body: true)
    end

    def reference(http, target, capture, binding, now, max_age)
      if target['method'] == 'ranges'
        proof = { 'registry' => binding.fetch('registry'), 'retained_packet_sha256' => Maintenance.digest(binding), 'phases' => { PHASE => capture } }
        proof['sha256'] = Maintenance.digest(proof)
        input = { 'lead' => target.slice('url', 'component').merge('extension' => 'jar'),
          'path' => target.fetch('input_path'), 'identity' => target.fetch('identity') }
        return QUEUE.replay_range_reference(http.output, proof, PHASE, input, now: now, max_age: max_age)
      end

      path = File.join(http.output, target.dig('identity', 'sha256') + '.body')
      receipt = http.receipts.find { |entry| Maintenance.digest(entry) == capture['receipt_sha256'] }
      unless receipt && capture.values_at('url', 'identity', 'authority', 'state') ==
        [target['url'], target['identity'], 'published_artifact_bytes', 'collected'] &&
        receipt.values_at('url', 'sha256', 'bytes', 'request_sha256', 'transport') ==
          [target['url'], *target.fetch('identity').values_at('sha256', 'bytes'), Maintenance.digest(nil), 'https'] &&
        !receipt['redirect'] && receipt['retrieved_at'] == capture['retrieved_at'] &&
        (now - Time.iso8601(receipt.fetch('retrieved_at'))).between?(0, max_age) &&
        File.size(path) == target.dig('identity', 'bytes')
        raise Failure, 'paired_publisher_evidence_changed'
      end

      AssessmentPacket.reference!(path, target.dig('identity', 'sha256'))
      capture
    rescue KeyError, TypeError, ArgumentError, SystemCallError
      raise Failure, 'paired_publisher_evidence_missing_or_malformed'
    end
  end
end
