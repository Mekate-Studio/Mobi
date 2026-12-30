# frozen_string_literal: true

require_relative 'lib/run_store'

source, output, input_path = ARGV
phase = ENV.fetch('MOBI_PHASE')
control = File.dirname(ENV.fetch('MOBI_RESULT_PATH'))
input = JSON.parse(File.read(input_path))
artifact = input.fetch('artifacts').fetch(phase)
version = artifact.fetch('version')
coordinate = input.fetch('coordinate')
manifest = File.join(source, input.fetch('manifest'))
commands = []
report = { 'scope' => 'controlled_maven_leaf_jvm_consumer', 'phase' => phase, 'coordinate' => coordinate,
  'version' => version, 'commands' => commands }
state = 'infrastructure'

begin
  declaration = /^(?:[ \t]*-[ \t]+|[ \t]*dependency:[ \t]+)["']?#{Regexp.escape("#{coordinate}:#{version}")}(?=["']?[ \t]*(?:[:#]|$))/
  raise Maintenance::Failure, 'Expected Maven version is absent from the phase declaration' unless File.read(manifest).scan(declaration).one?

  jar = File.join(output, 'selected.jar')
  FileUtils.cp(input.fetch('jars').fetch(phase), jar)
  raise Maintenance::Failure, 'Selected JAR checksum changed' unless Maintenance.file_sha(jar) == artifact.dig('jar', 'sha256')

  classes = File.join(output, 'classes')
  FileUtils.mkdir_p(classes)
  probe = File.join(output, 'MavenProbe.java')
  File.write(probe, input.fetch('probe'))
  env = { 'HOME' => ENV.fetch('HOME'), 'TMPDIR' => ENV.fetch('TMPDIR'), 'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C' }
  checks = {
    'compile-consumer' => [input.dig('java', 'javac'), '-proc:none', '-classpath', jar, '-d', classes, probe],
    'run-consumer' => [input.dig('java', 'java'), '-classpath', [classes, jar].join(File::PATH_SEPARATOR), 'MavenProbe', version]
  }
  state = 'failed'
  checks.each do |name, argv|
    filename = "#{name}.log"
    log = File.join(control, filename)
    passed = system(env, *argv, chdir: output, out: log, err: [:child, :out], unsetenv_others: true)
    commands << { 'log' => filename, 'sha256' => Maintenance.file_sha(log) }
    raise Maintenance::Failure, "#{name} failed" unless passed
  end
  report.merge!('manifest_sha256' => Maintenance.file_sha(manifest), 'jar_sha256' => Maintenance.file_sha(jar),
    'probe_sha256' => Maintenance.file_sha(probe))
  state = 'passed'
rescue StandardError => error
  report['failure'] = error.message
ensure
  evidence = File.join(control, 'evidence.json')
  Maintenance::RunStore.atomic(evidence, report)
  Maintenance::RunStore.atomic(ENV.fetch('MOBI_RESULT_PATH'), { 'schema' => 1, 'check' => 'maven-fixture', 'phase' => phase,
    'status' => state, 'evidence_sha256' => Maintenance.file_sha(evidence) })
end

exit(state == 'passed' ? 0 : 1)
