# frozen_string_literal: true

require 'shellwords'
require_relative '../../ios/swift_export_archive_evidence'
require_relative 'assessment_local_klibs'

module Maintenance
  module AssessmentIosAppLinkDriver
    PROOF = 'ios_app_link_driver'
    GAP = 'ios_app_link_driver_bytes_unproven'
    MATCHED = 'ios_app_link_driver_bytes_matched'
    DRIVER = 'Toolchains/XcodeDefault.xctoolchain/usr/bin/clang'
    DRIVER_TOKEN = '{developer}/' + DRIVER
    PRODUCT = 'Build/Products/Debug-iphonesimulator/ios-app.app/ios-app.debug.dylib'
    COMMANDS = AssessmentLocalKlibs::COMMANDS
    ARCHIVE = MobiSwiftExport::ArchiveEvidence
    MAX_BYTES = 128 * 1024 * 1024
    MAX_LOG_BYTES = 32 * 1024 * 1024
    MAX_ARGV_BYTES = 128 * 1024
    SHA = /\A[a-f0-9]{64}\z/
    module_function

    def snapshot(developer, tool: DRIVER, limit: MAX_BYTES)
      path = File.join(developer, tool)
      ARCHIVE.owned_file!(path, [developer])
      return unless File.executable?(path)

      identity, stat = ARCHIVE.read_file(path, limit)
      return unless File.realpath(path) == path

      { 'path' => '{developer}/' + tool, 'identity' => identity, 'stat_sha256' => Maintenance.digest(stat),
        'observed_at_ns' => ARCHIVE.now_ns }
    rescue ARCHIVE::Unavailable, SystemCallError
      nil
    end

    def link_block(text, work, command)
      return unless text.bytesize <= MAX_LOG_BYTES

      derived = File.join(work, ARCHIVE::DERIVED.fetch(command))
      product = File.join(derived, PRODUCT)
      dependency = File.join(derived, ARCHIVE::DEPENDENCY_INFO)
      suffix = " normal (in target 'app' from project 'module')"
      lines = text.lines(chomp: true)
      matching = lines.each_index.select do |index|
        line = lines[index]
        next unless line.start_with?('Ld ') && line.end_with?(suffix) && line.bytesize <= MAX_ARGV_BYTES

        header_path = line.delete_prefix('Ld ').delete_suffix(suffix)
        header_path == product || Shellwords.split(header_path) == [product]
      end
      return unless matching.one?

      index = matching.first
      directory, command_line = lines.values_at(index + 1, index + 2)
      return unless directory&.start_with?('    cd ') && command_line&.start_with?('    ') && command_line.bytesize <= MAX_ARGV_BYTES

      details = lines[index + 3, 129].take_while { |line| !line.strip.empty? }
      { 'argv' => Shellwords.split(command_line), 'details' => details }
    rescue ArgumentError, KeyError
      nil
    end

    def selection(text, work, command, developer)
      block = link_block(text, work, command)
      return unless block

      derived = File.join(work, ARCHIVE::DERIVED.fetch(command))
      product = File.join(derived, PRODUCT)
      dependency = File.join(derived, ARCHIVE::DEPENDENCY_INFO)
      argv = block.fetch('argv')
      return unless argv.first == File.join(developer, DRIVER) &&
        argv.count('-target') == 1 && argv[argv.index('-target') + 1].to_s.match?(/\Aarm64-apple-ios\d+(?:\.\d+)*-simulator\z/) &&
        argv.count('-dynamiclib') == 1 && argv.count('-lMobiNative') == 1 && argv.count('-o') == 1 &&
        argv[argv.index('-o') + 1] == product && argv.count('-dependency_info') == 1 &&
        argv[(argv.index('-dependency_info') - 1), 4] == ['-Xlinker', '-dependency_info', '-Xlinker', dependency]

      { 'driver' => DRIVER_TOKEN, 'linked_product_path' => '{work}' + product.delete_prefix(work),
        'dependency_info_path' => '{work}' + dependency.delete_prefix(work),
        'archive_argument' => '-lMobiNative', 'argv_sha256' => Maintenance.digest(argv) }
    rescue ArgumentError, KeyError
      nil
    end

    def derive(capture, version)
      result = { 'scope' => 'ios_debug_app_libmobinative_link_driver', 'state' => 'incomplete', 'gaps' => [GAP] }
      windows = capture[PROOF]
      archives = capture['swift_export_archive_links']
      return result.merge('reason' => 'app_link_driver_observation_missing') unless windows && windows.keys.sort == COMMANDS.sort &&
        archives && archives.keys.sort == COMMANDS.sort && AssessmentLocalKlibs::VERSIONS.include?(version)

      first = windows.fetch(COMMANDS.first)
      last = windows.fetch(COMMANDS.last)
      return result.merge('reason' => 'app_link_driver_timing_unbound') unless first['end_ns'].is_a?(Integer) &&
        last['start_ns'].is_a?(Integer) && first['end_ns'] <= last['start_ns']

      bindings = COMMANDS.zip(%w[built reused]).map do |command, mode|
        window = windows.fetch(command)
        archive = archives.fetch(command)
        before, after = window.values_at('before', 'after')
        unless valid_snapshot?(before) && valid_snapshot?(after) &&
               before.reject { |key, _| key == 'observed_at_ns' } == after.reject { |key, _| key == 'observed_at_ns' }
          return result.merge('reason' => 'app_link_driver_identity_unbound')
        end
        unless app_link?(window, archive, command, version, mode)
          return result.merge('reason' => 'app_link_driver_selection_unbound')
        end
        stamps = [before['observed_at_ns'], window['start_ns'], archive['linked_at_ns'], window['end_ns'], after['observed_at_ns']]
        return result.merge('reason' => 'app_link_driver_timing_unbound') unless stamps.all? { |time| time.is_a?(Integer) && time.positive? } &&
          stamps.each_cons(2).all? { |a, b| a <= b } && stamps.first < stamps.last

        { 'command' => command, 'archive_mode' => mode, 'before' => before, 'after' => after,
          'selection' => window.fetch('selection'), 'log_sha256' => window.fetch('log_sha256'),
          'archive_link_receipt_sha256' => window.fetch('archive_link_receipt_sha256'),
          'linker_dependency_sha256' => archive.fetch('linker_dependency_sha256'), 'linked_product' => archive.fetch('linked_product') }
      end
      identities = bindings.map { |binding| binding.fetch('before').slice('path', 'identity', 'stat_sha256') }.uniq
      return result.merge('reason' => 'app_link_driver_identity_unbound') unless identities.one?

      result.merge('state' => MATCHED, 'gaps' => [], 'kotlin' => version, 'driver' => identities.first.slice('path', 'identity'), 'bindings' => bindings)
    rescue KeyError, TypeError, NoMethodError
      result.merge('reason' => 'app_link_driver_observation_invalid')
    end

    def valid_snapshot?(sample, path: DRIVER_TOKEN, limit: MAX_BYTES)
      return false unless sample.is_a?(Hash) && sample['path'] == path && SHA.match?(sample['stat_sha256'].to_s)

      identity = sample['identity']
      identity.is_a?(Hash) && SHA.match?(identity['sha256'].to_s) && identity['bytes'].is_a?(Integer) && identity['bytes'].between?(1, limit)
    end

    def app_link?(window, archive, command, version, mode)
      selected = window['selection']
      derived = '{work}/' + ARCHIVE::DERIVED.fetch(command) + '/'
      product = derived + PRODUCT
      archive.values_at('state', 'kotlin', 'mode', 'linked_product_path') == ['app_linked_archive_bytes_matched', version, mode, product] &&
        window['archive_link_receipt_sha256'] == Maintenance.digest(archive) && SHA.match?(window['log_sha256'].to_s) &&
        selected && selected.values_at('driver', 'linked_product_path', 'dependency_info_path', 'archive_argument') ==
          [DRIVER_TOKEN, product, derived + ARCHIVE::DEPENDENCY_INFO, '-lMobiNative'] &&
        SHA.match?(selected['argv_sha256'].to_s) && SHA.match?(archive['linker_dependency_sha256'].to_s)
    end
  end
end
