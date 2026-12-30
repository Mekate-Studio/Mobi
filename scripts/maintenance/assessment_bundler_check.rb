# frozen_string_literal: true

require_relative 'lib/run_store'

source, output, input_file = ARGV
phase = ENV.fetch('MOBI_PHASE')
control = File.dirname(ENV.fetch('MOBI_RESULT_PATH'))
input = JSON.parse(File.read(input_file))
ruby = input.fetch('ruby')
version = input.fetch('bundler_version')
lock_path = File.join(source, 'Gemfile.lock')
gemfile = File.join(source, 'Gemfile')
tool = File.join(output, 'tools')
retained = File.join(File.dirname(input_file), 'bundler-gems')
cache = File.join(output, 'gem-cache')
lock_sha = Maintenance.file_sha(lock_path)
gemfile_sha = Maintenance.file_sha(gemfile)
commands = []
report = { 'phase' => phase, 'scope' => 'offline_bundler_install_and_fastlane_load',
  'lock_sha256' => lock_sha, 'gemfile_sha256' => gemfile_sha, 'bundler_version' => version, 'commands' => commands }
state = 'infrastructure'

env = { 'HOME' => ENV.fetch('HOME'), 'TMPDIR' => ENV.fetch('TMPDIR'), 'PATH' => File.dirname(ruby) + ':/usr/bin:/bin',
  'GEM_HOME' => tool, 'GEM_PATH' => tool, 'BUNDLE_GEMFILE' => gemfile, 'BUNDLE_APP_CONFIG' => File.join(output, 'bundle-config'),
  'BUNDLE_PATH' => File.join(output, 'bundle'), 'BUNDLE_CACHE_PATH' => cache, 'BUNDLE_DISABLE_SHARED_GEMS' => 'true',
  'BUNDLE_FROZEN' => 'true', 'BUNDLE_JOBS' => '4', 'BUNDLE_RETRY' => '0',
  'FASTLANE_SKIP_UPDATE_CHECK' => '1', 'FASTLANE_OPT_OUT_USAGE' => '1', 'CI' => '1' }

run = lambda do |name, argv|
  log = name + '.log'
  file = File.join(control, log)
  passed = system(env, *argv, chdir: source, out: file, err: [:child, :out], unsetenv_others: true)
  commands << { 'log' => log, 'sha256' => Maintenance.file_sha(file) }
  raise Maintenance::Failure, "#{name} failed" unless passed

  File.binread(file)
end

begin
  FileUtils.mkdir_p(cache)
  input.fetch('archives').each_key { |name| FileUtils.cp(File.join(retained, name), cache) }
  archive = File.join(cache, "bundler-#{version}.gem")
  run.call('install-pinned-bundler', [ruby, '-S', 'gem', 'install', '--local', '--ignore-dependencies', '--no-document',
    '--install-dir', tool, archive])
  bundle = [ruby, File.join(tool, 'gems', "bundler-#{version}", 'exe', 'bundle')]
  run.call('install-locked-gems', bundle + %w[install --local --no-cache])
  run.call('check-locked-gems', bundle + %w[check])
  probe = <<~RUBY_PROBE
    require "fastlane"
    require "json"
    puts JSON.generate("fastlane" => Gem.loaded_specs.fetch("fastlane").version.to_s,
      "resolved" => Bundler.load.specs.to_h { |spec| [spec.name, spec.version.to_s] })
  RUBY_PROBE
  evidence = run.call('load-fastlane', bundle + ['exec', ruby, '-e', probe])
  installed = JSON.parse(evidence.lines.last)
  expected = File.read(lock_path).scan(/^    ([\w.-]+) \(([^)]+)\)$/).to_h
  unless installed.fetch('fastlane') == expected['fastlane'] && installed.fetch('resolved').slice(*expected.keys) == expected
    raise Maintenance::Failure, 'Installed gems differ from the selected lock'
  end
  unless Maintenance.file_sha(lock_path) == lock_sha && Maintenance.file_sha(gemfile) == gemfile_sha
    raise Maintenance::Failure, 'Bundler changed a frozen input'
  end

  report['fastlane'] = installed.fetch('fastlane')
  report['locked_gems'] = expected.size
  report['selected_gems'] = installed.fetch('resolved')
  state = 'passed'
rescue StandardError => error
  report['failure'] = error.message
ensure
  evidence_path = File.join(control, 'evidence.json')
  Maintenance::RunStore.atomic(evidence_path, report)
  Maintenance::RunStore.atomic(ENV.fetch('MOBI_RESULT_PATH'), { 'schema' => 1, 'check' => 'bundler-local',
    'phase' => phase, 'status' => state, 'evidence_sha256' => Maintenance.file_sha(evidence_path) })
end

exit(state == 'passed' ? 0 : 1)
