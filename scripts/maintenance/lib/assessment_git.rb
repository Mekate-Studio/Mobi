# frozen_string_literal: true

require_relative 'core'
require_relative 'assessment_source_formats'
require_relative 'assessment_provider_trace'
require 'rbconfig'

module Maintenance
  # GitHub's compare response caps files and omits large patches. Fetch exact
  # public commit objects without checkout, hooks, global config or credentials.
  # The temporary object store is bounded and removed before native execution.
  module AssessmentGit
    MAX_STORAGE = 512 * 1024 * 1024
    MAX_PATCHES = 16 * 1024 * 1024
    MAX_FILES = 2000
    ASSET = /\.(?:png|jpe?g|gif|webp|ico|woff2?|zip|tgz|jar|klib|a|dylib|pdf)\z/i
    class TransportFailure < Failure
      attr_reader :diagnostic
      def initialize(message, diagnostic)
        @diagnostic = diagnostic
        super(message)
      end
    end
    module_function

    def command(repo, argv, deadline, input_path: nil, output_limit: MAX_PATCHES, file_limit: 268435456)
      remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      raise Failure, 'source_git_deadline' unless remaining.positive?
      log = File.join(repo, 'command.log')
      env = { 'PATH' => '/usr/bin:/bin', 'HOME' => repo, 'LC_ALL' => 'C', 'GIT_CONFIG_GLOBAL' => File::NULL,
        'GIT_CONFIG_NOSYSTEM' => '1', 'GIT_TERMINAL_PROMPT' => '0', 'GIT_ASKPASS' => '/usr/bin/false', 'GIT_LITERAL_PATHSPECS' => '1', 'GIT_NO_LAZY_FETCH' => '1' }
      # Bound each output/pack file as well as the aggregate object store.
      launcher = [File.realpath(RbConfig.ruby), '-e', 'Process.setrlimit(:FSIZE, Integer(ARGV.shift)); exec(*ARGV)', file_limit.to_s, '/usr/bin/git']
      # One-shot stores have no background maintenance lifecycle. All Git work
      # must stay within this command's process group and deadline.
      status = Maintenance.run(launcher + ['-c', 'maintenance.auto=false', '-c', 'gc.auto=0'] + argv, cwd: repo, env: env, log: log, timeout: remaining, stderr_log: File.join(repo, 'command.stderr.log'), input_path: input_path)
      unless status.success?
        diagnostic = File.binread(File.join(repo, 'command.stderr.log'), 8192).to_s.dup.force_encoding(Encoding::UTF_8).scrub
        raise TransportFailure.new('source_git_transport_or_command_failed', diagnostic)
      end
      raise Failure, 'source_git_output_limit' if File.size(log) > output_limit
      objects = File.join(repo, '.git', 'objects')
      size = Dir.glob(File.join(objects, '**', '*')).sum do |path|
        raise Failure, 'symlinked_source_git_object' if File.symlink?(path)
        File.file?(path) ? File.size(path) : 0
      end
      raise Failure, 'source_git_storage_limit' if size > MAX_STORAGE
      File.binread(log)
    end

    # Advertisement only: no objects, checkout, credential helper or redirects.
    # Keep this under the caller's shared evidence budget/deadline.
    def tag_refs(repository, seconds:)
      raise Failure, 'unsupported_tag_repository' unless repository.match?(%r{\A[A-Za-z0-9_-][A-Za-z0-9_.-]*/[A-Za-z0-9_-][A-Za-z0-9_.-]*\z})
      raise Failure, 'tag_inventory_deadline' unless seconds.is_a?(Numeric) && seconds.finite? && seconds.positive? && seconds <= 30
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
      raw = nil; temp = nil
      Dir.mktmpdir('mobi-official-tags-') do |repo|
        temp = repo
        # TMPDIR may be inside another checkout. A fresh explicit Git directory
        # prevents ancestor URL rewrites, headers or hooks from entering transport.
        command(repo, ['init', '--quiet', '--template='], deadline, output_limit: 8 * 1024 * 1024, file_limit: 8 * 1024 * 1024)
        raw = command(repo, ['--git-dir=.git', '-c', 'protocol.allow=never', '-c', 'protocol.https.allow=always',
          '-c', 'http.followRedirects=false', '-c', 'credential.helper=', '-c', 'protocol.version=2',
          'ls-remote', '--tags', "https://github.com/#{repository}.git"], deadline,
          output_limit: 8 * 1024 * 1024, file_limit: 8 * 1024 * 1024)
      end
      raise Failure, 'tag_inventory_cleanup_incomplete' if File.exist?(temp)
      raw
    rescue SystemCallError
      raise Failure, 'tag_inventory_transport_unavailable'
    end

    def read_repository(repo, before, after, deadline:)
      raw = command(repo, ['diff', '--no-ext-diff', '--no-textconv', '--no-renames', '--raw', '--no-abbrev', '-z', before, after, '--'], deadline).split("\0")
      raise Failure, 'source_git_diff_record_mismatch' unless raw.size.even?
      raise Failure, 'source_git_file_limit' if raw.size / 2 > MAX_FILES
      # Fetch missing changed text blobs in one pack. Per-file lazy fetch would
      # multiply provider requests and makes large release intervals impractical.
      local = command(repo, ['cat-file', '--batch-all-objects', '--batch-check=%(objectname)'], deadline).lines.map(&:strip).to_h { |sha| [sha, true] }
      wanted = raw.each_slice(2).flat_map do |metadata, path|
        modes = metadata.split
        next [] if path.match?(ASSET) || modes.take(2).any? { |mode| mode.delete_prefix(':') == '160000' }
        modes[2, 2].reject { |sha| sha == '0' * 40 || local[sha] }
      end.uniq
      unless wanted.empty?
        raise Failure, 'source_git_object_identity_invalid' unless wanted.all? { |sha| sha.match?(/\A[0-9a-f]{40}\z/) }
        input = File.join(repo, 'wanted-objects')
        File.write(input, wanted.join("\n") + "\n")
        command(repo, ['fetch', '--quiet', '--no-tags', '--stdin', 'origin'], deadline, input_path: input)
      end
      bytes = 0
      raw.each_slice(2).map do |metadata, path|
        mode_before, mode_after, sha_before, sha_after, status = metadata.split
        raise Failure, 'source_git_path_unreadable' unless path.force_encoding(Encoding::UTF_8).valid_encoding? && !path.start_with?('/') && !(path.split('/') & %w[. ..]).any?
        binary = path.match?(ASSET) || [mode_before, mode_after].any? { |mode| mode.delete_prefix(':') == '160000' }
        patch = binary ? '' : command(repo, ['diff', '--no-ext-diff', '--no-textconv', '--no-renames', '--no-color', '--unified=3', before, after, '--', path], deadline)
        binary ||= patch.start_with?('Binary files ') || patch.include?("\nBinary files ")
        raise Failure, 'source_git_patch_encoding_unsupported' unless binary || patch.force_encoding(Encoding::UTF_8).valid_encoding?
        bytes += patch.bytesize
        raise Failure, 'source_git_patch_limit' if bytes > MAX_PATCHES
        fact = { 'filename' => path, 'status' => status, 'baseline_blob' => sha_before, 'candidate_blob' => sha_after,
          'baseline_mode' => mode_before.delete_prefix(':'), 'candidate_mode' => mode_after,
          'binary' => binary, 'patch' => patch, 'patch_sha256' => Digest::SHA256.hexdigest(patch) }
        if AssessmentSourceFormats.needs_content?(path) && !binary
          { 'baseline' => sha_before, 'candidate' => sha_after }.each do |phase, sha|
            endpoint = format_endpoint(repo, sha, fact.fetch(phase + '_mode'), deadline: deadline)
            if endpoint['gaps']
              (fact['content_gaps'] ||= []).concat(endpoint['gaps'])
              next
            end
            bytes += endpoint.fetch('content').bytesize
            raise Failure, 'source_git_text_limit' if bytes > MAX_PATCHES
            endpoint.each { |key, value| fact[phase + '_' + key] = value }
          end
        end
        fact
      end
    end

    def format_endpoint(repo, sha, mode, deadline:)
      if sha == '0' * 40 && mode == '000000'
        return { 'content' => '', 'content_sha256' => Digest::SHA256.hexdigest('') }
      end
      return { 'gaps' => ['source_format_regular_file_required'] } unless %w[100644 100755].include?(mode)
      size = Integer(command(repo, ['cat-file', '-s', sha], deadline).strip, 10)
      return { 'gaps' => ['source_format_file_size_limit'] } if size > AssessmentSourceFormats::MAX_BYTES
      body = command(repo, ['cat-file', 'blob', sha], deadline)
      raise Failure, 'source_git_blob_size_changed' unless body.bytesize == size
      text = body.dup.force_encoding(Encoding::UTF_8)
      return { 'gaps' => ['source_format_utf8_required'] } unless text.valid_encoding? && !text.include?("\0")
      { 'content' => text, 'content_sha256' => Digest::SHA256.hexdigest(body) }
    end

    def provider_leads(repo, before, after, files, deadline:)
      service = AssessmentProviderTrace::SERVICE
      suffix = '/src/main/resources/META-INF/services/' + service
      relevant = files.any? { |file| file['filename'].start_with?('compiler-compat/') && file['filename'].end_with?(suffix) }
      return { 'state' => 'not_requested', 'targets' => [], 'gaps' => [] } unless relevant
      trees = { 'baseline' => before, 'candidate' => after }.transform_values do |commit|
        rows = command(repo, ['ls-tree', '-r', '-z', commit, '--', 'compiler-compat'], deadline).split("\0").filter_map do |row|
          metadata, path = row.split("\t", 2)
          next unless path && path.end_with?(suffix)
          mode, type, blob = metadata.split
          raise Failure, 'provider_descriptor_path_invalid' unless path.force_encoding(Encoding::UTF_8).valid_encoding? && !(path.split('/') & %w[. ..]).any?
          raise Failure, 'provider_descriptor_regular_file_required' unless type == 'blob' && %w[100644 100755].include?(mode)
          { 'path' => path, 'mode' => mode, 'blob' => blob, 'commit' => commit }
        end
        raise Failure, 'provider_descriptor_file_limit' if rows.size > 64
        rows
      end
      paths = (files.map { |file| file['filename'] } + trees.values.flatten.map { |row| row['path'] }).uniq
      raise Failure, 'source_git_file_limit' if paths.size > MAX_FILES
      local = command(repo, ['cat-file', '--batch-all-objects', '--batch-check=%(objectname)'], deadline).lines.map(&:strip)
      wanted = trees.values.flatten.map { |row| row['blob'] }.uniq - local
      unless wanted.empty?
        raise Failure, 'source_git_object_identity_invalid' unless wanted.all? { |sha| sha.match?(/\A[0-9a-f]{40}\z/) }
        input = File.join(repo, 'provider-objects')
        File.write(input, wanted.join("\n") + "\n")
        command(repo, ['fetch', '--quiet', '--no-tags', '--stdin', 'origin'], deadline, input_path: input)
      end
      # Related descriptors share the transport's original aggregate text cap.
      bytes = files.sum { |file| %w[patch baseline_content candidate_content].sum { |key| file[key].to_s.bytesize } }
      phases = trees.transform_values do |rows|
        rows.map do |row|
          endpoint = format_endpoint(repo, row.fetch('blob'), row.fetch('mode'), deadline: deadline)
          raise Failure, endpoint['gaps'].first if endpoint['gaps']
          bytes += endpoint.fetch('content').bytesize
          raise Failure, 'source_git_text_limit' if bytes > MAX_PATCHES
          row.merge('content_sha256' => endpoint.fetch('content_sha256'), 'providers' => AssessmentSourceFormats.providers(endpoint.fetch('content')))
        end
      end
      targets = phases.values.flatten.flat_map { |row| row['providers'] }.uniq.sort
      AssessmentProviderTrace.targets!(targets)
      { 'state' => 'collected', 'scope' => 'immutable_source_filter_leads_not_publication_or_execution', 'targets' => targets, 'phases' => phases, 'gaps' => [] }
    rescue Failure, SystemCallError => error
      { 'state' => 'incomplete', 'targets' => [], 'phases' => {}, 'gaps' => [error.is_a?(Failure) ? error.message : 'provider_descriptor_unavailable'] }
    end

    def collect(repository, before, after, seconds: 120)
      raise Failure, 'unsupported_source_repository' unless repository.match?(%r{\A[A-Za-z0-9_-][A-Za-z0-9_.-]*/[A-Za-z0-9_-][A-Za-z0-9_.-]*\z})
      raise Failure, 'source_git_commit_identity_invalid' unless [before, after].all? { |sha| sha.match?(/\A[0-9a-f]{40}\z/) }
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
      files = nil; temp = nil; leads = nil
      Dir.mktmpdir('mobi-official-source-') do |repo|
        temp = repo
        command(repo, ['init', '--quiet'], deadline)
        command(repo, ['remote', 'add', 'origin', "https://github.com/#{repository}.git"], deadline)
        command(repo, ['config', 'remote.origin.promisor', 'true'], deadline)
        command(repo, ['config', 'remote.origin.partialclonefilter', 'blob:none'], deadline)
        [before, after].uniq.each do |sha|
          command(repo, ['-c', 'protocol.file.allow=never', 'fetch', '--quiet', '--filter=blob:none', '--depth=1', '--no-tags', 'origin', sha], deadline)
        end
        files = read_repository(repo, before, after, deadline: deadline)
        leads = provider_leads(repo, before, after, files, deadline: deadline) if repository.downcase == 'zacsweers/metro'
      end
      raise Failure, 'source_git_cleanup_incomplete' if File.exist?(temp)
      { 'state' => 'collected', 'baseline_commit' => before, 'candidate_commit' => after, 'files' => files, 'gaps' => [],
        'source_method' => 'git_endpoint_diff', 'source_downloads_cleaned' => !File.exist?(temp),
        'git_sha256' => Maintenance.file_sha('/usr/bin/git'), 'deriver_sha256' => Maintenance.file_sha(__FILE__), 'provider_filter_leads' => leads }
    rescue Failure, SystemCallError => error
      { 'state' => 'incomplete', 'baseline_commit' => before, 'candidate_commit' => after, 'files' => files || [],
        'gaps' => [error.is_a?(Failure) ? error.message : 'source_git_unavailable'],
        'source_method' => 'git_endpoint_diff', 'source_downloads_cleaned' => temp.nil? || !File.exist?(temp),
        'diagnostic' => error.is_a?(TransportFailure) ? error.diagnostic : nil }
    end
  end
end
