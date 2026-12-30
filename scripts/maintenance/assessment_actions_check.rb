# frozen_string_literal: true

require_relative 'lib/assessment_actions'
require_relative 'lib/run_store'

source, input_path = ARGV
phase = ENV.fetch('MOBI_PHASE')
control = File.dirname(ENV.fetch('MOBI_RESULT_PATH'))
report = { 'scope' => 'controlled_actions_workflow_checks', 'phase' => phase, 'commands' => [] }
status = 'failed'

begin
  input = JSON.parse(File.read(input_path))
  action = input.fetch('action')
  revision = input.fetch('revisions').fetch(phase)
  report['action'] = action
  report['revision'] = revision
  report['workflows'] = input.fetch('workflows').to_h do |name, expected|
    raise Maintenance::Failure, 'Unsafe Actions workflow path' unless name.match?(Maintenance::AssessmentActions::WORKFLOW)

    bytes = File.binread(File.join(source, name))
    digest = Digest::SHA256.hexdigest(bytes)
    observed = Maintenance::AssessmentActions.inspect_workflow(bytes, action, revision)
    unless digest == expected.fetch("#{phase}_sha256") && observed == expected.slice('normalized_sha256', 'calls')
      raise Maintenance::Failure, 'Workflow bytes or resolved action reference differ from the qualified patch'
    end

    [name, observed.merge('sha256' => digest)]
  end
  log = File.join(control, 'classify-changes.log')
  passed = system('/bin/bash', File.join(source, 'scripts/ci/test_classify_changes.sh'), chdir: source, out: log, err: [:child, :out])
  report['commands'] << { 'log' => File.basename(log), 'sha256' => Maintenance.file_sha(log) }
  raise Maintenance::Failure, 'Changed-path workflow contract failed' unless passed

  status = 'passed'
rescue StandardError => error
  report['failure'] = error.message
ensure
  evidence = File.join(control, 'evidence.json')
  Maintenance::RunStore.atomic(evidence, report)
  Maintenance::RunStore.atomic(ENV.fetch('MOBI_RESULT_PATH'), { 'schema' => 1,
    'check' => Maintenance::AssessmentActions::CHECK, 'phase' => phase, 'status' => status, 'evidence_sha256' => Maintenance.file_sha(evidence) })
end

exit(status == 'passed' ? 0 : 1)
