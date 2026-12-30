# frozen_string_literal: true

require_relative 'assessment_toolchain_build_info'
require_relative 'assessment_release_identity'

module Maintenance
  # The Maven feed includes numbered development builds. A complete publisher
  # catalog and Git advertisement distinguish those leads from release candidates.
  module AssessmentToolchainPrereleases
    DEVELOPMENT_ONLY = 'toolchain_maven_only_development_build'
    module_function

    def publisher_records(rows)
      rows.reject { |row| row.fetch('draft') }.filter_map do |row|
        tag = row.fetch('tag_name')
        version = tag.to_s.delete_prefix('v')
        next unless AssessmentReleaseNames.strict?(version)

        { 'version' => version, 'tag' => tag, 'release_id' => row['id'], 'prerelease' => row.fetch('prerelease'),
          'record_sha256' => Maintenance.digest(row) }
      end
    end

    def inventory(records, listing, groups, tag_sha)
      complete = records && listing && listing['complete'] == true && tag_sha
      publisher_versions = Array(records).map { |row| AssessmentReleaseIdentity.version_key(row.fetch('version')) }.to_h { |key| [key, true] }
      maven_only = complete ? listing.fetch('versions').select do |version|
        AssessmentReleaseNames.strict?(version) && version.include?('-') &&
          !publisher_versions.key?(AssessmentReleaseIdentity.version_key(version))
      end.uniq : []
      development, unresolved = maven_only.partition do |version|
        AssessmentToolchainBuildInfo::DEV_VERSION.match?(version) &&
          !groups.fetch('versions').key?(AssessmentReleaseIdentity.version_key(version))
      end
      { 'state' => complete ? 'complete' : 'incomplete', 'publisher_releases' => Array(records),
        'maven_listing_sha256' => listing && listing['sha256'], 'git_advertisement_sha256' => tag_sha,
        'maven_only_development_versions' => development.sort_by { |version| [Gem::Version.new(version), version] },
        'unresolved_maven_prerelease_versions' => unresolved.sort }
    end

    def development?(inventory, version)
      inventory && inventory.fetch('maven_only_development_versions').include?(version)
    end

    def assess(inventory, release)
      version = release.fetch('version')
      gaps = if development?(inventory, version)
        [DEVELOPMENT_ONLY]
      elsif inventory.fetch('state') != 'complete'
        ['toolchain_prerelease_inventory_incomplete']
      else
        publication_gaps(inventory, release)
      end

      { 'state' => gaps.empty? ? 'complete' : 'incomplete', 'version' => version,
        'classification' => gaps.include?(DEVELOPMENT_ONLY) ? 'maven_only_development_build' : release.fetch('channel'),
        'gaps' => gaps }
    end

    def publication_gaps(inventory, release)
      key = AssessmentReleaseIdentity.version_key(release.fetch('version'))
      records = inventory.fetch('publisher_releases').select { |row| AssessmentReleaseIdentity.version_key(row.fetch('version')) == key }
      publication = release['publication'] || {}
      identity = release['source_identity'] || {}
      unless records.one? && publication['state'] == 'captured' && identity['state'] == 'advertised' &&
             records.first.values_at('tag', 'release_id', 'record_sha256') == publication.values_at('tag', 'release_id', 'record_sha256') &&
             identity.values_at('tag', 'publication_sha256') == publication.values_at('tag', 'record_sha256')
        return ['toolchain_canonical_release_unproven']
      end

      declared_prerelease = records.first.fetch('prerelease')
      channel = release.fetch('channel')
      declared_prerelease == (channel == 'prerelease') ? [] : ['toolchain_publisher_channel_mismatch']
    end

    def decision(result)
      return if result['state'] == 'complete'

      { 'recommendation' => 'incomplete', 'reason' => result['gaps'].include?(DEVELOPMENT_ONLY) ? DEVELOPMENT_ONLY : 'toolchain_release_eligibility_blocked',
        'gaps' => result.fetch('gaps'), 'adoption_authorized' => false }
    end

    def release_for(inventory, version)
      { 'version' => version, 'channel' => 'prerelease', 'tag' => nil } if development?(inventory, version)
    end

    def verify!(report, directory)
      require_relative 'assessment_metro_gate'

      catalog = report.dig('catalogs', 'toolchain')
      published = catalog.fetch('prerelease_eligibility')
      ledger = AssessmentMetroGate.budget(report, directory)
      reader = AssessmentToolchainCatalog::RetainedResponses.new(directory, ledger)
      replayed = AssessmentToolchainCatalog.collect(reader, catalog.fetch('baseline'),
        now: Time.iso8601(report.fetch('created_at')), interval_notes: true, prerelease_eligibility: true)
      unless replayed.fetch('prerelease_eligibility') == published
        raise Failure, 'Toolchain prerelease eligibility inventory does not replay'
      end

      report.fetch('assessments').each do |row|
        if row['component'] == 'toolchain'
          version = row.dig('release', 'version')
          recorded = row.dig('stages', 'upstream', 'prerelease_eligibility')
        elsif row.dig('members', 'toolchain') && row['assessment_started']
          version = row.dig('members', 'toolchain')
          recorded = row.dig('stages', 'upstream', 'members', 'toolchain', 'prerelease_eligibility')
        else
          next
        end
        development = release_for(published, version)
        next unless row['assessment_started'] || development

        release = development || replayed.fetch('releases').find { |entry| entry.fetch('version') == version }
        raise Failure, 'Toolchain prerelease candidate does not replay' unless release

        expected = assess(published, release)
        unless recorded == expected && (!decision(expected) || row['decision'] == decision(expected) && !row.key?('patch_sha256'))
          raise Failure, 'Toolchain prerelease eligibility does not replay'
        end
      end
    end
  end
end
