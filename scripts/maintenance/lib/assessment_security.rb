# frozen_string_literal: true

require_relative 'advisory_review'
require_relative 'upgrade_graph'
require_relative 'build_inputs'
require_relative 'jetifier_conditions'
require_relative 'assessment_ownership'
require_relative 'assessment_compiler_plugins'
require_relative 'assessment_classpaths'
require_relative 'assessment_jvm_compiler_jar'
require_relative 'assessment_native_compiler_jar'
require_relative 'assessment_native_runtime_jdk'
require_relative 'assessment_compiler_libraries'
require_relative 'assessment_publication_queue'
require_relative 'assessment_swift_exporter_classpath'
require_relative 'assessment_swift_exporter_runtime_jdk'
require_relative 'assessment_android_app_ownership'
require_relative 'assessment_android_transform'
require_relative 'assessment_simulator_stdlib'
require_relative 'assessment_simulator_test_output'
require_relative 'assessment_ios_app_link_driver'
require_relative 'assessment_ios_app_linker'
require_relative 'assessment_ios_sdk_stub'
require_relative 'assessment_ios_sdk_inventory'
require_relative 'assessment_archive_jar_cache'
require_relative 'assessment_selected_archive_ranges'
require_relative 'assessment_embedded_antlr'
require_relative 'assessment_non_jar_ownership'
require_relative 'assessment_embedded_classes'
require_relative 'assessment_bootstrap_ownership'

