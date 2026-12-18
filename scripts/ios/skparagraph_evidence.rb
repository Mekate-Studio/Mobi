# frozen_string_literal: true

require 'open3'

module MobiSwiftExport
  module SkparagraphEvidence
    OWNER = %r{/\.m2\.cache/org/jetbrains/skiko/skiko-iossimulatorarm64/(?<version>[0-9A-Za-z.-]+)/skiko-iossimulatorarm64-\k<version>\.klib\z}
    SHA256 = /\A[0-9a-f]{64}\z/
    MEMBER = /\Alibskparagraph\.[A-Za-z0-9._+-]{1,120}\.o\z/
    MAX_ARCHIVE = 4 * 1024 * 1024
    MAX_MEMBERS = 256
    module_function

    def selected(rows)
      matches = rows.select { |row| row['role'] == 'library' && OWNER.match?(row.fetch('path')) }
      matches.first if matches.one?
    end

    def inspect_members(klib, archive, identity)
      script = File.join(__dir__, 'inspect_skparagraph.py')
      output, status = Open3.capture2('/usr/bin/python3', script, klib, archive, identity.fetch('sha256'), identity.fetch('bytes').to_s)
      JSON.parse(output) if status.success? && output.bytesize <= 128 * 1024
    rescue JSON::ParserError, SystemCallError
      nil
    end

    def confirm(log, token, klib, archive)
      rows = NativeStdlibEvidence.observation_rows(log, token, unique: false)
      return unless rows && rows.none? { |row| row.start_with?('skparagraph-error ') }

      before = rows.grep(/\Askparagraph-before /)
      after = rows.grep(/\Askparagraph-after /)
      return unless before.one? && after.one? && before.first.delete_prefix('skparagraph-before ') == after.first.delete_prefix('skparagraph-after ')

      hash, bytes, filelist, target = before.first.delete_prefix('skparagraph-before ').split("\t", 4)
      return unless target == archive && SHA256.match?(hash.to_s) && SHA256.match?(filelist.to_s) && /\A[1-9][0-9]{0,6}\z/.match?(bytes.to_s)

      identity = { 'sha256' => hash, 'bytes' => bytes.to_i }
      result = inspect_members(klib, archive, identity)
      result.merge('archiver' => 'libtool', 'arch' => 'arm64', 'filelist_sha256' => filelist) if result
    end

    def verified?(receipt)
      owner = selected(receipt.fetch('inputs'))
      observation = receipt['skparagraph_observation']
      return false unless owner && receipt['skparagraph_input'] == owner.fetch('path') && observation.is_a?(Hash) &&
                          observation.values_at('archiver', 'arch') == %w[libtool arm64] &&
                          SHA256.match?(observation['filelist_sha256'].to_s)

      identity = observation['embedded_archive']
      entries = observation['members']
      return false unless identity.is_a?(Hash) && SHA256.match?(identity['sha256'].to_s) &&
                          identity['bytes'].is_a?(Integer) && identity['bytes'].between?(1, MAX_ARCHIVE) &&
                          entries.is_a?(Array) && entries.size.between?(1, MAX_MEMBERS)

      return false unless entries.all? do |item|
        item.is_a?(Hash) && MEMBER.match?(item['name'].to_s) && SHA256.match?(item['sha256'].to_s) &&
          item['index'].is_a?(Integer) && item['index'].between?(0, 8191) &&
          item['bytes'].is_a?(Integer) && item['bytes'].between?(12, MAX_ARCHIVE)
      end

      names = entries.map { |item| item['name'] }
      names == names.uniq.sort && entries.map { |item| item['index'] }.uniq.size == entries.size &&
        entries.sum { |item| item['bytes'] } <= identity.fetch('bytes')
    end

    def recheck(receipt, archive)
      return false unless verified?(receipt)

      observation = receipt.fetch('skparagraph_observation')
      klib = receipt.fetch('skparagraph_input')
      inspect_members(klib, archive, observation.fetch('embedded_archive')) == observation.slice('embedded_archive', 'members')
    end
  end
end
