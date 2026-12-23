# frozen_string_literal: true

require 'open3'
require_relative 'assessment_ios_app_linker'

module Maintenance
  module AssessmentIosSdkStub
    LIBRARIES = {
      'libsystem' => %w[usr/lib/libSystem.tbd usr/lib/libSystem.B.tbd].freeze,
      'libcpp' => %w[usr/lib/libc++.tbd usr/lib/libc++.1.tbd].freeze,
      'libobjc' => %w[usr/lib/libobjc.tbd usr/lib/libobjc.A.tbd].freeze
    }.freeze
    LINKER = AssessmentIosAppLinker
    ARCHIVE = AssessmentIosAppLinkDriver::ARCHIVE
    SDK_ROOT = 'Platforms/iPhoneSimulator.platform/Developer/SDKs'
    SDK_VERSION = /iPhoneSimulator\d+(?:\.\d+)*\.sdk/
    MAX_BYTES = 2 * 1024 * 1024
    SHA = /\A[a-f0-9]{64}\z/
    module_function

    def proof(library)
      "ios_app_#{library}_stub"
    end

    def sdk_path(developer)
      value, status = Open3.capture2({ 'DEVELOPER_DIR' => developer }, '/usr/bin/xcrun', '--sdk', 'iphonesimulator', '--show-sdk-path')
      path = value.strip
      path if status.success? && sdk_layout(developer, path)
    rescue SystemCallError
      nil
    end

    def sdk_layout(developer, sdk)
      return unless sdk && File.realpath(developer) == developer

      root = File.join(developer, SDK_ROOT)
      return unless sdk.match?(%r{\A#{Regexp.escape(root)}/#{SDK_VERSION}\z}) && File.realpath(root) == root

      resolved = File.realpath(sdk)
      return unless resolved == sdk || resolved == File.join(root, 'iPhoneSimulator.sdk')

      resolved
    end

    def snapshots(developer, sdk)
      LIBRARIES.transform_values { |paths| snapshot(developer, sdk, paths) }
    end

    def snapshot(developer, sdk, paths)
      real_sdk = sdk_layout(developer, sdk)
      return unless real_sdk

      stub, resolved_stub = paths
      alias_path = File.join(sdk, stub)
      target = File.join(real_sdk, resolved_stub)
      return unless File.realpath(alias_path) == target

      ARCHIVE.owned_file!(target, [real_sdk])
      aliases = [sdk, alias_path]
      before = aliases.map { |path| ARCHIVE.file_state(File.lstat(path)) }
      identity, stat = ARCHIVE.read_file(target, MAX_BYTES)
      return unless aliases.map { |path| ARCHIVE.file_state(File.lstat(path)) } == before &&
        File.realpath(alias_path) == target && File.realpath(sdk) == real_sdk && File.realpath(target) == target

      { 'sysroot' => token(developer, sdk), 'input_alias' => token(developer, alias_path),
        'resolved_path' => token(developer, target), 'identity' => identity,
        'stat_sha256' => Maintenance.digest([before, stat]), 'observed_at_ns' => ARCHIVE.now_ns }
    rescue ARCHIVE::Unavailable, SystemCallError
      nil
    end

    def dependencies(work, command, developer, sdk, archive)
      real_sdk = sdk_layout(developer, sdk)
      return {} unless real_sdk && archive['state'] == 'app_linked_archive_bytes_matched'

      path = File.join(work, ARCHIVE::DERIVED.fetch(command), ARCHIVE::DEPENDENCY_INFO)
      ARCHIVE.owned_file!(path, [work])
      inputs, products, digest = ARCHIVE.linker_dependency_records(path)
      return {} unless digest == archive['linker_dependency_sha256'] &&
        products == [work + archive.fetch('linked_product_path').delete_prefix('{work}')]

      # Both proofs use the same sealed record. A missing or ambiguous input
      # for one library does not discard the other library's observation.
      LIBRARIES.transform_values do |(stub, resolved_stub)|
        names = [File.basename(stub), File.basename(resolved_stub)]
        candidates = inputs.select { |input| names.include?(File.basename(input)) }
        next unless candidates.one? && [File.join(sdk, stub), File.join(real_sdk, resolved_stub)].include?(candidates.first)

        { 'path' => token(developer, candidates.first), 'linker_dependency_sha256' => digest }
      end
    rescue ARCHIVE::Unavailable, SystemCallError, KeyError
      {}
    end

    def derive(capture, linker, library)
      paths = LIBRARIES.fetch(library)
      key = proof(library)
      result = { 'scope' => "ios_debug_app_selected_#{library}_sdk_stub", 'state' => 'incomplete', 'gaps' => ["#{key}_bytes_unproven"] }
      windows = capture[key]
      return result.merge('reason' => "#{library}_observation_missing") unless linker['state'] == LINKER::MATCHED &&
        windows && windows.keys.sort == AssessmentIosAppLinkDriver::COMMANDS.sort

      bindings = linker.fetch('bindings').map do |link|
        command = link.fetch('command')
        window = windows.fetch(command)
        archive = capture.fetch('swift_export_archive_links').fetch(command)
        driver = capture.fetch(AssessmentIosAppLinkDriver::PROOF).fetch(command)
        linker_observation = capture.fetch(LINKER::PROOF).fetch(command)
        before, after, input = window.values_at('before', 'after', 'dependency_input')
        unless [before, after].all? { |sample| valid_sample?(sample, paths) } &&
               before.reject { |key, _| key == 'observed_at_ns' } == after.reject { |key, _| key == 'observed_at_ns' }
          return result.merge('reason' => "#{library}_identity_unbound")
        end
        unless input && [before['input_alias'], before['resolved_path']].include?(input['path']) &&
               input['linker_dependency_sha256'] == link['linker_dependency_sha256'] &&
               before['sysroot'] == link.dig('selection', "#{library}_sysroot") &&
               window['linker_observation_sha256'] == Maintenance.digest(linker_observation)
          return result.merge('reason' => "#{library}_dependency_unbound")
        end

        stamps = [before['observed_at_ns'], driver['start_ns'], archive['linked_at_ns'], driver['end_ns'], after['observed_at_ns']]
        return result.merge('reason' => "#{library}_timing_unbound") unless stamps.all? { |time| time.is_a?(Integer) && time.positive? } &&
          stamps.each_cons(2).all? { |a, b| a <= b } && stamps.first < stamps.last

        link.slice('command', 'archive_mode', 'linked_product', 'archive_link_receipt_sha256')
          .merge('before' => before, 'after' => after, 'dependency_input' => input)
      end
      samples = bindings.map { |binding| binding.fetch('before').slice('resolved_path', 'identity', 'stat_sha256') }.uniq
      return result.merge('reason' => "#{library}_identity_unbound") unless samples.one?

      result.merge('state' => "#{key}_bytes_matched", 'gaps' => [], 'kotlin' => linker.fetch('kotlin'),
        'stub' => samples.first.slice('resolved_path', 'identity'), 'bindings' => bindings)
    rescue KeyError, TypeError, NoMethodError
      result.merge('reason' => "#{library}_observation_invalid")
    end

    def token(developer, path)
      '{developer}' + path.delete_prefix(developer)
    end

    def valid_sample?(sample, paths)
      return false unless sample.is_a?(Hash) && SHA.match?(sample['stat_sha256'].to_s)

      root = "{developer}/#{SDK_ROOT}/"
      sysroot = sample['sysroot']
      leaf = sample['resolved_path']
      identity = sample['identity']
      stub, resolved_stub = paths
      sysroot.to_s.match?(%r{\A#{Regexp.escape(root)}#{SDK_VERSION}\z}) &&
        sample['input_alias'] == sysroot + '/' + stub &&
        [sysroot + '/' + resolved_stub, root + 'iPhoneSimulator.sdk/' + resolved_stub].include?(leaf) &&
        identity.is_a?(Hash) && SHA.match?(identity['sha256'].to_s) && identity['bytes'].is_a?(Integer) && identity['bytes'].between?(1, MAX_BYTES)
    end
  end
end
