# frozen_string_literal: true

require_relative 'assessment_maven'
require_relative '../adapters/kotlin_watch'

module Maintenance
  # Local inputs for the normal six-family selection loop. Unknown routes
  # fail closed. A catalog-only fixture leaves historical qualification to
  # the normal mobile assessment and its independently verified providers.
  class AssessmentRotationFixture
    FILE = 'rotation-fixture.json'
    PlanningHistory = Struct.new(:label)
    attr_reader :reference, :toolchain_upstream, :metro_upstream, :swift_upstream, :toolchain_stable_history

    def self.capture(path, directory, catalog_only: false, toolchain_only: false)
      bytes = DependencyPatch.input(path)
      File.binwrite(File.join(directory, FILE), bytes)
      new(directory, { 'file' => FILE, 'sha256' => Digest::SHA256.hexdigest(bytes) }, create: true,
        catalog_only: catalog_only, toolchain_only: toolchain_only)
    end

    def initialize(directory, reference, create: false, catalog_only: false, toolchain_only: false)
      raise Failure, 'Unsafe rotation fixture reference' unless reference['file'] == FILE

      path = File.join(directory, FILE)
      AssessmentPacket.reference!(path, reference.fetch('sha256'))
      input = JSON.parse(DependencyPatch.input(path))
      responses, @tags, maven = input.values_at('responses', 'tags', 'maven')
      if input.key?('toolchain_upstream')
        raise Failure, 'Historical Toolchain upstream fixture requires default rotation' if catalog_only || toolchain_only

        require_relative 'assessment_toolchain_rotation'
        @toolchain_upstream = AssessmentToolchainRotation.new(input.fetch('toolchain_upstream'))
      end
      if input.key?('metro_upstream')
        raise Failure, 'Historical Metro evidence requires the controlled default rotation' if catalog_only || toolchain_only || @toolchain_upstream

        require_relative 'assessment_metro_rotation'
        @metro_upstream = AssessmentMetroRotation.new(input.fetch('metro_upstream'))
      end
      swift_profiles = %w[clocks concurrency_extras tca].select { |component| input.key?("#{component}_upstream") }
      paired_clocks = input.fetch('clocks_paired_qualification', false)
      if input.key?('clocks_paired_qualification') && !(paired_clocks == true && catalog_only && swift_profiles == ['clocks'])
        raise Failure, 'Historical Clocks paired qualification requires retained Swift resolver inputs'
      end
      if swift_profiles.any?
        if !swift_profiles.one? || (catalog_only && !paired_clocks) || toolchain_only || @toolchain_upstream || @metro_upstream
          raise Failure, 'Historical Swift evidence requires one replay in the controlled default rotation'
        end

        require_relative 'assessment_swift_history'
        component = swift_profiles.first
        evidence = input.fetch("#{component}_upstream")
        @swift_upstream = if component == 'tca'
          require_relative 'assessment_tca_history'
          AssessmentTCAHistory.new(evidence)
        else
          AssessmentSwiftHistory.new(component, evidence, paired_qualification: paired_clocks)
        end
      end
      if input.key?('toolchain_stable_history')
        if catalog_only || toolchain_only || @toolchain_upstream || @metro_upstream || @swift_upstream
          raise Failure, 'Historical Toolchain stable notes require a dedicated default rotation replay'
        end

        require_relative 'assessment_toolchain_stable_history'
        @toolchain_stable_history = AssessmentToolchainStableHistory.new(input.fetch('toolchain_stable_history'))
      end
      if input.key?('metro_planning_upstream')
        unless input['metro_planning_upstream'] == true &&
               ![catalog_only, toolchain_only, @toolchain_upstream, @metro_upstream, official_history].any?
          raise Failure, 'Metro planning requires a dedicated default rotation fixture'
        end

        @metro_planning = PlanningHistory.new('Metro compatibility').freeze
      end
      repositories = ReleaseWatch::REPOSITORIES.reject { |key, _| key == 'skie' }.values + ReleaseWatch::SWIFT_PACKAGES.values.map { |name| 'pointfreeco/' + name }
      repositories = [ReleaseWatch::REPOSITORIES.fetch('toolchain')] if toolchain_only
      unless input['schema'] == 1 && responses.is_a?(Array) && responses.size.between?(1, 128) &&
             @tags.is_a?(Hash) && @tags.keys.sort == repositories.sort && @tags.values.all? { |raw| raw.is_a?(String) && raw.bytesize.between?(1, 128 * 1024) } &&
             (catalog_only || toolchain_only || @toolchain_upstream || @metro_upstream || official_history ? maven.nil? : maven.is_a?(Hash) && maven['coordinate'] == 'dev.zacsweers.metro:runtime' && maven['responses'].is_a?(Array))
        raise Failure, 'Invalid controlled rotation fixture'
      end

      responses = responses + maven.fetch('responses') if maven
      @routes = responses.to_h { |row| [[row.fetch('url'), row['request']], Base64.strict_decode64(row.fetch('body_base64'))] }
      raise Failure, 'Duplicate rotation fixture request' unless @routes.size == responses.size

      if @toolchain_upstream
        official = @toolchain_upstream.responses
        raise Failure, 'Controlled fixture attempts to override an official Toolchain response' unless (@routes.keys & official.keys).empty?

        @routes.merge!(official)
      end
      if @metro_upstream
        official = @metro_upstream.responses
        raise Failure, 'Controlled fixture attempts to override an official Metro response' unless (@routes.keys & official.keys).empty?

        @metro_upstream.check_routes!(@routes)
        @routes.merge!(official)
      end
      @receipt_bodies = @routes.to_h { |(url, request), body| [[url, Maintenance.digest(request)], body] }
      @tags.each { |repo, raw| @receipt_bodies[["https://github.com/#{repo}.git", Maintenance.digest(nil)]] = raw }
      if maven
        maven_bytes = JSON.generate(maven)
        maven_path = File.join(directory, AssessmentMaven::INPUT_FILE)
        File.binwrite(maven_path, maven_bytes) if create
        @maven = AssessmentMaven.new(directory, { 'file' => AssessmentMaven::INPUT_FILE, 'sha256' => Digest::SHA256.hexdigest(maven_bytes) })
      end
      @reference = reference
    rescue JSON::ParserError, KeyError, TypeError, ArgumentError
      raise Failure, 'Invalid controlled rotation fixture'
    end

    def official_history
      @swift_upstream || @toolchain_stable_history || @metro_planning
    end

    def metro_planning?
      !@metro_planning.nil?
    end

    def response(url, request = nil, failures: [])
      @metro_upstream&.response_failure(url, failures)
      @routes.fetch([url, request]) { raise Failure, 'controlled_fixture_route_missing' }
    end

    def tags(repository, seconds:)
      raise Failure, 'provider_deadline' unless seconds.positive?

      @tags.fetch(repository) { raise Failure, 'controlled_fixture_tag_route_missing' }
    end

    def verify_receipt!(receipt)
      body = @receipt_bodies[receipt.values_at('url', 'request_sha256')]
      unless body && receipt.values_at('sha256', 'bytes') == [Digest::SHA256.hexdigest(body), body.bytesize]
        raise Failure, 'Controlled rotation response differs from the sealed fixture'
      end
    end

    def qualify(source, row, edits, store, http:, deadline:, native_checkpoint:)
      raise Failure, 'Controlled rotation qualification requires the Metro fixture candidate' unless row['component'] == 'metro'

      paths = edits.map { |edit| edit.fetch('path') }
      manifest = paths.find do |path|
        File.read(File.join(source.root, path)).lines.any? { |line| line.strip == "- #{@maven.coordinate}:#{row.fetch('baseline')}" }
      end
      raise Failure, 'Controlled Metro runtime declaration missing' unless manifest

      artifacts = { 'baseline' => @maven.artifacts(http, row.fetch('baseline')),
        'candidate' => @maven.artifacts(http, row.dig('release', 'version')) }
      security = @maven.advisories(http, artifacts)
      qualification, cleanup = @maven.qualify(source, edits, store, declaration: { 'file' => manifest }, artifacts: artifacts,
        deadline: deadline, native_checkpoint: native_checkpoint)
      [qualification, security, cleanup]
    end
  end
end
