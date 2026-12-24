# frozen_string_literal: true

require_relative 'core'
require_relative 'assessment_ownership'
require_relative 'assessment_compiler_plugins'

module Maintenance
  module AssessmentEmbeddedAntlr
    COMPONENT = { 'group' => 'org.antlr', 'name' => 'antlr4-runtime', 'version' => '4.5.3' }.freeze
    CONTAINER = 'databinding-compiler-common-9.3.1.jar'
    CONTAINER_PATH = "bootstrap/kotlin-cli-0.14.1/extra/jars/#{CONTAINER}".freeze
    METADATA = 'META-INF/maven/org.antlr/antlr4-runtime/pom.properties'
    PUBLISHER_PATH = 'org/antlr/antlr4-runtime/4.5.3/antlr4-runtime-4.5.3.jar'
    PUBLISHER_IDENTITY = { 'sha256' => '93bca08ec995caeaaf60bdf80035a0be8507fcdabd3c2618fd8c5aab4444a752', 'bytes' => 302_248 }.freeze
    ASM = {
      'asm-9.9.jar' => { 'sha256' => '03d99a74ad1ee5c71334ef67437f4ef4fe3488caa7c96d8645abc73c8e2017d4', 'bytes' => 126_122 }.freeze,
      'asm-commons-9.9.jar' => { 'sha256' => 'db2f6f26150bbe7c126606b4a1151836bcc22a1e05a423b3585698bece995ff8', 'bytes' => 74_348 }.freeze
    }.freeze
    MATCH = 'published_embedded_antlr_classes_match'
    GAP = 'selected_embedded_antlr_classes_unverified'
    CLASS_COUNT = 198
    module_function

    def selection(provenance, ownership)
      return unless provenance.dig('owner_inputs', 'toolchain_version') == '0.14.1'

      archives = provenance.fetch('archives', []).select { |row| row.values_at('scope', 'path') == ['cache', CONTAINER_PATH] }
      return unless archives.one?

      archive = archives.first
      return unless archive.fetch('gaps').empty? &&
        archive.fetch('metadata').map { |claim| claim.values_at('member', 'component') } == [[METADATA, COMPONENT]]

      bindings = ownership.fetch('archives').select do |row|
        row.values_at('scope', 'path', 'identity', 'state') ==
          ['cache', CONTAINER_PATH, archive.fetch('identity'), 'selected_maven_owner_unassigned']
      end
      return unless bindings.one?

      scopes = ownership.fetch('scopes')
      scope_ids = bindings.first.fetch('selected_references').filter_map do |reference|
        scope_id = reference.fetch('scope_id')
        next unless reference['name'] == CONTAINER && reference.dig('component', 'kind') == 'opaque' &&
          scopes.fetch(scope_id, {}).values_at('project', 'owner', 'configuration') == [':', 'settings', 'classpath']

        scope_id
      end
      return if scope_ids.empty?

      { 'component' => COMPONENT, 'container_path' => CONTAINER_PATH, 'container_identity' => archive.fetch('identity'),
        'settings_scope_ids' => scope_ids.uniq.sort }
    end

    CAPTURE_DIRECTORY = 'embedded-antlr'

    def capture(cache, control, downloaded, selected)
      return unless selected

      cache = File.realpath(cache)
      control = File.realpath(control)
      directory = File.join(control, CAPTURE_DIRECTORY)
      identities = ASM.merge(CONTAINER => selected.fetch('container_identity'))
      classes = identities.to_h do |name, identity|
        relative = File.join(File.dirname(CONTAINER_PATH), name)
        source = File.join(cache, relative)
        raise Failure, 'embedded_antlr_capture_path_unbound' unless File.realpath(source) == source &&
          downloaded.dig('cache', relative)&.slice('sha256', 'bytes') == identity

        [name, captured_bytes(source, identity)]
      end
      Dir.mkdir(directory, 0o700)
      classes.each do |name, bytes|
        File.open(File.join(directory, name), File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) { |file| file.write(bytes) }
      end
      { 'state' => 'collected', 'files' => identities }
    rescue Failure, KeyError, TypeError, SystemCallError => error
      { 'state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'embedded_antlr_capture_unavailable' }
    end

    def collected?(captures)
      captures.keys.sort == %w[baseline candidate] && captures.values.all? { |capture| capture.dig('manifest', 'state') == 'collected' }
    end

    def acquire(http, captures, selections, java_home:, max_age_seconds:, now: nil)
      return {} if selections.values.compact.empty?

      identity = selections.dig('baseline', 'container_identity')
      raise Failure, 'embedded_antlr_paired_selection_unavailable' unless paired_selection?(selections, identity) && collected?(captures)

      expected = ASM.merge(CONTAINER => identity)
      # Validate both phase captures before the only publisher request. A
      # failed or changed local sample cannot spend the provider budget.
      sources = captures.transform_values do |capture|
        directory = capture.fetch('directory')
        raise Failure, 'embedded_antlr_capture_binding_mismatch' unless File.realpath(directory) == directory &&
          capture.dig('manifest', 'files') == expected

        expected.to_h { |name, id| [name, captured_bytes(File.join(directory, name), id)] }
      end
      raise Failure, 'embedded_antlr_paired_capture_changed' unless sources.values.uniq.one?
      raise Failure, 'embedded_antlr_java_unavailable' unless java_home && File.executable?(File.join(java_home, 'bin/java'))

      url = AssessmentCompilerPlugins.artifact_url(COMPONENT)
      body = http.get(url, json: false, max_bytes: PUBLISHER_IDENTITY.fetch('bytes'))
      raise Failure, 'embedded_antlr_publisher_bytes_differ' unless byte_identity(body) == PUBLISHER_IDENTITY

      receipt = http.receipts.reverse.find { |row| row['url'] == url && row.slice('sha256', 'bytes') == PUBLISHER_IDENTITY }
      validate_receipt!(receipt, max_age_seconds, now || Time.now.utc)
      proof = Dir.mktmpdir('mobi-embedded-antlr-captured-') do |staging|
        sources.fetch('baseline').each { |name, bytes| File.binwrite(File.join(staging, name), bytes) }
        File.binwrite(File.join(staging, 'antlr4-runtime-4.5.3.jar'), body)
        { 'state' => MATCH, 'source' => 'paired_build_captures_and_published_jar', 'publisher_receipt' => receipt,
          'publisher_receipt_sha256' => Maintenance.digest(receipt), 'comparison_sha256' => compare_classes(staging, java_home),
          'verified_classes' => CLASS_COUNT }
      end
      selections.transform_values { |selected| selected.merge(proof) }
    rescue Failure, KeyError, TypeError, ArgumentError, SystemCallError => error
      selections.transform_values do |selected|
        (selected || {}).merge('state' => 'incomplete', 'reason' => error.is_a?(Failure) ? error.message : 'embedded_antlr_capture_unavailable')
      end
    end

    def captured_bytes(path, identity)
      bytes = read_file(path, 1024 * 1024, exact: identity.fetch('bytes'))
      raise Failure, 'embedded_antlr_artifact_bytes_differ' unless byte_identity(bytes) == identity

      bytes
    end

    def byte_identity(bytes)
      { 'sha256' => Digest::SHA256.hexdigest(bytes), 'bytes' => bytes.bytesize }
    end

    def paired_selection?(selections, identity)
      selections.keys.sort == %w[baseline candidate] && identity && selections.values.all? do |selected|
        selected && selected.values_at('component', 'container_path', 'container_identity') == [COMPONENT, CONTAINER_PATH, identity]
      end
    end

    def replay(directory, selections, java_home:, max_age_seconds:, now: Time.now.utc)
      return {} if selections.values.compact.empty?

      identity = selections.dig('baseline', 'container_identity')
      # The comparator runs once only when both current captures selected the
      # same outer bytes. Each phase still reports its own settings scope IDs.
      proof = if paired_selection?(selections, identity)
                compare(directory, identity, java_home, max_age_seconds, now)
              else
                { 'state' => 'incomplete', 'reason' => 'embedded_antlr_paired_selection_unavailable' }
              end
      selections.to_h do |phase, selected|
        [phase, (selected || {}).merge(proof)]
      end
    end

    def compare(directory, identity, java_home, max_age_seconds, now)
      path = File.realpath(directory)
      raise Failure, 'embedded_antlr_bundle_path_mismatch' unless path == directory

      receipt = JSON.parse(read_file(File.join(path, 'publisher-receipt.json'), 4 * 1024))
      validate_receipt!(receipt, max_age_seconds, now)
      AssessmentOwnership.identity!(identity)
      raise Failure, 'embedded_antlr_java_unavailable' unless java_home && File.executable?(File.join(java_home, 'bin/java'))

      Dir.mktmpdir('mobi-embedded-antlr-') do |staging|
        files = ASM.merge('antlr4-runtime-4.5.3.jar' => PUBLISHER_IDENTITY, CONTAINER => identity)
        files.each do |name, expected|
          bytes = read_file(File.join(path, name), 1024 * 1024, exact: expected.fetch('bytes'))
          raise Failure, 'embedded_antlr_artifact_bytes_differ' unless Digest::SHA256.hexdigest(bytes) == expected.fetch('sha256')

          File.binwrite(File.join(staging, name), bytes)
        end
        comparison = compare_classes(staging, java_home)
        { 'state' => MATCH, 'source' => 'retained_publisher_jar', 'publisher_receipt' => receipt,
          'publisher_receipt_sha256' => Maintenance.digest(receipt), 'comparison_sha256' => comparison, 'verified_classes' => CLASS_COUNT }
      end
    rescue Errno::ENOENT
      { 'state' => 'incomplete', 'reason' => 'embedded_antlr_bundle_unavailable' }
    rescue Failure => error
      { 'state' => 'incomplete', 'reason' => error.message }
    rescue JSON::ParserError, ArgumentError, KeyError, TypeError, SystemCallError
      { 'state' => 'incomplete', 'reason' => 'embedded_antlr_bundle_invalid' }
    end

    def validate_receipt!(receipt, max_age_seconds, now)
      urls = %w[repo.maven.apache.org maven-central.storage-download.googleapis.com].map { |host| "https://#{host}/maven2/#{PUBLISHER_PATH}" }
      unless receipt.is_a?(Hash) && urls.include?(receipt['url']) && receipt.slice('sha256', 'bytes') == PUBLISHER_IDENTITY &&
        receipt.values_at('request_sha256', 'transport', 'transport_sha256', 'request_accept') ==
          [Maintenance.digest(nil), 'https', Maintenance.file_sha('/usr/bin/curl'), '*/*'] && !receipt['redirect'] && !receipt['deriver_sha256']
        raise Failure, 'embedded_antlr_publisher_receipt_invalid'
      end

      stamp = Time.iso8601(receipt.fetch('retrieved_at'))
      unless max_age_seconds.is_a?(Integer) && max_age_seconds.positive? && stamp.between?(now - max_age_seconds, now)
        raise Failure, 'embedded_antlr_publisher_receipt_stale'
      end
    end

    def read_file(path, limit, exact: nil)
      File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |stream|
        stat = stream.stat
        unless stat.file? && stat.size.between?(1, limit) && (!exact || stat.size == exact)
          raise Failure, 'embedded_antlr_artifact_size_invalid'
        end

        bytes = stream.read(stat.size + 1)
        raise Failure, 'embedded_antlr_artifact_size_invalid' unless bytes && bytes.bytesize == stat.size

        bytes
      end
    end

    def compare_classes(staging, java_home)
      source = File.expand_path('../MobiAntlrRelocationProof.java', __dir__)
      output = File.join(staging, 'comparison.tsv')
      status = Maintenance.run([File.join(java_home, 'bin/java'), '-Xmx128m', '--class-path', ASM.keys.join(File::PATH_SEPARATOR),
        source, 'antlr4-runtime-4.5.3.jar', CONTAINER], cwd: staging, env: {}, log: output, timeout: 15,
        stderr_log: File.join(staging, 'java.log'))
      raise Failure, 'embedded_antlr_comparator_failed' unless status.success?

      bytes = read_file(output, 128 * 1024)
      classes = bytes.lines.map do |line|
        name, result, raw_publisher, raw_container, relocated_publisher, canonical_container, extra = line.chomp.split("\t", -1)
        next unless name.match?(%r{\A[\w/$]+\.class\z}) && result == 'relocation_match' && !extra &&
          [raw_publisher, raw_container, relocated_publisher, canonical_container].all? { |sha| sha.to_s.match?(/\A[0-9a-f]{64}\z/) } &&
          relocated_publisher == canonical_container

        name
      end
      raise Failure, 'embedded_antlr_class_bytes_differ' unless classes.size == CLASS_COUNT && classes.none?(&:nil?) && classes.uniq.size == CLASS_COUNT

      Digest::SHA256.hexdigest(bytes)
    end
  end
end
