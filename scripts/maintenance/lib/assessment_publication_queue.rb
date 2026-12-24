# frozen_string_literal: true

require_relative 'assessment_compiler_libraries'
require_relative 'assessment_non_jar_ownership'
require_relative 'assessment_publication_checksum_cache'
require_relative 'run_store'

module Maintenance
  class AssessmentPublicationQueue
    ASSESSMENT_REQUESTS = 384
    ASSESSMENT_BYTES = 256 * 1024 * 1024
    LIMITS = { 'batches' => 8, 'publications_per_batch' => 32, 'batch_bytes' => 32 * 1024 * 1024,
      'requests' => 256, 'bytes' => 128 * 1024 * 1024, 'seconds' => 600 }.freeze
    TOTAL_BYTE_PAUSE = 'publication_total_byte_budget'
    ARCHIVE_HINT_REFUSAL = 'publication_archive_size_hint_insufficient'
    COMPACT_CHECKSUM_BYTES = 512
    COMPACT_CHECKSUM_REFUSAL = 'publication_compact_checksum_response_limit'
    PAUSES = %w[provider_request_budget provider_total_byte_budget provider_deadline provider_retry_after_active provider_http_429
      publication_request_budget publication_batch_byte_budget publication_deadline].push(TOTAL_BYTE_PAUSE).freeze
    attr_reader :pending_count, :path

    def initialize(path:, binding:, now: nil, max_age_seconds: 86_400, batches: LIMITS['batches'], checksum_cache: nil)
      @path = File.expand_path(path); @directory = File.dirname(@path); @binding = binding
      @clock = now || -> { Time.now.utc }; @max_age = max_age_seconds; @batch_count = batches
      @checksum_cache = checksum_cache
      raise Failure, 'invalid_publication_batch_count' unless batches.is_a?(Integer) && batches.between?(1, LIMITS['batches'])
    end

    def self.source_binding(root)
      source = Source.new(root)
      { 'source_sha256' => Maintenance.digest(source.files), 'git' => source.git_identity,
        'policy_sha256' => Maintenance.file_sha(File.join(root, 'maintenance-policy.json')) }
    end

    def self.read(path)
      raise Failure, 'unsafe_publication_checkpoint' unless File.realpath(File.dirname(path)) == File.dirname(path) && File.file?(path) && !File.symlink?(path) && File.size(path) <= AssessmentClasspaths::MAX_TEXT
      data = JSON.parse(File.read(path))
      raise Failure, 'publication_checkpoint_digest_mismatch' unless data['sha256'] == Maintenance.digest(data.reject { |key, _| key == 'sha256' })
      data
    rescue SystemCallError, JSON::ParserError
      raise Failure, 'publication_checkpoint_unavailable'
    end

    def save
      raise Failure, 'unsafe_publication_checkpoint' if File.symlink?(@path) || File.realpath(@directory) != @directory
      @state['sha256'] = Maintenance.digest(@state.reject { |key, _| key == 'sha256' })
      raise Failure, 'publication_checkpoint_size_limit' if JSON.generate(@state).bytesize > AssessmentClasspaths::MAX_TEXT
      RunStore.atomic(@path, @state)
    end

    def read_body(receipt, directory: @directory)
      file = File.join(directory, receipt.fetch('sha256') + '.body')
      # Bound the read itself and reject symlink/FIFO replacement, including a
      # change between checkpoint validation and later interpretation.
      File.open(file, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |stream|
        before = stream.stat
        raise Failure, 'publication_body_changed' unless before.file? && before.size == receipt.fetch('bytes')
        body = stream.read(receipt['bytes'] + 1)
        after = stream.stat; current = File.lstat(file)
        raise Failure, 'publication_body_changed' unless body && body.bytesize == receipt['bytes'] && Digest::SHA256.hexdigest(body) == receipt['sha256'] &&
          [before.dev, before.ino, before.size, before.mtime, before.ctime] == [after.dev, after.ino, after.size, after.mtime, after.ctime] &&
          !current.symlink? && current.dev == before.dev && current.ino == before.ino
        body
      end
    rescue SystemCallError
      raise Failure, 'publication_body_changed'
    end

    def validate
      raise Failure, 'publication_checkpoint_binding_mismatch' unless @state['schema'] == 1 && @state['binding'] == @expected && @state['limits'] == LIMITS
      raise Failure, 'publication_checkpoint_specs_changed' unless @state['specifications'] == @specifications
      created = Time.iso8601(@state.fetch('created_at')); now = @clock.call
      raise Failure, 'publication_checkpoint_expired_or_future' unless created <= now && now - created < LIMITS['seconds']
      outer = @expected['assessment_deadline'] && Time.iso8601(@expected['assessment_deadline'])
      raise Failure, 'publication_assessment_deadline' if outer && (now >= outer || outer - created > 2700)
      urls = @groups.map(&:first)
      raise Failure, 'invalid_publication_checkpoint_progress' unless @state['finished'].is_a?(Array) && @state['finished'].uniq == @state['finished'] && (@state['finished'] - urls).empty? && @state['batches'].is_a?(Array) && @state['batches'].size <= LIMITS['batches']
      ledger = @state.fetch('ledger')
      request_limits = @groups.each_with_object({}) do |(url, rows), limits|
        # Historical full-body reservations keep their original charge.
        limits[url] = [AssessmentCompilerLibraries::MAX_BODY]
        if rows.any? { |row| row.dig('lead', 'member') }
          archive_limit = maplibre_archive_identity(url)&.fetch('bytes') || @archive_size_hints[url]
          limits[url] << archive_limit if archive_limit
          next
        end

        fallback_limit = @jar_fallbacks[url]&.fetch('bytes') || AssessmentCompilerLibraries.direct_fallback_limit(rows)
        limits[url] << fallback_limit if fallback_limit
        limits[url + '.sha256'] = [AssessmentCompilerLibraries::MAX_CHECKSUM, COMPACT_CHECKSUM_BYTES]
      end
      raise Failure, 'invalid_publication_request_ledger' unless ledger.is_a?(Array) && ledger.size <= LIMITS['requests'] && ledger.all? do |entry|
        limit = entry['limit']; cost = entry['charged_bytes']; state = entry['state']
        request_limits.fetch(entry['url'], []).include?(limit) && cost.is_a?(Integer) &&
          (state == 'success' ? cost.between?(0, limit) : %w[reserved failure].include?(state) && cost == limit)
      end
      raise Failure, 'invalid_publication_aggregate_cost' unless @state['base_requests'].is_a?(Integer) && @state['base_requests'] >= 0 && @state['base_bytes'].is_a?(Integer) && @state['base_bytes'] >= 0 &&
        @state['base_requests'] + ledger.size <= ASSESSMENT_REQUESTS && @state['base_bytes'] + charged <= ASSESSMENT_BYTES && charged <= LIMITS['bytes']
      validate_compiler_ranges(@state.fetch('retained_compiler_ranges'), now) if @state.key?('retained_compiler_ranges')
      responses = @state.fetch('responses')
      raise Failure, 'invalid_publication_response_set' unless responses.is_a?(Hash)
      retained = responses.select { |_url, response| response['state'] == 'retained' }
      sidecars = retained.keys.count { |url| url.end_with?('.sha256') }
      artifacts = retained.reject { |url, _response| url.end_with?('.sha256') }
      retained_bytes = artifacts.values.sum { |response| response.fetch('receipt').fetch('bytes') }
      unless sidecars <= AssessmentPublicationChecksumCache::MAX_SIDECARS && artifacts.size <= AssessmentPublicationChecksumCache::MAX_ARTIFACTS &&
          retained_bytes.between?(0, LIMITS.fetch('bytes')) && responses.size - retained.size <= LIMITS['requests']
        raise Failure, 'invalid_publication_response_set'
      end
      unless retained.empty?
        single = @state['retained_checksum_origin']
        multiple = @state['retained_checksum_origins']
        origins = multiple || [single]
        sources = @checksum_cache&.sources(origins)
        unless !(single && multiple) && origins.is_a?(Array) && origins.any? && sources&.map { |source| source.fetch('reference') } == origins
          raise Failure, 'publication_retained_checksum_source_changed'
        end
        priors = sources.to_h { |source| [source.dig('reference', 'packet_sha256'), source] }
      end
      raise Failure, 'invalid_publication_throttles' unless @state['throttles'].is_a?(Hash) && @state['throttles'].all? { |host, stamp| AssessmentHTTP::HOSTS.include?(host) && Time.iso8601(stamp) }
      responses.each do |url, response|
        raise Failure, 'invalid_publication_response_url' unless request_limits.key?(url)
        stamp = Time.iso8601(response.fetch('retrieved_at'))
        raise Failure, 'publication_response_stale_or_future' unless stamp <= now && now - stamp <= @max_age
        if response['state'] == 'retained'
          validate_retained_response(url, response, priors)
          next
        end
        raise Failure, 'invalid_publication_response_url' unless ledger.any? { |entry| entry['url'] == url && entry['state'] == response['state'] }
        if response['state'] == 'success'
          receipt = response.fetch('receipt')
          raise Failure, 'publication_receipt_mismatch' unless receipt['url'] == url && receipt['request_sha256'] == Maintenance.digest(nil) && receipt['retrieved_at'] == response['retrieved_at'] &&
            receipt['transport_sha256'] == Maintenance.file_sha('/usr/bin/curl') && receipt['sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) &&
            receipt['bytes'].is_a?(Integer) && receipt['bytes'].between?(1, request_limits.fetch(url).max) &&
            ledger.any? { |entry| entry['url'] == url && entry['state'] == 'success' && entry['charged_bytes'] == receipt['bytes'] }
          read_body(receipt)
        else
          raise Failure, 'invalid_publication_failure' unless response['state'] == 'failure' && response['reason'].is_a?(String) && response['reason'].bytesize <= 1024
        end
      end
    rescue KeyError, TypeError, NoMethodError, ArgumentError
      raise Failure, 'malformed_publication_checkpoint'
    end

    def annotated_retained_response(receipt, prior)
      receipt.merge('retained_from_packet_sha256' => prior.fetch('reference').fetch('packet_sha256'))
    end

    def checksum_matches?(url, body, rows)
      digest = AssessmentCompilerLibraries.checksum(body, url)
      rows.all? { |row| row.dig('identity', 'sha256') == digest }
    end

    def validate_retained_response(url, response, priors)
      publication = url.delete_suffix('.sha256')
      receipt = response.fetch('receipt')
      prior = priors[receipt['retained_from_packet_sha256']]
      original = prior&.dig('receipts', url)
      unless @state['finished'].include?(publication) && original &&
        receipt == annotated_retained_response(original, prior) && response['retrieved_at'] == original['retrieved_at'] &&
        retained_response_matches?(url, publication, read_body(receipt), original, @groups.to_h.fetch(publication))
        raise Failure, 'publication_retained_checksum_binding_mismatch'
      end
    end

    def retained_response_matches?(url, publication, body, receipt, rows)
      return checksum_matches?(publication, body, rows) if url.end_with?('.sha256')

      maplibre = maplibre_archive_identity(url)
      limit = maplibre&.fetch('bytes') || @jar_fallbacks[url]&.fetch('bytes') || AssessmentCompilerLibraries::MAX_BODY
      return false unless receipt.fetch('bytes').between?(1, limit)

      identity = receipt.slice('sha256', 'bytes')
      members = {}
      rows.all? do |row|
        name = row.dig('lead', 'member')
        expected = row.fetch('identity').slice('sha256', 'bytes')
        if name
          selected = members[name] ||= AssessmentCompilerLibraries.member(body, name, expected_archive_bytes: maplibre&.fetch('bytes'))
          selected == expected
        else
          identity == expected
        end
      end
    end

    def reuse_publications
      # Once a checkpoint admits receipts, recovery validates the original
      # sources without consulting the mutable cache pointer.
      return unless @checksum_cache && @groups.any? && !@state.key?('retained_checksum_origin') && !@state.key?('retained_checksum_origins')

      sources = @checksum_cache.sources
      return if sources.empty?

      used = []
      attempts = { checksum: 0, artifact: 0 }
      artifact_bytes = 0
      groups = @groups.reject do |url, _rows|
        @state['finished'].include?(url) || @state['responses'].key?(url + '.sha256') || @state['responses'].key?(url)
      end
      groups.each do |publication, rows|
        urls = rows.any? { |row| row.dig('lead', 'member') } ? [publication] : [publication + '.sha256', publication]
        urls.any? do |url|
          lane, limit = url.end_with?('.sha256') ? [:checksum, AssessmentPublicationChecksumCache::MAX_SIDECARS] :
            [:artifact, AssessmentPublicationChecksumCache::MAX_ARTIFACTS]
          candidates = sources.filter_map do |source|
            original = source.fetch('receipts')[url]
            [source, original] if original
          end
          candidates.sort_by { |_source, original| original['retrieved_at'].to_s }.reverse_each.any? do |source, original|
            now = @clock.call
            break false if attempts.fetch(lane) >= limit || remaining_seconds(now) <= 10
            next false unless fresh_response?(original, now)
            next false if lane == :artifact && artifact_bytes + original.fetch('bytes') > LIMITS.fetch('bytes')

            attempts[lane] += 1
            artifact_bytes += original.fetch('bytes') if lane == :artifact
            next false unless reuse_response(url, publication, rows, source, original)

            used << source.fetch('reference')
            true
          end
        end
      end
      origins = used.uniq
      return if origins.empty?

      if origins.one?
        @state['retained_checksum_origin'] = origins.first
      else
        @state['retained_checksum_origins'] = origins
      end
      save
    end

    def fresh_response?(receipt, now)
      stamp = Time.iso8601(receipt.fetch('retrieved_at'))
      stamp <= now && now - stamp <= @max_age
    rescue KeyError, TypeError, ArgumentError
      false
    end

    def reuse_response(url, publication, rows, source, original)
      body = read_body(original, directory: source.fetch('directory'))
      return unless retained_response_matches?(url, publication, body, original, rows)

      file = File.join(@directory, original.fetch('sha256') + '.body')
      begin
        File.open(file, File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) { |stream| stream.write(body) }
      rescue Errno::EEXIST
        read_body(original)
      end
      @state['responses'][url] = { 'state' => 'retained', 'retrieved_at' => original.fetch('retrieved_at'),
        'receipt' => annotated_retained_response(original, source) }
      @state['finished'] << publication
      true
    rescue Failure, ArgumentError, KeyError, SystemCallError
      # Try the next sealed source, or use ordinary bounded acquisition.
      false
    end

    def self.resume(root, path, http: nil)
      root = File.realpath(root); path = File.expand_path(path, root)
      relative = path.delete_prefix(root + '/')
      raise Failure, 'publication_resume_requires_owned_queue' unless relative.match?(%r{\A\.maintenance/release-assessments/[0-9a-f]{32}/evidence/publication-queue\.json\z})
      data = read(path); binding = data.fetch('binding')
      current = source_binding(root)
      raise Failure, 'publication_resume_source_changed' unless current.all? { |key, value| binding[key] == value }
      verify_file = lambda do |reference|
        file = reference.fetch('file')
        raise Failure, 'unsafe_publication_qualification_reference' unless file.match?(%r{\A\.maintenance/runs-release-assessment/[0-9a-f]{32}(?:\.result\.json|/steps/(?:baseline|candidate)-toolchain-mobile/(?:assessment-provenance|compiler-traces|downloaded-artifacts)\.json)\z})
        full = File.join(root, file)
        raise Failure, 'publication_qualification_changed' unless File.file?(full) && !File.symlink?(full) && File.realpath(full) == full && File.size(full) <= AssessmentClasspaths::MAX_TEXT && Maintenance.file_sha(full) == reference.fetch('sha256')
        JSON.parse(File.read(full))
      end
      qualification = verify_file.call(binding.fetch('qualification_result'))
      unless qualification['state'] == 'checks_passed' && qualification.dig('binding', 'source_sha256') == current['source_sha256'] && qualification.dig('binding', 'git') == current['git']
        raise Failure, 'publication_qualification_not_current_passed_pair'
      end
      prefix = binding.fetch('qualification_result').fetch('file').delete_suffix('.result.json')
      phase_provenance = binding.fetch('phase_provenance')
      phase_traces = binding.fetch('phase_compiler_traces', {})
      phase_downloads = binding.fetch('phase_downloaded_artifacts', {})
      unless phase_provenance.keys.sort == %w[baseline candidate] &&
          [phase_traces, phase_downloads].all? { |refs| refs.empty? || refs.keys.sort == phase_provenance.keys.sort && refs.values.all? { |ref| ref.is_a?(Hash) } }
        raise Failure, 'publication_resume_phase_coverage'
      end
      phase_provenance.each do |phase, reference|
        control = prefix + '/steps/' + phase + '-toolchain-mobile/'
        raise Failure, 'publication_phase_path_mismatch' unless reference['file'] == control + 'assessment-provenance.json'
        provenance = verify_file.call(reference)
        classpaths = nil
        traces = nil
        if (trace_ref = phase_traces[phase])
          raise Failure, 'publication_phase_path_mismatch' unless trace_ref['file'] == control + 'compiler-traces.json'
          traces = verify_file.call(trace_ref)
          classpaths = AssessmentClasspaths.analyze(provenance.fetch('owner_inputs'), provenance.fetch('archives'), traces: traces)
        end
        non_jars = if (download_ref = phase_downloads[phase])
                     raise Failure, 'publication_phase_path_mismatch' unless download_ref['file'] == control + 'downloaded-artifacts.json'

                     AssessmentNonJarOwnership.selection(provenance.fetch('owner_inputs'), verify_file.call(download_ref), traces: traces)
                   end
        spec = AssessmentCompilerLibraries.requirements(provenance, classpaths: classpaths, delegated_non_jars: non_jars&.fetch('requirements'))
        raise Failure, 'publication_phase_specification_changed' unless spec == data.fetch('specifications').fetch(phase)
      end
      policy = JSON.parse(File.read(File.join(root, 'maintenance-policy.json')))
      queue = new(path: path, binding: binding.reject { |key, _| %w[phase_specifications_sha256 registry].include?(key) },
        max_age_seconds: policy.fetch('release_evidence_max_age_hours') * 3600,
        checksum_cache: AssessmentPublicationChecksumCache.new(root, policy_sha256: current.fetch('policy_sha256')))
      http ||= AssessmentHTTP.new(File.dirname(path), max_requests: LIMITS['requests'], seconds: LIMITS['seconds'], max_total_bytes: LIMITS['bytes'])
      results = queue.collect(http, data.fetch('specifications'))
      raise Failure, 'publication_resume_source_changed' unless current == source_binding(root)
      report = { 'schema' => 1, 'scope' => 'publication_recovery_not_full_assessment_or_advisory_renewal', 'state' => 'incomplete',
        'phases' => results, 'provider_requests' => http.requests, 'adoption_authorized' => false, 'retirement_authorized' => false,
        'assessment_prerequisite_complete' => false, 'old_packet_freshness_renewed' => false }
      report['sha256'] = Maintenance.digest(report)
      target = File.join(File.dirname(path), 'publication-recovery-' + SecureRandom.hex(8) + '.json')
      RunStore.atomic(target, report)
      report.slice('state', 'scope', 'sha256', 'provider_requests', 'adoption_authorized', 'assessment_prerequisite_complete').merge(
        'result' => target, 'phases' => results.transform_values { |row| row.slice('coverage', 'publication_queue', 'gaps') })
    end

    def self.retained_compiler_jars(root, path)
      require_relative 'assessment_packet'

      packet, path, seal = AssessmentPacket.read(File.realpath(root), path)
      libraries = AssessmentCompilerLibraries
      versions = libraries::KOTLIN_COMPILER_JARS.values.map { |jar| jar.fetch('version') }
      candidate = packet.fetch('assessments').find do |entry|
        entry['assessment_started'] && entry['component'] == 'kotlin' && [entry['baseline'], entry.dig('release', 'version')] == versions
      end
      raise Failure, 'compiler_jar_retained_pair_missing' unless candidate

      stages = candidate.fetch('stages')
      native = stages.dig('qualification', 'run_id')
      unless stages.dig('qualification', 'state') == 'complete' && native.is_a?(String) && native.match?(/\A[0-9a-f]{32}\z/)
        raise Failure, 'compiler_jar_retained_qualification_invalid'
      end
      directory = File.dirname(path)
      queue = read(File.join(directory, 'evidence', 'publication-queue.json'))
      queue_binding = queue.fetch('binding')
      unless %w[source_sha256 policy_sha256 git].all? { |key| packet.fetch(key) == queue_binding.fetch(key) } &&
          queue_binding.fetch('registry') == ENV.fetch('KOTLIN_DEFAULT_MAVEN_CENTRAL_URL', 'https://repo.maven.apache.org/maven2')
        raise Failure, 'compiler_jar_retained_binding_changed'
      end

      targets = libraries::KOTLIN_COMPILER_JARS.to_h do |phase, jar|
        relative = "native/#{native}/assessment-advisories-#{phase}.json"
        sha = stages.fetch('evidence').fetch('files').fetch(relative)
        summary = stages.fetch('security').fetch('advisories').fetch(phase)
        file = File.join(directory, relative)
        unless sha == summary.fetch('receipt_sha256') && File.realpath(file) == file && File.size(file) <= AssessmentClasspaths::MAX_TEXT
          raise Failure, 'compiler_jar_retained_phase_receipt_invalid'
        end
        AssessmentPacket.reference!(file, sha)
        receipt = JSON.parse(File.read(file)).fetch('compiler_library_ownership')
        spec = queue.fetch('specifications').fetch(phase)
        unless receipt.dig('publication_queue', 'checkpoint_sha256') == queue.fetch('sha256') &&
            Maintenance.digest(receipt) == summary.dig('compiler_library_ownership', 'sha256') &&
            Maintenance.digest(spec) == receipt.fetch('requirements_sha256')
          raise Failure, 'compiler_jar_retained_phase_binding_changed'
        end

        url = libraries.kotlin_compiler_jar_url(jar.fetch('version'))
        group, rows = libraries.publications(phase => spec).find { |publication, _| publication == url }
        raise Failure, 'compiler_jar_retained_selected_input_missing' unless group && rows.one?

        input = rows.first
        identity = input.fetch('identity').slice('sha256', 'bytes')
        unless identity.fetch('bytes') == jar.fetch('bytes') && exact_compiler_archive?(spec, input, identity)
          raise Failure, 'compiler_jar_retained_selected_archive_missing'
        end
        [phase, { 'url' => url, 'identity' => identity, 'input_path' => input.fetch('path'), 'phase_receipt_sha256' => sha }]
      end
      [targets, { 'retained_packet_sha256' => seal, 'native_run_id' => native, 'source_sha256' => packet.fetch('source_sha256'),
        'registry' => queue_binding.fetch('registry'), 'policy_sha256' => packet.fetch('policy_sha256') }]
    rescue KeyError, TypeError, JSON::ParserError, SystemCallError
      raise Failure, 'compiler_jar_retained_evidence_unavailable'
    end

    def self.exact_compiler_archive?(spec, input, identity)
      path = input.fetch('path')
      scope, relative = path.split('/', 2)
      archives = spec.fetch('archives').select do |archive|
        archive.values_at('scope', 'path') == [scope.delete_prefix('{').delete_suffix('}'), relative] &&
          archive.fetch('compiler_input_paths').include?(path)
      end
      archives.one? && archives.first.fetch('identity').slice('sha256', 'bytes') == identity
    end

    def self.collect_compiler_jar_ranges(http, targets, retain_chunks: false)
      chunk_bytes = [AssessmentHTTP::MAX_BYTES, LIMITS.fetch('batch_bytes')].min
      ranges_per_batch = LIMITS.fetch('batch_bytes') / chunk_bytes
      plans = targets.transform_values do |target|
        size = target.fetch('identity').fetch('bytes')
        (0...size).step(chunk_bytes).map { |offset| [offset, [size - offset, chunk_bytes].min] }.each_slice(ranges_per_batch).to_a
      end
      batches = plans.values.flatten(1)
      bytes = batches.flatten(1).sum { |_, length| length }
      requests = batches.sum(&:size)
      unless batches.size <= LIMITS.fetch('batches') && bytes <= LIMITS.fetch('bytes') && bytes <= ASSESSMENT_BYTES &&
          requests <= LIMITS.fetch('requests') && requests <= ASSESSMENT_REQUESTS
        raise Failure, 'compiler_jar_range_plan_over_budget'
      end
      http.require_capacity!(requests: requests, bytes: bytes)

      targets.to_h do |phase, target|
        sha = Digest::SHA256.new
        size = 0
        receipts = []
        etag = nil
        begin
          plans.fetch(phase).each do |batch|
            batch.each do |offset, length|
              body, receipt = http.compiler_jar_range(target.fetch('url'), offset, length, etag: etag)
              etag ||= receipt.fetch('etag')
              if retain_chunks
                file = File.join(http.output, receipt.fetch('sha256') + '.body')
                File.open(file, File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) { |stream| stream.write(body) } unless File.exist?(file)
              end
              sha.update(body)
              size += body.bytesize
              receipts << receipt
            end
          end
          observed = { 'sha256' => sha.hexdigest, 'bytes' => size }
          raise Failure, 'compiler_jar_published_bytes_differ' unless observed == target.fetch('identity')

          [phase, target.merge('state' => 'published_library_bytes_match', 'archive_state' => 'published_library_archive_bytes_match',
            'observed' => observed, 'range_receipts' => receipts)]
        rescue Failure, SystemCallError => error
          [phase, target.merge('state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'compiler_jar_chunk_storage_failed', 'range_receipts' => receipts)]
        end
      end
    end

    def self.verify_compiler_jar_ranges(root, path, output:)
      require_relative 'release_assessment'

      targets, binding = retained_compiler_jars(root, path)
      directory = Dir.mktmpdir('compiler-jar-ranges-', File.realpath(output))
      http = AssessmentHTTP.new(directory, max_requests: LIMITS.fetch('requests'), max_total_bytes: LIMITS.fetch('bytes'), seconds: LIMITS.fetch('seconds'))
      phases = collect_compiler_jar_ranges(http, targets, retain_chunks: true)
      state = phases.values.all? { |entry| entry['state'] == 'published_library_bytes_match' } ? 'compiler_jars_verified' : 'incomplete'
      report = binding.merge('schema' => 1, 'state' => state, 'scope' => 'retained_compiler_jar_range_proof',
        'phases' => phases, 'provider_requests' => http.requests, 'charged_bytes' => http.charged_bytes,
        'provider_failures' => http.failures, 'chunks_retained' => true, 'limits' => LIMITS, 'transport_sha256' => Maintenance.file_sha('/usr/bin/curl'),
        'old_packet_freshness_renewed' => false, 'assessment_prerequisite_complete' => false, 'adoption_authorized' => false)
      report['sha256'] = Maintenance.digest(report)
      result = File.join(directory, 'result.json')
      RunStore.atomic(result, report)
      if state == 'compiler_jars_verified'
        RunStore.atomic(File.join(File.dirname(directory), 'latest.json'), { 'directory' => File.basename(directory), 'sha256' => report.fetch('sha256') })
      end
      report.slice('state', 'scope', 'sha256', 'provider_requests', 'charged_bytes').merge('result' => result,
        'phases' => phases.transform_values { |entry| entry.slice('state', 'reason', 'archive_state', 'observed') })
    end

    def compiler_range_store
      parent = @directory[%r{\A(.*/\.maintenance)/(?:release-assessments|watch-reports)/.+/evidence\z}, 1]
      return unless parent

      store = File.join(parent, 'compiler-jar-ranges')
      store if File.directory?(store) && File.realpath(store) == store
    end

    def self.read_range_file(path, limit, exact: nil)
      File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |stream|
        stat = stream.stat
        raise Failure, 'compiler_jar_range_file_invalid' unless stat.file? && stat.size.between?(1, limit) && (!exact || stat.size == exact)

        bytes = stream.read(limit + 1)
        raise Failure, 'compiler_jar_range_file_invalid' unless bytes && bytes.bytesize == stat.size

        bytes
      end
    end

    def compiler_range_reference(directory, proof, phase, now)
      library = AssessmentCompilerLibraries
      jar = library::KOTLIN_COMPILER_JARS.fetch(phase)
      url = library.kotlin_compiler_jar_url(jar.fetch('version'))
      rows = Array(@specifications.dig(phase, 'inputs')).select { |input| input['state'] == 'reference_lead' && input.dig('lead', 'url') == url }
      entry = proof.fetch('phases').fetch(phase)
      identity = entry.fetch('identity')
      unless rows.one? && @groups.to_h.fetch(url).one? && entry.values_at('url', 'input_path') == [url, rows.first.fetch('path')] &&
          identity == rows.first.fetch('identity').slice('sha256', 'bytes') && entry['observed'] == identity &&
          entry['state'] == 'published_library_bytes_match' && identity.fetch('bytes') == jar.fetch('bytes')
        raise Failure, 'compiler_jar_range_current_selection_changed'
      end

      offset = 0
      etag = nil
      first = nil
      stamps = []
      digest = Digest::SHA256.new
      receipts = entry.fetch('range_receipts')
      total = identity.fetch('bytes')
      count = (total + AssessmentHTTP::MAX_BYTES - 1) / AssessmentHTTP::MAX_BYTES
      raise Failure, 'compiler_jar_range_replay_count_invalid' unless receipts.is_a?(Array) && receipts.size == count

      receipts.each do |receipt|
        length = [total - offset, AssessmentHTTP::MAX_BYTES].min
        requested = { 'range' => "bytes=#{offset}-#{offset + length - 1}", 'if_match' => etag }
        sha, tag = receipt.values_at('sha256', 'etag')
        stamp = Time.iso8601(receipt.fetch('retrieved_at'))
        unless receipt.values_at('url', 'offset', 'bytes', 'total_bytes', 'request_sha256') == [url, offset, length, total, Maintenance.digest(requested)] &&
            tag.is_a?(String) && tag.match?(/\A"[\x21\x23-\x7e]{1,128}"\z/) && (!etag || tag == etag) &&
            (!stamps.last || stamp >= stamps.last) && stamp <= now && now - stamp <= @max_age && AssessmentPacket::SHA.match?(sha.to_s)
          raise Failure, 'compiler_jar_range_replay_receipt_invalid'
        end
        etag ||= tag
        first ||= receipt.fetch('retrieved_at')
        stamps << stamp
        body = self.class.read_range_file(File.join(directory, sha + '.body'), AssessmentHTTP::MAX_BYTES, exact: length)
        raise Failure, 'compiler_jar_range_replay_chunk_changed' unless Digest::SHA256.hexdigest(body) == sha

        digest.update(body)
        offset += length
      end
      unless offset == total && digest.hexdigest == identity.fetch('sha256')
        raise Failure, 'compiler_jar_range_replay_jar_changed'
      end

      rows.first.fetch('lead').slice('component', 'extension', 'url').merge('state' => 'collected', 'identity' => identity,
        'authority' => 'published_artifact_range_replay', 'request_url' => url, 'retrieved_at' => first,
        'receipt_sha256' => Maintenance.digest(receipts), 'range_proof_sha256' => proof.fetch('sha256'),
        'range_proof_packet_sha256' => proof.fetch('retained_packet_sha256'), 'range_proof_phase' => phase)
    end

    def replay_compiler_ranges(store, origin, now)
      name, sha = origin.values_at('directory', 'sha256')
      unless name.is_a?(String) && name.match?(/\Acompiler-jar-ranges-[a-zA-Z0-9-]{1,100}\z/) && AssessmentPacket::SHA.match?(sha.to_s)
        raise Failure, 'compiler_jar_range_origin_invalid'
      end
      directory = File.join(store, name)
      raise Failure, 'compiler_jar_range_directory_invalid' unless File.realpath(directory) == directory

      proof = JSON.parse(self.class.read_range_file(File.join(directory, 'result.json'), 64 * 1024))
      unless proof.values_at('schema', 'scope', 'state', 'chunks_retained', 'sha256', 'limits') ==
          [1, 'retained_compiler_jar_range_proof', 'compiler_jars_verified', true, sha, LIMITS] &&
          Maintenance.digest(proof.reject { |key, _| key == 'sha256' }) == sha &&
          proof.values_at('registry', 'policy_sha256') == @expected.values_at('registry', 'policy_sha256') &&
          proof.fetch('phases').keys.sort == %w[baseline candidate] && AssessmentPacket::SHA.match?(proof.fetch('retained_packet_sha256').to_s) &&
          proof['transport_sha256'] == Maintenance.file_sha('/usr/bin/curl')
        raise Failure, 'compiler_jar_range_origin_invalid'
      end
      references = %w[baseline candidate].map { |phase| compiler_range_reference(directory, proof, phase, now) }
      cost = proof.slice('provider_requests', 'charged_bytes')
      unless proof['provider_failures'] == [] && cost.values_at('provider_requests', 'charged_bytes') ==
          [proof.fetch('phases').values.sum { |phase| phase.fetch('range_receipts').size }, references.sum { |reference| reference.dig('identity', 'bytes') }]
        raise Failure, 'compiler_jar_range_origin_cost_invalid'
      end

      { 'origin' => origin, 'references' => references, 'original_acquisition' => cost }
    end

    def reuse_compiler_ranges
      return if @state['retained_compiler_ranges']
      store = compiler_range_store
      return unless store && AssessmentCompilerLibraries::KOTLIN_COMPILER_JARS.values.all? do |jar|
        url = AssessmentCompilerLibraries.kotlin_compiler_jar_url(jar.fetch('version'))
        @groups.any? { |publication, _| publication == url } && !@state['finished'].include?(url) &&
          @state['ledger'].none? { |entry| [url, url + '.sha256'].include?(entry['url']) }
      end

      begin
        origin = JSON.parse(self.class.read_range_file(File.join(store, 'latest.json'), 4096))
        retained = replay_compiler_ranges(store, origin, @clock.call)
      rescue Failure, KeyError, TypeError, NoMethodError, ArgumentError, JSON::ParserError, SystemCallError
        # Invalid optional evidence leaves both publications on the normal route.
        return
      end
      @state['retained_compiler_ranges'] = @checked_compiler_ranges = retained
      @state['finished'].concat(retained.fetch('references').map { |reference| reference.fetch('url') })
      save
    end

    def validate_compiler_ranges(data, now)
      store = compiler_range_store
      raise Failure, 'compiler_jar_range_checkpoint_origin_missing' unless store

      @checked_compiler_ranges ||= replay_compiler_ranges(store, data.fetch('origin'), now)
      unless data == @checked_compiler_ranges && data.fetch('references').all? do |reference|
        url = reference.fetch('url')
        stamp = Time.iso8601(reference.fetch('retrieved_at'))
        stamp <= now && now - stamp <= @max_age && @state['finished'].include?(url) &&
          @state['ledger'].none? { |entry| [url, url + '.sha256'].include?(entry['url']) }
      end
        raise Failure, 'compiler_jar_range_checkpoint_changed'
      end
    rescue KeyError, TypeError, NoMethodError, ArgumentError, JSON::ParserError, SystemCallError
      raise Failure, 'compiler_jar_range_checkpoint_changed'
    end

    def charged; @state.fetch('ledger').sum { |entry| entry.fetch('charged_bytes') }; end

    def remaining_seconds(now = @clock.call)
      remaining = LIMITS['seconds'] - (now - Time.iso8601(@state.fetch('created_at')))
      @expected['assessment_deadline'] ? [remaining, Time.iso8601(@expected['assessment_deadline']) - now].min : remaining
    end

    def fetch(http, url, limit, cached_only: false)
      remaining = remaining_seconds
      raise Failure, 'publication_deadline' unless remaining > 10
      if (response = @state['responses'][url])
        raise Failure, response.fetch('reason') if response['state'] == 'failure'
        receipt = response.fetch('receipt'); body = read_body(receipt)
        raise Failure, 'provider_response_size' if body.bytesize > limit
        http.receipts << receipt unless http.receipts.include?(receipt)
        return body
      end
      raise Failure, 'publication_cached_response_missing' if cached_only
      host = URI(url).host
      until_time = @state.fetch('throttles')[host]
      raise Failure, 'provider_retry_after_active' if until_time && Time.iso8601(until_time) > @clock.call
      ledger = @state.fetch('ledger')
      unconfirmed = scoped_attempt_gap(url)
      raise Failure, unconfirmed if unconfirmed && ledger.any? { |entry| entry['url'] == url }
      raise Failure, 'publication_request_budget' if ledger.size >= LIMITS['requests'] || @state['base_requests'] + ledger.size >= ASSESSMENT_REQUESTS
      used = charged
      available = [LIMITS['bytes'], ASSESSMENT_BYTES - @state['base_bytes']].min - used
      requested_limit = limit
      compact_checksum = limit > available && limit == AssessmentCompilerLibraries::MAX_CHECKSUM && url.end_with?('.sha256')
      if limit > available
        # Use the standard cap when it fits. A compact checksum only changes
        # the transport reservation; the exact checksum parser still applies.
        limit = compact_checksum ? COMPACT_CHECKSUM_BYTES : @archive_size_hints.fetch(url, limit)
        raise Failure, TOTAL_BYTE_PAUSE if limit > available
      end
      raise Failure, 'publication_batch_byte_budget' if used - @batch_start_bytes + limit > LIMITS['batch_bytes']
      # Persist the worst-case cost before transport. A crash cannot erase an
      # issued request or give a fresh process a new quota.
      reservation = { 'url' => url, 'limit' => limit, 'charged_bytes' => limit, 'state' => 'reserved' }
      ledger << reservation; save
      begin
        body = http.get(url, json: false, max_bytes: limit, seconds: remaining - 10)
        receipt = http.receipts.reverse.find { |row| row['url'] == url && row['sha256'] == Digest::SHA256.hexdigest(body) }
        raise Failure, 'publication_receipt_missing' unless receipt
        reservation.merge!('state' => 'success', 'charged_bytes' => body.bytesize)
        @state['responses'][url] = { 'state' => 'success', 'retrieved_at' => receipt.fetch('retrieved_at'), 'receipt' => receipt }
        save; body
      rescue Failure => error
        reservation['state'] = 'failure'
        reason = error.message
        if limit < requested_limit && reason == 'provider_response_size'
          reason = compact_checksum ? COMPACT_CHECKSUM_REFUSAL : ARCHIVE_HINT_REFUSAL
        end
        unless PAUSES.include?(reason)
          @state['responses'][url] = { 'state' => 'failure', 'retrieved_at' => @clock.call.iso8601, 'reason' => reason }
        end
        backoff = http.failures.reverse.find { |row| row['url'] == url && row['retry_after'] }&.fetch('retry_after')
        @state['throttles'][host] = backoff if backoff
        save
        raise if reason == error.message

        raise Failure, reason
      end
    end

    def maplibre_archive_identity(url)
      @maplibre_archive.fetch('identity') if @maplibre_archive && @maplibre_archive.fetch('url') == url
    end

    def scoped_attempt_gap(url)
      return 'publication_maplibre_archive_attempt_unconfirmed' if maplibre_archive_identity(url)
      return unless @jar_fallbacks.key?(url)
      return 'publication_icu4j_jar_attempt_unconfirmed' if url == AssessmentCompilerLibraries.icu4j_jar_url

      'publication_swift_exporter_jar_attempt_unconfirmed'
    end

    def interpret(http, url, rows, cached_only: false)
      AssessmentCompilerLibraries.reference(http, url, rows,
        fetch: ->(target, limit) { fetch(http, target, limit, cached_only: cached_only) }, artifact_fallback: true,
        maplibre_archive: maplibre_archive_identity(url), jar_fallback: @jar_fallbacks[url],
        retained_body: @state.dig('responses', url, 'state') == 'retained')
    rescue Failure => error
      raise if cached_only && %w[publication_cached_response_missing publication_body_changed publication_receipt_mismatch].include?(error.message)
      rows.first.fetch('lead').slice('component', 'extension', 'classifier', 'url').merge('state' => 'incomplete', 'reason' => error.message)
    end

    def collect(http, specifications)
      raise Failure, 'publication_queue_directory_mismatch' unless File.realpath(@directory) == @directory && File.realpath(http.output) == @directory
      AssessmentCompilerPlugins.artifact_url('group' => 'example', 'name' => 'registry-validation', 'version' => '1')
      @checked_compiler_ranges = nil
      @specifications = specifications
      @groups = AssessmentCompilerLibraries.publications(specifications)
      @maplibre_archive = AssessmentCompilerLibraries.paired_maplibre_archive(specifications)
      @jar_fallbacks = AssessmentCompilerLibraries.scoped_jar_fallbacks(specifications)
      @archive_size_hints = @groups.filter_map do |url, rows|
        next if maplibre_archive_identity(url)

        whole_archives = rows.reject { |row| row.dig('lead', 'member') }
        next if whole_archives.empty? || whole_archives.size == rows.size

        [url, AssessmentCompilerLibraries.whole_file_limit(whole_archives)]
      end.to_h
      @expected = @binding.merge('phase_specifications_sha256' => Maintenance.digest(specifications),
        'registry' => ENV.fetch('KOTLIN_DEFAULT_MAVEN_CENTRAL_URL', 'https://repo.maven.apache.org/maven2'))
      lock = @path + '.lock'
      raise Failure, 'unsafe_publication_queue_lease' if File.symlink?(lock)
      File.open(lock, File::RDWR | File::CREAT | File::NOFOLLOW, 0o600) do |lease|
        raise Failure, 'publication_queue_active' unless lease.flock(File::LOCK_EX | File::LOCK_NB)
        @state = if File.exist?(@path) || File.symlink?(@path)
                   self.class.read(@path)
                 else
                   { 'schema' => 1, 'binding' => @expected, 'limits' => LIMITS, 'specifications' => specifications,
                     'created_at' => @clock.call.iso8601(6), 'base_requests' => http.requests, 'base_bytes' => http.charged_bytes,
                     'finished' => [], 'ledger' => [], 'responses' => {}, 'batches' => [], 'throttles' => {} }
                 end
        validate
        reuse_publications
        reuse_compiler_ranges
        retained_ranges = @state.fetch('retained_compiler_ranges', {})
        references = retained_ranges.fetch('references', []).dup
        ranged = references.map { |reference| reference.fetch('url') }
        references.concat(@groups.filter_map do |url, rows|
          interpret(http, url, rows, cached_only: true) if @state['finished'].include?(url) && !ranged.include?(url)
        end)
        stop_reason = nil
        byte_deferred = {}
        @batch_count.times do
          pending = @groups.reject { |url, _| @state['finished'].include?(url) || byte_deferred.key?(url) }
          break if pending.empty?
          if @state['batches'].size >= LIMITS['batches']
            stop_reason = 'publication_batch_count_budget'; break
          end
          @batch_start_bytes = charged
          batch = { 'started_at' => @clock.call.iso8601, 'attempted' => [] }; @state['batches'] << batch; save
          pending.take(LIMITS['publications_per_batch']).each do |url, rows|
            batch['attempted'] << url; save
            reference = interpret(http, url, rows)
            if [TOTAL_BYTE_PAUSE, COMPACT_CHECKSUM_REFUSAL].include?(reference['reason'])
              # Aggregate headroom can only shrink. An oversized compact
              # response is retained so resuming does not reissue it.
              byte_deferred[url] = reference
              next
            end
            if PAUSES.include?(reference['reason'])
              stop_reason = reference['reason']; break
            end
            @state['finished'] << url; references << reference; save
          end
          break if stop_reason && stop_reason != 'publication_batch_byte_budget'
          stop_reason = nil if stop_reason == 'publication_batch_byte_budget'
        end
        @pending_count = @groups.size - @state['finished'].size
        if @pending_count.positive?
          stop_reason ||= @pending_count == byte_deferred.size ? TOTAL_BYTE_PAUSE : 'publication_batch_yield'
          references += @groups.reject { |url, _| @state['finished'].include?(url) }.map do |url, rows|
            byte_deferred.fetch(url) do
              rows.first.fetch('lead').slice('component', 'extension', 'classifier', 'url').merge('state' => 'incomplete', 'reason' => stop_reason)
            end
          end
        end
        validate
        cost = { 'state' => @pending_count.zero? ? 'exhausted' : 'paused', 'pending_publications' => @pending_count,
          'finished_publications' => @state['finished'].size, 'byte_deferred_publications' => byte_deferred.size, 'batches' => @state['batches'].size, 'charged_requests' => @state['ledger'].size,
          'charged_bytes' => charged, 'base_requests' => @state['base_requests'], 'base_bytes' => @state['base_bytes'],
          'retained_checksum_publications' => @state['responses'].count { |url, response| url.end_with?('.sha256') && response['state'] == 'retained' },
          'retained_artifact_publications' => @state['responses'].count { |url, response| !url.end_with?('.sha256') && response['state'] == 'retained' },
          'created_at' => @state['created_at'], 'limits' => LIMITS, 'checkpoint_sha256' => @state['sha256'], 'reason' => stop_reason }
        if ranged.any?
          cost['retained_compiler_range_publications'] = ranged.size
          cost['retained_compiler_range_proof'] = retained_ranges.fetch('origin').fetch('sha256')
          cost['retained_compiler_range_original_acquisition'] = retained_ranges.fetch('original_acquisition')
        end
        specifications.to_h do |phase, spec|
          [phase, spec ? AssessmentCompilerLibraries.bind(spec, references).merge('publication_queue' => cost) : { 'state' => 'not_requested', 'gaps' => [], 'publication_queue' => cost }]
        end
      end
    end
  end
end
