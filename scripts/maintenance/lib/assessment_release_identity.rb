# frozen_string_literal: true

require_relative 'core'
require_relative 'assessment_release_names'
require 'cgi'
require 'rubygems/version'

module Maintenance
  # Advertised object identity is not yet a commit or publication-byte claim.
  # The independent commit endpoint must agree before an interval can use it.
  module AssessmentReleaseIdentity
    MAX_ALIASES = 16
    SHA = /\A[0-9a-f]{40}\z/
    DIGEST = /\A[0-9a-f]{64}\z/
    module_function

    def version_key(value)
      Gem::Version.new(value.delete_prefix('v').downcase).canonical_segments
    end

    def ambiguous_versions(rows)
      relevant = rows.select { |row| row.is_a?(Hash) && row['draft'] == false &&
        AssessmentReleaseNames.strict?(row['tag_name'].to_s.delete_prefix('v')) }
      ambiguous = relevant.group_by { |row| version_key(row['tag_name']) }.select do |_key, list|
        list.map { |row| Maintenance.digest(row) }.uniq.size > 1
      end.keys
      relevant.group_by { |row| row['id'] }.each_value do |list|
        ambiguous.concat(list.map { |row| version_key(row['tag_name']) }) if list.map { |row| row['tag_name'] }.uniq.size > 1
      end
      ambiguous.to_h { |key| [key, true] }
    end

    def publication(row, repository, now:, ambiguous: false)
      tag = row.fetch('tag_name')
      raise Failure, 'release_publication_identity_invalid' unless row['id'].is_a?(Integer) && row['id'].positive? &&
        row['draft'] == false && [true, false].include?(row['prerelease']) &&
        row['html_url'] == "https://github.com/#{repository}/releases/tag/#{CGI.escape(tag)}"
      published = Time.iso8601(row.fetch('published_at'))
      raise Failure, 'future_release_date' if published > now
      { 'state' => ambiguous ? 'incomplete' : 'captured', 'tag' => tag, 'release_id' => row['id'],
        'url' => row['html_url'], 'published_at' => published.utc.iso8601, 'record_sha256' => Maintenance.digest(row),
        'gaps' => ambiguous ? ['release_publication_identity_ambiguous'] : [] }
    end

    def tag_groups(rows)
      versions = rows.select { |row| AssessmentReleaseNames.strict?(row['name'].delete_prefix('v')) }.group_by { |row| version_key(row['name']) }.transform_values do |members|
        aliases = members.sort_by { |row| row['name'] }
        # Compute each group once, even when many canonical aliases produce
        # separate blocked catalog rows. Never repeatedly sort/hash full groups.
        { 'count' => aliases.size, 'sha256' => Maintenance.digest(aliases), 'aliases' => aliases.take(MAX_ALIASES),
          'conflicting' => aliases.map { |row| row['peeled_sha'] || row['object_sha'] }.uniq.size > 1,
          'by_name' => aliases.to_h { |row| [row['name'], row] } }
      end
      { 'deriver_sha256' => Maintenance.file_sha(__FILE__), 'versions' => versions }
    end

    def bind(repository, version, tag, publication, groups, inventory_sha)
      group = groups.fetch('versions').fetch(version_key(version), { 'count' => 0, 'sha256' => Maintenance.digest([]), 'aliases' => [], 'by_name' => {} })
      exact = group['by_name'][tag]
      gaps = []
      gaps << 'published_source_tag_missing' unless exact
      gaps << 'release_publication_identity_unavailable' unless publication.is_a?(Hash) && publication['state'] == 'captured' &&
        publication['tag'] == tag && publication['record_sha256'].is_a?(String) && publication['record_sha256'].match?(DIGEST)
      gaps.concat(publication.fetch('gaps', [])) if publication.is_a?(Hash)
      gaps << 'source_version_alias_limit' if group['count'] > MAX_ALIASES
      # Different annotations can point at the same object. Source agreement
      # compares peeled targets, without calling those targets commits yet.
      gaps << 'source_version_alias_conflict' if group['conflicting']
      { 'state' => gaps.empty? ? 'advertised' : 'incomplete', 'repository' => repository, 'version' => version, 'tag' => tag,
        'tag_object_sha' => exact && exact['object_sha'], 'tag_peeled_sha' => exact && exact['peeled_sha'],
        'expected_object_sha' => exact && (exact['peeled_sha'] || exact['object_sha']),
        'inventory_sha256' => inventory_sha, 'publication_sha256' => publication && publication['record_sha256'],
        'deriver_sha256' => groups.fetch('deriver_sha256'), 'alias_count' => group['count'],
        'aliases_sha256' => group['sha256'], 'aliases' => group['aliases'], 'gaps' => gaps.uniq }
    end

    def validate!(identity, repository, tag)
      valid = identity.is_a?(Hash) && identity['state'] == 'advertised' && identity['gaps'] == [] &&
        identity['repository'] == repository && identity['tag'] == tag && tag.is_a?(String) &&
        identity['deriver_sha256'] == Maintenance.file_sha(__FILE__) &&
        %w[inventory_sha256 publication_sha256 aliases_sha256].all? { |key| identity[key].is_a?(String) && identity[key].match?(DIGEST) } &&
        identity['tag_object_sha'].is_a?(String) && identity['tag_object_sha'].match?(SHA) &&
        (identity['tag_peeled_sha'].nil? || identity['tag_peeled_sha'].is_a?(String) && identity['tag_peeled_sha'].match?(SHA)) &&
        identity['expected_object_sha'] == (identity['tag_peeled_sha'] || identity['tag_object_sha']) &&
        AssessmentReleaseNames.strict?(identity['version'].to_s.delete_prefix('v')) &&
        version_key(identity['version']) == version_key(tag) &&
        identity['aliases'].is_a?(Array) && identity['alias_count'] == identity['aliases'].size &&
        identity['alias_count'].between?(1, MAX_ALIASES) && identity['aliases_sha256'] == Maintenance.digest(identity['aliases'])
      raise Failure, 'release_source_binding_invalid' unless valid
      exact = identity['aliases'].find { |row| row['name'] == tag }
      raise Failure, 'release_source_binding_invalid' unless exact &&
        exact['object_sha'] == identity['tag_object_sha'] && exact['peeled_sha'] == identity['tag_peeled_sha'] &&
        identity['aliases'].all? { |row| (row['peeled_sha'] || row['object_sha']) == identity['expected_object_sha'] }
    rescue ArgumentError, TypeError, NoMethodError
      raise Failure, 'release_source_binding_invalid'
    end

    def pair!(baseline, candidate, repository, baseline_tag, candidate_tag)
      validate!(baseline, repository, baseline_tag)
      validate!(candidate, repository, candidate_tag)
      raise Failure, 'release_source_binding_invalid' unless baseline['inventory_sha256'] == candidate['inventory_sha256']
      { 'state' => 'advertised', 'baseline' => baseline, 'candidate' => candidate }
    end
  end
end
