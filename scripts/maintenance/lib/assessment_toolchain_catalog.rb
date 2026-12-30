# frozen_string_literal: true

require_relative 'assessment_toolchain_binding'
require_relative 'dependency_patch'

module Maintenance
  module AssessmentToolchainCatalog
    PUBLICATIONS = AssessmentToolchainPublications
    MODE = 'controlled_toolchain_catalog'
    LIVE_SELECTION = { 'mode' => 'toolchain_catalog_only', 'component' => 'toolchain' }.freeze
    MAX_VERSIONS = 8
    module_function

    def collect(http, pin, now:, catalog_only: false, interval_notes: false, prerelease_eligibility: false, verify_source_refs: false)
      repository = PUBLICATIONS::REPOSITORY
      seed = AssessmentCatalog.collect(http, repository, pin, now: now, audit_toolchain: catalog_only,
        toolchain_interval_notes: interval_notes, toolchain_prerelease_eligibility: prerelease_eligibility, verify_source_refs: verify_source_refs)
      catalog = AssessmentCatalog.channels(http, repository, pin, seed,
        maven: [{ 'coordinate' => PUBLICATIONS::COORDINATE, 'registry' => PUBLICATIONS::REGISTRY }],
        recover_toolchain: !catalog_only, audit_toolchain: catalog_only, now: now,
        toolchain_prerelease_eligibility: prerelease_eligibility)
      catalog['notes_inventory'] ||= AssessmentToolchainIntervalNotes.inventory(nil, now: now) if interval_notes
      catalog['prerelease_eligibility'] ||= AssessmentToolchainPrereleases.inventory(nil, nil, nil, nil) if prerelease_eligibility
      catalog
    end

    def check_live_baseline(source, http, catalog, now:)
      { 'state' => 'bound', 'baseline' => verify_baseline(source, http, catalog, now: now), 'gaps' => [] }
    rescue Failure => error
      { 'state' => 'incomplete', 'gaps' => [error.message] }
    rescue KeyError, TypeError
      { 'state' => 'incomplete', 'gaps' => ['toolchain_baseline_evidence_unavailable'] }
    end

    def live_selection(historical_build = nil, archive_proof: nil)
      return LIVE_SELECTION unless historical_build

      unless AssessmentReleaseNames.strict?(historical_build.to_s) && AssessmentToolchainBuildInfo::DEV_VERSION.match?(historical_build)
        raise Failure, 'Historical Toolchain build must be an exact development version'
      end

      selection = LIVE_SELECTION.merge('historical_build' => historical_build)
      if archive_proof
        unless archive_proof == { 'mode' => 'publisher' } ||
               (archive_proof.is_a?(Hash) && archive_proof.keys.sort == %w[file mode] && archive_proof['mode'] == 'local_file' &&
                archive_proof['file'].is_a?(String) && File.expand_path(archive_proof['file']) == archive_proof['file'])
          raise Failure, 'Invalid historical Toolchain archive selection'
        end

        selection['archive_proof'] = archive_proof
      end
      selection
    end

    def historical_build!(source, build)
      live_selection(build)
      baseline, = AssessmentToolchainBinding.baseline_pin(source)
      unless Gem::Version.new(build) < Gem::Version.new(baseline)
        raise Failure, 'Historical Toolchain build must precede the adopted pin'
      end
    end

    def check_historical_build(http, catalog, version)
      result = { 'state' => 'incomplete', 'version' => version, 'publication_scope' => 'maven_listing_only', 'gaps' => [] }
      coverage = catalog.fetch('channel_coverage', {})
      unless coverage.values_at('github_listing_complete', 'maven_listing_complete') == [true, true]
        raise Failure, 'toolchain_historical_build_catalog_evidence_incomplete'
      end
      if coverage.fetch('github_publications').any? { |record| record['version'] == version }
        raise Failure, 'toolchain_historical_build_already_has_github_publication'
      end

      maven = AssessmentCatalog.maven_reference('coordinate' => PUBLICATIONS::COORDINATE, 'registry' => PUBLICATIONS::REGISTRY)
      versions, _, sha = AssessmentCatalog.maven_versions(http, maven)
      unless sha == coverage.fetch('maven_listing_sha256') && versions.count(version) == 1
        raise Failure, 'toolchain_historical_build_maven_listing_unbound'
      end

      result['maven_listing'] = maven.merge('sha256' => sha, 'version' => version)
      companion = result['build_info'] = PUBLICATIONS.development_source(http, version)
      raise Failure, companion.fetch('reason') unless companion['state'] == 'build_info_revision_resolved'

      checksum = result['archive_checksum'] = AssessmentToolchainDistribution.collect(http, companion)
      raise Failure, checksum.fetch('reason') unless checksum['state'] == 'declared_checksum_corroborated'

      result.merge('state' => 'source_and_checksum_observed')
    rescue Failure => error
      result.merge('gaps' => [error.message])
    end

    def rehearse(source, http, catalog, now:)
      result = { 'state' => 'incomplete', 'baseline' => nil, 'versions' => [], 'gaps' => [] }
      releases = catalog.fetch('releases')
      raise Failure, 'toolchain_rehearsal_version_limit' unless releases.size.between?(1, MAX_VERSIONS)

      result['baseline'] = verify_baseline(source, http, catalog, now: now)
      result['versions'] = releases.map { |release| rehearse_release(http, catalog, release) }
      result['gaps'] = catalog.fetch('gaps') | result['versions'].flat_map { |entry| entry.fetch('gaps') }
      result['state'] = 'complete' if result['gaps'].empty?
      result
    rescue Failure => error
      result.merge('gaps' => [error.message])
    end

    def rehearse_release(http, catalog, release)
      entry = release.slice('version', 'channel', 'tag', 'publication', 'notes_sha256', 'toolchain_publication_recovery')
      gaps = release.fetch('gaps')
      if gaps.empty?
        interval = AssessmentCatalog.interval(http, PUBLICATIONS::REPOSITORY, catalog.fetch('baseline_tag'), release,
          baseline_identity: catalog.fetch('baseline_source_identity'))
        entry['interval'] = interval.slice('state', 'baseline_commit', 'candidate_commit', 'source_identity').merge(
          'sha256' => Maintenance.digest(interval), 'changed_file_count' => interval.fetch('files').size)
        gaps = interval.fetch('gaps')
      end
      entry.merge('state' => gaps.empty? ? 'publication_and_interval_bound' : 'incomplete', 'gaps' => gaps)
    end

    def verify_baseline(source, http, catalog, now:)
      version, pin = AssessmentToolchainBinding.baseline_pin(source)
      tag = 'v' + version
      raise Failure, 'toolchain_rehearsal_adopted_pin_mismatch' unless catalog.values_at('baseline', 'baseline_tag') == [version, tag]

      body = http.get(pin.fetch('release_api'), json: false, max_bytes: PUBLICATIONS::LIMITS.fetch('github_bytes'))
      raise Failure, 'toolchain_pinned_release_digest_mismatch' unless Digest::SHA256.hexdigest(body) == pin.fetch('release_response_sha256')

      record = PUBLICATIONS.parse_object(body)
      publication = AssessmentReleaseIdentity.publication(record, PUBLICATIONS::REPOSITORY, now: now)
      notes = record['body']
      listed = catalog.fetch('baseline_publication')
      fields = %w[state tag release_id url published_at]
      unless publication.values_at(*fields) == listed.values_at(*fields) && record['prerelease'] == false &&
             publication.values_at('tag', 'url', 'published_at') == [tag, pin['release_url'], pin['published_at']] &&
             notes.is_a?(String) && !notes.strip.empty? && Digest::SHA256.hexdigest(notes) == listed['notes_sha256']
        raise Failure, 'toolchain_rehearsal_baseline_publication_mismatch'
      end

      identity = catalog.fetch('baseline_source_identity')
      AssessmentReleaseIdentity.validate!(identity, PUBLICATIONS::REPOSITORY, tag)
      revision = AssessmentCatalog.commit(http, PUBLICATIONS::REPOSITORY, tag)
      raise Failure, 'baseline_source_tag_identity_mismatch' unless identity['expected_object_sha'] == revision

      { 'version' => version, 'publication' => listed, 'pinned_release_response_sha256' => pin.fetch('release_response_sha256'),
        'revision' => revision, 'distribution_sha256' => pin.fetch('distribution_sha256') }
    end

    def verify!(source, report, directory, fixture)
      http, started = verification_input(report, directory, fixture_sha: fixture.reference.fetch('sha256'))
      catalog = collect(http, report.dig('inventory', 'baseline', 'toolchain'), now: started)
      result = rehearse(source, http, catalog, now: started)
      unless http.replayed? && report.dig('catalogs', 'toolchain') == catalog && report['toolchain_catalog_rehearsal'] == result
        raise Failure, 'Toolchain catalog or interval evidence does not replay'
      end
    end

    def verify_live!(source, report, directory)
      build = report.dig('selection', 'historical_build')
      archive_proof = report.dig('selection', 'archive_proof')
      unless report['selection'] == live_selection(build, archive_proof: archive_proof) && !report['rotation_fixture'] &&
             report['assessment_prerequisite_complete'] == false && report.dig('coverage', 'qualification_limit') == 0
        raise Failure, 'Invalid live Toolchain catalog scope'
      end

      version, pin = AssessmentToolchainBinding.baseline_pin(source)
      historical_build!(source, build) if build
      git_url = PUBLICATIONS::SOURCE + '.git'
      pages = (1..4).map { |page| PUBLICATIONS::API + "/releases?per_page=100&page=#{page}" }
      read_only_urls = pages + [pin.fetch('release_api'), PUBLICATIONS::ROOT + '/maven-metadata.xml',
        PUBLICATIONS::API + '/commits/' + CGI.escape('refs/tags/v' + version)]
      archive_url = if build && archive_proof&.fetch('mode') == 'publisher'
                      AssessmentToolchainDistribution.base_url(build) + '-dist.tgz'
                    end
      artifact_urls = []
      if build
        prefix = AssessmentToolchainDistribution.base_url(build)
        artifact_urls = [AssessmentToolchainBuildInfo.source_url(build), prefix + '-wrapper', prefix + '-wrapper.bat', prefix + '-dist.tgz.sha256']
        revision = report.dig('toolchain_historical_build', 'build_info', 'companion_source_claim', 'revision')
        read_only_urls << PUBLICATIONS::API + '/commits/' + revision if revision.to_s.match?(AssessmentReleaseIdentity::SHA)
        read_only_urls.concat(artifact_urls)
      end
      read_only_urls << archive_url if archive_url
      transport = { 'git_ls_remote_tags' => Maintenance.file_sha('/usr/bin/git'), 'https' => Maintenance.file_sha('/usr/bin/curl') }
      receipts = report.fetch('provider_evidence')
      requests = 0
      unless receipts.all? do |receipt|
        url = receipt.fetch('url')
        next false unless url == git_url || read_only_urls.include?(url)

        route = url == git_url ? 'git_ls_remote_tags' : 'https'
        redirect = receipt['redirect']
        requests += redirect ? 2 : 1
        request = receipt.fetch('request_sha256')
        receipt.values_at('transport', 'transport_sha256') == [route, transport.fetch(route)] &&
          (request == Maintenance.digest(nil) || archive_url == url && request == Maintenance.digest(AssessmentHTTP::TOOLCHAIN_ARCHIVE_HEAD)) &&
          (!redirect || (artifact_urls.include?(url) || archive_url == url) && valid_delivery?(url, redirect)) &&
          (route != 'git_ls_remote_tags' || receipt['deriver_sha256'] == Maintenance.file_sha(File.join(__dir__, 'assessment_git.rb')))
      end
        raise Failure, 'Live Toolchain catalog provider route changed'
      end
      raise Failure, 'Live Toolchain catalog omits provider hops' if requests > report.fetch('provider_requests')
      failed_routes = (read_only_urls + [git_url]).map { |url| Digest::SHA256.hexdigest(url) }
      unless report.fetch('provider_failures').all? { |failure| failed_routes.include?(failure.fetch('url_sha256')) }
        raise Failure, 'Live Toolchain catalog failure route changed'
      end

      http, started = verification_input(report, directory, catalog_only: true, historical_build: build, archive_proof: archive_proof)
      catalog = collect(http, version, now: started, catalog_only: true)
      baseline = check_live_baseline(source, http, catalog, now: started)
      historical = check_historical_build(http, catalog, build) if build
      archive = AssessmentToolchainBinding.prove_development_archive(http, historical, local_file: archive_proof['file']) if archive_proof
      unless http.replayed? && report.dig('catalogs', 'toolchain') == catalog && report['toolchain_catalog_only'] == baseline &&
             report['toolchain_historical_build'] == historical && report['toolchain_archive_proof'] == archive
        raise Failure, 'Live Toolchain catalog evidence does not replay'
      end
    end

    def valid_delivery?(url, redirect)
      delivery = AssessmentToolchainDelivery
      path = delivery.redirect_path(url) || delivery.archive_path(url)
      path && redirect == { 'status' => 307, 'host' => delivery::DELIVERY_HOST, 'path' => delivery::DELIVERY_ROOT + path, 'physical_requests' => 2 }
    end

    def verification_input(report, directory, fixture_sha: nil, history: nil, rotation: false, catalog_only: false, historical_build: nil, archive_proof: nil, metro_history: nil)
      components = if rotation
                     ((ReleaseWatch::REPOSITORIES.keys - ['skie']) | ReleaseWatch::SWIFT_PACKAGES.keys).sort
                   else
                     [metro_history ? 'metro' : 'toolchain']
                   end
      component = metro_history ? 'metro' : 'toolchain'
      unless report['operation_state'] == 'assessment_packet_recorded' && report.fetch('assessments').empty? &&
             report.dig('inventory', 'baseline', component) && report.fetch('catalogs').keys.sort == components
        raise Failure, 'Invalid historical catalog evidence scope'
      end

      ledger_path = File.join(directory, 'evidence', 'provider-budget.json')
      ledger = JSON.parse(DependencyPatch.input(ledger_path))
      requests, bytes = report.values_at('provider_requests', 'provider_charged_bytes')
      unless ledger.delete('sha256') == Maintenance.digest(ledger) && ledger['schema'] == 1 &&
             ledger.fetch('binding').values_at('run_id', 'git', 'source_sha256', 'policy_sha256', 'fixture_sha256', 'toolchain_history') ==
               [report['run_id'], report['git'], report['source_sha256'], report['policy_sha256'], fixture_sha, history] &&
             ledger.fetch('binding')['toolchain_catalog_only'] == (catalog_only ? true : nil) &&
             ledger.fetch('binding')['toolchain_historical_build'] == historical_build &&
             ledger.fetch('binding')['toolchain_archive_proof'] == archive_proof &&
             ledger.fetch('binding')['metro_history'] == metro_history &&
             ledger.values_at('request_limit', 'byte_limit', 'requests', 'charged_bytes', 'receipts', 'failures') ==
               [AssessmentPublicationQueue::ASSESSMENT_REQUESTS, AssessmentPublicationQueue::ASSESSMENT_BYTES,
                requests, bytes, report['provider_evidence'], report['provider_failures']] &&
             requests.is_a?(Integer) && requests.between?(ledger.fetch('receipts').size, ledger.fetch('request_limit')) &&
             bytes.is_a?(Integer) && bytes.between?(ledger.fetch('receipts').sum { |receipt| receipt.fetch('bytes') }, ledger.fetch('byte_limit'))
        raise Failure, 'Toolchain catalog provider ledger changed'
      end

      now = Time.iso8601(report.fetch('created_at'))
      deadline = Time.iso8601(ledger.fetch('deadline_at'))
      unless deadline > now &&
             ledger.fetch('receipts').all? { |receipt| Time.iso8601(receipt.fetch('retrieved_at')).between?(now, deadline) }
        raise Failure, 'Toolchain catalog receipts outside the assessment window'
      end

      if rotation
        route = AssessmentToolchainRotation.method(:route?)
        ledger['receipts'] = ledger.fetch('receipts').select { |receipt| route.call(receipt.fetch('url')) }
        # Failures retain a canonical URL without its query string. The body
        # reader still checks the exact original request digest.
        ledger['failures'] = ledger.fetch('failures').select { |failure| route.call(failure.fetch('url')) }
      end
      [RetainedResponses.new(directory, ledger), now]
    end

    # Packet verification interprets the same receipts with the same catalog
    # code. It cannot fill a missing receipt from the original fixture.
    class RetainedResponses
      attr_reader :output

      def initialize(directory, ledger)
        @output = File.join(directory, 'evidence')
        @receipts = ledger.fetch('receipts').group_by { |receipt| receipt.values_at('url', 'request_sha256') }
        @failures = ledger.fetch('failures').group_by { |failure| failure.values_at('url_sha256', 'request_sha256') }
        @seen = []
        @seen_failures = {}
        @unrecorded = false
      end

      def get(url, json: true, max_bytes: AssessmentHTTP::MAX_BYTES, seconds: nil)
        raw = body(url, max_bytes)
        json ? JSON.parse(raw) : raw
      rescue JSON::ParserError
        raise Failure, 'provider_malformed_json'
      end

      def tag_refs(repository)
        body("https://github.com/#{repository}.git", AssessmentHTTP::MAX_BYTES)
      end

      def toolchain_archive_metadata(url)
        JSON.parse(body(url, AssessmentHTTP::TOOLCHAIN_ARCHIVE_METADATA_BYTES, AssessmentHTTP::TOOLCHAIN_ARCHIVE_HEAD))
      end

      def toolchain_archive_body(url, bytes)
        body(url, bytes)
      end

      def replayed?
        !@unrecorded && @seen.uniq.sort == @receipts.keys.sort
      end

      def replayed_failures?
        @failures.keys.all? { |key| @seen_failures[key] }
      end

      private

      def body(url, max_bytes, request = nil)
        request_sha = Maintenance.digest(request)
        key = [url, request_sha]
        failure_key = [Digest::SHA256.hexdigest(url), request_sha]
        @seen_failures[failure_key] = true if @failures.key?(failure_key)
        records = @receipts.fetch(key, [])
        if records.one?
          receipt = records.first
          sha = receipt.fetch('sha256')
          path = File.join(@output, sha + '.body')
          AssessmentPacket.reference!(path, sha)
          raw = File.binread(path, max_bytes + 1)
          raise Failure, 'provider_response_size' if raw.bytesize > max_bytes

          @seen << key
          return raw
        end
        failures = @failures.fetch(failure_key, [])
        raise Failure, failures.last.fetch('reason') if records.empty? && !failures.empty?

        @unrecorded = true
        raise Failure, 'Toolchain catalog receipt missing or ambiguous'
      end
    end
  end
end
