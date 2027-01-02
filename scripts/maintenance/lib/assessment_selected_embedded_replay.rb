# frozen_string_literal: true

require 'forwardable'
require_relative 'assessment_metro_embedded_replay'

module Maintenance
  # Recompute member ownership for the two captured build selections. Live
  # refreshes use the caller's ledger and verification reads only from disk.
  class AssessmentSelectedEmbeddedReplay
    CAPTURE = AssessmentMetroEmbeddedReplay
    EMBEDDED = AssessmentEmbeddedClasses
    ANTLR = AssessmentEmbeddedAntlr
    PACKAGE = AssessmentEmbeddedPackaging
    PHASES = AssessmentFollowups::PHASES

    def initialize(source, directory, report, row, registry:, max_age:)
      @registry, @max_age = registry, max_age
      @directory, @report = directory, report
      native = row.dig('stages', 'qualification', 'run_id')
      tools = row.dig('stages', 'qualification', 'binding', 'execution_files').to_h { |tool| tool.values_at('name', 'sha256') }
      @phases = PHASES.to_h { |phase| [phase, CAPTURE.capture_phase(source.root, directory, native, row, phase, tools)] }
    end

    def verify(http, sources, now:)
      variable = 'KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'
      previous = ENV[variable]
      ENV[variable] = @registry
      @phases.each_value { |input| CAPTURE.verify_container_members!(input) }
      antlr = antlr_proof(now)
      selected = @phases.transform_values { |phase| phase.fetch('selection') }
      comparison = EMBEDDED.compare(http, @phases.transform_values { |phase| phase.fetch('capture') }, selected, antlr,
        relocation_context: @phases.transform_values { |phase| phase.fetch('context') },
        retained_sources: publisher_sources(sources), max_age: @max_age)
      comparison.to_h do |phase, result|
        input = @phases.fetch(phase)
        claims = result.fetch('archives').flat_map { |archive| archive.fetch('claims') }
        conflicts = CAPTURE.reconcile(input, result, require_conflict: false) if result['state'] == 'complete'
        [phase, { 'comparison' => result, 'antlr_comparison_sha256' => antlr.dig(phase, 'comparison_sha256'),
          'conflicts' => conflicts || [], 'queries_missing' => missing_queries(claims, input.fetch('advisory')),
          'verified_classes' => claims.select { |claim| claim['state'] == 'matched' }.sum { |claim| claim.fetch('verified_classes') } }]
      end
    ensure
      ENV[variable] = previous
    end

    def antlr_proof(now)
      homes = @phases.values.map { |phase| phase.dig('context', 'java_home') }.uniq
      raise Failure, 'Embedded capture JDK differs between phases' unless homes.one?

      publisher = CAPTURE::RetainedPublisher.new(@directory, @report.fetch('provider_evidence'), now, @max_age)
      proof = ANTLR.acquire(publisher, @phases.transform_values { |phase| phase.fetch('antlr_capture') },
        @phases.transform_values { |phase| phase.fetch('antlr_selection') }, java_home: homes.first, max_age_seconds: @max_age, now: now)
      matched = proof.all? do |phase, row|
        row['state'] == ANTLR::MATCH && row == @phases.dig(phase, 'advisory', 'embedded_antlr_provenance')
      end
      raise Failure, 'Embedded ANTLR capture or publisher proof changed' unless proof.keys == PHASES && matched

      proof
    end

    def publisher_sources(sources)
      transport = Maintenance.file_sha('/usr/bin/curl')
      sources.map do |source|
        refs = source.fetch('receipts').filter_map do |url, rows|
          accept = URI(url).host == 'api.github.com' ? 'application/vnd.github+json' : '*/*'
          redirect = url == PACKAGE::JETBRAINS_REGISTRY ? PACKAGE::JETBRAINS_RECEIPT : nil
          direct = rows.select do |row|
            row.values_at('transport', 'transport_sha256', 'request_sha256', 'request_accept', 'redirect') ==
              ['https', transport, Maintenance.digest(nil), accept, redirect] && !row['retained_provider_packet_sha256']
          end
          [url, direct.first] if direct.one?
        end.to_h
        { 'directory' => source.fetch('directory'), 'receipts' => refs, 'reference' => { 'packet_sha256' => source.fetch('seal') } }
      end
    end

    def missing_queries(claims, advisory)
      owners = claims.select { |claim| claim['state'] == 'matched' }.flat_map do |claim|
        [claim.fetch('component'), claim.dig('relocation', 'alternate_component')].compact
      end.uniq
      owners.map { |owner| AssessmentCompilerLibraries.query(owner) } - advisory.fetch('queries')
    end

    class LiveHTTP
      extend Forwardable
      def_delegators :@http, :output, :receipts, :remaining_seconds, :embedded_packaging_range

      def initialize(http)
        @http = http
        @missing = http.failures.select do |row|
          row.values_at('request_sha256', 'reason', 'retry_after') == [Maintenance.digest(nil), 'provider_http_404', nil]
        end.map { |row| row.fetch('url_sha256') }.to_h { |digest| [digest, true] }
      end

      def get(url, **options)
        digest = Digest::SHA256.hexdigest(url)
        if @missing[digest] && receipts.none? { |receipt| receipt['url'] == url }
          raise Failure, 'provider_http_404'
        end

        @http.get(url, **options)
      rescue Failure => error
        if error.message.match?(AssessmentSwiftProvider::RETRYABLE)
          AssessmentSwiftProvider.pause_if_retryable!(@http, PHASES.to_h { |phase| [phase, error.message] })
        end
        @missing[digest] = true if error.message == 'provider_http_404'
        raise
      end
    end

    class RecordedHTTP < CAPTURE::RetainedPublisher
      def initialize(directory, ledger, now, max_age)
        super(directory, ledger.fetch('receipts'), now, max_age)
        @failures = ledger.fetch('failures').group_by { |row| row.fetch('url_sha256') }
      end

      def embedded_packaging_range(url, total, offset, length, etag: nil)
        matches = receipts.select do |row|
          row.values_at('url', 'offset') == [url, offset] &&
            AssessmentEmbeddedPublisher.range_receipt?(row, url, total, offset, length, etag, evidence_time, @max_age)
        end
        raise Failure, 'recorded_embedded_packaging_range_missing' unless matches.one?

        receipt = matches.first
        [@reader.body(receipt, length), receipt]
      end

      def get(url, **options)
        super
      rescue Failure
        failure = @failures.fetch(Digest::SHA256.hexdigest(url), []).last
        raise Failure, failure.fetch('reason') if failure && failure['request_sha256'] == Maintenance.digest(nil) &&
          receipts.none? { |row| row['url'] == url }

        raise
      end
    end
  end
end
