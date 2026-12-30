# frozen_string_literal: true

require_relative 'assessment_metro_history'

module Maintenance
  # Candidate planning uses the exact Kotlin row in a publisher document
  # pinned to the run's source cutoff. An older Kotlin row cannot grant credit.
  module AssessmentMetroCandidateCompatibility
    HISTORY = AssessmentMetroHistory
    API = HISTORY::API
    SOURCE = HISTORY::SOURCE
    PATH = HISTORY::COMPATIBILITY_PATH
    KOTLIN = '2.5.0'
    METRO = '1.5.0'
    BOUNDARY = '1.6.0'
    BETA = '2.5.0-Beta2'
    THROUGH = '2026-12-25T18:19:20Z'
    HISTORICAL_DOC = 'a803c8a38ac88dce83c08714a7c162b9f86154c3'
    SELECTION = { 'mode' => 'historical_metro_candidate_planning', 'component' => 'metro', 'kotlin' => KOTLIN,
      'installed_metro' => METRO, 'range_control_metro' => BOUNDARY, 'through' => THROUGH }.freeze
    RETRYABLE = /\Aprovider_(?:network_failure|rate_limit_backoff|retry_after_active|http_(?:429|5\d\d))\z/
    SHA = AssessmentReleaseIdentity::SHA
    class ProviderInterrupted < Failure; end
    module_function

    def latest(http, cutoff:)
      route = API + '/commits?' + URI.encode_www_form('sha' => 'main', 'path' => PATH,
        'until' => cutoff.utc.iso8601, 'per_page' => '1', 'page' => '1')
      rows = http.get(route, max_bytes: 256 * 1024)
      unless rows.is_a?(Array) && rows.one? && rows.first.is_a?(Hash)
        raise Failure, 'metro_compatibility_document_revision_unavailable'
      end

      row = rows.first
      commit = row.fetch('sha')
      tree = row.dig('commit', 'tree', 'sha')
      date = Time.iso8601(row.dig('commit', 'committer', 'date'))
      unless [commit, tree].all? { |value| value.to_s.match?(SHA) } && date <= cutoff &&
             row.values_at('url', 'html_url') == [API + '/commits/' + commit, SOURCE + '/commit/' + commit] &&
             row.dig('commit', 'tree', 'url') == API + '/git/trees/' + tree
        raise Failure, 'metro_compatibility_document_revision_invalid'
      end

      document(http, commit, tree).merge('committed_at' => date.utc.iso8601,
        'selection_until' => cutoff.utc.iso8601, 'revision_url' => route)
    rescue Failure => error
      raise ProviderInterrupted, error.message if error.message.match?(RETRYABLE)

      { 'gaps' => [error.message] }
    rescue KeyError, TypeError, ArgumentError
      { 'gaps' => ['metro_compatibility_document_revision_invalid'] }
    end

    def document(http, commit, tree)
      paths = AssessmentToolchainHistory.tree(http, tree, api: API)
      entry = paths[PATH]
      unless entry && entry.first == '100644'
        raise Failure, 'metro_compatibility_document_regular_file_required'
      end

      AssessmentAuthorityDocuments.document(http, commit, PATH, [0], expected_blob: entry.last, api: API).merge('tree' => tree)
    end

    def evaluate(pins, document)
      metro, kotlin = pins.values_at('metro', 'kotlin')
      result = { 'metro' => metro, 'kotlin' => kotlin, 'state' => 'incomplete', 'gaps' => [] }
      unless AssessmentReleaseNames.strict?(metro) && AssessmentReleaseNames.strict?(kotlin)
        return result.merge('gaps' => ['metro_kotlin_candidate_pair_unavailable'])
      end
      if document['gaps']
        return result.merge('gaps' => document.fetch('gaps'))
      end

      result['document'] = document.except('body')
      ranges = ranges_for(document.fetch('body'), kotlin)
      if ranges.empty?
        return result.merge('gaps' => ['metro_publisher_exact_kotlin_version_unproven'])
      elsif !ranges.one?
        return result.merge('gaps' => ['metro_publisher_kotlin_range_ambiguous'])
      end

      published = ranges.first
      range = bounds(published)
      return result.merge('gaps' => ['metro_publisher_kotlin_range_invalid']) unless range

      result['publisher_range'] = range.merge('as_published' => published)
      if HISTORY.published_range_contains?(published, metro)
        result.merge('state' => 'complete')
      else
        result.merge('gaps' => ['metro_outside_publisher_range'])
      end
    end

    def ranges_for(body, kotlin)
      columns = nil
      body.lines.filter_map do |line|
        unless line.include?('|')
          columns = nil
          next
        end

        cells = line.strip.delete_prefix('|').delete_suffix('|').split('|', -1).map(&:strip)
        version = cells.index { |cell| cell.casecmp?('Kotlin version') }
        metro = cells.index { |cell| cell.casecmp?('Metro versions (inclusive)') }
        if version && metro
          columns = [version, metro]
          next
        end
        next unless columns

        actual, range = cells.values_at(*columns)
        range.to_s if actual&.casecmp?(kotlin)
      end
    end

    def bounds(published)
      version = /\d+\.\d+\.\d+(?:-[a-zA-Z0-9.-]+)?/
      if published.match?(/\A#{version}\z/)
        return { 'minimum' => published, 'maximum' => published }
      end

      match = /\A(#{version})\s+-\s*(?:(#{version})|\[(#{version})\])?\z/.match(published)
      return unless match

      maximum = match[2] || match[3]
      return if maximum && Gem::Version.new(maximum) < Gem::Version.new(match[1])

      { 'minimum' => match[1], 'maximum' => maximum }
    rescue ArgumentError
      nil
    end

    def decision(result)
      return if result['state'] == 'complete'

      { 'recommendation' => 'incomplete', 'reason' => 'metro_kotlin_compatibility_blocked',
        'gaps' => result.fetch('gaps'), 'adoption_authorized' => false }
    end

    def rehearse(http, inventory, now:)
      require_relative 'assessment_candidate_plan'

      unless inventory.fetch('baseline').values_at('metro', 'kotlin') == [METRO, KOTLIN]
        raise Failure, 'historical_metro_planning_inventory_changed'
      end

      dated = latest(http, cutoff: Time.iso8601(THROUGH))
      if dated.fetch('commit', nil) != HISTORICAL_DOC
        raise Failure, 'historical_metro_planning_document_changed'
      end
      release = HISTORY.release(http, METRO, HISTORY::VERSIONS.index(METRO), now: now)
      tagged = document(http, release.fetch('commit'), release.fetch('tree'))
      baseline = { 'metro' => METRO, 'kotlin' => '2.5.0-RC' }
      kotlin_only = { 'kotlin' => KOTLIN }
      plans = {
        'below_publisher_floor' => AssessmentCandidatePlan.plan_pair(baseline, kotlin_only, dated),
        'beta2_only_evidence' => AssessmentCandidatePlan.plan_pair(baseline, kotlin_only, tagged),
        'publisher_floor_control' => AssessmentCandidatePlan.plan_pair(baseline, kotlin_only.merge('metro' => BOUNDARY), dated)
      }
      beta = evaluate({ 'metro' => METRO, 'kotlin' => BETA }, tagged)
      actual = plans.values.map { |plan| plan.fetch('state') }
      expected = %w[blocked blocked requires_paired_qualification]
      gaps = if beta['state'] == 'complete' && actual == expected &&
                plans.dig('below_publisher_floor', 'metro_compatibility', 'gaps') == ['metro_outside_publisher_range'] &&
                plans.dig('beta2_only_evidence', 'metro_compatibility', 'gaps') == ['metro_publisher_exact_kotlin_version_unproven']
        []
      else
        ['historical_metro_candidate_planning_controls_failed']
      end
      { 'state' => gaps.empty? ? 'complete' : 'incomplete', 'gaps' => gaps,
        'beta2_control' => beta, 'release' => release, 'plans' => plans }
    rescue Failure => error
      { 'state' => 'incomplete', 'gaps' => [error.message] }
    end

    def catalog(result)
      release = result['release']
      { 'state' => release ? 'collected' : 'incomplete', 'repository' => HISTORY::REPOSITORY, 'baseline' => METRO,
        'releases' => release ? [{ 'version' => METRO, 'channel' => 'stable', 'publication' => release.fetch('publication') }] : [],
        'gaps' => result.fetch('gaps') }
    end

    def verify_historical!(source, report, directory)
      unless report['selection'] == SELECTION && report['assessment_prerequisite_complete'] == false &&
             report.dig('coverage', 'qualification_limit') == 0 &&
             report.fetch('provider_evidence').all? { |row| row.fetch('url').start_with?(API + '/') && HISTORY.official_receipt?(row) }
        raise Failure, 'Historical Metro candidate planning scope or provider transport changed'
      end

      reader, now = AssessmentToolchainCatalog.verification_input(report, directory, metro_history: SELECTION)
      result = rehearse(reader, AssessmentInventory.capture(source), now: now)
      unless reader.replayed? && report['metro_candidate_planning'] == result && report['catalogs'] == { 'metro' => catalog(result) }
        raise Failure, 'Historical Metro candidate planning evidence does not replay'
      end
    end

    def verify_assessments!(report, directory, required:)
      require_relative 'assessment_candidate_plan'
      require_relative 'assessment_metro_gate'

      checked = report.fetch('assessments').filter_map do |row|
        evidence = row.dig('stages', 'metro_compatibility')
        changed = row['members'] || { row.fetch('component') => row.dig('release', 'version') }
        pair_changes = changed.keys & %w[metro kotlin]
        next if pair_changes.empty?
        if required && !evidence && (row['assessment_started'] || row['patch_sha256'])
          raise Failure, 'Metro compatibility is missing from candidate assessment'
        end
        [row, changed, evidence] if evidence
      end
      return if checked.empty?

      ledger = AssessmentMetroGate.budget(report, directory)
      reader = AssessmentToolchainCatalog::RetainedResponses.new(directory, ledger)
      confirmation = latest(reader, cutoff: Time.iso8601(report.fetch('created_at')))
      baseline = report.dig('inventory', 'baseline')
      checked.each do |row, changed, recorded|
        expected = AssessmentCandidatePlan.plan_pair(baseline, changed, confirmation).fetch('metro_compatibility')
        refusal = decision(expected)
        unless recorded == expected && (!refusal || row['decision'] == refusal && !row.key?('patch_sha256'))
          raise Failure, 'Metro candidate planning compatibility does not replay'
        end
        next unless row['component'] == 'coupled'

        plan = report.fetch('candidate_plan')
        unless plan['metro_compatibility'] == recorded && (!refusal || plan['state'] == 'blocked')
          raise Failure, 'Metro compatibility does not bind to the coupled plan'
        end
      end
    end
  end
end
