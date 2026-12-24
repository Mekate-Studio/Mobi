# frozen_string_literal: true

require_relative 'assessment_ownership'
require_relative 'assessment_android_outputs'
require_relative 'assessment_android_sdk_platform'
require_relative 'assessment_android_resource_jar'
require_relative 'assessment_local_klibs'

module Maintenance
  module AssessmentClasspaths
    MAX_TEXT = 32 * 1024 * 1024
    MAX_CALLS = 2048
    MAX_REFERENCES = 8192
    MAX_INPUTS = 1024
    MAX_FILE = 256 * 1024 * 1024
    MAX_BYTES = 512 * 1024 * 1024
    MAX_ENTRIES = 20_000
    DIRECTORY_FORMAT = 'sorted_relative_files_sha256_executable_v1'
    OPTIONS = { '-classpath' => ['classpath', ':'], '-cp' => ['classpath', ':'],
      '-library' => ['library', nil], '-l' => ['library', nil], '-native-library' => ['native_bitcode', nil],
      '-nativelibrary' => ['native_bitcode', nil], '-nl' => ['native_bitcode', nil],
      '-Xfriend-paths' => ['friend', 'single'], '-friend-modules' => ['friend', 'single'],
      '-Xinclude' => ['include', 'single'], '-Xrefines-paths' => ['refines', 'single'] }.freeze
    CONTROLS = %w[-jdk-home -Xauto-cache-from -Xauto-cache-dir -Xic-cache-dir].freeze
    ANDROID_RESOURCE_BUILD = '_android-app_prepareAndroidDebug'
    ANDROID_RESOURCE_TASK = ':android-app:generateDebugRFile'
    ANDROID_RESOURCE_JAR = "{work}/build/tasks/#{ANDROID_RESOURCE_BUILD}/gradle-project/" \
      'build/_android-app/intermediates/compile_r_class_jar/debug/generateDebugRFile/R.jar'
    module_function

    def token!(path)
      unless path.is_a?(String) && path.bytesize <= 4096 && path.match?(%r{\A\{(?:work|cache|home|sdk)\}/[^\x00\r\n]+\z}) &&
             (path.split('/') & ['', '.', '..']).empty?
        raise Failure, 'compiler_input_unbound_or_unsafe_path'
      end
      path
    end

    def platform(call, settings)
      declarations = settings.fetch(call.fetch('module')).keys.flat_map do |key|
        raise Failure, 'unsupported_compiler_settings_scope' unless key.match?(/\Asettings@[A-Za-z0-9+]+\z/)
        key.delete_prefix('settings@').split('+')
      end.uniq
      if call['producer'] == 'konanc'
        raise Failure, 'native_compiler_settings_target_mismatch' unless declarations.include?(call['platform'])
        return call['platform']
      end
      raise Failure, 'unsupported_jvm_compiler_settings_platform' unless (declarations - %w[android jvm iosArm64 iosSimulatorArm64]).empty?
      candidates = declarations & %w[android jvm]
      raise Failure, 'ambiguous_or_unsupported_jvm_compiler_scope' unless candidates.size == 1
      candidates.first
    end

    def extract(traces, settings, compiler_version:)
      raise Failure, 'compiler_classpath_text_limit' if JSON.generate([traces, settings]).bytesize > MAX_TEXT
      calls = BuildInputs.invocations(traces, compiler_version: compiler_version, include_arguments: true)
      raise Failure, 'compiler_classpath_call_limit' if calls.size > MAX_CALLS
      references = 0
      calls.map do |call|
        args = call.fetch('arguments'); gaps = []; inputs = []; errors = []; controls = []; classpaths = 0
        begin
          target = platform(call, settings)
        rescue Failure, KeyError, NoMethodError => error
          target = 'unclassified'; gaps << (error.is_a?(Failure) ? error.message : 'compiler_settings_scope_unavailable')
        end
        index = 0
        while index < args.size
          argument = args[index]; key, value = argument.split('=', 2)
          if argument.start_with?('@')
            gaps << 'compiler_argfile_not_interpreted'
          elsif OPTIONS.key?(key) || CONTROLS.include?(key)
            position = index
            unless value
              index += 1; value = args[index]
            end
            if !value || value.empty? || value.start_with?('-')
              gaps << 'compiler_input_option_value_missing'
            elsif CONTROLS.include?(key)
              # Controls can affect implicit inputs. Never scan a whole JDK or
              # cache root and pretend every contained file was selected.
              controls << { 'option' => key, 'argument_index' => position, 'value_sha256' => Digest::SHA256.hexdigest(value) }
            else
              role, separator = OPTIONS.fetch(key)
              classpaths += 1 if role == 'classpath'
              gaps << 'repeated_classpath_option_ambiguous' if classpaths > 1
              native_option = %w[library native_bitcode include refines].include?(role) || key == '-friend-modules'
              gaps << 'compiler_input_option_target_mismatch' if native_option && call['producer'] != 'konanc' || (role == 'classpath' || key == '-Xfriend-paths') && call['producer'] == 'konanc'
              if separator == 'single' && value.match?(/[:,;]/)
                gaps << 'unsupported_compiler_input_list'
              else
                paths = separator == ':' ? value.split(':', -1) : [value]
                paths.each_with_index do |path, offset|
                  references += 1
                  raise Failure, 'compiler_classpath_reference_limit' if references > MAX_REFERENCES
                  begin
                    token!(path)
                    inputs << { 'role' => role, 'option' => key, 'argument_index' => position, 'element_index' => offset, 'path' => path }
                  rescue Failure => error
                    gaps << error.message
                    errors << { 'role' => role, 'option' => key, 'argument_index' => position, 'element_index' => offset,
                      'path_sha256' => Digest::SHA256.hexdigest(path), 'gap' => error.message }
                  end
                end
              end
            end
          elsif key.start_with?('-') && key.match?(/classpath|libraries|library|friend|include|refines/) && key != '-Xfragment-refines'
            gaps << 'unsupported_compiler_input_option'
          end
          index += 1
        end
        call.reject { |key, _| key == 'arguments' }.merge('platform' => target, 'library_inputs' => inputs,
          'input_errors' => errors, 'input_controls' => controls, 'input_gaps' => gaps.uniq.sort)
      end
    end

    def safe_path(path, roots)
      token!(path); token, relative = path.split('/', 2)
      base = File.realpath(roots.fetch(token))
      raise Failure, 'compiler_input_root_symlink' if File.symlink?(roots.fetch(token))
      current = base
      relative.split('/').each do |part|
        current = File.join(current, part)
        raise Failure, 'compiler_input_symlink' if File.symlink?(current)
      end
      raise Failure, 'compiler_input_escape' unless File.realpath(current).start_with?(base + '/')
      current
    end

    def signature(path)
      stat = File.lstat(path)
      [stat.dev, stat.ino, stat.mode, stat.size, stat.mtime.to_r, stat.ctime.to_r]
    end

    def fingerprint(path, roots, budget)
      full = safe_path(path, roots); seen = {}; records = []; bytes = 0
      tick = lambda do
        raise Failure, 'compiler_input_capture_deadline' if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= budget.fetch('deadline')
      end
      visit = lambda do |file, relative, depth|
        tick.call
        raise Failure, 'compiler_input_tree_depth_limit' if depth > 64
        raise Failure, 'compiler_input_escape' unless safe_path(relative.empty? ? path : path + '/' + relative, roots) == file
        raise Failure, 'compiler_input_symlink' if File.symlink?(file)
        budget['entries'] += 1
        raise Failure, 'compiler_input_entry_limit' if budget['entries'] > MAX_ENTRIES
        seen[file] = signature(file)
        if File.directory?(file)
          Dir.each_child(file) { |name| visit.call(File.join(file, name), relative.empty? ? name : relative + '/' + name, depth + 1) }
        elsif File.file?(file)
          size = File.size(file)
          raise Failure, 'compiler_input_file_size_limit' if size > budget.fetch('max_file', MAX_FILE)
          raise Failure, 'compiler_input_byte_limit' if budget['bytes'] + size > MAX_BYTES
          budget['bytes'] += size; bytes += size
          sha = Digest::SHA256.new
          File.open(file, 'rb') do |stream|
            remaining = size
            while remaining.positive?
              tick.call; chunk = stream.read([1024 * 1024, remaining].min)
              raise Failure, 'compiler_input_changed' unless chunk
              sha.update(chunk); remaining -= chunk.bytesize
            end
          end
          raise Failure, 'compiler_input_changed' unless signature(file) == seen[file]
          records << { 'path' => relative, 'sha256' => sha.hexdigest, 'executable' => File.executable?(file) }
        else
          raise Failure, 'compiler_input_special_file'
        end
      end
      visit.call(full, '', 0)
      tick.call
      raise Failure, 'compiler_input_changed' unless safe_path(path, roots) == full && seen.all? { |file, identity| signature(file) == identity }
      (budget['checks'] ||= {}).merge!(seen) { |_file, original, _later| original }
      identity = if File.file?(full)
                   { 'kind' => 'file', 'sha256' => records.fetch(0).fetch('sha256'), 'bytes' => bytes }
                 else
                   { 'kind' => 'directory', 'sha256' => Maintenance.digest(records.sort_by { |record| record['path'] }),
                     'bytes' => bytes, 'entries' => records.size, 'digest_format' => DIRECTORY_FORMAT }
                 end
      { 'state' => 'fingerprinted', 'identity' => identity }
    rescue Failure, KeyError, SystemCallError => error
      { 'state' => 'incomplete', 'gaps' => [error.is_a?(Failure) ? error.message : 'compiler_input_missing_or_unreadable'] }
    end

    def capture(traces, settings, roots, compiler_version:, seconds: 30)
      budget = { 'deadline' => Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds, 'bytes' => 0, 'entries' => 0 }
      calls = extract(traces, settings, compiler_version: compiler_version)
      paths = calls.flat_map { |call| call['library_inputs'].map { |input| input['path'] } }.uniq.sort
      raise Failure, 'compiler_classpath_input_limit' if paths.size > MAX_INPUTS
      inputs = paths.to_h { |path| [path, fingerprint(path, roots, budget)] }
      # Inputs may share output trees. Check the completed capture too, so a
      # later hash cannot hide mutation of an earlier input.
      stable = begin
        budget.fetch('checks', {}).all? { |file, identity| signature(file) == identity } &&
          inputs.all? { |path, input| input['state'] != 'fingerprinted' || safe_path(path, roots) }
      rescue Failure, SystemCallError
        false
      end
      inputs.transform_values! { |_input| { 'state' => 'incomplete', 'gaps' => ['compiler_input_changed'] } } unless stable
      result = { 'schema' => 1, 'invocations' => calls, 'inputs' => inputs, 'traces_sha256' => Maintenance.digest(traces),
        'settings_sha256' => Maintenance.digest(settings), 'timing' => 'post_build_not_compile_time_read_trace' }
      raise Failure, 'compiler_classpath_output_limit' if JSON.generate(result).bytesize > MAX_TEXT
      result
    rescue Failure => error
      { 'schema' => 1, 'state' => 'incomplete', 'gaps' => [error.message], 'invocations' => [], 'inputs' => {} }
    end

    def retained(traces, settings, fingerprints, compiler_version:)
      raise Failure, 'compiler_classpath_text_limit' if JSON.generate(fingerprints).bytesize > MAX_TEXT
      calls = extract(traces, settings, compiler_version: compiler_version)
      paths = calls.flat_map { |call| call['library_inputs'].map { |input| input['path'] } }.uniq.sort
      raise Failure, 'compiler_classpath_input_limit' if paths.size > MAX_INPUTS
      inputs = paths.to_h do |path|
        match = path.match(%r{\A\{(cache|home)\}/(.+)\z})
        identity = match ? fingerprints.dig(match[1], match[2]) : nil
        # The old inventory records files only. Never fabricate a directory
        # digest or rebuild cleaned outputs from their path/name.
        row = if identity.is_a?(Hash) && (identity.keys - %w[sha256 bytes]).empty? && identity['sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) && identity['bytes'].is_a?(Integer) && identity['bytes'] >= 0
                { 'state' => 'fingerprinted', 'identity' => identity.merge('kind' => 'file') }
              else
                { 'state' => 'incomplete', 'gaps' => ['compiler_input_fingerprint_not_retained'] }
              end
        [path, row]
      end
      result = { 'schema' => 1, 'invocations' => calls, 'inputs' => inputs, 'traces_sha256' => Maintenance.digest(traces),
        'settings_sha256' => Maintenance.digest(settings), 'fingerprints_sha256' => Maintenance.digest(fingerprints),
        'timing' => 'retained_downloaded_file_fingerprints_not_live_capture' }
      raise Failure, 'compiler_classpath_output_limit' if JSON.generate(result).bytesize > MAX_TEXT
      result
    end

    def local_klib_path?(path)
      path.start_with?('{work}/build/tasks/') && path.end_with?('.klib')
    end

    def native_option_values(args, names)
      args.each_with_index.filter_map do |argument, index|
        key, value = argument.split('=', 2)
        (value || args.fetch(index + 1, '')) if names.include?(key)
      end
    end

    def timed_native_call?(call)
      call['producer'] == 'konanc' && call['trace_id'].to_s.match?(/\A(?!0{32}\z)[0-9a-f]{32}\z/) &&
        call['span_id'].to_s.match?(/\A(?!0{16}\z)[0-9a-f]{16}\z/) &&
        %w[span_start_ns span_end_ns].all? { |key| call[key].to_s.match?(/\A[1-9]\d{0,19}\z/) } &&
        call['span_start_ns'].to_i < call['span_end_ns'].to_i
    end

    def local_klib_producers(owners, capture, traces)
      settings = owners.fetch('effective_settings')
      version = owners.fetch('compiler_version')
      unless capture['traces_sha256'] == Maintenance.digest(traces) && capture['settings_sha256'] == Maintenance.digest(settings) &&
             capture['timing'] == 'post_build_not_compile_time_read_trace' &&
             capture['invocations'] == extract(traces, settings, compiler_version: version)
        raise Failure, 'local_klib_trace_binding_mismatch'
      end
      calls = BuildInputs.invocations(traces, compiler_version: version, include_arguments: true, include_timing: true)
      by_span = calls.group_by { |call| call.fetch('span_id') }
      normalized = capture.fetch('invocations').group_by { |call| call.fetch('span_id') }
      outputs = Hash.new { |hash, key| hash[key] = [] }
      calls.select { |call| call['producer'] == 'konanc' }.each do |call|
        args = call.fetch('arguments')
        paths = native_option_values(args, %w[-o -output])
        produces_library = native_option_values(args, %w[-p -produce]) == ['library']
        # Retain competing declarations even if that invocation cannot qualify
        # as a library producer on its own.
        paths.uniq.select { |path| local_klib_path?(path) }.each do |path|
          outputs[path] << [call, produces_library && paths.size == 1 && args.none? { |arg| arg.start_with?('@') }]
        end
      end
      consumers = Hash.new { |hash, key| hash[key] = [] }
      capture.fetch('invocations').each do |call|
        call.fetch('library_inputs').each do |input|
          path = input.fetch('path')
          consumers[path] << [call, input['role']] if local_klib_path?(path)
        end
      end
      consumers.each_with_object({}) do |(path, selections), observed|
        declarations = outputs[path]
        next unless declarations.size == 1
        producer, library = declarations.first
        span = producer.fetch('span_id')
        producer_rows = normalized.fetch(span)
        next unless library && timed_native_call?(producer) && by_span[span].size == 1 && producer_rows.size == 1 &&
          producer_rows.first['platform'] == producer['platform'] && producer_rows.first.fetch('input_gaps').empty?
        next unless selections.all? do |selected, role|
          raw = by_span.fetch(selected.fetch('span_id'))
          raw.size == 1 && timed_native_call?(raw.first) && raw.first['trace_id'] == producer['trace_id'] &&
            selected['platform'] == producer['platform'] && selected.fetch('input_gaps').empty? &&
            %w[library friend include refines].include?(role) &&
            raw.first['span_start_ns'].to_i >= producer['span_end_ns'].to_i
        end

        observed[path] = producer.slice('module', 'platform', 'version', 'trace_id', 'span_id', 'arguments_sha256', 'span_end_ns').merge(
          'consumer_span_ids' => selections.map { |call, _role| call.fetch('span_id') }.uniq.sort)
      end
    end

    def android_resource_producer(owners, calls, identity)
      prepare = owners.fetch('delegated_graphs').select { |packet| packet.dig('data', 'generated_task') == ANDROID_RESOURCE_BUILD }
      return unless prepare.size == 1
      packet = prepare.first
      data = packet.fetch('data')
      output = data['generated_resource_jar']
      return unless packet['raw_sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) && output.is_a?(Hash) &&
        output.values_at('state', 'task', 'path', 'identity') == ['observed', ANDROID_RESOURCE_TASK, ANDROID_RESOURCE_JAR, identity] &&
        identity.fetch('bytes') <= 8 * 1024 * 1024

      selections = calls.filter_map do |call|
        refs = call.fetch('library_inputs').select { |input| input['path'] == ANDROID_RESOURCE_JAR }
        [call, refs] unless refs.empty?
      end
      return if selections.empty? || selections.any? do |call, refs|
        call.values_at('producer', 'module', 'platform', 'input_gaps') != ['kotlin-compilation', 'android-app', 'android', []] ||
          refs.any? { |input| input['role'] != 'classpath' }
      end

      data.slice('generated_task', 'gradle').merge('task' => ANDROID_RESOURCE_TASK, 'receipt_sha256' => Maintenance.digest(data),
        'consumer_span_ids' => selections.map { |call, _refs| call.fetch('span_id') }.uniq.sort)
    end

    def analyze(owners, archives, traces: nil)
      capture = owners.fetch('compiler_classpaths')
      raise Failure, 'compiler_classpath_text_limit' if JSON.generate(capture).bytesize > MAX_TEXT
      calls = capture.fetch('invocations'); inputs = capture.fetch('inputs')
      raise Failure, 'compiler_classpath_scope_binding_mismatch' unless calls == owners.fetch('invocations') && capture['settings_sha256'] == owners.fetch('effective_settings_sha256') && capture['traces_sha256'] == owners.fetch('compiler_traces_sha256')
      raise Failure, 'compiler_classpath_reference_limit' if calls.sum { |call| call.fetch('library_inputs').size } > MAX_REFERENCES
      paths = calls.flat_map { |call| call.fetch('library_inputs').map { |input| token!(input.fetch('path')) } }.uniq.sort
      raise Failure, 'compiler_classpath_input_coverage_mismatch' unless paths == inputs.keys.sort && paths.size <= MAX_INPUTS && calls.size <= MAX_CALLS
      raise Failure, 'compiler_classpath_text_limit' if JSON.generate(owners).bytesize > MAX_TEXT
      _scopes, index = AssessmentOwnership.references(owners)
      local = traces ? local_klib_producers(owners, capture, traces) : {}
      klib_snapshots = traces ? AssessmentLocalKlibs.compiler_snapshots(capture, traces, local, owners.fetch('compiler_version')) : {}
      android_outputs = traces ? AssessmentAndroidOutputs.producers(calls, traces) : {}
      android_snapshots = traces ? AssessmentAndroidOutputs.compiler_snapshots(capture, traces, android_outputs) : {}
      gaps = calls.flat_map { |call| call.fetch('input_gaps') } + Array(capture['gaps'])
      bytes = 0
      charge = lambda do |row|
        bytes += JSON.generate(row).bytesize
        raise Failure, 'compiler_classpath_output_limit' if bytes > MAX_TEXT
        row
      end
      bindings = inputs.sort.map do |path, input|
        gaps << 'local_klib_compile_time_bytes_unproven' if local_klib_path?(path) && !klib_snapshots.key?(path)
        unless input['state'] == 'fingerprinted'
          gaps.concat(input.fetch('gaps')); next charge.call({ 'path' => path, 'state' => 'incomplete' })
        end
        id = input.fetch('identity')
        unless %w[file directory].include?(id['kind']) && id['sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) && id['bytes'].is_a?(Integer) && id['bytes'] >= 0 &&
               (id['kind'] == 'file' || id['digest_format'] == DIRECTORY_FORMAT && id['entries'].is_a?(Integer) && id['entries'] >= 0 && id['entries'] <= MAX_ENTRIES)
          raise Failure, 'invalid_compiler_input_identity'
        end
        if id['kind'] == 'file' && id['bytes'].is_a?(Integer) && id['bytes'].positive?
          resource = traces && path == ANDROID_RESOURCE_JAR && android_resource_producer(owners, calls, id)
          if resource
            read = AssessmentAndroidResourceJar.compiler_read(capture, traces, id, resource)
            gaps << 'android_resource_jar_compile_time_bytes_unproven' unless read
            resource = resource.merge('compiler_read' => read) if read
            charge.call({ 'path' => path, 'identity' => id, 'state' => 'selected_android_resource_task_output_observed', 'producer' => resource })
          elsif local.key?(path)
            producer = local.fetch(path)
            producer = producer.merge('compiler_input_snapshots' => klib_snapshots.fetch(path)) if klib_snapshots.key?(path)
            charge.call({ 'path' => path, 'identity' => id, 'state' => 'selected_local_klib_producer_observed', 'producer' => producer })
          elsif AssessmentAndroidSDKPlatform.selected_compiler_input?(path, calls)
            binding = { 'path' => path, 'identity' => id, 'state' => AssessmentAndroidSDKPlatform::SELECTED_INPUT }
            sdk_reads = traces && AssessmentAndroidSDKPlatform.compiler_reads(capture, traces, id)
            binding['compiler_reads'] = sdk_reads if sdk_reads
            charge.call(binding)
          else
            binding = AssessmentOwnership.binding(id, index)
            gaps << binding['state'] unless binding['state'] == 'selected_maven_owner_observed'
            charge.call({ 'path' => path, 'identity' => id }.merge(binding))
          end
        elsif id['kind'] == 'directory' && id['entries'].positive? && id['bytes'].positive? && android_outputs.key?(path)
          producer = android_outputs.fetch(path)
          snapshot = android_snapshots[path]
          gaps << 'android_output_directory_compile_time_bytes_unproven' unless snapshot
          producer = producer.merge('compiler_input_snapshots' => snapshot) if snapshot
          charge.call({ 'path' => path, 'identity' => id, 'state' => 'selected_android_output_directory_producer_observed',
            'producer' => producer })
        else
          gaps << 'compiler_directory_or_empty_input_owner_unproven'
          charge.call({ 'path' => path, 'identity' => id, 'state' => 'owner_unproven' })
        end
      end
      selected = bindings.select { |row| row.dig('identity', 'kind') == 'file' }.group_by { |row| row['identity'].values_at('sha256', 'bytes') }
      observations = archives.filter_map do |archive|
        matches = selected[archive.fetch('identity').values_at('sha256', 'bytes')]
        claims = Array(archive['metadata']).map { |metadata| metadata.fetch('component').merge('kind' => 'maven') }
        owner_state = AssessmentOwnership.binding(archive.fetch('identity'), index, claims: claims)['state'] if matches
        gaps << owner_state if owner_state && owner_state != 'selected_maven_owner_observed'
        charge.call(archive.slice('scope', 'path', 'identity').merge('compiler_input_paths' => matches.map { |row| row['path'] },
          'observed_resolver_owner_state' => owner_state)) if matches
      end
      gaps << 'implicit_compiler_inputs_not_enumerated'
      result = { 'state' => 'incomplete', 'capture_sha256' => Maintenance.digest(capture), 'bindings' => bindings, 'archive_observations' => observations,
        'coverage' => { 'invocations' => calls.size, 'platforms' => calls.group_by { |call| call['platform'] }.transform_values(&:size),
          'explicit_inputs' => inputs.size, 'fingerprinted_inputs' => bindings.count { |row| row['identity'] },
          'unbound_argument_paths' => calls.sum { |call| Array(call['input_errors']).size },
          'inputs_with_observed_owner' => bindings.count { |row| row['state'] == 'selected_maven_owner_observed' },
          'local_klib_producer_observations' => bindings.count { |row| row['state'] == 'selected_local_klib_producer_observed' },
          'android_resource_task_observations' => bindings.count { |row| row['state'] == 'selected_android_resource_task_output_observed' },
          'android_output_directory_producer_observations' => bindings.count { |row| row['state'] == 'selected_android_output_directory_producer_observed' },
          'archives_with_explicit_input_match' => observations.size,
          'unassigned_archives_with_explicit_input_match' => observations.count { |row| row['observed_resolver_owner_state'] != 'selected_maven_owner_observed' } },
        'gaps' => gaps.uniq.sort, 'selected_classpath_proven' => false, 'adoption_authorized' => false, 'retirement_authorized' => false }
      raise Failure, 'compiler_classpath_output_limit' if JSON.generate(result).bytesize > MAX_TEXT
      result
    rescue Failure, KeyError, TypeError, NoMethodError => error
      { 'state' => 'incomplete', 'gaps' => [error.is_a?(Failure) ? error.message : 'compiler_classpath_capture_unavailable'],
        'bindings' => [], 'archive_observations' => [], 'selected_classpath_proven' => false, 'adoption_authorized' => false }
    end

    def published_closure(requirements, libraries, plugins, observations, disabled_jvm_defaults)
      expected = requirements.fetch('invocations', [])
      explicit = expected.flat_map { |call| call.fetch('library_inputs').map { |input| input.fetch('path') } }.uniq.sort
      proven = libraries.fetch('bindings', []).select do |row|
        case row['state']
        when 'selected_local_klib_producer_observed', 'selected_android_output_directory_producer_observed'
          !row.dig('producer', 'compiler_input_snapshots').nil?
        when 'selected_android_resource_task_output_observed'
          !row.dig('producer', 'compiler_read').nil?
        when AssessmentAndroidSDKPlatform::BOUND_INPUT
          !row['publisher_reference'].nil? && !libraries.fetch('gaps').include?(AssessmentAndroidSDKPlatform::TIMING_GAP)
        else
          row['verified'] == true
        end
      end.map { |row| row.fetch('path') }.uniq.sort
      jvm, native = expected.partition { |call| call['producer'] == 'kotlin-compilation' }
      jvm_spans = jvm.map { |call| call['span_id'] }.sort
      native_spans = native.map { |call| call['span_id'] }.sort
      jvm_proof = libraries.fetch(AssessmentJvmCompilerJar::PROOF, {})
      native_proof = observations.fetch(AssessmentSimulatorStdlib::BUNDLED_PROOF, {})
      explicit_complete = explicit.any? && (explicit - proven).empty? && libraries['capture_sha256'] == requirements['capture_sha256']
      implicit_complete = jvm_spans.any? && native_spans.any? && jvm_spans == disabled_jvm_defaults &&
        jvm_proof['state'] == AssessmentJvmCompilerJar::MATCHED && jvm_spans == jvm_proof.fetch('bindings').map { |row| row['span_id'] }.sort &&
        native_proof['state'] == 'complete' && native_spans == native_proof.fetch('bindings').map { |row| row['span_id'] }.sort &&
        observations.dig(AssessmentNativeRuntimeJdk::PROOF, 'state') == AssessmentNativeRuntimeJdk::MATCHED &&
        observations.dig('simulator_test_stdlib', 'state') == 'test_link_stdlib_bytes_matched' &&
        observations.dig('simulator_test_platform_klibs', 'state') == 'test_link_platform_klib_bytes_matched' &&
        observations.dig(AssessmentSwiftExporterRuntimeJdk::PROOF, 'state') == AssessmentSwiftExporterRuntimeJdk::MATCHED &&
        libraries.dig(AssessmentSwiftExporterRuntime::PROOF, 'state') == 'matched'

      { 'state' => explicit_complete && implicit_complete && plugins['state'] == 'complete' ? 'complete' : 'incomplete',
        'explicit_paths' => explicit.size, 'unverified_paths' => explicit - proven, 'implicit_inputs_matched' => implicit_complete,
        'jvm_spans' => jvm_spans.size, 'native_spans' => native_spans.size, 'observed_native_bundled_spans' => Array(native_proof['bindings']).size }
    end

    def jvm_spans_without_default_libraries(capture, traces, version)
      return [] unless traces && capture['traces_sha256'] == Maintenance.digest(traces)

      # For these publisher-bound compiler versions, -no-stdlib disables both JVM stdlib and reflection defaults.
      BuildInputs.invocations(traces, compiler_version: version, include_arguments: true).filter_map do |call|
        call['span_id'] if call['producer'] == 'kotlin-compilation' && call.fetch('arguments').include?('-no-stdlib')
      end.sort
    rescue Failure, KeyError, TypeError
      []
    end
  end
end
