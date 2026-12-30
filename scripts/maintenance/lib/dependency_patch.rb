# frozen_string_literal: true

require_relative 'assessment_inventory'
require_relative '../adapters/assessment_qualification'

module Maintenance
  # Prepares exact bytes from a selected change and, when needed, a supplied
  # solver lock. Release eligibility and native qualification happen elsewhere.
  module DependencyPatch
    MAX_INPUT_BYTES = 4 * 1024 * 1024
    VERSION = /\A[0-9][0-9A-Za-z.+_-]*\z/
    ACTION_REF = /\A[\w][\w.\/-]*\z/
    COMMIT = /\A[0-9a-f]{40}\z/
    DIGEST = /\Asha256:[0-9a-f]{64}\z/
    HEAVY_MAVEN_GROUPS = %w[kotlin metro swift-export-analysis-runtime].freeze
    module_function

    def input(path)
      raise Failure, 'Update input must be a small regular file' unless File.file?(path) &&
        File.realpath(path) == File.expand_path(path) && File.size(path).between?(1, MAX_INPUT_BYTES)

      File.read(path)
    end

    def prepare(source, spec)
      inventory = AssessmentInventory.capture(source)
      unless spec.is_a?(Hash) && spec['schema'] == 1 && spec['source_sha256'] == inventory['source_sha256']
        raise Failure, 'Dependency update requires the current inventory source digest'
      end

      manager, group, targets = spec.values_at('manager', 'group', 'targets')
      rows = inventory.fetch('dependency_occurrences').select { |row| row.values_at('manager', 'group') == [manager, group] }
      target_fields = case manager
                      when 'swift' then %w[version revision]
                      when 'dockerfile' then %w[version digest]
                      else %w[version]
                      end
      unless targets.is_a?(Hash) && !targets.empty? && (targets.keys - rows.map { |row| row.fetch('name') }).empty? &&
             targets.values.all? { |target| target.is_a?(Hash) && (target.keys - target_fields).empty? }
        raise Failure, 'Unknown or malformed dependency selection'
      end

      selected = rows.select { |row| targets.key?(row['name']) }
      if selected.any? { |row| row['requires_toolchain_review'] }
        raise Failure, 'Runtime pins require an explicit compatibility plan'
      end
      targets.each do |name, target|
        version = target['version']
        pattern = manager == 'github-actions' ? ACTION_REF : VERSION
        unless version.is_a?(String) && version.match?(pattern) &&
               selected.select { |row| row['name'] == name }.none? { |row| row['version'] == version }
          raise Failure, "Invalid or unchanged version for #{name}"
        end
      end
      edits = case manager
              when 'regex' then maven(source, rows, selected, targets, group)
              when 'github-actions' then actions(source, selected, targets)
              when 'dockerfile' then docker(source, selected, targets)
              when 'swift'
                swift_rows = inventory.fetch('dependency_occurrences').select { |row| row['manager'] == 'swift' }
                swift(source, swift_rows, targets, spec['lock'])
              when 'bundler' then bundler(source, rows, targets, spec['lock'])
              else raise Failure, "Use a dedicated pinned tool or runtime plan for #{manager}"
              end
      source.verify!
      { 'schema' => 1, 'state' => 'prepared_for_qualification', 'source_sha256' => inventory.fetch('source_sha256'),
        'git' => source.git_identity, 'selection' => spec.slice('manager', 'group', 'targets'),
        'edits' => edits, 'patch_sha256' => Maintenance.digest(edits),
        'adoption_authorized' => false, 'provider_requests' => 0 }
    end

    def replace_one(content, pattern, replacement, expected:)
      count = 0
      updated = content.gsub(pattern) do
        count += 1
        yield Regexp.last_match, replacement
      end
      raise Failure, 'Dependency edit does not match the inventoried declaration count' unless count == expected

      updated
    end

    def by_file(source, rows)
      rows.group_by { |row| row.fetch('file') }.sort.map do |path, members|
        read = File.read(File.join(source.root, path))
        AssessmentPatch.edit(source, path, yield(read, members))
      end
    end

    def maven(source, rows, selected, targets, group)
      raise Failure, 'Compiler and runtime changes require the coupled assessment planner' if HEAVY_MAVEN_GROUPS.include?(group)
      if group == 'kotlin-coroutines' && (rows.map { |row| row.fetch('name') }.uniq.sort != targets.keys.sort ||
           targets.values.map { |target| target['version'] }.uniq.size != 1)
        raise Failure, 'Update all declared coroutines modules to one version'
      end

      by_file(source, selected) do |content, members|
        members.group_by { |row| row.values_at('name', 'version') }.each do |(name, version), occurrences|
          pattern = /^(\s*(?:-\s+|dependency:\s+)["']?#{Regexp.escape(name)}:)#{Regexp.escape(version)}(?=["']?[ \t]*(?:[:#]|$))/
          next_version = targets.fetch(name).fetch('version')
          content = replace_one(content, pattern, next_version, expected: occurrences.size) { |match, replacement| match[1] + replacement }
        end
        content
      end
    end

    def actions(source, selected, targets)
      by_file(source, selected) do |content, members|
        members.group_by { |row| row.values_at('name', 'version') }.each do |(name, version), occurrences|
          reference = targets.fetch(name).fetch('version')
          if version.match?(COMMIT) && !reference.match?(COMMIT)
            raise Failure, 'A SHA-pinned action requires a replacement commit SHA'
          end

          pattern = %r{^(\s*(?:-\s+)?uses:\s*["']?#{Regexp.escape(name)}(?:/[\w./-]+)?@)#{Regexp.escape(version)}(?=["']?[ \t]*(?:\#|$))}
          content = replace_one(content, pattern, reference, expected: occurrences.size) { |match, replacement| match[1] + replacement }
        end
        content
      end
    end

    def docker(source, selected, targets)
      by_file(source, selected) do |content, members|
        members.group_by { |row| row.values_at('name', 'version', 'digest') }.each do |(name, version, digest), occurrences|
          target = targets.fetch(name)
          next_digest = target['digest']
          if (digest || next_digest) && !next_digest.to_s.match?(DIGEST)
            raise Failure, 'A digest-pinned image requires a replacement manifest digest'
          end

          pattern = /^(FROM[ \t]+#{Regexp.escape(name)}:)#{Regexp.escape(version + digest.to_s)}(?=[ \t]*(?:AS\b|$))/i
          reference = [target.fetch('version'), next_digest].compact.join('@')
          content = replace_one(content, pattern, reference, expected: occurrences.size) { |match, replacement| match[1] + replacement }
        end
        content
      end
    end

    def swift(source, rows, targets, replacement)
      paths = rows.map { |row| row['lock_file'] }.uniq
      unless paths == [DependencySources::SWIFT_LOCK]
        raise Failure, 'Swift manifest and committed lock are unbound'
      end

      lock_path = paths.first
      lock = verified_lock(source, lock_path, replacement)
      data = JSON.parse(lock)
      pins = data.fetch('pins')
      unless data['version'] == 3 && data['originHash'].to_s.match?(/\A[0-9a-f]{64}\z/) &&
             pins.is_a?(Array) && pins.map { |pin| pin.fetch('identity') }.uniq.size == pins.size
        raise Failure, 'Invalid Swift solver lock'
      end

      original = JSON.parse(File.read(File.join(source.root, lock_path)))
      raise Failure, 'Swift solver lock must reflect the changed manifest' if original['originHash'] == data['originHash']

      rows.each do |row|
        name = row.fetch('name')
        expected = targets.fetch(name, row)
        revision = expected.fetch('revision')
        match = pins.select { |pin| pin.fetch('location').sub(/\.git\z/, '').casecmp?(row.fetch('repository')) }
        unless expected['version'] && revision.to_s.match?(COMMIT) &&
               match.one? && match.first.fetch('kind') == 'remoteSourceControl' &&
               match.first.fetch('identity') == name.split('/').last.downcase &&
               match.first.fetch('state') == expected.slice('version', 'revision')
          raise Failure, "Swift solver lock does not bind #{name}"
        end
      end
      swift_manifests(source, rows, targets) + [AssessmentPatch.edit(source, lock_path, lock)]
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError
      raise Failure, 'Invalid Swift solver lock'
    end

    def swift_manifests(source, rows, targets)
      selected = rows.select { |row| targets.key?(row['name']) }
      edits = by_file(source, selected) do |text, _members|
        text.gsub(DependencySources::SWIFT_PACKAGE) do |entry|
          match = Regexp.last_match
          next entry unless targets.key?(match[1])

          start, stop = match.offset(2).map { |offset| offset - match.begin(0) }
          entry[0...start] + targets.fetch(match[1]).fetch('version') + entry[stop..]
        end
      end
      project_path = 'ios-app/module.xcodeproj/project.pbxproj'
      return edits unless source.files.key?(project_path)

      original = File.read(File.join(source.root, project_path))
      updated = original
      selected.each do |row|
        url = Regexp.escape(row.fetch('repository').delete_suffix('.git'))
        pattern = /(^[\t ]*isa = XCRemoteSwiftPackageReference;\n[\t ]*repositoryURL = "#{url}(?:\.git)?";\n[\t ]*requirement = \{\n[\t ]*kind = exactVersion;\n[\t ]*version = )([\w.+-]+)(;\n[\t ]*\};)/
        mentions = original.scan(/^[\t ]*repositoryURL = "#{url}(?:\.git)?";$/).size
        next if mentions.zero?
        unless mentions == 1 && original.scan(pattern).map { |match| match[1] } == [row.fetch('version')]
          raise Failure, 'Xcode project package requirement differs from the exact assessed Swift manifest'
        end

        updated = updated.sub(pattern) do
          match = Regexp.last_match
          match[1] + targets.fetch(row.fetch('name')).fetch('version') + match[3]
        end
      end
      edits << AssessmentPatch.edit(source, project_path, updated) unless updated == original
      edits
    end

    def assessed_swift_rows(source, identity, baseline)
      rows = AssessmentInventory.capture(source).fetch('dependency_occurrences').select { |row| row['manager'] == 'swift' }
      name = 'pointfreeco/' + identity
      selected = rows.select { |row| row['name'] == name }
      unless selected.one? && selected.first.values_at('version', 'locked_version') == [baseline, baseline]
        raise Failure, 'swift_manifest_lock_unbound'
      end

      rows
    end

    def assessed_swift(source, identity, baseline, version, revision, lock)
      raise Failure, 'swift_solver_lock_required' unless lock

      rows = assessed_swift_rows(source, identity, baseline)
      name = 'pointfreeco/' + identity
      swift(source, rows, { name => { 'version' => version, 'revision' => revision } },
        { 'content' => lock, 'sha256' => Digest::SHA256.hexdigest(lock),
          'before_sha256' => source.files.dig(DependencySources::SWIFT_LOCK, 'sha256') })
    end

    def bundler(source, rows, targets, replacement)
      paths = rows.map { |row| row['lock_file'] }.uniq
      unless paths.one? && paths.first && rows.none? { |row| row['requirement'] }
        raise Failure, 'Bundler dependency selection requires one current unpinned Gemfile'
      end

      path = paths.first
      lock = verified_lock(source, path, replacement)
      old = File.read(File.join(source.root, path))
      fields = %w[PLATFORMS DEPENDENCIES]
      unless lock.scan(/^  remote: (\S+)$/).flatten == rows.map { |row| row.fetch('registry').delete_suffix('/') + '/' }.uniq &&
             !lock.match?(/^(GIT|PATH|PLUGIN SOURCE)$/) &&
             fields.all? { |field| gem_section(lock, field) && gem_section(lock, field) == gem_section(old, field) } &&
             lock[/^BUNDLED WITH\n +([^\s]+)$/, 1] == old[/^BUNDLED WITH\n +([^\s]+)$/, 1]
        raise Failure, 'Bundler solver lock changed the source, dependencies, platforms or Bundler version'
      end
      rows.each do |row|
        name = row.fetch('name')
        expected = targets.fetch(name, row).fetch('version')
        unless lock.scan(/^    #{Regexp.escape(name)} \(([^)]+)\)$/).flatten.uniq == [expected]
          raise Failure, "Bundler solver lock does not bind #{name}"
        end
      end
      [AssessmentPatch.edit(source, path, lock)]
    end

    def gem_section(lock, field)
      lock[/^#{field}\n((?: +[^\n]*\n)+)/, 1]
    end

    def verified_lock(source, path, replacement)
      unless replacement.is_a?(Hash) && replacement.fetch('before_sha256', nil) == source.files.dig(path, 'sha256') &&
             replacement['content'].is_a?(String) && replacement['content'].bytesize.between?(1, MAX_INPUT_BYTES) &&
             replacement['sha256'] == Digest::SHA256.hexdigest(replacement['content']) &&
             replacement['before_sha256'] != replacement['sha256']
        raise Failure, 'A changed solver lock bound to the committed lock is required'
      end
      replacement.fetch('content')
    end
  end
end
