# frozen_string_literal: true

require_relative 'assessment_metro_jvm_observer'

module Maintenance
  class AssessmentMetroNetty < AssessmentMetroJvmObserver
    LIBRARY = 'Netty'
    KEY = 'netty'
    SLUG = KEY
    CONTROL = 'scripts/maintenance/MobiNettyHttpControl.java'
    VERSION_IN_SCOPE = '4.2.9.Final'
    JAR_NAME = /\A(?:instrumented-)?(?:netty-[a-z0-9-]+-[\w.]+|ktor-(?:client-okhttp|server-netty)-jvm-[\w.]+|okhttp(?:-jvm)?-[\w.]+)\.jar\z/
    HTTP_CLIENT = 'io.netty.handler.codec.http.HttpClientCodec$Decoder'
    FINDINGS = {
      'GHSA-3qp7-7mw8-wx86' => %w[io.netty.handler.ipfilter.IpSubnetFilterRuleComparator],
      'GHSA-558v-64gr-wgg4' => %w[io.netty.handler.codec.compression.Bzip2Decoder],
      'GHSA-57rv-r2g8-2cj3' => [HTTP_CLIENT],
      'GHSA-6jqx-86gh-f27w' => %w[io.netty.handler.codec.spdy.SpdyFrameDecoder io.netty.handler.codec.spdy.SpdyFrameCodec],
      'GHSA-93wv-jw9v-4972' => %w[io.netty.handler.codec.http2.DelegatingDecompressorFrameListener],
      'GHSA-c4c3-7fpv-j4q5' => %w[io.netty.handler.ssl.SslClientHelloHandler io.netty.handler.ssl.SniHandler],
      'GHSA-c653-97m9-rcg9' => %w[io.netty.handler.ssl.util.X509TrustManagerWrapper],
      'GHSA-f6hv-jmp6-3vwv' => %w[io.netty.handler.codec.http.HttpContentDecompressor io.netty.handler.codec.http2.DelegatingDecompressorFrameListener],
      'GHSA-jppx-w49h-x2qq' => %w[io.netty.handler.codec.spdy.SpdyHttpDecoder],
      'GHSA-mj4r-2hfc-f8p6' => %w[io.netty.handler.codec.compression.Lz4FrameDecoder],
      'GHSA-mvh2-crg5-v77c' => %w[io.netty.handler.codec.spdy.SpdyHeaderBlockZlibDecoder],
      'GHSA-pwqr-wmgm-9rr8' => %w[io.netty.handler.codec.http.HttpObjectDecoder],
      'GHSA-rwm7-x88c-3g2p' => %w[io.netty.channel.epoll.EpollSocketChannel$EpollSocketChannelUnsafe],
      'GHSA-w9fj-cfpg-grvv' => %w[io.netty.handler.codec.http2.DefaultHttp2FrameReader],
      'GHSA-x4gw-5cx5-pgmh' => %w[io.netty.handler.ssl.SslClientHelloHandler]
    }.freeze
    WATCHES = FINDINGS.values.flatten.to_h { |name| [name, ''] }.merge(
      HTTP_CLIENT => 'decode', 'io.netty.handler.codec.http.HttpObjectDecoder' => 'getChunkSize',
      'io.netty.handler.ssl.SslClientHelloHandler' => 'decode', 'io.netty.handler.ssl.SniHandler' => 'lookup',
      'io.netty.handler.codec.compression.Bzip2Decoder' => 'decode', 'io.netty.handler.codec.compression.Lz4FrameDecoder' => 'decode',
      'io.netty.bootstrap.Bootstrap' => 'connect', 'io.netty.bootstrap.ServerBootstrap' => 'init',
      'io.netty.handler.ssl.SslHandler' => 'handlerAdded', 'io.ktor.server.netty.NettyApplicationEngine' => 'start',
      'io.ktor.client.engine.okhttp.OkHttpEngine' => 'execute', 'okhttp3.OkHttpClient' => 'newCall').freeze
    CONTROL_MODULES = %w[buffer codec-base codec-compression codec-http common handler resolver transport].freeze

    def positive(attempt, files, provider)
      super
      output = File.join(attempt, 'netty-positive')
      Dir.mkdir(output, 0o700)
      library = File.join(@workspace, 'bootstrap', "kotlin-cli-#{VERSION}", 'lib')
      jars = CONTROL_MODULES.map do |name|
        File.join(library, "netty-#{name}-#{VERSION_IN_SCOPE}.jar").tap { |jar| expected_identity('baseline', jar) }
      end
      source = File.join(@source.root, CONTROL)
      AssessmentPacket.reference!(source, @source.files.fetch(CONTROL).fetch('sha256'))
      args = ['/usr/bin/sandbox-exec', '-f', files.fetch('profile'), File.join(@java, 'bin/java'),
        *observer_options(File.basename(attempt), output, files.fetch('tmp')), '-cp', jars.join(File::PATH_SEPARATOR), source]
      status = Maintenance.run(args, cwd: output, env: {}, log: File.join(attempt, 'netty-positive.log'), timeout: deadline(provider, 30))
      raise Failure, 'Netty normal HTTP decoder positive control failed' unless status.success?
    end

    def verified_positive(attempt)
      captures = runtime_capture('baseline', attempt, 'netty-positive')
      log = File.join(attempt, 'netty-positive.log')
      body = AssessmentPublicationQueue.read_range_file(log, 16 * 1024)
      unless captures.one? && body.lines.any? { |line| line.strip == 'mobi-netty-control:HTTP/1.1 200' } &&
             captures.first.fetch('classes').any? { |row| row.values_at('name', 'archive') == [HTTP_CLIENT, "netty-codec-http-#{VERSION_IN_SCOPE}.jar"] } &&
             captures.first.fetch('methods').any? { |row| row.values_at('name', 'method') == [HTTP_CLIENT, 'decode'] }
        raise Failure, 'Netty positive control did not bind ordinary HTTP decoding to the pinned client codec'
      end
      captures.first.merge('log_sha256' => Maintenance.file_sha(log))
    end

    def additional_scope(phase, _captures)
      queries = @row.dig('stages', 'security', 'blocking_findings').to_h do |finding|
        [finding.fetch('id'), finding.fetch('queries').select { |query| query.dig('package', 'name').start_with?('io.netty:') }]
      end.reject { |_, entries| entries.empty? }
      unless queries.keys.sort == FINDINGS.keys.sort && queries.values.flatten.all? { |query| query['version'] == VERSION_IN_SCOPE }
        raise Failure, 'Netty observation profile no longer covers the retained blocking advisory set'
      end
      library = File.join(@workspace, 'bootstrap', "kotlin-cli-#{VERSION}", 'lib')
      archives = queries.values.flatten.map { |query| query.dig('package', 'name').delete_prefix('io.netty:') }.uniq.sort.to_h do |module_name|
        jar = File.join(library, "#{module_name}-#{VERSION_IN_SCOPE}.jar")
        [module_name, { 'jar' => File.basename(jar), 'identity' => expected_identity(phase, jar), 'path' => jar }]
      end
      definitions = FINDINGS.to_h do |id, names|
        carriers = queries.fetch(id).map { |query| archives.fetch(query.dig('package', 'name').delete_prefix('io.netty:')) }
        [id, names.to_h do |name|
          owners = carriers.select { |archive| archive_classes(archive.fetch('path')).include?(name) }
          raise Failure, "Netty advisory class has no unique verified definition: #{name}" unless owners.one?

          [name, owners.first.except('path')]
        end]
      end
      { 'advisory_definitions' => definitions, 'repository_mode' => 'verified_local_maven_files',
        'external_network' => 'blocked_by_local_build_sandbox', 'method_filter' => WATCHES }
    end

    def validate_origin!(name, path)
      raise Failure, "Netty observed class is missing from its defining JAR: #{name}" unless archive_classes(path).include?(name)
    end

    def archive_classes(path)
      @archive_classes ||= {}
      @archive_classes[path] ||= Dir.mktmpdir('mobi-netty-classes-') do |dir|
        log = File.join(dir, 'classes')
        status = Maintenance.run(['/usr/bin/unzip', '-Z1', path], cwd: dir, env: {}, log: log,
          stderr_log: File.join(dir, 'error.log'), timeout: 10)
        raise Failure, 'Netty defining JAR could not be indexed' unless status.success?

        AssessmentPublicationQueue.read_range_file(log, 2 * 1024 * 1024).lines(chomp: true)
          .filter_map { |entry| entry.delete_suffix('.class').tr('/', '.') if entry.end_with?('.class') }.to_set
      end
    end
  end
end
