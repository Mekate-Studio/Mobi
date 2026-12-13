# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'assessment_compiler_libraries'
require_relative 'run_store'

module Maintenance
  class AssessmentPublicationChecksumCache
    POINTER = 'release-publication-checksums.json'
    MAX_SIDECARS = 128
    MAX_RECEIPTS = 512
    MAX_POINTER_BYTES = 4096

    def initialize(root, policy_sha256:)
      @root = File.realpath(root)
      @policy_sha256 = policy_sha256
      @parent = File.join(@root, '.maintenance')
      @pointer = File.join(@parent, POINTER)
      @transport_sha256 = Maintenance.file_sha('/usr/bin/curl')
    end

    def direct_checksum?(receipt)
      receipt['url'].is_a?(String) && receipt['url'].end_with?('.sha256') &&
        receipt['request_sha256'] == Maintenance.digest(nil) && receipt['request_accept'] == '*/*' &&
        receipt['transport'] == 'https' && receipt['transport_sha256'] == @transport_sha256 &&
        !receipt['redirect'] && !receipt['retained_from_packet_sha256'] &&
        AssessmentPacket::SHA.match?(receipt['sha256'].to_s) &&
        receipt['bytes'].is_a?(Integer) && receipt['bytes'].between?(1, AssessmentCompilerLibraries::MAX_CHECKSUM)
    end

    def remember(output, report)
      run = report['run_id']
      return unless RunStore::ID.match?(run.to_s) && output == File.dirname(report_path(run)) &&
        File.realpath(@parent) == @parent && report['operation_state'] == 'assessment_packet_recorded' &&
        report['provider_evidence'].any? { |receipt| direct_checksum?(receipt) }

      RunStore.atomic(@pointer, { 'run_id' => run, 'packet_sha256' => report.fetch('packet_sha256') })
    rescue Failure, SystemCallError
      # Acquisition remains available when the optional pointer cannot be saved.
      nil
    end

    def load(reference = nil)
      reference ||= latest
      return unless reference
      run = reference.fetch('run_id')
      return unless RunStore::ID.match?(run.to_s) && File.realpath(@parent) == @parent

      report, path, seal = AssessmentPacket.read(@root, report_path(run))
      receipts = report.fetch('provider_evidence')
      return unless seal == reference['packet_sha256'] && report['run_id'] == run &&
        report['policy_sha256'] == @policy_sha256 && report['operation_state'] == 'assessment_packet_recorded' &&
        receipts.is_a?(Array) && receipts.size <= MAX_RECEIPTS
      evidence = File.join(File.dirname(path), 'evidence')
      return unless File.realpath(evidence) == evidence

      checksums = receipts.select { |receipt| direct_checksum?(receipt) }.group_by { |receipt| receipt.fetch('url') }
      { 'reference' => reference.slice('run_id', 'packet_sha256'), 'directory' => evidence,
        'receipts' => checksums.filter_map { |url, rows| [url, rows.first] if rows.one? }.to_h }
    rescue Failure, SystemCallError, JSON::ParserError, KeyError, TypeError, NoMethodError
      nil
    end

    private

    def report_path(run)
      File.join(@parent, 'release-assessments', run, 'report.json')
    end

    def latest
      File.open(@pointer, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |stream|
        stat = stream.stat
        return unless stat.file? && stat.size <= MAX_POINTER_BYTES

        body = stream.read(MAX_POINTER_BYTES + 1)
        JSON.parse(body) if body && body.bytesize <= MAX_POINTER_BYTES
      end
    end
  end
end
