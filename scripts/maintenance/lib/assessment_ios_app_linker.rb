# frozen_string_literal: true

require_relative 'assessment_ios_app_link_driver'

module Maintenance
  module AssessmentIosAppLinker
    PROOF = 'ios_app_linker'
    GAP = 'ios_app_linker_bytes_unproven'
    MATCHED = 'ios_app_linker_bytes_matched'
    DRIVER = AssessmentIosAppLinkDriver
    LINKER = 'Toolchains/XcodeDefault.xctoolchain/usr/bin/ld'
    LINKER_TOKEN = '{developer}/' + LINKER
    MAX_BYTES = 16 * 1024 * 1024
    module_function

    def snapshot(developer)
      DRIVER.snapshot(developer, tool: LINKER, limit: MAX_BYTES)
    end

    def selection(text, work, command, developer, driver)
      return unless driver

      block = DRIVER.link_block(text, work, command)
      return unless block && block.fetch('argv').count('-v') == 1 &&
        Maintenance.digest(block.fetch('argv')) == driver['argv_sha256']

      details = block.fetch('details')
      return if details.size > 128

      executable = File.join(developer, LINKER)
      children = details.filter_map do |line|
        content = line.lstrip
        next unless content.bytesize <= DRIVER::MAX_ARGV_BYTES && content.start_with?('"', '/') && content.include?('/usr/bin/ld')

        argv = Shellwords.split(content)
        argv if argv.first&.end_with?('/bin/ld')
      end
      return unless children.one? && children.first.first == executable

      argv = children.first
      product, dependency = driver.values_at('linked_product_path', 'dependency_info_path').map { |path| work + path.delete_prefix('{work}') }
      return unless argv.count('-dylib') == 1 && argv.count('-lMobiNative') == 1 && argv.count('-o') == 1 &&
        argv[argv.index('-o') + 1] == product && argv.count('-dependency_info') == 1 &&
        argv[argv.index('-dependency_info') + 1] == dependency && argv.count('-arch') == 1 &&
        argv[argv.index('-arch') + 1] == 'arm64' && argv.count('-platform_version') == 1 &&
        argv[argv.index('-platform_version') + 1] == 'ios-simulator'

      selection = driver.slice('linked_product_path', 'dependency_info_path', 'archive_argument').merge(
        'linker' => LINKER_TOKEN, 'driver_argv_sha256' => driver.fetch('argv_sha256'), 'linker_argv_sha256' => Maintenance.digest(argv))
      if argv.count('-syslibroot') == 1
        sysroot = argv[argv.index('-syslibroot') + 1]
        if sysroot&.start_with?(developer + '/')
          sdk = '{developer}' + sysroot.delete_prefix(developer)
          selection['sdk_stub_sysroot'] = sdk
          selection['libsystem_sysroot'] = sdk if argv.count('-lSystem') == 1
          selection['libcpp_sysroot'] = sdk if argv.count('-lc++') == 1
          selection['libobjc_sysroot'] = sdk if argv.count('-lobjc') == 1
        end
      end
      selection
    rescue ArgumentError, KeyError, NoMethodError
      nil
    end

    def derive(capture, driver)
      result = { 'scope' => 'ios_debug_app_libmobinative_linker_child', 'state' => 'incomplete', 'gaps' => [GAP] }
      windows = capture[PROOF]
      return result.merge('reason' => 'app_linker_observation_missing') unless driver['state'] == DRIVER::MATCHED &&
        windows && windows.keys.sort == DRIVER::COMMANDS.sort

      bindings = driver.fetch('bindings').map do |link|
        command = link.fetch('command')
        window = windows.fetch(command)
        driver_window = capture.fetch(DRIVER::PROOF).fetch(command)
        archive = capture.fetch('swift_export_archive_links').fetch(command)
        before, after = window.values_at('before', 'after')
        unless [before, after].all? { |sample| DRIVER.valid_snapshot?(sample, path: LINKER_TOKEN, limit: MAX_BYTES) } &&
               before.reject { |key, _| key == 'observed_at_ns' } == after.reject { |key, _| key == 'observed_at_ns' }
          return result.merge('reason' => 'app_linker_identity_unbound')
        end
        selected = window['selection']
        keys = %w[linked_product_path dependency_info_path archive_argument]
        unless selected && selected['linker'] == LINKER_TOKEN && selected.values_at(*keys) == link.fetch('selection').values_at(*keys) &&
               selected['driver_argv_sha256'] == link.dig('selection', 'argv_sha256') && DRIVER::SHA.match?(selected['linker_argv_sha256'].to_s) &&
               window['log_sha256'] == link['log_sha256'] && window['driver_observation_sha256'] == Maintenance.digest(driver_window)
          return result.merge('reason' => 'app_linker_selection_unbound')
        end
        stamps = [before['observed_at_ns'], driver_window['start_ns'], archive['linked_at_ns'], driver_window['end_ns'], after['observed_at_ns']]
        return result.merge('reason' => 'app_linker_timing_unbound') unless stamps.all? { |time| time.is_a?(Integer) && time.positive? } &&
          stamps.each_cons(2).all? { |a, b| a <= b } && stamps.first < stamps.last

        link.slice('command', 'archive_mode', 'log_sha256', 'archive_link_receipt_sha256', 'linker_dependency_sha256', 'linked_product')
          .merge('before' => before, 'after' => after, 'selection' => selected)
      end
      identities = bindings.map { |binding| binding.fetch('before').slice('path', 'identity', 'stat_sha256') }.uniq
      return result.merge('reason' => 'app_linker_identity_unbound') unless identities.one?

      result.merge('state' => MATCHED, 'gaps' => [], 'kotlin' => driver.fetch('kotlin'),
        'linker' => identities.first.slice('path', 'identity'), 'bindings' => bindings)
    rescue KeyError, TypeError, NoMethodError
      result.merge('reason' => 'app_linker_observation_invalid')
    end
  end
end
