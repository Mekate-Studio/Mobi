# frozen_string_literal: true

require_relative 'assessment_maven'
require_relative 'release_assessment'

module Maintenance
  # A complete rehearsal has its own scope inside the original assessment and
  # spends no additional requests. The live assessment still reports its gaps.
  module AssessmentControlledApply
    MODE = 'controlled_apply_rehearsal'
    PHASES = %w[baseline candidate].freeze
    module_function

    def project(source, directory, report, row)
      stages = row.fetch('stages')
      qualification = stages.fetch('qualification')
      receipts = report.fetch('provider_evidence')
      reference = report.fetch('maven_fixture')
      unless report.dig('selection', 'mode') == 'controlled_maven' &&
             report.dig('coverage', 'live_provider_requests') == 0 &&
             report['assessment_prerequisite_complete'] == false &&
             receipts.size.between?(1, AssessmentPublicationQueue::ASSESSMENT_REQUESTS) &&
             receipts.all? { |receipt| receipt.values_at('transport', 'transport_sha256') == ['controlled_fixture', reference.fetch('sha256')] &&
               receipt['bytes'].is_a?(Integer) && receipt['bytes'].positive? } &&
             report['provider_requests'] == receipts.size && report.fetch('provider_failures').empty? &&
             report['provider_charged_bytes'] == receipts.sum { |receipt| receipt.fetch('bytes') } &&
             report['provider_charged_bytes'] <= AssessmentPublicationQueue::ASSESSMENT_BYTES &&
             row.values_at('component', 'age_eligible') == ['maven', true] &&
             qualification.values_at('state', 'scope', 'executor_state', 'baseline', 'candidate') ==
               %w[complete controlled_maven_leaf_jvm_consumer checks_passed passed passed] &&
             stages.fetch('constraints').values_at('state', 'sha256') == ['complete', report.fetch('policy_sha256')] &&
             %w[cleanup evidence].all? { |stage| stages.dig(stage, 'state') == 'complete' }
        raise Failure, 'Apply rehearsal requires complete, bounded controlled Maven evidence'
      end

      fixture = AssessmentMaven.new(directory, reference)
      http = reader(directory, receipts, fixture)
      baseline = row.fetch('baseline')
      target = row.fetch('release').fetch('version')
      date = Time.iso8601(report.fetch('created_at'))
      policy = JSON.parse(File.read(File.join(source.root, 'maintenance-policy.json')))
      catalog = fixture.discover(http, baseline, now: date, cutoff: date - policy.fetch('minimum_release_age_days') * 86_400)
      unless catalog == report.dig('catalogs', 'maven') && catalog.fetch('releases').reverse.find { |release| release['age_eligible'] } == row.fetch('release') &&
             fixture.coordinate == row.fetch('coordinate')
        raise Failure, 'Controlled Maven selection differs from the sealed catalog'
      end

      artifacts = PHASES.zip([baseline, target]).to_h.transform_values { |version| fixture.artifacts(http, version) }
      security = fixture.advisories(http, artifacts)
      unless artifacts == stages.dig('upstream', 'fixture_verified_artifacts') && security == stages.fetch('security') &&
             security.dig('fixture_advisories', 'candidate', 'findings') == []
        raise Failure, 'Controlled artifact or advisory evidence does not clear apply'
      end

      patch = AssessmentPacket.candidate_patch!(source, directory, row)
      spec = { 'schema' => 1, 'source_sha256' => report.fetch('source_sha256'), 'manager' => 'regex', 'group' => fixture.coordinate,
        'targets' => { fixture.coordinate => { 'version' => target } } }
      unless patch.one? && patch == DependencyPatch.prepare(source, spec).fetch('edits')
        raise Failure, 'Controlled fixture patch differs from the selected declaration change'
      end

      verify_phases!(source, directory, row, patch.first, artifacts, qualification)
      { 'state' => 'complete', 'mode' => MODE, 'adapter' => qualification.dig('binding', 'adapter'),
        'check_scope' => qualification.fetch('scope'), 'patch_sha256' => row.fetch('patch_sha256'),
        'stages' => AssessmentDecision::REQUIRED.to_h { |stage| [stage, 'complete'] },
        'finding_delta' => security.fetch('fixture_delta'), 'live_provider_requests' => 0 }
    rescue JSON::ParserError, KeyError, TypeError, ArgumentError, Errno::ENOENT
      raise Failure, 'Malformed or missing controlled apply evidence'
    end

    def verify_phases!(source, directory, row, edit, artifacts, qualification)
      run = qualification.fetch('run_id')
      input_file = File.join(directory, 'maven-qualification-input.json')
      AssessmentPacket.reference!(input_file, qualification.fetch('maven_input').fetch('sha256'))
      input = JSON.parse(File.read(input_file))
      coordinate = row.fetch('coordinate')
      unless run.match?(RunStore::ID) && qualification.dig('binding', 'adapter') == AssessmentMaven::CHECK &&
             input.values_at('coordinate', 'manifest', 'artifacts') == [coordinate, edit.fetch('path'), artifacts]
        raise Failure, 'Controlled qualification is bound to different inputs'
      end

      refs = qualification.fetch('evidence_refs').to_h { |ref| [ref.fetch('file'), ref.fetch('sha256')] }
      raise Failure, 'Controlled qualification needs exactly two phase receipts' unless qualification.fetch('evidence_refs').size == PHASES.size
      PHASES.zip(%w[before_sha256 after_sha256]).each do |phase, manifest_sha|
        relative = ".maintenance/runs-release-assessment/#{run}/steps/#{phase}-maven-fixture/evidence.json"
        path = File.join(source.root, relative)
        AssessmentPacket.reference!(path, refs.fetch(relative))
        proof = JSON.parse(File.read(path))
        artifact = artifacts.fetch(phase)
        unless proof.values_at('scope', 'phase', 'coordinate', 'version', 'manifest_sha256', 'jar_sha256', 'probe_sha256') ==
               [qualification.fetch('scope'), phase, coordinate, artifact.fetch('version'), edit.fetch(manifest_sha),
                 artifact.dig('jar', 'sha256'), Digest::SHA256.hexdigest(input.fetch('probe'))]
          raise Failure, 'Controlled qualification phase does not bind the exact Maven inputs'
        end
      end
    end

    def reader(directory, receipts, fixture)
      read = lambda do |url, request, max_bytes|
        matches = receipts.select { |receipt| receipt.values_at('url', 'request_sha256') == [url, Maintenance.digest(request)] }
        raise Failure, 'Controlled apply response missing or duplicated' unless matches.one?

        receipt = matches.first
        sha = receipt.fetch('sha256')
        file = File.join(directory, 'evidence', sha + '.body')
        unless receipt.fetch('bytes') <= max_bytes && File.size(file) == receipt.fetch('bytes')
          raise Failure, 'Controlled apply response exceeds its bounds'
        end

        AssessmentPacket.reference!(file, sha)
        body = File.binread(file)
        unless Digest::SHA256.hexdigest(body) == sha && body == fixture.response(url, request)
          raise Failure, 'Controlled apply response differs from the sealed fixture'
        end

        { 'url' => url, 'request' => request, 'status' => 200, 'retrieved_at' => receipt.fetch('retrieved_at'),
          'response_sha256' => sha, 'body' => body }
      end
      Struct.new(:read) do
        def get(url, json: true, max_bytes: AssessmentHTTP::MAX_BYTES)
          body = read.call(url, nil, max_bytes).fetch('body')
          json ? JSON.parse(body) : body
        end

        def packet(url, request)
          read.call(url, request, AssessmentHTTP::MAX_BYTES)
        end
      end.new(read)
    end
  end
end
