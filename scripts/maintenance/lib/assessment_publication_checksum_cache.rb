# frozen_string_literal: true

require_relative 'assessment_packet'
require_relative 'assessment_compiler_libraries'
require_relative 'run_store'

module Maintenance
  class AssessmentPublicationChecksumCache
    POINTER = 'release-publication-checksums.json'
    MAX_SIDECARS = 128
    MAX_ARTIFACTS = 128
    MAX_RECEIPTS = 512
    MAX_SOURCES = 4
    MAX_POINTER_BYTES = 4096

    def initialize(root, policy_sha256:, named_source: nil)
      @root = File.realpath(root)
      @policy_sha256 = policy_sha256
      @parent = File.join(@root, '.maintenance')
      @pointer = File.join(@parent, POINTER)
      @transport_sha256 = Maintenance.file_sha('/usr/bin/curl')
      @named_source = named_source
    end

    def direct_response?(receipt)
      receipt['url'].is_a?(String) &&
        receipt['request_sha256'] == Maintenance.digest(nil) && receipt['request_accept'] == '*/*' &&
        receipt['transport'] == 'https' && receipt['transport_sha256'] == @transport_sha256 &&
        !receipt['redirect'] && !receipt['retained_from_packet_sha256'] &&
        AssessmentPacket::SHA.match?(receipt['sha256'].to_s) &&
        receipt['bytes'].is_a?(Integer) && receipt['bytes'].positive?
    end

    def direct_checksum?(receipt)
      direct_response?(receipt) && receipt['url'].end_with?('.sha256') && receipt['bytes'] <= AssessmentCompilerLibraries::MAX_CHECKSUM
    end

    def direct_artifact?(receipt)
      direct_response?(receipt) && receipt['url'].end_with?('.jar', '.aar', '.klib') && receipt['bytes'] <= AssessmentCompilerLibraries::MAPLIBRE_AAR_MAX
    end

    def remember(output, report)
      run = report['run_id']
      return unless RunStore::ID.match?(run.to_s) && output == File.dirname(report_path(run)) &&
        File.realpath(@parent) == @parent && report['operation_state'] == 'assessment_packet_recorded' &&
        report['provider_evidence'].any? { |receipt| direct_checksum?(receipt) || direct_artifact?(receipt) }

      # Inherited receipts still belong to their original packets. Keep the
      # sources that supplied them ahead of unused history.
      used = report.fetch('provider_evidence').filter_map { |receipt| receipt['retained_from_packet_sha256'] }.uniq
      active, older = latest.partition { |reference| used.include?(reference.fetch('packet_sha256')) }
      current = { 'run_id' => run, 'packet_sha256' => report.fetch('packet_sha256') }
      references = (active + [current] + older).uniq { |reference| reference.fetch('run_id') }.take(MAX_SOURCES)
      RunStore.atomic(@pointer, { 'references' => references })
    rescue Failure, SystemCallError
      # Acquisition remains available when the optional pointer cannot be saved.
      nil
    end

    def sources(references = nil)
      named = named_sources
      valid_references(references || (named.empty? ? latest : named.keys)).filter_map { |reference| load_source(reference, named[reference]) }
    end

    def self.named_kotlin_source(path, patch_sha256:, policy_sha256:)
      path = File.expand_path(path)
      owner = File.expand_path('../../../..', path)
      report, file, seal = AssessmentPacket.read(owner, path)
      rows = report.fetch('assessments').select { |row| row['assessment_started'] }
      row = rows.first
      # The packet supplies historical selection and byte identities. Its
      # responses must independently pass the current freshness check on reuse.
      recorded_at = ([report.fetch('created_at')] + report.fetch('provider_evidence').map do |receipt|
        receipt.fetch('retrieved_at')
      end).map { |timestamp| Time.iso8601(timestamp) }.max
      unless rows.one? && row.values_at('component', 'baseline', 'patch_sha256') == ['kotlin', '2.5.0-RC', patch_sha256] &&
             row.dig('release', 'version') == '2.5.0' && report['policy_sha256'] == policy_sha256 &&
             %w[qualification cleanup evidence].all? { |stage| row.dig('stages', stage, 'state') == 'complete' } &&
             recorded_at <= Time.now.utc &&
             AssessmentPacket.verify(owner, file, now: recorded_at).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Named publication source does not verify for this Kotlin pair'
      end

      { 'file' => file, 'run_id' => report.fetch('run_id'), 'packet_sha256' => seal }
    rescue ArgumentError, KeyError, TypeError
      raise Failure, 'Named publication source is malformed'
    end

    private

    def named_sources
      sources = {}; prior = @named_source
      while prior && sources.size < MAX_SOURCES
        file = prior.fetch('file')
        reference = prior.slice('run_id', 'packet_sha256')
        break if sources.key?(reference)

        packet, _file, seal = AssessmentPacket.read(File.expand_path('../../../..', file), file)
        break unless packet.values_at('run_id', 'policy_sha256') == [reference.fetch('run_id'), @policy_sha256] && seal == reference.fetch('packet_sha256')

        sources[reference] = file
        prior = packet.dig('selection', 'kotlin_publications')
      end
      sources
    rescue Failure, KeyError, TypeError, SystemCallError
      sources
    end

    def valid_references(references)
      return [] unless references.is_a?(Array) && references.size <= MAX_SOURCES &&
        references.all? do |reference|
          reference.is_a?(Hash) && reference.keys.sort == %w[packet_sha256 run_id] &&
            RunStore::ID.match?(reference['run_id'].to_s) && AssessmentPacket::SHA.match?(reference['packet_sha256'].to_s)
        end
      return [] unless references.map { |reference| reference.fetch('run_id') }.uniq.size == references.size &&
        references.map { |reference| reference.fetch('packet_sha256') }.uniq.size == references.size

      references
    end

    def load_source(reference, named_file = nil)
      run = reference.fetch('run_id')
      return unless File.realpath(@parent) == @parent

      packet = named_file || report_path(run)
      return load_adopted_aar_source(reference) if !named_file && !File.exist?(packet)

      owner = named_file ? File.expand_path('../../../..', packet) : @root
      report, path, seal = AssessmentPacket.read(owner, packet)
      receipts = report.fetch('provider_evidence')
      return unless seal == reference['packet_sha256'] && report['run_id'] == run &&
        report['policy_sha256'] == @policy_sha256 && (named_file || report['operation_state'] == 'assessment_packet_recorded') &&
        receipts.is_a?(Array) && receipts.size <= MAX_RECEIPTS
      evidence = File.join(File.dirname(path), 'evidence')
      return unless File.realpath(evidence) == evidence

      reusable = receipts.select { |receipt| direct_checksum?(receipt) || direct_artifact?(receipt) }.group_by { |receipt| receipt.fetch('url') }
      { 'reference' => reference.slice('run_id', 'packet_sha256'), 'directory' => evidence,
        'receipts' => reusable.filter_map { |url, rows| [url, rows.first] if rows.one? }.to_h }
    rescue Failure, SystemCallError, JSON::ParserError, KeyError, TypeError, NoMethodError
      nil
    end

    def load_adopted_aar_source(reference)
      directory = File.join(@parent, 'adopted-aar-rehearsals', reference.fetch('run_id'))
      return unless File.realpath(directory) == directory

      report = adopted_aar_json(directory, 'report.json', 'packet_sha256')
      return unless report.values_at('kind', 'state', 'packet_sha256') ==
        ['adopted_android_aar_ownership_rehearsal', 'verified_scoped', reference.fetch('packet_sha256')] &&
        report.dig('binding', 'run_id') == reference.fetch('run_id') &&
        report['adoption_authorized'] == false

      phases = report.fetch('phases')
      return unless phases.keys.sort == %w[baseline candidate] && phases.values.all? do |phase|
        phase['ownership_state'] == 'matched' && phase['verified_members'] == phase['selected_members'] &&
          phase['verified_owners'] == phase['selected_owners'] && phase.fetch('verified_members').positive?
      end

      ledger = adopted_aar_json(directory, 'provider-budget.json', 'sha256')
      checkpoint = adopted_aar_json(directory, 'publication-checkpoint.json', 'packet_sha256')
      return unless ledger['binding'] == report['binding'] && checkpoint['binding'] == report['binding'] &&
        report.fetch('provider_ledger_sha256') == Maintenance.file_sha(File.join(directory, 'provider-budget.json')) &&
        report.fetch('publication_checkpoint_sha256') == checkpoint.fetch('packet_sha256') &&
        checkpoint.dig('queue', 'pending_publications') == 0 &&
        ledger.values_at('request_limit', 'byte_limit') == [384, 256 * 1024 * 1024]

      queue_path = File.join(directory, 'publication-queue.json')
      return unless checkpoint.fetch('queue_sha256') == Maintenance.file_sha(queue_path)

      require_relative 'assessment_publication_queue'
      queue = AssessmentPublicationQueue.read(queue_path)
      receipts = ledger.fetch('receipts')
      return unless receipts.is_a?(Array) && receipts.size <= MAX_RECEIPTS

      aar = receipts.select do |receipt|
        url = receipt['url']
        direct_artifact?(receipt) && url.end_with?('.aar') &&
          queue.dig('responses', url, 'state') == 'success' && queue.dig('responses', url, 'receipt') == receipt
      end.group_by { |receipt| receipt.fetch('url') }
      { 'reference' => reference, 'directory' => directory,
        'receipts' => aar.filter_map { |url, rows| [url, rows.first] if rows.one? }.to_h }
    rescue Failure, SystemCallError, JSON::ParserError, KeyError, TypeError, NoMethodError
      nil
    end

    def adopted_aar_json(directory, name, key)
      file = File.join(directory, name)
      raise Failure, 'Unsafe adopted AAR evidence' unless File.file?(file) && !File.symlink?(file) && File.size(file) <= 8 * 1024 * 1024

      value = JSON.parse(File.read(file))
      raise Failure, 'Adopted AAR evidence digest changed' unless value.fetch(key) == Maintenance.digest(value.except(key))

      value
    end

    def report_path(run)
      File.join(@parent, 'release-assessments', run, 'report.json')
    end

    def latest
      pointer = File.open(@pointer, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |stream|
        stat = stream.stat
        return [] unless stat.file? && stat.size <= MAX_POINTER_BYTES

        body = stream.read(MAX_POINTER_BYTES + 1)
        JSON.parse(body) if body && body.bytesize <= MAX_POINTER_BYTES
      end
      return [] unless pointer.is_a?(Hash)

      valid_references(pointer.fetch('references') { [pointer] })
    rescue SystemCallError, JSON::ParserError
      []
    end
  end
end
