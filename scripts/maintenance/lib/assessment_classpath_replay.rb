# frozen_string_literal: true

require_relative 'assessment_security'
require_relative 'assessment_packet'
require_relative 'release_assessment'

module Maintenance
  module AssessmentClasspathReplay
    PHASES = %w[baseline candidate].freeze
    QUEUE = AssessmentPublicationQueue
    LIBRARIES = AssessmentCompilerLibraries
    SDK = AssessmentAndroidSDKPlatform
    module_function

    # This reader has no transport or fallback. Reused responses in the
    # assessment stay bound to the exact receipt that originally recorded them.
    class RetainedBodies
      def initialize(directory, receipts)
        @directory = directory
        @by_url = receipts.group_by { |receipt| receipt['url'] }
        @by_digest = receipts.to_h { |receipt| [Maintenance.digest(receipt), receipt] }
      end

      def receipt(url, digest: nil, payload: nil)
        options = digest ? [@by_digest[digest]].compact : @by_url.fetch(url, [])
        found = options.select do |row|
          row.values_at('url', 'transport', 'request_sha256') == [url, 'https', Maintenance.digest(payload)] && !row['redirect']
        end
        raise Failure, 'classpath_publisher_receipt_missing_or_changed' unless found.one?

        found.first
      end

      def body(row, limit)
        sha, bytes = row.values_at('sha256', 'bytes')
        unless AssessmentPacket::SHA.match?(sha.to_s) && bytes.is_a?(Integer) && bytes.between?(1, limit)
          raise Failure, 'classpath_publisher_receipt_invalid'
        end
        path = File.join(@directory, sha + '.body')
        raw = QUEUE.read_range_file(path, limit, exact: bytes)
        raise Failure, 'classpath_publisher_body_changed' unless Digest::SHA256.hexdigest(raw) == sha

        raw
      end

      def get(url)
        JSON.parse(body(receipt(url), AssessmentHTTP::MAX_BYTES))
      end
    end

    def replay(root, range_path, packet, row, directory, native, files, result, advisories, bootstrap: {})
      policy_path = File.join(root, 'maintenance-policy.json')
      AssessmentPacket.reference!(policy_path, packet.fetch('policy_sha256'))
      max_age = JSON.parse(File.read(policy_path)).fetch('release_evidence_max_age_hours') * 3600
      versions = [row['baseline'], row.dig('release', 'version')]
      unless versions == LIBRARIES::KOTLIN_COMPILER_JARS.values.map { |jar| jar['version'] }
        raise Failure, 'Classpath replay requires the retained Kotlin compiler pair'
      end

      range_path = File.expand_path(range_path)
      range_shas = PHASES.map { |phase| advisories.dig(phase, 'compiler_library_ownership', 'publication_queue', 'retained_compiler_range_proof') }.uniq
      raise Failure, 'Classpath replay compiler range proof differs between phases' unless range_shas.one? && AssessmentPacket::SHA.match?(range_shas.first.to_s)

      range_proof = QUEUE.read_compiler_range_proof(range_path, range_shas.first, policy_sha256: packet.fetch('policy_sha256'))
      registry = range_proof.fetch('registry')
      provider = RetainedBodies.new(File.join(directory, 'evidence'), packet.fetch('provider_evidence'))
      sdk_proof = row.fetch('stages').fetch('security').fetch('android_sdk_platform')
      verify_sdk_publisher!(sdk_proof, provider, result.fetch('run_id'))
      phases = PHASES.zip(versions).to_h do |phase, version|
        prefix = "#{native}/steps/#{phase}-toolchain-mobile/"
        [phase, phase_inputs(directory, prefix, files, result, phase, version, sdk_proof, provider, registry, bootstrap: bootstrap)]
      end
      runtime_publishers = runtime_references(phases, provider, registry)
      checked_references = {}
      coverage = PHASES.zip(versions).to_h do |phase, version|
        inputs = phases.fetch(phase)
        receipt = advisories.fetch(phase)
        libraries = replay_libraries(inputs, receipt.fetch('compiler_library_ownership'), phase, sdk_proof, provider,
          range_path, range_proof, max_age, Time.iso8601(receipt.fetch('created_at')), checked_references)
        plugins = replay_plugins(inputs, receipt.fetch('compiler_plugin_ownership'), provider, registry)
        derived_classpaths = replay_runtime(inputs, libraries, receipt.fetch('compiler_library_ownership'), runtime_publishers, phase, registry)
        closure = AssessmentClasspaths.published_closure(inputs.fetch('library_requirements'), libraries, plugins,
          inputs.fetch('observed_owner_inputs'), inputs.fetch('jvm_disabled_default_library_spans'))
        unless closure['state'] == 'complete' && closure == receipt.fetch('compiler_classpath_closure') &&
          closure == row.dig('stages', 'security', 'advisories', phase, 'compiler_classpath_closure')
          raise Failure, "Classpath closure incomplete or changed for #{phase}"
        end

        paths = inputs.fetch('library_requirements').fetch('invocations').flat_map { |call| call.fetch('library_inputs').map { |input| input.fetch('path') } }.to_h { |path| [path, true] }
        selected = libraries.fetch('bindings').select { |binding| paths.key?(binding.fetch('path')) }
        raise Failure, "Selected classpath bindings are ambiguous for #{phase}" unless selected.size == closure.fetch('explicit_paths')

        [phase, closure.merge('version' => version, 'capture_sha256' => libraries.fetch('capture_sha256'),
          'verified_plugins' => plugins.fetch('verified_plugins'), 'publisher_references' => libraries.fetch('references').size,
          'explicit_binding_states' => selected.map { |binding| binding.fetch('state') }.tally.sort.to_h,
          'swift_exporter_compile_bindings' => derived_classpaths.first.fetch('matched_bindings'),
          'swift_exporter_runtime_bindings' => derived_classpaths.last.fetch('matched_bindings'))]
      end
      yield phases if block_given?
      { 'state' => 'complete', 'phases' => coverage, 'compiler_range_proof_sha256' => range_proof.fetch('sha256'),
        'retained_range_acquisition' => range_proof.slice('provider_requests', 'charged_bytes') }
    rescue ArgumentError, KeyError, TypeError, NoMethodError, SystemCallError, JSON::ParserError => error
      raise Failure, "Missing or malformed selected classpath evidence (#{error.class})"
    end

    def phase_inputs(directory, prefix, files, result, phase, version, sdk_proof, provider, registry, bootstrap: {}, swift_lock: nil)
      check = native_json(directory, prefix + 'check.json', files)
      evidence_path = prefix + 'evidence.json'
      steps = result.fetch('steps').select { |step| step.values_at('phase', 'check', 'status') == [phase, 'toolchain-mobile', 'passed'] }
      unless steps.one? && steps.first.dig('output_sha256', 'check.json') == files.fetch(prefix + 'check.json') &&
        check['phase'] == phase && check['evidence_sha256'] == files.fetch(evidence_path)
        raise Failure, "Selected classpath native check identity changed for #{phase}"
      end
      evidence = native_json(directory, evidence_path, files)
      raw = %w[assessment-provenance compiler-traces compiler-classpaths effective-settings downloaded-artifacts resolved-graphs sdk-inputs].to_h do |name|
        relative = name + '.json'
        path = prefix + relative
        unless evidence.fetch(name).values_at('file', 'sha256') == [relative, files.fetch(path)]
          raise Failure, "Selected classpath input reference changed for #{phase}: #{name}"
        end
        [name, native_json(directory, path, files)]
      end
      provenance, traces, capture, settings, downloads, graphs = raw.values_at('assessment-provenance', 'compiler-traces', 'compiler-classpaths',
        'effective-settings', 'downloaded-artifacts', 'resolved-graphs')
      owners = provenance.fetch('owner_inputs')
      unless owners['compiler_version'] == version && owners['compiler_classpaths'] == capture && owners['effective_settings'] == settings &&
        owners['compiler_traces_sha256'] == Maintenance.digest(traces) && capture['traces_sha256'] == Maintenance.digest(traces) &&
        capture['settings_sha256'] == Maintenance.digest(settings) && owners['effective_settings_sha256'] == Maintenance.digest(settings)
        raise Failure, "Selected classpath capture identity changed for #{phase}"
      end
      calls = AssessmentClasspaths.extract(traces, settings, compiler_version: version)
      unless !calls.empty? && calls == capture['invocations'] && calls == owners['invocations'] &&
        calls.all? { |call| call.values_at('input_errors', 'input_gaps') == [[], []] }
        raise Failure, "Selected compiler argument coverage changed for #{phase}"
      end
      sdk_capture = SDK.native_capture(File.join(directory, prefix), evidence, capture)
      unless sdk_capture['state'] == 'captured' && sdk_proof.dig('phases', phase) == sdk_capture.merge('phase' => phase, 'state' => 'matched', 'mismatches' => [])
        raise Failure, "Selected SDK capture changed for #{phase}"
      end

      authority = AssessmentCompilerPlugins.authority(provider, owners.fetch('toolchain_version'))
      swift = AssessmentSwiftProvider.read_selection(phase, File.join(directory, prefix), evidence, swift_lock) if swift_lock
      AssessmentSecurity.queries(graphs, provenance, compiler_traces: traces, downloaded_artifacts: downloads,
        plugin_authority: authority, registry: registry, bootstrap: bootstrap, swift_selection: swift)
    end

    def native_json(directory, name, files)
      path = File.join(directory, name)
      data = QUEUE.read_range_file(path, AssessmentClasspaths::MAX_TEXT)
      unless File.realpath(path) == path && Digest::SHA256.hexdigest(data) == files.fetch(name)
        raise Failure, "Missing or changed selected classpath file: #{name}"
      end
      JSON.parse(data)
    end

    def verify_sdk_publisher!(proof, provider, run_id)
      archive = SDK.catalog_archive(provider.body(provider.receipt(SDK::CATALOG), SDK::CATALOG_LIMIT))
      receipt = provider.receipt(archive.fetch('url'))
      body = provider.body(receipt, SDK::ARCHIVE_LIMIT)
      unless proof.values_at('state', 'qualification_run_id', 'archive') == [SDK::MATCHED, run_id, archive] &&
        proof.fetch('provider_evidence').include?(receipt) && body.bytesize == archive.fetch('bytes') &&
        Digest::SHA1.hexdigest(body) == archive.fetch('catalog_sha1') && SDK.archive_members(body) == proof.fetch('archive_members')
        raise Failure, 'Selected SDK publisher archive changed'
      end
    end

    def replay_libraries(inputs, retained, phase, sdk_proof, provider, range_path, range_proof, max_age, now, checked)
      requirements = inputs.fetch('library_requirements')
      reference_leads = requirements.fetch('inputs').select { |input| input['state'] == 'reference_lead' }.group_by { |input| input.dig('lead', 'url') }
      refs = retained.fetch('references')
      unless refs.map { |ref| ref['url'] }.sort == reference_leads.keys.sort
        raise Failure, "Selected publication coverage changed for #{phase}"
      end
      refs.each do |ref|
        leads = reference_leads.fetch(ref['url'])
        if ref['authority'] == 'published_artifact_range_replay'
          raise Failure, 'Ambiguous compiler range input' unless leads.one?

          derived = QUEUE.replay_range_reference(File.dirname(range_path), range_proof, phase, leads.first, now: now, max_age: max_age)
          raise Failure, 'Selected compiler JAR proof changed' unless derived == ref
        else
          key = Maintenance.digest([ref, leads.map { |input| input['lead'] }.uniq])
          unless checked[key]
            verify_library_publisher!(provider, ref, leads.map { |input| input.fetch('lead') }.uniq)
            checked[key] = true
          end
        end
      end
      bound = LIBRARIES.with_android_sdk_proof(LIBRARIES.bind(requirements, refs), sdk_proof, phase: phase)
      unless bound.values_at('bindings', 'capture_sha256', 'requirements_sha256') == retained.values_at('bindings', 'capture_sha256', 'requirements_sha256')
        raise Failure, "Selected library inputs differ from their compiled bindings for #{phase}"
      end
      jvm = AssessmentJvmCompilerJar.bind(inputs.fetch('jvm_compiler_jar_selection'), refs, phase: phase,
        now: now, max_age_seconds: max_age, registry: range_proof.fetch('registry'))
      unless jvm['state'] == AssessmentJvmCompilerJar::MATCHED && jvm == retained.fetch(AssessmentJvmCompilerJar::PROOF)
        raise Failure, "Selected JVM defining compiler differs for #{phase}"
      end

      bound.merge(AssessmentJvmCompilerJar::PROOF => jvm, 'publication_queue' => retained.fetch('publication_queue'))
    end

    def verify_library_publisher!(provider, reference, leads)
      root = reference.slice('component', 'url', 'extension', 'classifier')
      url = root.fetch('url')
      authority = reference.fetch('authority')
      if reference['state'] != 'collected' || leads.any? { |lead| lead.reject { |key, _| key == 'member' } != root }
        raise Failure, 'Selected library publisher address changed'
      end
      members = leads.filter_map { |lead| lead['member'] }.uniq.sort
      full = authority == 'published_artifact_bytes'
      request = full ? url : url + '.sha256'
      receipt = provider.receipt(request, digest: reference.fetch('receipt_sha256'))
      unless reference.values_at('request_url', 'retrieved_at') == [request, receipt['retrieved_at']]
        raise Failure, 'Selected library publisher receipt changed'
      end
      if full
        unless reference['identity'] == receipt.slice('sha256', 'bytes') && members == reference.fetch('members', {}).keys.sort
          raise Failure, 'Selected library archive identity changed'
        end
        # Whole-file body digests were checked by the packet replay. Re-read
        # member archives to verify the exact selected bytes they contain.
        unless members.empty?
          body = provider.body(receipt, LIBRARIES::MAPLIBRE_AAR_MAX)
          size = body.bytesize if body.bytesize > LIBRARIES::MAX_BODY
          members.each do |name|
            actual = LIBRARIES.member(body, name, expected_archive_bytes: size)
            raise Failure, 'Selected AAR member bytes changed' unless actual == reference.dig('members', name, 'identity')
          end
        end
      elsif authority != 'published_sha256_sidecar' || !members.empty? ||
        reference['identity'] != { 'sha256' => LIBRARIES.checksum(provider.body(receipt, LIBRARIES::MAX_CHECKSUM), url) }
        raise Failure, 'Selected library checksum evidence changed'
      end
    end

    def replay_plugins(inputs, retained, provider, registry)
      requirements = inputs.fetch('plugin_requirements')
      retained.fetch('references').each do |ref|
        url = AssessmentCompilerPlugins.artifact_url(ref.fetch('component'), registry)
        receipt = provider.receipt(url)
        unless ref.values_at('url', 'retrieved_at', 'identity') == [url, receipt['retrieved_at'], receipt.slice('sha256', 'bytes')]
          raise Failure, 'Selected compiler plugin publisher bytes changed'
        end
      end
      derived = AssessmentCompilerPlugins.bind(requirements, retained.fetch('references'))
      raise Failure, 'Selected compiler plugin bindings changed' unless derived == retained && derived['state'] == 'complete'

      derived
    end

    def runtime_references(phases, provider, registry)
      AssessmentSwiftExporterRuntime.publisher_targets(phases, registry: registry).transform_values do |target|
        receipt = provider.receipt(target.fetch('url'))
        raise Failure, 'Selected Swift exporter runtime publisher bytes changed' unless target['identity'] == receipt.slice('sha256', 'bytes')

        target.merge('state' => 'matched', 'publisher_authority' => 'published_artifact_bytes',
          'publisher_receipt_sha256' => Maintenance.digest(receipt), 'retrieved_at' => receipt.fetch('retrieved_at'))
      end
    end

    def replay_runtime(inputs, libraries, retained, publishers, phase, registry)
      compiler = AssessmentSwiftExporterClasspath
      runtime = AssessmentSwiftExporterRuntime
      refs = libraries.fetch('references').select { |ref| ref['authority'] == 'published_artifact_bytes' }.to_h { |ref| [ref['url'], ref] }
      compile_proof = compiler.bind(inputs.fetch('swift_exporter_classpath_selection'), libraries, phase: phase, publisher_jars: refs, registry: registry)
      compiled = retained.fetch(compiler::PROOF)
      launched = retained.fetch(runtime::PROOF)
      counts = launched.fetch('runtime_publications')
      unless counts.values_at('state', 'publications') == ['matched', publishers.size]
        raise Failure, "Selected Swift exporter runtime references changed for #{phase}"
      end
      runtime_proof = runtime.bind(inputs.fetch('swift_exporter_runtime_selection'), compile_proof,
        publishers: counts.merge('references' => publishers), registry: registry)
      unless compile_proof == compiled && runtime_proof == launched && [compile_proof, runtime_proof].all? { |proof| proof['state'] == 'matched' }
        raise Failure, "Selected Swift exporter classpaths changed for #{phase}"
      end
      libraries[runtime::PROOF] = runtime_proof
      [compile_proof, runtime_proof]
    end
  end
end
