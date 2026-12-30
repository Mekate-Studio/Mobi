# frozen_string_literal: true

require_relative 'assessment_toolchain_history'
require_relative 'assessment_swift_provider'
require_relative 'assessment_metro_gate'
require 'shellwords'

module Maintenance
  # Connect the historical Swift resolution to the exact GitHub releases and
  # source objects. The retained Xcode inputs belong to the Mobi adoption commits.
  class AssessmentSwiftHistory
    MANIFEST = 'ios-app/Dependencies/Package.swift'
    LOCK = AssessmentSwiftResolver::LOCK
    MANIFEST_VARIANTS = %w[Package.swift Package@swift-6.0.swift].freeze
    PROFILES = {
      'clocks' => { label: 'Clocks', identity: 'swift-clocks', candidate_publication: '2026-08-27T20:26:44Z', commits: 10,
        phases: {
          'baseline' => { 'version' => '1.0.6', 'revision' => 'cc46202b53476d64e824e0b6612da09d84ffde8e',
            'mobi_commit' => '8da37587f6e17bec7f9884ea14932117792351c6', 'selected_manifest' => 'Package@swift-6.0.swift', 'tools' => '6.0.0' },
          'candidate' => { 'version' => '1.1.1', 'revision' => '82440fa0a8b1c381a6d1e8e0fc7bbba53ec63204',
            'mobi_commit' => 'a77f3524245416b527f8b0d3dda39d084e1fcb48', 'selected_manifest' => 'Package.swift', 'tools' => '6.4.0' }
        } },
      'concurrency_extras' => { label: 'Concurrency Extras', identity: 'swift-concurrency-extras',
        candidate_publication: '2026-10-14T', commits: 20, workspace_evidence: true, single_candidate_manifest: true,
        phases: {
          'baseline' => { 'version' => '1.3.2', 'revision' => '5a3825302b1a0d744183200915a47b508c828e6f',
            'mobi_commit' => 'e17cba8b632c9a5d7f89b34d3b117df530cc1278', 'selected_manifest' => 'Package@swift-6.0.swift', 'tools' => '6.0.0' },
          'candidate' => { 'version' => '1.4.3', 'revision' => '8a4260f7373493435bd21194585c95b72bfdd401',
            'mobi_commit' => '75a4a2fb51a1d317eea63db42825e99198d26dd4', 'selected_manifest' => 'Package.swift', 'tools' => '6.0.0' }
        } }
    }.freeze
    RETRYABLE = /\Aprovider_(?:network_failure|rate_limit_backoff|retry_after_active|http_(?:429|5\d\d))\z/
    MAX_LOCAL_BYTES = 192 * 1024
    LOCAL_GIT = AssessmentSwiftProvider::LOCAL_GIT.merge('GIT_NO_LAZY_FETCH' => '1').freeze

    class ProviderInterrupted < Failure; end

    attr_reader :component, :label

    def initialize(component, input, paired_qualification: false)
      @component = component
      @paired_qualification = paired_qualification
      @profile = PROFILES.fetch(component)
      @label, @identity, @phases = @profile.values_at(:label, :identity, :phases)
      @repository = 'pointfreeco/' + @identity
      @source = 'https://github.com/' + @repository
      @missing_evidence = "historical_#{component}_retained_evidence_changed"
      @workspace_evidence = @profile[:workspace_evidence]
      unless input.is_a?(Hash) && input.keys.sort == @phases.keys.sort
        raise Failure, "Historical #{label} rotation requires both retained Xcode phases"
      end

      fields = %w[lock_base64 manifest_dump_base64 manifests resolve_line]
      fields += @workspace_evidence ? %w[manifest_trace_base64 workspace_state_base64] : ['resolve_exit']
      @retained = input.to_h do |phase, entry|
        unless entry.is_a?(Hash) && entry.keys.sort == fields.sort &&
               entry.fetch('manifests').keys.sort == manifest_paths(phase).sort
          raise Failure, "Invalid historical #{label} Xcode evidence"
        end
        retained = { 'lock' => decode(entry.fetch('lock_base64')), 'dump' => decode(entry.fetch('manifest_dump_base64')),
          'manifests' => entry.fetch('manifests').transform_values { |encoded| decode(encoded) },
          'resolve_line' => entry.fetch('resolve_line') }
        if @workspace_evidence
          retained['workspace'] = decode(entry.fetch('workspace_state_base64'))
          retained['trace'] = decode(entry.fetch('manifest_trace_base64'))
        else
          retained['resolve_exit'] = entry.fetch('resolve_exit')
        end
        [phase, retained]
      end
    rescue ArgumentError, KeyError, TypeError, NoMethodError
      raise Failure, "Invalid historical #{label} Xcode evidence"
    end

    def report_key
      "#{component}_rotation_upstream"
    end

    def readiness
      paired_qualification? ? 'historical_clocks_upstream_and_paired_checks' : "historical_#{component}_upstream_only"
    end

    def paired_qualification?
      @paired_qualification
    end

    def manifest_paths(phase)
      @profile[:single_candidate_manifest] && phase == 'candidate' ? ['Package.swift'] : MANIFEST_VARIANTS
    end

    def decode(encoded)
      data = Base64.strict_decode64(encoded)
      raise Failure, "Historical #{label} retained input exceeds its byte limit" unless data.bytesize.between?(1, MAX_LOCAL_BYTES)

      data
    end

    def collect(source, http, inventory, now:)
      collect_evidence(source, http, inventory, now: now)
    rescue Failure => error
      raise ProviderInterrupted, error.message if error.message.match?(RETRYABLE)

      { 'state' => 'incomplete', 'gaps' => [error.message] }
    rescue ArgumentError, KeyError, TypeError, JSON::ParserError
      { 'state' => 'incomplete', 'gaps' => ["historical_#{component}_provider_or_retained_evidence_invalid"] }
    end

    def collect_evidence(source, http, inventory, now:)
      pins = inventory.fetch('baseline')
      phase = paired_qualification? ? 'baseline' : 'candidate'
      raise Failure, "Historical #{label} selected pin changed" unless pins[component] == @phases.fetch(phase).fetch('version')

      local = local_inputs(source)
      charge = [0]
      trees = {}
      endpoints = @phases.to_h do |phase, pin|
        endpoint, trees[phase] = upstream_endpoint(http, @repository, pin.fetch('version'), pin.fetch('revision'),
          @retained.fetch(phase).fetch('manifests'), charge, now: now,
          publication_date: phase == 'candidate' ? @profile.fetch(:candidate_publication) : nil)
        [phase, local.fetch(phase).merge(endpoint)]
      end
      baseline, candidate = endpoints.values_at('baseline', 'candidate')
      interval = source_interval(http, @repository, baseline, candidate, trees, @profile.fetch(:commits))
      { 'state' => 'complete', 'gaps' => [], 'endpoints' => endpoints, 'unchanged_pins' => baseline.fetch('pin_count') - 1,
        'interval' => interval }
    end

    def qualification_inputs(source, result)
      before, after = result.fetch('endpoints').values_at('baseline', 'candidate')
      paths = { MANIFEST => 'mobi_manifest_sha256', LOCK => 'lock_sha256' }
      unless paths.all? { |path, key| source.files.dig(path, 'sha256') == before.fetch(key) }
        raise Failure, 'Historical Clocks baseline manifest or lock differs from the original adoption preimage'
      end

      selection = { 'identity' => @identity, 'baseline' => before.fetch('version'),
        'version' => after.fetch('version'), 'revision' => after.fetch('revision') }
      edits = AssessmentPatch.prepare(source, component, selection.fetch('baseline'),
        { 'version' => selection.fetch('version') }, { 'candidate_commit' => selection.fetch('revision') },
        swift_lock: @retained.fetch('candidate').fetch('lock'))
      exact_content = edits.all? do |edit|
        key = paths.fetch(edit.fetch('path'))
        edit.values_at('before_sha256', 'after_sha256') == [before.fetch(key), after.fetch(key)]
      end
      unless edits.map { |edit| edit.fetch('path') }.sort == paths.keys.sort && exact_content
        raise Failure, 'Historical Clocks qualification patch differs from the exact adopted manifest and lock'
      end

      [{ 'component' => component, 'selection' => selection, 'patch_sha256' => Maintenance.digest(edits) }, edits]
    end

    def local_inputs(source)
      verify_mobi_ancestry(source, @phases.fetch('candidate').fetch('mobi_commit'))

      result = {}; manifests = {}; locks = {}
      @phases.each do |phase, pin|
        retained = @retained.fetch(phase)
        commit = pin.fetch('mobi_commit')
        lock = retained.fetch('lock')
        manifests[phase] = git_blob(source, commit, MANIFEST)
        raise Failure, @missing_evidence unless lock.b == git_blob(source, commit, LOCK).b

        locks[phase] = AssessmentSwiftProvider.lock(lock)
        pins = locks.fetch(phase).fetch('pins')
        selected = pins.fetch(@identity)
        resolved = retained.fetch('resolve_line')
        unless pins.size == 16 && selected.values_at('version', 'revision', 'repository') == [pin.fetch('version'), pin.fetch('revision'), @source] &&
               resolved == "#{@identity}: #{@source} @ #{pin.fetch('version')}"
          raise Failure, @missing_evidence
        end
        dump = JSON.parse(retained.fetch('dump'))
        selected_path = pin.fetch('selected_manifest')
        profiles = retained.fetch('manifests').transform_values { |body| tools_version(body) }
        unless dump.values_at('name', 'toolsVersion') == [@identity, { '_version' => pin.fetch('tools') }] &&
               profiles.select { |_, version| version == Gem::Version.new(pin.fetch('tools')) }.keys == [selected_path]
          raise Failure, "Historical #{label} selected manifest profile differs from the retained dump"
        end
        result[phase] = pin.merge('lock_sha256' => locks.fetch(phase).fetch('sha256'), 'pin_count' => pins.size,
          'mobi_manifest_sha256' => Digest::SHA256.hexdigest(manifests.fetch(phase)),
          'manifest_dump_sha256' => Digest::SHA256.hexdigest(retained.fetch('dump')), 'xcode_resolved_package' => resolved)
        if @workspace_evidence
          result[phase].merge!(workspace_and_manifest(retained, pins, selected_path))
        elsif retained.fetch('resolve_exit') != 0
          raise Failure, @missing_evidence
        end
      end
      old_manifest, new_manifest = manifests.values_at('baseline', 'candidate')
      old, new = locks.values_at('baseline', 'candidate').map { |lock| lock.fetch('pins') }
      before, after = @phases.values.map { |pin| ".package(url: \"#{@source}\", exact: \"#{pin.fetch('version')}\")" }
      unless old.except(@identity) == new.except(@identity) && old_manifest.scan(before).one? &&
             old_manifest.sub(before, after) == new_manifest
        raise Failure, "Historical #{label} Xcode inputs contain an unrelated dependency change"
      end
      result
    end

    def verify_mobi_ancestry(source, candidate)
      head = source.git_identity.fetch('head')
      _, status = Open3.capture2(LOCAL_GIT, '/usr/bin/git', '-C', source.root, 'merge-base', '--is-ancestor', candidate, head, unsetenv_others: true)
      raise Failure, "Historical #{label} adoption is missing from this Mobi checkout" unless status.success?
    end

    def verify_workspace(workspace, pins)
      dependencies = JSON.parse(workspace).fetch('object').fetch('dependencies')
      remote = dependencies.select { |row| row.dig('packageRef', 'kind') == 'remoteSourceControl' }
      checkouts = remote.to_h do |row|
        reference = row.fetch('packageRef')
        state = row.fetch('state')
        raise Failure, @missing_evidence unless state['name'] == 'sourceControlCheckout'

        [reference.fetch('identity'), state.fetch('checkoutState').slice('revision', 'version').merge(
          'repository' => reference.fetch('location').delete_suffix('.git'))]
      end
      raise Failure, @missing_evidence unless checkouts.size == remote.size && checkouts == pins

      Digest::SHA256.hexdigest(workspace)
    end

    def verify_manifest_trace(trace, selected_path)
      files = trace.lines.filter_map do |line|
        next unless line.include?('/swift-frontend ') && line.include?(' -primary-file ')

        args = Shellwords.split(line)
        File.basename(args.fetch(args.index('-primary-file') + 1))
      end.uniq
      unless files == [selected_path]
        raise Failure, "Historical #{label} SwiftPM selected a different package manifest"
      end

      Digest::SHA256.hexdigest(trace)
    end

    def workspace_and_manifest(retained, pins, selected_path)
      { 'xcode_workspace_sha256' => verify_workspace(retained.fetch('workspace'), pins),
        'manifest_selection_trace_sha256' => verify_manifest_trace(retained.fetch('trace'), selected_path) }
    end

    def tools_version(body)
      header = body.lines.first.to_s
      version = header[/\A\/\/\s*swift-tools-version:\s*(\d+\.\d+(?:\.\d+)?)\s*\z/, 1]
      raise Failure, "Historical #{label} package manifest has no supported Swift tools declaration" unless version

      Gem::Version.new(version)
    end

    def git_blob(source, commit, path)
      out = AssessmentSwiftResolver.local_git(LOCAL_GIT, '-C', source.root, 'cat-file', 'blob', "#{commit}:#{path}")
      raise Failure, "Historical #{label} Mobi Git blob unavailable" unless out.bytesize.between?(1, MAX_LOCAL_BYTES)

      out
    end

    def release(http, repository, version, now:, publication_date: nil)
      url = api_for(repository) + '/releases/tags/' + version
      raw = http.get(url, max_bytes: 256 * 1024, json: false)
      record = AssessmentToolchainPublications.parse_object(raw)
      publication = AssessmentReleaseIdentity.publication(record, repository, now: now)
      notes = record['body']
      unless publication['tag'] == version && record['prerelease'] == false && notes.is_a?(String) && !notes.strip.empty? &&
             (!publication_date || publication.fetch('published_at').start_with?(publication_date))
        raise Failure, "Historical #{label} official release record differs from the retained adoption review"
      end

      publication.merge('response_sha256' => Digest::SHA256.hexdigest(raw), 'notes_sha256' => Digest::SHA256.hexdigest(notes))
    end

    def api_for(repository)
      'https://api.github.com/repos/' + repository
    end

    def provider_apis
      [api_for(@repository)]
    end

    def upstream_endpoint(http, repository, version, revision, retained_manifests, charge, now:,
                          publication_date: nil, publication: nil)
      publication ||= release(http, repository, version, now: now, publication_date: publication_date)
      api = api_for(repository)
      tag = AssessmentToolchainHistory.resolve_tag(http, version, api: api,
        source: 'https://github.com/' + repository, failure: "historical_#{component}")
      raise Failure, "Historical #{label} source tag differs from the retained Xcode revision" unless tag['commit'] == revision

      tree = AssessmentToolchainHistory.tree(http, tag.fetch('tree'), api: api)
      if tree.keys.grep(/\APackage(?:@swift-\d+(?:\.\d+)*)?\.swift\z/).sort != retained_manifests.keys.sort
        raise Failure, "Historical #{label} official package manifest set changed"
      end

      documents = retained_manifests.to_h do |name, body|
        mode, sha = tree.fetch(name)
        raise Failure, "Historical #{label} package manifest is not a regular Git blob" unless mode == '100644'

        doc = AssessmentAuthorityDocuments.document(http, revision, name, charge, expected_blob: sha, api: api)
        unless doc.fetch('body').b == body.b
          raise Failure, "Historical #{label} package manifest differs from the official source"
        end
        [name, doc.except('body')]
      end
      [{ 'publication' => publication, 'source' => tag, 'package_manifests' => documents }, tree]
    end

    def source_interval(http, repository, baseline, candidate, trees, commits)
      before = baseline.fetch('source').fetch('commit')
      after = candidate.fetch('source').fetch('commit')
      lineage = AssessmentToolchainHistory.comparison(http, before, after, api: api_for(repository))
      unless lineage.values_at('relation', 'candidate_only_commits') == ['ahead', commits] &&
             baseline.dig('publication', 'published_at') < candidate.dig('publication', 'published_at')
        raise Failure, "Historical #{label} source interval differs from the retained adoption review"
      end

      left, right = trees.values_at('baseline', 'candidate')
      delta = (left.keys | right.keys).sort.filter_map do |path|
        [path, left[path], right[path]] unless left[path] == right[path]
      end
      { 'commits' => [before, after], 'comparison' => lineage, 'changed_paths' => delta.size,
        'path_changes_sha256' => Maintenance.digest(delta) }
    end

    def assessment(result)
      candidate = @phases.fetch('candidate').fetch('version')
      upstream = result.slice('state', 'gaps')
      if paired_qualification? && result['state'] == 'complete'
        before, after = result.fetch('interval').fetch('commits')
        upstream.merge!('baseline_commit' => before, 'candidate_commit' => after)
      end
      { 'component' => component, 'baseline' => @phases.fetch('baseline').fetch('version'),
        'release' => { 'version' => candidate, 'channel' => 'stable' }, 'assessment_started' => true,
        'stages' => { 'upstream' => upstream }, 'adoption_authorized' => false,
        'decision' => { 'recommendation' => result['state'] == 'complete' ? 'defer' : 'incomplete',
          'reason' => readiness, 'gaps' => result.fetch('gaps'), 'adoption_authorized' => false } }
    end

    def verify!(source, report, directory)
      ledger = AssessmentMetroGate.budget(report, directory)
      receipts = ledger.fetch('receipts').select { |row| row.fetch('transport') == 'https' }
      routes = provider_apis.map { |api| api + '/' }
      failures = ledger.fetch('failures').select { |row| row.fetch('url').to_s.start_with?(*routes) }
      unless receipts.all? { |row| row.fetch('url').start_with?(*routes) && row.fetch('transport_sha256') == Maintenance.file_sha('/usr/bin/curl') &&
                                  row.fetch('request_sha256') == Maintenance.digest(nil) && !row['redirect'] }
        raise Failure, "Historical #{label} official provider routes changed"
      end

      reader = AssessmentMetroAttestations::Retained.new(directory, ledger.merge('receipts' => receipts, 'failures' => failures))
      result = collect(source, reader, AssessmentInventory.capture(source), now: Time.iso8601(report.fetch('created_at')))
      expected = assessment(result)
      rows = report.fetch('assessments')
      matched = if paired_qualification? && result['state'] == 'complete'
                  binding, edits = qualification_inputs(source, result)
                  row = rows.first
                  rows.one? && row.slice('component', 'baseline', 'release', 'assessment_started', 'adoption_authorized') ==
                    expected.except('stages', 'decision') && row.dig('stages', 'upstream') == expected.dig('stages', 'upstream') &&
                    report['clocks_historical_native'] == binding && AssessmentPacket.candidate_patch!(source, directory, row) == edits
                else
                  !report['clocks_historical_native'] && rows == [expected]
                end
      unless reader.replayed? && report[report_key] == result && matched
        raise Failure, "Historical #{label} rotation evidence does not replay"
      end
    end
  end
end
