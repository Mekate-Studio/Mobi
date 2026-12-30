# frozen_string_literal: true

require_relative 'assessment_metro_gate'

module Maintenance
  # A fresh security and native run for one previously qualified Metro pair.
  # The source packet supplies identity and eligible evidence, never authority.
  class AssessmentMetroPairReplay
    BASELINE = '1.5.0'
    CANDIDATE = '1.6.1'
    ASSESSMENT_FILES = %w[assessment_cli.rb lib/assessment_metro_gate.rb lib/assessment_metro_pair_replay.rb
      lib/assessment_packet.rb lib/assessment_retained_provider.rb lib/release_assessment.rb].map do |path|
        'scripts/maintenance/' + path
      end.freeze
    attr_reader :reference, :report, :directory, :row

    def initialize(source, path)
      owner = File.expand_path('../../../..', File.realpath(path))
      original = Source.new(owner)
      @report, file, seal = AssessmentPacket.read(owner, path)
      @directory = File.dirname(file)
      rows = report.fetch('assessments').select { |entry| entry['assessment_started'] }
      @row = rows.first
      changes = (original.files.keys | source.files.keys).reject { |name| original.files[name] == source.files[name] }
      unless rows.one? && row.values_at('component', 'baseline') == ['metro', BASELINE] &&
             row.dig('release', 'version') == CANDIDATE &&
             %w[upstream qualification cleanup evidence].all? { |stage| row.dig('stages', stage, 'state') == 'complete' } &&
             report['operation_state'] == 'assessment_packet_recorded' && !report.dig('selection', 'metro_pair_from') &&
             report.dig('inventory', 'baseline', 'kotlin') == '2.5.0' && source.git_identity == original.git_identity &&
             changes.all? { |name| ASSESSMENT_FILES.include?(name) || name.start_with?('docs/maintenance/') }
        raise Failure, 'Metro replay requires the exact qualified historical pair and app inputs'
      end

      captured = [report.fetch('created_at'), *report.fetch('provider_evidence').map { |receipt| receipt.fetch('retrieved_at') }]
        .map { |stamp| Time.iso8601(stamp) }.max
      unless captured <= Time.now.utc &&
             AssessmentPacket.verify(owner, file, now: captured).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Metro replay source packet did not verify'
      end

      @reference = { 'file' => file, 'run_id' => report.fetch('run_id'), 'packet_sha256' => seal }
    rescue ArgumentError, KeyError, TypeError, Errno::ENOENT
      raise Failure, 'Metro pair replay evidence is missing or malformed'
    end

    def catalog(pin, now:, max_age:)
      raise Failure, 'Metro replay baseline changed' unless pin == BASELINE

      repository = AssessmentMetroHistory::REPOSITORY
      release_pages = report.fetch('provider_evidence').select do |receipt|
        receipt.fetch('url').start_with?("https://api.github.com/repos/#{repository}/releases?")
      end
      unless release_pages.any? && release_pages.all? { |receipt| (now - Time.iso8601(receipt.fetch('retrieved_at'))).between?(0, max_age) }
        raise Failure, 'Retained Metro release catalog is stale'
      end

      catalog = report.fetch('catalogs').fetch('metro')
      selected = catalog.fetch('releases').select { |entry| entry == row.fetch('release') }
      unless catalog['state'] == 'collected' && selected.one?
        raise Failure, 'Retained Metro release publication changed'
      end

      catalog.merge('releases' => selected, 'retained_catalog_packet_sha256' => reference.fetch('packet_sha256'))
    end

    def interval(repository, before, after, seconds:)
      upstream = row.fetch('stages').fetch('upstream')
      ref = upstream.fetch('interval_reference')
      unless seconds.positive? && repository == AssessmentMetroHistory::REPOSITORY &&
             [before, after] == upstream.values_at('baseline_commit', 'candidate_commit') &&
             ref['file'] == "interval-metro-#{CANDIDATE}.json"
        raise Failure, 'Metro replay interval scope changed'
      end

      path = File.join(directory, ref.fetch('file'))
      AssessmentPacket.reference!(path, ref.fetch('sha256'))
      value = JSON.parse(File.read(path))
      unless value.values_at('state', 'baseline_commit', 'candidate_commit', 'gaps') == ['collected', before, after, []]
        raise Failure, 'Metro replay interval is incomplete'
      end

      value.except('retained_interval_sha256').merge('retained_interval_sha256' => ref.fetch('sha256'))
    end

    def verify!(current, directory, source, now:, max_age:)
      selected = current.fetch('assessments').select { |entry| entry['assessment_started'] }
      unless current.dig('selection', 'metro_pair_from') == reference &&
             current.fetch('catalogs') == { 'metro' => catalog(BASELINE, now: now, max_age: max_age) } &&
             selected.one? && selected.first.slice('component', 'baseline', 'release', 'patch_sha256') ==
               row.slice('component', 'baseline', 'release', 'patch_sha256')
        raise Failure, 'Metro replay candidate or exact patch changed'
      end

      AssessmentPacket.candidate_patch!(source, directory, selected.first)
    end
  end
end
