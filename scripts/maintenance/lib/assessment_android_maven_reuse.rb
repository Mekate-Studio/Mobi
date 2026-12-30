# frozen_string_literal: true

require_relative 'assessment_transform_coverage'
require_relative 'dependency_patch'
require 'digest/sha2'

module Maintenance
  module AssessmentAndroidMavenReuse
    CACHE = 'toolchain-home/Library/Caches/JetBrains/Kotlin/.m2.cache'
    MAVEN_FILE = %r{\A(?:[A-Za-z0-9_+.\-]+/){3,}[A-Za-z0-9_+.\-]+\.(?:aar|jar|klib|module|pom|zip)(?:\.(?:md5|sha1|sha256|sha512))?\z}
    CHECKSUM = /\.(?:md5|sha1|sha256|sha512)\z/
    MAX_ENTRY_BYTES = 256 * 1024 * 1024
    APK = %r{\Acheckout/build/tasks/_android-app_buildAndroidDebug/[A-Za-z0-9_.-]+\.apk\z}
    module_function

    def cache_files!(evidence, directory)
      verified = evidence.json('seed-receipt.json')
      raw = evidence.read('retained-seed-manifest.json', limit: 4 * 1024 * 1024)
      entries = JSON.parse(raw).fetch('rows').select { |_, row| %w[present_verified staged_verified].include?(row['state']) }
      files = verified.fetch('files')
      unless verified.values_at('schema', 'authority', 'manifest_sha256', 'seeded_files') ==
             [1, 'local_checksum_derived_from_verified_retained_bytes', Digest::SHA256.hexdigest(raw), files.size] &&
             files.keys.sort == entries.keys.sort && files.size.between?(1, 4_000)
        raise Failure, 'Retained Android Maven seed manifest changed'
      end

      files.each do |name, identity|
        path = File.join(directory, CACHE, name)
        unless name.match?(MAVEN_FILE) && !name.match?(CHECKSUM) && (name.split('/') & %w[. ..]).empty? &&
               entries.fetch(name).fetch('identity') == identity.slice('sha256', 'bytes') &&
               File.file?(path) && File.realpath(path) == path && identity['bytes'].is_a?(Integer) &&
               identity['bytes'].between?(1, MAX_ENTRY_BYTES) && File.size(path) == identity['bytes']
          raise Failure, "Seeded Android Maven file identity is unbound: #{name}"
        end

        sha256 = Digest::SHA256.new
        sha512 = Digest::SHA512.new
        File.open(path, 'rb') do |stream|
          remaining = identity.fetch('bytes')
          while remaining.positive? && (block = stream.read([remaining, 1024 * 1024].min))
            sha256.update(block)
            sha512.update(block)
            remaining -= block.bytesize
          end
          raise Failure, "Seeded Android Maven file changed: #{name}" unless remaining.zero? && stream.read(1).nil?
        end
        sidecar = path + '.sha512'
        unless sha256.hexdigest == identity['sha256'] && sha512.hexdigest == identity['local_sha512'] &&
               File.file?(sidecar) && File.realpath(sidecar) == sidecar && File.binread(sidecar, 129) == sha512.hexdigest
          raise Failure, "Seeded Android Maven bytes or checksum changed: #{name}"
        end
      end

      unless verified['seeded_bytes'] == files.values.sum { |row| row.fetch('bytes') }
        raise Failure, 'Retained Android Maven seed bytes changed'
      end

      verified
    end

    def replay_budget(evidence, directory, seed)
      policy = evidence.read('loopback.sb', limit: 4096)
      raise Failure, 'Android Maven reuse requires the loopback-only boundary' unless policy == AssessmentTransformCoverage::LOOPBACK_POLICY

      state = evidence.json('budget.json')
      raw = evidence.read('loopback-maven.jsonl') if evidence.present?('loopback-maven.jsonl')
      rows = raw ? raw.lines.map { |line| JSON.parse(line) } : []
      limit = AssessmentPublicationQueue::ASSESSMENT_REQUESTS
      byte_limit = AssessmentPublicationQueue::ASSESSMENT_BYTES
      bytes = rows.sum { |row| row.fetch('bytes') }
      valid_rows = rows.each_with_index.all? do |row, index|
        row['number'] == index + 1 && row['bytes'].is_a?(Integer) && row['bytes'].between?(0, MAX_ENTRY_BYTES) &&
          %w[GET HEAD].include?(row['method']) && [200, 404, 409, 429].include?(row['status']) &&
          (row.values_at('method', 'status') == ['GET', 200] || row['bytes'].zero?) &&
          row['path'].to_s.match?(MAVEN_FILE) && (row['path'].split('/') & %w[. ..]).empty?
      end
      unless state.values_at('request_limit', 'byte_limit', 'seed_sha256') == [limit, byte_limit, evidence.references.fetch('seed-receipt.json').fetch('sha256')] &&
             state['deadline_ns'].is_a?(Integer) && rows.size <= limit && bytes <= byte_limit && valid_rows
        raise Failure, 'Android Maven reuse ledger is unbound or exceeds the assessment limits'
      end

      attempts = Dir.glob('attempts/*/result.json', base: directory).map do |path|
        raise Failure, 'Invalid Android Maven attempt path' unless path.match?(%r{\Aattempts/[a-z0-9-]+/result\.json\z})

        evidence.json(path)
      end.sort_by { |row| row.fetch('started_ns') }
      raise Failure, 'Android Maven rehearsal attempt count outside bounds' unless attempts.size.between?(1, 10)

      total = { 'requests' => 0, 'bytes' => 0 }; last_finished = 0
      groups = rows.chunk { |entry| entry.fetch('attempt') }.to_a
      attempts.each do |attempt|
        name = attempt.fetch('attempt')
        raise Failure, 'Invalid Android Maven attempt identity' unless name.match?(/\A[a-z0-9-]+\z/)

        spent = groups.first&.first == name ? groups.shift.last : []
        before = total.dup
        total['requests'] += spent.size
        total['bytes'] += spent.sum { |row| row.fetch('bytes') }
        log = evidence.read("attempts/#{name}/android-debug.log")
        unless attempt['before'] == before && attempt.values_at('local_requests', 'local_bytes', 'deadline_ns', 'log_sha256') ==
               [total['requests'], total['bytes'], state['deadline_ns'], Digest::SHA256.hexdigest(log)] &&
               attempt['started_ns'] >= last_finished && attempt['finished_ns'].between?(attempt['started_ns'], state['deadline_ns'])
          raise Failure, 'Android Maven attempt did not continue the original ledger'
        end
        last_finished = attempt['finished_ns']
      end
      raise Failure, 'Android Maven ledger contains an unbound attempt' unless groups.empty? && total.values_at('requests', 'bytes') == [rows.size, bytes]

      seeded_lookups = rows.count { |row| seed.fetch('files').key?(row.fetch('path').sub(CHECKSUM, '')) }
      budget = { 'requests' => rows.size, 'charged_bytes' => bytes, 'request_limit' => limit, 'byte_limit' => byte_limit,
        'checksum_requests' => rows.count { |row| row.fetch('path').match?(CHECKSUM) }, 'seeded_file_requests' => seeded_lookups,
        'external_provider_requests' => 0, 'deadline_ns' => state.fetch('deadline_ns') }
      [budget, attempts]
    end

    def debug_apk(evidence, directory)
      paths = Dir.glob('checkout/build/tasks/_android-app_buildAndroidDebug/*.apk', base: directory)
      path = AssessmentTransformCoverage.one(paths, 'Fresh Android Debug APK is missing or ambiguous')
      raise Failure, 'Unexpected Android Debug APK path' unless path.match?(APK)

      raw = evidence.read(path, limit: 128 * 1024 * 1024)
      raise Failure, 'Fresh Android Debug APK is not a ZIP archive' unless raw.start_with?("PK\x03\x04".b)

      evidence.references.fetch(path).merge('path' => path)
    end

    def gradle_core(evidence, directory)
      paths = Dir.glob('toolchain-home/Library/Caches/JetBrains/Kotlin/extract.cache/*-gradle-9.8.1-bin.zip.*.d/lib/gradle-core-9.8.1.jar', base: directory)
      path = AssessmentTransformCoverage.one(paths, 'Delegated Gradle 9.8.1 core is missing or ambiguous')
      fingerprint = evidence.identity(evidence.read(path, limit: 16 * 1024 * 1024))
      unless fingerprint['sha256'] == AssessmentTransformCoverage::GRADLE_CORE
        raise Failure, 'Delegated Gradle core differs from the verified 9.8.1 distribution'
      end

      fingerprint
    end

    def packet(root, path, verify_only: false)
      directory = File.realpath(File.expand_path(path, root))
      unless directory.start_with?(File.join(File.realpath(root), '.maintenance') + '/')
        raise Failure, 'Android Maven reuse evidence must be inside the owned maintenance store'
      end

      source = Source.new(File.join(directory, 'checkout'))
      toolchain, pin = AssessmentToolchainBinding.baseline_pin(source)
      raise Failure, 'Android Maven reuse requires adopted Toolchain 0.14.1' unless toolchain == '0.14.1'

      evidence = AssessmentTransformCoverage::Evidence.new(directory)
      seed = cache_files!(evidence, directory)
      budget, attempts = replay_budget(evidence, directory, seed)
      app = AssessmentTransformCoverage.app(evidence, directory, attempt: attempts.last.fetch('attempt'), verify_files: true)
      if app['state'] == 'passed'
        build_core = gradle_core(evidence, directory)
        app['apk'] = debug_apk(evidence, directory)
      end
      source.verify!
      git = source.git_identity
      packet = { 'schema' => 1, 'kind' => 'adopted_android_maven_cache_rehearsal',
        'run_id' => Maintenance.digest([git, seed.fetch('manifest_sha256'), budget.fetch('deadline_ns')])[0, 32],
        'state' => app['state'] == 'passed' ? 'complete' : 'incomplete', 'git' => git, 'source_sha256' => Maintenance.digest(source.files),
        'tuple' => { 'toolchain' => toolchain, 'gradle' => AssessmentTransformCoverage::GRADLE, 'agp' => '9.3.1',
          'toolchain_archive_sha256' => pin.fetch('distribution_sha256'), 'delegated_gradle_core' => build_core },
        'seed' => seed.reject { |key, _| key == 'files' }, 'android_debug' => app, 'budget' => budget, 'attempts' => attempts,
        'evidence' => evidence.references, 'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false }
      sealed = packet.merge('packet_sha256' => Maintenance.digest(packet))
      report = File.join(directory, 'report.json')
      if verify_only || File.exist?(report)
        raise Failure, 'Android Maven reuse packet changed' unless JSON.parse(DependencyPatch.input(report)) == sealed
      else
        RunStore.atomic(report, sealed)
      end
      sealed
    rescue ArgumentError, KeyError, TypeError, NoMethodError, SystemCallError, JSON::ParserError
      raise Failure, 'Malformed or missing Android Maven reuse evidence'
    end
  end
end
