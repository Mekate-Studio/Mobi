# frozen_string_literal: true

require_relative 'assessment_gradle_accessor_scope'
require_relative 'assessment_ownership'

module Maintenance
  # A disposition is evidence for the named operation. Blocking findings
  # remain in the security stage for a maintainer's decision.
  module AssessmentExclusionChecks
    FILE = 'exclusion-check-inputs'
    SCANNER = File.expand_path('../assessment_embedded_classes.py', __dir__)
    SCOPE = 'owned_local_android_debug'
    MAX_CARRIERS = 12
    MAX_CAPTURE_BYTES = 2 * 1024 * 1024
    GRADLE_PATHS = AssessmentFollowups::GRADLE_ACCESSORS.zip(%w[catalog_path_observed precompiled_path_observed]).to_h.freeze
    LOG4J_PATHS = {
      'GHSA-2qrg-x229-3v8q' => %r{/(?:SocketServer|SocketNode)(?:\$[^/]+)?\.class\z},
      'GHSA-65fg-84f6-3jq3' => %r{/JDBCAppender(?:\$[^/]+)?\.class\z},
      'GHSA-f7vh-qwp3-x37m' => %r{/chainsaw/},
      'GHSA-fp5r-v3w9-4333' => %r{/JMSAppender(?:\$[^/]+)?\.class\z},
      'GHSA-vp98-w2p3-mv35' => %r{/SocketAppender(?:\$[^/]+)?\.class\z},
      'GHSA-w9p3-5cr8-m3jj' => %r{/JMSSink(?:\$[^/]+)?\.class\z}
    }.freeze
    EPOLL = 'GHSA-rwm7-x88c-3g2p'
    LOG4J_CLASS = %r{\A(?:META-INF/versions/[0-9]+/)?org/apache/log4j/[A-Za-z0-9_$.+@/-]+\.class\z}
    module_function

    def rule(finding)
      case finding.fetch('id')
      when *GRADLE_PATHS.keys
        ['delegated_gradle_accessors', 'org.gradle:gradle-core', DelegatedKotlin::VERSION]
      when *LOG4J_PATHS.keys
        ['selected_log4j_carriers', 'log4j:log4j', '1.2.17']
      when EPOLL
        ['local_host_platform', 'io.netty:netty-transport-classes-epoll', '4.2.9.Final']
      end
    end

    def plans(findings)
      findings.filter_map do |finding|
        check, coordinate, version = rule(finding)
        next unless check

        packet = { 'id' => finding.fetch('id'), 'severity' => finding.fetch('severity'), 'check' => check }
        expected = [{ 'package' => { 'ecosystem' => 'Maven', 'name' => coordinate }, 'version' => version }]
        packet.merge('reviewed_coordinate' => finding.fetch('queries') == expected)
      end.sort_by { |finding| finding.fetch('id') }
    end

    def selected_carriers(provenance)
      selection = provenance.fetch('selected_artifact_bindings')
      return [] unless selection.fetch('scopes').any?

      archives = provenance.fetch('archives').to_h { |archive| [archive.values_at('scope', 'path'), archive] }
      carriers = selection.fetch('archives').filter_map do |row|
        next unless row.fetch('selection_observed')

        archive = archives.fetch(row.values_at('scope', 'path'))
        components = row.fetch('components') + archive.fetch('metadata').map { |claim| claim.fetch('component') }
        next unless File.basename(row.fetch('path')).match?(/\A(?:intellij-core-|(?:instrumented-)?log4j-).*\.jar\z/) ||
                    components.any? { |component| component['group'] == 'log4j' || component['name'].start_with?('log4j-') }

        row.slice('scope', 'path', 'identity')
      end
      carriers.group_by { |row| row.fetch('identity') }.values.map { |rows| rows.min_by { |row| row.values_at('scope', 'path') } }
        .sort_by { |row| row.values_at('scope', 'path') }
    end

    def capture(phase, provenance, platform:, debug_passed:, &archive_path)
      carriers = selected_carriers(provenance)
      receipt = { 'phase' => phase, 'scope' => SCOPE, 'platform' => platform, 'android_debug_passed' => debug_passed,
        'carrier_plan_sha256' => Maintenance.digest(carriers), 'carriers' => [] }
      return receipt unless debug_passed && carriers.size.between?(1, MAX_CARRIERS)

      receipt['carriers'] = carriers.filter_map do |carrier|
        path = archive_path.call(carrier)
        identity = carrier.fetch('identity')
        AssessmentOwnership.identity!(identity)
        body, _, status = Open3.capture3('/usr/bin/python3', SCANNER, '--log4j-classes', path, identity.fetch('sha256'), identity.fetch('bytes').to_s)
        raise Failure, 'selected_log4j_class_index_unavailable' unless status.success? && body.bytesize <= MAX_CAPTURE_BYTES

        carrier.merge('classes' => JSON.parse(body))
      rescue Failure, SystemCallError, JSON::ParserError
        nil
      end
      receipt
    end

    def capture_matches?(capture, phase, provenance)
      return false unless capture&.values_at('phase', 'scope', 'android_debug_passed') == [phase, SCOPE, true] && provenance

      carriers = selected_carriers(provenance)
      carriers.size <= MAX_CARRIERS && capture['carrier_plan_sha256'] == Maintenance.digest(carriers) &&
        capture.fetch('carriers').map { |entry| entry.except('classes') } == carriers &&
        capture.fetch('carriers').all? do |entry|
          classes = entry.fetch('classes')
          classes.is_a?(Array) && classes == classes.uniq.sort && classes.all? { |name| name.is_a?(String) && name.match?(LOG4J_CLASS) }
        end
    end

    def disposition(plan, phase, inputs, gradle)
      return 'needs_evidence' unless plan.fetch('reviewed_coordinate')

      id = plan.fetch('id')
      case plan.fetch('check')
      when 'delegated_gradle_accessors'
        observed = gradle&.dig('phases', phase, GRADLE_PATHS.fetch(id))
        return 'contradicted' if observed == true
        return 'supported_for_review' if observed == false
      when 'selected_log4j_carriers'
        capture, provenance = inputs.values_at('capture', 'provenance')
        if capture_matches?(capture, phase, provenance) && capture.fetch('carriers').any?
          present = capture.fetch('carriers').any? { |carrier| carrier.fetch('classes').any? { |name| name.match?(LOG4J_PATHS.fetch(id)) } }
          return present ? 'contradicted' : 'supported_for_review'
        end
      when 'local_host_platform'
        capture = inputs['capture']
        if capture&.values_at('phase', 'scope', 'android_debug_passed') == [phase, SCOPE, true]
          return 'supported_for_review' if capture['platform'] == 'Darwin'
          return 'contradicted' if capture['platform'] == 'Linux'
        end
      end
      'needs_evidence'
    end

    def evaluate(plans, phases, gradle)
      plans.map do |plan|
        results = AssessmentFollowups::PHASES.to_h do |phase|
          [phase, disposition(plan, phase, phases.fetch(phase, {}), gradle)]
        end
        overall = if results.value?('contradicted') then 'contradicted'
                  elsif results.values.all? { |value| value == 'supported_for_review' } then 'supported_for_review'
                  else 'needs_evidence'
                  end
        plan.merge('disposition' => overall, 'phases' => results, 'scope' => SCOPE, 'approved' => false)
      end
    end

    def phase_inputs(directory, row)
      native = row.dig('stages', 'qualification', 'run_id')
      return {} unless RunStore::ID.match?(native.to_s) && row.dig('stages', 'qualification', 'state') == 'complete'

      files = row.dig('stages', 'evidence', 'files') || {}
      AssessmentFollowups::PHASES.to_h do |phase|
        prefix = "native/#{native}/steps/#{phase}-toolchain-mobile/"
        capture = read_bound(directory, files, prefix + FILE + '.json', MAX_CAPTURE_BYTES)
        if capture
          evidence = read_bound(directory, files, prefix + 'evidence.json', MAX_CAPTURE_BYTES)
          unless evidence&.dig(FILE, 'sha256') == files[prefix + FILE + '.json'] &&
                 evidence.dig('assessment-provenance', 'sha256') == files[prefix + 'assessment-provenance.json'] &&
                 evidence.fetch('commands').any? { |job| job.values_at('check', 'classification', 'exit') == ['android-build-debug', 'passed', 0] }
            raise Failure, 'Exclusion inputs differ from the qualified Android evidence'
          end
          provenance = read_bound(directory, files, prefix + 'assessment-provenance.json', AssessmentOwnership::MAX_BYTES)
        end
        [phase, { 'capture' => capture, 'provenance' => provenance }]
      end
    end

    def read_bound(directory, files, relative, limit)
      return unless (sha = files[relative])

      path = File.join(directory, relative)
      raise Failure, 'Unsafe exclusion evidence reference' unless File.realpath(File.dirname(path)) == File.dirname(path) && File.size(path) <= limit

      AssessmentPacket.reference!(path, sha)
      JSON.parse(File.read(path))
    end
  end
end
