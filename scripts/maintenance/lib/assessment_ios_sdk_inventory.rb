# frozen_string_literal: true

require 'find'
require_relative 'assessment_ios_sdk_stub'

module Maintenance
  module AssessmentIosSdkInventory
    PROOF = 'ios_app_sdk_stub_inventory'
    GAP = 'ios_app_sdk_stub_inventory_unproven'
    MATCHED = 'ios_app_sdk_stub_inventory_bytes_matched'
    STUB = AssessmentIosSdkStub
    ARCHIVE = STUB::ARCHIVE
    LINKER = STUB::LINKER
    DRIVER = AssessmentIosAppLinkDriver
    MAX_ENTRIES = 24_000
    MAX_STUBS = 2_048
    MAX_BYTES = 256 * 1024 * 1024
    MAX_FILE = 16 * 1024 * 1024
    RELATIVE = %r{\A(?:[A-Za-z0-9_.+@ -]+/)*[A-Za-z0-9_.+@ -]+\.tbd\z}
    module_function

    def relative_stub?(relative)
      relative.is_a?(String) && relative.bytesize <= 512 && RELATIVE.match?(relative) &&
        (relative.split('/') & %w[. ..]).empty?
    end

    def stub_state(root, relative, remaining, files)
      return unless relative_stub?(relative)

      path = File.join(root, relative)
      target = File.realpath(path)
      resolved = target.delete_prefix(root + '/')
      return if resolved == target || !relative_stub?(resolved)

      ARCHIVE.owned_file!(target, [root])
      before = ARCHIVE.file_state(File.lstat(path))
      unless files.key?(target)
        return unless File.lstat(target).size.between?(1, MAX_FILE)

        files[target] = ARCHIVE.read_file(target, [MAX_FILE, remaining].min)
      end
      identity, stat = files.fetch(target)
      return unless ARCHIVE.file_state(File.lstat(path)) == before && File.realpath(path) == target &&
        ARCHIVE.file_state(File.lstat(target)) == stat

      { 'resolved' => resolved, 'identity' => identity, 'stat_sha256' => Maintenance.digest([before, stat]) }
    end

    def snapshot(developer, sdk)
      root = STUB.sdk_layout(developer, sdk)
      return unless root

      sdk_stat = ARCHIVE.file_state(File.lstat(sdk))
      entries = 0
      bytes = 0
      stubs = {}
      files = {}
      Find.find(root, ignore_error: false) do |path|
        entries += 1
        return if entries > MAX_ENTRIES
        next unless path.end_with?('.tbd')
        return if stubs.size >= MAX_STUBS

        relative = path.delete_prefix(root + '/')
        count = files.size
        state = stub_state(root, relative, MAX_BYTES - bytes, files)
        # Unselectable links and layouts get no receipt. A selected path with
        # no before-sample makes the actual link incomplete.
        bytes += files.values.last.first.fetch('bytes') if files.size > count
        next unless state

        stubs[relative] = state
      rescue Errno::ENOENT, Errno::ELOOP
        next
      end
      return unless !stubs.empty? && STUB.sdk_layout(developer, sdk) == root && ARCHIVE.file_state(File.lstat(sdk)) == sdk_stat

      { 'root' => root, 'sdk_stat' => sdk_stat, 'stubs' => stubs, 'observed_at_ns' => ARCHIVE.now_ns }
    rescue ARCHIVE::Unavailable, SystemCallError
      nil
    end

    def observe(work, command, developer, sdk, snapshot, archive, linker)
      return unless snapshot && archive['state'] == 'app_linked_archive_bytes_matched'

      root = STUB.sdk_layout(developer, sdk)
      return unless root == snapshot.fetch('root') && ARCHIVE.file_state(File.lstat(sdk)) == snapshot.fetch('sdk_stat')

      dependency = File.join(work, ARCHIVE::DERIVED.fetch(command), ARCHIVE::DEPENDENCY_INFO)
      ARCHIVE.owned_file!(dependency, [work])
      inputs, product, digest = ARCHIVE.linker_dependency_records(dependency)
      return unless digest == archive['linker_dependency_sha256'] &&
        product == [work + archive.fetch('linked_product_path').delete_prefix('{work}')]

      prefixes = [sdk, root].uniq.map { |path| path + '/' }
      selected = inputs.filter_map do |path|
        prefix = prefixes.find { |candidate| path.start_with?(candidate) }
        path.delete_prefix(prefix) if prefix && path.end_with?('.tbd')
      end.uniq.sort
      return unless selected.size.between?(1, MAX_STUBS) && selected.all? { |path| relative_stub?(path) }

      files = {}
      bytes = 0
      bindings = selected.to_h do |path|
        before = snapshot.fetch('stubs')[path]
        count = files.size
        after = stub_state(root, path, MAX_BYTES - bytes, files)
        bytes += files.values.last.first.fetch('bytes') if files.size > count
        [path, { 'before' => before, 'after' => after }]
      end
      return unless STUB.sdk_layout(developer, sdk) == root && ARCHIVE.file_state(File.lstat(sdk)) == snapshot.fetch('sdk_stat')

      { 'sdk' => STUB.token(developer, sdk), 'selected' => selected, 'bindings' => bindings,
        'before_ns' => snapshot.fetch('observed_at_ns'), 'after_ns' => ARCHIVE.now_ns,
        'dependency_sha256' => digest, 'linker_observation_sha256' => Maintenance.digest(linker) }
    rescue ARCHIVE::Unavailable, SystemCallError, KeyError
      nil
    end

    def derive(capture, linker)
      incomplete = { 'state' => 'incomplete', 'gaps' => [GAP] }
      windows = capture[PROOF]
      return incomplete.merge('reason' => 'sdk_stub_capture_missing') unless linker['state'] == LINKER::MATCHED &&
        windows&.keys&.sort == DRIVER::COMMANDS.sort

      links = linker.fetch('bindings').map do |link|
        command = link.fetch('command')
        row = windows[command]
        driver = capture.fetch(DRIVER::PROOF).fetch(command)
        archive = capture.fetch('swift_export_archive_links').fetch(command)
        observation = capture.fetch(LINKER::PROOF).fetch(command)
        return incomplete.merge('reason' => 'sdk_stub_link_unbound', 'command' => command) unless row &&
          row['dependency_sha256'] == link['linker_dependency_sha256'] &&
          row['sdk'] == link.dig('selection', 'sdk_stub_sysroot') && row['sdk'].to_s.match?(%r{\A\{developer\}/#{Regexp.escape(STUB::SDK_ROOT)}/#{STUB::SDK_VERSION}\z}) &&
          row['linker_observation_sha256'] == Maintenance.digest(observation)

        stamps = [row['before_ns'], driver['start_ns'], archive['linked_at_ns'], driver['end_ns'], row['after_ns']]
        return incomplete.merge('reason' => 'sdk_stub_timing_unbound', 'command' => command) unless
          stamps.all? { |time| time.is_a?(Integer) && time.positive? } && stamps.each_cons(2).all? { |a, b| a <= b } && stamps.first < stamps.last

        selected, bindings = row.values_at('selected', 'bindings')
        return incomplete.merge('reason' => 'sdk_stub_selection_unbound', 'command' => command) unless
          selected.is_a?(Array) && selected.size.between?(1, MAX_STUBS) && selected.all? { |path| relative_stub?(path) } &&
          selected == selected.uniq.sort && bindings.is_a?(Hash) && selected == bindings.keys.sort

        missing = selected.reject do |path|
          observation = bindings.fetch(path)
          before = observation['before']
          before == observation['after'] && valid_state?(before)
        end
        return incomplete.merge('reason' => 'sdk_stub_bytes_unbound', 'command' => command, 'paths' => missing) unless missing.empty?

        unique = bindings.values.map { |item| item.fetch('before') }.group_by { |item| item.fetch('resolved') }
        return incomplete.merge('reason' => 'sdk_stub_identity_conflict', 'command' => command) unless unique.values.all? do |rows|
          rows.map { |item| item.fetch('identity') }.uniq.one?
        end
        bytes = unique.values.sum { |rows| rows.first.dig('identity', 'bytes') }
        return incomplete.merge('reason' => 'sdk_stub_byte_limit', 'command' => command) if bytes > MAX_BYTES

        { 'command' => command, 'dependency_sha256' => row.fetch('dependency_sha256'), 'selected_count' => selected.size,
          'resolved_count' => unique.size, 'bytes' => bytes, 'bindings_sha256' => Maintenance.digest(bindings) }
      end
      { 'state' => MATCHED, 'kotlin' => linker.fetch('kotlin'), 'gaps' => [], 'links' => links }
    rescue KeyError, TypeError, NoMethodError, ArgumentError
      incomplete.merge('reason' => 'sdk_stub_capture_invalid')
    end

    def valid_state?(state)
      state.is_a?(Hash) && relative_stub?(state['resolved']) && STUB::SHA.match?(state['stat_sha256'].to_s) &&
        state['identity'].is_a?(Hash) && STUB::SHA.match?(state.dig('identity', 'sha256').to_s) &&
        state.dig('identity', 'bytes').is_a?(Integer) && state.dig('identity', 'bytes').between?(1, MAX_FILE)
    end
  end
end
