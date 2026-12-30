# frozen_string_literal: true

require_relative 'lib/assessment_swift_resolver'
require_relative 'lib/run_store'

include Maintenance
source, output, spec = ARGV
phase = ENV.fetch('MOBI_PHASE')
control = File.dirname(ENV.fetch('MOBI_RESULT_PATH'))
report = { 'scope' => 'offline_xcode_package_resolution', 'phase' => phase, 'commands' => [] }
status = 'infrastructure'

begin
  input = JSON.parse(File.read(spec))
  selector = input.fetch('selection')
  original = File.join(source, AssessmentSwiftResolver::LOCK)
  AssessmentPacket.reference!(original, input.fetch('lock_sha256'))
  pins = JSON.parse(File.read(original)).fetch('pins')
  archive = input.fetch('archive')
  if phase == 'candidate'
    pins.find { |pin| pin['identity'] == selector['identity'] }.fetch('state')['revision'] = selector.fetch('revision')
  end
  env = AssessmentSwiftResolver.local_package_environment(input, pins, config: File.join(output, 'git-config'),
    home: ENV.fetch('HOME'), temp: ENV.fetch('TMPDIR'))

  FileUtils.cp_r(File.join(source, 'ios-app'), output)
  cache = File.join(output, 'package-cache')
  FileUtils.mkdir_p(File.join(cache, 'artifacts'))
  FileUtils.cp(archive.fetch('path'), File.join(cache, 'artifacts'))
  manifest = input.fetch('manifest')
  expected_manifest = Maintenance.file_sha(File.join(source, manifest))
  declaration_digests = input.fetch('declarations', {}).transform_values do |digests|
    digests.fetch(phase == 'candidate' ? 'after_sha256' : 'before_sha256')
  end
  declaration_digests.each { |path, sha| AssessmentPacket.reference!(File.join(source, path), sha) }
  argv = ['/usr/bin/xcodebuild', '-resolvePackageDependencies', '-project',
    File.join(output, 'ios-app/module.xcodeproj'), '-scheme', 'app', '-scmProvider', 'system',
    '-packageCachePath', cache, '-clonedSourcePackagesDirPath', File.join(output, 'checkouts'),
    '-derivedDataPath', File.join(output, 'derived')]
  argv << '-onlyUsePackageVersionsFromResolvedFile' if phase == 'baseline'
  log = File.join(control, 'xcode-resolution.log')
  passed = system(env, *argv, chdir: output, out: log, err: [:child, :out], unsetenv_others: true)
  report['commands'] << { 'log' => File.basename(log), 'sha256' => Maintenance.file_sha(log) }
  raise Failure, 'Offline Xcode package resolution failed' unless passed

  generated = File.join(output, AssessmentSwiftResolver::LOCK)
  declaration_digests.each { |path, sha| AssessmentPacket.reference!(File.join(output, path), sha) }
  bytes = DependencyPatch.input(generated)
  resolved_pins = JSON.parse(bytes).fetch('pins')
  state = resolved_pins.select { |pin| pin['identity'] == selector['identity'] }
  selected = state.first
  unless Maintenance.file_sha(File.join(output, manifest)) == expected_manifest &&
         (phase == 'baseline' ? Digest::SHA256.hexdigest(bytes) == input.fetch('lock_sha256') :
           state.one? && selected.fetch('state') == selector.slice('version', 'revision'))
    raise Failure, 'Xcode resolution did not bind the exact Swift manifest and selected pin'
  end
  checkout = File.join(output, 'checkouts', 'checkouts', selector.fetch('identity'))
  observed = AssessmentSwiftResolver.local_git(env, '-C', checkout, 'rev-parse', '--verify', 'HEAD').strip
  raise Failure, 'Xcode package checkout does not match the selected lock revision' unless observed == selected.dig('state', 'revision')

  File.binwrite(File.join(control, AssessmentSwiftResolver::RESOLVED), bytes)
  report.merge!('manifest_sha256' => expected_manifest, 'declaration_sha256' => declaration_digests, 'lock' => { 'file' => AssessmentSwiftResolver::RESOLVED,
    'sha256' => Digest::SHA256.hexdigest(bytes) }, 'selected_pin' => selected, 'selected_checkout' => observed, 'package_count' => resolved_pins.size)
  status = 'passed'
rescue StandardError => error
  report['failure'] = error.message
ensure
  evidence = File.join(control, 'evidence.json')
  RunStore.atomic(evidence, report)
  RunStore.atomic(ENV.fetch('MOBI_RESULT_PATH'), { 'schema' => 1,
    'check' => AssessmentSwiftResolver::CHECK, 'phase' => phase, 'status' => status, 'evidence_sha256' => Maintenance.file_sha(evidence) })
end
exit(status == 'passed' ? 0 : 1)
