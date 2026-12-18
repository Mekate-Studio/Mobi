# frozen_string_literal: true

require 'find'
require 'securerandom'

module MobiSwiftExport
  module NativeStdlibEvidence
    PATH = 'klib/common/stdlib'
    MAX_ENTRIES = 2048
    MAX_BYTES = 64 * 1024 * 1024
    OBSERVATION = 'bundled_stdlib_selected_without_compiler_cache'
    PLATFORM_ROOT = 'klib/platform/ios_simulator_arm64'
    PLATFORM_NAME = /\Aorg\.jetbrains\.kotlin\.native\.platform\.[A-Za-z0-9_]{1,80}\z/
    MAX_PLATFORMS = 256
    MAX_PLATFORM_ENTRIES = 8192
    module_function

    # This directory is owned by the phase. Include directory entries in the
    # stability check so an added or replaced child invalidates the observation.
    def snapshot(native, relative = PATH, max_entries: MAX_ENTRIES, max_bytes: MAX_BYTES)
      root = File.join(native, relative)
      return unless File.directory?(root) && File.realpath(root) == root

      identities = []
      states = {}
      bytes = 0
      Find.find(root, ignore_error: false) do |file|
        return if states.size >= max_entries

        stat = File.lstat(file)
        state = ArchiveEvidence.file_state(stat)
        states[file] = state
        next if stat.directory?
        return unless stat.file? && stat.size <= max_bytes - bytes

        identity, measured_state = ArchiveEvidence.read_file(file, max_bytes - bytes, allow_empty: true)
        return unless measured_state == state

        identities << [file.delete_prefix(root + '/'), identity]
        bytes += identity.fetch('bytes')
      end
      return if identities.empty? || bytes.zero?

      result = { 'identity' => { 'path' => relative, 'sha256' => Digest::SHA256.hexdigest(JSON.generate(identities.sort)),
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

    def observation_rows(output, token, unique: true)
      return unless output.is_a?(String) && token

      prefix = "MOBI_NATIVE_STDLIB #{token} "
      rows = []
      output.each_line do |line|
        next unless line.start_with?(prefix)
        return if rows.size == 16 || line.bytesize > 32 * 1024

        rows << line.delete_prefix(prefix).chomp
      end
      (unique ? rows.uniq : rows) unless rows.any? { |row| row.start_with?('error ') }
    end

    def confirm(output, token, native, before)
      rows = observation_rows(output, token)
      return unless rows && before

      expected = ["source #{File.join(native, PATH)}", 'stdlib-cache-count 0', 'link-cache-counts 0,0']
      actual = rows.select { |row| row.start_with?('source ', 'stdlib-cache-count ', 'link-cache-counts ') }
      return unless actual.sort == expected.sort && before == snapshot(native)

      OBSERVATION
    end

    def verified?(receipt)
      identity = receipt['implicit_stdlib_input']
      receipt['implicit_stdlib_observation'] == OBSERVATION && identity.is_a?(Hash) && identity['path'] == PATH &&
        identity['sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) &&
        identity['files'].is_a?(Integer) && identity['files'].between?(1, MAX_ENTRIES) &&
        identity['bytes'].is_a?(Integer) && identity['bytes'].between?(1, MAX_BYTES)
    end

    # Fingerprint the bounded simulator library inventory before resolution.
    # The receipt records the selected subset and the inventory digest so a
    # warm build also checks for changes that could affect resolution.
    def platform_snapshot(native)
      root = File.join(native, PLATFORM_ROOT)
      return unless File.directory?(root) && File.realpath(root) == root

      states = { root => ArchiveEvidence.file_state(File.lstat(root)) }
      names = Dir.each_child(root).take(MAX_PLATFORMS + 1).sort
      return unless names.size.between?(1, MAX_PLATFORMS) && names.all? { |name| PLATFORM_NAME.match?(name) }

      bytes = 0
      libraries = names.to_h do |name|
        library = snapshot(native, File.join(PLATFORM_ROOT, name),
          max_entries: MAX_PLATFORM_ENTRIES - states.size, max_bytes: MAX_BYTES - bytes)
        return unless library

        identity = library.fetch('identity')
        states.merge!(library.fetch('states'))
        bytes += identity.fetch('bytes')
        [name, identity]
      end
      result = { 'identity' => { 'path' => PLATFORM_ROOT, 'sha256' => Digest::SHA256.hexdigest(JSON.generate(libraries)),
        'libraries' => libraries.size, 'bytes' => bytes }, 'libraries' => libraries, 'states' => states }
      result if stable?(result)
    rescue SystemCallError
      nil
    end

    def confirm_platforms(output, token, native, before)
      rows = observation_rows(output, token)
      return unless rows && before && rows.include?("source #{File.join(native, PATH)}")

      sources = rows.select { |row| row.start_with?('platform-sources ') }
      cache = rows.select { |row| row.start_with?('platform-cache-count ', 'link-cache-counts ', 'platform-error ') }
      return unless sources.one? && cache.sort == ['link-cache-counts 0,0', 'platform-cache-count 0']

      names = sources.first.delete_prefix('platform-sources ').split("\t", -1)
      return unless names == names.uniq.sort && names.all? { |name| before.fetch('libraries').key?(name) }
      return unless before == platform_snapshot(native)

      { 'libraries' => before.fetch('libraries').values_at(*names), 'fresh_compiler_cache' => 'none_selected' }
    end

    def verified_platforms?(receipt, snapshot = nil)
      observation = receipt['platform_klib_observation']
      libraries = observation.is_a?(Hash) && observation['libraries']
      return false unless receipt['platform_klib_inventory'].is_a?(Hash) && libraries.is_a?(Array) &&
                          libraries.size <= MAX_PLATFORMS && observation['fresh_compiler_cache'] == 'none_selected'

      names = libraries.map do |library|
        path = library.is_a?(Hash) && library['path']
        return false unless path.is_a?(String) && path.start_with?(PLATFORM_ROOT + '/') &&
                            library['sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) &&
                            library['bytes'].is_a?(Integer) && library['bytes'].between?(1, MAX_BYTES) &&
                            library['files'].is_a?(Integer) && library['files'].between?(1, MAX_PLATFORM_ENTRIES)

        path.delete_prefix(PLATFORM_ROOT + '/')
      end
      names == names.uniq.sort && names.all? { |name| PLATFORM_NAME.match?(name) } &&
        (!snapshot || snapshot.fetch('identity') == receipt['platform_klib_inventory'] &&
          snapshot.fetch('libraries').values_at(*names) == libraries)
    end
  end
end