module Maintenance
  module AssessmentSecurity
    ARCHIVE_REFERENCE_LIMIT = 32
    ARCHIVE_JAR_FALLBACK_LIMIT = 4
    ARCHIVE_JAR_FALLBACK_BYTES = AssessmentCompilerLibraries::MAX_BODY
    ARCHIVE_FOLLOWUP_BATCHES = AssessmentPublicationQueue::LIMITS.fetch('batches')
    ADVISORY_QUERY_LIMIT = 4096
    ADVISORY_FINDING_LIMIT = 1024
    ADVISORY_BINDING_LIMIT = 8192
    module_function

    def queries(graphs, provenance, plugin_authority: nil, compiler_traces: nil, downloaded_artifacts: nil, bootstrap: {}, registry: nil, swift_selection: nil)
      queries = UpgradeGraph.toolchain_queries(graphs).fetch('queries')
      origins = queries.to_h { |query| [Maintenance.digest(query), ['module_resolution']] }
      gaps = provenance.fetch('gaps', []).dup
      # Re-derive from bound producers, never trust a stored coverage/true flag.
      ownership = AssessmentOwnership.derive(provenance)
      gaps.concat(ownership.fetch('gaps'))
      bootstrap_rows = AssessmentBootstrapOwnership.bind(ownership, bootstrap)
      bootstrap_rows.map { |row| row.fetch('component') }.uniq.each do |component|
        query = AssessmentCompilerLibraries.query(component)
        queries << query
        (origins[Maintenance.digest(query)] ||= []) << 'independently_reviewed_bootstrap_member'
      end
      classpaths = AssessmentClasspaths.analyze(provenance.fetch('owner_inputs', {}), provenance.fetch('archives', []), traces: compiler_traces)
      gaps.concat(classpaths.fetch('gaps'))
      owners = provenance.fetch('owner_inputs', {})
      non_jar = if downloaded_artifacts || !provenance.fetch('uninspected_downloaded_artifact_kinds', {}).empty?
                  AssessmentNonJarOwnership.selection(owners, downloaded_artifacts, traces: compiler_traces, registry: registry)
                end
      capture = owners.fetch('compiler_classpaths', {})
      jvm_image_proofs = [AssessmentJvmSystemImage::PROOF, AssessmentJvmSystemImage::SHARED_PROOF, AssessmentJvmSystemImage::EXPORTER_PROOF]
      jvm_images = jvm_image_proofs.select { |proof| capture.key?(proof) }.to_h do |proof|
        result = AssessmentJvmSystemImage.derive(capture, compiler_traces, owners['compiler_version'], proof: proof)
        gaps.concat(result.fetch('gaps'))
        [proof, result]
      end
      if owners.key?(AssessmentSwiftExporterRuntimeJdk::PROOF)
        runtime_jdk = AssessmentSwiftExporterRuntimeJdk.derive(compiler_traces, owners)
        gaps.concat(runtime_jdk.fetch('gaps'))
        jvm_images[AssessmentSwiftExporterRuntimeJdk::PROOF] = runtime_jdk
      end
      stdlib = AssessmentSimulatorStdlib.derive(capture, compiler_traces, owners['compiler_version'])
      gaps << AssessmentSimulatorStdlib::GAP unless stdlib['state'] == 'test_link_stdlib_bytes_matched'
      native_compiler = {}
      native_proof = AssessmentNativeCompilerJar::PROOF
      if capture.key?(native_proof) || Array(capture['invocations']).any? { |call| call['producer'] == 'konanc' }
        defining_jar = AssessmentNativeCompilerJar.derive(capture[native_proof], compiler_traces, downloaded_artifacts, owners['compiler_version'])
        jdk_proof = AssessmentNativeRuntimeJdk::PROOF
        runtime_jdk = AssessmentNativeRuntimeJdk.derive(capture[jdk_proof], capture[native_proof], defining_jar)
        native_compiler.merge!(native_proof => defining_jar, jdk_proof => runtime_jdk)
        native_compiler[AssessmentSimulatorStdlib::BUNDLED_PROOF] = AssessmentSimulatorStdlib.bundled_coverage(capture, defining_jar)
        gaps.concat(defining_jar.fetch('gaps'), runtime_jdk.fetch('gaps'))
      end
      simulator_platforms = AssessmentSimulatorStdlib.derive_platforms(capture, stdlib)
      gaps << AssessmentSimulatorStdlib::PLATFORM_GAP unless simulator_platforms['state'] == 'test_link_platform_klib_bytes_matched'
      simulator_linker = AssessmentSimulatorStdlib.derive_linker(capture, stdlib)
      simulator_output = AssessmentSimulatorTestOutput.derive(capture, compiler_traces, simulator_linker)
      if capture.key?('ios_simulator_test_stdlib') || Array(capture['invocations']).any? { |call| call['producer'] == 'konanc' }
        gaps.concat(simulator_linker.fetch('gaps'), simulator_output.fetch('gaps'))
      end
      app_link_driver = AssessmentIosAppLinkDriver.derive(capture, owners['compiler_version'])
      app_linker = AssessmentIosAppLinker.derive(capture, app_link_driver)
      sdk_stubs = AssessmentIosSdkStub::LIBRARIES.keys.to_h do |library|
        [AssessmentIosSdkStub.proof(library), AssessmentIosSdkStub.derive(capture, app_linker, library)]
      end
      sdk_inventory = AssessmentIosSdkInventory.derive(capture, app_linker)
      if capture.key?('swift_export_archive_links')
        gaps.concat(app_link_driver.fetch('gaps'), app_linker.fetch('gaps'), sdk_inventory.fetch('gaps'))
        sdk_stubs.each_value { |proof| gaps.concat(proof.fetch('gaps')) }
      end
      plugin_requirements = AssessmentCompilerPlugins.requirements(owners, authority: plugin_authority)
      gaps.concat(plugin_requirements.fetch('gaps'))
      plugin_requirements.fetch('roots').each do |component|
        query = { 'package' => { 'ecosystem' => 'Maven', 'name' => component['group'] + ':' + component['name'] }, 'version' => component['version'] }
        queries << query
        (origins[Maintenance.digest(query)] ||= []) << 'configured_compiler_plugin_reference_lead'
      end
      library_requirements = AssessmentCompilerLibraries.requirements(provenance, classpaths: classpaths,
        delegated_non_jars: non_jar&.fetch('requirements'), registry: registry)
      library_requirements.fetch('inputs').filter_map { |input| input.dig('lead', 'component') }.uniq.each do |component|
        query = AssessmentCompilerLibraries.query(component)
        queries << query
        (origins[Maintenance.digest(query)] ||= []) << 'compiler_library_publication_lead_unverified'
      end
      transform = AssessmentAndroidTransform.derive(owners.fetch('delegated_graphs', []))
      gaps << AssessmentAndroidTransform::GAP unless transform['state'] == 'selected_transform_member_matches'
      if owners['state'] == 'collected'
        delegated = owners.fetch('delegated_graphs')
        gaps << 'delegated_transform_or_agp_conditions_unproven' unless measured_android_conditions?(delegated)
        gaps << 'delegated_uncollected_configurations' unless BuildInputs.delegated_complete?(delegated)
        delegated.each do |packet|
          BuildInputs.delegated!(packet.fetch('data')).each do |scope|
            Array(scope['nodes']).each do |node|
              component = node.fetch('component')
              next unless component['kind'] == 'maven'
              query = { 'package' => { 'ecosystem' => 'Maven', 'name' => component['group'] + ':' + component['name'] }, 'version' => component['version'] }
              queries << query
              (origins[Maintenance.digest(query)] ||= []) << 'observed_delegated_configuration'
            end
          end
        end
      else
        gaps += Array(owners['gaps']) + ['selected_compiler_and_delegated_producer_unavailable']
      end
      archives = provenance.fetch('archives', [])
      claims = archive_claims(provenance, ownership: ownership, classpaths: classpaths)
      embedded_selection = AssessmentEmbeddedClasses.selection(archives, ownership, capture.fetch('inputs', {}).values)
      AssessmentEmbeddedPackaging.advisory_leads(embedded_selection).each do |component|
        query = AssessmentCompilerLibraries.query(component)
        queries << query
        (origins[Maintenance.digest(query)] ||= []) << 'possible_embedded_publisher_overlay'
      end
      archives.each do |archive|
        archive.fetch('metadata').each do |metadata|
          component = metadata.fetch('component')
          UpgradeGraph.component!(component.merge('kind' => 'maven'))
          query = { 'package' => { 'ecosystem' => 'Maven', 'name' => component['group'] + ':' + component['name'] }, 'version' => component['version'] }
          queries << query
          (origins[Maintenance.digest(query)] ||= []) << 'embedded_archive_claim'
        end
        gaps << 'unassigned_archive_metadata' unless archive.fetch('gaps').empty?
      end
      locks = provenance.fetch('swift_locks', {})
      if swift_selection
        swift = swift_selection.fetch('pins')
        input = AssessmentSwiftProvider.query_inputs(swift)
        gaps.concat(swift_selection.fetch('gaps'))
        queries.concat(input.fetch('queries'))
        input.fetch('origins').each { |key, values| (origins[key] ||= []).concat(values) }
      else
        # Older retained packets carried only declared lock pins.
        gaps << 'swift_lock_graph_unavailable' if locks.empty?
        swift = {}
        locks.each_value do |lock|
          lock.fetch('pins').each do |pin|
            uri = URI(pin.fetch('location'))
            revision = pin.fetch('state').fetch('revision')
            unless pin['kind'] == 'remoteSourceControl' && uri.scheme == 'https' && !uri.userinfo && uri.host == 'github.com' && uri.path.match?(%r{\A/[^/]+/[^/]+(?:\.git)?\z}) && revision.match?(/\A[0-9a-f]{40}\z/)
              gaps << 'unsupported_swift_pin_provenance'
              next
            end
            identity = [pin.fetch('identity'), uri.to_s.sub(/\.git$/, '')]
            gaps << 'conflicting_swift_locked_revisions' if swift[identity] && swift[identity] != revision
            swift[identity] = revision
            query = { 'commit' => revision }
            queries << query
            (origins[Maintenance.digest(query)] ||= []) << 'swift_locked_commit'
          end
        end
      end
      %w[archives compiler_plugins].each do |kind|
        ownership.fetch(kind).each do |binding|
          next unless binding['state'] == 'selected_maven_owner_observed'
          binding.fetch('components').each do |component|
            query = { 'package' => { 'ecosystem' => 'Maven', 'name' => component['group'] + ':' + component['name'] }, 'version' => component['version'] }
            queries << query
            (origins[Maintenance.digest(query)] ||= []) << (kind == 'archives' ? 'selected_archive_byte_binding' : 'selected_compiler_plugin_byte_binding')
          end
        end
      end
      gaps << 'selected_build_owner_classpaths_unproven' unless ownership['selected_classpath_proven'] == true
      gaps << 'embedded_claims_need_independent_byte_attribution' if archives.any? { |archive| !archive['metadata'].empty? } && provenance['identity_authority'] != 'independent_byte_references'
      compiler_members = {}
      if capture.key?(AssessmentAndroidResourceJar::MAPLIBRE_CAPTURE)
        compiler_members[AssessmentAndroidAppOwnership::MAPLIBRE_COMPILER_PROOF] =
          { 'reads' => AssessmentAndroidAppOwnership.maplibre_compiler_reads(capture, compiler_traces) }
      end
      if capture.key?(AssessmentAndroidResourceJar::AAR_CAPTURE)
        compiler_members[AssessmentAndroidAppOwnership::AAR_COMPILER_PROOF] =
          AssessmentAndroidAppOwnership.selected_aar_compiler_members(capture, compiler_traces)
      end
      app = AssessmentAndroidAppOwnership
      app_selections = app.selections(graphs, owners, compiler_traces)
      geojson_capture = AssessmentAndroidResourceJar::GEOJSON_CAPTURE
      if capture.key?(geojson_capture) && !app.compiler_jar_calls(capture, app::GEOJSON_PATH).empty?
        selection = app_selections.fetch(app::CHECKSUM_PROOF, {})
        bindings = Array(selection['bindings']).select { |row| row['path'] == app::GEOJSON_PATH }
        compiler_members[app::GEOJSON_COMPILER_PROOF] = {
          'reads' => app.compiler_jar_reads(capture, compiler_traces, app::GEOJSON_PATH, geojson_capture),
          'selection' => selection.slice('state', 'capture_sha256').merge('bindings' => bindings)
        }
      end
      { 'queries' => queries.uniq.sort_by { |query| JSON.generate(query) }, 'origins' => origins.transform_values { |value| value.uniq.sort },
        'gaps' => gaps.uniq.sort, 'archive_claims' => claims.uniq, 'downloaded_archive_count' => archives.size, 'swift_locked_package_count' => swift.size,
        'plugin_requirements' => plugin_requirements, 'library_requirements' => library_requirements,
        'non_jar_selection' => non_jar,
        'bootstrap_ownership' => bootstrap.slice('state', 'version', 'source_receipt', 'distribution_sha256', 'attribution_sha256')
          .merge('matches' => bootstrap_rows.uniq { |row| row.fetch('identity') }.size),
        'bootstrap_archives' => bootstrap_rows.map { |row| row.fetch('identity') }.uniq,
        'bootstrap_archive_references' => bootstrap_rows.select { |row| row['authority'] == 'maven_byte_reference' }
          .map { |row| row.slice('identity', 'component') }.uniq,
        'selected_archive_inventory' => ownership.fetch('archives').select { |row| row['selection_observed'] }
          .map { |row| row.slice('path', 'identity', 'state') },
        'jvm_disabled_default_library_spans' => AssessmentClasspaths.jvm_spans_without_default_libraries(capture, compiler_traces, owners['compiler_version']),
        'embedded_class_selection' => embedded_selection,
        'jvm_compiler_jar_selection' => capture[AssessmentJvmCompilerJar::CAPTURE] && AssessmentJvmCompilerJar.selection(jvm_images, owners['compiler_version']),
        'embedded_antlr_selection' => AssessmentEmbeddedAntlr.selection(provenance, ownership),
        'android_app_library_selections' => app_selections,
        'swift_exporter_classpath_selection' => AssessmentSwiftExporterClasspath.selection(graphs, owners, compiler_traces, registry: registry),
        'swift_exporter_runtime_selection' => AssessmentSwiftExporterRuntime.selection(graphs, owners, compiler_traces, downloaded_artifacts),
        'observed_owner_inputs' => owners.slice('state', 'compiler_version', 'complete_target_graph').merge('selected_plugin_count' => owners.fetch('selected_plugin_artifacts', {}).size,
          'maplibre_native_transform' => transform,
          'simulator_test_stdlib' => stdlib,
          'simulator_test_platform_klibs' => simulator_platforms,
          'simulator_test_linker' => simulator_linker,
          'simulator_test_executable_output' => simulator_output,
          AssessmentIosAppLinkDriver::PROOF => app_link_driver,
          AssessmentIosAppLinker::PROOF => app_linker,
          AssessmentIosSdkInventory::PROOF => sdk_inventory,
          'byte_bindings' => ownership.slice('state', 'authority', 'coverage', 'gaps').merge('sha256' => Maintenance.digest(ownership)),
          'compiler_classpaths' => classpaths.slice('state', 'coverage', 'gaps').merge('sha256' => Maintenance.digest(classpaths)))
          .merge(jvm_images, native_compiler, sdk_stubs) }.merge(compiler_members)
    rescue KeyError, TypeError, NoMethodError, URI::InvalidURIError
      raise Failure, 'Malformed assessment security provenance'
    end

    def measured_android_conditions?(delegated)
      # A listener's own observed flag cannot establish complete project scope
      # or consistent identity and action counts. Advisory queries still run.
      %w[bounded_disabled review_required].include?(JetifierConditions.read(delegated).fetch('state'))
    rescue Failure
      false
    end

    def archive_claims(provenance, ownership:, classpaths:)
      ownership_rows = ownership.fetch('archives').to_h { |row| [row.values_at('scope', 'path', 'identity'), row] }
      selected = ownership_rows.values.select { |row| row['state'] == 'selected_maven_owner_observed' }
      selected_keys = (selected + classpaths.fetch('archive_observations')).map { |row| row.values_at('scope', 'path', 'identity') }.to_h { |key| [key, true] }
      toolchain = provenance.dig('owner_inputs', 'toolchain_version')
      scopes = ownership.fetch('scopes', {})
      claims = provenance.fetch('archives', []).filter_map do |archive|
        metadata = archive.fetch('metadata')
        key = archive.values_at('scope', 'path', 'identity')
        binding = ownership_rows[key]
        if (outer = embedded_container_claim(archive, binding))
          next outer
        end
        if binding && (binding['selection_observed'] || selected_keys.key?(key))
          canonical = selected_cache_jar_claim(archive, binding)
          next canonical if canonical
        end
        next unless metadata.one? && archive.fetch('gaps').empty?

        component = metadata.first.fetch('component')
        claim = { 'component' => component, 'identity' => archive.fetch('identity'), 'build_selected' => selected_keys.key?(key) }
        if !claim['build_selected'] && settings_classpath_archive?(archive, component, ownership_rows[key], scopes, toolchain)
          claim.merge!('build_selected' => true, 'selection_scope' => 'delegated_gradle_settings_classpath')
        end
        claim
      end
      claims.group_by { |row| row.values_at('component', 'identity') }.values.map do |rows|
        rows.min_by { |row| archive_claim_priority(row) }
      end
    end

    def selected_cache_jar_claim(archive, binding)
      token = "{#{archive.fetch('scope')}}/#{archive.fetch('path')}"
      lead = AssessmentCompilerLibraries.lead(token)
      return unless lead.values_at('extension', 'member', 'classifier') == ['jar', nil, nil]

      component = lead.fetch('component')
      owners = binding.fetch('components')
      return unless owners.empty? || owners == [component.merge('kind' => 'maven')]

      { 'component' => component, 'identity' => archive.fetch('identity'), 'build_selected' => true,
        'selection_scope' => 'selected_maven_cache_jar' }
    rescue Failure
      nil
    end

    def embedded_container_claim(archive, binding)
      return unless binding && binding['state'] == 'embedded_claim_conflict' && binding['selection_observed'] &&
        binding.fetch('components').one?

      component = binding.fetch('components').first.slice('group', 'name', 'version')
      name = "#{component.fetch('name')}-#{component.fetch('version')}.jar"
      return unless File.basename(archive.fetch('path')) == name && binding.fetch('selected_references').any? do |reference|
        reference.values_at('component', 'name') == [component.merge('kind' => 'maven'), name]
      end

      # An embedded dependency's metadata is neither the container coordinate
      # nor proof of its classes. Queue the independent outer publication and
      # keep the embedded rows available for advisories and attribution.
      { 'component' => component, 'identity' => archive.fetch('identity'), 'build_selected' => true,
        'selection_scope' => 'delegated_resolver_outer_archive' }
    end

    def settings_classpath_archive?(archive, component, binding, scopes, toolchain)
      return false unless binding && binding['state'] == 'selected_maven_owner_unassigned' && toolchain.to_s.match?(/\A\d+\.\d+\.\d+\z/)

      # The resolver's byte match establishes selection of an opaque file.
      # A canonical bundle member can give a publisher lead. A shaded outer
      # JAR with another artifact's embedded metadata cannot supply that lead.
      name = "#{component.fetch('name')}-#{component.fetch('version')}.jar"
      return false unless archive.values_at('scope', 'path') == ['cache', "bootstrap/kotlin-cli-#{toolchain}/extra/jars/#{name}"]

      binding.fetch('selected_references').any? do |reference|
        reference['name'] == name && reference.dig('component', 'kind') == 'opaque' &&
          scopes.fetch(reference['scope_id'], {}).values_at('project', 'owner', 'configuration') == [':', 'settings', 'classpath']
      end
    end

    def archive_claim_priority(row)
      return 2 unless row['build_selected'] == true

      row['selection_scope'] == 'delegated_gradle_settings_classpath' ? 1 : 0
    end

    def compiler_jar_evidence(references, receipts:, output:, checksum_window: nil)
      return {} if references.empty?

      receipts = receipts.to_h { |receipt| [Maintenance.digest(receipt), receipt] }
      references.select do |reference|
        reference.values_at('state', 'extension', 'classifier') == ['collected', 'jar', nil] && !reference['members']
      end.group_by { |reference| reference['url'] }.filter_map do |url, options|
        next unless url.is_a?(String) && options.one?

        reference = options.first
        receipt = receipts[reference['receipt_sha256']]
        next unless receipt && receipt.values_at('url', 'request_sha256', 'retrieved_at', 'transport') ==
          [reference['request_url'], Maintenance.digest(nil), reference['retrieved_at'], 'https'] && !receipt['redirect']

        case reference['authority']
        when 'published_artifact_bytes'
          next unless publication_receipt_matches?(receipt, url) && reference['identity'] == receipt.slice('sha256', 'bytes')

          AssessmentOwnership.identity!(reference['identity'])
        when 'published_sha256_sidecar'
          next unless publication_receipt_matches?(receipt, url + '.sha256')
          next if checksum_window && !checksum_window.cover?(Time.iso8601(receipt.fetch('retrieved_at')))

          body = retained_archive_checksum(output, receipt)
          next unless reference['identity'] == { 'sha256' => AssessmentCompilerLibraries.checksum(body, url) }
        else
          next
        end
        [url, reference]
      rescue Failure, ArgumentError, KeyError, TypeError, SystemCallError
        nil
      end.to_h
    end

    def publication_receipt_matches?(receipt, url)
      receipt['url'] == url || (receipt['retained_from_packet_sha256'] &&
        AssessmentCompilerPlugins.publication_receipt_urls(url).include?(receipt['url']))
    end

    def app_jar_checksums(selection, libraries, receipts:, output:, now:, max_age_seconds:)
      return {} unless selection && selection['state'] == 'selected' && max_age_seconds.is_a?(Integer) && max_age_seconds.positive?

      components = selection.fetch('bindings').map { |row| row.fetch('component') }.uniq
      references = libraries.fetch('references', []).select do |reference|
        reference['authority'] == 'published_sha256_sidecar' && components.include?(reference['component'])
      end
      compiler_jar_evidence(references, receipts: receipts, output: output, checksum_window: (now - max_age_seconds)..now)
    end

    def retained_archive_checksum(directory, receipt)
      digest = receipt.fetch('sha256')
      bytes = receipt.fetch('bytes')
      limit = AssessmentCompilerLibraries::MAX_CHECKSUM
      unless AssessmentPacket::SHA.match?(digest.to_s) && bytes.is_a?(Integer) && bytes.between?(1, limit)
        raise Failure, 'invalid_archive_checksum_receipt'
      end

      file = File.join(directory, digest + '.body')
      File.open(file, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |stream|
        raise Failure, 'invalid_archive_checksum_receipt' unless stream.stat.file? && stream.stat.size == bytes

        body = stream.read(bytes + 1)
        unless body && body.bytesize == bytes && Digest::SHA256.hexdigest(body) == digest
          raise Failure, 'invalid_archive_checksum_receipt'
        end
        body
      end
    end

    def archive_checksum_reference(http, row, missing_checksums)
      url = row.fetch('url')
      failure = missing_checksums[url]
      failures_before = http.respond_to?(:failures) ? http.failures.size : nil
      raise Failure, failure.fetch('reason') if failure

      body = http.get(url, json: false, max_bytes: AssessmentCompilerLibraries::MAX_CHECKSUM)
      checksum = body.strip[/\A([0-9a-fA-F]{64})(?:\s+[^\r\n]+)?\z/, 1]
      raise Failure, 'published_maven_checksum_missing' unless checksum

      matches = checksum.downcase == row.dig('identity', 'sha256')
      row.merge('state' => matches ? 'published_checksum_matches' : 'published_bytes_differ', 'reference_sha256' => checksum.downcase)
    rescue Failure => error
      if !failure && failures_before && error.message == 'provider_http_404' && http.failures.size == failures_before + 1
        recorded = http.failures.last
        # Share only this GET's actual failure; retain its original clock.
        if recorded.is_a?(Hash) && recorded.values_at('url', 'url_sha256', 'request_sha256', 'reason') ==
            [url, Digest::SHA256.hexdigest(url), Maintenance.digest(nil), 'provider_http_404'] && recorded['retrieved_at'].is_a?(String)
          failure = missing_checksums[url] = recorded.dup.freeze
        end
      end
      result = row.merge('state' => 'incomplete', 'reason' => error.message)
      result['provider_failure'] = failure.dup if failure
      result
    end

    def archive_jar_url(component)
      UpgradeGraph.component!(component.merge('kind' => 'maven'))
      raise Failure, 'unsafe_maven_reference_coordinate' if component.values.any? { |value| %w[. ..].include?(value) }

      AssessmentCompilerPlugins.artifact_url(component)
    end

    def paired_archive_references(http, phase_claims, compiler_references: {}, acquire: true, archive_cache: nil, archive_ranges: nil, bootstrap: {}, priority: nil)
      eligible = {}
      if phase_claims.keys.sort == %w[baseline candidate]
        paired = phase_claims.values.map do |claims|
          claims.group_by { |claim| archive_jar_url(claim.fetch('component')) }
        end
        paired.first.each do |url, first|
          second = paired.last.fetch(url, [])
          next unless first.one? && second.one? && first.first['build_selected'] == true && second.first['build_selected'] == true &&
            first.first['identity'] == second.first['identity']

          identity = first.first.fetch('identity')
          AssessmentOwnership.identity!(identity)
          eligible[url] = identity
        end
      end
      retained = archive_cache && eligible.any? ? archive_cache.load : {}
      range = archive_ranges&.replay(phase_claims)
      retained[range.fetch('url')] = range if range
      missing = {}
      batch = { 'eligible' => eligible, 'retained' => retained, 'results' => {}, 'reserved_bytes' => 0, 'priority' => priority }
      phase_claims.to_h do |phase, claims|
        [phase, byte_references(http, claims, missing_checksums: missing, compiler_references: compiler_references.fetch(phase, []),
          acquire: acquire, fallback_batch: batch, bootstrap: bootstrap.fetch(phase, []))]
      end
    end

    def recover_paired_archive_fallbacks(http, evidence, failures: nil)
      return evidence unless evidence.keys.sort == %w[baseline candidate] && evidence.values.all? do |phase|
        phase.fetch('references').any? { |row| row['build_selected'] == true && row['reason'] == 'provider_http_404' }
      end

      recorded = (failures || http.failures).select { |row| row['reason'] == 'provider_http_404' }.group_by { |row| row['url'] }
      candidates = evidence.transform_values do |phase|
        phase.fetch('references').filter_map do |row|
          url = archive_jar_url(row.fetch('component'))
          absent = row['provider_failure']
          next unless row.values_at('build_selected', 'state', 'reason', 'url') == [true, 'incomplete', 'provider_http_404', url + '.sha256'] &&
            recorded.fetch(row['url'], []).include?(absent) && absent.values_at('request_sha256', 'url_sha256') ==
              [Maintenance.digest(nil), Digest::SHA256.hexdigest(row.fetch('url'))]

          id = row.fetch('identity')
          AssessmentOwnership.identity!(id)
          [url, id] if id.fetch('bytes') <= ARCHIVE_JAR_FALLBACK_BYTES
        end.group_by(&:first).filter_map { |url, rows| [url, rows.first.last] if rows.one? }.to_h
      end
      matches = candidates.fetch('baseline').select { |url, id| candidates.fetch('candidate')[url] == id }
      batches = []
      matches.each do |url, identity|
        current = batches.last || []
        if batches.empty? || current.size == ARCHIVE_JAR_FALLBACK_LIMIT ||
            current.sum { |_key, id| id.fetch('bytes') } + identity.fetch('bytes') > ARCHIVE_JAR_FALLBACK_BYTES
          break if batches.size == ARCHIVE_FOLLOWUP_BATCHES

          current = []
          batches << current
        end
        current << [url, identity]
      end
      verified = {}
      batches.each do |batch|
        # Admit a whole batch under the caller's remaining shared provider
        # limits. Previously proven 404 sidecars never cost another request.
        http.require_capacity!(requests: batch.size, bytes: batch.sum { |_url, id| id.fetch('bytes') })
        batch.each { |url, identity| verified[url] = archive_jar_fallback(http, url, identity) }
      rescue Failure
        break
      end
      return evidence if verified.empty?

      evidence.transform_values do |phase|
        references = phase.fetch('references').map do |row|
          url = row['url']&.delete_suffix('.sha256')
          result = verified[url]
          next row unless result && candidates.values.all? { |entries| entries[url] == row['identity'] }

          row.reject { |key, _value| key == 'reason' }.merge(result)
        end
        reasons = references.filter_map { |row| row['reason'] }
        incomplete = references.any? { |row| !%w[published_checksum_matches published_artifact_bytes_match].include?(row['state']) }
        gaps = (phase.fetch('gaps') - phase.fetch('references').filter_map { |row| row['reason'] } - ['unverified_maven_reference_bytes']) | reasons
        gaps << 'unverified_maven_reference_bytes' if incomplete
        phase.merge('references' => references, 'gaps' => gaps.sort, 'paired_followup_requests' => verified.size,
          'paired_followup_matches' => verified.values.count { |row| row['state'] == 'published_artifact_bytes_match' })
      end
    end

    def complete_paired_archive_references(http, evidence, selections, failures: nil, archive_ranges: nil)
      return evidence unless evidence.keys.sort == %w[baseline candidate] && selections.keys.sort == evidence.keys.sort

      by_phase = selections.transform_values do |claims|
        claims.select { |claim| claim['build_selected'] == true }.group_by { |claim| archive_jar_url(claim.fetch('component')) }
      end
      paired = by_phase.fetch('baseline').filter_map do |url, first|
        other = by_phase.fetch('candidate').fetch(url, [])
        next unless first.one? && other.one? && first.first['identity'] == other.first['identity']

        identity = first.first.fetch('identity')
        AssessmentOwnership.identity!(identity)
        [url, first.first]
      end.to_h
      confirmed = evidence.values.flat_map { |phase| phase.fetch('references') }.filter_map do |row|
        url = archive_jar_url(row.fetch('component'))
        selected = paired[url]
        if selected && row['identity'] == selected['identity'] && row['reference_sha256'] == selected.dig('identity', 'sha256') &&
            %w[published_checksum_matches published_artifact_bytes_match].include?(row['state'])
          [url, row]
        end
      end.to_h
      absent = (failures || http.failures).filter_map do |failure|
        url = failure['url']
        if url.is_a?(String) && url.end_with?('.sha256') && failure.fetch('reason') == 'provider_http_404' &&
            failure.values_at('request_sha256', 'url_sha256') == [Maintenance.digest(nil), Digest::SHA256.hexdigest(url)]
          [url, failure]
        end
      end.to_h

      proposals = paired.reject { |url, _claim| confirmed.key?(url) }.take(ARCHIVE_REFERENCE_LIMIT)
      supplements = {}
      tried_ranges = false
      proposals.each do |url, claim|
        sidecar = url + '.sha256'
        size = claim.dig('identity', 'bytes')
        http.require_capacity!(requests: 1, bytes: AssessmentCompilerLibraries::MAX_CHECKSUM) unless absent.key?(sidecar)
        row = archive_checksum_reference(http, claim.merge('url' => sidecar), absent)
        supplements[url] = row
        next unless row.dig('provider_failure', 'reason') == 'provider_http_404'

        if size <= ARCHIVE_JAR_FALLBACK_BYTES
          http.require_capacity!(requests: 1, bytes: size)
          supplements[url] = row.reject { |key, _value| key == 'reason' }.merge(archive_jar_fallback(http, url, claim.fetch('identity')))
        elsif archive_ranges && !tried_ranges
          tried_ranges = true
          proof = archive_ranges.acquire(http, selections, row)
          supplements[url] = row.reject { |key, _value| key == 'reason' }.merge(proof) if proof
        end
      rescue Failure
        break
      end
      confirmed.merge!(supplements)
      evidence.to_h do |name, phase|
        original = phase.fetch('references')
        references = original.reject do |row|
          proven = confirmed[archive_jar_url(row.fetch('component'))]
          row['build_selected'] == true && proven && proven['identity'] == row['identity']
        end
        references += confirmed.map do |url, row|
          scope = by_phase.fetch(name).fetch(url).first.slice('selection_scope')
          row.reject { |key, _value| key == 'selection_scope' }.merge(scope)
        end
        unresolved = paired.count do |url, _claim|
          !%w[published_checksum_matches published_artifact_bytes_match].include?(confirmed.dig(url, 'state'))
        end
        gaps = (phase.fetch('gaps') - original.filter_map { |row| row['reason'] } - ['unverified_maven_reference_bytes']) |
          references.filter_map { |row| row['reason'] }
        gaps << 'unverified_maven_reference_bytes' if unresolved.positive? ||
          references.any? { |row| !%w[published_checksum_matches published_artifact_bytes_match].include?(row['state']) }
        [name, phase.merge('references' => references, 'gaps' => gaps.uniq.sort, 'paired_selected_archive_count' => paired.size,
          'verified_paired_selected_archives' => paired.size - unresolved, 'paired_archive_supplement_count' => supplements.size)]
      end
    end

    def archive_jar_fallback(http, url, identity)
      body = http.get(url, json: false, max_bytes: identity.fetch('bytes'))
      sha = Digest::SHA256.hexdigest(body)
      receipt = http.receipts.reverse.find do |entry|
        entry.values_at('url', 'sha256', 'bytes', 'request_sha256', 'transport') ==
          [url, sha, body.bytesize, Maintenance.digest(nil), 'https'] && !entry['redirect']
      end
      raise Failure, 'archive_jar_fallback_receipt_missing' unless receipt

      matches = [sha, body.bytesize] == identity.values_at('sha256', 'bytes')
      { 'url' => url, 'state' => matches ? 'published_artifact_bytes_match' : 'published_bytes_differ',
        'reference_sha256' => sha, 'receipt_sha256' => Maintenance.digest(receipt), 'source' => 'archive_jar_fallback' }
    rescue Failure => error
      { 'url' => url, 'state' => 'incomplete', 'reason' => error.message, 'source' => 'archive_jar_fallback' }
    end

    def byte_references(http, claims, missing_checksums: {}, compiler_references: [], acquire: true, fallback_batch: nil, bootstrap: [])
      reuse = compiler_references.empty? ? {} : compiler_jar_evidence(compiler_references, receipts: http.receipts, output: http.output)
      unresolved = 0
      additional = 0
      reused = 0
      retained = 0
      reviewed = bootstrap.to_h { |row| [row.values_at('component', 'identity'), true] }
      # Preserve capture order within each tier. Compiler and Maven resolver
      # evidence goes first, followed by exact opaque settings selections.
      ordered = claims.uniq.sort_by.with_index { |claim, index| [archive_claim_priority(claim), index] }
      rows = ordered.filter_map do |claim|
        component = claim.fetch('component')
        url = archive_jar_url(component)
        row = claim.slice('component', 'identity', 'build_selected', 'selection_scope').merge('url' => url + '.sha256')
        if reviewed.key?(row.values_at('component', 'identity'))
          next row.merge('url' => url, 'state' => 'published_artifact_bytes_match', 'source' => 'reviewed_published_bootstrap_member',
            'reference_sha256' => row.dig('identity', 'sha256'))
        end
        publication = reuse[url]
        if publication && publication['component'] == component
          reused += 1
          identity = publication.fetch('identity')
          matches = identity.all? { |key, value| value == claim.fetch('identity')[key] }
          match_state = identity.key?('bytes') ? 'published_artifact_bytes_match' : 'published_checksum_matches'
          next row.merge('url' => publication['request_url'], 'state' => matches ? match_state : 'published_bytes_differ',
            'reference_sha256' => identity.fetch('sha256'), 'receipt_sha256' => publication['receipt_sha256'], 'source' => 'compiler_library_publication')
        end
        identity = fallback_batch&.dig('eligible', url)
        paired = identity && row['identity'] == identity
        priority = fallback_batch&.fetch('priority', nil)
        if paired && priority && priority['component'] == component && priority['identity'] == identity
          next row.merge(priority)
        end
        cached = fallback_batch&.dig('retained', url)
        if paired && cached && cached.fetch('identity') == identity.slice('sha256', 'bytes')
          retained += 1
          next row.merge(cached)
        end
        results = fallback_batch&.fetch('results')
        if paired && results.key?(url)
          next row.merge('provider_failure' => missing_checksums.fetch(row['url'])).merge(results.fetch(url))
        end

        unresolved += 1
        next unless acquire && unresolved + additional <= ARCHIVE_REFERENCE_LIMIT

        checksum = archive_checksum_reference(http, row, missing_checksums)
        next checksum unless paired && checksum.dig('provider_failure', 'reason') == 'provider_http_404'

        size = identity.fetch('bytes')
        next checksum if unresolved + additional >= ARCHIVE_REFERENCE_LIMIT || results.size >= ARCHIVE_JAR_FALLBACK_LIMIT ||
          fallback_batch.fetch('reserved_bytes') + size > ARCHIVE_JAR_FALLBACK_BYTES

        additional += 1
        fallback_batch['reserved_bytes'] += size
        result = results[url] = archive_jar_fallback(http, url, identity)
        row.merge('provider_failure' => checksum.fetch('provider_failure')).merge(result)
      end
      gaps = []
      gaps << 'archive_references_deferred_for_publications' if !acquire && unresolved.positive?
      gaps << 'maven_reference_budget' if acquire && unresolved + additional > ARCHIVE_REFERENCE_LIMIT
      gaps << 'unverified_maven_reference_bytes' if rows.any? { |row| !%w[published_checksum_matches published_artifact_bytes_match].include?(row['state']) }
      { 'scope' => 'primary_published_maven_references_for_unambiguous_embedded_claims', 'references' => rows,
        'reused_compiler_publications' => reused, 'retained_archive_publications' => retained, 'gaps' => (gaps + rows.filter_map { |row| row['reason'] }).uniq,
        'selected_classpath_proven' => false }
    end

    def finding_delta(summaries)
      before = summaries.fetch('baseline').fetch('findings').map { |finding| finding.fetch('id') }.uniq.sort
      after = summaries.fetch('candidate').fetch('findings').map { |finding| finding.fetch('id') }.uniq.sort
      complete = %w[baseline candidate].all? { |phase| summaries.fetch(phase)['state'] == 'provider_complete' }
      # A budget/provider gap can hide a record on either side. Absence from a
      # partial result cannot establish a resolution or a newly introduced ID.
      { 'state' => complete ? 'complete' : 'incomplete',
        'introduced_ids' => complete ? after - before : [], 'resolved_ids' => complete ? before - after : [],
        'retained_ids' => before & after,
        'observed_baseline_only_ids' => before - after, 'observed_candidate_only_ids' => after - before }
    end

    def advisory_query_scope(receipt)
      queries = receipt.fetch('queries')
      findings = receipt.fetch('findings')
      unless queries.is_a?(Array) && findings.is_a?(Array)
        raise Failure, 'malformed_advisory_query_receipt'
      end
      if queries.size > ADVISORY_QUERY_LIMIT || findings.size > ADVISORY_FINDING_LIMIT
        raise Failure, 'advisory_query_comparison_limit'
      end
      unless !queries.empty? && queries.all? { |query| query.is_a?(Hash) && !query.empty? } &&
        queries.uniq == queries && receipt['queries_sha256'] == Maintenance.digest(queries)
        raise Failure, 'advisory_query_digest_mismatch'
      end

      targets = queries.to_h { |query| [query, true] }
      total_bindings = 0
      by_id = {}
      findings.each do |finding|
        id = finding.fetch('id')
        matches = finding.fetch('queries')
        unless id.is_a?(String) && id.match?(AdvisoryReview::ID) && !by_id.key?(id) && matches.is_a?(Array) && !matches.empty?
          raise Failure, 'malformed_advisory_query_binding'
        end
        total_bindings += matches.size
        raise Failure, 'advisory_query_comparison_limit' if total_bindings > ADVISORY_BINDING_LIMIT
        unless matches.uniq == matches && matches.all? { |query| targets.key?(query) }
          raise Failure, 'advisory_query_binding_outside_phase'
        end

        by_id[id] = matches
      end
      { 'queries' => queries, 'findings' => by_id }
    end

    def advisory_query_comparison(receipts)
      result = { 'scope' => 'recorded_baseline_and_candidate_osv_queries', 'state' => 'incomplete' }
      phases = %w[baseline candidate]
      incomplete_phases = phases.reject do |phase|
        receipt = receipts[phase] if receipts.is_a?(Hash)
        receipt.is_a?(Hash) && receipt['advisory_state'] == 'complete'
      end
      unless incomplete_phases.empty?
        return result.merge('gaps' => ['advisory_phase_incomplete'], 'incomplete_phases' => incomplete_phases)
      end

      scopes = phases.to_h do |phase|
        [phase, advisory_query_scope(receipts.fetch(phase))]
      rescue Failure, KeyError, TypeError, NoMethodError => error
        gap = error.is_a?(Failure) ? error.message : 'malformed_advisory_query_receipt'
        return result.merge('gaps' => [gap], 'incomplete_phases' => [phase])
      end
      baseline, candidate = scopes.values_at(*phases)
      baseline_queries = baseline.fetch('queries')
      candidate_queries = candidate.fetch('queries')
      shared = baseline_queries & candidate_queries
      before = baseline.fetch('findings')
      after = candidate.fetch('findings')
      differences = (before.keys | after.keys).sort.filter_map do |id|
        old_matches = before.fetch(id, [])
        new_matches = after.fetch(id, [])
        baseline_only = old_matches - new_matches
        candidate_only = new_matches - old_matches
        next if baseline_only.empty? && candidate_only.empty?

        { 'id' => id, 'baseline_only_matches' => baseline_only.size, 'candidate_only_matches' => candidate_only.size,
          'shared_queries_with_different_results' => ((baseline_only | candidate_only) & shared).size }
      end
      result.merge('state' => 'complete', 'gaps' => [],
        'phase_query_sha256' => phases.to_h { |phase| [phase, receipts.fetch(phase).fetch('queries_sha256')] },
        'query_counts' => { 'shared' => shared.size, 'baseline_only' => baseline_queries.size - shared.size,
          'candidate_only' => candidate_queries.size - shared.size },
        'advisory_counts' => { 'shared' => (before.keys & after.keys).size, 'baseline_only' => (before.keys - after.keys).size,
          'candidate_only' => (after.keys - before.keys).size },
        'differences' => differences)
    end

    def collect(http, inputs, now: nil)
      collect_phases(http, { 'single' => inputs }, now: now).fetch('single')
    end

    def collect_pair(http, inputs, now: nil, publication_queue: nil, archive_cache: nil, publication_max_age_seconds: nil,
      embedded_antlr: {}, embedded_captures: {}, relocation_context: {}, embedded_publications: [], archive_ranges: nil, prioritize_selected: false,
      prioritize_shared_publishers: false, &after_advisories)
      raise Failure, 'Expected baseline and candidate security phases' unless
        inputs.is_a?(Hash) && inputs.size == 2 && %w[baseline candidate].all? { |phase| inputs.key?(phase) }
      collect_phases(http, %w[baseline candidate].to_h { |phase| [phase, inputs.fetch(phase)] }, now: now, publication_queue: publication_queue,
        archive_cache: archive_cache, publication_max_age_seconds: publication_max_age_seconds, embedded_antlr: embedded_antlr,
        embedded_captures: embedded_captures, relocation_context: relocation_context, embedded_publications: embedded_publications,
        archive_ranges: archive_ranges, prioritize_selected: prioritize_selected, prioritize_shared_publishers: prioritize_shared_publishers, &after_advisories)
    end

    def collect_advisories(http, inputs, now:)
      # Complete both query sets before optional byte-reference requests can
      # consume the shared budget. Keep the original per-phase batch packets.
      pending = inputs.transform_values { |input| query_receipt(http, input, now: now) }
      records = pending.values.flat_map { |_receipt, ids| ids.keys }.uniq.sort.to_h do |id|
        [id, finding_record(http, id, now: now)]
      end
      pending.each do |_phase, (receipt, ids)|
        ids.sort.each do |id, matched|
          record = records.fetch(id)
          receipt['records'] << record['packet'] if record['packet']
          receipt['reasons'].concat(record.fetch('errors'))
          receipt['findings'] << record.fetch('finding').merge('queries' => matched.uniq) if record['errors'].empty?
        end
        receipt['reasons'] << 'finding_record_coverage_incomplete' unless receipt['findings'].map { |row| row['id'] }.sort == ids.keys.sort
        receipt['advisory_state'] = receipt['reasons'].empty? ? 'complete' : 'incomplete'
      end
      pending.transform_values(&:first)
    end

    def collect_phases(http, inputs, now:, publication_queue: nil, archive_cache: nil, publication_max_age_seconds: nil, embedded_antlr: {}, embedded_captures: {}, relocation_context: {}, embedded_publications: [], archive_ranges: nil, prioritize_selected: false, prioritize_shared_publishers: false)
      paired_publisher = if prioritize_shared_publishers
                           require_relative 'assessment_paired_publishers'
                           registry = ENV.fetch('KOTLIN_DEFAULT_MAVEN_CENTRAL_URL', 'https://repo.maven.apache.org/maven2')
                           AssessmentPairedPublishers.collect(http, inputs, now: now || Time.now.utc, max_age: publication_max_age_seconds, registry: registry)
                         else
                           {}
                         end
      if prioritize_shared_publishers
        retryable = paired_publisher.fetch('gaps', []).map { |reason| reason.sub(/\Acompiler_jar_range_http_/, 'provider_http_') }
          .find { |reason| reason.match?(AssessmentSwiftProvider::RETRYABLE) }
        AssessmentSwiftProvider.pause_if_retryable!(http, inputs.keys.to_h { |phase| [phase, retryable] }) if retryable
      end
      pending = collect_advisories(http, inputs, now: now)
      if prioritize_selected && archive_ranges
        claims = inputs.transform_values { |input| input.fetch('archive_claims', []) }
        priority = archive_ranges.prioritize_gradle_compiler(http, claims)
      end
      plugin_owners = AssessmentCompilerPlugins.collect_pair(http, inputs.transform_values { |input| input['plugin_requirements'] })
      # Shared single-publication evidence can use the remaining budget before
      # the routine library queue consumes it. Advisory receipts are already fixed.
      sdk_proof = yield(pending) if block_given?
      needs_runtime_publishers = inputs.values.any? { |input| input['swift_exporter_runtime_selection'] }
      runtime_publishers = AssessmentSwiftExporterRuntime.collect_publishers(http, inputs) if prioritize_selected && needs_runtime_publishers
      specifications = inputs.transform_values { |input| input['library_requirements'] }
      priority_refs = paired_publisher.fetch('references', [])
      targets = paired_publisher.fetch('targets', [])
      priority_urls = targets.map { |target| target.fetch('url') }
      pending_priority = targets.reject { |target| priority_refs.any? { |entry| entry.fetch('url') == target.fetch('url') } }
      pending_priority.each do |target|
        priority_refs << target.slice('url', 'component').merge('extension' => 'jar', 'state' => 'incomplete',
          'reason' => paired_publisher.fetch('gaps').first)
      end
      queued = specifications.transform_values do |spec|
        spec && spec.merge('inputs' => spec.fetch('inputs').reject { |entry| priority_urls.include?(entry.dig('lead', 'url')) })
      end
      library_owners = AssessmentCompilerLibraries.collect_pair(http, queued, queue: publication_queue)
      if priority_refs.any?
        library_owners = specifications.to_h do |phase, spec|
          result = library_owners.fetch(phase)
          references = priority_refs + result.fetch('references', [])
          rebound = AssessmentCompilerLibraries.bind(spec, references)
          [phase, result.merge(rebound)]
        end
      end
      guava_metadata = AssessmentAndroidGuava.collect_pair(http, inputs, library_owners, max_age_seconds: publication_max_age_seconds)
      # Use the same capped client after advisories and the compiler queue.
      runtime_publishers = AssessmentSwiftExporterRuntime.collect_publishers(http, inputs) if !prioritize_selected && needs_runtime_publishers
      # Every phase now has an advisory result, even if a checksum budget or
      # provider failure leaves the broader provenance assessment incomplete.
      archive_claims = inputs.to_h do |phase, input|
        proof = embedded_antlr[phase]
        claims = input.fetch('archive_claims', [])
        if proof && proof['state'] == AssessmentEmbeddedAntlr::MATCH
          # A standalone checksum cannot attest to the contents of a shaded JAR.
          # Remove only the obsolete comparison for the exact proven container.
          claims = claims.reject do |claim|
            !claim['build_selected'] && claim.values_at('component', 'identity') == proof.values_at('component', 'container_identity')
          end
        end
        [phase, claims]
      end
      archives_ready = publication_queue.nil? || publication_queue.pending_count == 0
      if prioritize_selected
        archive_claims = archive_claims.transform_values { |claims| claims.select { |claim| claim['build_selected'] == true } }
      end
      acquire_archives = archives_ready || prioritize_selected
      archive_evidence = paired_archive_references(http, archive_claims,
        compiler_references: library_owners.transform_values { |libraries| libraries.fetch('references', []) },
        acquire: acquire_archives, archive_cache: archive_cache, archive_ranges: archive_ranges,
        bootstrap: inputs.transform_values { |input| input.fetch('bootstrap_archive_references', []) }, priority: priority)
      if acquire_archives
        archive_evidence = recover_paired_archive_fallbacks(http, archive_evidence)
        repeat = archive_evidence.values.any? do |phase|
          phase.fetch('gaps').include?('maven_reference_budget') || (archive_ranges && phase.fetch('references').any? do |row|
            row.values_at('build_selected', 'reason') == [true, 'provider_http_404'] && row.dig('identity', 'bytes').to_i > ARCHIVE_JAR_FALLBACK_BYTES
          end)
        end
        if repeat
          archive_evidence = complete_paired_archive_references(http, archive_evidence, archive_claims, archive_ranges: archive_ranges)
        end
      end
      embedded_classes = if acquire_archives && embedded_captures.any?
                           selected = inputs.transform_values { |input| input.fetch('embedded_class_selection', []) }
                           AssessmentEmbeddedClasses.compare(http, embedded_captures, selected, embedded_antlr, relocation_context: relocation_context,
                             retained_sources: embedded_publications, max_age: publication_max_age_seconds)
                         else
                           {}
                         end
      pending.to_h do |phase, receipt|
        receipt['prioritized_gradle_compiler'] = priority if priority
        receipt['compiler_plugin_ownership'] = plugin_owners.fetch(phase)
        receipt['reasons'].concat(receipt['compiler_plugin_ownership'].fetch('gaps'))
        libraries = AssessmentCompilerLibraries.with_android_sdk_proof(library_owners.fetch(phase), sdk_proof, phase: phase)
        shared_range = priority_refs.find { |entry| entry['authority'] == 'published_artifact_range_replay' }
        if shared_range
          libraries['paired_publisher_range_sha256'] = shared_range.fetch('range_proof_sha256')
        end
        publisher_phase = shared_range ? 'candidate' : phase
        unless paired_publisher.empty?
          receipt['paired_publisher_followup'] = paired_publisher.except('references')
          receipt['reasons'].concat(paired_publisher.fetch('gaps'))
        end
        selections = inputs.fetch(phase).fetch('android_app_library_selections', {})
        selections.each do |key, selection|
          checksums = if AssessmentAndroidAppOwnership::CHECKSUM_PROOFS.include?(key)
                        app_jar_checksums(selection, libraries, receipts: http.receipts, output: http.output,
                          now: now || Time.now.utc, max_age_seconds: publication_max_age_seconds)
                      else
                        {}
                      end
          proof = AssessmentAndroidAppOwnership.bind(selection, libraries, key, checksums: checksums, guava_metadata: guava_metadata)
          libraries[key] = proof
          libraries['gaps'] = (libraries.fetch('gaps') | proof.fetch('gaps')).sort
        end
        if (selection = inputs.fetch(phase)[AssessmentAndroidAppOwnership::MAPLIBRE_COMPILER_PROOF])
          libraries[AssessmentAndroidAppOwnership::MAPLIBRE_COMPILER_PROOF] = AssessmentAndroidAppOwnership.bind_maplibre_compiler(
            selection.fetch('reads'), libraries[AssessmentAndroidAppOwnership::AAR_CLASSPATH_PROOF])
          libraries['gaps'] |= libraries.fetch(AssessmentAndroidAppOwnership::MAPLIBRE_COMPILER_PROOF).fetch('gaps')
        end
        if (selection = inputs.fetch(phase)[AssessmentAndroidAppOwnership::AAR_COMPILER_PROOF])
          proof = AssessmentAndroidAppOwnership.bind_aar_compiler_members(selection,
            libraries.values_at(AssessmentAndroidAppOwnership::AAR_PROOF, AssessmentAndroidAppOwnership::AAR_CLASSPATH_PROOF))
          libraries[AssessmentAndroidAppOwnership::AAR_COMPILER_PROOF] = proof
          libraries['gaps'] |= proof.fetch('gaps')
        end
        app = AssessmentAndroidAppOwnership
        if (geojson_selection = inputs.fetch(phase)[app::GEOJSON_COMPILER_PROOF])
          checksums = app_jar_checksums(geojson_selection.fetch('selection'), libraries, receipts: http.receipts,
            output: http.output, now: now || Time.now.utc, max_age_seconds: publication_max_age_seconds)
          geojson = app.bind_geojson_compiler(geojson_selection, libraries, checksums: checksums)
          libraries[app::GEOJSON_COMPILER_PROOF] = geojson
          libraries['gaps'] |= geojson.fetch('gaps')
        end
        if (selection = inputs.fetch(phase)['swift_exporter_classpath_selection'])
          urls = selection.fetch('bindings', []).filter_map { |row| row.dig('lead', 'url') }
          whole = libraries.fetch('references', []).select { |row| row['authority'] == 'published_artifact_bytes' && urls.include?(row['url']) }
          publisher_jars = compiler_jar_evidence(whole, receipts: http.receipts, output: http.output)
          proof = AssessmentSwiftExporterClasspath.bind(selection, libraries, phase: publisher_phase, publisher_jars: publisher_jars)
          libraries[AssessmentSwiftExporterClasspath::PROOF] = proof
          libraries['gaps'] = (libraries.fetch('gaps') | proof.fetch('gaps')).sort
        end
        if (selection = inputs.fetch(phase)['swift_exporter_runtime_selection'])
          proof = AssessmentSwiftExporterRuntime.bind(selection, libraries[AssessmentSwiftExporterClasspath::PROOF], publishers: runtime_publishers)
          libraries[AssessmentSwiftExporterRuntime::PROOF] = proof
          libraries['gaps'] = (libraries.fetch('gaps') | proof.fetch('gaps')).sort
        end
        if (selection = inputs.fetch(phase)['jvm_compiler_jar_selection'])
          proof = AssessmentJvmCompilerJar.bind(selection, libraries.fetch('references', []), phase: publisher_phase,
            now: now || Time.now.utc, max_age_seconds: publication_max_age_seconds)
          libraries[AssessmentJvmCompilerJar::PROOF] = proof
          libraries['gaps'] = (libraries.fetch('gaps') | proof.fetch('gaps')).sort
        end
        input = inputs.fetch(phase)
        if input['library_requirements'] && input['observed_owner_inputs']
          closure = AssessmentClasspaths.published_closure(input['library_requirements'], libraries, plugin_owners.fetch(phase),
            input['observed_owner_inputs'], input.fetch('jvm_disabled_default_library_spans', []))
          receipt['compiler_classpath_closure'] = closure
          if closure['state'] == 'complete'
            libraries['gaps'] -= %w[implicit_compiler_inputs_not_enumerated selected_maven_owner_unassigned]
            libraries['selected_classpath_proven'] = libraries['gaps'].empty?
          end
        end
        receipt['compiler_library_ownership'] = libraries
        if (selection = inputs.fetch(phase)['non_jar_selection'])
          receipt['non_jar_ownership'] = AssessmentNonJarOwnership.bind(selection, libraries)
          receipt['reasons'].concat(receipt['non_jar_ownership'].fetch('gaps'))
        end
        receipt['reasons'].concat(libraries.fetch('gaps'))
        aar = libraries[AssessmentAndroidAppOwnership::AAR_COMPILER_PROOF]
        verified_aar_members = Array(aar && aar['members']).select do |row|
          row['state'] == 'matched' && aar.fetch('verified_components').include?(row['component'])
        end.to_h { |row| [row.fetch('path'), row] }
        receipt['verified_compiler_library_queries'] = Array(libraries['bindings']).filter_map do |binding|
          next unless binding['verified']
          query = AssessmentCompilerLibraries.query(binding.fetch('lead').fetch('component'))
          unless receipt['queries'].include?(query)
            receipt['reasons'] << 'verified_compiler_library_query_missing'; next
          end
          digest = Maintenance.digest(query)
          receipt['origins'][digest] = (Array(receipt['origins'][digest]) + ['published_compiler_library_binding']).uniq.sort
          verified = { 'path' => binding['path'], 'identity' => binding['identity'], 'query_sha256' => digest,
            'advisory_state' => receipt['advisory_state'], 'reference_sha256' => binding['reference_sha256'] }
          maplibre = libraries[AssessmentAndroidAppOwnership::MAPLIBRE_COMPILER_PROOF]
          if maplibre && maplibre.values_at('state', 'path', 'reference_sha256') ==
             ['matched', binding['path'], binding['reference_sha256']]
            receipt['origins'][digest] |= ['verified_maplibre_compiler_member']
            receipt['origins'][digest].sort!
            verified['compiler_reads_sha256'] = maplibre.dig('compiler_reads', 'evidence_sha256')
          end
          geojson = libraries[app::GEOJSON_COMPILER_PROOF]
          if geojson && geojson.values_at('state', 'path', 'reference_sha256') == ['matched', binding['path'], binding['reference_sha256']]
            receipt['origins'][digest] |= ['verified_geojson_compiler_jar']
            receipt['origins'][digest].sort!
            verified['compiler_reads_sha256'] = geojson.dig('compiler_reads', 'evidence_sha256')
          end
          member = verified_aar_members[binding['path']]
          if member && member['reference_sha256'] == binding['reference_sha256']
            receipt['origins'][digest] |= ['verified_aar_compiler_member']
            receipt['origins'][digest].sort!
            verified['compiler_reads_sha256'] = member.dig('compiler_reads', 'evidence_sha256')
          end
          verified
        end
        receipt['byte_references'] = archive_evidence.fetch(phase)
        receipt['selected_archive_ownership'] = selected_archive_ownership(input, libraries, receipt['byte_references']) if input.key?('selected_archive_inventory')
        if (attribution = embedded_classes[phase])
          receipt['embedded_class_attribution'] = attribution
          attribution.fetch('archives').each do |archive|
            archive.fetch('claims').each do |claim|
              alternate = claim.dig('relocation', 'alternate_component')
              next unless alternate

              query = AssessmentCompilerLibraries.query(alternate)
              digest = Maintenance.digest(query)
              if receipt['queries'].include?(query)
                receipt['origins'][digest] = (Array(receipt['origins'][digest]) + ['verified_embedded_publisher_overlay']).uniq.sort
              else
                receipt['reasons'] << 'verified_embedded_alternate_query_missing'
              end
            end
          end
        end
        archive_gaps = receipt['byte_references'].fetch('gaps')
        if complete_selected_scope?(receipt, input.fetch('observed_owner_inputs', {}))
          # Once the executed graphs and compiler inputs are covered, cache
          # files outside those selections remain diagnostic archive leads.
          archive_gaps = []
        end
        receipt['reasons'].concat(archive_gaps)
        if (proof = embedded_antlr[phase])
          receipt['embedded_antlr_provenance'] = proof
          receipt['reasons'] << AssessmentEmbeddedAntlr::GAP unless proof['state'] == AssessmentEmbeddedAntlr::MATCH
        end
        receipt['reasons'] = receipt['reasons'].uniq.sort
        receipt['state'] = receipt['reasons'].empty? ? 'provider_complete' : 'incomplete'
        [phase, receipt]
      end
    end

    def complete_selected_scope?(receipt, owner_inputs)
      receipt.dig('selected_archive_ownership', 'state') == 'complete' &&
        receipt.dig('compiler_classpath_closure', 'state') == 'complete' &&
        receipt.dig('embedded_class_attribution', 'state') == 'complete' &&
        owner_inputs['complete_target_graph'] == true
    end

    def selected_archive_ownership(input, libraries, references)
      exact = input.fetch('bootstrap_archives').dup
      exact.concat(libraries.fetch('bindings', []).filter_map do |row|
        row.fetch('identity').slice('sha256', 'bytes') if row['verified']
      end)
      exact.concat(references.fetch('references').filter_map do |row|
        row.fetch('identity') if row['build_selected'] == true &&
          %w[published_checksum_matches published_artifact_bytes_match].include?(row['state']) &&
          row['reference_sha256'] == row.dig('identity', 'sha256')
      end)
      verified = exact.to_h { |identity| [identity, true] }
      required = input.fetch('selected_archive_inventory').group_by { |archive| archive.fetch('identity') }
      pending = required.reject do |identity, _rows|
        verified.key?(identity)
      end
      state = required.any? && pending.empty? ? 'complete' : 'incomplete'
      { 'state' => state, 'selected' => required.size, 'verified' => required.size - pending.size,
        'unverified_paths' => pending.values.map { |rows| rows.map { |row| row.fetch('path') }.min }.sort }
    end

    def query_receipt(http, inputs, now:)
      queries = inputs.fetch('queries')
      raise Failure, 'Empty assessment security query set' if queries.empty?
      receipt = { 'schema' => 1, 'created_at' => (now || Time.now.utc).iso8601, 'queries' => queries, 'queries_sha256' => Maintenance.digest(queries),
        'origins' => inputs.fetch('origins').transform_values(&:dup), 'batches' => [], 'records' => [], 'findings' => [], 'reasons' => [], 'adoption_authorized' => false }
      ids = {}
      queries.each_slice(100) do |batch|
        begin
          packet = http.packet(AdvisoryReview::API + 'querybatch', { 'queries' => batch })
          receipt['batches'] << packet
          data, errors = AdvisoryReview.packet(packet, AdvisoryReview::API + 'querybatch', { 'queries' => batch }, now || Time.now.utc)
          receipt['reasons'].concat(errors)
          next unless errors.empty?
          rows = data.fetch('results')
          unless rows.is_a?(Array) && rows.size == batch.size
            receipt['reasons'] << 'response_cardinality_mismatch'; next
          end
          rows.each_with_index do |row, index|
            unless row.is_a?(Hash) && (!row.key?('vulns') || row['vulns'].is_a?(Array))
              receipt['reasons'] << 'malformed_query_result'; next
            end
            receipt['reasons'] << 'pagination_incomplete' if row['next_page_token'] && row['next_page_token'] != ''
            row.fetch('vulns', []).each do |vulnerability|
              id = vulnerability['id']
              unless id.is_a?(String) && id.match?(AdvisoryReview::ID)
                receipt['reasons'] << 'malformed_finding'; next
              end
              (ids[id] ||= []) << batch[index]
            end
          end
        rescue Failure, KeyError, TypeError => error
          receipt['reasons'] << (error.is_a?(Failure) ? error.message : 'malformed_provider_response')
        end
      end
      [receipt, ids]
    end

    def finding_record(http, id, now:)
      packet = http.packet(AdvisoryReview::API + 'vulns/' + id, nil)
      data, errors = AdvisoryReview.packet(packet, AdvisoryReview::API + 'vulns/' + id, nil, now || Time.now.utc)
      return { 'packet' => packet, 'errors' => errors } unless errors.empty?
      unless data['id'] == id && data['affected'].is_a?(Array) && !data['affected'].empty? && data['modified'].is_a?(String)
        return { 'packet' => packet, 'errors' => ['finding_record_mismatch'] }
      end
      severity = data.dig('database_specific', 'severity').to_s.downcase
      severity = 'unknown' unless %w[low moderate medium high critical].include?(severity)
      { 'packet' => packet, 'errors' => [], 'finding' => { 'id' => id, 'severity' => severity,
        'exploitation_or_runtime_reachability' => 'not_established' } }
    rescue Failure, KeyError, TypeError => error
      { 'packet' => packet, 'errors' => [error.is_a?(Failure) ? error.message : 'malformed_finding_record'] }
    end
  end
end
