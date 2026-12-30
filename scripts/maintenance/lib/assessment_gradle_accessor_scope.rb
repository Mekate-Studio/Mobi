# frozen_string_literal: true

require_relative 'assessment_followups'

module Maintenance
  # Scope observations run inside the owned Android Debug phase. This
  # records candidates for review and never clears findings by itself.
  module AssessmentGradleAccessorScope
    FILE = 'delegated-gradle-accessors'
    JOBS = %w[_android-app_buildAndroidDebug _android-app_prepareAndroidDebug].freeze
    VERSION = '9.8.1'
    CATALOG = /\A(?:Executing generation of dependency accessors for |Execute unit of work: GENERATE_VERSION_CATALOG_ACCESSORS\z|Executing Kotlin DSL version catalog plugin accessors for )/
    PRECOMPILED = /generatePrecompiledScriptPluginAccessors/i
    module_function

    def capture(work, home, directory, nonce)
      files = Dir.children(directory).sort
      require_observation!(files.size.between?(1, 16) && files.all? { |file| file.match?(/\Agradle-\d+-[0-9a-f-]{36}\.json\z/) },
        'gradle_accessor_capture_count_invalid')
      rows = files.map do |file|
        path = File.join(directory, file)
        require_observation!(File.realpath(path) == path && File.file?(path) && File.size(path) <= 1024 * 1024,
          'gradle_accessor_capture_file_invalid')
        data = JSON.parse(File.read(path))
        require_observation!(file.start_with?("gradle-#{data.fetch('pid')}-"), 'gradle_accessor_capture_pid_changed')
        data.merge('sha256' => Maintenance.file_sha(path))
      end
      mode = File.stat(home)
      require_observation!(mode.uid == Process.uid && (mode.mode & 0o777) == 0o700 && File.realpath(home) == home,
        'gradle_accessor_capture_home_unowned')
      selected = rows.filter_map do |row|
        require_observation!(row.values_at('nonce', 'gradle', 'gradle_home', 'outcome', 'home_mode_at_finish') ==
          [nonce, VERSION, home, 'passed', 'rwx------'] &&
          row.fetch('overrides') == %w[gradle.user.home org.gradle.daemon.registry.base].to_h { |key| [key, { 'jvm' => nil, 'gradle' => nil }] },
          'gradle_accessor_capture_scope_changed')
        verify_registry!(row.fetch('registry_start'), home, row.fetch('pid'))
        row.fetch('settings').fetch('files').each do |entry|
          path = File.expand_path(entry.fetch('path'), work)
          require_observation!(path.start_with?(work + '/') && File.realpath(path) == path, 'gradle_accessor_capture_settings_path')
          AssessmentPacket.reference!(path, entry.fetch('sha256'))
        end
        job = row.fetch('settings').fetch('directory')[%r{\Abuild/tasks/([^/]+)/gradle-project\z}, 1]
        [job, observation(row)] if JOBS.include?(job)
      end
      observed = selected.group_by(&:first).sort.to_h.transform_values { |pairs| pairs.map(&:last) }
      require_observation!(observed.keys == JOBS.sort, 'gradle_accessor_capture_jobs_missing')
      { 'state' => 'observed', 'scope' => 'owned_android_debug_preparation_and_build', 'nonce' => nonce,
        'observations' => observed }
    rescue Failure, KeyError, TypeError, JSON::ParserError, SystemCallError
      { 'state' => 'incomplete', 'scope' => 'owned_android_debug_preparation_and_build', 'gap' => 'gradle_accessor_capture_unavailable' }
    end

    def verify_registry!(metadata, home, pid)
      require_observation!(pid.is_a?(Integer) && pid > 1 && metadata['home_mode'] == 'rwx------',
        'gradle_accessor_capture_registry_scope_changed')
      %w[registry log].zip(['registry.bin', "daemon-#{pid}.out.log"]).each do |kind, filename|
        relative = "daemon/#{VERSION}/#{filename}"
        file = File.join(home, relative)
        stat = File.stat(file)
        expected = [relative, "(dev=#{stat.dev.to_s(16)},ino=#{stat.ino})", 'rw-------']
        require_observation!(metadata.fetch(kind).values_at('path', 'file_key', 'mode') == expected &&
          stat.file? && stat.uid == Process.uid && File.realpath(file) == file && (stat.mode & 0o777) == 0o600,
          'gradle_accessor_capture_registry_unowned')
      end
    end

    def observation(capture)
      operations = capture.fetch('accessor_operations')
      require_observation!(operations.is_a?(Array) && operations.size <= 128 &&
        operations.all? { |event| event.values_at('finished', 'failed') == [true, false] }, 'gradle_accessor_capture_unfinished')
      model = capture.fetch('model')
      names = operations.map { |operation| operation.fetch('name') }
      { 'settings' => capture.fetch('settings'), 'daemon_pid' => capture.fetch('pid'), 'evidence_sha256' => capture.fetch('sha256'),
        'catalogs' => (model.fetch('catalogs').values.flatten + capture.dig('settings', 'declared_catalogs')).uniq.sort,
        'catalog_generation' => names.grep(CATALOG), 'precompiled_generation' => names.grep(PRECOMPILED),
        'ordinary_project_accessor_generation' => names.grep(/GENERATE_PROJECT_ACCESSORS|Kotlin DSL accessors for /),
        'precompiled_tasks' => capture.fetch('planned_precompiled_accessor_tasks'), 'included_builds' => model.fetch('included_builds'),
        'precompiled_sources' => model.fetch('precompiled_sources') }
    end

    def findings(captures, candidates)
      ids = candidates.select { |row| row['planned_check'] == 'delegated_gradle_accessors' }.map { |row| row.fetch('id') }
      return if ids.empty?

      results = AssessmentFollowups::PHASES.to_h do |phase|
        document = captures[phase]
        status = if document && document['state'] == 'observed' &&
                    document.dig('observations').keys.sort == JOBS.sort
                   rows = document.fetch('observations').values.flatten
                   catalog = rows.any? { |row| row.fetch('catalogs').any? || row.fetch('catalog_generation').any? }
                   precompiled = rows.any? do |row|
                     row.dig('settings', 'build_src_directory') ||
                       %w[included_builds precompiled_sources precompiled_tasks precompiled_generation].any? { |key| row.fetch(key).any? }
                   end
                   { 'observations' => rows.size, 'catalog_path_observed' => catalog, 'precompiled_path_observed' => precompiled }
                 else
                   { 'state' => 'capture_unavailable' }
                 end
        [phase, status]
      end
      { 'state' => results.values.any? { |phase| phase['state'] == 'capture_unavailable' } ? 'incomplete' : 'observed',
        'ids' => ids.sort, 'phases' => results, 'risk_accepted' => false }
    end

    def require_observation!(condition, error)
      raise Failure, error unless condition
    end
  end
end
