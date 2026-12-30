# frozen_string_literal: true

require_relative 'assessment_security'
require_relative 'assessment_classpath_replay'

module Maintenance
  # A high-severity advisory remains visible even when the candidate selects
  # the same affected build inputs in the same measured scope.
  module AssessmentExposure
    PHASES = %w[baseline candidate].freeze
    GRADLE_EXTRACTION = %r{\A(Library/Caches/JetBrains/Kotlin/extract\.cache/[0-9a-f]+-gradle-[0-9.]+-bin\.zip)\.[0-9a-f]+\.d/}
    module_function

    def review(source, directory, row, patch, files:, retained:)
      security = row.dig('stages', 'security')
      return unless security['state'] == 'complete' && security.fetch('blocking_findings', []).any?

      scoped_patch = swift_dependency_patch?(source, row, patch)
      native = row.dig('stages', 'qualification', 'run_id')
      raise Failure, 'exposure_native_run_unbound' unless RunStore::ID.match?(native.to_s)

      phases = PHASES.to_h do |phase|
        previous = security.fetch('advisories').fetch(phase)
        provenance = security.fetch('provenance').fetch(phase)
        unless previous['advisory_state'] == 'complete' &&
          AssessmentSecurity.complete_selected_scope?(previous, provenance.fetch('observed_owner_inputs'))
          raise Failure, 'exposure_selected_scope_incomplete'
        end
        unless retained
          captured = AssessmentClasspathReplay.native_json(directory, "native/#{native}/assessment-advisories-#{phase}.json", files)
          fields = %w[advisory_state queries_sha256 findings]
          unless captured.values_at(*fields) == previous.values_at(*fields)
            raise Failure, 'exposure_advisory_capture_changed'
          end
        end

        prefix = "native/#{native}/steps/#{phase}-toolchain-mobile/"
        capture = %w[assessment-provenance native-resources check evidence debug-products].to_h do |name|
          [name, AssessmentClasspathReplay.native_json(directory, prefix + name + '.json', files)]
        end
        [phase, phase_scope(capture, prefix, files, phase)]
      end
      classify(security, phases, swift_patch: scoped_patch, retained: retained)
    rescue ArgumentError, KeyError, TypeError, Failure, SystemCallError
      { 'state' => 'incomplete', 'blockers' => ['security_exposure_evidence_unavailable'], 'retained' => retained }
    end

    def swift_dependency_patch?(source, row, patch)
      identity = ReleaseWatch::SWIFT_PACKAGES[row['component']]
      return false unless identity && row['members'].nil?

      require_relative 'dependency_patch'
      locks = AssessmentSwiftProvider.phase_locks(source, patch)
      lock = patch.find { |edit| edit['path'] == DependencySources::SWIFT_LOCK }
      pin = locks.fetch('candidate').fetch('pins').fetch(identity)
      expected = DependencyPatch.assessed_swift(source, identity, row.fetch('baseline'), row.dig('release', 'version'),
        pin.fetch('revision'), lock.fetch('content'))
      expected == patch
    rescue KeyError, Failure, NoMethodError
      false
    end

    def phase_scope(capture, prefix, files, phase)
      check = capture.fetch('check')
      evidence = capture.fetch('evidence')
      captured = %w[assessment-provenance debug-products].all? do |item|
        name = item + '.json'
        evidence.fetch(item).values_at('file', 'sha256') == [name, files.fetch(prefix + name)]
      end
      unless check.values_at('check', 'phase', 'status', 'evidence_sha256') ==
        ['toolchain-mobile', phase, 'passed', files.fetch(prefix + 'evidence.json')] && captured
        raise Failure, 'exposure_capture_unbound'
      end

      provenance = capture.fetch('assessment-provenance')
      owners = provenance.fetch('owner_inputs')
      selected = provenance.fetch('selected_artifact_bindings')
      scopes = selected.fetch('scopes')
      archives = selected.fetch('archives').select { |row| row.fetch('selection_observed') }.map do |archive|
        references = archive.fetch('selected_references').map do |ref|
          configuration = scopes.fetch(ref.fetch('scope_id')).slice('project', 'owner', 'configuration', 'attributes')
          component = ref.fetch('component')
          component = component.slice('kind') if component['kind'] == 'opaque'
          [configuration, component, ref.fetch('variant'), ref.fetch('name')]
        end
        [archive.fetch('scope'), archive.fetch('path').sub(GRADLE_EXTRACTION, '\\1.d/'), archive.fetch('identity'),
          archive.fetch('components'), references.uniq.sort_by { |row| Maintenance.digest(row) }]
      end
      calls = owners.fetch('invocations').map do |call|
        call.slice('module', 'platform', 'producer', 'version', 'plugins', 'library_inputs', 'input_controls', 'input_errors', 'input_gaps')
      end
      host = capture.fetch('native-resources')
      products = capture.fetch('debug-products')
      apks = products.select { |path, _| path.end_with?('.apk') }
      ios = products.select { |path, _| path.include?('/Debug-iphonesimulator/ios-app.app/') }
      commands = evidence.fetch('commands').map { |command| command.values_at('check', 'exit', 'classification') }
      required = %w[android-test android-build-debug ios-test ios-build-debug]
      if archives.empty? || calls.empty? || owners['complete_target_graph'] != true ||
        calls.any? { |call| call.values_at('input_errors', 'input_gaps') != [[], []] } ||
        apks.empty? || ios.empty? || (required - commands.select { |_, status, _| status == 0 }.map(&:first)).any?
        raise Failure, 'exposure_selected_inputs_unavailable'
      end
      { 'selected_archive_count' => archives.size, 'archive_scope_sha256' => Maintenance.digest(archives.sort_by { |row| Maintenance.digest(row) }),
        'compiler_scope_sha256' => Maintenance.digest(calls.sort_by { |row| Maintenance.digest(row) }),
        'build_settings_sha256' => Maintenance.digest(owners.values_at('toolchain_version', 'compiler_version', 'effective_settings')),
        'host_scope_sha256' => Maintenance.digest(host.values_at('host', 'java_home', 'developer_dir', 'simulator', 'runtime', 'device_type')),
        'build_execution_sha256' => Maintenance.digest([commands, evidence.values_at('profile', 'target_policy', 'environment', 'coverage')]),
        'android_debug_apks_sha256' => Maintenance.digest(apks),
        'ios_simulator_jvm_archive_files' => ios.keys.count { |path| path.end_with?('.jar', '.aar', '.dex') } }
    end

    def classify(security, phases, swift_patch:, retained:)
      baseline, candidate = PHASES.map { |phase| security.fetch('advisories').fetch(phase) }
      earlier = baseline.fetch('findings').to_h { |finding| [finding.fetch('id'), finding] }
      after = candidate.fetch('findings').to_h { |finding| [finding.fetch('id'), finding] }
      observed_delta = security.fetch('advisory_query_comparison')
      graphs = security.fetch('module_graphs').values_at(*PHASES)
      paired = baseline['advisory_state'] == 'complete' && candidate['advisory_state'] == 'complete' &&
        observed_delta['state'] == 'complete' && graphs.all? { |sha| AssessmentPacket::SHA.match?(sha.to_s) } &&
        PHASES.all? { |phase| phases.fetch(phase).fetch('selected_archive_count').positive? }
      scope_changes = phases.fetch('baseline').keys.select { |key| phases.fetch('baseline')[key] != phases.fetch('candidate')[key] }
      if graphs.uniq.size != 1
        scope_changes << 'resolved_module_graph'
      end
      scope_changes << 'change_outside_swift_dependency_patch' unless swift_patch
      findings = security.fetch('blocking_findings').map do |finding|
        id, severity, queries = finding.values_at('id', 'severity', 'queries')
        previous = earlier[id]
        same_binding = previous && previous['severity'] == severity && previous.fetch('queries').tally == queries.tally
        maven = queries.any? && queries.all? { |query| query.dig('package', 'ecosystem') == 'Maven' }
        disposition = if !paired || finding != after[id] || severity == 'unknown'
                        'exposure_unproven'
                      elsif !previous || !same_binding
                        'new_or_changed_advisory'
                      elsif swift_patch && maven && scope_changes.empty? && phases.fetch('candidate')['ios_simulator_jvm_archive_files'] == 0
                        'inherited_in_measured_scope'
                      else
                        'exposure_changed_or_unproven'
                      end
        { 'id' => id, 'severity' => severity, 'disposition' => disposition }
      end
      blockers = findings.reject { |finding| finding['disposition'] == 'inherited_in_measured_scope' }
      { 'state' => paired && blockers.empty? ? 'reviewable' : 'blocked',
        'blockers' => blockers.map { |finding| finding.fetch('id') },
        'findings' => findings, 'scope_changes' => scope_changes.sort, 'phases' => phases,
        'scope' => 'paired_local_android_ios_tests_and_debug_builds', 'retained' => retained,
        'maintainer_approval_required' => true }
    end

    def blocking?(security)
      return true unless security && security['blocking_findings'].is_a?(Array)
      return false if security['blocking_findings'].empty?

      exposure = security.fetch('exposure_review', {})
      return true unless exposure.values_at('state', 'blockers', 'maintainer_approval_required') == ['reviewable', [], true]

      visible = security.fetch('blocking_findings').map { |finding| finding.values_at('id', 'severity') }
      inherited = exposure.fetch('findings').select { |finding| finding['disposition'] == 'inherited_in_measured_scope' }
      inherited.map { |finding| finding.values_at('id', 'severity') } != visible
    end
  end
end
