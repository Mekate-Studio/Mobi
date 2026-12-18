# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'assessment_android_resource_jar'
require 'digest/sha1'
require 'rexml/document'

module Maintenance
  module AssessmentAndroidSDKPlatform
    REPOSITORY = 'https://dl.google.com/android/repository/'
    CATALOG = REPOSITORY + 'repository2-3.xml'
    PACKAGE = 'platforms;android-37.0'
    PLATFORM = 'platforms/android-37.0'
    SELECTED_JAR = "{sdk}/#{PLATFORM}/android.jar"
    REQUEST_LIMIT = 2
    CATALOG_LIMIT = 4 * 1024 * 1024
    ARCHIVE_LIMIT = 72 * 1024 * 1024
    JAR_LIMIT = 64 * 1024 * 1024
    PROPERTIES_LIMIT = 16 * 1024
    EVIDENCE_LIMIT = 8 * 1024 * 1024
    PHASES = %w[baseline candidate].freeze
    ANDROID_COMMANDS = %w[android-test android-build-debug].freeze
    SAMPLE_SECONDS = 3
    WINDOW_OBSERVED = 'sdk_jar_stable_at_android_command_endpoints'
    MATCHED = 'android_sdk_platform_artifact_verified'
    SELECTED_INPUT = 'selected_android_sdk_platform_input'
    BOUND_INPUT = 'android_sdk_platform_publisher_bytes_match'
    PUBLISHER_GAP = 'android_sdk_platform_publisher_binding_unproven'
    TIMING_GAP = 'android_sdk_platform_compile_time_bytes_unproven'
    module_function

    def archive_request_limit(uri)
      return unless uri.scheme == 'https' && uri.host == 'dl.google.com' && uri.port == 443
      return if uri.userinfo || uri.query || uri.fragment
      return unless uri.path.match?(%r{\A/android/repository/platform-37\.0_r[0-9]{2}\.zip\z})

      ARCHIVE_LIMIT
    end

    def verify(root, path, transport: nil)
      result = { 'schema' => 1, 'state' => 'incomplete', 'package' => PACKAGE, 'selected_path' => SELECTED_JAR,
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }
      root = File.realpath(root)
      report, path, packet_sha = AssessmentPacket.read(root, path)
      result['packet_sha256'] = packet_sha
      row, run = paired_run(report)
      result['qualification_run_id'] = run
      # Validate both retained captures before making a request. The current
      # SDK installation is independent of those observations.
      result['phases'] = PHASES.to_h do |phase|
        prefix = "native/#{run}/steps/#{phase}-toolchain-mobile/"
        [phase, captured_phase(File.dirname(path), row.fetch('files'), prefix)]
      end
      Dir.mktmpdir('android-sdk-platform-', File.join(root, '.maintenance')) do |temp|
        http = AssessmentHTTP.new(temp, max_requests: REQUEST_LIMIT, seconds: 75,
          max_total_bytes: CATALOG_LIMIT + ARCHIVE_LIMIT, transport: transport)
        result.merge(collect_pair(http, result.fetch('phases')))
      end
    rescue Failure => error
      result.merge('reason' => error.message)
    rescue SystemCallError, KeyError, TypeError, NoMethodError, ArgumentError, JSON::ParserError
      result.merge('reason' => 'malformed_or_missing_sdk_platform_evidence')
    end

    def collect_pair(http, captures)
      requests = http.requests
      charged = http.charged_bytes
      receipt_index = http.receipts.size
      fetched_urls = []
      failure_index = http.failures.size
      phases = captures.to_h { |name, capture| [name, capture.merge('phase' => name)] }
      proof = { 'state' => 'incomplete', 'package' => PACKAGE, 'selected_path' => SELECTED_JAR, 'phases' => phases }
      begin
        unless phases.keys.sort == PHASES.sort && phases.values.all? { |phase| phase['state'] == 'captured' }
          raise Failure, 'sdk_platform_paired_captures_incomplete'
        end
        catalog = http.get(CATALOG, json: false, max_bytes: CATALOG_LIMIT)
        fetched_urls << CATALOG
        archive = catalog_archive(catalog)
        proof['archive'] = archive
        body = http.get(archive.fetch('url'), json: false, max_bytes: archive.fetch('bytes'))
        fetched_urls << archive.fetch('url')
        unless body.bytesize == archive['bytes'] && Digest::SHA1.hexdigest(body) == archive['catalog_sha1']
          raise Failure, 'sdk_platform_archive_catalog_integrity_mismatch'
        end
        members = archive_members(body)
        proof['archive_members'] = members
        phases.each_value do |phase|
          differences = []
          differences << 'android.jar' unless phase['jar'] == members['android.jar']
          differences << 'source.properties' unless phase['source_properties_sha256'] == members['source.properties']['sha256']
          phase['mismatches'] = differences
          phase['state'] = differences.empty? ? 'matched' : 'mismatch'
        end
        proof['state'] = MATCHED if phases.values.all? { |phase| phase['state'] == 'matched' }
      rescue Failure => error
        proof['reason'] = error.message
      end
      # Cache hits still carry their original receipts. Costs below count only
      # acquisitions charged by this collection.
      proof['provider_evidence'] = http.receipts.select { |receipt| fetched_urls.include?(receipt['url']) && receipt['request_sha256'] == Maintenance.digest(nil) }
      proof['provider_failures'] = http.failures.drop(failure_index)
      proof['provider_cost'] = { 'requests' => http.requests - requests, 'charged_bytes' => http.charged_bytes - charged,
        'response_bytes' => http.receipts.drop(receipt_index).sum { |receipt| receipt.fetch('bytes') } }
      proof
    end

    def selected_calls(calls)
      calls.select { |call| call.fetch('library_inputs').any? { |input| input['path'] == SELECTED_JAR } }
    end

    def selected_compiler_input?(path, invocations)
      return false unless path == SELECTED_JAR

      selections = invocations.filter_map do |invocation|
        refs = invocation.fetch('library_inputs').select { |input| input['path'] == path }
        [invocation, refs] unless refs.empty?
      end
      selections.any? && selections.all? do |invocation, refs|
        invocation.values_at('producer', 'platform', 'input_gaps') == ['kotlin-compilation', 'android', []] &&
          refs.all? { |input| input['role'] == 'classpath' }
      end
    end

    def compiler_reads(capture, traces, identity)
      return unless capture['traces_sha256'] == Maintenance.digest(traces) &&
        identity['kind'] == 'file' && identity['bytes'].is_a?(Integer) &&
        identity['bytes'].between?(1, JAR_LIMIT) && AssessmentPacket::SHA.match?(identity.fetch('sha256'))

      calls = selected_calls(capture.fetch('invocations'))
      versions = calls.map { |call| call.fetch('version') }.uniq
      return unless versions.one? && AssessmentAndroidResourceJar::VERSIONS.include?(versions.first)

      windows = capture['android_sdk_jar_reads']
      return unless windows.is_a?(Hash) && windows.keys.sort == ANDROID_COMMANDS.sort && windows.values.all? do |window|
        window.values_at('start_ns', 'end_ns').all?(Integer) && window['start_ns'].positive? && window['start_ns'] < window['end_ns'] &&
          window['events'].is_a?(Array) && window['events'].size <= AssessmentAndroidResourceJar::SDK_EVENTS_PER_COMMAND
      end

      test, build = windows.values_at(*ANDROID_COMMANDS)
      return unless test.fetch('end_ns') <= build.fetch('start_ns')

      timed = BuildInputs.invocations(traces, compiler_version: versions.first, include_arguments: true, include_timing: true).group_by { |span| span.fetch('span_id') }
      spans = calls.map { |call| read_span(call, timed.fetch(call.fetch('span_id'), []), windows) }
      return if spans.any?(&:nil?) || spans.map { |span| span.fetch('span_id') }.uniq.size != calls.size

      scopes = spans.group_by { |span| span.values_at('command', 'pid', 'compiler_module') }
      return unless scopes.values.all?(&:one?)

      events = windows.flat_map do |command, window|
        rows = window.fetch('events')
        return unless rows.group_by { |row| row.fetch('pid') }.values.all? do |process|
          ordered = process.sort_by { |row| row.fetch('sequence') }
          ordered.map { |row| row['sequence'] } == (0...ordered.size).to_a &&
            ordered.map { |row| row.fetch('time_ns') }.each_cons(2).all? { |before, after| before <= after }
        end
        by_mapping = rows.to_h { |row| [row.values_at('pid', 'sequence'), row] }
        rows.map do |row|
          span = scopes.fetch([command, *row.values_at('pid', 'compiler_module')], []).first
          return unless span && %w[index entry cached].include?(row['type']) && row['time_ns'].is_a?(Integer) &&
            row['time_ns'].between?(span.fetch('start_ns'), span.fetch('end_ns')) &&
            row.values_at('sha256', 'bytes') == identity.values_at('sha256', 'bytes')

          if row['type'] == 'cached'
            origin = by_mapping[[row.fetch('pid'), row.fetch('origin_sequence')]]
            return unless origin && origin['type'] == 'index' && origin['compiler_module'] != row['compiler_module'] &&
              origin.fetch('sequence') < row.fetch('sequence') && origin['time_ns'] <= row['time_ns']
          end
          row.merge('span_id' => span.fetch('span_id'))
        end
      end
      by_span = events.group_by { |row| row.fetch('span_id') }
      matched = spans.filter_map do |span|
        rows = by_span.fetch(span.fetch('span_id'), []).sort_by { |row| row.fetch('sequence') }
        next unless %w[index cached].include?(rows.first&.fetch('type'))

        span.slice('command', 'pid', 'compiler_module', 'trace_id', 'span_id').merge(
          'index_reads' => rows.count { |row| row['type'] == 'index' }, 'entry_reads' => rows.count { |row| row['type'] == 'entry' },
          'cached_indexes' => rows.count { |row| row['type'] == 'cached' })
      end
      { 'state' => matched.size == spans.size ? 'compiler_archive_bytes_matched' : 'incomplete',
        'mechanism' => 'kotlin_fast_jar_unlinked_read_only_mapping', 'identity' => identity,
        'selected_spans' => spans.size, 'matched_spans' => matched,
        'unmatched_span_ids' => spans.map { |span| span.fetch('span_id') } - matched.map { |span| span.fetch('span_id') },
        'evidence_sha256' => Maintenance.digest(windows) }
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError
      nil
    end

    def read_span(call, candidates, windows)
      return unless candidates.one?

      span = candidates.first
      return unless span.values_at('producer', 'module', 'arguments_sha256') == call.values_at('producer', 'module', 'arguments_sha256') &&
        span['span_id'].to_s.match?(/\A(?!0{16}\z)[a-f0-9]{16}\z/) && span['trace_id'].to_s.match?(/\A(?!0{32}\z)[a-f0-9]{32}\z/)

      times = span.values_at('span_start_ns', 'span_end_ns').map(&:to_s)
      return unless times.all? { |time| time.match?(/\A[1-9]\d{0,19}\z/) }

      start_ns, end_ns = times.map(&:to_i)
      matches = windows.select { |_name, window| window.fetch('start_ns') <= start_ns && start_ns < end_ns && end_ns <= window.fetch('end_ns') }
      return unless matches.one?

      command = matches.keys.first
      source = AssessmentAndroidResourceJar::TRACE_SOURCE.match(span['trace_source'].to_s)
      return unless source && source[1].to_i > 1 && source[2] == (command == 'android-test' ? 'test' : 'build')

      modules = span.fetch('arguments').grep(/\A-module-name=[a-z0-9][a-z0-9_-]{0,99}\z/).map { |arg| arg.delete_prefix('-module-name=') }
      return unless modules.one? && [call.fetch('module'), call.fetch('module') + '_test'].include?(modules.first)

      span.slice('trace_id', 'span_id').merge('command' => command, 'pid' => source[1].to_i,
        'compiler_module' => modules.first, 'start_ns' => start_ns, 'end_ns' => end_ns)
    end

    def command_sample(sdk)
      roots = { '{sdk}' => sdk }
      path = AssessmentClasspaths.safe_path(SELECTED_JAR, roots)
      signature = AssessmentClasspaths.signature(path)
      return unless File.file?(path)

      budget = { 'deadline' => Process.clock_gettime(Process::CLOCK_MONOTONIC) + SAMPLE_SECONDS,
        'bytes' => 0, 'entries' => 0, 'max_file' => JAR_LIMIT }
      result = AssessmentClasspaths.fingerprint(SELECTED_JAR, roots, budget)
      identity = result['identity']
      return unless identity && identity['kind'] == 'file' && identity['bytes'].positive? &&
        AssessmentClasspaths.safe_path(SELECTED_JAR, roots) == path && AssessmentClasspaths.signature(path) == signature

      { 'identity' => identity, 'stat_sha256' => Maintenance.digest(signature.map(&:to_s)) }
    rescue Failure, SystemCallError
      nil
    end

    def command_stability(capture, traces, windows, compiler_version:)
      incomplete = { 'state' => 'unproven' }
      calls = capture.fetch('invocations')
      identity = capture.dig('inputs', SELECTED_JAR, 'identity')
      unless identity && selected_compiler_input?(SELECTED_JAR, calls) && capture['traces_sha256'] == Maintenance.digest(traces)
        return incomplete.merge('reason' => 'sdk_platform_window_selection_unavailable')
      end
      stable_endpoints = windows&.keys&.sort == ANDROID_COMMANDS.sort && windows.values.all? do |window|
        window['before'] && window['before'] == window['after'] && window.dig('before', 'identity') == identity &&
          window.fetch('start_ns') < window.fetch('end_ns')
      end
      return incomplete.merge('reason' => 'sdk_platform_window_endpoint_missing_or_changed') unless stable_endpoints
      test, build = ANDROID_COMMANDS.map { |name| windows.fetch(name) }
      unless test.fetch('end_ns') <= build.fetch('start_ns') && test.fetch('before') == build.fetch('before')
        return incomplete.merge('reason' => 'sdk_platform_window_overlap_or_replacement')
      end

      timed_calls = BuildInputs.invocations(traces, compiler_version: compiler_version, include_timing: true).group_by { |call| call.fetch('span_id') }
      observations = ANDROID_COMMANDS.to_h { |name| [name, []] }
      selected_calls(calls).each do |call|
        candidates = timed_calls.fetch(call.fetch('span_id'), [])
        timed = candidates.first
        unless candidates.one? && call['span_id'].to_s.match?(/\A(?!0{16}\z)[a-f0-9]{16}\z/) &&
          timed['trace_id'].to_s.match?(/\A(?!0{32}\z)[a-f0-9]{32}\z/) &&
          timed.values_at('producer', 'module', 'arguments_sha256') == call.values_at('producer', 'module', 'arguments_sha256')
          return incomplete.merge('reason' => 'sdk_platform_window_span_binding_unavailable')
        end
        times = timed.values_at('span_start_ns', 'span_end_ns').map(&:to_s)
        unless times.all? { |time| time.match?(/\A[1-9]\d{0,19}\z/) }
          return incomplete.merge('reason' => 'sdk_platform_window_span_timing_unavailable')
        end
        start_ns, end_ns = times.map(&:to_i)
        matches = windows.select { |_name, window| window.fetch('start_ns') <= start_ns && start_ns < end_ns && end_ns <= window.fetch('end_ns') }
        return incomplete.merge('reason' => 'sdk_platform_window_span_not_enclosed') unless matches.one?

        observations.fetch(matches.keys.first) << call.fetch('span_id')
      end
      { 'state' => WINDOW_OBSERVED, 'sample' => test.fetch('before'),
        'windows' => windows.to_h do |name, window|
          [name, window.slice('start_ns', 'end_ns').merge('selected_spans' => observations.fetch(name).sort)]
        end }
    rescue Failure, KeyError, TypeError, NoMethodError
      incomplete.merge('reason' => 'sdk_platform_window_capture_unavailable')
    end

    def retained_command_stability(classpaths, jar)
      stability = classpaths['android_sdk_command_stability']
      return { 'state' => 'unproven', 'reason' => 'sdk_platform_windows_not_retained' } unless stability
      if stability['state'] == 'unproven' && stability['reason'].to_s.match?(/\Asdk_platform_window_[a-z_]{1,60}\z/)
        return stability.slice('state', 'reason')
      end

      windows = stability.fetch('windows')
      spans = selected_calls(classpaths.fetch('invocations')).map { |call| call.fetch('span_id') }.sort
      if stability['state'] == WINDOW_OBSERVED && stability.dig('sample', 'identity') == jar &&
        AssessmentPacket::SHA.match?(stability.dig('sample', 'stat_sha256').to_s) && windows.keys.sort == ANDROID_COMMANDS.sort &&
        windows.values.all? { |window| window.values_at('start_ns', 'end_ns').all?(Integer) && window['start_ns'].positive? && window['start_ns'] < window['end_ns'] } &&
        windows.dig('android-test', 'end_ns') <= windows.dig('android-build-debug', 'start_ns') &&
        windows.values.flat_map { |window| window.fetch('selected_spans') }.sort == spans && !spans.empty? && spans.uniq == spans
        return stability
      end

      { 'state' => 'unproven', 'reason' => 'sdk_platform_window_receipt_invalid' }
    rescue KeyError, TypeError, NoMethodError, ArgumentError
      { 'state' => 'unproven', 'reason' => 'sdk_platform_window_receipt_invalid' }
    end

    def compiler_reference(input, capture_sha256, proof, phase:)
      return unless input.values_at('path', 'state') == [SELECTED_JAR, SELECTED_INPUT] &&
        proof.is_a?(Hash) && proof.values_at('package', 'selected_path') == [PACKAGE, SELECTED_JAR] &&
        PHASES.include?(phase) && AssessmentPacket::SHA.match?(capture_sha256.to_s)

      selected = proof.dig('phases', phase)
      identity = input['identity']
      return unless selected&.values_at('phase', 'state', 'classpath_sha256', 'mismatches') == [phase, 'matched', capture_sha256, []] &&
        identity&.fetch('kind', nil) == 'file' && identity['bytes'].is_a?(Integer) && identity['bytes'].between?(1, JAR_LIMIT) &&
        AssessmentPacket::SHA.match?(identity['sha256'].to_s) &&
        selected['jar'] == identity.slice('sha256', 'bytes') && selected['jar'] == proof.dig('archive_members', 'android.jar') &&
        AssessmentPacket::SHA.match?(selected['source_properties_sha256'].to_s) &&
        selected['source_properties_sha256'] == proof.dig('archive_members', 'source.properties', 'sha256')

      archive = proof.fetch('archive')
      receipts = Array(proof['provider_evidence']).select do |receipt|
        receipt.values_at('url', 'bytes', 'request_sha256') == [archive['url'], archive['bytes'], Maintenance.digest(nil)]
      end
      return unless receipts.one? && archive_request_limit(URI(archive.fetch('url'))) &&
        AssessmentPacket::SHA.match?(receipts.first['sha256'].to_s)

      { 'authority' => 'android_sdk_platform_archive_member', 'archive_url' => archive['url'],
        'archive_sha256' => receipts.first['sha256'], 'proof_sha256' => Maintenance.digest(proof), 'classpath_sha256' => capture_sha256,
        'command_stability' => selected.fetch('command_stability', { 'state' => 'unproven', 'reason' => 'sdk_platform_windows_not_retained' }) }
    rescue KeyError, TypeError, NoMethodError, ArgumentError, URI::InvalidURIError
      nil
    end

    def native_capture(control, evidence, expected_classpaths)
      refs = %w[compiler-classpaths sdk-inputs].to_h do |name|
        filename = name + '.json'
        reference = evidence.fetch(name)
        raise Failure, 'sdk_platform_invalid_capture_reference' unless reference.fetch('file') == filename

        [filename, reference.fetch('sha256')]
      end
      raise Failure, 'sdk_platform_classpath_binding_mismatch' unless expected_classpaths.is_a?(Hash)

      captured_phase(control, refs, '', expected_classpaths: expected_classpaths)
    rescue Failure => error
      { 'state' => 'incomplete', 'reason' => error.message }
    rescue SystemCallError, KeyError, TypeError, NoMethodError, ArgumentError, JSON::ParserError
      { 'state' => 'incomplete', 'reason' => 'malformed_or_missing_sdk_platform_evidence' }
    end

    def paired_run(report)
      rows = report.fetch('assessments').select do |row|
        row['assessment_started'] == true && row.dig('stages', 'qualification', 'run_id')
      end
      raise Failure, 'sdk_platform_single_paired_qualification_required' unless rows.one?

      stages = rows.first.fetch('stages')
      qualification, evidence = stages.fetch('qualification'), stages.fetch('evidence')
      run = qualification.fetch('run_id')
      unless run.is_a?(String) && run.match?(/\A[0-9a-f]{32}\z/) && evidence['run_id'] == run &&
          evidence['state'] == 'complete' && qualification['state'] == 'complete' &&
          PHASES.all? { |phase| qualification[phase] == 'passed' }
        raise Failure, 'sdk_platform_incomplete_paired_qualification'
      end
      [evidence, run]
    end

    def captured_phase(directory, refs, prefix, expected_classpaths: nil)
      classpaths, inventory = %w[compiler-classpaths.json sdk-inputs.json].map do |filename|
        reference = prefix + filename
        path = File.join(directory, reference)
        raise Failure, 'invalid_sdk_platform_capture_path' unless File.realpath(File.dirname(path)) == File.dirname(path)
        body = File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |stream|
          stat = stream.stat
          raise Failure, 'invalid_sdk_platform_capture_path' unless stat.file? && stat.size <= EVIDENCE_LIMIT

          stream.read(EVIDENCE_LIMIT + 1).to_s
        end
        unless body.bytesize <= EVIDENCE_LIMIT && Digest::SHA256.hexdigest(body) == refs.fetch(reference)
          raise Failure, 'sdk_platform_capture_digest_mismatch'
        end
        JSON.parse(body)
      end
      if expected_classpaths && classpaths != expected_classpaths
        raise Failure, 'sdk_platform_classpath_binding_mismatch'
      end
      selected = classpaths.fetch('invocations').any? do |invocation|
        invocation['platform'] == 'android' && invocation.fetch('library_inputs', []).any? do |library|
          library['role'] == 'classpath' && library['path'] == SELECTED_JAR
        end
      end
      capture = classpaths.fetch('inputs')[SELECTED_JAR]
      jar = capture&.fetch('identity', nil)
      properties = inventory["#{PLATFORM}/source.properties"]
      unless classpaths['schema'] == 1 && selected && capture&.fetch('state', nil) == 'fingerprinted' &&
          jar && jar['kind'] == 'file' && jar.fetch('bytes').is_a?(Integer) && jar['bytes'].between?(1, JAR_LIMIT) &&
          AssessmentPacket::SHA.match?(jar.fetch('sha256')) && AssessmentPacket::SHA.match?(properties)
        raise Failure, 'sdk_platform_missing_selected_jar_or_package_fingerprint'
      end

      { 'state' => 'captured', 'jar' => jar.slice('sha256', 'bytes'), 'source_properties_sha256' => properties,
        'timing' => classpaths['timing'], 'classpath_sha256' => Maintenance.digest(classpaths),
        'command_stability' => retained_command_stability(classpaths, jar),
        'capture_sha256' => refs.slice(prefix + 'compiler-classpaths.json', prefix + 'sdk-inputs.json') }
    end

    def catalog_archive(body)
      # Reject document type declarations before parsing untrusted metadata.
      raise Failure, 'sdk_platform_invalid_catalog' if body.match?(/<!DOCTYPE|<!ENTITY/i)

      document = REXML::Document.new(body)
      matches = document.root.get_elements('remotePackage').select { |entry| entry.attributes['path'] == PACKAGE }
      raise Failure, 'sdk_platform_package_missing_or_ambiguous' unless matches.one?

      package = matches.first
      channel = element(package, 'channelRef').attributes['ref']
      major = element(package, 'revision/major').text
      revision = element(package, 'revision')
      if channel != 'channel-0' || !major&.match?(/\A[1-9][0-9]?\z/) || revision.elements.to_a.map(&:name) != ['major']
        raise Failure, 'sdk_platform_unsupported_revision_or_channel'
      end

      archive = element(package, 'archives/archive/complete')
      filename = element(archive, 'url').text
      size = element(archive, 'size').text
      checksum = element(archive, 'checksum')
      unless filename == format('platform-37.0_r%02d.zip', major.to_i) && size&.match?(/\A[1-9][0-9]{0,7}\z/) &&
          size.to_i <= ARCHIVE_LIMIT && [nil, 'sha1'].include?(checksum.attributes['type']) && checksum.text&.match?(/\A[0-9a-f]{40}\z/)
        raise Failure, 'sdk_platform_invalid_archive_record'
      end
      { 'url' => REPOSITORY + filename, 'bytes' => size.to_i, 'catalog_sha1' => checksum.text,
        'channel' => channel, 'revision' => major.to_i }
    rescue REXML::ParseException, NoMethodError
      raise Failure, 'sdk_platform_invalid_catalog'
    end

    def element(parent, path)
      elements = parent.get_elements(path)
      raise Failure, 'sdk_platform_catalog_field_missing_or_ambiguous' unless elements.one?

      elements.first
    end

    def archive_members(body)
      helper = File.expand_path('../assessment_sdk_platform_archive.py', __dir__)
      stdout, _stderr, status = Open3.capture3('/usr/bin/python3', '-I', helper, ARCHIVE_LIMIT.to_s,
        JAR_LIMIT.to_s, PROPERTIES_LIMIT.to_s, stdin_data: body, binmode: true)
      raise Failure, 'sdk_platform_archive_inspection_failed' unless status.success? && stdout.bytesize <= 4096

      result = JSON.parse(stdout)
      raise Failure, result.fetch('reason') unless result['state'] == 'collected'

      result.fetch('members')
    rescue SystemCallError, JSON::ParserError, KeyError
      raise Failure, 'sdk_platform_archive_inspection_failed'
    end
  end
end
