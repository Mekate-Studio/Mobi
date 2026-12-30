# frozen_string_literal: true

require 'base64'
require 'digest/sha1'
require_relative 'dependency_patch'
require_relative 'assessment_packet'

module Maintenance
  # A sealed, synthetic commit pair for one action. Provider-shaped reads use
  # the assessment ledger. Qualification never interprets action entrypoints.
  class AssessmentActions
    COMPONENT = 'github-actions'
    CHECK = 'actions-local'
    FILE = 'actions-fixture.json'
    CHECK_INPUT = 'actions-qualification-input.json'
    PHASES = %w[baseline candidate].freeze
    WORKFLOW = %r{\A\.github/workflows/[\w.-]+\.ya?ml\z}
    attr_reader :action, :baseline, :candidate, :reference

    def self.capture(path, directory)
      bytes = DependencyPatch.input(path)
      File.binwrite(File.join(directory, FILE), bytes)
      new(directory, { 'file' => FILE, 'sha256' => Digest::SHA256.hexdigest(bytes) })
    end

    def initialize(directory, reference)
      raise Failure, 'Unsafe Actions fixture reference' unless reference['file'] == FILE

      file = File.join(directory, FILE)
      AssessmentPacket.reference!(file, reference.fetch('sha256'))
      fixture = JSON.parse(DependencyPatch.input(file))
      @action, definitions = fixture.values_at('action', 'phases')
      unless fixture['schema'] == 1 && @action.to_s.match?(%r{\A[\w][\w.-]*/[\w][\w.-]*\z}) &&
             definitions.is_a?(Hash) && definitions.keys.sort == PHASES
        raise Failure, 'Invalid controlled Actions fixture'
      end

      @directory, @reference = directory, reference
      @routes = {}
      @definitions = definitions.transform_values do |definition|
        ref = definition.fetch('ref')
        commit = decode(definition.fetch('commit_base64'), 16_384)
        metadata = decode(definition.fetch('metadata_base64'), 32_768)
        raise Failure, 'Invalid fixture action reference' unless ref.match?(/\A[\w][\w.-]*\z/)

        sha = self.class.git_id('commit', commit)
        blob = self.class.git_id('blob', metadata)
        @routes[commit_url(ref)] = JSON.generate('sha' => sha, 'content' => definition.fetch('commit_base64'))
        @routes[blob_url(blob)] = JSON.generate('sha' => blob, 'content' => definition.fetch('metadata_base64'))
        { 'ref' => ref, 'commit' => sha, 'blob' => blob }
      end
      @baseline, @candidate = @definitions.values_at(*PHASES).map { |definition| definition.fetch('ref') }
      unless @candidate == @definitions.dig('candidate', 'commit') && @baseline != @candidate &&
             @definitions.dig('baseline', 'commit') != @candidate
        raise Failure, 'Controlled Actions candidate requires a distinct exact Git commit'
      end
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError, ArgumentError
      raise Failure, 'Invalid controlled Actions fixture'
    end

    def response(url, request = nil)
      raise Failure, 'Actions fixture accepts only exact GET requests' unless request.nil?

      @routes.fetch(url) { raise Failure, 'controlled_fixture_route_missing' }
    end

    def verify_receipt!(receipt)
      body = response(receipt.fetch('url'))
      unless receipt.values_at('request_sha256', 'sha256', 'bytes') == [Maintenance.digest(nil), Digest::SHA256.hexdigest(body), body.bytesize]
        raise Failure, 'Controlled Actions response differs from the sealed fixture'
      end
    end

    def revisions(http)
      resolve_revisions { |url| http.get(url) }
    end

    def retained_revisions(receipts)
      unless receipts.map { |receipt| receipt.fetch('url') }.sort == @routes.keys.sort
        raise Failure, 'Controlled Actions packet is missing revision responses'
      end

      resolve_revisions { |url| JSON.parse(response(url)) }
    end

    def resolve_revisions
      @definitions.transform_values do |definition|
        ref, expected, blob = definition.values_at('ref', 'commit', 'blob')
        commit_data = yield commit_url(ref)
        commit = decode(commit_data.fetch('content'), 16_384)
        metadata_data = yield blob_url(blob)
        metadata = decode(metadata_data.fetch('content'), 32_768)
        tree = self.class.git_id('tree', "100644 action.yml\0".b + [blob].pack('H*'))
        headers = commit.split("\n\n", 2).first.to_s.lines(chomp: true)
        parents = headers.grep(/^parent /)
        unless commit_data['sha'] == expected && self.class.git_id('commit', commit) == expected &&
               metadata_data['sha'] == blob && self.class.git_id('blob', metadata) == blob &&
               headers.grep(/^tree /) == ["tree #{tree}"] &&
               (ref != @candidate || parents == ["parent #{@definitions.dig('baseline', 'commit')}"])
          raise Failure, 'Controlled Actions commit, tree or metadata identity changed'
        end

        definition.merge('tree' => tree, 'metadata_sha256' => Digest::SHA256.hexdigest(metadata), 'inputs' => metadata_inputs(metadata))
      end
    rescue KeyError, TypeError, ArgumentError, Psych::Exception
      raise Failure, 'Malformed controlled Actions revision evidence'
    end
    private :resolve_revisions

    def self.git_id(kind, bytes)
      Digest::SHA1.hexdigest("#{kind} #{bytes.bytesize}\0".b + bytes.b)
    end

    def self.inspect_workflow(bytes, action, revision)
      document = YAML.safe_load(bytes, aliases: false)
      calls = document.fetch('jobs').values.flat_map do |job|
        Array(job['steps']).filter_map do |step|
          next unless step['uses'] == "#{action}@#{revision.fetch('ref')}"

          options = step.fetch('with', {})
          inputs = revision.fetch('inputs')
          unless options.is_a?(Hash) && (options.keys - inputs.keys).empty? &&
                 inputs.all? { |name, required| !required || options.key?(name) }
            raise Failure, 'Workflow inputs do not match the controlled action metadata'
          end
          step['uses'] = action
          options.keys.sort
        end
      end
      raise Failure, 'No matching action steps in workflow' if calls.empty?

      { 'normalized_sha256' => Maintenance.digest(document), 'calls' => calls }
    rescue Psych::Exception, KeyError, TypeError, NoMethodError
      raise Failure, 'Malformed workflow in controlled Actions check'
    end

    def check_input(source, edits, revisions)
      raise Failure, 'Controlled Actions patch has no workflows' if edits.empty?

      workflows = edits.to_h do |edit|
        path, before, after = edit.values_at('path', 'before_sha256', 'after_sha256')
        raise Failure, 'Controlled action requires a workflow file' unless path.match?(WORKFLOW)

        baseline = self.class.inspect_workflow(File.binread(File.join(source.root, path)), @action, revisions.fetch('baseline'))
        candidate = self.class.inspect_workflow(edit.fetch('content'), @action, revisions.fetch('candidate'))
        raise Failure, 'Workflow semantics changed outside the selected action reference' unless baseline == candidate

        [path, baseline.merge('baseline_sha256' => before, 'candidate_sha256' => after)]
      end
      { 'action' => @action, 'revisions' => revisions, 'workflows' => workflows }
    end

    def qualify(source, edits, store, revisions:, deadline:, native_checkpoint:)
      input = File.join(@directory, CHECK_INPUT)
      expected = check_input(source, edits, revisions)
      if File.exist?(input) || File.symlink?(input)
        raise Failure, 'Interrupted Actions qualification input changed' unless JSON.parse(DependencyPatch.input(input)) == expected
      else
        RunStore.atomic(input, expected)
      end
      check = File.join(source.root, 'scripts/maintenance/assessment_actions_check.rb')
      adapter = Struct.new(:plan, :code_files).new(
        { 'schema' => 1, 'id' => CHECK, 'scope' => 'controlled_actions_workflow_checks',
          'resource_types' => %w[filesystem process-group], 'phase_workspace_retention' => 'evidence_only',
          'baseline_checkpoint' => true, 'missing_capabilities' => %w[official_action_release hosted_runner_qualification action_execution],
          'edits' => edits, 'checks' => [{ 'id' => CHECK, 'required' => true, 'timeout_seconds' => 120,
            'argv' => [File.realpath(RbConfig.ruby), check, '{source}', input] }] },
        [__FILE__, check, input, File.join(@directory, FILE)])
      qualification, cleanup = AssessmentQualification.local_pair(source, adapter, store, deadline: deadline, native_checkpoint: native_checkpoint)
      qualification['actions_input'] = { 'file' => CHECK_INPUT, 'sha256' => Maintenance.file_sha(input) }
      [qualification, cleanup]
    end

    private

    def decode(text, limit)
      bytes = Base64.strict_decode64(text)
      raise Failure, 'Controlled Actions object size exceeded' unless bytes.bytesize.between?(1, limit)

      bytes
    end

    def commit_url(ref)
      "https://api.github.com/repos/#{@action}/commits/#{ref}"
    end

    def blob_url(sha)
      "https://api.github.com/repos/#{@action}/git/blobs/#{sha}"
    end

    def metadata_inputs(bytes)
      value = YAML.safe_load(bytes, aliases: false)
      inputs = value.fetch('inputs', {})
      unless value.fetch('runs').fetch('using') == 'composite' && inputs.is_a?(Hash) &&
             inputs.all? { |name, spec| name.is_a?(String) && spec.is_a?(Hash) && [nil, true, false].include?(spec['required']) }
        raise Failure, 'Invalid controlled action metadata'
      end

      inputs.transform_values { |spec| spec['required'] == true && !spec.key?('default') }
    end
  end
end
