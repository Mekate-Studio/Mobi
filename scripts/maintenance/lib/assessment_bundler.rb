# frozen_string_literal: true

require_relative 'dependency_patch'
require_relative 'assessment_packet'

module Maintenance
  module AssessmentBundler
    COMPONENT = 'fastlane'
    INPUT_FILE = 'bundler-input.json'
    CACHE_DIR = 'bundler-gems'
    CHECK = 'bundler-local'
    GEM_FILE = /\A[\w][\w.-]*\.gem\z/
    MAX_GEMS = 256
    MAX_CACHE_BYTES = 256 * 1024 * 1024
    module_function

    def capture(spec, directory, source)
      required = %w[gem_cache lock_file ruby schema]
      unless spec.is_a?(Hash) && spec.keys.sort == required && spec['schema'] == 1 &&
             %w[gem_cache lock_file ruby].all? { |key| spec[key].is_a?(String) && Pathname.new(spec[key]).absolute? }
        raise Failure, 'Bundler input requires schema, absolute lock_file, gem_cache and ruby paths'
      end

      cache = spec.fetch('gem_cache')
      unless File.directory?(cache) && File.realpath(cache) == File.expand_path(cache)
        raise Failure, 'Bundler gem cache must be a regular directory'
      end
      entries = Dir.children(cache).sort
      unless entries.size.between?(1, MAX_GEMS) && entries.all? { |name| name.match?(GEM_FILE) }
        raise Failure, 'Bundler gem cache must contain only bounded .gem archives'
      end
      paths = entries.map { |name| File.join(cache, name) }
      unless paths.all? { |path| File.file?(path) && !File.symlink?(path) } && paths.sum { |path| File.size(path) } <= MAX_CACHE_BYTES
        raise Failure, 'Bundler gem cache contains unsupported files or exceeds the size limit'
      end

      ruby = File.realpath(spec.fetch('ruby'))
      raise Failure, 'Bundler Ruby must be an executable' unless File.file?(ruby) && File.executable?(ruby)

      ruby_version = File.read(File.join(source.root, '.ruby-version')).strip
      out, status = Open3.capture2({ 'PATH' => '/usr/bin:/bin' }, ruby, '-ropenssl', '-e', 'print RUBY_VERSION', unsetenv_others: true)
      raise Failure, "Bundler qualification requires Ruby #{ruby_version} with OpenSSL" unless status.success? && out == ruby_version

      lock = DependencyPatch.input(spec.fetch('lock_file'))
      tool_version = File.read(File.join(source.root, 'Gemfile.lock'))[/^BUNDLED WITH\n +([^\s]+)$/, 1]
      unless tool_version&.match?(/\A\d+\.\d+\.\d+\z/) && entries.include?("bundler-#{tool_version}.gem")
        raise Failure, 'The gem cache must include the Bundler version pinned by Gemfile.lock'
      end

      target = File.join(directory, CACHE_DIR)
      Dir.mkdir(target, 0o700)
      archives = paths.to_h do |path|
        name = File.basename(path)
        retained = File.join(target, name)
        sha = Maintenance.file_sha(path)
        FileUtils.cp(path, retained)
        AssessmentPacket.reference!(retained, sha)
        [name, sha]
      end
      input = { 'schema' => 1, 'lock' => lock, 'ruby' => ruby, 'ruby_sha256' => Maintenance.file_sha(ruby),
        'bundler_version' => tool_version, 'archives' => archives }
      file = File.join(directory, INPUT_FILE)
      RunStore.atomic(file, input)
      { 'file' => INPUT_FILE, 'sha256' => Maintenance.file_sha(file) }
    rescue Errno::ENOENT
      raise Failure, 'Bundler input file, cache, source pin or Ruby executable is unavailable'
    end

    def load(directory, reference)
      raise Failure, 'Unsafe Bundler input reference' unless reference['file'] == INPUT_FILE

      file = File.join(directory, INPUT_FILE)
      AssessmentPacket.reference!(file, reference.fetch('sha256'))
      input = JSON.parse(File.read(file))
      cache = File.join(directory, CACHE_DIR)
      archives = input.fetch('archives')
      unless input['schema'] == 1 && File.realpath(cache) == cache && archives.keys.sort == Dir.children(cache).sort &&
             archives.keys.all? { |name| name.match?(GEM_FILE) }
        raise Failure, 'Retained Bundler inputs changed'
      end
      archives.each { |name, sha| AssessmentPacket.reference!(File.join(cache, name), sha) }
      AssessmentPacket.reference!(input.fetch('ruby'), input.fetch('ruby_sha256'))
      input
    rescue Errno::ENOENT, JSON::ParserError, KeyError
      raise Failure, 'Retained Bundler inputs are missing or malformed'
    end

    def candidates(inventory)
      inventory.fetch('dependency_occurrences').select { |row| row['manager'] == 'bundler' }
    end

    def prepare(source, rows, version, lock)
      DependencyPatch.bundler(source, rows, { COMPONENT => { 'version' => version } },
        { 'content' => lock, 'sha256' => Digest::SHA256.hexdigest(lock), 'before_sha256' => source.files.dig('Gemfile.lock', 'sha256') })
    end

    def qualify(root, source, edits, store, directory:, reference:, deadline:, native_checkpoint:)
      input = load(directory, reference)
      check = File.join(root, 'scripts/maintenance/assessment_bundler_check.rb')
      cache = File.join(directory, CACHE_DIR)
      input_file = File.join(directory, INPUT_FILE)
      adapter = Struct.new(:plan, :code_files).new(
        { 'schema' => 1, 'id' => CHECK, 'scope' => 'offline_bundler_install_and_fastlane_load',
          'resource_types' => %w[filesystem process-group], 'phase_workspace_retention' => 'evidence_only',
          'missing_capabilities' => %w[official_rubygems_provenance security_advisories fastlane_delivery],
          'edits' => edits, 'checks' => [{ 'id' => CHECK, 'required' => true, 'timeout_seconds' => 600,
            'argv' => [input.fetch('ruby'), check, '{source}', '{output}', input_file] }] },
        [__FILE__, check, input_file, input.fetch('ruby')] + input.fetch('archives').keys.map { |name| File.join(cache, name) }
      )
      qualification, cleanup = AssessmentQualification.local_pair(source, adapter, store,
        deadline: deadline, native_checkpoint: native_checkpoint)
      [qualification, { 'state' => 'incomplete', 'gaps' => %w[official_rubygems_provenance security_advisories] }, cleanup]
    end
  end
end
