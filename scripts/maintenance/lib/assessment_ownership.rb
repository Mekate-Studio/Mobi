# frozen_string_literal: true

require_relative 'build_inputs'

module Maintenance
  # The resolver binds a component to selected bytes. This is not publisher,
  # shaded-content, complete classloader or runtime service-consumption proof.
  module AssessmentOwnership
    MAX_BYTES = 32 * 1024 * 1024
    MAX_SCOPES = 4096
    MAX_REFERENCES = 8192
    MAX_ARCHIVES = 3072
    MAX_PLUGINS = 512
    MAX_INVOCATIONS = 2048
    module_function

    def identity!(identity, kind: 'file')
      unless identity.is_a?(Hash) && identity['sha256'].is_a?(String) && identity['sha256'].match?(/\A[0-9a-f]{64}\z/) &&
             identity['bytes'].is_a?(Integer) && identity['bytes'].positive? && (!identity.key?('kind') || identity['kind'] == kind)
        raise Failure, 'invalid_selected_byte_identity'
      end
      [kind, identity['sha256'], identity['bytes']]
    end

    def plugin_path!(path)
      raise Failure, 'invalid_selected_plugin_path' unless path.is_a?(String) && path.match?(%r{\A\{(?:work|cache|home)\}/[^\x00\r\n]+\z}) && (path.split('/') & %w[. ..]).empty?
    end

    def references(owners)
      packets = owners.fetch('delegated_graphs')
      raise Failure, 'selected_scope_limit' unless packets.is_a?(Array) && !packets.empty? && packets.size <= 256
      rows = packets.flat_map { |packet| packet.fetch('data').fetch('configurations') }
      raise Failure, 'selected_scope_limit' if rows.size > MAX_SCOPES
      raise Failure, 'selected_reference_limit' if rows.sum { |row| Array(row['artifacts']).size } > MAX_REFERENCES
      scopes = {}; index = Hash.new { |hash, key| hash[key] = [] }
      packets.each do |packet|
        data = packet.fetch('data'); producer = Maintenance.digest(data)
        BuildInputs.delegated!(data).each do |row|
          next unless row['state'] == 'resolved'
          scope = row.slice('project', 'owner', 'configuration', 'attributes').merge('producer_sha256' => producer,
            'configuration_sha256' => Maintenance.digest(row))
          scope_id = Maintenance.digest(scope)
          scopes[scope_id] = scope
          row.fetch('artifacts').each do |artifact|
            next unless artifact.dig('identity', 'kind') == 'file'
            key = identity!(artifact.fetch('identity'))
            index[key] << artifact.slice('component', 'variant', 'name').merge('scope_id' => scope_id)
          end
        end
      end
      [scopes.sort.to_h, index.transform_values { |values| values.uniq.sort_by { |value| JSON.generate(value) } }]
    end

    def plugin_selections(owners)
      plugins = owners.fetch('selected_plugin_artifacts'); calls = owners.fetch('invocations')
      raise Failure, 'selected_plugin_limit' unless plugins.is_a?(Hash) && plugins.size <= MAX_PLUGINS
      raise Failure, 'selected_invocation_limit' unless calls.is_a?(Array) && !calls.empty? && calls.size <= MAX_INVOCATIONS
      selected = Hash.new { |hash, key| hash[key] = [] }
      calls.each do |call|
        unless call['module'].is_a?(String) && call['module'].match?(/\A[A-Za-z0-9_-]+\z/) &&
               %w[android jvm iosArm64 iosSimulatorArm64].include?(call['platform']) && call['version'] == owners.fetch('compiler_version') &&
               call['producer'] == (%w[android jvm].include?(call['platform']) ? 'kotlin-compilation' : 'konanc') &&
               call['arguments_sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) && call['span_id'].to_s.match?(/\A[0-9a-f]{16}\z/) &&
               call['plugins'].is_a?(Array) && call['plugins'].uniq == call['plugins']
          raise Failure, 'invalid_selected_plugin_invocation'
        end
        call['plugins'].each do |path|
          plugin_path!(path)
          selected[path] << call.slice('module', 'platform', 'producer', 'version', 'span_id', 'arguments_sha256')
        end
      end
      raise Failure, 'selected_plugin_fingerprint_coverage_differs' unless selected.keys.sort == plugins.keys.sort
      plugins.each { |path, identity| plugin_path!(path); identity!(identity) }
      [plugins, selected.transform_values { |values| values.uniq.sort_by { |value| JSON.generate(value) } }]
    end

    def binding(identity, index, claims: [])
      selected = index.fetch(identity!(identity), [])
      components = selected.map { |reference| reference.fetch('component') }.select { |component| component['kind'] == 'maven' }.uniq.sort_by { |component| JSON.generate(component) }
      # Retain every scope/variant, but never choose among equal-byte owners.
      state = if components.size > 1 then 'ambiguous_selected_owners'
              elsif components.empty? then 'selected_maven_owner_unassigned'
              elsif claims.any? { |claim| claim != components.first } then 'embedded_claim_conflict'
              else 'selected_maven_owner_observed'
              end
      { 'state' => state, 'components' => components, 'selected_references' => selected,
        'selection_observed' => !selected.empty? }
    end

    def derive(provenance)
      result = { 'schema' => 1, 'state' => 'incomplete', 'scope' => 'captured_selected_artifact_byte_bindings',
        'authority' => 'observed_resolver_component_bytes_not_published_origin', 'scopes' => {}, 'archives' => [], 'compiler_plugins' => [],
        'gaps' => [], 'selected_classpath_proven' => false, 'adoption_authorized' => false }
      raise Failure, 'selected_provenance_text_limit' if JSON.generate(provenance.slice('archives', 'owner_inputs')).bytesize > MAX_BYTES
      owners = provenance.fetch('owner_inputs')
      raise Failure, 'selected_owner_inputs_unavailable' unless owners['state'] == 'collected'
      raise Failure, 'invalid_selected_compiler_version' unless owners['compiler_version'].is_a?(String) && owners['compiler_version'].match?(/\A[0-9][A-Za-z0-9_.+\-]{1,79}\z/)
      archives = provenance.fetch('archives')
      raise Failure, 'selected_archive_limit' unless archives.is_a?(Array) && archives.size <= MAX_ARCHIVES
      scopes, index = references(owners)
      plugins, selections = plugin_selections(owners)
      seen = {}
      bytes = JSON.generate(scopes).bytesize
      charge = lambda do |row|
        bytes += JSON.generate(row).bytesize
        raise Failure, 'selected_provenance_output_limit' if bytes > MAX_BYTES
        row
      end
      archive_bindings = archives.map do |archive|
        unless %w[cache home].include?(archive['scope']) && archive['path'].is_a?(String) && !archive['path'].start_with?('/') &&
               !archive['path'].match?(/[\x00\r\n]/) && (archive['path'].split('/') & %w[. ..]).empty?
          raise Failure, 'invalid_downloaded_archive_path'
        end
        key = archive.values_at('scope', 'path')
        raise Failure, 'duplicate_downloaded_archive' if seen[key]
        seen[key] = true
        claims = archive.fetch('metadata').map do |metadata|
          component = metadata.fetch('component').merge('kind' => 'maven'); UpgradeGraph.component!(component); component
        end
        charge.call(archive.slice('scope', 'path', 'identity').merge(binding(archive.fetch('identity'), index, claims: claims)))
      end
      plugin_bindings = plugins.sort.map do |path, identity|
        charge.call({ 'path' => path, 'identity' => identity, 'invocations' => selections.fetch(path) }.merge(binding(identity, index)))
      end
      gaps = (archive_bindings + plugin_bindings).map { |row| row['state'] }.reject { |state| state == 'selected_maven_owner_observed' }.uniq
      # These producers cover observed delegated scopes and selected plugins,
      # not every compiler/library classpath. Never trust a caller's true flag.
      gaps << 'complete_selected_classpaths_unproven'
      receipt = result.merge('scopes' => scopes, 'archives' => archive_bindings, 'compiler_plugins' => plugin_bindings,
        'producer_sha256' => Maintenance.digest(owners), 'gaps' => gaps.sort,
        'coverage' => { 'delegated_scopes' => scopes.size, 'selected_file_identities' => index.size,
          'archives' => archive_bindings.size, 'archives_with_observed_owner' => archive_bindings.count { |row| row['state'] == 'selected_maven_owner_observed' },
          'plugins' => plugin_bindings.size, 'plugins_with_observed_owner' => plugin_bindings.count { |row| row['state'] == 'selected_maven_owner_observed' } })
      raise Failure, 'selected_provenance_output_limit' if JSON.generate(receipt).bytesize > MAX_BYTES
      receipt
    rescue Failure, KeyError, TypeError, NoMethodError, ArgumentError => error
      # Overflow or malformed producer evidence credits no partial matches.
      result.merge('gaps' => [error.is_a?(Failure) ? error.message : 'malformed_selected_provenance'])
    end
  end
end
