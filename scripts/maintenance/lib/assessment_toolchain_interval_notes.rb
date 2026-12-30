# frozen_string_literal: true

require_relative 'assessment_release_identity'

module Maintenance
  # The installed release is the source baseline. Notes are required for
  # publisher releases above that baseline through the selected candidate.
  module AssessmentToolchainIntervalNotes
    REPOSITORY = 'JetBrains/kotlin-toolchain'
    MISSING = 'missing_release_notes'
    HISTORICAL = { 'tag' => 'v0.2.0', 'release_id' => 334351462,
      'commit' => 'a389533a04489b6ee5d45c98d2f50d205ee0647d',
      'url' => 'https://blog.jetbrains.com/amper/2024/02/amper-update-february-2024/' }.freeze
    class ProviderInterrupted < Failure; end
    module_function

    def inventory(rows, now:)
      ambiguous = AssessmentReleaseIdentity.ambiguous_versions(rows || [])
      releases = Array(rows).filter_map do |record|
        next if record['draft']

        tag = record.fetch('tag_name')
        version = tag.to_s.delete_prefix('v')
        next unless AssessmentReleaseNames.strict?(version)

        publication = AssessmentReleaseIdentity.publication(record, REPOSITORY, now: now,
          ambiguous: ambiguous.key?(AssessmentReleaseIdentity.version_key(version)))
        notes = record['body']
        status = if publication['state'] != 'captured'
          'publication_unproven'
        elsif notes.is_a?(String) && !notes.strip.empty?
          'publisher_release'
        elsif publication.values_at('tag', 'release_id') == HISTORICAL.values_at('tag', 'release_id')
          'publisher_reference_available'
        else
          'missing'
        end
        entry = publication.slice('tag', 'release_id', 'record_sha256').merge('version' => version, 'state' => status)
        entry['notes_sha256'] = Digest::SHA256.hexdigest(notes) if status == 'publisher_release'
        entry
      rescue Failure, KeyError, TypeError, ArgumentError
        { 'tag' => tag, 'version' => version, 'state' => 'publication_unproven' }
      end
      { 'state' => rows ? 'complete' : 'incomplete', 'releases' => releases }
    end

    def assess(http, inventory, baseline, candidate)
      scope = { 'baseline' => baseline, 'candidate' => candidate, 'bounds' => 'after_baseline_through_candidate' }
      low, high = [baseline, candidate].map do |value|
        unless value.is_a?(String) && AssessmentReleaseNames.strict?(value)
          return scope.merge('state' => 'incomplete', 'releases' => [], 'gaps' => ['toolchain_release_notes_interval_invalid'])
        end
        Gem::Version.new(value.downcase)
      end
      if high <= low
        return scope.merge('state' => 'incomplete', 'releases' => [], 'gaps' => ['toolchain_release_notes_interval_invalid'])
      end
      unless inventory['state'] == 'complete'
        return scope.merge('state' => 'incomplete', 'releases' => [], 'gaps' => ['toolchain_release_notes_catalog_incomplete'])
      end

      in_range = inventory.fetch('releases').select do |row|
        version = Gem::Version.new(row.fetch('version').downcase)
        version > low && version <= high
      end.sort_by { |row| [Gem::Version.new(row.fetch('version').downcase), row.fetch('tag')] }
      endpoint = in_range.count { |record| record.fetch('version') == candidate }
      gaps = endpoint == 1 ? [] : ['toolchain_release_notes_candidate_unproven']
      rows = in_range.map { |row| proof(http, row) }
      gaps |= rows.flat_map { |row| row.fetch('gaps') }
      scope.merge('state' => gaps.empty? ? 'complete' : 'incomplete', 'releases' => rows, 'gaps' => gaps)
    end

    def proof(http, row)
      case row.fetch('state')
      when 'publisher_release'
        row.merge('gaps' => [])
      when 'publisher_reference_available'
        reference(http, row)
      when 'missing'
        row.merge('gaps' => [MISSING])
      else
        row.merge('gaps' => ['toolchain_release_notes_publication_unproven'])
      end
    end

    def reference(http, row)
      source = AssessmentToolchainHistory.resolve_tag(http, HISTORICAL.fetch('tag'), failure: 'toolchain_interval_notes')
      unless source.fetch('commit') == HISTORICAL.fetch('commit')
        raise Failure, 'toolchain_release_notes_tag_changed'
      end
      article = AssessmentToolchainNotes.read_article(http, HISTORICAL.fetch('url'))
      evidence = AssessmentToolchainNotes.match_article(article, row.fetch('tag'))
      raise Failure, 'toolchain_release_notes_exact_match_unavailable' unless evidence

      row.merge('state' => 'publisher_document', 'authority' => evidence.merge('tag_commit' => source.fetch('commit')),
        'gaps' => [])
    rescue Failure => error
      raise ProviderInterrupted, error.message if error.message.match?(AssessmentToolchainStableHistory::RETRYABLE)

      row.merge('gaps' => [MISSING, error.message])
    end

    def decision(result)
      return if result['state'] == 'complete'

      { 'recommendation' => 'incomplete', 'reason' => 'toolchain_interval_notes_blocked',
        'gaps' => result.fetch('gaps'), 'adoption_authorized' => false }
    end

    def verify!(report, directory)
      require_relative 'assessment_metro_gate'

      catalog = report.dig('catalogs', 'toolchain', 'notes_inventory')
      return unless catalog

      ledger = AssessmentMetroGate.budget(report, directory)
      reader = AssessmentToolchainCatalog::RetainedResponses.new(directory, ledger)
      now = Time.iso8601(report.fetch('created_at'))
      baseline = report.dig('catalogs', 'toolchain', 'baseline')
      replayed = AssessmentCatalog.collect(reader, REPOSITORY, baseline, now: now, toolchain_interval_notes: true)
      expected_catalog = replayed.fetch('notes_inventory') { inventory(nil, now: now) }
      raise Failure, 'Toolchain notes inventory does not replay' unless catalog == expected_catalog

      report.fetch('assessments').select { |row| row['assessment_started'] }.each do |row|
        if row['component'] == 'toolchain'
          baseline, candidate = [row.fetch('baseline'), row.dig('release', 'version')]
          stage = row.dig('stages', 'upstream')
        elsif row.dig('members', 'toolchain')
          baseline, candidate = [row.dig('baseline', 'toolchain'), row.dig('members', 'toolchain')]
          stage = row.dig('stages', 'upstream', 'members', 'toolchain')
        else
          next
        end
        next if stage&.dig('prerelease_eligibility', 'state') == 'incomplete'

        expected = assess(reader, catalog, baseline, candidate)
        unless stage&.fetch('notes_interval', nil) == expected && (!decision(expected) || row['decision'] == decision(expected) && !row.key?('patch_sha256'))
          raise Failure, 'Toolchain interval notes assessment does not replay'
        end
      end
    end
  end
end
