# frozen_string_literal: true

require_relative 'assessment_toolchain_history'

module Maintenance
  # Supplies official historical responses to the controlled default rotation.
  # Catalog pages may be scoped by the fixture. Exact stable release records,
  # tag objects, commits and intervals must still match the official packet.
  class AssessmentToolchainRotation
    BASELINE = '0.13.0'
    PUBLICATIONS = AssessmentToolchainPublications
    DEVELOPMENT = '0.14.0-dev-4632'
    PRERELEASE = '0.14.1-RC1'
    STABLE_PAIR = %w[0.14.0 0.14.1].freeze
    attr_reader :responses, :prerelease_controls

    def initialize(reference)
      unless reference.is_a?(Hash) && reference.except('prerelease_controls').keys.sort == %w[file packet_sha256] &&
             reference['file'].is_a?(String) && (!reference.key?('prerelease_controls') || reference['prerelease_controls'] == true)
        raise Failure, 'Invalid historical Toolchain rotation reference'
      end

      @prerelease_controls = reference['prerelease_controls']
      file = reference.fetch('file')
      @source = Source.new(File.expand_path('../../../..', file))
      @report, file, @seal = AssessmentPacket.read(@source.root, file)
      unless reference.except('prerelease_controls') == { 'file' => file, 'packet_sha256' => @seal } &&
             @report.dig('toolchain_historical_interval', 'state') == 'complete' &&
             @report['source_sha256'] == Maintenance.digest(@source.files) && @report['git'] == @source.git_identity &&
             @report['policy_sha256'] == @source.files.fetch('maintenance-policy.json').fetch('sha256')
        raise Failure, 'Historical Toolchain rotation source changed'
      end

      AssessmentToolchainHistory.verify!(@source, @report, File.dirname(file))
      @responses = @report.fetch('provider_evidence').to_h do |receipt|
        url, request, sha = receipt.values_at('url', 'request_sha256', 'sha256')
        raise Failure, 'Historical Toolchain rotation route changed' unless url.start_with?(PUBLICATIONS::API + '/') && request == Maintenance.digest(nil)

        body = File.join(File.dirname(file), 'evidence', sha + '.body')
        AssessmentPacket.reference!(body, sha)
        [[url, nil], File.binread(body)]
      end
    end

    def rehearse(source, http, catalog, now:)
      pins = JSON.parse(File.read(File.join(source.root, AssessmentToolchainBinding::PINS))).fetch('versions')
      baseline_version = prerelease_controls ? STABLE_PAIR.first : BASELINE
      pin = pins.fetch(baseline_version)
      unless catalog['baseline'] == baseline_version && AssessmentToolchainDistribution::WRAPPERS.keys.all? do |name|
        body = File.binread(File.join(source.root, name), AssessmentToolchainDistribution::LIMITS.fetch('wrapper_bytes') + 1)
        body.bytesize <= AssessmentToolchainDistribution::LIMITS.fetch('wrapper_bytes') &&
          AssessmentToolchainDistribution.wrapper_pins(body, baseline_version, name)['sha256'] == pin['distribution_sha256']
      end
        raise Failure, 'Historical Toolchain rotation baseline changed'
      end

      historical = retained_history(http, now: now)
      baseline = historical.fetch('releases').fetch(baseline_version)
      bind_catalog_record!(catalog.fetch('baseline_publication'), catalog.fetch('baseline_source_identity'), baseline)
      releases = catalog.fetch('releases')
      raise Failure, 'Historical Toolchain rotation catalog exceeds scope' unless releases.size.between?(1, AssessmentToolchainCatalog::MAX_VERSIONS)
      stable = historical.fetch('releases').keys - [baseline_version]
      unless releases.select { |release| release['channel'] == 'stable' }.map { |release| release['version'] }.sort == stable.sort
        raise Failure, 'Historical Toolchain rotation stable selection changed'
      end

      return rehearse_prerelease_controls(http, catalog, historical) if prerelease_controls

      rows = releases.map do |release|
        version = release.fetch('version')
        if stable.include?(version)
          record = historical.fetch('releases').fetch(version)
          bind_catalog_record!(release.fetch('publication'), release.fetch('source_identity'), record)
          interval = historical.fetch('intervals').find { |entry| entry.values_at('baseline', 'candidate') == [BASELINE, version] }
          row(release, interval, release.fetch('gaps'), 'retained_official')
        else
          AssessmentToolchainCatalog.rehearse_release(http, catalog, release).merge(
            'authority' => release['publication'] ? 'controlled_prerelease' : 'maven_listing_only')
        end
      end
      gaps = catalog.fetch('gaps') | rows.flat_map { |entry| entry.fetch('gaps') }
      { 'state' => gaps.empty? ? 'complete' : 'incomplete', 'retained_packet_sha256' => @seal,
        'baseline' => baseline, 'versions' => rows, 'gaps' => gaps }
    end

    def retained_history(http, now:)
      retained = @report.fetch('toolchain_historical_interval')
      unless prerelease_controls
        history = AssessmentToolchainHistory.collect(@source, http, now: now)
        raise Failure, 'Official historical Toolchain evidence changed' unless history == retained

        return history
      end

      pins = JSON.parse(File.read(File.join(@source.root, AssessmentToolchainBinding::PINS))).fetch('versions')
      trees = {}
      releases = STABLE_PAIR.to_h do |version|
        [version, AssessmentToolchainHistory.capture(http, version, pins.fetch(version), now: now, trees: trees)]
      end
      interval = AssessmentToolchainHistory.interval(http, *STABLE_PAIR, releases, trees)
      expected = retained.fetch('intervals').find { |entry| entry.values_at('baseline', 'candidate') == STABLE_PAIR }
      unless releases == retained.fetch('releases').slice(*STABLE_PAIR) && interval == expected
        raise Failure, 'Official adjacent Toolchain evidence changed'
      end

      { 'releases' => releases, 'intervals' => [interval] }
    end

    def rehearse_prerelease_controls(http, catalog, historical)
      inventory = catalog.fetch('prerelease_eligibility')
      diagnostic = AssessmentToolchainPrereleases.release_for(inventory, DEVELOPMENT)
      raise Failure, 'Historical Toolchain development listing is missing' unless diagnostic

      refused = AssessmentToolchainPrereleases.assess(inventory, diagnostic)
      decision = AssessmentToolchainPrereleases.decision(refused)
      unless decision && decision['reason'] == AssessmentToolchainPrereleases::DEVELOPMENT_ONLY &&
             catalog.fetch('releases').none? { |release| release['version'] == DEVELOPMENT }
        raise Failure, 'Historical Toolchain development release bypassed prerelease eligibility'
      end

      prerelease = catalog.fetch('releases').find { |release| release['version'] == PRERELEASE }
      raise Failure, 'Controlled Toolchain prerelease is missing' unless prerelease

      accepted = AssessmentToolchainPrereleases.assess(inventory, prerelease)
      from, to = STABLE_PAIR
      rc_notes = AssessmentToolchainIntervalNotes.assess(http, catalog.fetch('notes_inventory'), from, PRERELEASE)
      rc_interval = AssessmentToolchainCatalog.rehearse_release(http, catalog, prerelease)
      stable = catalog.fetch('releases').find { |release| release['version'] == to }
      raise Failure, 'Historical adjacent Toolchain release is missing' unless stable

      bind_catalog_record!(stable.fetch('publication'), stable.fetch('source_identity'), historical.fetch('releases').fetch(to))
      stable_gate = AssessmentToolchainPrereleases.assess(inventory, stable)
      stable_notes = AssessmentToolchainIntervalNotes.assess(http, catalog.fetch('notes_inventory'), from, to)
      stable_interval = historical.fetch('intervals').first
      gaps = catalog.fetch('gaps') | accepted.fetch('gaps') | rc_notes.fetch('gaps') |
        rc_interval.fetch('gaps') | stable_gate.fetch('gaps') | stable_notes.fetch('gaps') | stable_interval.fetch('gaps')
      { 'state' => gaps.empty? ? 'complete' : 'incomplete', 'retained_packet_sha256' => @seal,
        'maven_only_development' => refused.merge('decision' => decision),
        'controlled_prerelease' => accepted.merge('baseline' => from, 'notes_interval' => rc_notes, 'interval' => rc_interval.fetch('interval', nil)),
        'adjacent_stable' => stable_gate.merge('baseline' => from, 'notes_interval' => stable_notes, 'interval' => stable_interval,
          'development_versions' => inventory.fetch('maven_only_development_versions')),
        'gaps' => gaps }
    end

    def row(release, interval, gaps, authority)
      release.slice('version', 'channel', 'tag', 'publication', 'source_identity').merge(
        'interval' => interval, 'state' => gaps.empty? ? 'publication_and_interval_bound' : 'incomplete',
        'gaps' => gaps, 'authority' => authority)
    end

    def bind_catalog_record!(publication, identity, record)
      source = record.fetch('source')
      AssessmentReleaseIdentity.validate!(identity, PUBLICATIONS::REPOSITORY, source.fetch('tag'))
      fields = %w[tag release_id url published_at record_sha256]
      unless publication.values_at(*fields) == record.fetch('publication').values_at(*fields) &&
             identity['expected_object_sha'] == source['commit'] && identity['tag_object_sha'] == source['tag_object']
        raise Failure, 'Historical Toolchain catalog publication or tag differs from the official capture'
      end
    end

    def verify!(source, report, directory, fixture)
      http, started = AssessmentToolchainCatalog.verification_input(report, directory, fixture_sha: fixture.reference.fetch('sha256'), rotation: true)
      catalog = AssessmentToolchainCatalog.collect(http, report.dig('inventory', 'baseline', 'toolchain'), now: started,
        interval_notes: prerelease_controls, prerelease_eligibility: prerelease_controls)
      result = rehearse(source, http, catalog, now: started)
      unless http.replayed? && report.dig('catalogs', 'toolchain') == catalog && report['toolchain_rotation_upstream'] == result
        raise Failure, 'Historical Toolchain rotation evidence does not replay'
      end
    end

    def self.route?(url)
      url.is_a?(String) && (url.start_with?(PUBLICATIONS::API + '/', PUBLICATIONS::ROOT + '/') ||
        url == PUBLICATIONS::SOURCE + '.git' || AssessmentToolchainBuildInfo.source_version(url))
    end
  end
end
