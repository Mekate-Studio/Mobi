# frozen_string_literal: true

require_relative 'assessment_inventory'
require_relative 'tools'

module Maintenance
  module RenovateShadow
    module_function

    def compare(source, legacy, rules: nil, without_renovate: false)
      unless legacy['id'] == Maintenance.digest(legacy.reject { |key, _| key == 'id' })
        raise Failure, 'Renovate inventory digest changed'
      end
      native = legacy.fetch('native_extraction')
      managers = native.fetch('managers')
      config = native.fetch('resolved_repository_config')
      unless native['resolved_repository_config_sha256'] == Maintenance.digest(config)
        raise Failure, 'Resolved Renovate rules changed'
      end

      current = AssessmentInventory.capture(source)
      rows = current.fetch('dependency_occurrences')
      legacy_rows = managers.flat_map do |manager, files|
        files.flat_map do |file|
          file.fetch('dependencies').map { |dependency| legacy_occurrence(manager, file.fetch('file'), dependency) }
        end
      end
      relevant = (rows + legacy_rows).map { |row| row.fetch('file') }.uniq +
        managers.values.flatten.flat_map { |file| file.fetch('lock_files') } +
        rows.filter_map { |row| row['lock_file'] } +
        %w[renovate.json maintenance-tools.json maintenance-policy.json project.yaml]
      old_source = legacy.fetch('source').fetch('files')
      if without_renovate
        path = File.join(source.root, 'renovate.json')
        unless old_source.key?('renovate.json') && !source.files.key?('renovate.json') && !File.exist?(path) && !File.symlink?(path) && rules.nil?
          raise Failure, 'Renovate-free shadow requires a retained config and an absent checkout config'
        end
        relevant.delete('renovate.json')
      end
      changed = relevant.uniq.sort.reject { |path| old_source[path] == source.files[path] }
      raise Failure, "Shadow dependency inputs differ: #{changed.join(', ')}" unless changed.empty?

      local_index = rows.group_by { |row| identity(row) }
      legacy_index = legacy_rows.group_by { |row| identity(row) }
      keys = (local_index.keys | legacy_index.keys).sort_by { |key| JSON.generate(key) }
      missing = []; additional = []; coverage = {}
      keys.each do |key|
        before = legacy_index.fetch(key, [])
        after = local_index.fetch(key, [])
        count = coverage[key.first] ||= { 'legacy' => 0, 'local' => 0, 'matched' => 0 }
        count['legacy'] += before.size
        count['local'] += after.size
        count['matched'] += [before.size, after.size].min
        missing.concat(before.drop(after.size))
        additional.concat(after.drop(before.size).map { |row| row.slice('manager', 'file', 'field', 'name', 'version', 'datasource') })
      end

      scope = if without_renovate
                'identical_dependency_inputs_with_renovate_config_absent'
              elsif legacy.dig('source', 'sha256') == current.fetch('source_sha256')
                'identical_source'
              else
                'identical_dependency_inputs'
              end
      { 'schema' => 1, 'state' => missing.empty? ? 'declaration_parity_observed' : 'declaration_gaps',
        'source_scope' => scope,
        'renovate_inventory_id' => legacy.fetch('id'), 'renovate_tool_identity' => legacy.fetch('tools').fetch('identity'),
        'source_sha256' => current.fetch('source_sha256'), 'resolved_renovate_config_sha256' => native.fetch('resolved_repository_config_sha256'),
        'manager_counts' => coverage, 'missing_local' => missing, 'additional_local' => additional,
        'local_coverage_gaps' => current.fetch('gaps'), 'rule_comparison' => compare_rules(rules, local_index),
        'legacy_extraction_skips' => legacy_rows.filter_map { |row| row['skip_reason'] }.tally,
        'renovate_operations' => config.slice('dependencyDashboard', 'schedule', 'timezone', 'prConcurrentLimit', 'ignorePaths'),
        'release_discovery' => 'not_requested', 'patch_and_lockfile_parity' => 'not_established',
        'cutover_authorized' => false, 'adoption_authorized' => false }
    end

    def evaluate_rules(root, path, tools: Tools.new(root))
      identity = tools.verify!
      legacy = JSON.parse(File.read(path))
      unless legacy.dig('tools', 'identity') == identity
        raise Failure, 'Installed Renovate tool identity differs from the baseline'
      end
      # Use only the bundled modules from the sealed installation.
      Dir.mktmpdir('mobi-renovate-rules-') do |owned|
        output = File.join(owned, 'rules.json')
        arguments = [tools.node, File.join(root, 'scripts/maintenance/renovate_rules.mjs'),
          File.dirname(tools.renovate), File.expand_path(path), output]
        env = { 'PATH' => File.dirname(tools.node) + ':/usr/bin:/bin', 'HOME' => owned, 'LOG_LEVEL' => 'error',
          'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }
        status = Maintenance.run(arguments, cwd: owned, env: env, log: File.join(owned, 'rules.log'), timeout: 60)
        raise Failure, 'Pinned Renovate rule projection failed' unless status.success? && File.file?(output)

        JSON.parse(File.read(output))
      end
    end

    def legacy_occurrence(manager, path, dependency)
      { 'manager' => manager, 'file' => path, 'name' => dependency['depName'] || dependency['packageName'],
        'version' => dependency['currentValue'] || dependency['lockedVersion'], 'datasource' => dependency['datasource'],
        'skip_reason' => dependency['skipReason'] }
    end

    def identity(row)
      row.values_at('manager', 'file', 'name', 'version', 'datasource')
    end

    def compare_rules(rules, local)
      return { 'state' => 'not_requested' } unless rules

      differences = rules.filter_map do |legacy|
        entries = local.fetch(identity(legacy), [])
        next if entries.empty?

        projected = legacy.fetch('rules').slice('groupName', 'groupSlug', 'minimumGroupSize', 'allowedVersions', 'registryUrls', 'enabled')
        local_values = entries.map { |row| row.slice('group', 'registry', 'registries', 'requires_toolchain_review') }.uniq
        { 'input' => legacy.slice('manager', 'file', 'name', 'version', 'datasource'),
          'legacy' => projected, 'local' => local_values,
          'legacy_major_approval' => legacy.fetch('syntheticMajorRequiresDashboardApproval'),
          'controlled_ceiling_probe' => legacy['controlledCeilingProbe'] }.compact
      end
      { 'state' => 'static_rules_projected', 'entries' => differences, 'dynamic_update_filters' => 'controlled_maven_ceilings_only' }
    end
  end
end
