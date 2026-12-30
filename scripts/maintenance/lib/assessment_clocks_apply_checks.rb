# frozen_string_literal: true

require_relative 'assessment_adoption_preview'
require_relative 'assessment_swift_resolver'

module Maintenance
  module AssessmentClocksApplyChecks
    CHECKS = %w[android-test android-build-debug ios-test ios-build-debug swift-lock-resolution].freeze
    CHECK_SCOPE = 'controlled_clocks_paired_android_ios'
    NATIVE_STORE = 'runs-clocks-approved-native'
    module_function

    def scope!(report, row)
      historical = report.fetch('clocks_historical_native', {})
      qualification = row.fetch('stages').fetch('qualification')
      unless report.dig('selection', 'mode') == 'rotation' && report['state'] == 'incomplete' &&
             report['assessment_prerequisite_complete'] == false &&
             report.dig('coverage', 'adoption_readiness') == 'historical_clocks_upstream_and_paired_checks' &&
             historical.values_at('component', 'patch_sha256') == ['clocks', row.fetch('patch_sha256')] &&
             row.values_at('component', 'baseline') == %w[clocks 1.0.6] && row.dig('release', 'version') == '1.1.1' &&
             qualification.dig('binding', 'adapter') == 'release-assessment-mobile' &&
             row.dig('decision', 'missing_stages') == ['security']
        raise Failure, 'Rehearsal requires the verified historical Clocks pair'
      end

      { 'state' => 'complete', 'adapter' => qualification.dig('binding', 'adapter'), 'check_scope' => CHECK_SCOPE,
        'patch_sha256' => row.fetch('patch_sha256'), 'outside_scope' => ['live_advisory_reassessment'] }
    end

    def phase(root, phase, manifest, refs, endpoints, store:, source:)
      matching = refs.select { |ref| ref.fetch('file').end_with?("/#{phase}-toolchain-mobile/evidence.json") }
      raise Failure, 'Clocks phase receipt missing or ambiguous' unless matching.one?

      ref = matching.first
      pattern = %r{\A\.maintenance/#{Regexp.escape(store)}/[0-9a-f]{32}/steps/#{phase}-toolchain-mobile/evidence\.json\z}
      raise Failure, 'Unsafe Clocks phase receipt path' unless ref.fetch('file').match?(pattern)

      file = File.join(root, ref.fetch('file'))
      logs = read_receipt(file, ref.fetch('sha256'))
      selected = logs.fetch('commands').select { |command| CHECKS.include?(command['check']) }
      source_sha = Maintenance.digest(manifest)
      unless logs.values_at('phase', 'adoption_authorized') == [phase, false] &&
             selected.map { |command| command.fetch('check') }.sort == CHECKS.sort &&
             selected.all? { |command| command.values_at('exit', 'classification') == [0, 'passed'] } &&
             logs.dig('assessment_source_index', 'source_sha256') == source_sha
        raise Failure, 'Clocks paired native receipts do not match the rehearsal phase source'
      end

      selected.each do |command|
        log = command.fetch('log')
        raise Failure, 'Unsafe Clocks check log path' unless log.match?(/\A[a-z][a-z0-9-]*\.log\z/)

        AssessmentPacket.reference!(File.join(File.dirname(file), log), command.fetch('sha256'))
      end
      lock_ref = logs.fetch('swift-locked-input')
      raise Failure, 'Unsafe Clocks lock receipt' unless lock_ref['file'] == 'swift-locked-input.json'

      lock = read_receipt(File.join(File.dirname(file), lock_ref.fetch('file')), lock_ref.fetch('sha256'))
      endpoint = endpoints.fetch(phase)
      manifest_path, lock_path = AssessmentAdoptionPreview::CLOCKS_FILES
      unless lock.values_at('phase', 'identity', 'version', 'checkout_revision', 'lock_sha256') ==
             [phase, 'swift-clocks', *endpoint.values_at('version', 'revision', 'lock_sha256')] &&
             lock.fetch('pins').size == endpoint.fetch('pin_count') &&
             manifest.fetch(manifest_path).fetch('sha256') == endpoint.fetch('mobi_manifest_sha256') &&
             manifest.fetch(lock_path).fetch('sha256') == endpoint.fetch('lock_sha256')
        raise Failure, 'Clocks manifest or lock differs from the native phase receipt'
      end
      { 'state' => 'passed', 'source' => source, 'phase' => phase, 'receipt' => ref, 'source_sha256' => source_sha,
        'lock_sha256' => lock.fetch('lock_sha256'), 'lock_pins' => lock.fetch('pins').size,
        'runtime' => logs.dig('environment', 'simulator_runtime'), 'commands' => selected.map { |command| command.slice('check', 'sha256') } }
    end

    def read_receipt(file, sha)
      AssessmentPacket.reference!(file, sha)
      bytes = File.binread(file)
      raise Failure, 'Clocks phase evidence changed while reading' unless Digest::SHA256.hexdigest(bytes) == sha

      JSON.parse(bytes)
    end

    def resolver!(directory, report, relocated = nil)
      reference = report.fetch('swift_resolver_input')
      original_path = File.join(directory, AssessmentSwiftResolver::FILE)
      original = read_receipt(original_path, reference.fetch('sha256'))
      return [original_path, reference.fetch('sha256')] unless relocated

      bytes = DependencyPatch.input(relocated)
      replacement = JSON.parse(bytes)
      mirrors = replacement.fetch('mirrors')
      unless replacement.except('mirrors') == original.except('mirrors') &&
             mirrors.keys.sort == original.fetch('mirrors').keys.sort &&
             mirrors.values.all? { |path| Pathname.new(path).absolute? && File.realpath(path) == path && File.directory?(path) }
        raise Failure, 'Relocated Swift resolver must preserve the exact mirror identities and archive'
      end

      [relocated, Digest::SHA256.hexdigest(bytes)]
    end
  end
end
