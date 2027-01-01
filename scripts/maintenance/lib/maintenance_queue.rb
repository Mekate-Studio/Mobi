# frozen_string_literal: true

require_relative 'assessment_inventory'

module Maintenance
  module MaintenanceQueue
    OPPORTUNITIES = 'maintenance-opportunities.json'
    REVIEW_ROUTES = {
      'general_maven' => {
        'title' => 'General Maven', 'owner' => 'Android/KMP maintainer', 'cadence' => 'monthly',
        'intake' => 'Review official registries and publisher notices, and act on applicable advisories. Keep coroutines grouped.'
      },
      'direct_swift' => {
        'title' => 'Direct Swift packages', 'owner' => 'iOS maintainer', 'cadence' => 'monthly',
        'intake' => 'Review Swift Dependencies and iOS MapLibre publisher notices and applicable advisories.'
      },
      'github_actions' => {
        'title' => 'GitHub Actions', 'owner' => 'CI maintainer', 'cadence' => 'monthly',
        'intake' => 'Review publisher releases, deprecations and advisories. Start with actions that have write, signing or delivery access.'
      },
      'bundler' => {
        'title' => 'Fastlane and Bundler', 'owner' => 'Delivery maintainer', 'cadence' => 'monthly',
        'intake' => 'Review official Fastlane and RubyGems notices and act on applicable advisories.'
      },
      'runtime_selectors' => {
        'title' => 'Java, Ruby and runner images', 'owner' => 'CI maintainer', 'cadence' => 'monthly',
        'intake' => 'Review support windows, runtime compatibility and planned runner migrations.'
      },
      'container_image' => {
        'title' => 'Docker base image', 'owner' => 'CI maintainer', 'cadence' => 'on_consumer_change',
        'intake' => 'Review when an active consumer is identified.'
      }
    }.freeze
    module_function

    def opportunities(source, baseline, tuple:)
      return [] unless source.files.key?(OPPORTUNITIES)

      registry = JSON.parse(File.read(File.join(source.root, OPPORTUNITIES)))
      entries = registry.fetch('entries')
      unless registry['schema'] == 1 && entries.is_a?(Array) && entries.size <= 100 &&
             entries.map { |row| row.fetch('id') }.uniq.size == entries.size
        raise Failure, 'Invalid maintenance opportunity registry'
      end
      entries.map do |entry|
        paths = entry.fetch('source_files')
        versions = entry.fetch('required_versions')
        sources = (paths.keys + [entry.fetch('evidence'), OPPORTUNITIES]).to_h { |name| [name, source.files[name]] }
        fields = %w[id title proposal benefit cost]
        unless fields.all? { |key| entry[key].is_a?(String) && !entry[key].empty? && !entry[key].match?(/[\r\n]/) } &&
               %w[qualification_proposed deferred].include?(entry['state']) &&
               entry['qualification'].is_a?(Array) && entry['qualification'].any? &&
               entry['qualification'].all? { |check| check.is_a?(String) && !check.empty? && !check.match?(/[\r\n]/) } &&
               !paths.empty? && paths.values.all? { |sha| sha.to_s.match?(/\A[0-9a-f]{64}\z/) } &&
               versions.is_a?(Hash) && !versions.empty?
          raise Failure, 'Invalid maintenance opportunity entry'
        end
        blockers = sources.filter_map { |name, value| "missing_source:#{name}" unless value }
        paths.each do |name, sha|
          blockers << "changed_source:#{name}" if sources[name] && sources[name]['sha256'] != sha
        end
        versions.each do |name, version|
          blockers << "#{name}:requires_#{version}" unless baseline[name] == version
        end
        entry.merge('review_state' => blockers.empty? ? entry.fetch('state') : 'recheck_required',
          'association' => tuple ? 'selected_candidate_tuple' : 'development_tuple', 'blockers' => blockers,
          'source_sha256' => Maintenance.digest(sources), 'adoption_authorized' => false)
      end
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError
      raise Failure, 'Invalid maintenance opportunity registry'
    end

    def review_route(row)
      case row.fetch('group')
      when 'kotlin', 'metro', 'pointfreeco/swift-clocks', 'pointfreeco/swift-concurrency-extras' then nil
      when 'point-free'
        'direct_swift' if row.fetch('name') == 'pointfreeco/swift-dependencies'
      when 'maplibre/maplibre-gl-native-distribution' then 'direct_swift'
      when 'github-actions' then 'github_actions'
      when 'ruby-gems' then 'bundler'
      when 'java-runtime', 'ruby-runtime', 'runner-image' then 'runtime_selectors'
      when 'container-image' then 'container_image'
      else
        'general_maven' if row['datasource'] == 'maven'
      end
    end

    def review_routes(inputs)
      by_route = inputs.group_by { |row| review_route(row) }
      REVIEW_ROUTES.filter_map do |route, details|
        rows = by_route[route]
        next unless rows

        [route, details.merge('occurrence_ids' => rows.map { |row| row.fetch('id') })]
      end.to_h
    end

    def build(source, inventory:, report: nil)
      inputs = inventory.fetch('dependency_occurrences')
      groups = inputs.group_by { |row| row.fetch('group') }.sort.to_h.transform_values do |rows|
        { 'state' => rows.any? { |row| row['requires_toolchain_review'] } ? 'toolchain_review_required' : 'awaiting_release_evidence',
          'occurrence_ids' => rows.map { |row| row.fetch('id') },
          'members' => rows.map { |row| row.slice('name', 'version', 'resolved', 'file', 'lock_file', 'locked_version') }.uniq }
      end
      decisions = Array(report && report['assessments']).filter_map do |row|
        decision = row['decision']
        next unless decision

        row.slice('component', 'baseline', 'members', 'patch_file', 'patch_sha256', 'assessment_started').merge(
          'candidate' => row.dig('release', 'version'), 'recommendation' => decision.fetch('recommendation'),
          'reason' => decision.fetch('reason'), 'gaps' => Array(decision['gaps']),
          'review_state' => decision['recommendation'] == 'adopt' ? 'awaiting_maintainer_decision' : decision.fetch('recommendation'))
      end
      baseline = inventory.fetch('baseline').dup
      started = report && report.fetch('assessments').find { |row| row['assessment_started'] }
      if started && started['members']
        baseline.merge!(started.fetch('members'))
      elsif started
        baseline[started.fetch('component')] = started.dig('release', 'version')
      end
      result = { 'schema' => 1, 'source_sha256' => inventory.fetch('source_sha256'), 'run_id' => report&.fetch('run_id'),
        'source_groups' => groups, 'candidate_decisions' => decisions,
        'review_routes' => review_routes(inputs),
        'opportunities' => opportunities(source, baseline, tuple: !started.nil?),
        'adoption_authorized' => false }
      if report && report['adopted_metro_provenance']
        result['adopted_metro_provenance'] = report.fetch('adopted_metro_provenance')
      end
      source.verify!
      result
    end

    def markdown(queue)
      text = ["## Maintenance queue", "", "#{queue.fetch('source_groups').size} dependency groups. Each candidate requires its own evidence.", ""]
      decisions = queue.fetch('candidate_decisions')
      visible = (decisions.select { |row| row['assessment_started'] } + decisions.reject { |row| row['assessment_started'] }).take(8)
      visible.each do |row|
        target = row['members']&.map { |name, version| "#{name} #{version}" }&.join(', ') || "#{row['component']} #{row['candidate']}"
        text << "- **#{target}** — #{row.fetch('review_state').tr('_', ' ')} (#{row.fetch('reason').tr('_', ' ')})."
      end
      text << '' unless visible.empty?
      if (metro = queue['adopted_metro_provenance'])
        state = metro.fetch('state').tr('_', ' ')
        state += " (#{metro.fetch('reason').tr('_', ' ')})" if metro['reason']
        checked = metro['checked_at'] || metro['last_checked_at']
        text << "- **Adopted Metro #{metro.fetch('version')} compiler** — #{state}.#{' Last checked ' + checked + '.' if checked}"
        text << ''
      end
      routes = queue.fetch('review_routes', {}).values
      unless routes.empty?
        text.concat(['### Maintainer review routes', ''])
        routes.each do |route|
          count = route.fetch('occurrence_ids').size
          cadence = route.fetch('cadence').tr('_', ' ')
          text << "- **#{route.fetch('title')}** (#{count}) — #{route.fetch('owner')}, #{cadence}. #{route.fetch('intake')}"
        end
        text << ''
      end
      queue.fetch('opportunities').each do |item|
        text.concat(["- **#{item.fetch('title')}** — #{item.fetch('review_state').tr('_', ' ')}.",
          "  #{item.fetch('proposal')} #{item.fetch('benefit')} #{item.fetch('cost')}",
          "  To qualify, show the following. #{item.fetch('qualification').join(' ')}",
          "  See `#{item.fetch('evidence')}` for the source assessment."])
        text << "  Resolve #{item.fetch('blockers').join(', ')} before qualification." if item.fetch('blockers').any?
      end
      text.join("\n") + "\n"
    end
  end
end
