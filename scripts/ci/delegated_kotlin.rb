# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'tempfile'

module DelegatedKotlin
  VERSION = '9.8.1'
  ARCHIVE = "gradle-#{VERSION}-bin.zip"
  URL = "https://downloads.gradle.org/distributions/#{ARCHIVE}"
  SHA256 = 'dce76f55f8e251a3a1f130eb120f30b3d271de2b76c9b0729d316b5a1b6dc01f'
  SIZE = 151_620_101
  # Toolchain 0.14.1 derives its delegated download key from the URL and
  # downloader schema. Toolchain still extracts the archive and starts Gradle.
  CACHE_KEY = Digest::SHA256.hexdigest(URL + 'V1')[0, 10] + '-' + ARCHIVE
  TOOLCHAIN = /^kotlin_cli_version=0\.14\.1$/
  TOOLCHAIN_SHA = /^kotlin_cli_sha256=39fb5f7e0bd5148a02f5519e88d78752fb04e719ddb086258ff57e94d83c0fcb$/
  LOCK_SECONDS = 190

  module_function

  def run(root, arguments)
    wrapper = File.join(root, 'kotlin')
    text = File.read(wrapper)
    unless text.match?(TOOLCHAIN) && text.match?(TOOLCHAIN_SHA)
      abort 'Review the delegated Gradle pin for this Toolchain distribution'
    end
    override = ENV['KOTLIN_TOOLCHAIN_GRADLE_DISTRIBUTION_URL']
    abort 'The repository pins the delegated Gradle distribution URL' if override && override != URL
    options = arguments.each_index.select do |index|
      arguments[index] == '--shared-cache-dir' || arguments[index].start_with?('--shared-cache-dir=')
    end
    abort 'Provide only one Toolchain shared cache directory' if options.size > 1

    if options.empty?
      cache = File.expand_path(cache_path)
      arguments = ['--shared-cache-dir', cache, *arguments]
    else
      index = options.first
      value = arguments[index].split('=', 2)[1] || arguments[index + 1]
      abort 'Missing Toolchain shared cache directory' if value.to_s.empty? || value.start_with?('--')

      cache = File.expand_path(value)
    end
    gradle_home = prepare_gradle_home(root, ENV['GRADLE_USER_HOME'])
    prepare(cache, seed: ENV['MOBI_GRADLE_DISTRIBUTION_ARCHIVE'])
    exec({ 'GRADLE_USER_HOME' => gradle_home, 'KOTLIN_TOOLCHAIN_GRADLE_DISTRIBUTION_URL' => URL,
      'MOBI_GRADLE_DISTRIBUTION_ARCHIVE' => nil }, wrapper, *arguments)
  end

  # Gradle creates its daemon registry during startup. Establish the boundary
  # first, including when a hosted cache restore created the default home.
  def prepare_gradle_home(root, configured_home)
    root = File.realpath(root)
    managed_homes = [File.join(root, '.gradle-user-home'), File.join(root, 'build/gradle-user-home-clean')]
    path = configured_home.to_s.empty? ? managed_homes.first : File.expand_path(configured_home)
    FileUtils.mkdir_p(path, mode: 0o700)
    File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |directory|
      stat = directory.stat
      raise 'Gradle user home must be a directory owned by the current user' unless stat.directory? && stat.uid == Process.uid

      canonical = File.realpath(path)
      # A caller-supplied path can point outside the checkout. Require its
      # owner to set permissions rather than chmod an arbitrary directory.
      directory.chmod(0o700) if managed_homes.include?(canonical) && (stat.mode & 0o7777) != 0o700
      current = File.lstat(canonical)
      unless [current.dev, current.ino] == [stat.dev, stat.ino] && (current.mode & 0o7777) == 0o700
        raise 'Gradle user home must be an owner-only directory (mode 0700)'
      end

      canonical
    end
  end

  def cache_path
    home = ENV.fetch('KOTLIN_CLI_USER_HOME') { ENV.fetch('HOME') }
    if RUBY_PLATFORM.include?('darwin')
      File.join(home, 'Library/Caches/JetBrains/Kotlin')
    else
      File.join(ENV.fetch('XDG_CACHE_HOME', File.join(home, '.cache')), 'JetBrains/Kotlin')
    end
  end

  def prepare(cache, seed:)
    dir = File.join(cache, 'download.cache')
    FileUtils.mkdir_p(dir, mode: 0o700)
    raise 'Unsafe delegated Gradle cache directory' if File.symlink?(cache) || File.symlink?(dir)

    target = File.join(dir, CACHE_KEY)
    File.open(target + '.mobi.lock', File::WRONLY | File::CREAT | File::NOFOLLOW, 0o600) do |lock|
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + LOCK_SECONDS
      until lock.flock(File::LOCK_EX | File::LOCK_NB)
        raise 'Timed out preparing the delegated Gradle archive' if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep 0.1
      end
      if File.exist?(target) || File.symlink?(target)
        verify!(target)
        return
      end

      Tempfile.create([ARCHIVE, '.partial'], dir) do |stage|
        if seed
          # Bound the copy even when the supplied path has the wrong content.
          File.open(seed, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |input|
            raise 'Invalid delegated Gradle seed' unless input.stat.file? && input.stat.size == SIZE

            IO.copy_stream(input, stage, SIZE + 1)
          end
          stage.flush
        else
          download!(stage.path)
        end
        verify!(stage.path)
        File.chmod(0o400, stage.path)
        File.rename(stage.path, target)
      end
    end
  end

  def verify!(path)
    File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
      before = file.stat
      raise 'Delegated Gradle archive size differs from the pin' unless before.file? && before.size == SIZE

      sha = Digest::SHA256.new
      remaining = SIZE
      while remaining.positive? && (chunk = file.read([remaining, 1024 * 1024].min))
        sha.update(chunk)
        remaining -= chunk.bytesize
      end
      after = file.stat
      unless remaining.zero? && file.read(1).nil? && sha.hexdigest == SHA256 &&
             [before.size, before.mtime, before.ctime] == [after.size, after.mtime, after.ctime]
        raise 'Delegated Gradle archive SHA-256 differs from the pin'
      end
    end
  end

  def download!(destination)
    env = { 'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C' }
    unless system(env, '/usr/bin/curl', '--disable', '--fail', '--silent', '--show-error', '--location',
      '--proto', '=https', '--proto-redir', '=https', '--max-redirs', '2', '--connect-timeout', '10',
      '--max-time', '180', '--max-filesize', SIZE.to_s, '--output', destination, URL, unsetenv_others: true)
      raise 'Could not download the pinned delegated Gradle archive'
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    DelegatedKotlin.run(File.expand_path('../..', __dir__), ARGV)
  rescue SystemCallError, RuntimeError => e
    abort e.message
  end
end
