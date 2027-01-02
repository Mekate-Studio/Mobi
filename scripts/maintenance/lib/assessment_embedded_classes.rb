# frozen_string_literal: true

require_relative 'assessment_compiler_libraries'
require_relative 'assessment_embedded_antlr'
require_relative 'assessment_embedded_packaging'
require_relative 'assessment_retained_provider'
require_relative 'assessment_embedded_publisher'
require_relative 'assessment_swift_provider'

module Maintenance
  module AssessmentEmbeddedClasses
    GAP = 'embedded_claims_need_independent_byte_attribution'
    MAX_ARCHIVES = 24
    MAX_CAPTURE_BYTES = 24 * 1024 * 1024
    MAX_PUBLICATIONS = 64
    MAX_PUBLISHER_INDEX_BYTES = 64 * 1024 * 1024
    MAX_ARCHIVE_BYTES = 256 * 1024 * 1024
    SOURCE = File.expand_path('../assessment_embedded_classes.py', __dir__)
    RELOCATION_SOURCE = File.expand_path('../MobiEmbeddedRelocationProof.java', __dir__)
    DIRECTORY = 'embedded-class-archives'
    MAX_RELOCATIONS = 32
    MAX_ALTERNATIVE_RELOCATIONS = 12
    # Some publishers ship the copy actually used by packagers as a nodeps
    # classifier. Probe it only after the primary publication fails to match.
    MAX_VARIANT_PROBES = 8
    MAX_VARIANT_BYTES = 1024 * 1024
    MAX_WRAPPER_PROBES = 4
    module_function

    def selection(archives, ownership, explicit)
      by_path = ownership.fetch('archives').to_h { |row| [row.values_at('scope', 'path'), row] }
      named = explicit.filter_map { |row| [row['identity'].slice('sha256', 'bytes'), true] if row['identity'] }.to_h
      archives.filter_map do |archive|
        owner = by_path[archive.values_at('scope', 'path')]
        next unless owner && (owner['selection_observed'] || named[archive.fetch('identity')])

        canonical = owner.fetch('components').map { |component| component.slice('group', 'name', 'version') }
        components = archive.fetch('metadata').map { |metadata| metadata.fetch('component') }.uniq
        wrapper_candidates = (canonical + components).uniq.select do |component|
          File.basename(archive.fetch('path')) == "#{component['name']}-#{component['version']}.jar"
        end
        claims = components.reject do |component|
          canonical.include?(component) || File.basename(archive.fetch('path')) == "#{component['name']}-#{component['version']}.jar"
        end
        next if claims.empty? && !archive.fetch('gaps').include?('embedded_metadata_count_limit')

        row = archive.slice('scope', 'path', 'identity').merge('claims' => claims)
        row['publisher_wrapper'] = wrapper_candidates.first if wrapper_candidates.one?
        row
      end.group_by { |row| row.fetch('identity') }.values.map do |rows|
        rows.first.merge('claims' => rows.flat_map { |row| row.fetch('claims') }.uniq)
      end
    end

    def inventory(body: nil, path: nil, identity: nil)
      args = path ? [path, identity.fetch('sha256'), identity.fetch('bytes').to_s] : []
      out, _, status = Open3.capture3({ 'PYTHONDONTWRITEBYTECODE' => '1' }, '/usr/bin/python3', SOURCE, *args,
        stdin_data: body || '', binmode: true)
      raise Failure, 'embedded_class_inventory_unavailable' unless status.success? && out.bytesize <= 16 * 1024 * 1024

      JSON.parse(out)
    end

    def capture(roots, selections, controls: nil, toolchain: nil)
      remaining = MAX_CAPTURE_BYTES
      bytes = 0
      recorded = []
      directory = File.join(controls, DIRECTORY) if controls && selections.any?
      if directory
        Dir.mkdir(directory, 0o700)
        refs = AssessmentEmbeddedAntlr::ASM
        if toolchain.to_s.match?(/\A\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?\z/)
          refs.each do |name, identity|
            source = File.join(roots.fetch('cache'), "bootstrap/kotlin-cli-#{toolchain}/extra/jars", name)
            copy_capture(source, File.join(directory, name), identity)
          rescue Failure, SystemCallError
            # The ordinary exact comparison can still cover unrelocated classes.
          end
        end
      end
      selections.take(MAX_ARCHIVES).each do |row|
        id = row.fetch('identity')
        bytes += id.fetch('bytes')
        break if bytes > MAX_ARCHIVE_BYTES

        root = roots.fetch(row.fetch('scope'))
        path = File.join(root, row.fetch('path'))
        BuildInputs.safe_file!(path, root)
        classes = inventory(path: path, identity: id)
        remaining -= JSON.generate(classes).bytesize
        break if remaining.negative?

        archived = if directory
                     copy_capture(path, File.join(directory, id.fetch('sha256') + '.jar'), id)
                   end
        recorded << row.merge('classes' => classes, 'archive_retained' => archived == true)
      rescue Failure, SystemCallError, JSON::ParserError
        nil
      end
      { 'selection_sha256' => Maintenance.digest(selections), 'selected' => selections.size, 'archives' => recorded }
    end

    def copy_capture(source, target, identity)
      return false unless File.realpath(source) == source && File.size(source) == identity.fetch('bytes')

      sha = Digest::SHA256.new
      File.open(source, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |input|
        stat = input.stat
        raise Failure, 'embedded_relocation_archive_invalid' unless stat.file? && stat.size == identity.fetch('bytes')

        File.open(target, File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) do |output|
          remaining = stat.size
          while remaining.positive?
            chunk = input.read([remaining, 1024 * 1024].min)
            raise Failure, 'embedded_relocation_archive_changed' unless chunk

            output.write(chunk)
            sha.update(chunk)
            remaining -= chunk.bytesize
          end
        end
        raise Failure, 'embedded_relocation_archive_changed' unless input.stat == stat && File.lstat(source) == stat &&
          sha.hexdigest == identity.fetch('sha256')
      end
      true
    rescue Failure, SystemCallError
      false
    end

    def relocation(java_home, folder, archive, url, publisher_receipt, publisher, http, aliases: [], namespace: nil, minimized: nil, literal_roots: [], overlay_scope: nil, donor: nil)
      return unless folder && java_home && File.realpath(folder) == folder
      java = File.join(java_home, 'bin/java')
      return unless File.executable?(java) && http.remaining_seconds > 2

      jars = AssessmentEmbeddedAntlr::ASM.map do |name, identity|
        path = File.join(folder, name)
        return unless safe_blob?(path, identity)

        path
      end
      container = File.join(folder, archive.fetch('sha256') + '.jar')
      return unless safe_blob?(container, archive) && safe_blob?(publisher, publisher_receipt)

      Dir.mktmpdir('mobi-embedded-relocation-') do |raw|
        dir = File.realpath(raw)
        output = File.join(dir, 'comparison.tsv')
        flags = if overlay_scope then ['--overlay', overlay_scope.join('='), donor]
                elsif literal_roots.any? then ["--literals=#{literal_roots.join(',')}"]
                elsif minimized then ["--minimized=#{minimized.join('=')}"]
                elsif namespace then ["--namespace=#{namespace}"]
                else aliases.map { |source, target| "#{source}=#{target}" }
                end
        status = Maintenance.run([java, '-Xmx192m', '--class-path', jars.join(File::PATH_SEPARATOR), RELOCATION_SOURCE, publisher, container, *flags],
          cwd: dir, env: {}, log: output, timeout: [http.remaining_seconds, 15].min, stderr_log: File.join(dir, 'java.log'))
        return unless status.success? && File.size(output).between?(1, 256)

        row = %r{\A((?:[A-Za-z0-9_$-]+/)*)\t([1-9]\d{0,3})\t([a-f0-9]{64})\t(debug_tables_changed|debug_tables_equal|debug_tables_normalized)(?:\t([1-9]\d{0,3}))?\n\z}.match(File.binread(output, 257))
        return unless row

        mechanism = if overlay_scope then 'independent_publisher_overlay'
                    elsif literal_roots.any? then 'publisher_declared_package_relocation'
                    elsif minimized then 'publisher_minimized_namespace_subset'
                    elsif namespace then 'exact_selected_namespace_subset'
                    elsif row[1].empty? then 'canonical_constant_pool'
                    else 'package_prefix_relocation'
                    end
        { 'publisher_url' => url, 'mechanism' => mechanism, 'prefix' => row[1], 'verified_classes' => row[2].to_i,
          'comparison_sha256' => row[3], 'debug_tables' => row[4], 'alternate_classes' => row[5]&.to_i }.compact
      end
    rescue Failure, KeyError, SystemCallError
      nil
    end

    def safe_blob?(path, identity)
      File.realpath(path) == path && File.file?(path) && File.size(path) == identity.fetch('bytes') &&
        Maintenance.file_sha(path) == identity.fetch('sha256')
    rescue KeyError, SystemCallError
      false
    end

    def publisher_body(http, url, retained_sources, max_age, max_bytes: AssessmentCompilerLibraries::MAX_BODY, redirect: nil,
                       revalidations: nil, publisher_context: {}, packaging: false)
      stale = nil
      if max_age.is_a?(Integer) && max_age.positive?
        now = publisher_evidence_time(http)
        retained_sources.each do |source|
          receipt = source.fetch('receipts')[url]
          next unless receipt && receipt['redirect'] == redirect && receipt.fetch('bytes').between?(1, max_bytes)

          stamp = Time.iso8601(receipt.fetch('retrieved_at'))
          next if stamp > now

          fresh = stamp >= now - max_age
          packet = source.dig('reference', 'packet_sha256')
          unless fresh || (revalidations && !stale && !redirect && url.end_with?('.jar') &&
                           AssessmentRetainedProvider::MAVEN.match?(url) && AssessmentPacket::SHA.match?(packet.to_s) &&
                           direct_publisher_response?(receipt, url))
            next
          end

          path = File.join(source.fetch('directory'), receipt.fetch('sha256') + '.body')
          next unless safe_blob?(path, receipt)

          body = File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
            next unless file.stat.file? && file.stat.size == receipt.fetch('bytes')

            file.read(receipt.fetch('bytes') + 1)
          end
          next unless body&.bytesize == receipt['bytes'] && Digest::SHA256.hexdigest(body) == receipt['sha256']

          retained = [body, receipt, path, packet]
          return retained if fresh

          stale = retained
        rescue Failure, ArgumentError, KeyError, SystemCallError
          next
        end
      end

      if stale && http.receipts.none? { |receipt| direct_publisher_response?(receipt, url) && fresh_publisher_response?(receipt, max_age, now) }
        original = stale.fetch(1)
        authority = revalidate_publisher(http, url, original, stale, max_age, publisher_context, packaging)
        if authority
          AssessmentEmbeddedPublisher.retain_body(http.output, stale.fetch(0), original) if http.is_a?(AssessmentHTTP)
          revalidations[url] = { 'url' => url, 'identity' => original.slice('sha256', 'bytes'),
            'retained_from_packet_sha256' => stale.fetch(3), 'publisher_receipt_sha256' => Maintenance.digest(original),
            'publisher_receipt' => original }.merge(authority)
          return stale
        end
        # The exact prior byte length bounds the whole-artifact fallback.
        max_bytes = original.fetch('bytes')
      else
        stale = nil
      end

      body = http.get(url, json: false, max_bytes: max_bytes)
      sha = Digest::SHA256.hexdigest(body)
      if stale && [sha, body.bytesize] != stale.fetch(1).values_at('sha256', 'bytes')
        raise Failure, 'embedded_publisher_bytes_changed'
      end
      receipt = http.receipts.reverse.find do |entry|
        entry.values_at('url', 'sha256', 'bytes', 'transport', 'request_sha256') ==
          [url, sha, body.bytesize, 'https', Maintenance.digest(nil)] && entry['redirect'] == redirect
      end
      raise Failure, 'embedded_publisher_receipt_missing' unless receipt

      [body, receipt, File.join(http.output, sha + '.body'), nil]
    end

    def direct_publisher_response?(receipt, url)
      receipt.values_at('url', 'transport', 'request_sha256', 'request_accept', 'redirect') ==
        [url, 'https', Maintenance.digest(nil), '*/*', nil] &&
        receipt['transport_sha256'] == Maintenance.file_sha('/usr/bin/curl')
    end

    def publisher_evidence_time(http)
      http.respond_to?(:evidence_time) ? http.evidence_time : Time.now.utc
    end

    def fresh_publisher_response?(receipt, max_age, now)
      (now - Time.iso8601(receipt.fetch('retrieved_at'))).between?(0, max_age)
    rescue ArgumentError, KeyError, TypeError
      false
    end

    def revalidate_publisher(http, url, original, retained, max_age, context, packaging)
      checksum_failure = nil
      begin
        checksum = revalidate_publisher_checksum(http, url, original, max_age)
      rescue Failure => error
        raise unless error.message.match?(AssessmentSwiftProvider::RETRYABLE)

        checksum_failure = error
      end
      if checksum
        return { 'checksum_url' => checksum.fetch('url'), 'checksum_receipt_sha256' => Maintenance.digest(checksum) }
      end

      proof = if packaging && AssessmentEmbeddedPublisher::NETTY.match?(url)
                AssessmentEmbeddedPublisher.netty_packaging(http, url, retained.fetch(2), original.slice('sha256', 'bytes'))
              else
                AssessmentEmbeddedPublisher.signed_body(http, url, retained.fetch(0), context, max_age)
              end
      raise checksum_failure if checksum_failure && !proof

      proof
    rescue Failure => error
      reason = error.message.sub(/\Acompiler_jar_range_http_/, 'provider_http_')
      if http.is_a?(AssessmentHTTP) && reason.match?(AssessmentSwiftProvider::RETRYABLE)
        AssessmentSwiftProvider.pause_if_retryable!(http, { 'embedded_publishers' => reason })
      end
      raise
    end

    def revalidate_publisher_checksum(http, url, original, max_age)
      checksum_url = url + '.sha256'
      body = AssessmentEmbeddedPublisher.response(http, checksum_url, AssessmentCompilerLibraries::MAX_CHECKSUM, max_age)
      digest = AssessmentCompilerLibraries.checksum(body, url)
      body_identity = [Digest::SHA256.hexdigest(body), body.bytesize]
      now = publisher_evidence_time(http)
      receipt = http.receipts.reverse.find do |row|
        row.values_at('sha256', 'bytes') == body_identity && direct_publisher_response?(row, checksum_url) &&
          fresh_publisher_response?(row, max_age, now)
      end
      raise Failure, 'embedded_publisher_checksum_receipt_missing' unless receipt
      raise Failure, 'embedded_publisher_bytes_changed' unless digest == original.fetch('sha256')

      receipt
    rescue Failure => error
      raise unless %w[provider_http_404 provider_http_410].include?(error.message)
    end

    def publisher_shade(path, receipt, component, classifier)
      args = ['--shade', path, *receipt.values_at('sha256', 'bytes').map(&:to_s), *component.values_at('group', 'name', 'version'), classifier]
      out, _, status = Open3.capture3({ 'PYTHONDONTWRITEBYTECODE' => '1' }, '/usr/bin/python3', SOURCE, *args, binmode: true)
      JSON.parse(out) if status.success? && out.bytesize <= 8192
    rescue JSON::ParserError, SystemCallError
      nil
    end

    def classified_dependencies(variant, classes, recipe, relocation)
      return [] unless recipe

      recipe.fetch('components').filter_map do |component|
        namespace = component.fetch('group').tr('.', '/') + '/'
        mappings = recipe.fetch('mappings').select { |source, _target| source == namespace }
        next unless mappings.one?

        package = mappings.first.last
        entries = classes.select { |name, _| name.start_with?(package) }
        next if entries.empty?

        { 'component' => component, 'state' => 'matched', 'verified_classes' => entries.size,
          'mechanism' => 'publisher_shaded_dependency', 'publisher_url' => variant,
          'publisher_packaging_sha256' => recipe.fetch('pom_sha256'), 'published_namespace_sha256' => Maintenance.digest(entries),
          'publication_comparison_sha256' => relocation.fetch('comparison_sha256') }
      end
    end

    def publisher_packaging_match(http, row, context, component, publisher, publisher_receipt, publisher_path,
      retained_sources, max_age, policies)
      return if context.empty?

      if (alternate = AssessmentEmbeddedPackaging.overlaid_dependency(row['publisher_wrapper'], component))
        scope = if alternate == AssessmentEmbeddedPackaging::KOTLIN_FORK
                  %w[com/google/protobuf/ org/jetbrains/kotlin/protobuf/]
                else
                  %w[org/apache/log4j/ org/apache/log4j/]
                end
        compare = lambda do |path, evidence|
          proof = relocation(context.fetch('java_home'), context.fetch('directory'), row.fetch('identity'),
            publisher, publisher_receipt, publisher_path, http, overlay_scope: scope, donor: path)
          proof&.merge('alternate_component' => alternate, 'alternate_publisher' => evidence)
        end
        if alternate == AssessmentEmbeddedPackaging::KOTLIN_FORK
          return compare.call(*AssessmentEmbeddedPackaging.protobuf(http, retained_sources, max_age))
        end

        return AssessmentEmbeddedPackaging.log4j(http, context, retained_sources, max_age, &compare)
      end

      wrapper = AssessmentEmbeddedPackaging.kotlin_plugin(row)
      return unless wrapper && component.fetch('group').start_with?('com.google.', 'org.apache.')

      key = [wrapper, row.fetch('identity')]
      policies[key] = AssessmentEmbeddedPackaging.kotlin_literals(http, row, retained_sources, max_age) unless policies.key?(key)
      policy = policies[key]
      return unless policy

      proof = relocation(context.fetch('java_home'), context.fetch('directory'), row.fetch('identity'),
        publisher, publisher_receipt, publisher_path, http, literal_roots: policy.fetch('roots'))
      proof&.merge('publisher_packaging' => policy)
    rescue Failure, KeyError, TypeError, SystemCallError
      nil
    end

    def compare(http, captures, selections, antlr, relocation_context: {}, retained_sources: [], max_age: nil)
      publications = {}
      failures = {}
      relocations = {}
      alternate_relocations = {}
      variants = {}
      wrappers = {}
      packaging_policies = {}
      packaging_proofs = {}
      publisher_index_bytes = 0
      revalidations = {}
      results_by_phase = selections.to_h do |phase, required|
        publisher_context = relocation_context.fetch(phase, {})
        captured = captures[phase]
        bound = captured && captured['selection_sha256'] == Maintenance.digest(required) && captured['selected'] == required.size
        archives = if bound
                     captured.fetch('archives').to_h { |row| [row.reject { |key, _| %w[classes archive_retained].include?(key) }, row] }
                   else
                     {}
                   end
        results = required.map do |row|
          nested_proofs = []
          proof = antlr[phase]
          claims = row.fetch('claims').map do |component|
            if proof && proof['state'] == AssessmentEmbeddedAntlr::MATCH && row['identity'] == proof['container_identity'] && component == proof['component']
              next { 'component' => component, 'state' => 'matched', 'verified_classes' => proof.fetch('verified_classes') }
            end
            snapshot = archives[row]
            data = snapshot&.fetch('classes')
            unless data && !data.empty?
              next { 'component' => component, 'state' => 'incomplete', 'reason' => 'embedded_selected_classes_unavailable' }
            end
            url = AssessmentCompilerPlugins.artifact_url(component)
            unless publications.key?(url) || failures.key?(url)
              if publications.size + failures.size >= MAX_PUBLICATIONS
                next { 'component' => component, 'state' => 'incomplete', 'reason' => 'embedded_publisher_reference_limit' }
              end

              begin
                body, receipt, path, packet = publisher_body(http, url, retained_sources, max_age,
                  revalidations: revalidations, publisher_context: publisher_context)
                classes = inventory(body: body)
                size = JSON.generate(classes).bytesize
                raise Failure, 'embedded_publisher_class_index_limit' if publisher_index_bytes + size > MAX_PUBLISHER_INDEX_BYTES

                publisher_index_bytes += size
                publications[url] = [classes, receipt, path, packet] unless classes.empty?
                failures[url] = 'embedded_publisher_has_no_classes' if classes.empty?
              rescue Failure, JSON::ParserError, SystemCallError => error
                failures[url] = error.is_a?(Failure) ? error.message : 'embedded_publisher_inventory_unavailable'
              end
            end
            expected, publisher_receipt, publisher_path, publisher_packet = publications[url]
            matches = expected&.count { |path, identity| data[path] == identity }.to_i
            complete = expected && matches == expected.size
            if !complete && expected && snapshot['archive_retained']
              key = [url, row.fetch('identity')]
              context = relocation_context.fetch(phase, {})
              if !relocations.key?(key) && !context.empty? && relocations.size < MAX_RELOCATIONS
                relocations[key] = relocation(context.fetch('java_home'), context.fetch('directory'), row.fetch('identity'),
                  url, publisher_receipt, publisher_path, http)
              end
              moved = relocations[key]
              return_count = moved&.fetch('verified_classes')
              if return_count == expected.size
                next { 'component' => component, 'state' => 'matched', 'verified_classes' => return_count,
                  'publisher_receipt_sha256' => Maintenance.digest(publisher_receipt), 'retained_from_packet_sha256' => publisher_packet,
                  'relocation' => moved }
              end
            end
            if !complete && expected && snapshot['archive_retained']
              key = [url, row.fetch('identity')]
              context = relocation_context.fetch(phase, {})
              if !packaging_proofs.key?(key) && packaging_proofs.size < MAX_RELOCATIONS
                packaging_proofs[key] = publisher_packaging_match(http, row, context, component, url, publisher_receipt,
                  publisher_path, retained_sources, max_age, packaging_policies)
              end
              moved = packaging_proofs[key]
              if moved && moved['verified_classes'] == expected.size
                next { 'component' => component, 'state' => 'matched', 'verified_classes' => expected.size,
                  'publisher_receipt_sha256' => Maintenance.digest(publisher_receipt), 'retained_from_packet_sha256' => publisher_packet,
                  'relocation' => moved }
              end
            end
            if !complete && expected && snapshot['archive_retained'] && (wrapper = row['publisher_wrapper']) &&
                !relocation_context.fetch(phase, {}).empty? && row.dig('identity', 'bytes') <= AssessmentCompilerLibraries::MAX_BODY
              wrapper_url = AssessmentCompilerPlugins.artifact_url(wrapper)
              if !wrappers.key?(wrapper_url) && wrappers.size < MAX_WRAPPER_PROBES
                wrappers[wrapper_url] = begin
                  _, receipt, path, _packet = publisher_body(http, wrapper_url, retained_sources, max_age,
                    max_bytes: row.dig('identity', 'bytes'), revalidations: revalidations, publisher_context: publisher_context, packaging: true)
                  if receipt.slice('sha256', 'bytes') == row.fetch('identity')
                    publisher_shade(path, receipt, wrapper, '')
                  end
                rescue Failure, JSON::ParserError, SystemCallError
                  nil
                end
              end
              recipe = wrappers[wrapper_url]
              if recipe && (recipe.fetch('components') + recipe.fetch('minimized_components')).include?(component)
                namespace = component.fetch('group').tr('.', '/') + '/'
                reduced = recipe.fetch('mappings').select { |source, _target| source == namespace }
                minimized = reduced.first if reduced.one? && recipe.fetch('minimized_components').include?(component)
                key = [url, wrapper_url, row.fetch('identity')]
                context = relocation_context.fetch(phase)
                if !alternate_relocations.key?(key) && alternate_relocations.size < MAX_ALTERNATIVE_RELOCATIONS
                  alternate_relocations[key] = relocation(context.fetch('java_home'), context.fetch('directory'), row.fetch('identity'),
                    url, publisher_receipt, publisher_path, http, aliases: recipe.fetch('mappings'), minimized: minimized)
                end
                moved = alternate_relocations[key]
                if moved && (minimized || moved['verified_classes'] == expected.size)
                  next { 'component' => component, 'state' => 'matched', 'verified_classes' => moved.fetch('verified_classes'), 'relocation' => moved,
                    'publisher_receipt_sha256' => Maintenance.digest(publisher_receipt), 'retained_from_packet_sha256' => publisher_packet,
                    'publisher_wrapper_url' => wrapper_url, 'publisher_packaging_sha256' => recipe.fetch('pom_sha256') }
                end
              end
            end
            if !complete && expected && snapshot['archive_retained'] && !relocation_context.fetch(phase, {}).empty?
              variant = url.delete_suffix('.jar') + '-nodeps.jar'
              if !variants.key?(variant) && variants.size < MAX_VARIANT_PROBES
                variants[variant] = begin
                  body, receipt, path, packet = publisher_body(http, variant, retained_sources, max_age,
                    max_bytes: MAX_VARIANT_BYTES, revalidations: revalidations, publisher_context: publisher_context)
                  index = inventory(body: body)
                  size = JSON.generate(index).bytesize
                  raise Failure, 'embedded_publisher_class_index_limit' if publisher_index_bytes + size > MAX_PUBLISHER_INDEX_BYTES

                  publisher_index_bytes += size
                  [index, receipt, path, packet, publisher_shade(path, receipt, component, 'nodeps')]
                rescue Failure, JSON::ParserError, SystemCallError
                  nil
                end
              end
              if (alternative = variants[variant])
                classes, receipt, path, packet, recipe = alternative
                key = [variant, row.fetch('identity')]
                context = relocation_context.fetch(phase)
                if !alternate_relocations.key?(key) && alternate_relocations.size < MAX_ALTERNATIVE_RELOCATIONS
                  alternate_relocations[key] = relocation(context.fetch('java_home'), context.fetch('directory'), row.fetch('identity'),
                    variant, receipt, path, http)
                end
                moved = alternate_relocations[key]
                if classes.any? && moved && moved['verified_classes'] == classes.size
                  nested_proofs.concat(classified_dependencies(variant, classes, recipe, moved))
                  # The publisher recipe can attribute a nested dependency
                  # only after the complete classified copy matches.
                  next { 'component' => component, 'state' => 'matched', 'verified_classes' => classes.size,
                    'publisher_receipt_sha256' => Maintenance.digest(receipt), 'retained_from_packet_sha256' => packet,
                    'publisher_classifier' => 'nodeps', 'relocation' => moved }
                end
              end
            end
            if !complete && expected && snapshot['archive_retained'] && !relocation_context.fetch(phase, {}).empty?
              namespace = component.fetch('group').tr('.', '/') + '/'
              key = [url, namespace, row.fetch('identity')]
              context = relocation_context.fetch(phase)
              if !alternate_relocations.key?(key) && alternate_relocations.size < MAX_ALTERNATIVE_RELOCATIONS
                alternate_relocations[key] = relocation(context.fetch('java_home'), context.fetch('directory'), row.fetch('identity'),
                  url, publisher_receipt, publisher_path, http, namespace: namespace)
              end
              if (moved = alternate_relocations[key])
                next { 'component' => component, 'state' => 'matched', 'verified_classes' => moved.fetch('verified_classes'),
                  'expected_classes' => expected.size, 'publisher_receipt_sha256' => Maintenance.digest(publisher_receipt),
                  'retained_from_packet_sha256' => publisher_packet, 'relocation' => moved }
              end
            end
            { 'component' => component, 'state' => complete ? 'matched' : 'incomplete', 'verified_classes' => matches,
              'expected_classes' => expected&.size, 'publisher_receipt_sha256' => publisher_receipt && Maintenance.digest(publisher_receipt),
              'retained_from_packet_sha256' => publisher_packet, 'reason' => failures[url] || (complete ? nil : 'embedded_selected_classes_differ') }
          end
          claims = claims.map do |claim|
            eligible = nested_proofs.select { |proof| proof['component'] == claim['component'] }.uniq
            claim['state'] == 'incomplete' && eligible.one? ? eligible.first : claim
          end
          row.merge('claims' => claims, 'matched' => claims.any? && claims.all? { |claim| claim['state'] == 'matched' })
        end
        remaining = results.reject { |row| row['matched'] }
        complete = bound && remaining.empty?
        [phase, { 'state' => complete ? 'complete' : 'incomplete', 'selected' => required.size,
          'verified' => results.size - remaining.size, 'archives' => results, 'gaps' => complete ? [] : [GAP] }]
      end
      return results_by_phase if revalidations.empty?

      results_by_phase.transform_values { |result| result.merge('publisher_revalidations' => revalidations.values) }
    end
  end
end
