# frozen_string_literal: true

require_relative 'assessment_inventory'

module Maintenance
  module RenovateShadow
    TOOL_MANIFEST = 'scripts/maintenance/tools/package.json'
    RETIRED_INPUTS = ['renovate.json', 'maintenance-tools.json', TOOL_MANIFEST,
      'scripts/maintenance/tools/package-lock.json'].freeze
    module_function

    def compare(source, legacy)
      unless legacy['id'] == Maintenance.digest(legacy.reject { |key, _| key == 'id' })
        raise Failure, 'Renovate inventory digest changed'
      end
      native = legacy.fetch('native_extraction')
      managers = native.fetch('managers')
      config = native.fetch('resolved_repository_config')
      unless native['resolved_repository_config_sha256'] == Maintenance.digest(config)
        raise Failure, 'Resolved Renovate rules changed'
      end

      old_source = legacy.fetch('source').fetch('files')
      raise Failure, 'Retained Renovate config is missing from the source record' unless old_source.key?('renovate.json')

      present = RETIRED_INPUTS.select do |path|
        full = File.join(source.root, path)
        source.files.key?(path) || File.exist?(full) || File.symlink?(full)
      end
      raise Failure, "Retired Renovate inputs are present: #{present.join(', ')}" unless present.empty?

      current = AssessmentInventory.capture(source)
      rows = current.fetch('dependency_occurrences')
      legacy_rows = managers.flat_map do |manager, files|
        files.flat_map do |file|
          file.fetch('dependencies').map { |dependency| legacy_occurrence(manager, file.fetch('file'), dependency) }
        end
      end
      retired, legacy_rows = legacy_rows.partition do |row|
        row.values_at('manager', 'file', 'name') == ['npm', TOOL_MANIFEST, 'renovate']
      end
      relevant = (rows + legacy_rows).map { |row| row.fetch('file') }.uniq +
        managers.values.flatten.flat_map { |file| file.fetch('lock_files') } +
        rows.filter_map { |row| row['lock_file'] } +
        %w[maintenance-policy.json project.yaml]
      changed = (relevant.uniq.sort - RETIRED_INPUTS).reject { |path| old_source[path] == source.files[path] }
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

      { 'schema' => 1, 'state' => missing.empty? ? 'declaration_parity_observed' : 'declaration_gaps',
        'source_scope' => 'identical_active_dependency_inputs',
        'renovate_inventory_id' => legacy.fetch('id'), 'renovate_tool_identity' => legacy.fetch('tools').fetch('identity'),
        'source_sha256' => current.fetch('source_sha256'), 'resolved_renovate_config_sha256' => native.fetch('resolved_repository_config_sha256'),
        'manager_counts' => coverage, 'missing_local' => missing, 'additional_local' => additional,
        'retired_legacy' => retired,
        'local_coverage_gaps' => current.fetch('gaps'), 'rule_comparison' => { 'state' => 'not_requested' },
        'legacy_extraction_skips' => legacy_rows.filter_map { |row| row['skip_reason'] }.tally,
        'renovate_operations' => config.slice('dependencyDashboard', 'schedule', 'timezone', 'prConcurrentLimit', 'ignorePaths'),
        'release_discovery' => 'not_requested', 'patch_and_lockfile_parity' => 'not_established',
        'cutover_authorized' => false, 'adoption_authorized' => false }
    end

    def legacy_occurrence(manager, path, dependency)
      { 'manager' => manager, 'file' => path, 'name' => dependency['depName'] || dependency['packageName'],
        'version' => dependency['currentValue'] || dependency['lockedVersion'], 'datasource' => dependency['datasource'],
        'skip_reason' => dependency['skipReason'] }
    end

    def identity(row)
      row.values_at('manager', 'file', 'name', 'version', 'datasource')
    end
  end
end
