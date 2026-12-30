# frozen_string_literal: true

require_relative 'assessment_swift_history'

module Maintenance
  # The reporting rename spans two repository identities and three locked
  # packages. The old release is also the source ancestor of the new package.
  class AssessmentTCAHistory < AssessmentSwiftHistory
    TCA = 'swift-composable-architecture'
    OVERLAY = 'xctest-dynamic-overlay'
    REPORTING = 'swift-issue-reporting'
    PROJECT = 'ios-app/module.xcodeproj/project.pbxproj'
    PHASES = {
      'baseline' => { 'mobi_commit' => '448a604dd9448801f9e1fd45be075a23e3f0f816', 'pin_count' => 15, 'packages' => {
        TCA => ['1.26.0', 'e2fa1df6cd9eec6fa6314aa20513e47da576f24e', '6.1.0'],
        OVERLAY => ['1.10.0', 'cb281f343fd953280336dcbd3822cdf47c182f5b', '6.0.0']
      } },
      'candidate' => { 'mobi_commit' => '9d6582c8e29eeace90c4986f175de0e60a4189d9', 'pin_count' => 16, 'packages' => {
        TCA => ['1.26.2', '377da4061db10d26337a71bb279c506bb951f50f', '6.4.0'],
        OVERLAY => ['1.13.1', 'd9308ad679143c26a30dec52daefe82f54af2b82', '6.4.0'],
        REPORTING => ['2.1.2', 'b23bb4493c439d3e05152bc167014235ba3d47fc', '6.0.0']
      } }
    }.freeze
    CANDIDATE_PUBLICATIONS = { TCA => '2026-08-28T', OVERLAY => '2026-08-27T', REPORTING => '2026-10-13T' }.freeze
    COUNTS = { TCA => 15, OVERLAY => 35, REPORTING => 18 }.freeze

    def initialize(input)
      @component = 'tca'
      @label = 'TCA and reporting packages'
      @missing_evidence = 'historical_tca_retained_xcode_evidence_changed'
      @phases = PHASES.transform_values { |phase| { 'version' => phase.fetch('packages').fetch(TCA).first } }
      unless input.is_a?(Hash) && input.keys.sort == PHASES.keys.sort
        raise Failure, "Historical #{label} rotation requires both retained Xcode phases"
      end

      @retained = input.to_h do |phase, entry|
        packages = entry.fetch('packages')
        unless entry.keys.sort == %w[lock_base64 packages workspace_state_base64] &&
               packages.keys.sort == PHASES.fetch(phase).fetch('packages').keys.sort
          raise Failure, "Invalid historical #{label} Xcode evidence"
        end

        [phase, { 'lock' => decode(entry.fetch('lock_base64')), 'workspace' => decode(entry.fetch('workspace_state_base64')),
          'packages' => packages.transform_values { |package| decode_package(package) } }]
      end
    rescue ArgumentError, KeyError, TypeError, NoMethodError
      raise Failure, "Invalid historical #{label} Xcode evidence"
    end

    def decode_package(entry)
      manifests = entry.fetch('manifests')
      unless entry.keys.sort == %w[manifest_dump_base64 manifest_trace_base64 manifests resolve_line] &&
             manifests.is_a?(Hash) && manifests.size.between?(1, 4)
        raise Failure, "Invalid historical #{label} package manifest evidence"
      end

      { 'dump' => decode(entry.fetch('manifest_dump_base64')), 'trace' => decode(entry.fetch('manifest_trace_base64')),
        'manifests' => manifests.transform_values { |body| decode(body) }, 'resolve_line' => entry.fetch('resolve_line') }
    end

    def repository(identity)
      'pointfreeco/' + identity
    end

    def provider_apis
      COUNTS.keys.map { |identity| api_for(repository(identity)) }
    end

    def collect_evidence(source, http, inventory, now:)
      unless inventory.dig('baseline', component) == @phases.fetch('candidate').fetch('version')
        raise Failure, "Historical #{label} adopted TCA pin changed"
      end

      endpoints = local_inputs(source)
      charge = [0]
      trees = COUNTS.keys.to_h { |identity| [identity, {}] }
      legacy = endpoints.fetch('baseline').fetch('packages').fetch(OVERLAY)
      canonical_base, trees.fetch(REPORTING)['baseline'] = upstream_endpoint(http, repository(REPORTING),
        legacy.fetch('version'), legacy.fetch('revision'), retained_manifests('baseline', OVERLAY), charge, now: now)
      canonical_base.merge!('lock_identity' => OVERLAY, 'version' => legacy.fetch('version'))

      endpoints.each do |phase, row|
        row.fetch('packages').each do |identity, pin|
          published = phase == 'baseline' && identity == OVERLAY ? canonical_base.fetch('publication') : nil
          date = phase == 'candidate' ? CANDIDATE_PUBLICATIONS.fetch(identity) : nil
          endpoint, trees.fetch(identity)[phase] = upstream_endpoint(http, repository(identity), pin.fetch('version'),
            pin.fetch('revision'), retained_manifests(phase, identity), charge, now: now,
            publication_date: date, publication: published)
          pin.merge!(endpoint)
        end
      end

      intervals = COUNTS.to_h do |identity, count|
        baseline = identity == REPORTING ? canonical_base : endpoints.dig('baseline', 'packages', identity)
        candidate = endpoints.dig('candidate', 'packages', identity)
        [identity, source_interval(http, repository(identity), baseline, candidate, trees.fetch(identity), count)]
      end
      { 'state' => 'complete', 'gaps' => [], 'endpoints' => endpoints, 'unchanged_pins' => 13,
        'reporting_source_ancestor' => canonical_base, 'intervals' => intervals }
    end

    def retained_manifests(phase, identity)
      @retained.fetch(phase).fetch('packages').fetch(identity).fetch('manifests')
    end

    def local_inputs(source)
      verify_mobi_ancestry(source, PHASES.fetch('candidate').fetch('mobi_commit'))
      locks = {}; manifests = {}; projects = {}
      result = PHASES.to_h do |phase, expected|
        retained = @retained.fetch(phase)
        commit = expected.fetch('mobi_commit')
        manifests[phase] = git_blob(source, commit, MANIFEST)
        projects[phase] = git_blob(source, commit, PROJECT)
        lock = retained.fetch('lock')
        raise Failure, @missing_evidence unless lock.b == git_blob(source, commit, LOCK).b

        locks[phase] = AssessmentSwiftProvider.lock(lock)
        pins = locks.fetch(phase).fetch('pins')
        raise Failure, @missing_evidence unless pins.size == expected.fetch('pin_count')

        workspace_sha = verify_workspace(retained.fetch('workspace'), pins)
        packages = expected.fetch('packages').to_h do |identity, profile|
          [identity, local_package(phase, identity, profile, pins.fetch(identity), retained.fetch('packages').fetch(identity))]
        end
        [phase, { 'mobi_commit' => commit, 'pin_count' => pins.size, 'lock_sha256' => locks.fetch(phase).fetch('sha256'),
          'mobi_manifest_sha256' => Digest::SHA256.hexdigest(manifests.fetch(phase)),
          'xcode_project_sha256' => Digest::SHA256.hexdigest(projects.fetch(phase)),
          'xcode_workspace_sha256' => workspace_sha, 'packages' => packages }]
      end

      old, new = locks.values_at('baseline', 'candidate').map { |lock| lock.fetch('pins') }
      changed = (old.keys | new.keys).select { |identity| old[identity] != new[identity] }
      unless changed.sort == COUNTS.keys.sort && !old.key?(REPORTING) && new.key?(REPORTING)
        raise Failure, 'Historical TCA Xcode locks contain an unrelated dependency change'
      end
      direct_declarations!(manifests, projects)
      result
    end

    def direct_declarations!(manifests, projects)
      old, new = @phases.values.map { |phase| phase.fetch('version') }
      url = Regexp.escape('https://github.com/' + repository(TCA))
      swift = /url: "#{url}",\s+exact: "#{Regexp.escape(old)}"/
      xcode = /repositoryURL = "#{url}";\s+requirement = \{\s+kind = exactVersion;\s+version = #{Regexp.escape(old)};/
      [[manifests, swift], [projects, xcode]].each do |sources, declaration|
        baseline, candidate = sources.values_at('baseline', 'candidate')
        unless baseline.scan(declaration).one? && baseline.sub(declaration) { |match| match.sub(old, new) } == candidate
          raise Failure, 'Historical TCA direct declaration differs from the exact adopted version change'
        end
      end
    end

    def local_package(phase, identity, profile, pin, retained)
      version, revision, tools = profile
      origin = 'https://github.com/' + repository(identity)
      resolved = retained.fetch('resolve_line')
      unless pin.values_at('version', 'revision', 'repository') == [version, revision, origin] &&
             resolved == "#{identity}: #{origin} @ #{version}"
        raise Failure, @missing_evidence
      end

      dump = JSON.parse(retained.fetch('dump'))
      selected = 'Package.swift'
      unless dump.values_at('name', 'toolsVersion') == [identity, { '_version' => tools }] &&
             tools_version(retained.fetch('manifests').fetch(selected)) == Gem::Version.new(tools)
        raise Failure, "Historical #{label} selected manifest profile differs from the retained dump"
      end

      { 'version' => version, 'revision' => revision, 'selected_manifest' => selected, 'tools' => tools,
        'manifest_dump_sha256' => Digest::SHA256.hexdigest(retained.fetch('dump')),
        'manifest_selection_trace_sha256' => verify_manifest_trace(retained.fetch('trace'), selected),
        'xcode_resolved_package' => resolved, 'reporting_dependencies' => reporting_dependencies(phase, identity, dump) }
    end

    def reporting_dependencies(phase, identity, dump)
      dependencies = dump.fetch('dependencies').flat_map { |entry| entry.fetch('sourceControl', []) }.filter_map do |entry|
        name = entry.fetch('identity')
        next unless [OVERLAY, REPORTING].include?(name)

        { 'identity' => name, 'repository' => entry.dig('location', 'remote', 0, 'urlString'),
          'range' => entry.dig('requirement', 'range', 0) }
      end
      owner = if phase == 'baseline'
        OVERLAY if identity == TCA
      else
        REPORTING if [TCA, OVERLAY].include?(identity)
      end
      unless dependencies.map { |entry| entry.fetch('identity') } == Array(owner) && dependencies.all? { |entry| pinned_to_range?(phase, entry) }
        raise Failure, "Historical #{label} selected reporting dependency graph changed"
      end

      targets = dump.fetch('targets').to_h { |row| [row.fetch('name'), row.fetch('dependencies')] }
      verify_reporting_products(identity, owner, targets) if owner
      case identity
      when OVERLAY
        expected = phase == 'baseline' ? %w[IssueReporting IssueReportingTestSupport] : %w[_IssueReporting _IssueReportingTestSupport]
        opposite = phase == 'baseline' ? %w[_IssueReporting _IssueReportingTestSupport] : %w[IssueReporting IssueReportingTestSupport]
        unless (expected - targets.keys).empty? && (opposite & targets.keys).empty?
          raise Failure, "Historical #{label} compatibility targets changed"
        end
      when REPORTING
        unless (%w[IssueReporting IssueReportingTestSupport] - targets.keys).empty?
          raise Failure, "Historical #{label} reporting targets changed"
        end
      end
      dependencies
    end

    def verify_reporting_products(identity, owner, targets)
      consumers = identity == TCA ? %w[ComposableArchitecture ComposableArchitectureTests] : %w[_IssueReporting _IssueReportingTestSupport]
      required = %w[IssueReporting IssueReportingTestSupport]
      matches = consumers.zip(required).all? do |target, product|
        targets.fetch(target).any? { |dependency| dependency['product']&.first(2) == [product, owner] }
      end
      raise Failure, "Historical #{label} selected reporting product routing changed" unless matches
    end

    def pinned_to_range?(phase, entry)
      identity = entry.fetch('identity')
      version = Gem::Version.new(PHASES.fetch(phase).fetch('packages').fetch(identity).first)
      low, high = entry.fetch('range').values_at('lowerBound', 'upperBound').map { |bound| Gem::Version.new(bound) }
      entry['repository'] == 'https://github.com/' + repository(identity) && version >= low && version < high
    end
  end
end
