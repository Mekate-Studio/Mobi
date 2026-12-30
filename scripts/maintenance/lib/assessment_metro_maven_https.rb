# frozen_string_literal: true

require_relative 'assessment_metro_jvm_observer'
require 'ipaddr'
require 'socket'

module Maintenance
  # A single already-qualified artifact, resolved by the retained Toolchain Maven downloader.
  class AssessmentMetroMavenHttps < AssessmentMetroJvmObserver
    LIBRARY = 'Maven HTTPS'
    SLUG = 'maven-https'
    TRANSPORT = 'toolchain_maven_https'
    HELPER = 'scripts/maintenance/MobiMavenHttpsReplay.java'
    COORDINATE = 'org/jspecify/jspecify/1.0.0/jspecify-1.0.0.jar'
    URL = "https://maven-central.storage-download.googleapis.com/maven2/#{COORDINATE}"
    SIZE = 3819
    HOST = URI(URL).host.freeze
    PREFIX = "bootstrap/kotlin-cli-#{VERSION}/lib/".freeze
    PROVIDER = 'org.jetbrains.amper.dependency.resolution.HttpClientProvider'
    DOWNLOADER = 'org.jetbrains.amper.dependency.resolution.DependencyFileImpl'
    CLIENT = 'jdk.internal.net.http.HttpClientImpl'
    TRUST = 'sun.security.ssl.X509TrustManagerImpl'
    PROTOCOLS = {
      'HTTP_2' => ['jdk.internal.net.http.Stream', 'jdk.internal.net.http.frame.FramesDecoder', 'decode'],
      'HTTP_1_1' => ['jdk.internal.net.http.Http1Exchange', 'jdk.internal.net.http.Http1Response', 'readHeadersAsync']
    }.freeze
    WATCHES = { PROVIDER => 'getHttpClient', DOWNLOADER => 'httpRequest', CLIENT => 'sendAsync', TRUST => '',
      'jdk.internal.net.http.Stream' => 'sendHeadersAsync', 'jdk.internal.net.http.frame.FramesDecoder' => 'decode',
      'jdk.internal.net.http.Http1Exchange' => 'sendHeadersAsync', 'jdk.internal.net.http.Http1Response' => 'readHeadersAsync' }.freeze
    RETRY_LIMITS = %w[-Djdk.httpclient.disableRetryConnect=true -Djdk.httpclient.enableAllMethodRetry=false -Djdk.httpclient.redirects.retrylimit=1].freeze
    PROFILE = "(version 1)\n(allow default)\n(deny network-outbound)\n(allow network-outbound (remote ip \"*:443\"))\n".freeze

    def initialize(source, directory, parent, row, native, reference, inputs)
      @source, @directory, @row, @native = source, directory, row, native
      @native_directory = File.dirname(native.fetch('report'))
      @workspace = File.join(directory, SLUG)
      @java = resources('baseline').fetch('java_home')
      raise Failure, 'Maven HTTPS requires the same JDK in both historical phases' unless resources('candidate').fetch('java_home') == @java

      hashes = row.dig('stages', 'qualification', 'binding', 'execution_files').to_h { |entry| entry.values_at('name', 'sha256') }
      @java_sha = hashes.fetch('java')
      AssessmentPacket.reference!(File.join(@java, 'bin/java'), @java_sha)
      @helper = File.join(source.root, HELPER)
      @helper_sha = source.files.fetch(HELPER).fetch('sha256')
      AssessmentPacket.reference!(@helper, @helper_sha)
      @jdk_image = file_identity(File.join(@java, 'lib/modules'))
      override = File.join(@java, 'lib/security/jssecacerts')
      @trust_store = file_identity(File.exist?(override) ? override : File.join(@java, 'lib/security/cacerts'))
      verify_netty!(reference, inputs)
      @classpath = PHASES.to_h { |phase| [phase, phase_inputs(phase)] }
      unless @classpath.values.map { |data| data.fetch('lib') }.uniq.one? && @classpath.values.map { |data| data.fetch('pin') }.uniq.one?
        raise Failure, 'Maven HTTPS phase archive identities differ'
      end
      verify_classpath!
      @pin = @classpath.fetch('baseline').fetch('pin')
      selected = File.join(@library, File.basename(COORDINATE))
      AssessmentPacket.reference!(selected, @pin.fetch('sha256'))
      @sha512 = Digest::SHA512.file(selected).hexdigest
      reader = AssessmentClasspathReplay::RetainedBodies.new(File.join(@native_directory, 'evidence'), parent.fetch('provider_evidence'))
      receipt = reader.receipt(URL + '.sha256')
      unless reader.body(receipt, 256).strip.downcase == @pin.fetch('sha256') && @pin.fetch('bytes') == SIZE
        raise Failure, 'Maven HTTPS publisher checksum does not match both phases'
      end
      @checksum = { 'url' => receipt.fetch('url'), 'receipt_sha256' => Maintenance.digest(receipt), 'sha256' => @pin.fetch('sha256') }
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Metro Maven HTTPS inputs are missing or malformed'
    end

    def verify_netty!(reference, inputs)
      path = reference.fetch('file')
      AssessmentPacket.reference!(path, reference.fetch('sha256'))
      owner = File.expand_path('../../../..', path)
      prior, _, seal = AssessmentPacket.read(owner, path)
      ref = prior.dig('selection', 'input')
      manifest = File.join(File.dirname(path), ref.fetch('file'))
      AssessmentPacket.reference!(manifest, ref.fetch('sha256'))
      config = JSON.parse(File.read(manifest))
      @phases = prior.dig('assessments', 0, 'stages', 'impact', 'compiler_service_replay', 'phases')
      unless config.values_at('inputs', 'netty_replay') == [inputs, true] && prior['native_qualification'] == @native &&
             prior.dig('assessments', 0, 'patch_sha256') == @row.fetch('patch_sha256') && @phases.keys == PHASES &&
             @phases.values.all? { |phase| phase.dig('delegated_gradle_replay', 'netty', 'state') == 'verified' } &&
             AssessmentPacket.verify(owner, path).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Maven HTTPS requires the verified Netty packet for the exact Metro pair'
      end
      @prior_packet = seal
      @library = File.join(File.dirname(path), 'delegated-gradle-replay', PREFIX)
      @library = File.realpath(@library)
    end

    def phase_inputs(phase)
      evidence = "native/#{@native.fetch('run_id')}/steps/#{phase}-toolchain-mobile/assessment-provenance.json"
      archives = AssessmentClasspathReplay.native_json(@native_directory, evidence, @row.dig('stages', 'evidence', 'files')).fetch('archives')
      libs = archives.select { |entry| entry.fetch('path').start_with?(PREFIX) }.to_h do |entry|
        [entry.fetch('path').delete_prefix(PREFIX), entry.fetch('identity')]
      end
      pins = archives.select { |entry| entry.fetch('path').end_with?("/.m2.cache/#{COORDINATE}") }.map { |entry| entry.fetch('identity') }.uniq
      raise Failure, 'Maven HTTPS does not have a unique selected Maven archive in this phase' unless pins.one?

      { 'lib' => libs, 'pin' => pins.first }
    end

    def verify_classpath!
      libs = @classpath.fetch('baseline').fetch('lib')
      actual = Dir.children(@library).grep(/\.jar\z/).sort
      unless actual == libs.keys.sort && actual.size.between?(1, 512)
        raise Failure, 'Maven HTTPS Toolchain classpath inventory changed'
      end
      libs.each do |name, identity|
        file = File.join(@library, name)
        unless File.realpath(file) == file && File.size(file) == identity.fetch('bytes')
          raise Failure, 'Maven HTTPS Toolchain classpath member changed'
        end
        AssessmentPacket.reference!(file, identity.fetch('sha256'))
      end
    end

    def prior_source_impact(phase, service)
      retained = @phases.fetch(phase)
      claims = %w[direct_jvm_class_origin protobuf_replay build_selection_replay factory_return_replay delegated_gradle_replay]
      unless retained.except(*claims) == service
        raise Failure, 'Maven HTTPS historical service phase changed'
      end
      retained.slice(*claims)
    end

    def allowed_urls
      [URL]
    end

    def request_identity(phase)
      raise Failure, 'Unknown Maven HTTPS phase' unless PHASES.include?(phase)

      { 'method' => 'GET', 'phase' => phase, 'prior_packet_sha256' => @prior_packet }
    end

    def valid_receipt?(row, phase = row['phase'])
      PHASES.include?(phase) && row.values_at('url', 'transport', 'phase', 'request_sha256', 'transport_sha256', 'deriver_sha256', 'bytes', 'sha256') ==
        [URL, TRANSPORT, phase, Maintenance.digest(request_identity(phase)), @java_sha, @helper_sha, SIZE, @pin.fetch('sha256')]
    end

    def transport_binding(phase)
      { 'url' => URL, 'transport' => TRANSPORT, 'phase' => phase, 'request_sha256' => Maintenance.digest(request_identity(phase)),
        'transport_sha256' => @java_sha, 'deriver_sha256' => @helper_sha, 'bytes' => SIZE, 'sha256' => @pin.fetch('sha256') }
    end

    def phase(phase, provider:, saved:)
      verify_only = provider.nil? || !saved.nil?
      prepare_agent(provider, verify_only: verify_only)
      attempt = File.join(@workspace, phase)
      unless verify_only || File.exist?(attempt) || File.symlink?(attempt)
        addresses = Addrinfo.getaddrinfo(HOST, 443, nil, Socket::SOCK_STREAM, 0, 0, timeout: deadline(provider, 10))
          .map(&:ip_address).uniq
        hosts = addresses.map { |address| "#{address} #{HOST}\n" }.join
        verify_hosts!(hosts)
        Dir.mkdir(attempt, 0o700)
        File.write(File.join(attempt, 'maven-hosts'), hosts, perm: 0o600)
        provider.observed_maven_archive(self, phase) { acquire(attempt, provider) }
      end
      read_evidence(attempt, phase)
    rescue SocketError
      raise Failure, 'Maven HTTPS host could not be resolved before spending a provider request'
    end

    def acquire(attempt, provider)
      recordings = File.join(attempt, 'recordings')
      Dir.mkdir(recordings, 0o700)
      nonce = SecureRandom.hex(16)
      RunStore.atomic(File.join(attempt, 'attempt.json'), { 'nonce' => nonce })
      profile = File.join(attempt, 'network.sb')
      File.write(profile, PROFILE)
      hosts = File.join(attempt, 'maven-hosts')
      log = File.join(attempt, 'resolver.log')
      args = ['/usr/bin/sandbox-exec', '-f', profile, File.join(@java, 'bin/java'), *observer_options(nonce, recordings, attempt),
        *RETRY_LIMITS, "-Duser.home=#{attempt}", "-Djdk.net.hosts.file=#{hosts}", '-cp', File.join(@library, '*'), @helper, attempt, @sha512]
      status = Maintenance.run(args, cwd: attempt, env: {}, log: log, timeout: deadline(provider, 35))
      raise Failure, 'Bounded Maven HTTPS resolver failed' unless status.success?

      body = artifact_body(attempt)
      RunStore.atomic(File.join(attempt, 'completed.json'), { 'log_sha256' => Maintenance.file_sha(log), 'profile_sha256' => Maintenance.file_sha(profile),
        'hosts_sha256' => Maintenance.file_sha(hosts) })
      body
    end

    def read_evidence(attempt, phase)
      unless File.directory?(attempt) && File.realpath(attempt) == attempt && (File.stat(attempt).mode & 0o777) == 0o700
        raise Failure, 'Maven HTTPS phase evidence missing'
      end
      log = File.join(attempt, 'resolver.log')
      finished = read(File.join(attempt, 'completed.json'))
      AssessmentPacket.reference!(log, finished.fetch('log_sha256'))
      AssessmentPacket.reference!(File.join(attempt, 'network.sb'), Digest::SHA256.hexdigest(PROFILE))
      hosts = File.join(attempt, 'maven-hosts')
      AssessmentPacket.reference!(hosts, finished.fetch('hosts_sha256'))
      verify_hosts!(AssessmentPublicationQueue.read_range_file(hosts, 4096))
      unless finished['profile_sha256'] == Digest::SHA256.hexdigest(PROFILE)
        raise Failure, 'Maven HTTPS network policy changed'
      end
      rows = AssessmentPublicationQueue.read_range_file(log, 64 * 1024).lines(chomp: true)
      response = rows.grep(/\Aresponse\t/)
      status, protocol, tls, cipher, host = response.first.to_s.split("\t").drop(1)
      unless rows.grep(/\Arouting\t/) == ["routing\t#{finished.fetch('hosts_sha256')}"] &&
             rows.grep(/\Arequest\t/) == ["request\tGET\t#{URL}"] && rows.grep(/\Acached\t/) == ["cached\t#{COORDINATE}"] && response.one? &&
             status == '200' && PROTOCOLS.key?(protocol) && %w[TLSv1.2 TLSv1.3].include?(tls) && cipher.to_s.match?(/\ATLS_[A-Z0-9_]+\z/) && host == HOST
        raise Failure, 'Maven HTTPS request or verified response evidence changed'
      end
      data = artifact_body(attempt)
      ledger = AssessmentToolchainSourceImpact.ledger(File.join(@directory, 'evidence', AssessmentMetroSecurityRefresh::LEDGER))
      receipts = ledger.fetch('receipts').select { |row| valid_receipt?(row, phase) }
      unless receipts.one? && AssessmentClasspathReplay::RetainedBodies.new(File.join(@directory, 'evidence'), receipts).body(receipts.first, SIZE) == data
        raise Failure, 'Maven HTTPS ledger did not retain the exact phase response'
      end
      nonce = read(File.join(attempt, 'attempt.json')).fetch('nonce')
      raise Failure, 'Maven HTTPS trace nonce changed' unless NONCE.match?(nonce)

      captures = runtime_capture(phase, attempt, 'recordings', nonce: nonce)
      unless captures.one? && captures.first.fetch('java_children').empty?
        raise Failure, 'Maven HTTPS must use one observed resolver JVM'
      end
      origin = captures.first
      stream, decoder, decode_method = PROTOCOLS.fetch(protocol)
      required = { PROVIDER => 'getHttpClient', DOWNLOADER => 'httpRequest', CLIENT => 'sendAsync', TRUST => 'checkServerTrusted',
        stream => 'sendHeadersAsync', decoder => decode_method }
      origins = origin.fetch('classes').group_by { |entry| entry.fetch('name') }
      unless required.all? { |name, method| origins.fetch(name, []).one? && calls(origin, name, method).positive? } &&
             calls(origin, TRUST, 'checkIdentity').positive? &&
             PROTOCOLS.values.sum { |sender, _, _| calls(origin, sender, 'sendHeadersAsync') } == 1
        raise Failure, 'Maven HTTPS client, trust, hostname, decoder or single wire request was not observed'
      end
      { 'state' => 'verified', 'scope' => 'one_pinned_toolchain_maven_cache_miss', 'prior_netty_packet_sha256' => @prior_packet,
        'phase' => phase, 'receipt_sha256' => Maintenance.digest(receipts.first), 'archive' => @pin, 'checksum' => @checksum,
        'classpath_sha256' => Maintenance.digest(@classpath.fetch(phase).fetch('lib')), 'resolver_log_sha256' => finished.fetch('log_sha256'),
        'request' => { 'method' => 'GET', 'url' => URL, 'http' => protocol, 'tls' => tls, 'cipher' => cipher },
        'jdk_image' => @jdk_image, 'trust_store' => @trust_store, 'hosts_sha256' => finished.fetch('hosts_sha256'), 'jvm' => origin }
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Maven HTTPS evidence missing or malformed'
    end

    def calls(origin, name, method)
      origin.fetch('methods').sum { |event| event.values_at('name', 'method') == [name, method] ? event.fetch('count') : 0 }
    end

    def verify_hosts!(body)
      rows = body.lines(chomp: true)
      unless rows.size.between?(1, 16) && rows.uniq == rows && rows.all? do |line|
        address, name, extra = line.split(' ', 3)
        ip = IPAddr.new(address).native if address&.match?(/\A[0-9a-fA-F:.]+\z/)
        name == HOST && extra.nil? && ip && !ip.loopback? && !ip.private? && !ip.link_local? && !ip.to_i.zero?
      end
        raise Failure, 'Maven HTTPS host map is outside the approved hostname'
      end
    rescue IPAddr::InvalidAddressError
      raise Failure, 'Maven HTTPS host map has an invalid address'
    end

    def artifact_body(attempt)
      target = File.join(attempt, 'repository', COORDINATE)
      data = AssessmentPublicationQueue.read_range_file(target, SIZE, exact: SIZE)
      unless Digest::SHA256.hexdigest(data) == @pin.fetch('sha256') && Digest::SHA512.hexdigest(data) == @sha512
        raise Failure, 'Maven HTTPS downloaded archive differs from the publication checksum'
      end
      data
    end

    def file_identity(path)
      raise Failure, 'Maven HTTPS evidence file is missing or unsafe' unless File.realpath(path) == path && File.file?(path)

      { 'sha256' => Maintenance.file_sha(path), 'bytes' => File.size(path) }
    end

    def expected_identity(phase, path)
      basename = File.basename(path)
      unless path == File.join(@library, 'dependency-resolution-jvm.jar') && file_identity(path) == @classpath.fetch(phase).fetch('lib').fetch(basename)
        raise Failure, 'Maven HTTPS downloader origin differs from the verified Toolchain resolver JAR'
      end
      @classpath.fetch(phase).fetch('lib').fetch(basename)
    end

    def jdk_origin(name, module_name, bytes, sha)
      expected = name.start_with?('sun.security.ssl.') ? 'java.base' : 'java.net.http'
      unless WATCHES.key?(name) && [module_name, bytes, sha] == [expected, '-', '-']
        raise Failure, 'Maven HTTPS JDK class origin changed'
      end
      { 'name' => name, 'module' => module_name, 'image_sha256' => @jdk_image.fetch('sha256') }
    end
  end
end
