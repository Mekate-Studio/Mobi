# frozen_string_literal: true

require_relative 'core'
require 'yaml'

module Maintenance
  # Each row represents one declaration. Keep occurrences separate even when
  # they resolve to the same package or the same version.
  class DependencySources
    SWIFT_LOCK = 'ios-app/module.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
    MAVEN_REGISTRIES = %w[https://dl.google.com/android/maven2/ https://repo.maven.apache.org/maven2 https://plugins.gradle.org/m2/].freeze
    PINNED_TOOL_MANIFEST = 'scripts/maintenance/tools/package.json'
    IGNORED_SEGMENTS = %w[node_modules bower_components vendor examples __tests__ test tests __fixtures__].freeze
    POINT_FREE = %w[pointfreeco/swift-composable-architecture pointfreeco/swift-dependencies].freeze
    SWIFT_PACKAGE = %r{\.package\(\s*url:\s*"https://github\.com/([\w.-]+/[\w.-]+?)",\s*exact:\s*"([\w.+-]+)"\s*,?\s*\)}.freeze

    def initialize(source, inventory)
      @source, @inventory = source, inventory
      @entries, @gaps = [], []
    end

    def capture
      maven
      @source.files.keys.each do |path|
        next if ignored?(path)

        case path
        when %r{\A\.github/workflows/[^/]+\.ya?ml\z} then actions(path)
        when %r{(?:^|/)Package\.swift\z} then swift(path)
        when %r{(?:^|/)Gemfile\z} then bundler(path)
        when %r{(?:^|/)\.ruby-version\z} then ruby_version(path)
        when %r{(?:^|/)Dockerfile\z} then dockerfile(path)
        when %r{(?:^|/)package\.json\z} then npm(path)
        end
      end
      @source.verify!
      { 'schema' => 1, 'source_sha256' => Maintenance.digest(@source.files), 'entries' => @entries,
        'gaps' => @gaps, 'release_discovery' => 'not_requested', 'adoption_authorized' => false }
    end

    private

    def ignored?(path)
      (path.split('/')[0...-1] & IGNORED_SEGMENTS).any?
    end

    def read(path)
      raise Failure, "Missing inventory input #{path}" unless @source.files.key?(path)

      File.read(File.join(@source.root, path))
    end

    def row(manager, path, field, name, version, datasource, **details)
      value = { 'manager' => manager, 'file' => path, 'field' => field, 'name' => name,
        'version' => version, 'datasource' => datasource }.merge(details.transform_keys(&:to_s))
      @entries << value.merge('id' => Maintenance.digest(value))
    end

    def gap(path, reason)
      @gaps << { 'file' => path, 'reason' => reason }
    end

    def maven
      @inventory.fetch('components').each do |item|
        next unless item.values_at('kind', 'ecosystem') == %w[declared Maven]
        path, field, name, version = item.values_at('source', 'settings_path', 'name', 'version')
        next if ignored?(path)

        group = case name
                when /\Adev\.zacsweers\.metro:/ then 'metro'
                when /\Aorg\.jetbrains\.kotlinx:kotlinx-coroutines-/ then 'kotlin-coroutines'
                when /\Aorg\.jetbrains\.kotlin:/ then 'kotlin'
                when 'com.intellij.platform:kotlinx-coroutines-core-jvm' then 'swift-export-analysis-runtime'
                else name
                end
        registries = name == 'com.intellij.platform:kotlinx-coroutines-core-jvm' ?
          ['https://packages.jetbrains.team/maven/p/ij/intellij-dependencies'] : MAVEN_REGISTRIES
        row('regex', path, field, name, version, 'maven', group: group, registries: registries)
      end
    end

    def actions(path)
      workflow = YAML.safe_load(read(path), aliases: false)
      jobs = workflow.fetch('jobs')
      raise Failure, 'Unsupported jobs' unless jobs.is_a?(Hash)

      jobs.each do |id, job|
        prefix = "jobs.#{id}"
        runner(path, prefix, job['runs-on']) if job.key?('runs-on')
        uses(path, prefix + '.uses', job['uses']) if job.key?('uses')
        Array(job['steps']).each_with_index do |step, index|
          next unless step.key?('uses')

          selector = "#{prefix}.steps.#{index}"
          action = step['uses']
          uses(path, selector + '.uses', action)
          settings = step.fetch('with', {})
          case action.to_s.split('@').first
          when 'actions/setup-java'
            value = settings['java-version']&.to_s
            variable = value.to_s[/\A\$\{\{\s*env\.([A-Za-z0-9_]+)\s*\}\}\z/, 1]
            resolved = variable && workflow.fetch('env', {})[variable]
            row('github-actions', path, selector + '.with.java-version', 'java-jdk', value, 'java-version',
              group: 'java-runtime', resolved: resolved&.to_s, requires_toolchain_review: true)
          when 'ruby/setup-ruby'
            value = settings['ruby-version']&.to_s
            fallback = @source.files.key?('.ruby-version') ? read('.ruby-version').strip : nil
            row('github-actions', path, selector + '.with.ruby-version', 'ruby', value, 'ruby-version',
              group: 'ruby-runtime', resolved: value || fallback, requires_toolchain_review: true)
          end
        end
      end
    rescue Psych::Exception, KeyError, TypeError, NoMethodError
      gap(path, 'unsupported_workflow_shape')
    end

    def runner(path, prefix, value)
      label, version = value.to_s.split('-', 2)
      if %w[macos ubuntu windows].include?(label) && version
        row('github-actions', path, prefix + '.runs-on', label, version, 'github-runners',
          group: 'runner-image', requires_toolchain_review: true)
      else
        gap(path, 'unresolved_runner_label')
      end
    end

    def uses(path, field, reference)
      return if reference.to_s.start_with?('./')

      match = reference.to_s.match(%r{\A([\w.-]+/[\w.-]+)(?:/[\w./-]+)?@([^\s]+)\z})
      unless match
        gap(path, 'unsupported_action_reference')
        return
      end

      row('github-actions', path, field, match[1], match[2], 'github-tags', group: 'github-actions',
        repository: "https://github.com/#{match[1]}")
    end

    def swift(path)
      text = read(path)
      packages = text.scan(SWIFT_PACKAGE)
      gap(path, 'unsupported_swift_package_requirement') unless packages.size == text.scan(/\.package\s*\(/).size
      pins = @inventory.fetch('components').select { |entry| entry['kind'] == 'locked' && entry['source'] == SWIFT_LOCK }
      packages.each do |name, version|
        url = "https://github.com/#{name}"
        matches = pins.select { |pin| pin['repository'].to_s.sub(/\.git\z/, '').casecmp?(url) }
        if !matches.one? || matches.first['version'] != version || !matches.first['revision'].to_s.match?(/\A[0-9a-f]{40}\z/)
          gap(path, 'swift_manifest_lock_unbound:' + name)
        end
        row('swift', path, "dependencies.#{name}.exact", name, version, 'github-tags',
          group: POINT_FREE.include?(name) ? 'point-free' : name, repository: url,
          lock_file: matches.one? ? SWIFT_LOCK : nil, revision: matches.one? ? matches.first['revision'] : nil,
          locked_version: matches.one? ? matches.first['version'] : nil)
      end
    end

    def bundler(path)
      text = read(path)
      source = text[/^source\s+["'](https:\/\/[^"']+)["']\s*$/, 1]
      gems = text.scan(/^gem\s+["']([\w.-]+)["'](?:,\s*["']([^"']+)["'])?\s*$/)
      gap(path, 'unsupported_gemfile_declaration') unless source && gems.size == text.scan(/^\s*gem\b/).size
      lock = path + '.lock'
      gems.each do |name, requirement|
        pins = @inventory.fetch('components').select do |entry|
          entry.values_at('source', 'kind', 'relationship', 'name') == [lock, 'locked', 'direct', name]
        end
        gap(path, 'gem_lock_unbound:' + name) unless pins.one?
        row('bundler', path, "gem.#{name}", name, pins.one? ? pins.first['version'] : nil, 'rubygems',
          group: 'ruby-gems', registry: source, requirement: requirement, lock_file: pins.one? ? lock : nil)
      end
    end

    def ruby_version(path)
      row('ruby-version', path, 'version', 'ruby', read(path).strip, 'ruby-version',
        group: 'ruby-runtime', requires_toolchain_review: true)
    end

    def dockerfile(path)
      read(path).lines.grep(/^FROM\b/i).each_with_index do |line, index|
        match = line.match(%r{\AFROM\s+([\w./-]+):([\w.-]+)(@sha256:[a-f0-9]{64})?(?:\s+AS\s+[\w-]+)?\s*\z}i)
        if match
          row('dockerfile', path, "FROM.#{index}", match[1], match[2], 'docker',
            group: 'container-image', digest: match[3], registry: 'https://registry-1.docker.io')
        else
          gap(path, 'unsupported_docker_image_selector')
        end
      end
    end

    def npm(path)
      data = JSON.parse(read(path))
      lock = File.join(File.dirname(path), 'package-lock.json').delete_prefix('./')
      %w[dependencies devDependencies optionalDependencies].each do |type|
        data.fetch(type, {}).each do |name, version|
          pin = @inventory.fetch('components').find do |entry|
            entry.values_at('source', 'location') == [lock, "node_modules/#{name}"]
          end
          gap(path, 'npm_lock_unbound:' + name) unless pin
          row('npm', path, "#{type}.#{name}", name, version, 'npm', group: path == PINNED_TOOL_MANIFEST ? 'maintenance-tool-pins' : "npm:#{path}",
            registry: 'https://registry.npmjs.org', lock_file: pin ? lock : nil, locked_version: pin&.fetch('version'))
        end
      end
    rescue JSON::ParserError, TypeError
      gap(path, 'invalid_npm_manifest')
    end
  end
end
