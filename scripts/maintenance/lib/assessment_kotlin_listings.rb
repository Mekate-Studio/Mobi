# frozen_string_literal: true

require_relative 'assessment_kotlin_tuple'
require_relative 'assessment_release_names'

module Maintenance
  # Registry listings describe a version lead. Source, notes and bytes are
  # proved elsewhere, including when a numbered Git tag spells the same lead.
  class AssessmentKotlinListings
    COORDINATES = AssessmentKotlinTuple::COMPANIONS.map { |artifact| "org.jetbrains.kotlin:#{artifact}" }.freeze
    LISTED = 'listed'
    UNLISTED = 'not_listed_in_checked_sources'
    UNAVAILABLE = 'coverage_unavailable'

    def initialize(repository, github)
      raise Failure, 'kotlin_listing_repository_mismatch' unless repository == AssessmentReleaseNames::REPOSITORY
      @github = github || { 'complete' => false, 'tags' => [] }
      @github_tags = @github.fetch('tags').to_h { |tag| [tag, true] }
      @maven = {}
    end

    def capture(reference, versions, reason: nil)
      @maven[reference.fetch('coordinate')] = {
        'reference' => reference.merge('state' => reason ? 'incomplete' : 'complete', 'reason' => reason,
          'version_count' => versions.size, 'versions_sha256' => Maintenance.digest(versions)),
        'index' => versions.to_h { |value| [value, true] }
      }
    end

    def complete?
      COORDINATES.all? { |coordinate| @maven.dig(coordinate, 'reference', 'state') == 'complete' }
    end

    def version_evidence(version)
      states = COORDINATES.to_h do |coordinate|
        item = @maven[coordinate]
        state = if item && item['index'].key?(version)
          LISTED
        elsif item && item['reference']['state'] == 'complete'
          UNLISTED
        else
          UNAVAILABLE
        end
        [coordinate, state]
      end
      state = if states.values.all? { |value| value == LISTED }
        LISTED
      elsif states.value?(UNAVAILABLE)
        UNAVAILABLE
      else
        UNLISTED
      end
      { 'state' => state, 'coordinates' => states }
    end

    def apply(known, baseline, gaps)
      baseline_listing = version_evidence(baseline)
      gaps << 'kotlin_baseline_tuple_publication_unproven' unless baseline_listing['state'] == LISTED
      known.each_value do |release|
        evidence = version_evidence(release.fetch('version'))
        release['kotlin_tuple_listing'] = evidence
        next if evidence['state'] == LISTED

        release['gaps'] = Array(release['gaps']) | ['kotlin_candidate_tuple_publication_unproven']
        gaps << 'kotlin_candidate_tuple_publication_unproven'
      end
      { 'baseline' => baseline_listing, 'maven_sources' => COORDINATES.map { |coordinate| @maven.fetch(coordinate).fetch('reference') } }
    end

    def build_coverage(rows, inventory_sha)
      proofs = rows.sort_by { |row| row.fetch('name') }.map do |row|
        name = row.fetch('name')
        lead = AssessmentReleaseNames.build_version(name)
        tags = [name, lead, 'v' + lead].select { |tag| @github_tags.key?(tag) }
        coordinates = COORDINATES.select { |coordinate| @maven.dig(coordinate, 'index', lead) }
        state = if tags.any? || coordinates.any?
          LISTED
        elsif @github['complete'] && complete?
          UNLISTED
        else
          UNAVAILABLE
        end
        { 'tag' => row, 'version_lead' => lead, 'state' => state,
          'github_release_tags' => tags, 'maven_coordinates' => coordinates }
      end
      counts = [LISTED, UNLISTED, UNAVAILABLE].to_h { |state| [state, 0] }
      proofs.each { |proof| counts[proof.fetch('state')] += 1 }
      { 'authority' => 'exact_listing_in_checked_sources_only', 'inventory_sha256' => inventory_sha,
        'github_pages_complete' => @github['complete'], 'github_release_tag_count' => @github_tags.size,
        'github_release_tags_sha256' => Maintenance.digest(@github_tags.keys.sort),
        'maven_sources_complete' => complete?, 'counts' => counts,
        'membership_sha256' => Maintenance.digest(proofs), 'examples' => proofs.take(AssessmentReleaseNames::MAX_PROOFS) }
    end
  end
end
