# frozen_string_literal: true

require 'find'
require 'securerandom'

module MobiSwiftExport
  module NativeStdlibEvidence
    PATH = 'klib/common/stdlib'
    MAX_ENTRIES = 2048
    MAX_BYTES = 64 * 1024 * 1024
    OBSERVATION = 'bundled_stdlib_selected_without_compiler_cache'
    module_function

    # This directory is owned by the phase. Include directory entries in the
    # stability check so an added or replaced child invalidates the observation.
    def snapshot(native)
      root = File.join(native, PATH)
      return unless File.directory?(root) && File.realpath(root) == root

      identities = []
      states = {}
      bytes = 0
      Find.find(root, ignore_error: false) do |file|
        return if states.size >= MAX_ENTRIES

        stat = File.lstat(file)
        state = ArchiveEvidence.file_state(stat)
        states[file] = state
        next if stat.directory?
        return unless stat.file? && stat.size <= MAX_BYTES - bytes

        identity, measured_state = ArchiveEvidence.read_file(file, MAX_BYTES - bytes, allow_empty: true)
        return unless measured_state == state

        identities << [file.delete_prefix(root + '/'), identity]
        bytes += identity.fetch('bytes')
      end
      return if identities.empty? || bytes.zero?

      result = { 'identity' => { 'path' => PATH, 'sha256' => Digest::SHA256.hexdigest(JSON.generate(identities.sort)),
        'bytes' => bytes, 'files' => identities.size }, 'states' => states }
      result if stable?(result)
    rescue ArchiveEvidence::Unavailable, SystemCallError
      nil
    end

    def stable?(snapshot)
      snapshot.fetch('states').all? { |file, state| ArchiveEvidence.file_state(File.lstat(file)) == state }
    rescue SystemCallError
      false
    end

    def token
      SecureRandom.hex(16)
    end

    def confirm(output, token, native, before)
      return unless output.is_a?(String) && before && token

      prefix = "MOBI_NATIVE_STDLIB #{token} "
      rows = output.each_line.select { |line| line.start_with?(prefix) }
        .map { |line| line.delete_prefix(prefix).chomp }
      expected = ["source #{File.join(native, PATH)}", 'stdlib-cache-count 0', 'link-cache-counts 0,0']
      return unless rows.size <= 16 && rows.uniq.sort == expected.sort && before == snapshot(native)

      OBSERVATION
    end

    def verified?(receipt)
      identity = receipt['implicit_stdlib_input']
      receipt['implicit_stdlib_observation'] == OBSERVATION && identity.is_a?(Hash) && identity['path'] == PATH &&
        identity['sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) &&
        identity['files'].is_a?(Integer) && identity['files'].between?(1, MAX_ENTRIES) &&
        identity['bytes'].is_a?(Integer) && identity['bytes'].between?(1, MAX_BYTES)
    end
  end
end
