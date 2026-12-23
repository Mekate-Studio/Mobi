# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require 'tempfile'
require 'tmpdir'
require_relative 'native_stdlib_evidence'
require_relative 'skparagraph_evidence'

module MobiSwiftExport
  module ArchiveEvidence
    class Unavailable < StandardError; end

    SCHEMA = 1
    MAX_FILE = 256 * 1024 * 1024
    MAX_INPUT_BYTES = 256 * 1024 * 1024
    MAX_INPUTS = 96
    MAX_RECORD = 1024 * 1024
    OBSERVATIONS = %w[archive implicit_stdlib_observation platform_klib_observation skparagraph_observation].freeze
    OUTPUT = 'build/swift-export/Debug-iphonesimulator'
    DERIVED = { 'ios-test' => 'build/xcode-derived-data-cli-tests', 'ios-build-debug' => 'build/xcode-derived-data-cli-debug' }.freeze
    DEPENDENCY_INFO = 'Build/Intermediates.noindex/module.build/Debug-iphonesimulator/app.build/Objects-normal/arm64/ios-app_dependency_info.dat'
    module_function

    def now_ns
      Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond)
    end

    def timestamp(time)
      time.to_i * 1_000_000_000 + time.nsec
    end

    def file_state(stat)
      [stat.dev, stat.ino, stat.mode, stat.size, timestamp(stat.mtime), timestamp(stat.ctime)]
    end

    def owned_file!(path, roots)
      unless File.file?(path) && File.realpath(path) == path && roots.any? { |root| path.start_with?(root + '/') }
        raise Unavailable, 'swift_archive_file_outside_owned_roots'
      end
    end

    def read_file(path, limit, copy: nil, allow_empty: false)
      hash = Digest::SHA256.new
      size = 0
      state = nil
      File.open(path, File::RDONLY | File::NOFOLLOW) do |file|
        before = file.stat
        minimum = allow_empty ? 0 : 1
        raise Unavailable, 'swift_archive_file_size_limit' unless before.file? && before.size.between?(minimum, limit)

        state = file_state(before)
        while (chunk = file.read(128 * 1024))
          size += chunk.bytesize
          raise Unavailable, 'swift_archive_file_size_limit' if size > limit

          hash.update(chunk)
          copy.write(chunk) if copy
        end
        unless size == before.size && file_state(file.stat) == state && file_state(File.lstat(path)) == state
          raise Unavailable, 'swift_archive_file_changed'
        end
      end
      [{ 'sha256' => hash.hexdigest, 'bytes' => size }, state]
    end

    def read_record(path)
      return unless File.file?(path) && !File.symlink?(path) && File.size(path).between?(1, MAX_RECORD)

      JSON.parse(File.binread(path, MAX_RECORD + 1))
    rescue JSON::ParserError
      nil
    end

    def atomic_record(path, value)
      Tempfile.create('.swift-archive-', File.dirname(path)) do |file|
        file.write(JSON.pretty_generate(value) + "\n")
        file.flush
        File.rename(file.path, path)
      end
    end

    def inputs(args, files, roots)
      unless files.size.between?(1, MAX_INPUTS) && files.uniq == files
        raise Unavailable, 'swift_archive_input_selection_limit'
      end

      bytes = 0
      rows = args.each_with_index.map do |argument, index|
        next unless files.include?(argument)

        role = argument.end_with?('.klib') && args[index - 1] == '-library' ? 'library' : 'bridge_source'
        unless role == 'library' || argument.end_with?('.kt')
          raise Unavailable, 'swift_archive_unexpected_input_argument'
        end

        owned_file!(argument, roots)
        identity = read_file(argument, MAX_INPUT_BYTES - bytes).first
        bytes += identity.fetch('bytes')
        { 'argument_index' => index, 'role' => role, 'path' => argument, 'identity' => identity }
      end.compact
      unless rows.map { |row| row.fetch('path') }.sort == files.sort
        raise Unavailable, 'swift_archive_input_selection_limit'
      end

      rows
    end

    def compiler_identity(native)
      %w[bin/konanc bin/run_konan konan/lib/kotlin-native-compiler-embeddable.jar].to_h do |name|
        file = File.join(native, name)
        owned_file!(file, [native])
        [name, read_file(file, MAX_FILE).first]
      end
    end

    def reuse?(cached, expected, archive, platforms: nil)
      body = cached && cached['archive_receipt']
      return false unless body.is_a?(Hash) &&
                          body.reject { |key, _value| OBSERVATIONS.include?(key) } == expected &&
                          (!expected.key?('implicit_stdlib_input') || NativeStdlibEvidence.verified?(body)) &&
                          (!expected.key?('platform_klib_inventory') || platforms && NativeStdlibEvidence.verified_platforms?(body, platforms)) &&
                          cached['archive_sha256'] == body.dig('archive', 'sha256') &&
                          File.file?(archive) && !File.symlink?(archive) && (File.stat(archive).mode & 0o222).zero?

      read_file(archive, MAX_FILE).first == body['archive'] &&
        (!expected.key?('skparagraph_input') || SkparagraphEvidence.recheck(body, archive))
    rescue Unavailable, SystemCallError
      false
    end

    def build(args, files:, native:, version:, sdk:, roots:, output:, observe_native_libraries: false)
      archive = File.join(output, 'Package/libMobiNative.a')
      stamp = File.join(output, 'native-cache.json')
      use = File.join(output, 'native-use.json')
      rows = inputs(args, files, roots)
      hashes = rows.to_h { |row| [row.fetch('path'), row.dig('identity', 'sha256')] }
      signature = Digest::SHA256.hexdigest(JSON.generate([args, sdk, files.map { |file| [file, hashes.fetch(file)] }]))
      expected = { 'schema' => SCHEMA, 'kotlin' => version, 'target' => 'ios_simulator_arm64', 'sdk' => sdk,
                   'inputs' => rows, 'compiler' => compiler_identity(native),
                   'argv_sha256' => Digest::SHA256.hexdigest(JSON.generate(args)) }
      if observe_native_libraries
        stdlib = NativeStdlibEvidence.snapshot(native)
        platforms = NativeStdlibEvidence.platform_snapshot(native)
        expected['implicit_stdlib_input'] = stdlib && stdlib.fetch('identity')
        expected['platform_klib_inventory'] = platforms && platforms.fetch('identity')
        skiko = SkparagraphEvidence.selected(rows)
        expected['skparagraph_input'] = skiko.fetch('path') if skiko
      end
      cached = read_record(stamp)
      reused = reuse?(cached, expected, archive, platforms: platforms) &&
        (!observe_native_libraries || [stdlib, platforms].all? { |snapshot| NativeStdlibEvidence.stable?(snapshot) })
      if reused
        puts '[swift-export] Reusing native archive receipt for unchanged inputs'
        receipt = cached.fetch('archive_receipt')
      else
        # The actual invocation receives private read-only copies. The published
        # archive and receipt replace prior evidence only after a successful compile.
        receipt = Dir.mktmpdir('.native-archive-', output) do |temporary|
          actual = args.dup
          copies = rows.map do |row|
            position = row.fetch('argument_index')
            folder = File.join(temporary, position.to_s)
            Dir.mkdir(folder, 0o700)
            source = row.fetch('path')
            copy = File.join(folder, File.basename(source))
            observed = File.open(copy, 'wb', 0o600) { |stream| read_file(source, MAX_FILE, copy: stream).first }
            raise Unavailable, 'swift_archive_input_changed' unless observed == row.fetch('identity')

            File.chmod(0o400, copy)
            actual[position] = copy
            [copy, observed]
          end
          actual[args.index('-o') + 1] = File.join(temporary, 'MobiNative')
          token = NativeStdlibEvidence.token if stdlib || platforms
          log = yield actual, token
          stdlib_observation = NativeStdlibEvidence.confirm(log, token, native, stdlib) if token
          platform_observation = NativeStdlibEvidence.confirm_platforms(log, token, native, platforms) if token
          unless copies.all? { |file, identity| read_file(file, MAX_FILE).first == identity } &&
                 compiler_identity(native) == expected.fetch('compiler')
            raise Unavailable, 'swift_archive_compiler_inputs_changed'
          end

          product = File.join(temporary, 'libMobiNative.a')
          skparagraph = SkparagraphEvidence.confirm(log, token, actual.fetch(skiko.fetch('argument_index')), product) if skiko && token
          identity = read_file(product, MAX_FILE).first
          File.chmod(0o444, product)
          File.rename(product, archive)
          result = expected.merge('archive' => identity)
          result['implicit_stdlib_observation'] = stdlib_observation if stdlib_observation
          result['platform_klib_observation'] = platform_observation if platform_observation
          result['skparagraph_observation'] = skparagraph if skparagraph
          result
        end
        atomic_record(stamp, { 'signature' => signature, 'archive_sha256' => receipt.dig('archive', 'sha256'),
          'argv' => args, 'sdk' => sdk, 'archive_receipt' => receipt })
      end

      identity, state = read_file(archive, MAX_FILE)
      raise Unavailable, 'swift_archive_output_changed' unless identity == receipt.fetch('archive')

      atomic_record(use, { 'schema' => SCHEMA, 'mode' => reused ? 'reused' : 'built',
        'observed_at_ns' => now_ns, 'archive_state' => state, 'receipt_sha256' => Digest::SHA256.file(stamp).hexdigest })
    end

    def linker_dependency_records(path)
      bytes = File.binread(path, MAX_RECORD + 1)
      if bytes.bytesize > MAX_RECORD || !bytes.start_with?("\0@(#)PROGRAM:ld ".b) || !bytes.end_with?("\0")
        raise Unavailable, 'swift_archive_unsupported_linker_record'
      end

      # Apple ld writes one opcode byte per NUL-terminated record. The first
      # opcode is NUL itself, followed by the version string and its terminator.
      _blank, _version, *rows = bytes.split("\0")
      inputs = rows.select { |row| row.getbyte(0) == 0x10 }.map { |row| row.byteslice(1..-1) }
      products = rows.select { |row| row.getbyte(0) == 0x40 }.map { |row| row.byteslice(1..-1) }
      [inputs, products, Digest::SHA256.hexdigest(bytes)]
    end

    def linker_record(path, archive, product_root)
      inputs, products, digest = linker_dependency_records(path)
      archives = inputs.select { |item| File.basename(item) == File.basename(archive) }
      expected = %w[ios-app ios-app.debug.dylib].map { |name| File.join(product_root, name) }
      unless archives.uniq == [archive] && products.one? && expected.include?(products.first)
        raise Unavailable, 'swift_archive_app_link_selection_mismatch'
      end

      [products.first, digest]
    end

    def linked_archive(work, command, start_ns)
      output = File.join(work, OUTPUT)
      derived = File.join(work, DERIVED.fetch(command))
      archive = File.join(output, 'Package/libMobiNative.a')
      stamp = File.join(output, 'native-cache.json')
      observed = File.join(output, 'native-use.json')
      dependency = File.join(derived, DEPENDENCY_INFO)
      [archive, stamp, observed, dependency].each { |file| owned_file!(file, [work]) }
      stored = read_record(stamp).fetch('archive_receipt')
      use = read_record(observed)
      used_at = use.fetch('observed_at_ns')
      linked_at = timestamp(File.mtime(dependency))
      unless use['schema'] == SCHEMA && stored['schema'] == SCHEMA && %w[built reused].include?(use['mode']) &&
             used_at.between?(start_ns, linked_at) && linked_at <= now_ns &&
             use['receipt_sha256'] == Digest::SHA256.file(stamp).hexdigest
        raise Unavailable, 'swift_archive_receipt_or_link_stale'
      end

      product, dependency_sha256 = linker_record(dependency, archive, File.join(derived, 'Build/Products/Debug-iphonesimulator/ios-app.app'))
      owned_file!(product, [derived])
      identity, state = read_file(archive, MAX_FILE)
      unless identity == stored.fetch('archive') && state == use.fetch('archive_state') &&
             (File.stat(archive).mode & 0o222).zero?
        raise Unavailable, 'swift_archive_output_changed'
      end

      result = { 'state' => 'app_linked_archive_bytes_matched', 'mode' => use.fetch('mode'), 'kotlin' => stored.fetch('kotlin'),
        'inputs' => stored.fetch('inputs').group_by { |row| row.fetch('role') }.transform_values(&:size),
        'archive' => identity, 'receipt_sha256' => use.fetch('receipt_sha256'),
        'linker_dependency_sha256' => dependency_sha256, 'linked_at_ns' => linked_at,
        'linked_product_path' => '{work}' + product.delete_prefix(work), 'linked_product' => read_file(product, MAX_FILE).first }
      if NativeStdlibEvidence.verified?(stored)
        result['implicit_stdlib'] = { 'state' => 'matched', 'identity' => stored.fetch('implicit_stdlib_input'),
          'fresh_compiler_cache' => 'none_selected' }
      end
      if NativeStdlibEvidence.verified_platforms?(stored)
        result['platform_klibs'] = stored.fetch('platform_klib_observation').merge('state' => 'matched')
      end
      if SkparagraphEvidence.verified?(stored)
        result['skparagraph'] = stored.fetch('skparagraph_observation').merge('state' => 'matched',
          'klib' => SkparagraphEvidence.selected(stored.fetch('inputs')).fetch('identity'))
      end
      result
    rescue Unavailable, SystemCallError, KeyError, TypeError, NoMethodError => error
      { 'state' => 'incomplete', 'reason' => error.is_a?(Unavailable) ? error.message : 'swift_archive_link_evidence_unavailable' }
    end
  end
end
