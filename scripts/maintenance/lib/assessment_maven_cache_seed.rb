# frozen_string_literal: true

require_relative 'assessment_android_maven_reuse'

module Maintenance
  module AssessmentMavenCacheSeed
    FILES = %w[retained-seed-manifest.json seed-receipt.json].freeze
    TOOLCHAIN = '0.14.1'
    module_function

    def bind(path, verify_cache: true)
      path = File.expand_path(path)
      raise Failure, 'Invalid Maven cache seed report path' unless File.basename(path) == 'report.json' && File.realpath(path) == path

      raw = DependencyPatch.input(path)
      packet = JSON.parse(raw)
      directory = File.dirname(path)
      unless packet.values_at('schema', 'kind', 'state', 'adoption_authorized', 'retirement_authorized', 'pr_creation_authorized') ==
             [1, 'adopted_android_maven_cache_rehearsal', 'complete', false, false, false] &&
             packet.dig('tuple', 'toolchain') == TOOLCHAIN &&
             packet['packet_sha256'] == Maintenance.digest(packet.reject { |key, _| key == 'packet_sha256' })
        raise Failure, 'Maven cache seed requires a sealed adopted Android cache rehearsal'
      end

      evidence = AssessmentTransformCoverage::Evidence.new(directory)
      seed = if verify_cache
               AssessmentAndroidMavenReuse.cache_files!(evidence, directory)
             else
               evidence.read(FILES.first, limit: 4 * 1024 * 1024)
               evidence.json(FILES.last, limit: 4 * 1024 * 1024)
             end
      unless evidence.references == packet.fetch('evidence').slice(*FILES) && seed.reject { |key, _| key == 'files' } == packet.fetch('seed')
        raise Failure, 'Maven cache seed manifest or receipt changed'
      end
      { 'report' => path, 'report_sha256' => Digest::SHA256.hexdigest(raw), 'packet_sha256' => packet.fetch('packet_sha256'),
        'inputs' => evidence.references, 'toolchain' => TOOLCHAIN, 'seeded_files' => seed.fetch('seeded_files'),
        'seeded_bytes' => seed.fetch('seeded_bytes') }
    rescue ArgumentError, KeyError, TypeError, NoMethodError, SystemCallError, JSON::ParserError
      raise Failure, 'Missing or malformed Maven cache seed evidence'
    end

    def stage(reference, toolchain:, home:, cache:)
      unless toolchain == reference.fetch('toolchain') && bind(reference.fetch('report'), verify_cache: false) == reference
        raise Failure, 'Maven cache seed or phase Toolchain changed'
      end

      donor = File.dirname(reference.fetch('report'))
      manifest = File.join(donor, FILES.first)
      evidence = AssessmentTransformCoverage::Evidence.new(donor)
      expected = evidence.json(FILES.last, limit: 4 * 1024 * 1024)
      unless evidence.references.fetch(FILES.last) == reference.fetch('inputs').fetch(FILES.last) &&
             expected['manifest_sha256'] == reference.fetch('inputs').fetch(FILES.first).fetch('sha256')
        raise Failure, 'Maven cache seed manifest or receipt changed before staging'
      end
      # The CLI graph resolver uses --shared-cache-dir. Delegated builds use the
      # phase's Kotlin user home. Keep both in the disposable phase workspace.
      destinations = [File.join(cache, 'toolchain'), File.join(home, 'Library/Caches/JetBrains/Kotlin')].map do |parent|
        FileUtils.mkdir_p(parent, mode: 0o700)
        target = File.join(parent, '.m2.cache')
        raise Failure, 'Maven cache seed destination already exists' if File.exist?(target) || File.symlink?(target)

        target
      end
      first, second = destinations
      source = File.join(donor, AssessmentAndroidMavenReuse::CACHE)
      seed_cache(manifest, source, first, expected)
      _, cloned = Open3.capture2e('/bin/cp', '-cR', first, second)
      return if cloned.success?

      raise Failure, 'Symlinked Maven cache seed destination' if File.symlink?(second)
      FileUtils.remove_entry_secure(second) if File.exist?(second)
      seed_cache(manifest, source, second, expected)
    end

    def seed_cache(manifest, source, target, expected)
      output, error, status = Open3.capture3('/usr/bin/python3', '-B', File.expand_path('../seed_toolchain_maven_cache.py', __dir__),
        manifest, source, target)
      raise Failure, error.lines.first.to_s.strip unless status.success?
      raise Failure, 'Staged Maven cache seed receipt changed' unless JSON.parse(output) == expected
    end

    def phase_receipt(reference, phase)
      reference.reject { |key, _| key == 'report' }.merge('phase' => phase, 'scope' => 'local_resolution_cache')
    end
  end
end
