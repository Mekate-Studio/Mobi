# frozen_string_literal: true

require_relative 'assessment_metro_gate'
require_relative 'assessment_toolchain_catalog'

module Maintenance
  # Read the default rotation's official catalogs within a fixed pin scope.
  # Listings can contain other versions, but only scoped versions enter the
  # packet or trigger a source lookup.
  module AssessmentOfficialCatalogRotation
    MODE = 'official_catalog_rotation'
    HISTORICAL = { 'kotlin' => %w[2.5.0-RC], 'toolchain' => %w[0.14.0 0.14.0-dev-4632] }.freeze
    METADATA_BYTES = 256 * 1024
    module_function

    def repositories
      ReleaseWatch::REPOSITORIES.reject { |key, _| key == 'skie' }.merge(
        ReleaseWatch::SWIFT_PACKAGES.transform_values { |name| 'pointfreeco/' + name })
    end

    def selection(inventory)
      pins = inventory.fetch('baseline').slice(*repositories.keys)
      unless pins.size == repositories.size && pins.values.all? { |version| AssessmentReleaseNames.strict?(version) }
        raise Failure, 'Official catalog rotation requires six exact declared pins'
      end

      historical = HISTORICAL.to_h do |name, versions|
        ceiling = Gem::Version.new(pins.fetch(name).downcase)
        [name, versions.select { |version| Gem::Version.new(version.downcase) < ceiling }]
      end
      { 'mode' => MODE, 'adopted' => pins, 'historical' => historical }
    end

    def coordinates(name)
      case name
      when 'toolchain'
        publisher = AssessmentToolchainPublications
        [{ 'coordinate' => publisher::COORDINATE, 'registry' => publisher::REGISTRY }]
      when 'kotlin'
        AssessmentKotlinListings::COORDINATES
      when 'metro'
        %w[dev.zacsweers.metro:runtime dev.zacsweers.metro:compiler]
      else
        []
      end
    end

    def registry(http, coordinate, versions)
      reference = AssessmentCatalog.maven_reference(coordinate)
      listed, count, sha = AssessmentCatalog.maven_versions(http, reference, max_bytes: METADATA_BYTES)
      gaps = count > AssessmentCatalog::MAX_MAVEN_VERSIONS ? ['maven_version_count_limit'] : []
      reference.merge('state' => gaps.empty? ? 'collected' : 'incomplete', 'sha256' => sha,
        'version_count' => count, 'scoped_versions' => versions.select { |version| listed.include?(version) }, 'gaps' => gaps)
    rescue Failure, REXML::ParseException => error
      reference.merge('state' => 'incomplete', 'scoped_versions' => [],
        'gaps' => [error.is_a?(Failure) ? error.message : 'malformed_maven_metadata'])
    end

    def publication_pages(http, repository, tags)
      rows, pages, complete, failure = AssessmentCatalog.release_pages(http, repository, preserve_partial: true)
      scoped = rows.select { |row| row.is_a?(Hash) && row['draft'] == false && tags.include?(row['tag_name']) }
      gaps = complete ? [] : [failure || 'release_catalog_page_limit']
      [scoped, { 'state' => gaps.empty? ? 'collected' : 'incomplete', 'pages' => pages,
        'record_count' => rows.size, 'scoped_records' => scoped.size, 'gaps' => gaps }]
    end

    def collect(http, name, repository, pin, scope, now:)
      versions = [pin, *scope.fetch('historical').fetch(name, [])]
      tags = versions.flat_map { |version| [version, 'v' + version] }
      rows, pages = publication_pages(http, repository, tags)
      maven = coordinates(name).map { |coordinate| registry(http, coordinate, versions) }
      ambiguous = AssessmentReleaseIdentity.ambiguous_versions(rows)
      pins = versions.to_h do |version|
        exact = rows.select { |row| row['tag_name'].delete_prefix('v') == version }
        [version, observe(http, repository, version, exact, pages, maven,
          ambiguous: ambiguous.key?(AssessmentReleaseIdentity.version_key(version)), now: now)]
      end
      gaps = pages.fetch('gaps') + maven.flat_map { |entry| entry.fetch('gaps').map { |gap| "#{entry.fetch('coordinate')}:#{gap}" } } +
        pins.flat_map { |version, entry| entry.fetch('gaps').map { |gap| "#{version}:#{gap}" } }
      { 'state' => gaps.empty? ? 'collected' : 'incomplete', 'repository' => repository, 'baseline' => pin,
        'publications' => pages, 'maven_metadata' => maven, 'pins' => pins, 'releases' => [], 'gaps' => gaps.uniq }
    end

    def observe(http, repository, version, rows, pages, maven, ambiguous:, now:)
      registries = maven.to_h do |entry|
        state = if entry.fetch('scoped_versions').include?(version)
          'listed'
        elsif entry['state'] == 'collected'
          'absent'
        else
          'unavailable'
        end
        [entry.fetch('coordinate'), state]
      end
      gaps = registries.filter_map { |coordinate, state| "registry_#{state}:#{coordinate}" unless state == 'listed' }
      result = { 'state' => 'incomplete', 'maven' => registries, 'gaps' => gaps }
      if rows.empty?
        gaps << if pages['state'] != 'collected'
          'publication_listing_incomplete'
        elsif registries.value?('listed')
          'maven_listed_without_publisher_release'
        else
          'publisher_release_absent_from_catalog'
        end
        return result
      end

      row = rows.first
      publication = AssessmentReleaseIdentity.publication(row, repository, now: now, ambiguous: ambiguous)
      result['publication'] = publication
      gaps.concat(publication.fetch('gaps'))
      result['channel'] = row['prerelease'] ? 'prerelease' : 'stable'
      notes = row['body']
      if notes.is_a?(String) && !notes.strip.empty?
        result['notes_sha256'] = Digest::SHA256.hexdigest(notes)
      else
        gaps << 'publisher_release_notes_missing'
      end
      if publication['state'] == 'captured'
        result['source'] = AssessmentToolchainHistory.resolve_tag(http, publication.fetch('tag'),
          api: 'https://api.github.com/repos/' + repository, source: 'https://github.com/' + repository,
          failure: 'official_catalog')
      end
      result['state'] = 'bound' if gaps.empty?
      result
    rescue Failure => error
      result.merge('gaps' => gaps | [error.message])
    rescue KeyError, TypeError, ArgumentError
      result.merge('gaps' => gaps | ['publisher_record_invalid'])
    end

    def checkpoint(catalogs)
      { 'state' => 'catalogs_captured', 'catalogs_sha256' => Maintenance.digest(catalogs) }
    end

    def verify_capture!(report, directory, scope, policy, now:)
      ledger = AssessmentMetroGate.budget(report, directory)
      started = Time.iso8601(report.fetch('created_at'))
      deadline = Time.iso8601(ledger.fetch('deadline_at'))
      reader = AssessmentToolchainCatalog::RetainedResponses.new(directory, ledger)
      receipts = ledger.fetch('receipts')
      unless report['selection'] == scope && ledger.dig('binding', 'official_catalog_selection') == scope &&
             deadline > started && receipts.all? { |receipt| official_receipt?(receipt, started, deadline, now, policy) } &&
             report.fetch('assessments').empty? && report['assessment_prerequisite_complete'] == false &&
             report['official_catalog_checkpoint'] == checkpoint(report.fetch('catalogs'))
        raise Failure, 'Official catalog capture binding changed or expired'
      end

      reproduced = repositories.to_h do |name, repository|
        [name, collect(reader, name, repository, scope.fetch('adopted').fetch(name), scope, now: started)]
      end
      unless reader.replayed? && reader.replayed_failures? && reproduced == report['catalogs']
        raise Failure, 'Official catalog capture does not replay'
      end
      reproduced
    end

    def official_receipt?(receipt, started, deadline, now, policy)
      at = Time.iso8601(receipt.fetch('retrieved_at'))
      redirect = receipt['redirect']
      receipt.values_at('transport', 'transport_sha256', 'request_sha256') ==
        ['https', Maintenance.file_sha('/usr/bin/curl'), Maintenance.digest(nil)] &&
        started <= at && at <= deadline && (now - at).between?(0, policy.fetch('release_evidence_max_age_hours') * 3600) &&
        (!redirect || AssessmentToolchainCatalog.valid_delivery?(receipt.fetch('url'), redirect))
    end

    def verify!(source, report, directory, policy, now:)
      scope = selection(AssessmentInventory.capture(source))
      catalogs = verify_capture!(report, directory, scope, policy, now: now)
      expected_gaps = catalogs.flat_map { |name, catalog| catalog.fetch('gaps').map { |gap| "#{name}:#{gap}" } }.uniq.sort
      unless report['operation_state'] == 'assessment_packet_recorded' &&
             report['gaps'] == expected_gaps && report['state'] == (expected_gaps.empty? ? 'complete' : 'incomplete') &&
             report.dig('coverage', 'components') == repositories.keys.sort && report.dig('coverage', 'qualification_limit') == 0 &&
             report.fetch('selection_order').sort == repositories.keys.sort
        raise Failure, 'Official catalog gap report changed'
      end
    end
  end
end
