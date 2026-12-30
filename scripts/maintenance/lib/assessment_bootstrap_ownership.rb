# frozen_string_literal: true

require_relative 'assessment_ownership'

module Maintenance
  # The distribution attests to the member bytes. Its independently reviewed
  # attribution supplies advisory coordinates for those same bytes.
  module AssessmentBootstrapOwnership
    BASE = '.maintenance/toolchain-owner-evidence'
    RECEIPT_LIMIT = 256 * 1024
    ATTRIBUTION_LIMIT = 4 * 1024 * 1024
    MAX_MEMBERS = 1024
    module_function

    def references(source, version, attribution_path: nil)
      empty = { 'state' => 'unavailable', 'members' => {} }
      return empty unless version.to_s.match?(/\A\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?\z/)

      policy = read_source(source, 'maintenance-kotlin-toolchains.json', RECEIPT_LIMIT)
      pin = policy.dig('versions', version, 'distribution_sha256')
      return empty unless pin.to_s.match?(/\A[0-9a-f]{64}\z/)

      receipts = source.files.keys.grep(%r{\Adocs/maintenance/evidence/\d{4}-\d{2}-\d{2}-toolchain-[0-9]+-dependencies\.json\z})
      options = receipts.filter_map do |path|
        receipt = read_source(source, path, RECEIPT_LIMIT)
        archive = receipt['candidate_archive']
        next unless archive&.fetch('sha256') == pin && archive.fetch('url').end_with?("/#{version}/kotlin-cli-#{version}-dist.tgz")

        digest = receipt.dig('retained_raw_evidence_sha256', version + '-attribution.json')
        [path, digest, archive] if digest.to_s.match?(/\A[0-9a-f]{64}\z/)
      end
      return empty unless options.one?

      relative, digest, archive = options.first
      path = attribution_path ? File.expand_path(attribution_path) : File.join(source.root, BASE, pin, 'attribution.json')
      data = read_json(path, ATTRIBUTION_LIMIT, digest)
      unless data['version'] == version && data.fetch('archive').values_at('sha256', 'bytes') == archive.values_at('sha256', 'bytes')
        return empty
      end

      rows = data.fetch('jars')
      return empty unless rows.is_a?(Array) && rows.size.between?(1, MAX_MEMBERS) && rows.map { |row| row.fetch('member') }.uniq.size == rows.size

      members = rows.filter_map do |row|
        member = row.fetch('member')
        next unless member.match?(%r{\A(?:[\w.+-]+/)+[\w.+-]+\.jar\z}) && (member.split('/') & %w[. ..]).empty?

        identity = row.fetch('identity')
        AssessmentOwnership.identity!(identity)
        component = case row['state']
                    when 'maven_byte_reference'
                      row.fetch('component').slice('kind', 'group', 'name', 'version')
                    when 'source_module_correspondence'
                      next unless row.dig('source', 'evidence_kind') == 'registered_source_module_and_embedded_metadata_correspondence_not_reproducible_attestation'

                      { 'kind' => 'maven', 'group' => 'org.jetbrains.kotlin', 'name' => 'kotlin-cli', 'version' => version }
                    else
                      next
                    end
        UpgradeGraph.component!(component)
        [member, { 'identity' => identity.slice('sha256', 'bytes'), 'component' => component.slice('group', 'name', 'version'),
          'authority' => row.fetch('state') }]
      end.to_h
      { 'state' => 'collected', 'version' => version, 'source_receipt' => relative, 'distribution_sha256' => pin,
        'attribution_sha256' => digest, 'members' => members }
    rescue Failure, KeyError, TypeError, NoMethodError, SystemCallError, JSON::ParserError
      empty
    end

    def read_source(source, relative, limit)
      expected = source.files.fetch(relative).fetch('sha256')
      read_json(File.join(source.root, relative), limit, expected)
    end

    def read_json(path, limit, digest)
      raise Failure, 'unsafe_bootstrap_ownership_evidence' unless File.realpath(path) == path

      File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
        before = file.stat
        raise Failure, 'unsafe_bootstrap_ownership_evidence' unless before.file? && before.size.between?(1, limit)

        bytes = file.read(before.size + 1)
        raise Failure, 'bootstrap_ownership_bytes_changed' unless bytes&.bytesize == before.size && Digest::SHA256.hexdigest(bytes) == digest

        JSON.parse(bytes)
      end
    end

    def bind(ownership, references)
      return [] unless references['state'] == 'collected'

      version = references.fetch('version')
      prefix = "bootstrap/kotlin-cli-#{version}/"
      ownership.fetch('archives').filter_map do |archive|
        next unless archive['selection_observed'] && archive['scope'] == 'cache' && archive.fetch('path').start_with?(prefix)

        member = archive.fetch('path').delete_prefix(prefix)
        reference = references.fetch('members')[member]
        next unless reference && reference.fetch('identity') == archive.fetch('identity')

        archive.slice('scope', 'path', 'identity', 'selected_references').merge(reference.slice('component', 'authority'))
      end
    end
  end
end
