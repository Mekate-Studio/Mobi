# frozen_string_literal: true

require_relative 'assessment_classpaths'
require_relative 'assessment_compiler_plugins'

module Maintenance
  module AssessmentCompilerLibraries
    MAX_PUBLICATIONS = 32
    MAX_BYTES = 32 * 1024 * 1024
    MAX_BODY = 8 * 1024 * 1024
    MAX_CHECKSUM = 4096
    MAPLIBRE_AAR_MAX = 18 * 1024 * 1024
    MAPLIBRE = { 'group' => 'org.maplibre.gl', 'name' => 'android-sdk', 'version' => '13.3.0' }.freeze
    ICU4J_JAR_MAX = 15_257_985
    ICU4J = { 'group' => 'com.ibm.icu', 'name' => 'icu4j', 'version' => '79.1' }.freeze
    SWIFT_EXPORTER_JARS = {
      'baseline' => { 'version' => '2.5.0-RC', 'max_bytes' => 11_527_103 }.freeze,
      'candidate' => { 'version' => '2.5.0', 'max_bytes' => 11_527_102 }.freeze
    }.freeze
    KOTLIN_COMPILER_JARS = {
      'baseline' => { 'version' => '2.5.0-RC', 'bytes' => 59_195_768 }.freeze,
      'candidate' => { 'version' => '2.5.0', 'bytes' => 59_197_151 }.freeze
    }.freeze
    CLASSIFIER = '[A-Za-z0-9_][A-Za-z0-9_.-]{0,79}'
    CACHE = '{home}/Library/Caches/JetBrains/Kotlin/.m2.cache/'
    MAPLIBRE_MEMBER_PATH = CACHE + "org/maplibre/gl/android-sdk/#{MAPLIBRE.fetch('version')}/android-sdk-#{MAPLIBRE.fetch('version')}/classes.jar"
    TOOLCHAIN_CACHE = '{cache}/toolchain/.m2.cache/'
    GRADLE_CACHE = '{cache}/gradle/caches/modules-2/files-2.1/'
    AAR_MEMBERS = %w[classes.jar libs/repackaged.jar].freeze
    module_function

    def lead(path, registry = nil)
      AssessmentClasspaths.token!(path)
      member = AAR_MEMBERS.find { |name| path.end_with?('/' + name) }
      case path
      when /\A(?:#{Regexp.escape(CACHE)}|#{Regexp.escape(TOOLCHAIN_CACHE)})/
        prefix = path.start_with?(CACHE) ? CACHE : TOOLCHAIN_CACHE
        relative = path.delete_prefix(prefix)
        relative = relative.delete_suffix('/' + member) if member
        parts = relative.split('/')
        filename = parts.pop; version = parts.pop; name = parts.pop
      when /\A#{Regexp.escape(GRADLE_CACHE)}/
        group, name, version, digest, filename, extra = path.delete_prefix(GRADLE_CACHE).split('/')
        # Gradle's content-addressed cache uses compact hex without padding.
        # The directory name locates a candidate only. Selection and publisher
        # verification still use the independently captured full SHA-256.
        raise Failure, 'unsupported_library_cache_layout' if extra || member || !digest.to_s.match?(/\A[0-9a-f]{1,64}\z/)

        parts = group.to_s.split('.')
      else
        raise Failure, 'unsupported_library_cache_layout'
      end
      raise Failure, 'unsupported_library_publication_layout' unless parts.any? && name && version && filename
      component = { 'group' => parts.join('.'), 'name' => name, 'version' => version }
      AssessmentCompilerPlugins.component!(component)
      raise Failure, 'unsupported_library_snapshot' if version.upcase.include?('SNAPSHOT')
      # An explicit classifier belongs to the exact publication address. Cache
      # filenames remain leads until independent published bytes match.
      stem = name + '-' + version
      classifier = nil
      if member
        raise Failure, 'unsupported_library_classifier_or_member' unless filename == stem
        extension = 'aar'
      else
        match = filename.match(/\A#{Regexp.escape(stem)}(?:-(#{CLASSIFIER}))?\.(jar|aar|klib)\z/)
        raise Failure, 'unsupported_library_classifier_or_member' unless match
        classifier, extension = match.captures
      end
      raise Failure, 'unsupported_library_classifier_or_member' unless parts.all? { |part| part.match?(/\A[A-Za-z0-9_+\-]+\z/) }
      jar_url = AssessmentCompilerPlugins.artifact_url(component, registry)
      lead = { 'component' => component, 'extension' => extension, 'member' => member,
        'url' => jar_url.delete_suffix('.jar') + (classifier ? '-' + classifier : '') + '.' + extension }
      lead['classifier'] = classifier if classifier
      lead
    rescue Failure => error
      raise Failure, error.message.sub('plugin_reference', 'library_reference')
    end

    def requirements(provenance, classpaths: nil, delegated_non_jars: nil, registry: nil)
      result = { 'state' => 'incomplete', 'inputs' => [], 'archives' => [], 'gaps' => [] }
      raise Failure, 'compiler_library_provenance_text_limit' if JSON.generate(provenance).bytesize > AssessmentClasspaths::MAX_TEXT
      raise Failure, 'compiler_library_archive_limit' if provenance.fetch('archives').size > AssessmentOwnership::MAX_ARCHIVES
      owners = provenance.fetch('owner_inputs')
      analysis = classpaths || AssessmentClasspaths.analyze(owners, provenance.fetch('archives'))
      capture = owners.fetch('compiler_classpaths')
      raise Failure, 'compiler_library_capture_binding_failed' unless analysis['capture_sha256'] == Maintenance.digest(capture) && analysis['coverage']
      observations = analysis.fetch('archive_observations')
      priority = observations.select { |row| row['observed_resolver_owner_state'] != 'selected_maven_owner_observed' }.flat_map { |row| row['compiler_input_paths'] }
      gaps = analysis.fetch('gaps').dup
      inputs = analysis.fetch('bindings').map do |binding|
        row = binding.slice('path', 'identity').merge('priority' => priority.include?(binding['path']) ? 0 : 1)
        if %w[selected_local_klib_producer_observed selected_android_resource_task_output_observed selected_android_output_directory_producer_observed].include?(binding['state'])
          next row.merge('state' => binding['state'], 'producer' => binding.fetch('producer'))
        end
        if binding['state'] == AssessmentAndroidSDKPlatform::SELECTED_INPUT
          next row.merge(binding.slice('compiler_reads')).merge('state' => binding['state'], 'reason' => AssessmentAndroidSDKPlatform::PUBLISHER_GAP)
        end
        begin
          raise Failure, 'compiler_library_input_fingerprint_unavailable' unless row.dig('identity', 'kind') == 'file' && row['identity']['bytes'].positive?
          row.merge('lead' => lead(row['path'], registry), 'state' => 'reference_lead')
        rescue Failure => error
          gaps << error.message; row.merge('state' => 'incomplete', 'reason' => error.message)
        end
      end
      extra = Array(delegated_non_jars).reject do |row|
        inputs.any? { |input| input['lead'] == row['lead'] && input['identity']&.slice('sha256', 'bytes') == row['identity'].slice('sha256', 'bytes') }
      end
      inputs.concat(extra)
      invocations = capture.fetch('invocations').map { |call| call.slice('module', 'platform', 'producer', 'version', 'span_id', 'arguments_sha256', 'library_inputs') }
      archives = observations.map do |row|
        original = provenance.fetch('archives').find { |archive| archive.values_at('scope', 'path') == row.values_at('scope', 'path') }
        row.merge('claims' => original.fetch('metadata').map { |metadata| metadata.fetch('component') })
      end
      result.merge('inputs' => inputs, 'archives' => archives, 'invocations' => invocations, 'gaps' => gaps.uniq.sort,
        'capture_sha256' => analysis['capture_sha256'], 'owner_inputs_sha256' => Maintenance.digest(owners))
    rescue Failure, KeyError, TypeError, NoMethodError, ArgumentError => error
      result.merge('gaps' => [error.is_a?(Failure) ? error.message : 'compiler_library_inputs_unavailable'])
    end

    def query(component)
      { 'package' => { 'ecosystem' => 'Maven', 'name' => component.fetch('group') + ':' + component.fetch('name') }, 'version' => component.fetch('version') }
    end

    def member(body, name = 'classes.jar', expected_archive_bytes: nil)
      raise Failure, 'unsupported_library_classifier_or_member' unless AAR_MEMBERS.include?(name)
      helper = File.expand_path('../assessment_library_member.py', __dir__)
      arguments = [name]
      arguments << expected_archive_bytes.to_s if expected_archive_bytes
      out, _err, status = Open3.capture3({ 'PYTHONDONTWRITEBYTECODE' => '1', 'PATH' => '/usr/bin:/bin' }, '/usr/bin/python3', helper, *arguments,
        stdin_data: body, binmode: true)
      raise Failure, 'library_aar_inspection_failed_or_timed_out' unless status.success? && out.bytesize <= 4096
      data = JSON.parse(out)
      raise Failure, data.fetch('reason') unless data['state'] == 'collected'
      AssessmentOwnership.identity!(data.fetch('identity')); data.fetch('identity')
    rescue JSON::ParserError, KeyError, SystemCallError
      raise Failure, 'library_aar_inspection_unavailable'
    end

    def publications(specifications)
      raise Failure, 'compiler_library_phase_limit' if specifications.size > 2
      raise Failure, 'compiler_library_text_limit' if JSON.generate(specifications).bytesize > AssessmentClasspaths::MAX_TEXT
      leads = specifications.compact.values.flat_map { |spec| spec.fetch('inputs').select { |input| input['state'] == 'reference_lead' } }
      leads.each do |input|
        raise Failure, 'compiler_library_reference_lead_changed' unless input.fetch('lead') == lead(input.fetch('path'))
        AssessmentOwnership.identity!(input.fetch('identity'))
      end
      leads.group_by { |input| input.fetch('lead').fetch('url') }.sort_by { |url, rows| [rows.map { |row| row.fetch('priority') }.min, url] }
    end

    def maplibre_archive_url
      AssessmentCompilerPlugins.artifact_url(MAPLIBRE).delete_suffix('.jar') + '.aar'
    end

    def icu4j_jar_url
      AssessmentCompilerPlugins.artifact_url(ICU4J)
    end

    def swift_exporter_jar_url(version)
      AssessmentCompilerPlugins.artifact_url('group' => 'org.jetbrains.kotlin', 'name' => 'swift-export-embeddable', 'version' => version)
    end

    def kotlin_compiler_jar_url(version, registry = nil)
      AssessmentCompilerPlugins.artifact_url({ 'group' => 'org.jetbrains.kotlin', 'name' => 'kotlin-compiler-embeddable', 'version' => version }, registry)
    end

    def compiler_jar_range_size(url)
      jar = KOTLIN_COMPILER_JARS.values.find { |entry| url == kotlin_compiler_jar_url(entry.fetch('version')) }
      jar&.fetch('bytes')
    end

    def scoped_jar_request_limit(url)
      return ICU4J_JAR_MAX if url == icu4j_jar_url

      exporter = SWIFT_EXPORTER_JARS.values.find { |jar| url == swift_exporter_jar_url(jar.fetch('version')) }
      exporter&.fetch('max_bytes')
    end

    def scoped_request_limit(uri)
      url = uri.to_s
      url == maplibre_archive_url ? MAPLIBRE_AAR_MAX : scoped_jar_request_limit(url)
    end

    def paired_maplibre_archive(specifications)
      url = maplibre_archive_url
      selected = %w[baseline candidate].map do |phase|
        inputs = Array(specifications.dig(phase, 'inputs')).select { |input| input['state'] == 'reference_lead' && input.dig('lead', 'url') == url }
        return unless inputs.size == 2

        by_member = inputs.to_h { |input| [input.dig('lead', 'member'), input.fetch('identity').slice('sha256', 'bytes')] }
        return unless by_member.key?(nil) && by_member.dig('classes.jar', 'bytes')&.between?(1, MAX_BODY)

        by_member
      end
      # Admitting the larger body requires the same whole archive and member
      # evidence to be present in both captured phases.
      return unless selected.uniq.one?

      archive = selected.first.fetch(nil)
      return unless archive.fetch('bytes').between?(MAX_BODY + 1, MAPLIBRE_AAR_MAX)

      { 'url' => url, 'identity' => archive }
    end

    def paired_icu4j_jar(specifications)
      url = icu4j_jar_url
      selected = %w[baseline candidate].map do |phase|
        inputs = Array(specifications.dig(phase, 'inputs')).select { |input| input['state'] == 'reference_lead' && input.dig('lead', 'url') == url }
        return unless inputs.one?

        inputs.first.fetch('identity').slice('sha256', 'bytes')
      end
      return unless selected.uniq.one? && selected.first.fetch('bytes').between?(MAX_BODY + 1, ICU4J_JAR_MAX)

      { 'url' => url, 'identity' => selected.first }
    end

    def swift_exporter_jar_fallbacks(specifications)
      urls = SWIFT_EXPORTER_JARS.transform_values { |jar| swift_exporter_jar_url(jar.fetch('version')) }
      # These captures select distinct publications. Admit each URL only
      # when the exact expected version appears once in its own phase.
      SWIFT_EXPORTER_JARS.map do |phase, jar|
        url = urls.fetch(phase)
        inputs = Array(specifications.dig(phase, 'inputs')).select do |input|
          input['state'] == 'reference_lead' && urls.value?(input.dig('lead', 'url'))
        end
        return {} unless inputs.one? && inputs.first.dig('lead', 'url') == url

        identity = inputs.first.fetch('identity').slice('sha256', 'bytes')
        return {} unless identity.fetch('bytes').between?(MAX_BODY + 1, jar.fetch('max_bytes'))

        [url, identity]
      end.to_h
    end

    def scoped_jar_fallbacks(specifications)
      fallbacks = swift_exporter_jar_fallbacks(specifications)
      icu4j = paired_icu4j_jar(specifications)
      fallbacks[icu4j.fetch('url')] = icu4j.fetch('identity') if icu4j
      fallbacks
    end

    def whole_file_limit(rows)
      largest = rows.map { |row| row.fetch('identity').fetch('bytes') }.max
      raise Failure, 'compiler_library_input_fingerprint_unavailable' unless largest&.positive?

      # A larger body cannot match any whole-file fingerprint in the group.
      [largest, MAX_BODY].min
    end

    def direct_fallback_limit(rows)
      sizes = rows.map { |row| row.fetch('identity').fetch('bytes') }
      sizes.select { |size| size.between?(1, MAX_BODY) }.max
    end

    def checksum(body, url)
      match = body.strip.match(/\A([0-9a-fA-F]{64})(?:[ \t]+(\*?[A-Za-z0-9_.+\-]+))?\z/)
      unless match && (!match[2] || match[2].delete_prefix('*') == url.split('/').last)
        raise Failure, 'compiler_library_sha256_unavailable'
      end

      match[1].downcase
    end

    def reference(http, url, rows, fetch:, artifact_fallback: false, maplibre_archive: nil, jar_fallback: nil, retained_body: false, receipt_source: nil)
      root = rows.first.fetch('lead').slice('component', 'extension', 'classifier', 'url')
      members = rows.filter_map { |row| row.dig('lead', 'member') }.uniq.sort
      needs_member = !members.empty?
      full_body = needs_member || retained_body
      request_url = full_body ? url : url + '.sha256'
      if maplibre_archive
        raise Failure, 'invalid_maplibre_archive_scope' unless url == maplibre_archive_url && members == ['classes.jar'] &&
          maplibre_archive.fetch('bytes').between?(MAX_BODY + 1, MAPLIBRE_AAR_MAX)
      end
      if jar_fallback
        max_bytes = scoped_jar_request_limit(url)
        raise Failure, 'invalid_scoped_jar_fallback' unless max_bytes && !needs_member &&
          jar_fallback.fetch('bytes').between?(MAX_BODY + 1, max_bytes)
      end
      scoped_identity = maplibre_archive || jar_fallback
      body_limit = scoped_identity ? scoped_identity.fetch('bytes') : MAX_BODY
      begin
        body = fetch.call(request_url, full_body ? body_limit : MAX_CHECKSUM)
        checksum = checksum(body, url) unless full_body
      rescue Failure => error
        # A missing checksum can be replaced by the artifact at this exact
        # registry. Throttling/deadline/budget failures never trigger a retry.
        alternatives = %w[provider_http_404 provider_http_410 provider_response_size compiler_library_sha256_unavailable]
        raise unless artifact_fallback && !full_body && alternatives.include?(error.message)
        # An oversized scoped fallback reserves its captured length.
        limit = jar_fallback&.fetch('bytes') || direct_fallback_limit(rows)
        raise Failure, 'publication_whole_file_exceeds_body_limit' unless limit

        request_url = url
        full_body = true
        body = fetch.call(url, limit)
      end
      raise Failure, 'compiler_library_reference_body_limit' unless body.is_a?(String) && body.bytesize.positive? && body.bytesize <= body_limit
      sha = Digest::SHA256.hexdigest(body)
      publication_url = receipt_source ? receipt_source.call(request_url) : request_url
      receipt = http.receipts.find do |row|
        row.values_at('url', 'sha256', 'bytes', 'request_sha256') == [publication_url, sha, body.bytesize, Maintenance.digest(nil)]
      end
      unless receipt && (publication_url == request_url ||
        (receipt['retained_from_packet_sha256'] && AssessmentCompilerPlugins.publication_receipt_urls(request_url).include?(publication_url)))
        raise Failure, 'compiler_library_reference_receipt_missing'
      end
      identity = full_body ? { 'sha256' => sha, 'bytes' => body.bytesize } : { 'sha256' => checksum }
      raise Failure, 'compiler_library_published_bytes_differ' if full_body && scoped_identity && identity != scoped_identity

      result = root.merge('state' => 'collected', 'authority' => full_body ? 'published_artifact_bytes' : 'published_sha256_sidecar',
        'request_url' => publication_url, 'retrieved_at' => receipt.fetch('retrieved_at'), 'receipt_sha256' => Maintenance.digest(receipt), 'identity' => identity)
      if needs_member
        # Both selected member names and phases use the same published AAR body.
        # Keep each member result separate so a sibling cannot satisfy the input.
        result['members'] = members.to_h do |name|
          [name, { 'identity' => member(body, name, expected_archive_bytes: maplibre_archive&.fetch('bytes')) }]
        rescue Failure => error
          [name, { 'gap' => error.message }]
        end
      end
      result
    end

    def collect_pair(http, specifications, queue: nil)
      return queue.collect(http, specifications) if queue
      raise Failure, 'compiler_library_phase_limit' if specifications.size > 2
      specs = specifications.compact
      raise Failure, 'compiler_library_text_limit' if JSON.generate(specs).bytesize > AssessmentClasspaths::MAX_TEXT
      leads = specs.values.flat_map { |spec| spec.fetch('inputs').select { |input| input['state'] == 'reference_lead' } }
      # Publications shared by direct AARs and extracted members are fetched
      # once. Unassigned selected-byte intersections precede other inputs.
      groups = publications(specifications)
      used = 0
      references = groups.each_with_index.map do |(url, rows), index|
        root = rows.first.fetch('lead').slice('component', 'extension', 'classifier', 'url')
        has_member = rows.any? { |row| row.dig('lead', 'member') }
        request_url = has_member ? url : url + '.sha256'
        begin
          raise Failure, 'compiler_library_publication_budget' if index >= MAX_PUBLICATIONS
          raise Failure, 'compiler_library_reference_byte_budget' if used + MAX_BODY > MAX_BYTES
          fetch = lambda do |target, limit|
            body = nil
            begin
              body = http.get(target, json: false, max_bytes: limit)
            ensure
              used += body ? body.bytesize : MAX_BODY
            end
          end
          reference(http, url, rows, fetch: fetch)
        rescue Failure => error
          root.merge('state' => 'incomplete', 'request_url' => request_url, 'reason' => error.message)
        end
      end
      specifications.to_h { |phase, spec| [phase, spec ? bind(spec, references).merge('pair_reference_bytes_charged' => used) : { 'state' => 'not_requested', 'gaps' => [] }] }
    rescue Failure, KeyError, TypeError, NoMethodError, ArgumentError => error
      specifications.to_h { |phase, _| [phase, { 'state' => 'incomplete', 'gaps' => [error.is_a?(Failure) ? error.message : 'malformed_compiler_library_specification'] }] }
    end

    # Enrich the paired phase result after the Maven queue has bound its own
    # references. SDK evidence does not enter the publication checkpoint.
    def with_android_sdk_proof(result, proof, phase:)
      bindings = result.fetch('bindings', [])
      inputs = bindings.select { |input| input['state'] == AssessmentAndroidSDKPlatform::SELECTED_INPUT }
      return result unless inputs.one?

      input = inputs.first
      reference = AssessmentAndroidSDKPlatform.compiler_reference(input, result['capture_sha256'], proof, phase: phase)
      return result unless reference

      stability = reference.fetch('command_stability')
      span_count = if stability['state'] == AssessmentAndroidSDKPlatform::WINDOW_OBSERVED
                     stability.fetch('windows').values.sum { |window| window.fetch('selected_spans').size }
                   else
                     0
                   end
      match = input.reject { |key, _| key == 'reason' }.merge('state' => AssessmentAndroidSDKPlatform::BOUND_INPUT, 'publisher_reference' => reference)
      read = input.fetch('compiler_reads', {})
      matched = read.fetch('matched_spans', []).map { |span| span.fetch('span_id') }.sort
      selected = AssessmentAndroidSDKPlatform.selected_calls(result.fetch('invocations', [])).map { |invocation| invocation.fetch('span_id') }.sort
      # Compiler reads already bind the exact process, span and command window.
      # Endpoint stability is useful independent evidence, rather than a proxy
      # for the archive bytes supplied to Kotlin.
      timing_proven = read['state'] == 'compiler_archive_bytes_matched' && read['identity'] == input['identity'] &&
        selected.any? && read['selected_spans'] == selected.size && matched == selected && read['unmatched_span_ids'] == []
      gaps = result.fetch('gaps') - [AssessmentAndroidSDKPlatform::PUBLISHER_GAP, AssessmentAndroidSDKPlatform::TIMING_GAP]
      gaps << AssessmentAndroidSDKPlatform::TIMING_GAP unless timing_proven
      result.merge('bindings' => bindings.map { |binding| binding.equal?(input) ? match : binding },
        'gaps' => gaps.uniq.sort, 'coverage' => result.fetch('coverage').merge('android_sdk_platform_publisher_matches' => 1,
          'android_sdk_platform_window_spans' => span_count, 'android_sdk_platform_compiler_read_spans' => matched.size,
          'android_sdk_platform_selected_spans' => selected.size))
    end

    def bind(spec, references)
      gaps = spec.fetch('gaps').dup
      relevant = references.select { |ref| spec['inputs'].any? { |input| input.dig('lead', 'url') == ref['url'] } }
      bindings = spec.fetch('inputs').map do |input|
        next input unless input['state'] == 'reference_lead'
        lead = input.fetch('lead'); reference = references.find { |ref| ref['url'] == lead['url'] }
        state = 'compiler_library_publication_unavailable'
        if reference && reference['state'] == 'collected'
          member_name = lead['member']
          published = member_name ? reference.dig('members', member_name, 'identity') : reference['identity']
          if member_name && !published
            state = reference.dig('members', member_name, 'gap') || 'compiler_library_member_unavailable'
          elsif published && published.all? { |key, value| input.fetch('identity')[key] == value }
            state = member_name ? 'published_aar_member_bytes_match' : 'published_library_bytes_match'
          else
            state = 'compiler_library_published_bytes_differ'
          end
        else
          state = reference&.fetch('reason') || state
        end
        verified = %w[published_aar_member_bytes_match published_library_bytes_match].include?(state)
        if verified
          candidates = relevant.select do |ref|
            next false unless ref['state'] == 'collected'
            members = ref.fetch('members', {}).values.filter_map { |member| member['identity'] }
            identities = [ref.fetch('identity'), *members]
            identities.any? { |identity| identity.all? { |key, value| input['identity'][key] == value } }
          end.map { |ref| ref['component'] }.uniq
          if candidates.size > 1
            verified = false; state = 'compiler_library_published_owner_ambiguous'
          end
        end
        gaps << state unless verified
        input.merge('state' => state, 'verified' => verified, 'reference_sha256' => reference && Maintenance.digest(reference))
      end
      gaps << AssessmentAndroidSDKPlatform::PUBLISHER_GAP if bindings.any? { |input| input['state'] == AssessmentAndroidSDKPlatform::SELECTED_INPUT }
      archives = spec.fetch('archives').map do |archive|
        matches = bindings.select do |binding|
          binding['verified'] && archive['compiler_input_paths'].include?(binding['path']) &&
            binding.fetch('identity').slice('sha256', 'bytes') == archive.fetch('identity').slice('sha256', 'bytes')
        end
        components = matches.map { |binding| binding.fetch('lead').fetch('component') }.uniq
        state = if components.size > 1 then 'compiler_library_archive_owner_ambiguous'
                elsif components.empty? then 'compiler_library_archive_owner_unverified'
                elsif archive.fetch('claims').any? { |claim| claim != components.first } then 'compiler_library_embedded_claim_conflict'
                else 'published_library_archive_bytes_match'
                end
        gaps << state unless state == 'published_library_archive_bytes_match'
        archive.merge('published_components' => components, 'publication_state' => state)
      end
      snapshots = bindings.filter_map { |binding| binding.dig('producer', 'compiler_input_snapshots') }
      klib_snapshots, directory_snapshots = snapshots.partition { |snapshot| snapshot['state'] == 'compiler_klib_bytes_matched' }
      result = { 'state' => 'incomplete', 'scope' => 'explicit_input_publication_correspondence_not_resolver_graph_or_shading',
        'requirements_sha256' => Maintenance.digest(spec), 'capture_sha256' => spec.fetch('capture_sha256'),
        'invocations' => spec.fetch('invocations'), 'bindings' => bindings, 'archives' => archives,
        'references' => relevant,
        'gaps' => gaps.uniq.sort, 'coverage' => { 'inputs' => bindings.size, 'publication_leads' => bindings.count { |row| row['lead'] },
          'local_klib_producer_observations' => bindings.count { |row| row['state'] == 'selected_local_klib_producer_observed' },
          'local_klib_snapshot_matches' => klib_snapshots.size,
          'local_klib_snapshot_consumer_pairs' => klib_snapshots.sum { |snapshot| snapshot.fetch('consumers').size },
          'local_klib_simulator_test_link_pairs' => klib_snapshots.sum { |snapshot| snapshot.fetch('consumers').count { |consumer| consumer['operation'] == 'simulator_test_link' } },
          'android_resource_task_observations' => bindings.count { |row| row['state'] == 'selected_android_resource_task_output_observed' },
          'android_output_directory_producer_observations' => bindings.count { |row| row['state'] == 'selected_android_output_directory_producer_observed' },
          'android_output_directory_snapshot_matches' => directory_snapshots.size,
          'android_output_directory_snapshot_consumer_pairs' => directory_snapshots.sum { |snapshot| snapshot.fetch('consumers').size },
          'android_sdk_platform_publisher_matches' => 0, 'android_sdk_platform_window_spans' => 0,
          'verified_inputs' => bindings.count { |row| row['verified'] }, 'verified_archive_matches' => archives.count { |row| row['publication_state'] == 'published_library_archive_bytes_match' } },
        'selected_classpath_proven' => false, 'adoption_authorized' => false, 'retirement_authorized' => false }
      raise Failure, 'compiler_library_output_limit' if JSON.generate(result).bytesize > AssessmentClasspaths::MAX_TEXT
      result
    end
  end
end
