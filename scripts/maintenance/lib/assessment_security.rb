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
require_relative 'assessment_swift_exporter_classpath'
require_relative 'assessment_swift_exporter_runtime_jdk'
require_relative 'assessment_android_app_ownership'
require_relative 'assessment_android_transform'
require_relative 'assessment_simulator_stdlib'
require_relative 'assessment_simulator_test_output'
require_relative 'assessment_ios_app_link_driver'
require_relative 'assessment_ios_app_linker'
require_relative 'assessment_ios_sdk_stub'
require_relative 'assessment_archive_jar_cache'
require_relative 'assessment_embedded_antlr'

module Maintenance
  module AssessmentSecurity
    ARCHIVE_REFERENCE_LIMIT = 32
    ARCHIVE_JAR_FALLBACK_LIMIT = 4
    ARCHIVE_JAR_FALLBACK_BYTES = AssessmentCompilerLibraries::MAX_BODY
    ADVISORY_QUERY_LIMIT = 4096
    ADVISORY_FINDING_LIMIT = 1024
    ADVISORY_BINDING_LIMIT = 8192
    module_function

    def queries(graphs, provenance, plugin_authority: nil, compiler_traces: nil, downloaded_artifacts: nil)
      queries = UpgradeGraph.toolchain_queries(graphs).fetch('queries')
      origins = queries.to_h { |query| [Maintenance.digest(query), ['module_resolution']] }
      gaps = provenance.fetch('gaps', []).dup
      # Re-derive from bound producers, never trust a stored coverage/true flag.
      ownership = AssessmentOwnership.derive(provenance)
      gaps.concat(ownership.fetch('gaps'))
      classpaths = AssessmentClasspaths.analyze(provenance.fetch('owner_inputs', {}), provenance.fetch('archives', []), traces: compiler_traces)
      gaps.concat(classpaths.fetch('gaps'))
      gaps << 'non_jar_downloaded_artifact_owner_provenance_unassigned' unless provenance.fetch('uninspected_downloaded_artifact_kinds', {}).empty?
      owners = provenance.fetch('owner_inputs', {})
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
      if capture.key?('swift_export_archive_links')
        gaps.concat(app_link_driver.fetch('gaps'), app_linker.fetch('gaps'))
        sdk_stubs.each_value { |proof| gaps.concat(proof.fetch('gaps')) }
      end
      plugin_requirements = AssessmentCompilerPlugins.requirements(owners, authority: plugin_authority)
      gaps.concat(plugin_requirements.fetch('gaps'))
      plugin_requirements.fetch('roots').each do |component|
        query = { 'package' => { 'ecosystem' => 'Maven', 'name' => component['group'] + ':' + component['name'] }, 'version' => component['version'] }
        queries << query
        (origins[Maintenance.digest(query)] ||= []) << 'configured_compiler_plugin_reference_lead'
      end
      library_requirements = AssessmentCompilerLibraries.requirements(provenance, classpaths: classpaths)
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
        delegated.each do |packet|
          BuildInputs.delegated!(packet.fetch('data')).each do |scope|
            gaps << 'delegated_uncollected_configurations' if scope['state'] == 'not_collected'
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
      { 'queries' => queries.uniq.sort_by { |query| JSON.generate(query) }, 'origins' => origins.transform_values { |value| value.uniq.sort },
        'gaps' => gaps.uniq.sort, 'archive_claims' => claims.uniq, 'downloaded_archive_count' => archives.size, 'swift_locked_package_count' => swift.size,
        'plugin_requirements' => plugin_requirements, 'library_requirements' => library_requirements,
        'jvm_compiler_jar_selection' => capture[AssessmentJvmCompilerJar::CAPTURE] && AssessmentJvmCompilerJar.selection(jvm_images, owners['compiler_version']),
        'embedded_antlr_selection' => AssessmentEmbeddedAntlr.selection(provenance, ownership),
        'android_app_library_selections' => AssessmentAndroidAppOwnership.selections(graphs, owners, compiler_traces),
        'swift_exporter_classpath_selection' => AssessmentSwiftExporterClasspath.selection(graphs, owners, compiler_traces),
        'swift_exporter_runtime_selection' => AssessmentSwiftExporterRuntime.selection(graphs, owners, compiler_traces, downloaded_artifacts),
        'observed_owner_inputs' => owners.slice('state', 'compiler_version', 'complete_target_graph').merge('selected_plugin_count' => owners.fetch('selected_plugin_artifacts', {}).size,
          'maplibre_native_transform' => transform,
          'simulator_test_stdlib' => stdlib,
          'simulator_test_platform_klibs' => simulator_platforms,
          'simulator_test_linker' => simulator_linker,
          'simulator_test_executable_output' => simulator_output,
          AssessmentIosAppLinkDriver::PROOF => app_link_driver,
          AssessmentIosAppLinker::PROOF => app_linker,
          'byte_bindings' => ownership.slice('state', 'authority', 'coverage', 'gaps').merge('sha256' => Maintenance.digest(ownership)),
          'compiler_classpaths' => classpaths.slice('state', 'coverage', 'gaps').merge('sha256' => Maintenance.digest(classpaths)))
          .merge(jvm_images, native_compiler, sdk_stubs) }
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
        next unless metadata.one? && archive.fetch('gaps').empty?

        component = metadata.first.fetch('component')
        key = archive.values_at('scope', 'path', 'identity')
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
          next unless receipt['url'] == url && reference['identity'] == receipt.slice('sha256', 'bytes')

          AssessmentOwnership.identity!(reference['identity'])
        when 'published_sha256_sidecar'
          next unless receipt['url'] == url + '.sha256'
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

    def paired_archive_references(http, phase_claims, compiler_references: {}, acquire: true, archive_cache: nil)
      eligible = {}
      if phase_claims.keys.sort == %w[baseline candidate]
        paired = phase_claims.values.map do |claims|
          claims.group_by { |claim| archive_jar_url(claim.fetch('component')) }
        end
        paired.first.each do |url, first|
          second = paired.last.fetch(url, [])
          next unless first.one? && second.one? && first.first == second.first && first.first['build_selected'] == true

          identity = first.first.fetch('identity')
          AssessmentOwnership.identity!(identity)
          eligible[url] = identity if identity.fetch('bytes') <= ARCHIVE_JAR_FALLBACK_BYTES
        end
      end
      retained = archive_cache && eligible.any? ? archive_cache.load : {}
      missing = {}
      batch = { 'eligible' => eligible, 'retained' => retained, 'results' => {}, 'reserved_bytes' => 0 }
      phase_claims.to_h do |phase, claims|
        [phase, byte_references(http, claims, missing_checksums: missing, compiler_references: compiler_references.fetch(phase, []),
          acquire: acquire, fallback_batch: batch)]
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

    def byte_references(http, claims, missing_checksums: {}, compiler_references: [], acquire: true, fallback_batch: nil)
      reuse = compiler_references.empty? ? {} : compiler_jar_evidence(compiler_references, receipts: http.receipts, output: http.output)
      unresolved = 0
      additional = 0
      reused = 0
      retained = 0
      # Preserve capture order within each tier. Compiler and Maven resolver
      # evidence goes first, followed by exact opaque settings selections.
      ordered = claims.uniq.sort_by.with_index { |claim, index| [archive_claim_priority(claim), index] }
      rows = ordered.filter_map do |claim|
        component = claim.fetch('component')
        url = archive_jar_url(component)
        row = claim.slice('component', 'identity', 'build_selected', 'selection_scope').merge('url' => url + '.sha256')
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
      embedded_antlr: {}, &after_advisories)
      raise Failure, 'Expected baseline and candidate security phases' unless
        inputs.is_a?(Hash) && inputs.size == 2 && %w[baseline candidate].all? { |phase| inputs.key?(phase) }
      collect_phases(http, %w[baseline candidate].to_h { |phase| [phase, inputs.fetch(phase)] }, now: now, publication_queue: publication_queue,
        archive_cache: archive_cache, publication_max_age_seconds: publication_max_age_seconds, embedded_antlr: embedded_antlr, &after_advisories)
    end

    def collect_phases(http, inputs, now:, publication_queue: nil, archive_cache: nil, publication_max_age_seconds: nil, embedded_antlr: {})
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
      plugin_owners = AssessmentCompilerPlugins.collect_pair(http, inputs.transform_values { |input| input['plugin_requirements'] })
      # Shared single-publication evidence can use the remaining budget before
      # the routine library queue consumes it. Advisory receipts are already fixed.
      sdk_proof = yield if block_given?
      library_owners = AssessmentCompilerLibraries.collect_pair(http, inputs.transform_values { |input| input['library_requirements'] }, queue: publication_queue)
      guava_metadata = AssessmentAndroidGuava.collect_pair(http, inputs, library_owners, max_age_seconds: publication_max_age_seconds)
      # Use the same capped client after advisories and the compiler queue.
      runtime_publishers = if inputs.values.any? { |input| input['swift_exporter_runtime_selection'] }
                             AssessmentSwiftExporterRuntime.collect_publishers(http, inputs)
                           end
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
      archive_evidence = paired_archive_references(http, archive_claims,
        compiler_references: library_owners.transform_values { |libraries| libraries.fetch('references', []) },
        acquire: publication_queue.nil? || publication_queue.pending_count == 0, archive_cache: archive_cache)
      pending.to_h do |phase, (receipt, _ids)|
        receipt['compiler_plugin_ownership'] = plugin_owners.fetch(phase)
        receipt['reasons'].concat(receipt['compiler_plugin_ownership'].fetch('gaps'))
        libraries = AssessmentCompilerLibraries.with_android_sdk_proof(library_owners.fetch(phase), sdk_proof, phase: phase)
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
        if (selection = inputs.fetch(phase)['swift_exporter_classpath_selection'])
          urls = selection.fetch('bindings', []).filter_map { |row| row.dig('lead', 'url') }
          whole = libraries.fetch('references', []).select { |row| row['authority'] == 'published_artifact_bytes' && urls.include?(row['url']) }
          publisher_jars = compiler_jar_evidence(whole, receipts: http.receipts, output: http.output)
          proof = AssessmentSwiftExporterClasspath.bind(selection, libraries, phase: phase, publisher_jars: publisher_jars)
          libraries[AssessmentSwiftExporterClasspath::PROOF] = proof
          libraries['gaps'] = (libraries.fetch('gaps') | proof.fetch('gaps')).sort
        end
        if (selection = inputs.fetch(phase)['swift_exporter_runtime_selection'])
          proof = AssessmentSwiftExporterRuntime.bind(selection, libraries[AssessmentSwiftExporterClasspath::PROOF], publishers: runtime_publishers)
          libraries[AssessmentSwiftExporterRuntime::PROOF] = proof
          libraries['gaps'] = (libraries.fetch('gaps') | proof.fetch('gaps')).sort
        end
        if (selection = inputs.fetch(phase)['jvm_compiler_jar_selection'])
          proof = AssessmentJvmCompilerJar.bind(selection, libraries.fetch('references', []), phase: phase,
            now: now || Time.now.utc, max_age_seconds: publication_max_age_seconds)
          libraries[AssessmentJvmCompilerJar::PROOF] = proof
          libraries['gaps'] = (libraries.fetch('gaps') | proof.fetch('gaps')).sort
        end
        receipt['compiler_library_ownership'] = libraries
        receipt['reasons'].concat(libraries.fetch('gaps'))
        receipt['verified_compiler_library_queries'] = Array(libraries['bindings']).filter_map do |binding|
          next unless binding['verified']
          query = AssessmentCompilerLibraries.query(binding.fetch('lead').fetch('component'))
          unless receipt['queries'].include?(query)
            receipt['reasons'] << 'verified_compiler_library_query_missing'; next
          end
          digest = Maintenance.digest(query)
          receipt['origins'][digest] = (Array(receipt['origins'][digest]) + ['published_compiler_library_binding']).uniq.sort
          { 'path' => binding['path'], 'identity' => binding['identity'], 'query_sha256' => digest,
            'advisory_state' => receipt['advisory_state'], 'reference_sha256' => binding['reference_sha256'] }
        end
        receipt['byte_references'] = archive_evidence.fetch(phase)
        receipt['reasons'].concat(receipt['byte_references']['gaps'])
        if (proof = embedded_antlr[phase])
          receipt['embedded_antlr_provenance'] = proof
          receipt['reasons'] << AssessmentEmbeddedAntlr::GAP unless proof['state'] == AssessmentEmbeddedAntlr::MATCH
        end
        receipt['reasons'] = receipt['reasons'].uniq.sort
        receipt['state'] = receipt['reasons'].empty? ? 'provider_complete' : 'incomplete'
        [phase, receipt]
      end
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
