# frozen_string_literal: true

require 'json'
require 'digest'
require 'fileutils'
require 'tmpdir'
require 'open3'
require 'timeout'
require 'time'
require 'pathname'

module Maintenance
  class Failure < StandardError; end

  def self.digest(value)
    Digest::SHA256.hexdigest(JSON.generate(value))
  end

  def self.file_sha(path)
    Digest::SHA256.file(path).hexdigest
  end

  def self.run(argv, cwd:, env:, log:, timeout: 300, stderr_log: nil, input_path: nil)
    File.open(log, 'w') do |output|
      options = { chdir: cwd, unsetenv_others: true, pgroup: true, out: output, err: stderr_log ? [stderr_log, 'w'] : output }
      options[:in] = [input_path, 'r'] if input_path
      pid = Process.spawn(env, *argv, **options)
      Timeout.timeout(timeout) { Process.wait2(pid).last }
    ensure
      if pid
        Process.kill('TERM', -pid) rescue Errno::ESRCH
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
        loop do
          Process.waitpid(pid, Process::WNOHANG) rescue Errno::ECHILD
          begin
            Process.kill(0, -pid)
          rescue Errno::ESRCH
            break
          end
          if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
            Process.kill('KILL', -pid) rescue Errno::ESRCH
            break
          end
          sleep 0.05
        end
        Process.wait(pid) rescue Errno::ECHILD
      end
    end
  rescue Timeout::Error, Interrupt
    raise Failure, 'Command interrupted or timed out; no successful evidence recorded'
  end

  class Source
    attr_reader :root, :files

    def initialize(root)
      @root = File.realpath(root)
      refresh
      @files = manifest
    end

    def refresh
      git_env = { 'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C', 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1', 'GIT_OPTIONAL_LOCKS' => '0' }
      output, _diagnostic, status = Open3.capture3(git_env, '/usr/bin/git', '-C', @root, 'ls-files', '--cached', '--others', '--exclude-standard', '-z', unsetenv_others: true)
      raise Failure, 'Cannot enumerate repository inputs' unless status.success?

      @paths = output.split("\0").uniq.sort
    end

    def manifest
      @paths.each_with_object({}) do |path, result|
        raise Failure, "Invalid source path: #{path.inspect}" if Pathname.new(path).absolute? || path.split('/').include?('..')

        full = File.join(@root, path)
        next unless File.exist?(full) || File.symlink?(full) # Tracked deletion remains absent in both snapshots.
        parts = path.split('/')
        raise Failure, "Source symlink unsupported: #{path.inspect}" if parts.each_index.any? { |i| File.symlink?(File.join(@root, *parts.take(i + 1))) }
        raise Failure, "Non-file source: #{path.inspect}" unless File.file?(full)

        result[path] = { 'sha256' => Maintenance.file_sha(full), 'executable' => (File.stat(full).mode & 0o111) != 0 }
      end
    end

    def verify!
      refresh
      raise Failure, 'Source changed during discovery; rerun' unless manifest == @files
    end

    def git_identity
      env = { 'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C', 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1', 'GIT_OPTIONAL_LOCKS' => '0' }
      head, status = Open3.capture2(env, '/usr/bin/git', '-C', @root, 'rev-parse', '--verify', '--quiet', 'HEAD', unsetenv_others: true)
      raise Failure, 'Cannot inspect source HEAD' unless status.success? || status.exitstatus == 1
      index, status = Open3.capture2(env, '/usr/bin/git', '-C', @root, 'ls-files', '--stage', '-v', '-z', unsetenv_others: true)
      raise Failure, 'Cannot inspect source index' unless status.success?
      { 'head' => head.strip.empty? ? nil : head.strip, 'index_sha256' => Digest::SHA256.hexdigest(index) }
    end

    def copy_to(destination)
      @files.each_key do |path|
        target = File.join(destination, path)
        FileUtils.mkdir_p(File.dirname(target))
        FileUtils.cp(File.join(@root, path), target, preserve: true)
      end
    end

    def verify_copy!(destination, expected: @files)
      paths = Dir.glob(File.join(destination, '**', '*'), File::FNM_DOTMATCH).reject { |path| %w[. ..].include?(File.basename(path)) || File.directory?(path) && !File.symlink?(path) }.map { |path| path.delete_prefix(destination + '/') }.sort
      raise Failure, 'Copied source changed: file set differs' unless paths == expected.keys.sort
      expected.each do |path, identity|
        target = File.join(destination, path)
        unless File.file?(target) && !File.symlink?(target) && Maintenance.file_sha(target) == identity['sha256'] && ((File.stat(target).mode & 0o111) != 0) == identity['executable']
          raise Failure, "Copied source changed: #{path.inspect}"
        end
      end
    end

    def public_identity
      public_files = @files.reject { |path, _| path.include?('/xcuserdata/') }
      { 'sha256' => Maintenance.digest(@files), 'files' => public_files, 'omitted_personal_metadata_paths' => @files.size - public_files.size }
    end
  end
end
