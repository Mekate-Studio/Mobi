# frozen_string_literal: true

require_relative 'assessment_release_identity'

module Maintenance
  module AssessmentBuildPublications
    GRAMMAR = /\Abuild-(\d+\.\d+\.\d+(?:-(?:Beta|RC)\d*)?)(?:-release)?-\d+\z/i
    module_function

    def publications(rows, repository, baseline, now, ambiguous)
      return {} unless repository == AssessmentReleaseNames::REPOSITORY
      published = rows.select { |row| row['draft'] == false }
      reused_ids = published.group_by { |row| row['id'] }.select do |_id, records|
        records.map { |row| row['tag_name'] }.uniq.size > 1
      end
      lower = AssessmentReleaseNames.core(baseline.delete_prefix('v'))
      published.each_with_object({}) do |row, result|
        tag = row['tag_name']
        version = tag.to_s.delete_prefix('v')
        next unless AssessmentReleaseNames.strict?(version) &&
          (AssessmentReleaseNames.core(version) <=> lower) >= 0
        next if reused_ids.key?(row['id']) || ambiguous.key?(AssessmentReleaseIdentity.version_key(version))
        next unless row['name'].is_a?(String) && row['name'].delete_prefix('Kotlin ').casecmp?(version)
        next unless row['body'].is_a?(String) && !row['body'].strip.empty?

        begin
          result[version.downcase] = AssessmentReleaseIdentity.publication(row, repository, now: now)
        rescue Failure, KeyError, TypeError, ArgumentError
          # A malformed canonical record cannot corroborate a build advertisement.
        end
      end
    end

    def target(row)
      row['peeled_sha'] || row['object_sha']
    end

    def collect(rows, names, repository, baseline, inventory_sha, groups, publications)
      bound = publications.each_with_object({}) do |(version, publication), result|
        tag = publication.fetch('tag')
        identity = AssessmentReleaseIdentity.bind(repository, tag.delete_prefix('v'), tag, publication, groups, inventory_sha)
        next unless identity['state'] == 'advertised'

        result[version] = {
          'published_tag' => tag, 'target_sha' => identity['expected_object_sha'],
          'publication_sha256' => identity['publication_sha256'],
          'published_source_identity_sha256' => Maintenance.digest(identity)
        }
      end
      hits = bound.empty? ? {} : aliases(rows, names, bound)
      membership = hits.values.sort_by { |proof| proof['build_tag']['name'] }
      {
        'by_tag' => hits,
        'summary' => {
          'state' => hits.empty? ? 'not_observed' : 'corroborated',
          'repository' => repository, 'baseline' => baseline, 'inventory_sha256' => inventory_sha,
          'publication_model_sha256' => Maintenance.digest(publications),
          'deriver_sha256' => Maintenance.file_sha(__FILE__), 'count' => hits.size,
          'membership_sha256' => Maintenance.digest(membership),
          'examples' => membership.take(AssessmentReleaseNames::MAX_PROOFS),
          'authority' => 'shared_advertised_source_only'
        }
      }
    end

    def aliases(rows, names, bound)
      unresolved = names.fetch('unresolved_published_tags')
      canonical_versions = Hash.new { |hash, object| hash[object] = {} }
      vetoed = {}
      rows.each do |row|
        object = target(row)
        name = row['name']
        vetoed[object] = true if unresolved.key?(name)
        version = name.delete_prefix('v')
        canonical_versions[object][version.downcase] = true if AssessmentReleaseNames.strict?(version)
      end

      rows.each_with_object({}) do |row, result|
        name = row['name']
        next unless name.bytesize <= 126 && name.ascii_only?
        match = GRAMMAR.match(name)
        next unless match

        version = match[1].downcase
        identity = bound[version]
        object = target(row)
        next unless identity && identity['target_sha'] == object
        next if vetoed[object] || canonical_versions[object].keys != [version]
        next unless %i[same_core_build newer_core_build].include?(AssessmentReleaseNames.disposition(name, names))

        # Source coexistence cannot promote a build number into a release
        # version or bind separately published artifact bytes.
        result[name] = identity.merge('build_tag' => row)
      end
    end
  end
end
