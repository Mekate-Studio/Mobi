# frozen_string_literal: true

require_relative 'assessment_metro_security_replay'
require_relative 'assessment_provider_trace'
require_relative 'assessment_services'
require_relative 'assessment_native_compiler_jar'

module Maintenance
  # Prove a factory call in the same child as a captured compiler invocation
  # selecting the publisher JAR. A JVM class-definition source is separate.
  class AssessmentMetroServiceReplay
    TRACE = AssessmentProviderTrace
    REPLAY = AssessmentMetroSecurityReplay
    CLASSPATH = AssessmentClasspathReplay
    NATIVE = AssessmentNativeCompilerJar
    FORMATS = AssessmentSourceFormats
    PHASES = REPLAY::PHASES
    VERSION = '2.5.0'
    CLAIM = 'selected_metro_factory_in_observed_mobi_native_invocations'

    def initialize(report, row, directory, source)
      @row, @directory, @source = row, directory, source
      @native = row.dig('stages', 'qualification', 'run_id')
      @files = row.dig('stages', 'evidence', 'files')
      @provider = CLASSPATH::RetainedBodies.new(File.join(directory, 'evidence'), report.fetch('provider_evidence'))
      upstream = row.dig('stages', 'upstream')
      reference = upstream.fetch('interval_reference')
      file = reference.fetch('file')
      raise Failure, 'Unexpected Metro service interval path' unless file == 'interval-metro-1.6.1.json'

      path = File.join(directory, file)
      @interval_sha = reference.fetch('sha256')
      body = AssessmentPublicationQueue.read_range_file(path, AssessmentClasspaths::MAX_TEXT)
      unless File.realpath(path) == path && Digest::SHA256.hexdigest(body) == @interval_sha
        raise Failure, 'Metro service source interval changed'
      end
      @interval = JSON.parse(body)
      unless @interval['source_method'] == 'git_endpoint_diff' && @interval['state'] == 'collected' &&
             @interval.values_at('baseline_commit', 'candidate_commit') == upstream.values_at('baseline_commit', 'candidate_commit') &&
             @interval.dig('source_identity', 'state') == 'verified_against_advertisement'
        raise Failure, 'Metro service replay requires the verified official source endpoints'
      end
      @descriptors = @interval.fetch('files').select { |change| change.fetch('filename').end_with?('/META-INF/services/' + TRACE::SERVICE) }
      unless @descriptors.size.between?(1, AssessmentServices::MAX_CHANGES) &&
             @descriptors.map { |change| change.fetch('filename') }.uniq.size == @descriptors.size
        raise Failure, 'Metro service endpoint descriptors are missing or ambiguous'
      end
    end

    def phase(phase)
      raise Failure, 'Invalid Metro service replay phase' unless PHASES.include?(phase) && RunStore::ID.match?(@native)

      prefix = "native/#{@native}/steps/#{phase}-toolchain-mobile/"
      trace = native_json(prefix, 'provider-method-observations.json')
      capture = native_json(prefix, 'provider-method-capture.json')
      traces = native_json(prefix, 'compiler-traces.json')
      classpaths = native_json(prefix, 'compiler-classpaths.json')
      downloads = native_json(prefix, 'downloaded-artifacts.json')
      unless trace.values_at('state', 'gaps', 'capture_sha256') == ['observed', [], Maintenance.digest(capture)] &&
             classpaths['traces_sha256'] == Maintenance.digest(traces)
        raise Failure, 'Metro service recording or invocation capture changed'
      end

      advisory, = REPLAY.phase_receipts(@directory, @row, @native, phase)
      plugins = advisory.fetch('compiler_plugin_ownership')
      unless advisory.fetch('provider_method_observations').except('selected_artifact_name_leads') == trace
        raise Failure, 'Metro service observation differs from the native capture'
      end

      archive, service = published_service(phase, plugins)
      endpoints = endpoint_descriptors(phase, service)
      calls = native_invocations(traces, classpaths, downloads, archive)
      observations = bind_observations(trace, capture, prefix, endpoints, calls)
      if observations.empty?
        raise Failure, "Metro service factory has no invocation-bound observation for #{phase}"
      end

      { 'commit' => @interval.fetch(phase + '_commit'), 'archive' => archive.except('invocations'),
        'source_descriptors' => endpoints, 'service_descriptor_identity' => service.fetch('identity'),
        'observations' => observations.sort_by { |entry| entry.fetch('span_id') },
        'recorded_attempts' => trace.fetch('executions').size,
        'unjoined_attempts' => trace.fetch('executions').size - observations.sum { |entry| entry.fetch('attempts').size },
        'trace_sha256' => @files.fetch(prefix + 'provider-method-observations.json') }
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, "Metro service replay evidence is missing or malformed for #{phase}"
    end

    def native_json(prefix, file)
      CLASSPATH.native_json(@directory, prefix + file, @files)
    end

    def account_attempts(phase, service)
      prefix = "native/#{@native}/steps/#{phase}-toolchain-mobile/"
      trace = native_json(prefix, 'provider-method-observations.json')
      capture = native_json(prefix, 'provider-method-capture.json')
      traces = native_json(prefix, 'compiler-traces.json')
      archive = service.fetch('archive').fetch('path')
      android = BuildInputs.invocations(traces, compiler_version: VERSION, include_timing: true).select do |call|
        call['platform'] == 'android' && call.fetch('plugins').include?(archive)
      end
      native = service.fetch('observations').flat_map do |call|
        call.fetch('attempts').map { |attempt| [call.fetch('pid'), *attempt.values_at('owner', 'time', 'recording_sha256')] }
      end
      keys = %w[pid owner time recording_sha256]
      executions = trace.fetch('executions')
      unless executions.map { |attempt| attempt.values_at(*keys) }.uniq.size == executions.size &&
             (native - executions.map { |attempt| attempt.values_at(*keys) }).empty?
        raise Failure, 'Metro retained service attempt identities changed or overlap'
      end
      attempts = executions.reject { |attempt| native.include?(attempt.values_at(*keys)) }.map do |attempt|
        stamp = (Time.iso8601(attempt.fetch('time')).to_r * 1_000_000_000).to_i
        calls = android.select do |call|
          stamp.between?(*call.values_at('span_start_ns', 'span_end_ns').map { |value| Integer(value) })
        end
        unless attempt['process_binding'] == 'live_os_observation' && calls.size.between?(1, 2) &&
               service.fetch('source_descriptors').any? { |row| row.fetch('providers', []).include?(attempt.fetch('owner')) } &&
               attempt.fetch('frames').any? { |frame| frame['owner'] == 'org.jetbrains.kotlin.cli.pipeline.jvm.JvmFrontendPipelinePhase' }
          raise Failure, 'Metro service attempt lacks a captured Android compiler window'
        end
        verify_recording(prefix, trace.fetch('recordings'), capture, attempt, attempt.slice('pid'))
        attempt.slice(*keys).merge('possible_invocations' => calls.map { |call| call.slice('module', 'trace_id', 'span_id', 'arguments_sha256') })
      end
      groups = attempts.group_by { |attempt| attempt.fetch('possible_invocations').map { |call| call.fetch('span_id') }.sort }
      paths = groups.keys.flatten
      unless attempts.size == service.fetch('unjoined_attempts') && groups.all? { |ids, items| ids.size == items.size } &&
             paths.sort == android.map { |call| call.fetch('span_id') }.sort &&
             groups.values.all? { |items| items.map { |item| item.values_at('pid', 'recording_sha256') }.uniq.one? }
        raise Failure, 'Metro service attempts do not cover the Android invocation windows'
      end
      { 'native_invocation_joins' => native.size, 'android_attempts' => attempts,
        'android_exact_window_matches' => groups.count { |ids, _| ids.one? },
        'android_overlap_groups' => groups.keys.select { |ids| ids.size > 1 }, 'factory_trace_targets' => capture.fetch('targets') }
    end

    def published_service(phase, plugins)
      version = phase == 'baseline' ? @row.fetch('baseline') : @row.dig('release', 'version')
      component = { 'group' => 'dev.zacsweers.metro', 'name' => 'compiler', 'version' => version }
      references = plugins.fetch('references').select { |ref| ref['component'] == component && ref['state'] == 'collected' }
      services = AssessmentServices.selected(plugins.fetch('bindings'), plugins.fetch('references'))
      selected = services.fetch('artifacts').select { |archive| archive.fetch('component') == component }
      unless plugins['state'] == 'complete' && services == plugins.fetch('service_artifacts') && references.one? && selected.one?
        raise Failure, 'Metro selected compiler publication is missing or ambiguous'
      end
      reference = references.first
      archive = selected.first
      url = reference.fetch('url')
      uri = URI(url)
      registry = "https://#{uri.host}/maven2"
      raise Failure, 'Metro compiler publication URL changed' unless url == AssessmentCompilerPlugins.artifact_url(component, registry)

      receipt = @provider.receipt(url)
      identity = reference.fetch('identity')
      unless receipt.slice('sha256', 'bytes') == identity && receipt['retrieved_at'] == reference['retrieved_at'] &&
             archive.values_at('identity', 'reference_sha256') == [identity, Maintenance.digest(reference)]
        raise Failure, 'Metro selected compiler publication identity changed'
      end

      inventory = AssessmentServices.inventory(@provider.body(receipt, AssessmentHTTP::MAX_BYTES))
      unless inventory['state'] == 'collected' && inventory == reference['services'] && inventory == archive['inventory']
        raise Failure, 'Metro compiler service descriptor or class members changed'
      end
      service = inventory.fetch('services').find { |entry| entry.fetch('service') == TRACE::SERVICE }
      raise Failure, 'Metro compatibility service is missing from the selected compiler archive' unless service

      [archive.except('inventory').merge('publisher_url' => url, 'publisher_receipt_sha256' => Maintenance.digest(receipt)), service]
    end

    def endpoint_descriptors(phase, service)
      commit = @interval.fetch(phase + '_commit')
      source = @interval.dig('provider_filter_leads', 'phases', phase)
      @descriptors.map do |change|
        path = change.fetch('filename')
        providers = FORMATS.providers(FORMATS.content(change, phase))
        if change.fetch(phase + '_mode') == '000000'
          raise Failure, 'Absent Metro source descriptor still has a source lead' if source.any? { |entry| entry['path'] == path }

          next({ 'path' => path, 'state' => 'absent' })
        end
        blob, sha, mode = change.values_at(phase + '_blob', phase + '_content_sha256', phase + '_mode')
        expected = { 'path' => path, 'mode' => mode, 'blob' => blob, 'commit' => commit, 'content_sha256' => sha, 'providers' => providers }
        unless source.select { |entry| entry['path'] == path } == [expected] && !providers.empty? &&
               providers.all? { |name| service.fetch('providers').include?(name) && service.fetch('provider_members').key?(name) }
          raise Failure, 'Metro source descriptor lacks corresponding publisher service and class bytes'
        end
        expected.merge('state' => 'present', 'class_members' => service.fetch('provider_members').slice(*providers))
      end
    end

    def native_invocations(traces, classpaths, downloads, archive)
      windows = classpaths.fetch('native_compiler_defining_jar')
      proof = NATIVE.derive(windows, traces, downloads, VERSION)
      raise Failure, 'Metro native compiler process and argument bindings are incomplete' unless proof['state'] == NATIVE::MATCHED

      observed = BuildInputs.invocations(traces, compiler_version: VERSION, include_arguments: true, include_timing: true)
      archive.fetch('invocations').filter_map do |selected|
        next unless selected['platform'] == 'iosSimulatorArm64'

        span = observed.find { |call| call.fetch('span_id') == selected.fetch('span_id') }
        unless span && span.slice(*selected.keys).merge('matching_components' => [archive.fetch('component')]) == selected &&
               span.fetch('plugins').include?(archive.fetch('path'))
          raise Failure, 'Metro publisher JAR is absent from the exact selected native invocation'
        end
        binding, event = NATIVE.span_binding(span, windows)
        unless binding && proof.fetch('bindings').include?(binding)
          raise Failure, 'Metro native invocation has no unique child process'
        end

        sources = span.fetch('arguments').filter_map { |value| value.delete_prefix('{work}/') if value.match?(%r{\A\{work\}/[^\s]+\.kt\z}) }
        inputs = sources.uniq.sort.to_h { |path| [path, @source.files.fetch(path).fetch('sha256')] }
        { 'invocation' => span.slice('module', 'platform', 'trace_id', 'span_id', 'arguments_sha256').merge('mobi_sources' => inputs),
          'native_binding' => binding, 'event' => event }
      end
    end

    def bind_observations(trace, capture, prefix, endpoints, calls)
      recordings = trace.fetch('recordings')
      executions = trace.fetch('executions')
      unless recordings.size.between?(1, TRACE::MAX_RECORDINGS) && executions.size.between?(1, 256) &&
             recordings.map { |row| row.fetch('sha256') }.uniq.size == recordings.size &&
             calls.map { |row| row.dig('event', 'pid') }.uniq.size == calls.size
        raise Failure, 'Metro service process or recording evidence is ambiguous'
      end

      providers = endpoints.flat_map { |entry| entry.fetch('providers', []) }
      calls.filter_map do |call|
        event = call.fetch('event')
        attempts = executions.select { |attempt| attempt.fetch('pid') == event.fetch('pid') }
        next if attempts.empty?
        raise Failure, 'Metro service invocation has no bound Mobi Kotlin source' if call.dig('invocation', 'mobi_sources').empty?

        matched = attempts.map do |attempt|
          stamp = (Time.iso8601(attempt.fetch('time')).to_r * 1_000_000_000).to_i
          unless providers.include?(attempt.fetch('owner')) && stamp.between?(*event.values_at('start_ns', 'end_ns'))
            raise Failure, 'Metro service event does not match the selected source provider or invocation window'
          end
          verify_recording(prefix, recordings, capture, attempt, event)
          attempt.slice('owner', 'time', 'recording_sha256', 'loader_id')
        end
        call.fetch('invocation').merge('pid' => event.fetch('pid'), 'native_binding' => call.fetch('native_binding'), 'attempts' => matched)
      end
    end

    def verify_recording(prefix, recordings, capture, attempt, event)
      index = recordings.index { |row| row.fetch('sha256') == attempt.fetch('recording_sha256') }
      raise Failure, 'Metro service attempt has no matching recording' unless index

      recording = recordings.fetch(index)
      name = recording.fetch('file')
      sha = recording.fetch('sha256')
      pid = event.fetch('pid')
      unless name.match?(/\Ahotspot-pid-#{pid}-id-\d+-[0-9_-]+\.jfr\z/) && @files.fetch(prefix + name) == sha
        raise Failure, 'Metro service recording identity changed'
      end
      path = File.join(@directory, prefix + name)
      AssessmentPacket.reference!(path, sha)
      raise Failure, 'Metro service recording size changed' unless File.size(path) == recording.fetch('bytes')

      decoded = native_json(prefix, "provider-decoded-#{index}.json")
      process = recording.fetch('process')
      unless decoded['schema'] == 2 && TRACE.vm_identity(decoded.merge('identity' => recording)) == recording['jvm_identity'] &&
             process.values_at('pid', 'kind') == [pid, attempt.fetch('process_binding')] &&
             %w[parent_jfr_java_start live_os_observation].include?(process['kind']) &&
             TRACE.executions(decoded.fetch('events'), capture.fetch('targets')).include?(attempt.except('pid', 'process_binding', 'recording_sha256'))
        raise Failure, 'Metro service recording does not prove the observed factory call'
      end
      verify_parent_launch(prefix, recordings, process, event) if process['kind'] == 'parent_jfr_java_start'
    end

    def verify_parent_launch(prefix, recordings, process, event)
      parent = event.fetch('parent_pid')
      index = recordings.index { |row| row.fetch('sha256') == process.fetch('parent_recording_sha256') }
      raise Failure, 'Metro service child process is missing its parent launch' unless index && parent == process.fetch('parent_pid')

      recording = recordings.fetch(index)
      name = recording.fetch('file')
      unless recording.dig('process', 'kind') == 'live_os_observation' && recording.dig('jvm_identity', 'pid') == parent &&
             name.match?(/\Ahotspot-pid-#{parent}-id-\d+-[0-9_-]+\.jfr\z/) && @files.fetch(prefix + name) == recording.fetch('sha256')
        raise Failure, 'Metro service parent recording identity changed'
      end
      AssessmentPacket.reference!(File.join(@directory, prefix + name), recording.fetch('sha256'))
      launches = native_json(prefix, "provider-decoded-#{index}.json").fetch('starts')
      launch = launches.select { |row| row['pid'] == event.fetch('pid') && Maintenance.digest(row) == process.fetch('launch_sha256') }
      raise Failure, 'Metro service child process has no unique recorded parent launch' unless launch.one?
    end

    def result(phases)
      { 'state' => phases.keys == PHASES ? 'verified' : 'checkpointed', 'scope' => CLAIM,
        'interval_sha256' => @interval_sha, 'phases' => phases, 'direct_class_definition_source_proven' => false,
        'successful_factory_return_proven' => false, 'source_commit_to_binary_proven' => false }
    end
  end
end
