# frozen_string_literal: true

require 'base64'
require_relative 'dependency_patch'
require_relative 'assessment_packet'

module Maintenance
  # The fixture supplies provider responses and a JVM consumer for one declared
  # leaf JAR. Every request stays on the controlled transport.
  class AssessmentMaven
    COMPONENT = 'maven'
    INPUT_FILE = 'maven-fixture.json'
    CHECK = 'maven-fixture'
    REGISTRY = 'https://repo.maven.apache.org/maven2'
    COORDINATE = /\A[A-Za-z0-9_][A-Za-z0-9_.-]*:[A-Za-z0-9_][A-Za-z0-9_.-]*\z/
    VERSION = /\A\d+(?:\.\d+){1,3}\z/
    attr_reader :coordinate, :reference

    def self.capture(path, directory)
      bytes = DependencyPatch.input(path)
      retained = File.join(directory, INPUT_FILE)
      File.binwrite(retained, bytes)
      new(directory, { 'file' => INPUT_FILE, 'sha256' => Digest::SHA256.hexdigest(bytes) })
    end

    def initialize(directory, reference)
      raise Failure, 'Unsafe Maven fixture reference' unless reference['file'] == INPUT_FILE

      file = File.join(directory, INPUT_FILE)
      AssessmentPacket.reference!(file, reference.fetch('sha256'))
      fixture = JSON.parse(DependencyPatch.input(file))
      @coordinate, @dates, @probe, java_home, routes = fixture.values_at('coordinate', 'published_at', 'probe', 'java_home', 'responses')
      unless fixture['schema'] == 1 && @coordinate.to_s.match?(COORDINATE) &&
             @dates.is_a?(Hash) && @dates.size <= 32 && @dates.keys.all? { |key| key.match?(VERSION) } &&
             @probe.is_a?(String) && @probe.bytesize.between?(1, 16_384) &&
             java_home.is_a?(String) && Pathname.new(java_home).absolute? &&
             routes.is_a?(Array) && routes.size.between?(1, 32)
        raise Failure, 'Invalid controlled Maven fixture'
      end
      @dates = @dates.transform_values { |value| Time.iso8601(value) }
      @java = %w[javac java].to_h do |name|
        path = File.realpath(File.join(java_home, 'bin', name))
        raise Failure, "Controlled Maven fixture requires #{name}" unless File.executable?(path)

        [name, path]
      end
      @routes = routes.to_h do |row|
        [[row.fetch('url'), row['request']], Base64.strict_decode64(row.fetch('body_base64'))]
      end
      raise Failure, 'Duplicate Maven fixture request' unless @routes.size == routes.size

      @reference = reference
      @directory = directory
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError, ArgumentError, Errno::ENOENT
      raise Failure, 'Invalid controlled Maven fixture'
    end

    def response(url, request = nil)
      @routes.fetch([url, request]) { raise Failure, 'controlled_fixture_route_missing' }
    end

    def declaration(inventory)
      rows = inventory.fetch('dependency_occurrences').select do |row|
        row.values_at('manager', 'datasource', 'name', 'group') == ['regex', 'maven', @coordinate, @coordinate] &&
          row.fetch('registries').include?(REGISTRY)
      end
      unless rows.one? && rows.first.fetch('version').match?(VERSION)
        raise Failure, 'Controlled Maven assessment requires one independently updatable Maven declaration'
      end

      rows.first
    end

    def discover(http, baseline, now:, cutoff:)
      metadata = AssessmentCatalog.maven_reference('coordinate' => @coordinate, 'registry' => REGISTRY)
      versions, count, sha = AssessmentCatalog.maven_versions(http, metadata)
      unless count == versions.size && versions.include?(baseline)
        raise Failure, 'Controlled Maven catalog is incomplete or omits the baseline'
      end

      releases = versions.uniq.select { |version| version.match?(VERSION) && Gem::Version.new(version) > Gem::Version.new(baseline) }.map do |version|
        date = @dates[version]
        eligible = date && date <= cutoff
        reason = !date ? 'fixture_publication_date_missing' : (date > now ? 'fixture_publication_date_in_future' : 'release_age_blocked')
        { 'version' => version, 'channel' => 'controlled_fixture', 'published_at' => date&.iso8601,
          'age_eligible' => !!eligible, 'reason' => eligible ? 'eligible_in_fixture' : reason }
      end
      { 'state' => 'collected', 'scope' => 'controlled_maven_metadata', 'baseline' => baseline,
        'metadata' => metadata.merge('sha256' => sha), 'version_count' => count,
        'releases' => releases.sort_by { |release| Gem::Version.new(release.fetch('version')) }, 'gaps' => [] }
    end

    def artifacts(http, version)
      group, name = @coordinate.split(':', 2)
      base = [REGISTRY, group.tr('.', '/'), name, version, "#{name}-#{version}"].join('/')
      pom, pom_proof = checked_artifact(http, "#{base}.pom")
      raise Failure, 'Unsafe fixture POM' if pom.match?(/<!DOCTYPE|<!ENTITY/i)

      document = REXML::Document.new(pom)
      project = document.root
      unless project&.name == 'project' &&
             %w[groupId artifactId version].map { |field| project.get_elements(field).map(&:text) } == [[group], [name], [version]] &&
             [[], ['jar']].include?(project.get_elements('packaging').map(&:text)) &&
             %w[parent dependencies dependencyManagement profiles distributionManagement].none? { |field| project.elements[field] }
        raise Failure, 'Controlled Maven POM must identify the exact standalone JAR'
      end

      jar, jar_proof = checked_artifact(http, "#{base}.jar")
      raise Failure, 'Controlled Maven artifact is not a ZIP/JAR' unless jar.start_with?("PK\x03\x04".b)

      { 'version' => version, 'pom' => pom_proof, 'jar' => jar_proof }
    rescue REXML::ParseException
      raise Failure, 'Malformed fixture POM'
    end

    def checked_artifact(http, url)
      sidecar = http.get("#{url}.sha256", json: false, max_bytes: 4096)
      expected = AssessmentCompilerLibraries.checksum(sidecar, url)
      body = http.get(url, json: false)
      raise Failure, "Maven fixture SHA-256 mismatch for #{File.basename(url)}" unless Digest::SHA256.hexdigest(body) == expected

      [body, { 'url' => url, 'sha256' => expected, 'sidecar_sha256' => Digest::SHA256.hexdigest(sidecar), 'bytes' => body.bytesize }]
    end

    def advisories(http, artifacts)
      phases = artifacts.transform_values do |artifact|
        version = artifact.fetch('version')
        package = { 'ecosystem' => 'Maven', 'name' => @coordinate }
        query = { 'package' => package, 'version' => version }
        receipt, ids = AssessmentSecurity.query_receipt(http, { 'queries' => [query],
          'origins' => { Maintenance.digest(query) => ['controlled_verified_maven_jar'] } }, now: nil)
        findings = ids.keys.sort.map do |id|
          record = AssessmentSecurity.finding_record(http, id, now: nil)
          unless record.fetch('errors').empty? &&
                 JSON.parse(record.fetch('packet').fetch('body')).fetch('affected').any? do |item|
                   item['package'] == package && Array(item['versions']).include?(version)
                 end
            raise Failure, 'Controlled advisory record does not bind the exact Maven version'
          end

          record.fetch('finding').merge('record_sha256' => record.fetch('packet').fetch('response_sha256'))
        end
        raise Failure, 'Controlled advisory lookup is incomplete' unless receipt.fetch('reasons').empty?

        { 'query' => query, 'response_sha256' => receipt.fetch('batches').first.fetch('response_sha256'),
          'jar_sha256' => artifact.dig('jar', 'sha256'), 'findings' => findings }
      end
      baseline, candidate = phases.values_at('baseline', 'candidate').map { |phase| phase.fetch('findings').map { |finding| finding.fetch('id') } }
      { 'state' => 'incomplete', 'controlled_checks' => 'passed', 'gaps' => ['live_advisory_evidence_unavailable'],
        'fixture_advisories' => phases, 'fixture_delta' => { 'baseline_only' => baseline - candidate, 'candidate_only' => candidate - baseline } }
    end

    def qualify(source, edits, store, declaration:, artifacts:, deadline:, native_checkpoint:)
      check = File.join(source.root, 'scripts/maintenance/assessment_maven_check.rb')
      path = File.join(@directory, 'maven-qualification-input.json')
      jars = artifacts.transform_values { |row| File.join(@directory, 'evidence', row.dig('jar', 'sha256') + '.body') }
      artifacts.each do |phase, artifact|
        AssessmentPacket.reference!(jars.fetch(phase), artifact.dig('jar', 'sha256'))
      end
      input = { 'coordinate' => @coordinate, 'manifest' => declaration.fetch('file'), 'artifacts' => artifacts,
        'jars' => jars, 'java' => @java, 'probe' => @probe }
      RunStore.atomic(path, input)
      adapter = Struct.new(:plan, :code_files).new(
        { 'schema' => 1, 'id' => CHECK, 'scope' => 'controlled_maven_leaf_jvm_consumer',
          'resource_types' => %w[filesystem process-group], 'phase_workspace_retention' => 'evidence_only',
          'missing_capabilities' => %w[official_publication_provenance selected_app_dependency_graph full_android_and_ios_qualification],
          'edits' => edits, 'checks' => [{ 'id' => CHECK, 'required' => true, 'timeout_seconds' => 120,
            'argv' => [File.realpath(RbConfig.ruby), check, '{source}', '{output}', path] }] },
        [__FILE__, check, path, *@java.values, *jars.values]
      )
      qualification, cleanup = AssessmentQualification.local_pair(source, adapter, store, deadline: deadline, native_checkpoint: native_checkpoint)
      qualification['maven_input'] = { 'file' => 'maven-qualification-input.json', 'sha256' => Maintenance.file_sha(path) }
      [qualification, cleanup]
    end
  end
end
