# frozen_string_literal: true

require_relative 'assessment_compiler_libraries'

module Maintenance
  # Toolchain 0.14.1 reports Guava's module coordinate in the display graph.
  # The Android test resolver supplies a variant file from that module.
  module AssessmentAndroidGuava
    GROUP = 'com.google.guava'
    MODULE = 'guava'
    GRAPH_VERSION = '33.7.2-jre'
    FILE_VERSION = '33.7.2-android'
    COMPONENT = { 'group' => GROUP, 'name' => MODULE, 'version' => FILE_VERSION }.freeze
    CACHE_PREFIX = AssessmentCompilerLibraries::CACHE + 'com/google/guava/guava/'
    JAR_PATH = CACHE_PREFIX + FILE_VERSION + "/guava-#{FILE_VERSION}.jar"
    TEST_TASK = ':android-app:compileAndroidTestDebug'
    RESOLVE_TASK = 'task :android-app:resolveDependenciesAndroidTest'
    TRANSFORM_TASK = 'task :android-app:transformDependenciesAndroidTest'
    MODULE_LIMIT = 16 * 1024
    REGISTRIES = %w[https://repo.maven.apache.org/maven2 https://maven-central.storage-download.googleapis.com/maven2].freeze
    COMPILE_NODES = REGISTRIES.map do |registry|
      "inc: run: {work}/android-app,leaf platforms,true,ResolutionConfigPlain(scope=COMPILE, platforms=[JVM], repositoryUrls=[#{registry}]),false,true,NETWORK"
    end.freeze
    module_function

    def trace_for(calls, spans, index)
      return unless calls.one?

      compiler_id = calls.first.fetch('span_id')
      compiler = unique(spans.select { |span| span['spanId'] == compiler_id })
      compiler_chain = ancestry(compiler, index, ['inc: execute', 'inc: run: ' + TEST_TASK, 'task ' + TEST_TASK, 'Run tasks'])
      return unless compiler_chain

      trace_id = compiler.fetch('traceId')
      trace = spans.select { |span| span['traceId'] == trace_id }
      resolver = unique(trace.select { |span| COMPILE_NODES.include?(span['name']) })
      resolution = ancestry(resolver, index, ['DR.graph:resolveDependencies', 'DR: Resolving dependencies for the list of modules',
        'Compute serializable value', 'inc: execute', 'inc: run: android-app:android:test', 'resolve-dependencies', RESOLVE_TASK, 'Run tasks'])
      transform = unique(trace.select { |span| span['name'] == 'inc: run: :android-app:transformDependenciesAndroidTest' })
      transformation = ancestry(transform, index, [TRANSFORM_TASK, 'Run tasks'])
      return unless resolution && transformation && [resolution.last, transformation.last].all? { |run| run == compiler_chain.last }

      context = resolution.fetch(5)
      return unless %w[amper-module isTest platform].map { |key| attribute(context, key) } == ['android-app', true, 'androidJvm'] &&
        guava_paths(resolver, 'output-files') == [JAR_PATH] && guava_paths(resolution.fetch(4), 'output-files') == [JAR_PATH] &&
        guava_paths(transform, 'inputFiles') == [JAR_PATH]

      resolve_task = resolution.fetch(6)
      transform_task = transformation.first
      compile_task = compiler_chain.fetch(2)
      return unless ordered?(resolve_task, transform_task, compile_task) && healthy?(resolver) && healthy?(compiler)

      { 'authority' => 'toolchain_0.14.1_android_test_leaf_compile_resolution', 'trace_id' => trace_id,
        'resolver_span_id' => resolver.fetch('spanId'), 'resolver_task_span_id' => resolve_task.fetch('spanId'),
        'transform_span_id' => transform.fetch('spanId'), 'compiler_span_id' => compiler_id }
    rescue Failure, KeyError, TypeError, NoMethodError
      nil
    end

    def unique(rows)
      rows.first if rows.one?
    end

    def ancestry(span, index, names)
      return unless span

      names.map do |name|
        span = unique(index.fetch(span.values_at('traceId', 'parentSpanId'), []))
        return unless span && span['name'] == name

        span
      end
    end

    def attribute(span, key)
      item = unique(span.fetch('attributes').select { |attr| attr['key'] == key })
      BuildInputs.attribute(item.fetch('value')) if item
    end

    def guava_paths(span, key)
      paths = attribute(span, key)
      paths.grep(%r{\A#{Regexp.escape(CACHE_PREFIX)}}).uniq if paths.is_a?(Array)
    end

    def healthy?(span)
      ![2, '2', 'STATUS_CODE_ERROR'].include?(span.dig('status', 'code'))
    end

    def ordered?(*spans)
      times = spans.flat_map { |span| span.values_at('startTimeUnixNano', 'endTimeUnixNano') }
      spans.all? { |span| healthy?(span) } && times.all? { |time| time.to_s.match?(/\A[1-9][0-9]{0,20}\z/) } &&
        times.map(&:to_i).each_cons(2).all? { |earlier, later| earlier < later }
    end

    def module_url
      AssessmentCompilerPlugins.artifact_url(COMPONENT.merge('version' => GRAPH_VERSION)).delete_suffix('.jar') + '.module'
    end

    def collect_pair(http, phases, libraries, max_age_seconds:)
      paired = phases.keys.sort == %w[baseline candidate] && phases.all? do |phase, input|
        selections = Array(input.dig('android_app_library_selections', 'android_app_jar_classpath_ownership', 'bindings'))
        references = libraries.fetch(phase).fetch('references', [])
        selections.one? { |row| row['guava_task_resolution'] } &&
          references.one? { |row| row.values_at('state', 'component', 'extension', 'classifier') == ['collected', COMPONENT, 'jar', nil] }
      end
      return unless paired

      url = module_url
      body = http.get(url, json: false, max_bytes: MODULE_LIMIT)
      receipt = http.receipts.find { |row| row['url'] == url && row['request_sha256'] == Maintenance.digest(nil) }
      publisher_reference(body, receipt, now: Time.now.utc, max_age_seconds: max_age_seconds)
    rescue Failure => error
      { 'state' => 'incomplete', 'reason' => error.message }
    end

    def publisher_reference(body, receipt, now:, max_age_seconds:)
      unless body.is_a?(String) && body.bytesize.between?(1, MODULE_LIMIT) && receipt.is_a?(Hash) &&
        receipt.values_at('url', 'request_sha256', 'transport', 'transport_sha256', 'request_accept', 'sha256', 'bytes') ==
          [module_url, Maintenance.digest(nil), 'https', Maintenance.file_sha('/usr/bin/curl'), '*/*', Digest::SHA256.hexdigest(body), body.bytesize] && !receipt['redirect']
        raise Failure, 'guava_module_receipt_unbound'
      end
      stamp = Time.iso8601(receipt.fetch('retrieved_at'))
      unless max_age_seconds.is_a?(Integer) && max_age_seconds.positive? && stamp.between?(now - max_age_seconds, now)
        raise Failure, 'guava_module_receipt_stale'
      end

      metadata = JSON.parse(body)
      variants = metadata.fetch('variants')
      unless metadata['formatVersion'] == '1.1' && metadata.fetch('component').values_at('group', 'module', 'version') == [GROUP, MODULE, GRAPH_VERSION] &&
        variants.is_a?(Array) && variants.size.between?(1, 32)
        raise Failure, 'guava_module_coordinate_unbound'
      end

      results = { 'java-api' => 'androidApiElements', 'java-runtime' => 'androidRuntimeElements' }.map do |usage, expected|
        variant = unique(variants.select do |item|
          item.fetch('attributes').values_at('org.gradle.category', 'org.gradle.jvm.environment', 'org.gradle.usage') == ['library', 'android', usage]
        end)
        file = "guava-#{FILE_VERSION}.jar"
        unless variant && variant['name'] == expected && variant['files'].is_a?(Array) && variant['files'].one? &&
          variant['files'].first.values_at('name', 'url') == [file, "../#{FILE_VERSION}/#{file}"]
          raise Failure, 'guava_android_variant_file_unbound'
        end

        { 'name' => expected, 'usage' => usage, 'file' => variant['files'].first.fetch('url') }
      end
      { 'state' => 'matched', 'module_url' => module_url, 'module_receipt_sha256' => Maintenance.digest(receipt),
        'metadata_identity' => receipt.slice('sha256', 'bytes'), 'variants' => results }
    rescue JSON::ParserError, KeyError, ArgumentError, TypeError, NoMethodError
      raise Failure, 'guava_module_metadata_invalid'
    end
  end
end
