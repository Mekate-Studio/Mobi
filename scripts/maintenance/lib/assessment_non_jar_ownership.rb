# frozen_string_literal: true

require_relative 'assessment_compiler_libraries'

module Maintenance
  module AssessmentNonJarOwnership
    GAP = 'non_jar_downloaded_artifact_owner_provenance_unassigned'
    MAX_INVENTORY = 8192
    EXTENSIONS = %w[.aar .klib].freeze
    module_function

    MAX_LOCAL_OUTPUTS = 32

    def local_producers(traces)
      return {} unless traces && JSON.generate(traces).bytesize <= AssessmentClasspaths::MAX_TEXT

      rows = traces.flat_map do |file|
        file.fetch('payloads').flat_map { |payload| payload.fetch('resourceSpans') }
          .flat_map { |resource| resource.fetch('scopeSpans') }.flat_map { |scope| scope.fetch('spans') }
      end
      candidates = rows.filter_map do |span|
        match = /\Ainc: run: :([a-z0-9][a-z0-9-]{0,79}):aarAndroidDebug\z/.match(span['name'].to_s)
        next unless match && span['traceId'].to_s.match?(/\A[a-f0-9]{32}\z/) && span['spanId'].to_s.match?(/\A[a-f0-9]{16}\z/) &&
          span['parentSpanId'].to_s.match?(/\A[a-f0-9]{16}\z/) && !%w[2 STATUS_CODE_ERROR].include?(span.dig('status', 'code').to_s)

        mod = match[1]
        parent = rows.select do |item|
          item.values_at('traceId', 'spanId', 'name') == [span['traceId'], span['parentSpanId'], "task :#{mod}:aarAndroidDebug"]
        end
        next unless parent.one? && !%w[2 STATUS_CODE_ERROR].include?(parent.first.dig('status', 'code').to_s)

        stamps = [parent.first['startTimeUnixNano'], span['startTimeUnixNano'], span['endTimeUnixNano'], parent.first['endTimeUnixNano']]
        next unless stamps.all? { |time| time.to_s.match?(/\A[1-9]\d{0,19}\z/) } &&
          stamps.map(&:to_i).each_cons(2).all? { |before, after| before <= after } && stamps[1].to_i < stamps[2].to_i

        attributes = span.fetch('attributes').group_by { |item| item.fetch('key') }
        fields = %w[inputValues output-files].map do |key|
          group = attributes.fetch(key, [])
          BuildInputs.attribute(group.first.fetch('value')) if group.one?
        end
        path = "{work}/build/tasks/_#{mod}_aarAndroidDebug/#{mod}-jvm.aar"
        next unless fields.last == [path] && Array(fields.first).grep(/\AoutputPath=/) == ["outputPath=#{path}"]

        [path, { 'trace_id' => span.fetch('traceId'), 'span_id' => span.fetch('spanId'), 'finished_ns' => stamps[2].to_i }]
      end
      return {} if candidates.size > MAX_LOCAL_OUTPUTS

      candidates.group_by(&:first).filter_map { |path, local| [path, local.first.last] if local.one? }.to_h
    rescue Failure, KeyError, TypeError, NoMethodError
      {}
    end

    def capture_local(work, traces, owners)
      _, index = AssessmentOwnership.references(owners)
      budget = { 'deadline' => Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10, 'bytes' => 0, 'entries' => 0 }
      local_producers(traces).filter_map do |path, producer|
        file = AssessmentClasspaths.safe_path(path, '{work}' => work)
        before = File.lstat(file)
        next unless (before.mtime.to_r * 1_000_000_000).to_i <= producer.fetch('finished_ns')

        result = AssessmentClasspaths.fingerprint(path, { '{work}' => work }, budget)
        id = result['identity']
        next unless result['state'] == 'fingerprinted' && id && File.lstat(file) == before &&
          index.fetch(AssessmentOwnership.identity!(id), []).any? { |row| row.fetch('name') == File.basename(path) }

        [path, producer.merge('identity' => id)]
      rescue Failure, SystemCallError
        nil
      end.to_h
    rescue Failure, KeyError, TypeError, NoMethodError
      {}
    end

    def selection(owners, downloads, traces: nil, registry: nil)
      raise Failure, 'non_jar_inventory_unavailable' unless downloads.is_a?(Hash) && downloads.keys.sort == %w[cache home] &&
        downloads.values.all? { |files| files.is_a?(Hash) } && downloads.values.sum(&:size) <= MAX_INVENTORY

      _, resolved = AssessmentOwnership.references(owners)
      observed_ids = resolved.filter_map do |identity, rows|
        next unless rows.any? do |row|
          name = row.fetch('name')
          EXTENSIONS.include?(File.extname(name)) || row.dig('component', 'kind') == 'maven' && !name.end_with?('.jar')
        end


        identity
      end
      candidates = observed_ids.to_h { |identity| [identity, []] }
      downloads.each do |scope, files|
        files.each do |name, fingerprint|
          suffix = File.extname(name)
          next unless EXTENSIONS.include?(suffix) || suffix == '.jar' && name.start_with?(AssessmentCompilerLibraries::GRADLE_CACHE.delete_prefix('{cache}/'))

          key = AssessmentOwnership.identity!(fingerprint)
          next unless resolved.key?(key)

          token = "{#{scope}}/#{name}"
          lead = AssessmentCompilerLibraries.lead(token, registry)
          classified = suffix == '.jar' && lead['classifier']
          next unless candidates.key?(key) || classified
          # A resolver can transform and rename artifacts. The canonical file
          # name and selected Maven coordinate must both corroborate the lead.
          components = resolved.fetch(key).select { |row| row.fetch('name') == File.basename(name) }.map { |row| row.fetch('component') }.uniq
          next unless components.any? && components.all? { |component| component['kind'] == 'opaque' || component == lead.fetch('component').merge('kind' => 'maven') }

          (candidates[key] ||= []) << { 'path' => token, 'identity' => fingerprint.slice('sha256', 'bytes').merge('kind' => 'file'),
            'lead' => lead, 'state' => 'reference_lead', 'priority' => 1 }
        rescue Failure => error
          raise unless error.message == 'unsupported_library_cache_layout' || error.message == 'unsupported_library_classifier_or_member'
        end
      end
      requirements = candidates.values.filter_map do |rows|
        rows.min_by { |row| row.fetch('path') } if rows.map { |row| row.fetch('lead') }.uniq.one?
      end
      local = local_producers(traces).filter_map do |path, producer|
        snapshot = owners.fetch('local_android_archive_outputs', {})[path]
        next unless snapshot && snapshot.reject { |key, _| key == 'identity' } == producer

        id = AssessmentOwnership.identity!(snapshot.fetch('identity'))
        next unless resolved.fetch(id, []).any? { |row| row['name'] == File.basename(path) }

        { 'path' => path, 'identity' => id, 'span_id' => producer.fetch('span_id') }
      end
      names = observed_ids.sort.map do |id|
        [id, resolved.fetch(id).map { |row| row.fetch('name') }.uniq.sort]
      end
      { 'state' => 'collected', 'requirements' => requirements, 'observed_identities' => observed_ids.sort,
        'observed_names' => names, 'local_producers' => local, 'inventory_sha256' => Maintenance.digest(downloads) }
    rescue Failure, KeyError, TypeError, NoMethodError => error
      { 'state' => 'incomplete', 'requirements' => [], 'reason' => error.is_a?(Failure) ? error.message : 'non_jar_inventory_invalid' }
    end

    def bind(selection, library_result)
      return selection.slice('state', 'reason').merge('gaps' => [GAP]) unless selection['state'] == 'collected'

      verified = library_result.fetch('bindings', []).select do |row|
        row['verified'] && row.dig('lead', 'member').nil? && EXTENSIONS.include?(File.extname(row.dig('lead', 'url').to_s))
      end.map { |row| AssessmentOwnership.identity!(row.fetch('identity')) }.uniq
      local = selection.fetch('local_producers', [])
      unresolved = selection.fetch('observed_identities') - verified - local.map { |row| row.fetch('identity') }
      { 'state' => unresolved.empty? ? 'complete' : 'incomplete', 'inventory_sha256' => selection.fetch('inventory_sha256'),
        'selected' => selection.fetch('observed_identities').size, 'verified' => selection.fetch('observed_identities').size - unresolved.size,
        'local_archive_producers' => local.size, 'unresolved_sha256' => Maintenance.digest(unresolved),
        'unresolved_artifacts' => selection.fetch('observed_names', []).filter_map { |identity, names| names if unresolved.include?(identity) }.flatten.uniq.take(32),
        'gaps' => unresolved.empty? ? [] : [GAP] }
    end
  end
end
