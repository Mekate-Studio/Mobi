# frozen_string_literal: true

require_relative 'assessment_ownership'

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
          raise Failure, 'compiler_input_file_size_limit' if size > MAX_FILE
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

    def analyze(owners, archives)
      capture = owners.fetch('compiler_classpaths')
      raise Failure, 'compiler_classpath_text_limit' if JSON.generate(capture).bytesize > MAX_TEXT
      calls = capture.fetch('invocations'); inputs = capture.fetch('inputs')
      raise Failure, 'compiler_classpath_scope_binding_mismatch' unless calls == owners.fetch('invocations') && capture['settings_sha256'] == owners.fetch('effective_settings_sha256') && capture['traces_sha256'] == owners.fetch('compiler_traces_sha256')
      raise Failure, 'compiler_classpath_reference_limit' if calls.sum { |call| call.fetch('library_inputs').size } > MAX_REFERENCES
      paths = calls.flat_map { |call| call.fetch('library_inputs').map { |input| token!(input.fetch('path')) } }.uniq.sort
      raise Failure, 'compiler_classpath_input_coverage_mismatch' unless paths == inputs.keys.sort && paths.size <= MAX_INPUTS && calls.size <= MAX_CALLS
      raise Failure, 'compiler_classpath_text_limit' if JSON.generate(owners).bytesize > MAX_TEXT
      _scopes, index = AssessmentOwnership.references(owners)
      gaps = calls.flat_map { |call| call.fetch('input_gaps') } + Array(capture['gaps'])
      bytes = 0
      charge = lambda do |row|
        bytes += JSON.generate(row).bytesize
        raise Failure, 'compiler_classpath_output_limit' if bytes > MAX_TEXT
        row
      end
      bindings = inputs.sort.map do |path, input|
        unless input['state'] == 'fingerprinted'
          gaps.concat(input.fetch('gaps')); next charge.call({ 'path' => path, 'state' => 'incomplete' })
        end
        id = input.fetch('identity')
        unless %w[file directory].include?(id['kind']) && id['sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) && id['bytes'].is_a?(Integer) && id['bytes'] >= 0 &&
               (id['kind'] == 'file' || id['digest_format'] == DIRECTORY_FORMAT && id['entries'].is_a?(Integer) && id['entries'] >= 0 && id['entries'] <= MAX_ENTRIES)
          raise Failure, 'invalid_compiler_input_identity'
        end
        if id['kind'] == 'file' && id['bytes'].is_a?(Integer) && id['bytes'].positive?
          binding = AssessmentOwnership.binding(id, index)
          gaps << binding['state'] unless binding['state'] == 'selected_maven_owner_observed'
          charge.call({ 'path' => path, 'identity' => id }.merge(binding))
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
          'archives_with_explicit_input_match' => observations.size,
          'unassigned_archives_with_explicit_input_match' => observations.count { |row| row['observed_resolver_owner_state'] != 'selected_maven_owner_observed' } },
        'gaps' => gaps.uniq.sort, 'selected_classpath_proven' => false, 'adoption_authorized' => false, 'retirement_authorized' => false }
      raise Failure, 'compiler_classpath_output_limit' if JSON.generate(result).bytesize > MAX_TEXT
      result
    rescue Failure, KeyError, TypeError, NoMethodError => error
      { 'state' => 'incomplete', 'gaps' => [error.is_a?(Failure) ? error.message : 'compiler_classpath_capture_unavailable'],
        'bindings' => [], 'archive_observations' => [], 'selected_classpath_proven' => false, 'adoption_authorized' => false }
    end
  end
end
