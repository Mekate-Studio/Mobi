# frozen_string_literal: true

require_relative 'assessment_release_identity'
require_relative 'assessment_toolchain_build_info'
require_relative 'assessment_toolchain_distribution'
require_relative 'assessment_maven_source'
require 'rexml/document'

module Maintenance
  module AssessmentToolchainPublications
    REPOSITORY = 'JetBrains/kotlin-toolchain'
    REGISTRY = AssessmentToolchainBuildInfo::REGISTRY
    COORDINATE = 'org.jetbrains.kotlin:kotlin-cli'
    ROOT = REGISTRY + '/org/jetbrains/kotlin/kotlin-cli'
    API = 'https://api.github.com/repos/' + REPOSITORY
    SOURCE = 'https://github.com/' + REPOSITORY
    LIMITS = { 'versions' => 4, 'provider_reads' => 12 + AssessmentToolchainDistribution::LIMITS.fetch('provider_reads'), 'seconds_per_read' => 10,
      'pom_bytes' => 64 * 1024, 'github_bytes' => 128 * 1024, 'source_jar_bytes' => AssessmentToolchainBuildInfo::MAX_BYTES }.freeze
    module_function

    def snapshot(rows)
      rows.select { |row| row['draft'] == false }.map do |row|
        { 'tag' => row['tag_name'], 'id' => row['id'], 'record_sha256' => Maintenance.digest(row) }
      end
    end

    def channel_coverage(rows, listing, groups, inventory_sha, now:)
      ambiguous = AssessmentReleaseIdentity.ambiguous_versions(Array(rows))
      publications = Array(rows).reject { |row| row['draft'] }.map do |record|
        tag = record.fetch('tag_name')
        version = AssessmentCatalog.version(tag)
        channel = record['prerelease'] || version.include?('-') ? 'prerelease' : 'stable'
        publication = AssessmentReleaseIdentity.publication(record, REPOSITORY, now: now,
          ambiguous: ambiguous.key?(AssessmentReleaseIdentity.version_key(version)))
        identity = AssessmentReleaseIdentity.bind(REPOSITORY, version, tag, publication, groups, inventory_sha)
        gaps = publication.fetch('gaps') | identity.fetch('gaps')
        gaps << 'missing_release_notes' unless record['body'].is_a?(String) && !record['body'].strip.empty?
        { 'version' => version, 'channel' => channel, 'tag' => tag, 'publication_sha256' => publication.fetch('record_sha256'),
          'tag_object_sha' => identity['tag_object_sha'], 'expected_object_sha' => identity['expected_object_sha'], 'gaps' => gaps }
      rescue Failure, KeyError, TypeError, ArgumentError
        { 'tag' => record['tag_name'], 'gaps' => ['unreadable_toolchain_publication'] }
      end
      versions = Array(listing&.fetch('versions')).uniq
      github_versions = publications.filter_map { |row| row['version'] }
      github_complete = !rows.nil?
      maven_complete = listing&.fetch('complete') == true
      gaps = publications.flat_map { |row| row.fetch('gaps') }.uniq
      gaps << 'toolchain_github_listing_incomplete' unless github_complete
      gaps << 'toolchain_maven_listing_incomplete' unless maven_complete
      channels = %w[stable prerelease].to_h do |name|
        github = publications.select { |row| row['channel'] == name }
        maven = versions.select { |version| version.include?('-') == (name == 'prerelease') }
        maven_only = github_complete ? maven - github_versions : []
        gaps << 'toolchain_maven_only_release_publication_unavailable' if maven_only.any?
        [name, { 'github_publications' => github.size, 'github_publications_with_advertised_tags' => github.count { |row| row.fetch('gaps').empty? },
          'maven_versions' => maven.size, 'maven_only_versions' => github_complete ? maven_only.size : nil,
          'maven_only_state' => github_complete ? (maven_only.empty? ? 'empty' : 'publication_unavailable') : 'unknown',
          'maven_only_versions_sha256' => github_complete ? Maintenance.digest(maven_only.sort) : nil }]
      end
      { 'github_listing_complete' => github_complete, 'maven_listing_complete' => maven_complete,
        'git_advertisement_sha256' => inventory_sha, 'maven_listing_sha256' => listing&.fetch('sha256'),
        'github_publications' => publications, 'channels' => channels, 'gaps' => gaps.uniq }
    end

    def collect(http, known, repository, baseline, listing, records, groups, inventory_sha, now:)
      eligible = if repository == REPOSITORY && listing
        listed = listing.fetch('versions').to_h { |value| [value, true] }
        known.values.select { |release| listed[release['version']] && release['publication'].nil? }.sort_by do |release|
          [release['tag'] ? 1 : 0, Gem::Version.new(release['version'].downcase), release['version']]
        end.reverse
      else
        []
      end
      attempts = eligible.take(LIMITS['versions']).map do |release|
        result = recover(http, release, records, groups, inventory_sha, now: now)
        release['toolchain_publication_recovery'] = result
        result
      end
      { 'repository' => repository, 'baseline' => baseline, 'inventory_sha256' => inventory_sha,
        'maven_metadata_sha256' => listing && listing['sha256'], 'deriver_sha256' => Maintenance.file_sha(__FILE__),
        'limits' => LIMITS, 'eligible_count' => eligible.size, 'attempted_count' => attempts.size,
        'deferred_count' => eligible.size - attempts.size, 'attempts' => attempts,
        'distribution_checksum' => AssessmentToolchainDistribution.collect(http, attempts.find { |result| result['state'] == 'build_info_revision_resolved' }) }
    end

    def recover(http, release, records, groups, inventory_sha, now:)
      version = release.fetch('version')
      tag = release['tag']
      method = if tag
        'exact_release_tag'
      elsif version.match?(AssessmentToolchainBuildInfo::DEV_VERSION)
        'build_info_sources'
      else
        'maven_descriptor'
      end
      result = { 'version' => version, 'state' => 'incomplete', 'method' => method, 'evidence' => [] }
      raise Failure, 'toolchain_recovery_invalid_version' unless AssessmentReleaseNames.strict?(version)
      if tag
        bind_release(http, result, release, tag, records, groups, inventory_sha, now: now)
      elsif method == 'build_info_sources'
        return development_source(http, version)
      else
        url = ROOT + "/#{version}/kotlin-cli-#{version}.pom"
        body = read(http, result, url, 'pom_bytes')
        revision = descriptor_revision(body, version)
        verify_commit(http, result, revision, revision)
        result.merge!('state' => 'descriptor_revision_resolved', 'revision' => revision,
          'authority' => 'registry_scm_claim_with_resolved_commit_only')
      end
      result
    rescue Failure => error
      result.merge('reason' => error.message)
    rescue REXML::ParseException, ArgumentError, KeyError, TypeError
      result.merge('reason' => 'toolchain_publication_response_invalid')
    end

    def development_source(http, version)
      result = { 'version' => version, 'state' => 'incomplete', 'method' => 'build_info_sources', 'evidence' => [] }
      unless AssessmentReleaseNames.strict?(version) && AssessmentToolchainBuildInfo::DEV_VERSION.match?(version)
        raise Failure, 'toolchain_recovery_invalid_version'
      end

      url = AssessmentToolchainBuildInfo.source_url(version)
      claim = AssessmentToolchainBuildInfo.revision(read(http, result, url, 'source_jar_bytes'), version)
      revision = claim.fetch('revision')
      result['companion_source_claim'] = claim
      verify_commit(http, result, revision, revision)
      result.merge('state' => 'build_info_revision_resolved', 'revision' => revision,
        'authority' => 'companion_source_claim_with_resolved_commit_only')
    rescue Failure => error
      result.merge('reason' => error.message)
    rescue ArgumentError, KeyError, TypeError
      result.merge('reason' => 'toolchain_publication_response_invalid')
    end

    def bind_release(http, result, release, tag, records, groups, inventory_sha, now:)
      version = result.fetch('version')
      unless records && [version, 'v' + version].include?(tag)
        raise Failure, 'toolchain_release_tag_scope_unavailable'
      end
      value = parse_object(read(http, result, API + '/releases/tags/' + CGI.escape(tag), 'github_bytes'))
      notes = value['body']
      unless value['tag_name'] == tag && notes.is_a?(String) && !notes.strip.empty?
        raise Failure, 'toolchain_release_tag_or_notes_unproven'
      end
      publication = AssessmentReleaseIdentity.publication(value, REPOSITORY, now: now)
      raise Failure, 'toolchain_release_catalog_conflict' if conflict?(records, publication, version)
      identity = AssessmentReleaseIdentity.bind(REPOSITORY, version, tag, publication, groups, inventory_sha)
      AssessmentReleaseIdentity.validate!(identity, REPOSITORY, tag)
      verify_commit(http, result, 'refs/tags/' + tag, identity.fetch('expected_object_sha'))

      release.merge!('publication' => publication, 'published_at' => publication['published_at'], 'url' => publication['url'],
        'channel' => value['prerelease'] || version.include?('-') ? 'prerelease' : 'stable',
        'notes_sha256' => Digest::SHA256.hexdigest(notes),
        'gaps' => Array(release['gaps']) - ['official_release_notes_and_publication_date_unavailable'])
      result.merge!('state' => 'canonical_publication_recovered', 'publication_sha256' => publication['record_sha256'],
        'revision' => identity.fetch('expected_object_sha'), 'authority' => 'exact_release_and_verified_advertised_commit')
    end

    def conflict?(records, publication, version)
      tag = publication.fetch('tag')
      records.any? do |record|
        name = record['tag'].to_s
        same_version = AssessmentReleaseNames.strict?(name.delete_prefix('v')) &&
          AssessmentReleaseIdentity.version_key(name) == AssessmentReleaseIdentity.version_key(version)
        (record['id'] == publication['release_id'] || same_version) &&
          (name != tag || record['record_sha256'] != publication['record_sha256'])
      end
    end

    def descriptor_revision(body, version)
      group, artifact = COORDINATE.split(':', 2)
      project = AssessmentMavenSource.project(body, group, artifact, version, failure: 'toolchain_descriptor')
      AssessmentMavenSource.revision(project, REPOSITORY, failure: 'toolchain_descriptor')
    end

    def verify_commit(http, result, ref, expected)
      url = API + '/commits/' + CGI.escape(ref)
      value = parse_object(read(http, result, url, 'github_bytes'))
      unless value['sha'] == expected && value['html_url'] == SOURCE + '/commit/' + expected
        raise Failure, 'toolchain_recovery_commit_mismatch'
      end
    end

    def read(http, result, url, limit)
      entry = { 'url' => url }
      result.fetch('evidence') << entry
      body = http.get(url, json: false, max_bytes: LIMITS.fetch(limit), seconds: LIMITS['seconds_per_read'])
      raise Failure, 'toolchain_publication_response_invalid' unless body.is_a?(String) && body.bytesize <= LIMITS.fetch(limit)
      entry['sha256'] = Digest::SHA256.hexdigest(body)
      body
    end

    def parse_object(body)
      value = JSON.parse(body)
      raise Failure, 'toolchain_publication_response_invalid' unless value.is_a?(Hash)
      value
    rescue JSON::ParserError
      raise Failure, 'toolchain_publication_response_invalid'
    end
  end
end
