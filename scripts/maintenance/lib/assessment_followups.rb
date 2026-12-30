# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'assessment_compiler_libraries'
require_relative 'run_store'
require_relative '../../ci/delegated_kotlin'

module Maintenance
  module AssessmentFollowups
    PHASES = %w[baseline candidate].freeze
    GRADLE_ACCESSORS = %w[GRADLE-2026-0008 GRADLE-2026-0014].freeze
    PUBLISHERS = %w[kotlin-compiler-embeddable swift-export-embeddable].freeze
    module_function

    # A required group has exclusive use of the client until it has either
    # finished or checkpointed a refusal. Optional work starts afterwards.
    def reserve_publishers(client, targets)
      bytes = targets.sum { |target| target.fetch('identity').fetch('bytes') }
      requests = targets.sum { |target| target.fetch('requests') }
      bounds = { 'requests' => requests, 'bytes' => bytes }
      return bounds.merge('state' => 'not_required') if targets.empty?
      begin
        client.require_capacity!(requests: requests, bytes: bytes)
      rescue Failure => error
        return bounds.merge('state' => 'blocked', 'reason' => error.message)
      end

      bounds.merge('state' => 'reserved')
    end

    def publications(phases)
      targets = PHASES.map do |phase|
        references = phases.fetch(phase).dig('compiler_library_ownership', 'references')
        PUBLISHERS.map do |name|
          matches = references.select do |row|
            row.fetch('component').values_at('group', 'name') == ['org.jetbrains.kotlin', name] &&
              row.values_at('extension', 'classifier') == ['jar', nil]
          end
          raise Failure, "Selected Kotlin publisher is ambiguous for #{phase}" unless matches.one?

          reference = matches.first
          { 'component' => reference.fetch('component'), 'url' => reference.fetch('url') }
        end
      end
      raise Failure, 'Paired Kotlin publisher targets differ' unless targets.uniq.one?

      targets.first
    end

    def dispositions(findings)
      findings.map do |finding|
        id = finding.fetch('id')
        queries = finding.fetch('queries')
        scope = if GRADLE_ACCESSORS.include?(id) && queries == [AssessmentCompilerLibraries.query(
          { 'group' => 'org.gradle', 'name' => 'gradle-core', 'version' => DelegatedKotlin::VERSION })]
                  'delegated_gradle_accessors'
                end
        { 'id' => id, 'planned_check' => scope, 'severity' => finding.fetch('severity') }
      end
    end

    def recommendation(decision, blockers)
      proposing = blockers.empty? && decision.fetch('recommendation') == 'adopt'
      { 'recommendation' => proposing ? 'propose' : 'defer', 'blockers' => blockers,
        'adoption_authorized' => false, 'pr_creation_authorized' => false }
    end

    class Queue
      attr_reader :reused

      def initialize(path, binding, jobs)
        @path, @binding, @jobs = path, binding, jobs
        @state = File.exist?(path) || File.symlink?(path) ? read : {}
        @reused = @state.keys
      end

      def run(verify: false)
        raise Failure, 'Assessment follow-up checkpoint is incomplete' if verify && @state.keys != @jobs

        @jobs.each do |job|
          next if @state.key?(job) && !verify

          result = yield(job, @state.dup)
          if @state.key?(job)
            raise Failure, "Assessment follow-up checkpoint changed: #{job}" unless result == @state.fetch(job)
          else
            @state[job] = result
            payload = { 'binding' => @binding, 'jobs' => @jobs, 'completed' => @state }
            RunStore.atomic(@path, payload.merge('sha256' => Maintenance.digest(payload)))
          end
        end
        @state
      end

      private

      def read
        raise Failure, 'Unsafe assessment follow-up checkpoint' unless File.file?(@path) && File.realpath(@path) == @path && File.size(@path) <= 4 * 1024 * 1024

        payload = JSON.parse(File.read(@path))
        completed = payload.fetch('completed')
        unless payload.delete('sha256') == Maintenance.digest(payload) && payload.values_at('binding', 'jobs') == [@binding, @jobs] &&
               completed.keys == @jobs.take(completed.size)
          raise Failure, 'Assessment follow-up checkpoint binding changed'
        end
        completed
      rescue KeyError, TypeError, JSON::ParserError
        raise Failure, 'Malformed assessment follow-up checkpoint'
      end
    end
  end
end
