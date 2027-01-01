# frozen_string_literal: true

require_relative 'assessment_ownership'
require_relative 'assessment_services'
require 'base64'
require 'uri'

module Maintenance
  module AssessmentCompilerPlugins
    SOURCE = 'sources/frontend/schema/src/org/jetbrains/amper/frontend/kotlin/CompilerPluginConfig.kt'
    API = 'https://api.github.com/repos/JetBrains/kotlin-toolchain'
    MAX_SOURCE = 64 * 1024
    MAX_SETTINGS = 1024 * 1024
    MAX_ROOTS = 16
    MAX_ARTIFACT = 8 * 1024 * 1024
    MAX_REFERENCE_BYTES = 32 * 1024 * 1024
    MAVEN_CENTRAL_ENDPOINTS = %w[
      https://repo.maven.apache.org/maven2
      https://maven-central.storage-download.googleapis.com/maven2
    ].freeze
    module_function

    def compose_mapping(authority, version)
      raise Failure, 'compiler_plugin_mapping_unavailable' unless authority['state'] == 'collected' && authority['toolchain_version'] == version
      body = authority.fetch('body'); commit = authority.fetch('commit')
      unless commit.match?(/\A[0-9a-f]{40}\z/) && authority['url'] == API + '/contents/' + SOURCE + '?ref=' + commit &&
             body.is_a?(String) && body.bytesize <= MAX_SOURCE && body.valid_encoding? && !body.include?("\0") &&
             authority['sha256'] == Digest::SHA256.hexdigest(body) && authority['blob'] == Digest::SHA1.hexdigest("blob #{body.bytesize}\0" + body)
        raise Failure, 'compiler_plugin_mapping_identity_mismatch'
      end
      # This is a narrow source reader, not a Kotlin evaluator. Unknown mapping
      # forms fail incomplete; the result only supplies a reference lead.
      text = body.gsub(%r{/\*.*?\*/}m, '').gsub(%r{//[^\n]*}, '')
      groups = text.scan(/^private const val KOTLIN_GROUP_ID\s*=\s*"([A-Za-z0-9_.+-]+)"\s*$/).flatten
      blocks = text.scan(/^data class ComposeCompilerPluginConfig\(val kotlinVersion: KotlinVersion\) : CompilerPluginConfig \{\n(.*?)^\}/m).flatten
      raise Failure, 'unsupported_compose_plugin_mapping' unless groups.size == 1 && blocks.size == 1
      names = blocks.first.scan(/override val mavenCoordinates\s*=\s*CompilerPluginConfig\.MavenCoordinates\(\s*groupId\s*=\s*KOTLIN_GROUP_ID,\s*artifactId\s*=\s*"([A-Za-z0-9_.+-]+)",\s*version\s*=\s*kotlinVersion\.notation,\s*\)/).flatten
      raise Failure, 'unsupported_compose_plugin_mapping' unless names.size == 1
      { 'group' => groups.first, 'name' => names.first }
    end

    def authority(http, version)
      raise Failure, 'invalid_executed_toolchain_version' unless version.is_a?(String) && version.match?(/\A\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?\z/) && version.size <= 80
      commit = http.get(API + '/commits/v' + version).fetch('sha')
      raise Failure, 'invalid_plugin_mapping_commit' unless commit.is_a?(String) && commit.match?(/\A[0-9a-f]{40}\z/)
      url = API + '/contents/' + SOURCE + '?ref=' + commit
      data = http.get(url)
      raise Failure, 'unsupported_plugin_mapping_file' unless data['type'] == 'file' && data['path'] == SOURCE && data['encoding'] == 'base64' && data['size'].is_a?(Integer) && data['size'] <= MAX_SOURCE
      body = Base64.strict_decode64(data.fetch('content').delete("\n")).force_encoding(Encoding::UTF_8)
      raise Failure, 'plugin_mapping_size_mismatch' unless data['size'] == body.bytesize
      result = { 'state' => 'collected', 'toolchain_version' => version, 'commit' => commit, 'url' => url,
        'blob' => data.fetch('sha'), 'body' => body, 'sha256' => Digest::SHA256.hexdigest(body) }
      compose_mapping(result, version)
      result
    rescue Failure, KeyError, TypeError, NoMethodError, ArgumentError => error
      { 'state' => 'incomplete', 'gaps' => [error.is_a?(Failure) ? error.message : 'malformed_compiler_plugin_mapping'] }
    end

    def component!(component)
      UpgradeGraph.component!(component.merge('kind' => 'maven'))
      raise Failure, 'unsafe_plugin_reference_coordinate' if component.values.any? { |value| %w[. ..].include?(value) }
      component
    end

    def fragment_roots(fragment, compiler, mapping)
      kotlin = fragment.fetch('kotlin')
      raise Failure, 'plugin_settings_compiler_version_mismatch' unless kotlin['version'] == compiler
      roots = kotlin.fetch('compilerPlugins').map do |plugin|
        dep = plugin.fetch('dependency')
        raise Failure, 'unsupported_plugin_classifier_or_packaging' if dep['classifier'] || dep['packagingType']
        component!({ 'group' => dep.fetch('groupId'), 'name' => dep.fetch('artifactId'), 'version' => dep.fetch('version') })
      end
      enabled = fragment.fetch('compose').fetch('enabled')
      raise Failure, 'unsupported_compose_enablement' unless [true, false].include?(enabled)
      roots << component!(mapping.fetch('compose').merge('version' => compiler)) if enabled && mapping['compose']
      unsupported = %w[allOpen noArg serialization dataframe powerAssert rpc lombok].any? { |key| kotlin.dig(key, 'enabled') == true } || fragment.dig('android', 'parcelize', 'enabled') == true
      raise Failure, 'unsupported_builtin_plugin_requirement' if unsupported
      roots.uniq.sort_by { |root| JSON.generate(root) }
    end

    def requirements(owners, authority: nil)
      result = { 'state' => 'incomplete', 'roots' => [], 'invocations' => [], 'selected_plugin_artifacts' => {}, 'gaps' => [] }
      raise Failure, 'compiler_plugin_owner_input_limit' if JSON.generate(owners).bytesize > AssessmentOwnership::MAX_BYTES
      raise Failure, 'selected_owner_inputs_unavailable' unless owners['state'] == 'collected'
      settings = owners.fetch('effective_settings')
      raise Failure, 'compiler_plugin_settings_limit' if JSON.generate(settings).bytesize > MAX_SETTINGS
      raise Failure, 'compiler_plugin_settings_identity_mismatch' unless Maintenance.digest(settings) == owners.fetch('effective_settings_sha256')
      plugins, = AssessmentOwnership.plugin_selections(owners)
      mapping = {}; gaps = []
      begin
        mapping['compose'] = compose_mapping(authority || {}, owners.fetch('toolchain_version'))
      rescue Failure => error
        gaps << error.message if settings.values.any? { |fragments| fragments.values.any? { |f| f.dig('compose', 'enabled') == true } }
      end
      calls = owners.fetch('invocations').reject { |call| call.fetch('plugins').empty? }.filter_map do |call|
        fragments = settings.fetch(call.fetch('module')).select do |key, _fragment|
          key.start_with?('settings@') && key.delete_prefix('settings@').split('+').include?(call.fetch('platform'))
        end
        raise Failure, 'compiler_plugin_settings_scope_unavailable' if fragments.empty?
        sets = fragments.values.map { |fragment| fragment_roots(fragment, owners.fetch('compiler_version'), mapping) }.uniq
        raise Failure, 'conflicting_effective_plugin_roots' unless sets.size == 1
        call.merge('requirements' => sets.first)
      end
      roots = calls.flat_map { |call| call['requirements'] }.uniq.sort_by { |root| JSON.generate(root) }
      raise Failure, 'compiler_plugin_root_limit' if roots.size > MAX_ROOTS
      result.merge('state' => gaps.empty? ? 'collected' : 'incomplete', 'gaps' => gaps, 'roots' => roots,
        'invocations' => calls, 'selected_plugin_artifacts' => plugins, 'settings_sha256' => owners['effective_settings_sha256'],
        'mapping' => authority, 'scope' => 'invocations_with_selected_plugin_inputs_not_activation_or_complete_classpaths')
    rescue Failure, KeyError, TypeError, NoMethodError, ArgumentError => error
      result.merge('gaps' => [error.is_a?(Failure) ? error.message : 'compiler_plugin_settings_unavailable'])
    end

    def artifact_url(component, registry = nil)
      component!(component)
      root = (registry || ENV.fetch('KOTLIN_DEFAULT_MAVEN_CENTRAL_URL', 'https://repo.maven.apache.org/maven2')).delete_suffix('/')
      raise Failure, 'unsupported_plugin_reference_registry' unless MAVEN_CENTRAL_ENDPOINTS.include?(root)
      root = 'https://dl.google.com/dl/android/maven2' if component['group'].start_with?('androidx.', 'com.android.')
      root + '/' + component['group'].tr('.', '/') + '/' + component['name'] + '/' + component['version'] + '/' + component['name'] + '-' + component['version'] + '.jar'
    end

    def publication_receipt_urls(url)
      endpoint = MAVEN_CENTRAL_ENDPOINTS.find { |root| url.start_with?(root + '/') }
      return [url] unless endpoint

      path = url.delete_prefix(endpoint)
      return [url] unless path.match?(%r{\A(?:/[A-Za-z0-9_][A-Za-z0-9_.+-]*)+\.(?:aar|jar|klib)(?:\.sha256)?\z})

      # A Central mirror selects the same publication path. Preserve the
      # actual response URL and prefer the canonical endpoint when available.
      MAVEN_CENTRAL_ENDPOINTS.map { |root| root + path }
    end

    def collect_pair(http, specifications)
      specs = specifications.compact
      raise Failure, 'compiler_plugin_phase_limit' if specs.size > 2
      roots = specs.values.flat_map { |spec| spec.fetch('roots') }.uniq.sort_by { |root| JSON.generate(root) }
      raise Failure, 'compiler_plugin_reference_root_limit' if roots.size > MAX_ROOTS
      used = 0; service_inventories = {}
      service_deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + [http.remaining_seconds, 30].min
      references = roots.map do |root|
        url = artifact_url(root)
        begin
          # Reserve a complete HTTP body allowance, so even an unexpected file
          # cannot overshoot the shared byte budget or trigger a fallback.
          raise Failure, 'compiler_plugin_reference_byte_budget' if used + MAX_ARTIFACT > MAX_REFERENCE_BYTES
          body = http.get(url, json: false)
          raise Failure, 'compiler_plugin_artifact_size_limit' unless body.is_a?(String) && body.bytesize.positive? && body.bytesize <= MAX_ARTIFACT
          used += body.bytesize
          identity = { 'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize }
          receipt = http.receipts.find { |row| row['url'] == url && row['sha256'] == identity['sha256'] && row['bytes'] == body.bytesize }
          raise Failure, 'compiler_plugin_artifact_receipt_missing' unless receipt
          # Inspection is supplemental: an unreadable service layout cannot
          # erase the independent publication-byte match or advisory results.
          services = service_inventories[identity] ||= AssessmentServices.inventory(body, seconds: service_deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC))
          { 'state' => 'collected', 'component' => root, 'identity' => identity, 'url' => url, 'retrieved_at' => receipt.fetch('retrieved_at'),
            'services' => services }
        rescue Failure => error
          { 'state' => 'incomplete', 'component' => root, 'url' => url, 'reason' => error.message }
        end
      end
      specifications.to_h do |phase, spec|
        [phase, spec ? bind(spec, references) : { 'state' => 'not_requested', 'gaps' => [] }]
      end
    rescue Failure, KeyError, TypeError, NoMethodError => error
      specifications.to_h { |phase, _| [phase, { 'state' => 'incomplete', 'gaps' => [error.is_a?(Failure) ? error.message : 'malformed_plugin_reference_input'] }] }
    end

    def bind(spec, references)
      gaps = spec.fetch('gaps').dup
      relevant = references.select { |reference| spec.fetch('roots').include?(reference['component']) }
      gaps.concat(relevant.filter_map { |reference| reference['reason'] })
      bindings = spec.fetch('selected_plugin_artifacts').sort.map do |path, identity|
        scopes = spec.fetch('invocations').select { |call| call['plugins'].include?(path) }.map do |call|
          matches = relevant.select { |ref| ref['state'] == 'collected' && ref['identity'] == identity.slice('sha256', 'bytes') && call['requirements'].include?(ref['component']) }.map { |ref| ref['component'] }
          call.slice('module', 'platform', 'producer', 'version', 'span_id', 'arguments_sha256').merge('matching_components' => matches)
        end
        owners = scopes.flat_map { |scope| scope['matching_components'] }.uniq
        state = if owners.size > 1 then 'selected_plugin_owner_ambiguous'
                elsif owners.empty? then 'selected_plugin_owner_unassigned'
                elsif scopes.any? { |scope| scope['matching_components'] != owners } then 'selected_plugin_scope_conflict'
                else 'published_plugin_bytes_match'
                end
        gaps << state unless state == 'published_plugin_bytes_match'
        { 'path' => path, 'identity' => identity, 'state' => state, 'components' => owners, 'invocations' => scopes }
      end
      spec.fetch('invocations').each do |call|
        call['requirements'].each do |root|
          reference = relevant.find { |ref| ref['component'] == root && ref['state'] == 'collected' }
          unless reference && call['plugins'].any? { |path| spec['selected_plugin_artifacts'][path].slice('sha256', 'bytes') == reference['identity'] }
            gaps << 'configured_plugin_reference_not_selected'
          end
        end
      end
      { 'state' => gaps.empty? && spec['state'] == 'collected' ? 'complete' : 'incomplete',
        'scope' => 'scoped_selected_plugin_published_bytes_not_transitive_or_complete_classpaths', 'gaps' => gaps.uniq.sort,
        'requirements_sha256' => Maintenance.digest(spec), 'references' => relevant, 'bindings' => bindings,
        'selected_plugins' => bindings.size, 'verified_plugins' => bindings.count { |binding| binding['state'] == 'published_plugin_bytes_match' },
        'service_artifacts' => AssessmentServices.selected(bindings, relevant),
        'selected_classpath_proven' => false, 'adoption_authorized' => false, 'retirement_authorized' => false }
    end
  end
end
