# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'
require 'yaml'
require_relative 'delegated_kotlin'

module ColdCacheTest
  ROOT = File.expand_path('../..', __dir__)

  def self.assert(value, message)
    raise message unless value
  end

  def self.with_project
    Dir.mktmpdir('mobi-cold-') do |temp|
      project = File.join(temp, 'project with spaces')
      FileUtils.mkdir_p(File.join(project, 'scripts'))
      FileUtils.cp_r(File.join(ROOT, 'scripts/ci'), File.join(project, 'scripts'))
      FileUtils.mkdir_p(File.join(project, 'ios-app/tests'))
      FileUtils.cp_r(File.join(ROOT, 'ios-app/module.xcodeproj'), File.join(project, 'ios-app'))
      FileUtils.cp_r(File.join(ROOT, 'ios-app/tests/Plans'), File.join(project, 'ios-app/tests'))
      env = { 'PATH' => '/usr/bin:/bin:/usr/sbin:/sbin', 'HOME' => temp, 'LANG' => 'en_US.UTF-8' }
      yield project, env
    end
  end

  with_project do |project, env|
    stale = File.join(project, '.kotlin-cache/previous.zip')
    FileUtils.mkdir_p(File.dirname(stale)); File.write(stale, 'keep this input')
    output, status = Open3.capture2e(env, '/bin/bash', File.join(project, 'scripts/ci/cold_cache_preflight.sh'), unsetenv_others: true)
    assert(!status.success? && output.include?('.kotlin-cache'), "Existing dependency cache accepted: #{output}")
    assert(File.read(stale) == 'keep this input', 'Preflight removed an existing cache')
  end
  with_project do |project, env|
    output, status = Open3.capture2e(env, '/bin/bash', File.join(project, 'scripts/ci/cold_cache_preflight.sh'), chdir: '/', unsetenv_others: true)
    assert(status.success?, "Fresh checkout refused: #{output}")
    assert(File.read(File.join(project, 'build/logs/cold-cache/preflight.log')).include?('Verified absent before setup: build'), 'Missing startup receipt')
  end
  with_project do |project, env|
    File.write(File.join(project, 'kotlin'), "#!/bin/bash\nexit 0\n"); FileUtils.chmod(0o755, File.join(project, 'kotlin'))
    inherited = File.join(project, 'inherited-cache')
    settings = env.merge('CI_PROJECT_DIR' => project, 'MOBI_VALIDATION' => '1', 'MOBI_COLD_VALIDATION' => '1',
                         'KOTLIN_CLI_BOOTSTRAP_CACHE_DIR' => inherited, 'KOTLIN_CLI_USER_HOME' => inherited, 'GRADLE_USER_HOME' => inherited, 'KONAN_DATA_DIR' => inherited)
    script = 'source "$1"; ci_prepare_workspace; printf "CACHES:%s\\n" "$KOTLIN_CLI_BOOTSTRAP_CACHE_DIR" "$KOTLIN_CLI_USER_HOME" "$GRADLE_USER_HOME" "$KONAN_DATA_DIR"'
    output, status = Open3.capture2e(settings, '/bin/bash', '-c', script, '_', File.join(project, 'scripts/ci/lib/common.sh'), unsetenv_others: true)
    assert(status.success?, "Cold workspace preparation failed: #{output}")
    %w[.kotlin-cache .kotlin-user-home .gradle-user-home build/cold-cache/konan].each do |path|
      assert(output.include?('CACHES:' + File.join(project, path)), "Cache escaped the cold workspace: #{output}")
    end
    assert(!File.exist?(inherited), 'Cold mode wrote an inherited cache')
  end
  %w[mobile-ci nightly-mobile-candidate].each do |name|
    workflow = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/#{name}.yml")))
    gradle_caches = workflow.fetch('jobs').values.flat_map { |job| job.fetch('steps', []) }.map do |step|
      next unless step.fetch('uses', '').start_with?('actions/cache')

      settings = step.fetch('with')
      settings if settings.fetch('path').include?('.gradle-user-home')
    end.compact
    assert(gradle_caches.size == 4, "Expected four mobile caches in #{name}")
    gradle_caches.each do |settings|
      paths = settings.fetch('path').lines.map(&:strip).grep(/\.gradle-user-home/)
      assert(paths == ['.gradle-user-home/caches'], "Gradle cache can contain daemon state in #{name}")
      keys = [settings.fetch('key'), *settings.fetch('restore-keys').lines.map(&:strip)]
      assert(keys.all? { |key| key.start_with?('gradle-files-v1-') }, "Old Gradle cache namespace allowed in #{name}")
    end
  end
  with_project do |project, env|
    home = File.join(project, '.gradle-user-home')
    assert(DelegatedKotlin.prepare_gradle_home(project, nil) == File.realpath(home), 'Wrong default Gradle home')
    assert((File.stat(home).mode & 0o7777) == 0o700, 'New Gradle home is accessible to other users')
    FileUtils.chmod(0o755, home)
    DelegatedKotlin.prepare_gradle_home(project, home)
    assert((File.stat(home).mode & 0o7777) == 0o700, 'Restored Gradle home stayed accessible to other users')

    other = File.join(env.fetch('HOME'), 'other')
    FileUtils.mkdir(other, mode: 0o755)
    symlink = File.join(project, 'symlink')
    File.symlink(other, symlink)
    begin
      DelegatedKotlin.prepare_gradle_home(project, symlink)
      raise 'Symlink Gradle home was accepted'
    rescue Errno::ELOOP
      assert((File.stat(other).mode & 0o7777) == 0o755, 'Symlink target permissions changed')
    end
    begin
      DelegatedKotlin.prepare_gradle_home(project, other)
      raise 'Public custom Gradle home was accepted'
    rescue RuntimeError => error
      assert(error.message.include?('mode 0700'), error.message)
      assert((File.stat(other).mode & 0o7777) == 0o755, 'External directory permissions changed')
    end
    FileUtils.chmod(0o700, other)
    assert(DelegatedKotlin.prepare_gradle_home(project, other) == File.realpath(other), 'Private custom Gradle home was refused')
  end
  with_project do |project, env|
    home = File.join(project, '.gradle-user-home')
    cache = File.join(home, 'caches')
    FileUtils.mkdir_p(cache)
    settings = env.merge('GRADLE_USER_HOME' => home, 'GITHUB_ACTIONS' => 'true')
    script = 'source "$1"; ci_guard_hosted_gradle_home'
    args = ['/bin/bash', '-c', script, '_', File.join(project, 'scripts/ci/lib/android.sh')]
    output, status = Open3.capture2e(settings, *args, unsetenv_others: true)
    assert(status.success?, "Hosted guard refused caches: #{output}")
    registry = File.join(home, 'daemon/9.8.1/registry.bin')
    FileUtils.mkdir_p(File.dirname(registry))
    File.write(registry, 'keep this registry')
    output, status = Open3.capture2e(settings, *args, unsetenv_others: true)
    assert(!status.success? && output.include?('pre-existing Gradle daemon state'), "Hosted guard accepted a restored registry: #{output}")
    FileUtils.mv(File.join(home, 'daemon'), File.join(home, 'kept'))
    File.symlink('missing', File.join(home, 'daemon'))
    output, status = Open3.capture2e(settings, *args, unsetenv_others: true)
    assert(!status.success?, "Hosted guard accepted a dangling daemon symlink: #{output}")
    output, status = Open3.capture2e(settings.merge('GITHUB_ACTIONS' => 'false'), *args, unsetenv_others: true)
    assert(status.success?, "Local guard rejected an existing daemon path: #{output}")
    assert(File.read(File.join(home, 'kept/9.8.1/registry.bin')) == 'keep this registry', 'Daemon state was modified')
  end
  %w[run_xcodebuild_with_logs.sh run_xcode_tests_with_logs.sh].each do |wrapper|
    with_project do |project, env|
      bin = File.join(project, 'fake-bin'); FileUtils.mkdir_p(bin)
      File.write(File.join(bin, 'xcodebuild'), "#!/bin/bash\nprintf '%s\\n' \"$@\" > \"$CAPTURE_PATH\"\n")
      FileUtils.chmod(0o755, File.join(bin, 'xcodebuild'))
      %w[normal shared cold].each do |mode|
        cold = mode == 'cold' ? '1' : '0'
        capture = File.join(project, 'arguments')
        settings = env.merge('PATH' => bin + ':' + env.fetch('PATH'), 'CI_PROJECT_DIR' => project,
                             'MOBI_COLD_VALIDATION' => cold, 'CAPTURE_PATH' => capture,
                             'IOS_SIMULATOR_DESTINATION' => 'platform=iOS Simulator,id=fixture', 'SKIP_MACRO_VALIDATION' => 'NO')
        packages = File.join(project, 'phase cache/packages')
        settings['MOBI_XCODE_PACKAGES_DIR'] = packages unless mode == 'normal'
        args = ['/bin/bash', File.join(project, 'scripts/ci', wrapper)]
        args << 'Debug' if wrapper == 'run_xcodebuild_with_logs.sh'
        output, status = Open3.capture2e(settings, *args, unsetenv_others: true)
        assert(status.success?, "Xcode wrapper failed: #{output}")
        actual = File.readlines(capture, chomp: true)
        if cold == '1'
          assert(actual.include?('-disablePackageRepositoryCache'), "Shared package cache still enabled: #{wrapper}")
          index = actual.index('-packageCachePath')
          assert(index && actual[index + 1] == File.join(project, 'build/cold-cache/swiftpm'), 'Package cache path was split or escaped')
          assert(!actual.include?('-clonedSourcePackagesDirPath'), 'Cold validation reused an inherited package checkout')
        else
          assert(!actual.include?('-packageCachePath') && !actual.include?('-disablePackageRepositoryCache'), 'Normal Xcode package behavior changed')
          index = actual.index('-clonedSourcePackagesDirPath')
          assert(mode == 'shared' ? index && actual[index + 1] == packages : index.nil?, 'Assessment package checkout path was split or leaked into normal builds')
        end
        index = actual.index('-derivedDataPath')
        suffix = wrapper == 'run_xcode_tests_with_logs.sh' ? 'tests' : 'debug'
        assert(index && actual[index + 1] == File.join(project, 'build/xcode-derived-data-cli-' + suffix), 'Assessment package sharing changed build isolation')
      end
    end
  end
  with_project do |project, env|
    workflow = YAML.safe_load(File.read(File.join(ROOT, '.github/workflows/mobile-ci.yml')))
    step = workflow.fetch('jobs').fetch('classify').fetch('steps').find { |item| item['id'] == 'changes' }.fetch('run')
    bin = File.join(project, 'fake-bin'); FileUtils.mkdir_p(bin)
    File.write(File.join(bin, 'git'), "#!/bin/bash\n[[ \"$1\" == diff ]]\nprintf 'README.md\\0'\n")
    FileUtils.chmod(0o755, File.join(bin, 'git'))
    %w[0 1].each do |cold|
      settings = env.merge('PATH' => bin + ':' + env.fetch('PATH'), 'MOBI_COLD_VALIDATION' => cold,
                           'PR_BASE_SHA' => 'base', 'PR_HEAD_SHA' => 'head')
      output, status = Open3.capture2e(settings, '/bin/bash', '-eu', '-c', step, chdir: project, unsetenv_others: true)
      assert(status.success?, "Workflow classification failed: #{output}")
      assert(output.include?('full_validation=' + (cold == '1').to_s), "Manual cold scope was skipped or normal scope broadened: #{output}")
      assert(output.include?('docs_only=' + (cold == '0').to_s), "Documentation classification changed: #{output}")
    end
  end
  puts 'Cold-cache contracts passed'
end
