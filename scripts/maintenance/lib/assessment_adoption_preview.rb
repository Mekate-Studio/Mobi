# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'assessment_exposure'

module Maintenance
  module AssessmentAdoptionPreview
    MAX_DECISION_BYTES = 64 * 1024
    MAX_DIFF_INPUT_BYTES = 16 * 1024 * 1024
    REQUIRED_STAGES = %w[upstream impact constraints qualification security cleanup evidence].freeze
    LIVE_SELECTIONS = %w[rotation component exact_version coupled_set].freeze
    LIVE_TRANSPORTS = %w[https git_ls_remote_tags].freeze
    REHEARSAL_INPUTS = %w[actions_fixture maven_fixture rotation_fixture swift_security_fixture
      controlled_apply clocks_historical_native].freeze
    CLOCKS_FILES = %w[ios-app/Dependencies/Package.swift
      ios-app/module.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved].freeze
    module_function

    def preview(root, report_path, decision_path = nil, rehearsal: false, retained_clocks: false, apply_rehearsal: false,
                apply: false, live_gate: false, swift_resolver_input: nil, clock: -> { Time.now.utc })
      if apply && (!apply_rehearsal || !decision_path)
        raise Failure, 'Apply rehearsal requires a separate exact-packet approval'
      end

      if live_gate && (rehearsal || retained_clocks || apply_rehearsal || apply)
        raise Failure, 'Live apply eligibility requires maintainer preview mode'
      end

      if swift_resolver_input
        unless retained_clocks && apply_rehearsal
          raise Failure, 'A relocated Swift resolver input requires the controlled Clocks apply mode'
        end
        swift_resolver_input = File.expand_path(swift_resolver_input, root)
      end

      if retained_clocks
        report_path = File.expand_path(report_path, root)
        root = packet_owner(root, report_path)
        rehearsal = true
      end
      source = Source.new(root)
      root = source.root
      report, path, packet_sha = AssessmentPacket.read(root, report_path)
      row = candidate!(report, path)
      if apply_rehearsal
        require_relative 'assessment_controlled_apply'
        mode = AssessmentControlledApply::MODE
      else
        mode = retained_clocks ? 'retained_clocks_rehearsal' : (rehearsal ? 'controlled_rehearsal' : 'maintainer_review')
      end
      decision = row.fetch('decision')
      if live_gate && report.dig('selection', 'mode') == 'retained_selected_archive_replay' &&
        row.dig('stages', 'security', 'exposure_review', 'retained') == true
        raise Failure, 'Retained exposure review requires an official candidate packet before approval' if decision_path

        verify!(root, path, packet_sha, clock.call)
        if AssessmentExposure.blocking?(row.dig('stages', 'security')) || decision['recommendation'] != 'propose'
          return review_status(report, row, mode, 'deferred', 'packet_verified')
        end
        return review_status(report, row, mode, 'security_review_required', 'packet_verified').merge(
          'live_apply_eligibility' => 'official_candidate_packet_required')
      end
      if decision['recommendation'] == 'defer'
        raise Failure, "Adoption blocked by assessment deferral (#{decision.fetch('reason')})" if decision_path

        return review_status(report, row, mode, 'deferred', 'seal_checked')
      end
      live_packet_scope!(report, row) if live_gate
      identity = binding(report, row)
      if swift_resolver_input
        require_relative 'assessment_clocks_apply_checks'
        _, resolver_sha = AssessmentClocksApplyChecks.resolver!(File.dirname(path), report, swift_resolver_input)
        identity = identity.merge('swift_resolver_sha256' => resolver_sha)
      end
      unless decision_path
        verify!(root, path, packet_sha, clock.call)
        scope = readiness!(report, row, rehearsal: rehearsal, retained_clocks: retained_clocks, apply_rehearsal: apply_rehearsal, live_gate: live_gate)
        verify_live_qualification!(root, row) if live_gate
        if apply_rehearsal
          return review_status(report, row, mode, 'approval_required', 'packet_verified').merge(
            'binding' => identity, 'controlled_scope' => scope)
        end
        status = review_status(report, row, mode, 'approval_required', 'packet_verified')
        return live_gate ? status.merge('live_apply_eligibility' => 'preview_approval_required') : status
      end

      decision_path = File.expand_path(decision_path, root)
      decision_sha = review!(decision_path, mode, identity, report, clock.call) unless apply
      verify!(root, path, packet_sha, clock.call)
      scope = readiness!(report, row, rehearsal: rehearsal, retained_clocks: retained_clocks, apply_rehearsal: apply_rehearsal, live_gate: live_gate)
      verify_live_qualification!(root, row) if live_gate
      patch = AssessmentPacket.candidate_patch!(source, File.dirname(path), row)
      if retained_clocks && patch.map { |edit| edit.fetch('path') } != CLOCKS_FILES
        raise Failure, 'Clocks rehearsal requires the exact manifest and Xcode lockfile edits'
      end
      diff = render_diff(source, patch)
      diff_sha = Digest::SHA256.hexdigest(diff)
      apply_binding = identity.merge('diff_sha256' => diff_sha) if apply_rehearsal || live_gate
      decision_sha = review!(decision_path, mode, apply_binding, report, clock.call, apply: true) if apply
      verify!(root, path, packet_sha, clock.call)
      verify_live_qualification!(root, row) if live_gate
      AssessmentPacket.reference!(decision_path, decision_sha)
      AssessmentPacket.reference!(swift_resolver_input, resolver_sha) if swift_resolver_input

      output = { 'schema' => 1, 'state' => 'dry_run_ready', 'mode' => mode, 'binding' => identity,
        'review_sha256' => decision_sha, 'assessment_state' => report.fetch('state'),
        'diff' => diff, 'diff_sha256' => diff_sha,
        'files' => patch.map { |edit| edit.slice('path', 'before_sha256', 'after_sha256') },
        'draft_pr' => draft(report, row, rehearsal || apply_rehearsal, retained_clocks: retained_clocks),
        'adoption_authorized' => false, 'pr_creation_authorized' => false, 'retirement_authorized' => false }
      if live_gate
        output.merge!('state' => 'live_apply_eligible', 'apply_binding' => apply_binding, 'apply_approval_required' => true)
      elsif apply_rehearsal
        output.merge!('apply_binding' => apply_binding, 'controlled_scope' => scope)
      end
      output
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError, ArgumentError, Errno::ENOENT
      raise Failure, 'Malformed assessment preview input'
    end

    def packet_owner(root, report_path)
      path = File.expand_path(report_path, root)
      unless path.match?(%r{/\.maintenance/release-assessments/[0-9a-f]{32}/report\.json\z}) && File.file?(path) && File.realpath(path) == path
        raise Failure, 'Expected an owned local assessment report'
      end

      File.expand_path('../../../..', path)
    end

    def review_status(report, row, mode, state, verification)
      status = { 'schema' => 1, 'state' => state, 'mode' => mode, 'binding' => binding(report, row),
        'assessment_state' => report.fetch('state'), 'decision' => row.fetch('decision').slice('recommendation', 'reason'),
        'verification' => verification }.merge(report.slice('adoption_authorized', 'pr_creation_authorized', 'retirement_authorized'))
      if (exposure = row.dig('stages', 'security', 'exposure_review'))
        status['exposure_review'] = exposure.slice('state', 'scope', 'blockers', 'maintainer_approval_required')
        status['exposure_review']['findings'] = Array(exposure['findings']).group_by { |finding| finding.fetch('disposition') }
          .transform_values { |findings| findings.map { |finding| finding.fetch('severity') }.tally }
      end
      status
    end

    def candidate!(report, path)
      rows = report.fetch('assessments').select { |row| row['assessment_started'] }
      unless report['operation_state'] == 'assessment_packet_recorded' &&
             report['run_id'] == File.basename(File.dirname(path)) &&
             rows.one? && rows.first['patch_sha256'].to_s.match?(AssessmentPacket::SHA)
        raise Failure, 'Preview requires one recorded candidate and its exact patch'
      end

      rows.first
    end

    def binding(report, row)
      report.slice('run_id', 'packet_sha256', 'source_sha256', 'git', 'policy_sha256')
        .merge('patch_sha256' => row.fetch('patch_sha256'),
          'scope' => row.slice('component', 'coordinate', 'baseline', 'members').merge(
            'candidate' => row.fetch('release').fetch('version')))
    end

    def review!(path, mode, identity, report, now, apply: false)
      unless File.file?(path) && File.realpath(path) == path && File.size(path).between?(1, MAX_DECISION_BYTES)
        raise Failure, 'Review decision must be a small regular file'
      end

      bytes = File.binread(path)
      record = JSON.parse(bytes)
      kind, action = apply ? %w[release_adoption_apply_decision approve_apply] : %w[release_adoption_preview_decision approve_preview]
      unless record.is_a?(Hash) && record.keys.sort == %w[binding decision kind mode reviewed_at reviewer schema] &&
             record.values_at('schema', 'kind', 'decision', 'mode') == [1, kind, action, mode] &&
             record['reviewer'].is_a?(String) && record['reviewer'].match?(/\A[^[:cntrl:]]{1,100}\z/) && !record['reviewer'].strip.empty?
        raise Failure, "Review decision does not approve this #{apply ? 'apply' : 'preview'} mode"
      end
      unless record['binding'] == identity
        detail = apply ? 'packet, patch, diff, or scope' : 'packet, patch, or scope'
        raise Failure, "Review decision is for a different #{detail}"
      end

      reviewed = Time.iso8601(record.fetch('reviewed_at'))
      evidence_times = report.fetch('provider_evidence').map { |receipt| Time.iso8601(receipt.fetch('retrieved_at')) }
      earliest = ([Time.iso8601(report.fetch('created_at'))] + evidence_times).max
      raise Failure, 'Review decision timestamp does not match the assessment evidence' unless reviewed.between?(earliest, now)

      Digest::SHA256.hexdigest(bytes)
    end

    def verify!(root, path, packet_sha, now)
      verified = AssessmentPacket.verify(root, path, now: now)
      unless verified['state'] == 'packet_verified' && verified['packet_sha256'] == packet_sha
        raise Failure, "Assessment does not verify for preview (#{verified.fetch('reasons').join(', ')})"
      end
    end

    def live_packet_scope!(report, row)
      coverage = report.fetch('coverage', {})
      transport = report.fetch('provider_evidence').map { |receipt| receipt.fetch('transport') }.uniq
      qualification = row.fetch('stages').fetch('qualification', {})
      steps = Array(qualification['evidence_refs']).map { |ref| File.basename(File.dirname(ref.fetch('file'))) }.sort
      unless LIVE_SELECTIONS.include?(report.dig('selection', 'mode')) &&
             coverage.values_at('catalog_source', 'adoption_readiness') ==
               %w[official_github_releases_tags_and_selected_maven_metadata per_candidate_exact_packet_only] &&
             coverage['live_provider_requests'] != 0 && (report.keys & REHEARSAL_INPUTS).empty? &&
             transport.include?('https') && (transport - LIVE_TRANSPORTS).empty? &&
             qualification.dig('binding', 'adapter') == 'release-assessment-mobile' &&
             steps == %w[baseline-toolchain-mobile candidate-toolchain-mobile]
        raise Failure, 'Live apply eligibility requires an official candidate packet and paired mobile qualification'
      end
    end

    def verify_live_qualification!(root, row)
      qualification = row.fetch('stages').fetch('qualification')
      run_id = qualification.fetch('run_id')
      prefix = ".maintenance/runs-release-assessment/#{run_id}"
      file = File.join(root, prefix + '.result.json')
      AssessmentPacket.reference!(file, qualification.fetch('result_sha256'))
      result = JSON.parse(File.read(file))
      steps = result.fetch('steps')
      unless result.values_at('run_id', 'state', 'binding', 'adoption_authorized') ==
             [run_id, 'checks_passed', qualification.fetch('binding'), false] &&
             steps.map { |step| step.fetch('phase') } == %w[baseline candidate]
        raise Failure, 'Live apply qualification result differs from the exact paired assessment'
      end

      refs = qualification.fetch('evidence_refs').to_h { |ref| [ref.fetch('file'), ref.fetch('sha256')] }
      steps.to_h do |step|
        phase = step.fetch('phase')
        check = step.fetch('check')
        unless check.match?(/\A[a-z][a-z0-9-]*\z/) && step.fetch('status') == 'passed'
          raise Failure, 'Live apply requires both qualification checks to pass'
        end

        directory = "#{prefix}/steps/#{phase}-#{check}"
        receipt_path = File.join(root, directory, 'check.json')
        AssessmentPacket.reference!(receipt_path, step.dig('output_sha256', 'check.json'))
        receipt = JSON.parse(File.read(receipt_path))
        evidence_file = File.join(directory, 'evidence.json')
        evidence_sha = refs.fetch(evidence_file)
        if receipt.values_at('phase', 'check', 'status', 'evidence_sha256') != [phase, check, 'passed', evidence_sha]
          raise Failure, 'Live apply qualification receipt differs from the exact paired assessment'
        end
        AssessmentPacket.reference!(File.join(root, evidence_file), evidence_sha)
        [phase, { 'state' => 'passed', 'native_run_id' => run_id, 'check_file' => File.join(directory, 'check.json'),
          'check_sha256' => step.dig('output_sha256', 'check.json'), 'evidence_file' => evidence_file, 'evidence_sha256' => evidence_sha }]
      end
    end

    def readiness!(report, row, rehearsal:, retained_clocks: false, apply_rehearsal: false, live_gate: false)
      stages = row.fetch('stages')
      qualification = stages.fetch('qualification')
      phases = qualification.fetch('evidence_refs').map { |ref| ref.fetch('file')[%r{/steps/(baseline|candidate)-}, 1] }
      unless stages.fetch('cleanup')['state'] == 'complete' && stages.fetch('evidence')['state'] == 'complete' &&
             qualification.values_at('state', 'executor_state', 'baseline', 'candidate') == %w[complete checks_passed passed passed] &&
             phases.compact.sort == %w[baseline candidate] && phases.size == 2 &&
             qualification['run_id'].to_s.match?(/\A[0-9a-f]{32}\z/) &&
             qualification.fetch('binding').values_at('source_sha256', 'git', 'patch_sha256') ==
               [report['source_sha256'], report['git'], row['patch_sha256']]
        raise Failure, 'Preview requires a passing, exact paired qualification and completed cleanup'
      end

      controlled = report['maven_fixture'] && report.dig('selection', 'mode') == 'controlled_maven' &&
        report.dig('coverage', 'adoption_readiness') == 'controlled_evidence_only'
      if retained_clocks
        require_relative 'assessment_clocks_apply_checks'
        AssessmentClocksApplyChecks.scope!(report, row)
      elsif apply_rehearsal
        unless controlled && report.dig('controlled_apply', 'state') == 'complete' &&
               report.dig('controlled_apply', 'mode') == AssessmentControlledApply::MODE
          raise Failure, 'Apply rehearsal requires a complete controlled qualification scope'
        end
        report.fetch('controlled_apply')
      elsif rehearsal
        raise Failure, 'Rehearsal requires a verified controlled Maven packet' unless controlled && report['state'] == 'incomplete'
      elsif (!live_gate && report['maven_fixture']) || report['state'] != 'complete' || report.fetch('gaps').any? ||
            row.dig('decision', 'recommendation') != 'adopt' || row['age_eligible'] != true ||
            report.fetch('provider_evidence').empty? || AssessmentExposure.blocking?(stages['security']) ||
            REQUIRED_STAGES.any? { |stage| stages.dig(stage, 'state') != 'complete' }
        raise Failure, 'Maintainer preview requires a complete adoption recommendation'
      end
      if live_gate && (row.dig('release', 'channel') != 'stable' || row.dig('decision', 'missing_stages') != [])
        raise Failure, 'Live apply eligibility requires a stable release and a complete decision'
      end
    end

    def render_diff(source, patch)
      paths = patch.map { |edit| edit.fetch('path') }
      raise Failure, 'Preview requires a nonempty patch with unique paths' if paths.empty? || paths.uniq != paths
      size = patch.sum { |edit| File.size(File.join(source.root, edit.fetch('path'))) + edit.fetch('content').bytesize }
      raise Failure, 'Adoption preview exceeds the diff size limit' if size > MAX_DIFF_INPUT_BYTES

      Dir.mktmpdir('mobi-adoption-preview-') do |owned|
        patch.each do |edit|
          path = edit.fetch('path')
          original = File.binread(File.join(source.root, path))
          raise Failure, 'Assessment patch preimage changed while rendering' unless Digest::SHA256.hexdigest(original) == edit.fetch('before_sha256')

          { 'a' => original, 'b' => edit.fetch('content') }.each do |side, bytes|
            target = File.join(owned, side, path)
            FileUtils.mkdir_p(File.dirname(target))
            File.binwrite(target, bytes)
            File.chmod(source.files.fetch(path).fetch('executable') ? 0o755 : 0o644, target)
          end
        end
        env = { 'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C', 'GIT_CONFIG_NOSYSTEM' => '1', 'GIT_CONFIG_GLOBAL' => File::NULL,
          'GIT_OPTIONAL_LOCKS' => '0', 'GIT_CEILING_DIRECTORIES' => File.dirname(owned) }
        diff, _, status = Open3.capture3(env, '/usr/bin/git', 'diff', '--no-index', '--no-ext-diff', '--no-textconv',
          '--binary', '--no-prefix', '--', 'a', 'b', chdir: owned, unsetenv_others: true)
        unless status.exitstatus == 1 && !diff.empty? && diff.valid_encoding?
          raise Failure, 'Could not render the exact candidate diff'
        end

        _, _, check = Open3.capture3(env, '/usr/bin/git', 'apply', '--check', '--whitespace=nowarn',
          stdin_data: diff, chdir: File.join(owned, 'a'), unsetenv_others: true)
        raise Failure, 'Candidate diff does not apply to the verified preimages' unless check.success?

        diff
      end
    end

    def draft(report, row, rehearsal, retained_clocks: false)
      name = row['coordinate'] || row.fetch('component')
      baseline = row.fetch('baseline')
      target = row['members'] || row.fetch('release').fetch('version')
      format_scope = ->(value) { value.is_a?(Hash) ? value.map { |key, version| "#{key} #{version}" }.join(', ') : value }
      title = rehearsal ? "Rehearse #{name} #{format_scope.call(target)}" : "Update #{name} to #{format_scope.call(target)}"
      body = ["Baseline `#{format_scope.call(baseline)}`", "Candidate `#{format_scope.call(target)}`",
        "Assessment `#{report.fetch('run_id')}` and patch `#{row.fetch('patch_sha256')}`.",
        "Paired qualification and cleanup passed. Assessment recommendation is `#{row.dig('decision', 'recommendation')}`."]
      if retained_clocks
        body << 'Historical Clocks rehearsal only. Current advisory reassessment and live adoption remain open.'
      elsif rehearsal
        body << 'Controlled fixture only. Official release, app impact and live advisory evidence remain outstanding.'
      end
      { 'title' => title, 'body' => body.join("\n\n") + "\n" }
    end
  end
end
