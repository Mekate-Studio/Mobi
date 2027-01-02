# frozen_string_literal: true

require_relative 'core'
require_relative 'run_store'
require_relative 'assessment_source_formats'
require_relative 'assessment_release_names'
require_relative 'assessment_historical_families'
require_relative 'assessment_historical_publications'
require_relative 'assessment_release_identity'
require_relative 'assessment_build_publications'
require_relative 'assessment_kotlin_listings'
require_relative 'assessment_kotlin_build_channels'
require_relative 'assessment_toolchain_publications'
require_relative 'assessment_toolchain_interval_notes'
require_relative 'assessment_toolchain_prereleases'
require_relative 'assessment_android_sdk_platform'
require_relative 'assessment_compiler_libraries'
require_relative 'assessment_embedded_packaging'
require_relative 'assessment_embedded_publisher'
require_relative 'assessment_attestation_delivery'
require_relative 'assessment_retained_provider'
require_relative '../adapters/kotlin_watch'
require 'cgi'
require 'rubygems/version'
require 'rexml/document'

module Maintenance
  # Acquisition and interpretation are separate. Upstream bodies are evidence,
  # never shell commands, executable plans, approvals or retirement instructions.
  class AssessmentHTTP
    HOSTS = %w[api.github.com kotlinlang.org youtrack.jetbrains.com api.osv.dev packages.jetbrains.team repo.maven.apache.org maven-central.storage-download.googleapis.com dl.google.com].freeze
    MAX_BYTES = 8 * 1024 * 1024
    TOOLCHAIN_ARCHIVE_HEAD = { 'method' => 'HEAD' }.freeze
    TOOLCHAIN_ARCHIVE_METADATA_BYTES = 4096
    attr_reader :receipts, :requests, :failures, :output, :charged_bytes, :deadline_at

    def initialize(output, token: nil, max_requests: 128, seconds: 2700, transport: nil, max_total_bytes: 256 * 1024 * 1024, tag_transport: nil,
                   checkpoint: nil, checkpoint_binding: nil, resume: false, release_max_age: 86_400, advisory_max_age: 86_400, fixture_sha256: nil, catalog_fixture: nil,
                   retained_provider: nil, observed_maven: nil)
      @output, @token, @max_requests = output, token, max_requests
      @deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
      @transport = transport || method(:request)
      @tag_transport = tag_transport
      if fixture_sha256 && (!transport || !fixture_sha256.to_s.match?(/\A[0-9a-f]{64}\z/))
        raise Failure, 'Controlled provider requires a sealed fixture transport'
      end
      @fixture_sha256 = fixture_sha256
      @retained_provider = retained_provider
      @observed_maven = observed_maven
      @release_max_age = release_max_age
      @advisory_max_age = advisory_max_age
      @catalog_fixture = catalog_fixture
      if catalog_fixture && (fixture_sha256 || checkpoint_binding&.fetch('fixture_sha256', nil) != catalog_fixture.reference.fetch('sha256'))
        raise Failure, 'Controlled catalog must be bound to the provider ledger'
      end
      @receipts, @requests, @cache, @failures, @backoff = [], 0, {}, [], {}
      @retained_missing = {}
      @charged_bytes, @max_total_bytes = 0, max_total_bytes
      @checkpoint, @checkpoint_binding = checkpoint, checkpoint_binding
      @deadline_at = Time.now.utc + seconds
      if resume
        restore_checkpoint(release_max_age, advisory_max_age)
      else
        save_checkpoint
      end
    end

    def save_checkpoint
      return unless @checkpoint

      state = { 'schema' => 1, 'binding' => @checkpoint_binding, 'deadline_at' => @deadline_at.iso8601(6), 'request_limit' => @max_requests,
        'byte_limit' => @max_total_bytes, 'requests' => @requests, 'charged_bytes' => @charged_bytes,
        'receipts' => @receipts, 'failures' => @failures, 'backoff' => @backoff.transform_values { |stamp| stamp.iso8601 } }
      RunStore.atomic(@checkpoint, state.merge('sha256' => Maintenance.digest(state)))
    end

    def restore_checkpoint(release_max_age, advisory_max_age)
      unless @checkpoint && File.file?(@checkpoint) && !File.symlink?(@checkpoint) && File.size(@checkpoint) <= 8 * MAX_BYTES
        raise Failure, 'Provider budget checkpoint unavailable'
      end

      state = JSON.parse(File.read(@checkpoint))
      unless state.delete('sha256') == Maintenance.digest(state) && state['schema'] == 1 && state['binding'] == @checkpoint_binding &&
             state.values_at('request_limit', 'byte_limit') == [@max_requests, @max_total_bytes] &&
             state['requests'].is_a?(Integer) && state['requests'].between?(0, @max_requests) &&
             state['charged_bytes'].is_a?(Integer) && state['charged_bytes'].between?(0, @max_total_bytes)
        raise Failure, 'Provider budget checkpoint invalid'
      end

      now = Time.now.utc
      @deadline_at = Time.iso8601(state.fetch('deadline_at'))
      @deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + (@deadline_at - now)
      raise Failure, 'Assessment deadline exhausted' unless remaining_seconds.positive?

      @requests, @charged_bytes = state.values_at('requests', 'charged_bytes')
      @failures = state.fetch('failures')
      @failures.each do |failure|
        next unless failure[AssessmentRetainedProvider::ORIGIN]
        raise Failure, 'Retained provider source unavailable on resume' unless @retained_provider

        @retained_provider.verify_missing!(failure)
        key = failure.values_at('url_sha256', 'request_sha256', 'request_accept')
        @retained_missing[key] = true
      end
      @backoff = state.fetch('backoff').transform_values { |stamp| Time.iso8601(stamp) }
      state.fetch('receipts').each do |receipt|
        uri = URI(receipt.fetch('url'))
        age = now - Time.iso8601(receipt.fetch('retrieved_at'))
        next unless age.between?(0, uri.host == 'api.osv.dev' ? advisory_max_age : release_max_age)
        sha = receipt.fetch('sha256')
        next unless sha.match?(/\A[0-9a-f]{64}\z/)

        file = File.join(@output, sha + '.body')
        transport = receipt.fetch('transport')
        binary = transport == 'git_ls_remote_tags' ? '/usr/bin/git' : '/usr/bin/curl'
        if @observed_maven && transport == @observed_maven.class::TRANSPORT
          raise Failure, 'Observed Maven receipt changed' unless @observed_maven.valid_receipt?(receipt)

          fixture_sha = nil
        elsif transport == 'controlled_fixture'
          fixture_sha = @fixture_sha256 || @catalog_fixture&.reference&.fetch('sha256')
          next unless fixture_sha && receipt.fetch('transport_sha256') == fixture_sha

          @catalog_fixture&.verify_receipt!(receipt)
        else
          next if @fixture_sha256 || !%w[https git_ls_remote_tags].include?(transport) || Maintenance.file_sha(binary) != receipt.fetch('transport_sha256')

          fixture_sha = nil
        end
        next if transport == 'git_ls_remote_tags' && Maintenance.file_sha(File.join(__dir__, 'assessment_git.rb')) != receipt.fetch('deriver_sha256')
        if receipt['retained_provider_packet_sha256']
          raise Failure, 'Retained provider source unavailable on resume' unless @retained_provider

          @retained_provider.verify!(receipt)
        end
        body = checkpoint_body(file, receipt.fetch('bytes'), sha)
        next unless body

        @receipts << receipt
        @cache[[receipt.fetch('url'), receipt.fetch('request_sha256'), fixture_sha]] = body
      end
    rescue JSON::ParserError, KeyError, TypeError, ArgumentError, URI::InvalidURIError, SystemCallError
      raise Failure, 'Provider budget checkpoint invalid'
    end

    def checkpoint_body(path, bytes, sha)
      return unless bytes.is_a?(Integer) && bytes.between?(0, @max_total_bytes)

      File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
        stat = file.stat
        return unless stat.file? && stat.size == bytes

        body = file.read(bytes + 1) || ''.b
        body if body.bytesize == bytes && Digest::SHA256.hexdigest(body) == sha
      end
    rescue SystemCallError
      nil
    end

    private :checkpoint_body, :restore_checkpoint, :save_checkpoint

    def remaining_seconds
      [@deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max
    end

    def observed_maven_archive(replay, phase)
      raise Failure, 'Observed Maven transport was not bound to this assessment' unless @observed_maven.equal?(replay)

      binding = replay.transport_binding(phase)
      url, request_sha, size = binding.values_at('url', 'request_sha256', 'bytes')
      uri = URI(url)
      unless uri.scheme == 'https' && HOSTS.include?(uri.host) && uri.port == 443 && !uri.userinfo && !uri.query && !uri.fragment &&
             size.is_a?(Integer) && size.between?(1, MAX_BYTES) && replay.valid_receipt?(binding, phase)
        raise Failure, 'Observed Maven transport request is outside the pinned route'
      end
      if @receipts.any? { |receipt| receipt.values_at('url', 'request_sha256') == [url, request_sha] }
        raise Failure, 'Observed Maven phase already has a paid receipt'
      end

      request = replay.request_identity(phase)
      reserve_request!(uri, size)
      body = yield
      unless body.is_a?(String) && body.bytesize == size && Digest::SHA256.hexdigest(body) == binding.fetch('sha256')
        raise Failure, 'Observed Maven response does not match the pinned publication'
      end
      path = File.join(@output, binding.fetch('sha256') + '.body')
      if File.exist?(path) || File.symlink?(path)
        raise Failure, 'Observed Maven response cache changed' unless checkpoint_body(path, size, binding.fetch('sha256')) == body
      else
        Dir.mktmpdir('observed-maven-', @output) do |directory|
          staged = File.join(directory, 'body')
          File.binwrite(staged, body)
          File.rename(staged, path)
        end
      end
      @receipts << binding.merge('retrieved_at' => Time.now.utc.iso8601(6), 'request_accept' => '*/*')
      save_checkpoint
      body
    rescue Failure => error
      record_failure(url, uri, request, error) if request
      raise
    end

    def with_catalog_fixture
      raise Failure, 'Controlled catalog scope unavailable' unless @catalog_fixture && !@in_catalog_fixture

      @in_catalog_fixture = true
      begin
        yield
      ensure
        @in_catalog_fixture = false
      end
    end

    def tag_refs(repository)
      raise Failure, 'unsupported_tag_repository' unless repository.match?(%r{\A[A-Za-z0-9_-][A-Za-z0-9_.-]*/[A-Za-z0-9_-][A-Za-z0-9_.-]*\z})
      fetch("https://github.com/#{repository}.git", nil, git_tags: true)
    end

    def swift_git_acquisition(repository, pack_limit)
      unless @token && %w[swift-composable-architecture swift-case-paths].include?(repository) &&
             pack_limit.is_a?(Integer) && pack_limit.between?(1, 32 * 1024 * 1024)
        raise Failure, 'Swift Git acquisition requires the configured credential and a permitted repository'
      end

      uri = URI("https://github.com/pointfreeco/#{repository}.git")
      advertisement = 1024 * 1024
      require_capacity!(requests: 3, bytes: pack_limit + 2 * advertisement)
      first = @requests
      reserve_request!(uri, advertisement)
      reserve_request!(uri, advertisement)
      reserve_request!(uri, pack_limit)
      yield uri.to_s, @token, [remaining_seconds, 120].min
      { 'repository' => uri.to_s, 'request_slots' => [first + 1, first + 2, first + 3], 'charged_bytes' => pack_limit + 2 * advertisement }
    end

    def response_accept(uri)
      # GitHub's vendor type is not a generic JSON type: YouTrack rejects it.
      # Raw Maven/artifact bodies must remain independent of JSON negotiation.
      return 'application/vnd.github+json' if uri.host == 'api.github.com'
      return 'application/json' if %w[youtrack.jetbrains.com api.osv.dev].include?(uri.host)
      return 'application/json' if uri.host == AssessmentKotlinBuildRecords::HOST && !uri.path.include?('/artifacts/content/')
      '*/*'
    end

    def request(url, payload = nil, toolchain_archive: nil)
      uri = URI(url)
      headers = ['Accept: ' + response_accept(uri), 'User-Agent: Mobi-Release-Assessment']
      if uri.host == 'api.github.com' && @token && !@token.empty?
        raise Failure, 'Invalid assessment credential format' unless @token.match?(/\A[!-~]+\z/)
        headers << 'Authorization: Bearer ' + @token
      end
      headers << 'Content-Type: application/json' if payload
      head_options = toolchain_archive == :head ? { head: true } : {}
      body, code, response_headers = curl_request(url, headers, payload, **head_options)
      remember_backoff(uri, code, response_headers)
      if code == '307' && payload.nil? && @request_limit
        target = if toolchain_archive
                   AssessmentToolchainDelivery.archive_redirect_target(url, response_headers)
                 else
                   jetbrains_redirect(url, response_headers)
                 end
      end
      if target
        raise Failure, 'provider_response_size' if body.bytesize > @request_limit
        # The registry response and delivery response are distinct budget costs.
        # The normal fetch receipt below binds the final body to the registry URL.
        @charged_bytes -= @request_limit - body.bytesize
        reserve_request!(target, @request_limit)
        body, code, response_headers = curl_request(target.to_s, ['Accept: */*', 'User-Agent: Mobi-Release-Assessment'], nil, signed: true, **head_options)
        remember_backoff(target, code, response_headers)
        @redirect_receipt = { 'status' => 307, 'host' => target.host, 'path' => target.path,
          'physical_requests' => 2 }
      end
      raise Failure, 'provider_http_' + code unless code == '200'
      if toolchain_archive == :head
        lengths = response_headers.lines.grep(/\AContent-Length:/i)
        size = lengths.first[/\AContent-Length:[ \t]*([0-9]{1,15})[ \t]*\r?\n?\z/i, 1] if lengths.one?
        raise Failure, 'toolchain_archive_content_length_unavailable' unless size&.to_i&.positive?

        return JSON.generate('content_length' => size.to_i)
      end
      body
    end

    def jetbrains_redirect(url, headers)
      if url == AssessmentEmbeddedPackaging::JETBRAINS_REGISTRY && @request_limit <= AssessmentEmbeddedPackaging::MAX_BODY
        AssessmentJetBrainsDelivery.signed_target(AssessmentEmbeddedPackaging::JETBRAINS_DELIVERY_PATH, headers,
          failure: 'embedded_publisher_redirect_scope')
      elsif @request_limit <= AssessmentToolchainDelivery::MAX_BYTES && AssessmentToolchainDelivery.redirect_path(url)
        AssessmentToolchainDelivery.redirect_target(url, headers)
      elsif (limit = AssessmentKotlinBuildChannels.redirect_bytes(url)) && @request_limit <= limit
        AssessmentKotlinBuildChannels.redirect_target(url, headers)
      end
    end

    def curl_request(url, headers, payload, signed: false, head: false)
      extra = payload ? ['--data-binary', JSON.generate(payload)] : []
      remaining = [@deadline, @request_deadline || @deadline].min - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      raise Failure, 'provider_deadline' unless remaining.positive?
      # Only a checked signed delivery uses this branch. Its signed query is
      # never argv, an evidence key or diagnostic output.
      if signed
        input = "url = \"#{url}\"\n"
        arguments = ['--config', '-'] + headers.flat_map { |header| ['--header', header] }
      else
        input = headers.join("\n") + "\n"
        arguments = ['--header', '@-', *extra, url]
      end
      out = nil; status = nil; response_headers = ''
      # HEAD has no payload body. Its Content-Length can deliberately exceed
      # the local evidence bound. Only normalized metadata reaches the ledger.
      size_options = head ? ['--head', '--output', File::NULL] : ['--max-filesize', (@request_limit || MAX_BYTES).to_s]
      Dir.mktmpdir('transport-', @output) do |temp|
        header_file = File.join(temp, 'headers')
        out, _err, status = Open3.capture3({ 'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C' }, '/usr/bin/curl', '--disable',
          '--proto', '=https', '--tlsv1.2', '--silent', '--show-error', '--connect-timeout', [remaining, 10].min.to_s, '--max-time', [remaining, 30].min.to_s,
          *size_options, '--dump-header', header_file, '--write-out', "\n%{http_code}", *arguments,
          stdin_data: input, unsetenv_others: true)
        response_headers = File.binread(header_file, 64 * 1024) if File.file?(header_file)
      end
      unless status.success?
        # curl 63 is the configured response cap, not a network diagnosis.
        raise Failure, 'provider_response_size' if status.respond_to?(:exitstatus) && status.exitstatus == 63
        raise Failure, 'provider_network_failure'
      end
      body, _, code = out.rpartition("\n")
      [body, code, response_headers]
    end

    def toolchain_archive_metadata(url)
      JSON.parse(fetch(url, max_bytes: TOOLCHAIN_ARCHIVE_METADATA_BYTES, seconds: 10, toolchain_archive: :head))
    end

    def toolchain_archive_body(url, bytes)
      fetch(url, max_bytes: bytes, seconds: 30, toolchain_archive: :get)
    end

    def attestation_bundle(signed_url, repository_id)
      url, request_input = AssessmentAttestationDelivery.request(signed_url, repository_id)
      fetch(url, max_bytes: AssessmentAttestationDelivery::MAX_BYTES, seconds: 15,
        signed_attestation: [signed_url, request_input])
    end

    def remember_backoff(uri, code, response_headers)
      retry_after = response_headers[/^Retry-After:\s*([^\r\n]+)/i, 1]
      if retry_after
        begin
          @backoff[uri.host] = retry_after.match?(/\A\d+\z/) ? Time.now.utc + retry_after.to_i : Time.httpdate(retry_after)
        rescue ArgumentError
          @backoff[uri.host] = Time.now.utc + 60
        end
      elsif code == '429'
        @backoff[uri.host] = Time.now.utc + 60
      end
    end

    def get(url, json: true, max_bytes: MAX_BYTES, seconds: nil)
      body = fetch(url, nil, max_bytes: max_bytes, seconds: seconds)
      json ? JSON.parse(body) : body
    rescue JSON::ParserError
      raise Failure, 'provider_malformed_json'
    end

    def packet(url, payload, max_bytes: MAX_BYTES)
      body = fetch(url, payload, max_bytes: max_bytes).dup.force_encoding(Encoding::UTF_8)
      raise Failure, 'provider_malformed_json_encoding' unless body.valid_encoding?

      { 'url' => url, 'request' => payload, 'body' => body, 'status' => 200,
        'retrieved_at' => @receipts.find { |r| r['url'] == url && r['request_sha256'] == Maintenance.digest(payload) }.fetch('retrieved_at'),
        'response_sha256' => Digest::SHA256.hexdigest(body) }
    end

    def fetch(url, payload = nil, max_bytes: MAX_BYTES, seconds: nil, git_tags: false, toolchain_archive: nil, signed_attestation: nil)
      catalog = @catalog_fixture if @in_catalog_fixture
      fixture_sha = catalog ? catalog.reference.fetch('sha256') : @fixture_sha256
      raise Failure, 'Controlled fixture does not support Git acquisitions' if @fixture_sha256 && git_tags && !@tag_transport
      raise Failure, 'invalid_provider_response_limit' unless max_bytes.is_a?(Integer) && max_bytes.positive?
      raise Failure, 'provider_deadline' if seconds && (!seconds.is_a?(Numeric) || !seconds.finite? || seconds <= 0)
      uri = URI(url)
      if toolchain_archive && (!%i[head get].include?(toolchain_archive) || payload || git_tags || fixture_sha ||
                                !AssessmentToolchainDelivery.archive_path(url))
        raise Failure, 'toolchain_archive_request_scope'
      end
      request_input = if signed_attestation
                        signed_attestation.last
                      else
                        toolchain_archive == :head ? TOOLCHAIN_ARCHIVE_HEAD : payload
                      end
      if max_bytes > MAX_BYTES
        # The general provider limit still applies outside the exact read-only
        # artifact routes. The shared byte budget is reserved below.
        scoped_limit = if payload.nil? && !git_tags
                         AssessmentKotlinBuildArtifactBinding.ci_request_bytes(uri) || AssessmentKotlinBuildChannels.redirect_bytes(url) ||
                           AssessmentAndroidSDKPlatform.archive_request_limit(uri) || AssessmentCompilerLibraries.scoped_request_limit(uri) ||
                           (@max_total_bytes if toolchain_archive == :get)
                       end
        raise Failure, 'invalid_provider_response_limit' unless scoped_limit && max_bytes <= scoped_limit
      end
      allowed = if signed_attestation
        !payload && !git_tags && !toolchain_archive && !fixture_sha &&
          AssessmentAttestationDelivery.request(signed_attestation.first, uri.path[AssessmentAttestationDelivery::PATH, 1]) == [url, request_input]
      elsif git_tags
        uri.host == 'github.com' && uri.path.match?(%r{\A/[A-Za-z0-9_-][A-Za-z0-9_.-]*/[A-Za-z0-9_-][A-Za-z0-9_.-]*\.git\z})
      else
        HOSTS.include?(uri.host) || (payload.nil? &&
          ((max_bytes <= AssessmentEmbeddedPublisher::KEY_BYTES &&
            (AssessmentEmbeddedPublisher::OPENPGP_KEY.match?(url) || AssessmentEmbeddedPublisher::UBUNTU_KEY.match?(url))) ||
           AssessmentKotlinBuildRecords.valid_request?(uri) || AssessmentKotlinBuildArtifactBinding.valid_ci_request?(uri, max_bytes) ||
            (defined?(AssessmentToolchainNotes) && AssessmentToolchainNotes.request?(uri)) ||
            (defined?(AssessmentToolchainLaunchNotes) && AssessmentToolchainLaunchNotes.request?(uri))))
      end
      raise Failure, 'Unsupported assessment URL' unless uri.scheme == 'https' && allowed && !uri.userinfo && !uri.fragment && [nil, 443].include?(uri.port)
      key = [url, Maintenance.digest(request_input), fixture_sha]
      if @cache.key?(key)
        raise Failure, 'provider_response_size' if @cache.fetch(key).bytesize > max_bytes
        return @cache.fetch(key)
      end
      if @retained_provider && !git_tags && !fixture_sha && !toolchain_archive && !signed_attestation
        retained = retained_body(key, uri, max_bytes)
        return retained if retained

        missing_key = [Digest::SHA256.hexdigest(url), key[1], response_accept(uri)]
        if (missing = @retained_provider.lookup_missing(missing_key, now: Time.now.utc, max_age: @release_max_age))
          unless @retained_missing[missing_key]
            @failures << missing
            @retained_missing[missing_key] = true
            save_checkpoint
          end
          raise AssessmentRetainedProvider::Missing, missing.fetch('reason')
        end
      end
      @request_limit = max_bytes
      @request_deadline = seconds && Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
      reserve_request!(uri, max_bytes)
      body = if git_tags
               require_relative 'assessment_git'
               transport = catalog&.method(:tags) || @tag_transport || AssessmentGit.method(:tag_refs)
               transport.call(uri.path.delete_prefix('/').delete_suffix('.git'), seconds: [remaining_seconds, 30].min)
             elsif signed_attestation
               bytes, code, response_headers = curl_request(signed_attestation.first, ['Accept: */*', 'User-Agent: Mobi-Release-Assessment'], nil, signed: true)
               remember_backoff(uri, code, response_headers)
               raise Failure, 'provider_http_' + code unless code == '200'
               bytes
             elsif toolchain_archive
               request(url, toolchain_archive: toolchain_archive)
             else
               transport = catalog&.method(:response) || @transport
               payload ? transport.call(url, payload) : transport.call(url)
             end
      raise Failure, 'provider_response_size' unless body.is_a?(String) && body.bytesize <= max_bytes
      @charged_bytes -= max_bytes - body.bytesize
      sha = Digest::SHA256.hexdigest(body)
      File.binwrite(File.join(@output, sha + '.body'), body)
      receipt = { 'url' => url, 'retrieved_at' => Time.now.utc.iso8601, 'sha256' => sha, 'bytes' => body.bytesize, 'request_sha256' => Maintenance.digest(request_input),
        'request_accept' => git_tags ? nil : response_accept(uri),
        'transport_sha256' => fixture_sha || Maintenance.file_sha(git_tags ? '/usr/bin/git' : '/usr/bin/curl'),
        'transport' => fixture_sha ? 'controlled_fixture' : (git_tags ? 'git_ls_remote_tags' : 'https'),
        'deriver_sha256' => git_tags ? Maintenance.file_sha(File.join(__dir__, 'assessment_git.rb')) : nil }
      receipt['redirect'] = @redirect_receipt if @redirect_receipt
      @receipts << receipt
      @cache[key] = body
      save_checkpoint
      body
    rescue URI::InvalidURIError, JSON::ParserError => error
      raise Failure, 'provider_malformed_' + error.class.name.split('::').last
    rescue Failure => error
      record_failure(url, uri, request_input || payload, error, git_tags: git_tags) unless error.is_a?(AssessmentRetainedProvider::Missing)
      raise
    ensure
      @request_limit = @request_deadline = @redirect_receipt = nil
    end

    def retained_body(key, uri, max_bytes)
      max_age = uri.host == 'api.osv.dev' ? @advisory_max_age : @release_max_age
      entry = @retained_provider.lookup([*key.take(2), response_accept(uri)], now: Time.now.utc, max_age: max_age, max_bytes: max_bytes)
      return unless entry

      receipt, path = entry
      sha = receipt.fetch('sha256')
      body = checkpoint_body(path, receipt.fetch('bytes'), sha)
      return unless body

      File.binwrite(File.join(@output, sha + '.body'), body)
      @receipts << receipt
      @cache[key] = body
      save_checkpoint
      body
    end
    private :retained_body

    def record_failure(url, uri, payload, error, git_tags: false)
      failed_url = uri && uri.dup
      if failed_url
        failed_url.user = nil; failed_url.password = nil; failed_url.query = nil; failed_url.fragment = nil
      end
      @failures << { 'url' => failed_url&.to_s, 'url_sha256' => Digest::SHA256.hexdigest(url), 'request_sha256' => Maintenance.digest(payload),
        'request_accept' => uri && !git_tags ? response_accept(uri) : nil,
        'retrieved_at' => Time.now.utc.iso8601, 'reason' => error.message,
        'retry_after' => uri && @backoff[uri.host]&.iso8601 }
      save_checkpoint
    end

    def compiler_jar_range(url, offset, length, etag: nil)
      total = AssessmentCompilerLibraries.compiler_jar_range_size(url)
      read_jar_range(url, total, offset, length, etag: etag)
    end

    def embedded_packaging_range(url, total, offset, length, etag: nil)
      unless AssessmentEmbeddedPublisher::NETTY.match?(url) && total.is_a?(Integer) && total.between?(1, MAX_BYTES) &&
             length.is_a?(Integer) && length.between?(1, AssessmentEmbeddedPublisher::DIRECTORY_BYTES) &&
             offset.is_a?(Integer) && offset.between?(0, total - length)
        raise Failure, 'embedded_packaging_range_scope_invalid'
      end

      digest = Maintenance.digest(AssessmentEmbeddedPublisher.range_request(offset, length, etag))
      key = [url, digest, nil]
      if (body = @cache[key])
        receipt = @receipts.reverse.find do |row|
          row.values_at('url', 'request_sha256') == [url, digest] &&
            AssessmentEmbeddedPublisher.range_receipt?(row, url, total, offset, length, etag, Time.now.utc, @release_max_age)
        end
        raise Failure, 'embedded_packaging_range_checkpoint_changed' unless receipt &&
          [Digest::SHA256.hexdigest(body), body.bytesize] == receipt.values_at('sha256', 'bytes')

        return [body, receipt]
      end

      body, receipt = read_jar_range(url, total, offset, length, etag: etag, allow_initial_etag: true)
      receipt = receipt.merge('scope' => 'embedded_packaging_range', 'transport' => 'https',
        'transport_sha256' => Maintenance.file_sha('/usr/bin/curl'), 'request_accept' => '*/*')
      File.binwrite(File.join(@output, receipt.fetch('sha256') + '.body'), body)
      @receipts << receipt
      @cache[key] = body
      save_checkpoint
      [body, receipt]
    end

    def selected_jar_range(component, total, offset, length, etag: nil)
      # Reconstruct the primary publication URL under the configured registry.
      # Callers must bind the total to the exact archive selected in both phases.
      url = AssessmentSecurity.archive_jar_url(component)
      unless total.is_a?(Integer) && total.between?(MAX_BYTES + 1, AssessmentPublicationQueue::LIMITS.fetch('bytes'))
        raise Failure, 'selected_jar_range_size_invalid'
      end

      read_jar_range(url, total, offset, length, etag: etag)
    end

    # A range has its own receipt and never enters the whole-response cache.
    def read_jar_range(url, total, offset, length, etag:, allow_initial_etag: false)
      raise Failure, 'Controlled fixture does not support publisher range requests' if @fixture_sha256 || @in_catalog_fixture

      strong_etag = /\A"[\x21\x23-\x7e]{1,128}"\z/
      matched_etag = etag.is_a?(String) && etag.match?(strong_etag)
      tag_valid = if offset == 0
                    etag.nil? || allow_initial_etag && matched_etag
                  else
                    matched_etag
                  end
      unless total && offset.is_a?(Integer) && length.is_a?(Integer) && length.between?(1, MAX_BYTES) &&
             offset.between?(0, total - length) && tag_valid
        raise Failure, 'invalid_compiler_jar_range'
      end

      range = "#{offset}-#{offset + length - 1}"
      input = { 'range' => "bytes=#{range}", 'if_match' => etag }
      uri = URI(url)
      @request_limit = length
      reserve_request!(uri, length)
      headers = ['Accept: */*', 'User-Agent: Mobi-Release-Assessment', 'Accept-Encoding: identity', "Range: #{input.fetch('range')}"]
      headers << "If-Match: #{etag}" if etag
      body, code, raw_headers = curl_request(url, headers, nil)
      remember_backoff(uri, code, raw_headers)
      raise Failure, 'compiler_jar_range_http_' + code unless code == '206'

      # Read only the final response block and refuse ambiguous representations.
      last = raw_headers.split(/\r?\n\r?\n/).last.to_s
      unless raw_headers.end_with?("\r\n\r\n", "\n\n") && last.match?(/\AHTTP\/\S+ 206(?: |\r?\n)/)
        raise Failure, 'compiler_jar_range_headers_invalid'
      end
      fields = last.split(/\r?\n/).drop(1).map { |header| header.split(':', 2) }
      selected = %w[content-range etag content-length content-encoding].to_h do |name|
        [name, fields.filter_map { |key, value| value.to_s.strip if key&.downcase == name }]
      end
      tags = selected.fetch('etag')
      received_etag = tags.first
      raise Failure, 'compiler_jar_range_etag_invalid' unless tags.one? && received_etag.match?(strong_etag)
      raise Failure, 'compiler_jar_range_etag_changed' if etag && received_etag != etag
      unless selected.fetch('content-range') == ["bytes #{range}/#{total}"] &&
          [[], [length.to_s]].include?(selected.fetch('content-length')) &&
          [[], ['identity']].include?(selected.fetch('content-encoding').map(&:downcase)) && body.bytesize == length
        raise Failure, 'compiler_jar_range_bytes_invalid'
      end

      receipt = { 'url' => url, 'retrieved_at' => Time.now.utc.iso8601, 'offset' => offset, 'bytes' => length, 'total_bytes' => total,
        'etag' => received_etag, 'sha256' => Digest::SHA256.hexdigest(body), 'request_sha256' => Maintenance.digest(input) }
      [body, receipt]
    rescue Failure => error
      record_failure(url, uri, input, error)
      raise
    ensure
      @request_limit = nil
    end

    private :read_jar_range

    def require_capacity!(requests:, bytes:, seconds: 0)
      raise Failure, 'provider_request_budget' if @requests + requests > @max_requests
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
      raise Failure, 'provider_deadline' if now >= @deadline || @request_deadline && now >= @request_deadline
      raise Failure, 'provider_total_byte_budget' if @charged_bytes + bytes > @max_total_bytes
    end

    def reserve_request!(uri, max_bytes)
      raise Failure, 'provider_retry_after_active' if @backoff[uri.host] && @backoff[uri.host] > Time.now.utc

      require_capacity!(requests: 1, bytes: max_bytes)
      @requests += 1
      @charged_bytes += max_bytes
      save_checkpoint
    end
  end

  module AssessmentCatalog
    VERSION = AssessmentReleaseNames::VERSION
    MAX_MAVEN_VERSIONS = 4000
    REVIEWED_SOURCE_REFS = {
      'ZacSweers/metro' => 'archive/metro-review-before-19',
      'JetBrains/kotlin-toolchain' => 'timofey.solonin/KTC-5549-swiftpm-import-bootstrap-29-07-2026-1785351059'
    }.freeze
    module_function

    def version(tag)
      text = tag.to_s.delete_prefix('v')
      raise Failure, 'unrecognized_release_tag' unless text.length <= 120 && text.match?(VERSION)
      text
    end

    # Walk the whole bounded catalog: release creation order is not version order.
    # Stopping at the first older record can silently lose backported/prereleases.
    def release_pages(http, repository, pages: 4, preserve_partial: false)
      rows = []
      count = 0
      pages.times do |index|
        page = http.get("https://api.github.com/repos/#{repository}/releases?per_page=100&page=#{index + 1}")
        raise Failure, 'invalid_release_page' unless page.is_a?(Array) && page.size <= 100
        rows.concat(page)
        count += 1
        return [rows, count, true] if page.size < 100
      end
      [rows, count, false]
    rescue Failure => error
      raise unless preserve_partial

      [rows, count, false, error.message]
    end

    def collect(http, repository, baseline, now: Time.now.utc, pages: 4, audit_toolchain: false, toolchain_interval_notes: false, toolchain_prerelease_eligibility: false, verify_source_refs: false)
      rows, _, complete = release_pages(http, repository, pages: pages)
      gaps = []
      gaps << 'release_catalog_page_limit' unless complete
      baseline_version = Gem::Version.new(version(baseline).downcase)
      kotlin = repository == AssessmentReleaseNames::REPOSITORY
      names = AssessmentReleaseNames.analyze(rows, repository, baseline, now: now)
      ambiguous = AssessmentReleaseIdentity.ambiguous_versions(rows)
      unreadable_count = 0
      releases = rows.filter_map do |row|
        raise Failure, 'invalid_release_record' unless row.is_a?(Hash) && [true, false].include?(row['draft']) && [true, false].include?(row['prerelease'])
        next if row['draft']
        next if names['historical_aliases'].key?(row['tag_name'])
        value = nil
        publication = nil
        begin
          value = version(row.fetch('tag_name'))
          next unless Gem::Version.new(value.downcase) > baseline_version
          publication = AssessmentReleaseIdentity.publication(row, repository, now: now,
            ambiguous: ambiguous.key?(AssessmentReleaseIdentity.version_key(value)))
          notes = row['body']
          notes_sha = notes.is_a?(String) && !notes.strip.empty? ? Digest::SHA256.hexdigest(notes) : nil
          raise Failure, 'missing_release_notes' unless notes_sha || toolchain_interval_notes

          gaps.concat(publication['gaps']) unless kotlin
          { 'version' => value, 'tag' => row['tag_name'], 'published_at' => publication['published_at'],
            'channel' => row['prerelease'] || value.include?('-') ? 'prerelease' : 'stable',
            'url' => row.fetch('html_url'), 'notes_sha256' => notes_sha,
            'publication' => publication, 'gaps' => publication['gaps'] }
        rescue Failure, KeyError, ArgumentError, TypeError
          # Keep orderable Kotlin publications on their own row. An exact
          # publication with missing notes can still establish its policy age.
          if kotlin && value
            next({ 'version' => value, 'tag' => row['tag_name'],
              'published_at' => publication && publication['published_at'],
              'channel' => row['prerelease'] || value.include?('-') ? 'prerelease' : 'stable',
              'url' => row['html_url'], 'publication' => publication,
              'gaps' => ['unreadable_release_record'] | Array(publication && publication['gaps']) })
          end
          gaps << 'unreadable_release_record'
          unreadable_count += 1
          nil
        end
      end
      baseline_row = rows.find { |r| r['tag_name'].to_s.delete_prefix('v').downcase == baseline.downcase }
      gaps << 'baseline_release_tag_unavailable' unless baseline_row
      baseline_publication = begin
        if baseline_row
          AssessmentReleaseIdentity.publication(baseline_row, repository, now: now,
            ambiguous: ambiguous.key?(AssessmentReleaseIdentity.version_key(baseline)))
        end
      rescue Failure, KeyError, TypeError, ArgumentError
        { 'state' => 'incomplete', 'gaps' => ['baseline_publication_identity_invalid'] }
      end
      gaps.concat(baseline_publication.fetch('gaps', [])) if baseline_publication
      if repository == AssessmentToolchainPublications::REPOSITORY && baseline_publication
        notes = baseline_row['body']
        if notes.is_a?(String) && !notes.strip.empty?
          baseline_publication['notes_sha256'] = Digest::SHA256.hexdigest(notes)
        elsif !toolchain_interval_notes
          gaps << 'baseline_release_notes_unavailable'
        end
      end
      if kotlin
        tags = rows.select { |row| row['draft'] == false }.map { |row| row['tag_name'] }
        valid = tags.all? { |tag| tag.is_a?(String) && !tag.empty? && tag.bytesize <= 1024 }
        listing = { 'complete' => complete && valid, 'tags' => tags.grep(String).uniq.sort }
        if listing['complete']
          historical_publications = AssessmentHistoricalPublications.inputs(rows, names, unreadable_count, baseline_publication: baseline_publication, now: now)
        end
      end
      build_publications = complete ? AssessmentBuildPublications.publications(rows, repository, baseline, now, ambiguous) : {}
      toolchain_records = AssessmentToolchainPublications.snapshot(rows) if complete && repository == AssessmentToolchainPublications::REPOSITORY
      catalog = { 'state' => gaps.empty? ? 'collected' : 'incomplete', 'baseline' => baseline, 'baseline_tag' => baseline_row && baseline_row['tag_name'], 'baseline_published_at' => baseline_row && baseline_row['published_at'], 'repository' => repository,
        'baseline_publication' => baseline_publication, 'name_interpretation' => names, 'build_publication_witnesses' => build_publications, 'github_listing_input' => listing, 'toolchain_release_records' => toolchain_records,
        'historical_publication_input' => historical_publications,
        'releases' => releases.uniq { |r| r['tag'] }.sort_by { |r| Gem::Version.new(r['version'].downcase) }, 'gaps' => gaps.uniq }
      if verify_source_refs && complete && (ref = REVIEWED_SOURCE_REFS[repository])
        catalog['source_ref_candidate'] = ref unless rows.any? { |row| row['tag_name'] == ref }
      end
      if toolchain_prerelease_eligibility && complete
        catalog['toolchain_publisher_records'] = AssessmentToolchainPrereleases.publisher_records(rows)
      end
      catalog['toolchain_listing_rows'] = rows if audit_toolchain && complete
      if toolchain_interval_notes
        catalog['notes_inventory'] = AssessmentToolchainIntervalNotes.inventory(complete ? rows : nil, now: now)
      end
      catalog
    rescue Failure, KeyError, ArgumentError, TypeError => error
      { 'state' => 'incomplete', 'baseline' => baseline, 'repository' => repository, 'releases' => [], 'gaps' => [error.message] }
    end

    def commit(http, repository, tag)
      data = http.get("https://api.github.com/repos/#{repository}/commits/#{CGI.escape('refs/tags/' + tag)}")
      sha = data.fetch('sha')
      raise Failure, 'invalid_release_commit' unless sha.is_a?(String) && sha.match?(/\A[0-9a-f]{40}\z/)
      if repository == AssessmentToolchainPublications::REPOSITORY && data['html_url'] != "https://github.com/#{repository}/commit/#{sha}"
        raise Failure, 'toolchain_release_commit_repository_mismatch'
      end
      sha
    end

    def verified_source_ref(http, repository, tag)
      return unless tag['name'] == REVIEWED_SOURCE_REFS[repository]

      sha = commit(http, repository, tag.fetch('name'))
      raise Failure, 'reviewed_source_ref_commit_mismatch' unless sha == (tag['peeled_sha'] || tag['object_sha'])

      { 'tag' => tag.fetch('name'), 'commit' => sha, 'state' => 'non_versioned_source_ref',
        'publication' => 'absent_from_complete_publisher_catalog' }
    end

    MAX_TAG_RECORDS = 150_000

    def tag_records(raw, max_records: MAX_TAG_RECORDS)
      raise Failure, 'tag_inventory_encoding' unless raw.is_a?(String) && raw.dup.force_encoding(Encoding::UTF_8).valid_encoding?
      raise Failure, 'tag_inventory_truncated' unless raw.empty? || raw.end_with?("\n")
      lines = raw.lines
      raise Failure, 'tag_inventory_record_limit' if lines.size > max_records
      refs = {}
      lines.each do |line|
        fields = line.chomp.split("\t", -1)
        raise Failure, 'tag_inventory_record_invalid' unless fields.size == 2
        sha, ref = fields
        raise Failure, 'tag_inventory_record_invalid' unless sha&.match?(/\A[0-9a-f]{40}\z/) && ref&.start_with?('refs/tags/')
        name = ref.delete_prefix('refs/tags/'); peeled = name.end_with?('^{}'); name = name.delete_suffix('^{}') if peeled
        # Git ref restrictions prevent malformed or ambiguous advertised names.
        raise Failure, 'tag_inventory_name_invalid' if name.empty? || name.bytesize > 1024 || name.match?(/[\x00-\x20\x7f~^:?*\[\\]/) || name.include?('..') || name.include?('@{') || name.split('/', -1).any? { |part| part.empty? || part.start_with?('.') || part.end_with?('.', '.lock') }
        row = (refs[name] ||= { 'name' => name })
        key = peeled ? 'peeled_sha' : 'object_sha'
        raise Failure, 'tag_inventory_duplicate_ref' if row.key?(key)
        row[key] = sha
      end
      raise Failure, 'tag_inventory_orphan_peeled_ref' unless refs.values.all? { |row| row['object_sha'] }
      refs.values
    end

    # Kotlin update leads come from published releases and exact Maven metadata.
    # The Git advertisement binds source and preserves wider build diagnostics.
    def channels(http, repository, baseline, catalog, maven: [], kotlin_tuple: false, recover_toolchain: false, audit_toolchain: false,
      kotlin_descriptor_after: nil, now: Time.now.utc, toolchain_prerelease_eligibility: false, &schedule_compiler)
      # Witnesses are intermediate data from collect. The packet carries only
      # the input digest and a compact summary of the proofs that matched.
      catalog = catalog.dup
      build_publications = catalog.delete('build_publication_witnesses') || {}
      github_listing = catalog.delete('github_listing_input')
      toolchain_records = catalog.delete('toolchain_release_records')
      toolchain_rows = catalog.delete('toolchain_listing_rows')
      toolchain_publishers = catalog.delete('toolchain_publisher_records')
      historical_publication_input = catalog.delete('historical_publication_input')
      source_ref_candidate = catalog.delete('source_ref_candidate')
      known = catalog.fetch('releases').to_h { |row| [row['version'].downcase, row.dup] }
      lower = Gem::Version.new(version(baseline).downcase)
      gaps = catalog.fetch('gaps').dup
      kotlin = repository == AssessmentReleaseNames::REPOSITORY
      references = []
      inventory = { 'state' => 'incomplete', 'method' => 'git_ls_remote_tags' }
      names = catalog['name_interpretation']
      AssessmentReleaseNames.validate_binding!(names, repository, baseline)
      raw = http.tag_refs(repository)
      rows = tag_records(raw)
      inventory.merge!('state' => 'collected', 'sha256' => Digest::SHA256.hexdigest(raw), 'bytes' => raw.bytesize,
        'tag_count' => rows.size, 'advertised_records' => raw.lines.size, 'unrecognized_tags' => 0,
        'historical_versions' => 0, 'newer_versions' => 0, 'historical_name_tags' => 0, 'historical_source_alias_tags' => 0, 'historical_namespace_family_tags' => 0,
        'publication_source_alias_tags' => 0,
        'blocked_build_group' => { 'state' => 'not_observed', 'count' => 0, 'same_core_count' => 0, 'newer_core_count' => 0,
          'inventory_sha256' => Digest::SHA256.hexdigest(raw), 'per_version_assessment_complete' => false }, 'annotated_tags' => rows.count { |tag| tag['peeled_sha'] })
      interpretation = AssessmentHistoricalFamilies.collect(rows, names, repository, baseline, inventory['sha256'])
      aliases = interpretation['direct']; families = interpretation['family']
      inventory['historical_source_aliases'] = aliases['summary']
      inventory['historical_namespace_families'] = families['summary']
      inventory['diagnostic_gaps'] = families['summary']['gaps'].dup if kotlin
      gaps.concat(families['summary']['gaps']) unless kotlin
      historical_publications = {}
      if historical_publication_input
        proof = AssessmentHistoricalPublications.collect(rows, names, historical_publication_input, inventory['sha256'],
          resolve_commit: ->(tag) { commit(http, repository, tag) })
        historical_publications = proof.fetch('by_tag')
        inventory['historical_publications'] = proof.fetch('summary')
        gaps.delete('unreadable_release_record') if inventory['historical_publications']['unreadable_records_remaining'].zero?
      end
      groups = AssessmentReleaseIdentity.tag_groups(rows)
      publication_aliases = AssessmentBuildPublications.collect(rows, names, repository, baseline, inventory['sha256'], groups, build_publications)
      inventory['publication_source_aliases'] = publication_aliases['summary']
      listings = AssessmentKotlinListings.new(repository, github_listing) if kotlin_tuple
      blocked_builds = []
      rows.each do |tag|
        begin
          value = version(tag['name'])
        rescue Failure
          if tag['name'] == source_ref_candidate && (proof = verified_source_ref(http, repository, tag))
            inventory['non_versioned_source_refs'] = [proof]
            next
          end
          disposition = AssessmentReleaseNames.disposition(tag['name'], names)
          if %i[historical_alias historical_build].include?(disposition)
            inventory['historical_versions'] += 1; inventory['historical_name_tags'] += 1
            next
          elsif %i[same_core_build newer_core_build].include?(disposition)
            if publication_aliases['by_tag'].key?(tag['name'])
              inventory['publication_source_alias_tags'] += 1
              next
            end
            # Keep all raw members bound to the inventory. No inferred name may
            # inherit another tag's notes/date or enter candidate qualification.
            group = inventory['blocked_build_group']; group['state'] = 'blocked'; group['count'] += 1
            group[disposition == :same_core_build ? 'same_core_count' : 'newer_core_count'] += 1
            inventory.fetch('diagnostic_gaps') << 'build_tag_publication_binding_unproven'
            blocked_builds << tag if listings
            next
          end
          if historical_publications.key?(tag['name'])
            inventory['historical_versions'] += 1; inventory['historical_name_tags'] += 1
            next
          end
          if aliases['by_tag'].key?(tag['name'])
            inventory['historical_versions'] += 1; inventory['historical_name_tags'] += 1; inventory['historical_source_alias_tags'] += 1
            next
          end
          if families['by_tag'].key?(tag['name'])
            inventory['historical_versions'] += 1; inventory['historical_name_tags'] += 1; inventory['historical_namespace_family_tags'] += 1
            next
          end
          inventory['unrecognized_tags'] += 1
          (kotlin ? inventory.fetch('diagnostic_gaps') : gaps) << 'unrecognized_tag_catalog_entry'
          next
        end
        unless Gem::Version.new(value.downcase) > lower
          inventory['historical_versions'] += 1
          next
        end
        inventory['newer_versions'] += 1
        next if kotlin || known.key?(value.downcase)
        # An advertisement can point at an annotated tag object (or other Git
        # object). Only the existing official commit resolver grants commit identity.
        known[value.downcase] = { 'version' => value, 'tag' => tag['name'],
          'tag_object_sha' => tag['object_sha'], 'tag_peeled_sha' => tag['peeled_sha'],
          'channel' => value.include?('-') ? 'prerelease' : 'stable', 'published_at' => nil,
          'url' => "https://github.com/#{repository}/tree/#{CGI.escape(tag['name'])}",
          'gaps' => ['official_release_notes_and_publication_date_unavailable'] }
      end
      accounted = inventory['historical_versions'] + inventory['newer_versions'] + inventory['unrecognized_tags'] +
        inventory['publication_source_alias_tags'] + inventory['blocked_build_group']['count'] + Array(inventory['non_versioned_source_refs']).size
      raise Failure, 'tag_interpretation_accounting_mismatch' unless accounted == inventory['tag_count']
      inventory['diagnostic_gaps'].uniq! if kotlin
      maven = AssessmentKotlinListings::COORDINATES if listings
      maven_index = listings ? known.values.to_h { |release| [release.fetch('version'), release] } : known
      toolchain_listing = nil
      maven.each do |spec|
        reference = maven_reference(spec)
        begin
          versions, count, sha = maven_versions(http, reference)
          reference['sha256'] = sha
          references << reference
          if (recover_toolchain || audit_toolchain) && reference['url'] == AssessmentToolchainPublications::ROOT + '/maven-metadata.xml'
            toolchain_listing = { 'versions' => versions, 'sha256' => sha }
            toolchain_listing['complete'] = count <= MAX_MAVEN_VERSIONS if audit_toolchain || toolchain_prerelease_eligibility
          end
          capped = count > MAX_MAVEN_VERSIONS
          reason = capped ? 'maven_version_count_limit' : nil
          gaps << reason if reason
          listings&.capture(reference, versions, reason: reason)
          versions.each do |text|
            begin
              raise Failure, 'unrecognized_maven_version' if listings && !AssessmentReleaseNames.strict?(text)
              value = version(text)
            rescue Failure
              raise unless listings
              # Keep the exact Maven token in listing evidence. It lacks a
              # supported canonical version interpretation for release selection.
              gaps << 'unrecognized_maven_version'
              next
            end
            next unless Gem::Version.new(value.downcase) > lower
            key = listings ? value : value.downcase
            if (release = maven_index[key])
              release['maven_coordinates'] = Array(release['maven_coordinates']) | [reference['coordinate']]
            else
              release = { 'version' => value, 'tag' => nil, 'channel' => value.include?('-') ? 'prerelease' : 'stable',
                'published_at' => nil, 'url' => reference['url'], 'maven_coordinates' => [reference['coordinate']],
                'gaps' => ['maven_version_official_release_tag_notes_and_date_unavailable'] }
              maven_index[key] = release
              # Kotlin Maven case variants have distinct paths, even when the
              # existing comparator places them at the same release position.
              known['maven:' + key] = release if listings
            end
          end
        rescue Failure, REXML::ParseException => error
          raise unless listings
          reason = error.is_a?(Failure) ? error.message : 'malformed_maven_metadata'
          gaps << reason
          listings.capture(reference, [], reason: reason)
        end
      end
      if listings
        catalog['kotlin_tuple_publication'] = listings.apply(known, baseline, gaps)
        group = inventory.fetch('blocked_build_group')
        group['listing_coverage'] = listings.build_coverage(blocked_builds, inventory['sha256'])
        unless blocked_builds.empty?
          group['build_channel_coverage'] = AssessmentKotlinBuildChannels.collect(http, blocked_builds, baseline, inventory['sha256'],
            descriptor_after: kotlin_descriptor_after, &schedule_compiler)
        end
      end
      if toolchain_prerelease_eligibility
        eligibility = AssessmentToolchainPrereleases.inventory(toolchain_publishers, toolchain_listing, groups, inventory['sha256'])
        catalog['prerelease_eligibility'] = eligibility
        development_versions = eligibility.fetch('maven_only_development_versions').to_h { |version| [version, true] }
        known.delete_if { |_, release| development_versions.key?(release.fetch('version')) }
      end
      if recover_toolchain
        catalog['toolchain_publication_recovery'] = AssessmentToolchainPublications.collect(http, known, repository, baseline,
          toolchain_listing, toolchain_records, groups, inventory['sha256'], now: now)
      end
      baseline_identity = AssessmentReleaseIdentity.bind(repository, baseline, catalog['baseline_tag'],
        catalog['baseline_publication'], groups, inventory['sha256'])
      gaps.concat(baseline_identity['gaps'])
      known.each_value do |release|
        identity = AssessmentReleaseIdentity.bind(repository, release['version'], release['tag'],
          release['publication'], groups, inventory['sha256'])
        release['source_identity'] = identity
        release['gaps'] = (Array(release['gaps']) + identity['gaps']).uniq
        gaps.concat(identity['gaps']) unless kotlin
      end
      if audit_toolchain
        coverage = AssessmentToolchainPublications.channel_coverage(toolchain_rows, toolchain_listing, groups, inventory.fetch('sha256'), now: now)
        catalog['channel_coverage'] = coverage
        gaps.concat(coverage.fetch('gaps'))
      end
      catalog.merge('state' => gaps.empty? ? 'collected' : 'incomplete', 'gaps' => gaps.uniq,
        'baseline_source_identity' => baseline_identity,
        'tag_inventory' => inventory, 'maven_metadata' => references, 'channels_cross_checked' => listings ? listings.complete? : true,
        'releases' => known.values.sort_by { |row| Gem::Version.new(row['version'].downcase) })
    rescue Failure, KeyError, TypeError, ArgumentError, NoMethodError, REXML::ParseException => error
      catalog.merge('state' => 'incomplete', 'gaps' => (gaps + [error.is_a?(Failure) ? error.message : 'malformed_channel_catalog']).uniq,
        'tag_inventory' => inventory, 'maven_metadata' => references, 'channels_cross_checked' => false,
        'releases' => known.values.sort_by { |row| Gem::Version.new(row['version'].downcase) })
    end

    def kotlin_age_deferred?(release, age_cutoff)
      release.dig('publication', 'state') == 'captured' &&
        Time.iso8601(release.fetch('publication').fetch('published_at')) > age_cutoff
    end

    def kotlin_rehearsal_catalog(http, baseline, candidate, commits:, now:)
      repository = AssessmentReleaseNames::REPOSITORY
      versions = [baseline, candidate]
      raise Failure, 'Unexpected Kotlin rehearsal versions' unless versions == %w[2.5.0-RC 2.5.0]

      raw = http.tag_refs(repository)
      keys = versions.map { |value| AssessmentReleaseIdentity.version_key(value) }
      tags = tag_records(raw).select do |entry|
        name = entry.fetch('name')
        AssessmentReleaseNames.strict?(name.delete_prefix('v')) && keys.include?(AssessmentReleaseIdentity.version_key(name))
      end
      groups = AssessmentReleaseIdentity.tag_groups(tags)
      inventory_sha = Digest::SHA256.hexdigest(raw)
      publications = versions.zip(commits).map do |value, expected|
        tag = 'v' + value
        record = http.get("https://api.github.com/repos/#{repository}/releases/tags/#{CGI.escape(tag)}")
        unless record['tag_name'] == tag && record['body'].is_a?(String) && !record['body'].strip.empty?
          raise Failure, 'Kotlin rehearsal publication or notes missing'
        end
        publication = AssessmentReleaseIdentity.publication(record, repository, now: now)
        source = AssessmentReleaseIdentity.bind(repository, value, tag, publication, groups, inventory_sha)
        AssessmentReleaseIdentity.validate!(source, repository, tag)
        raise Failure, 'Kotlin rehearsal upstream tag differs from the retained commit' unless source['expected_object_sha'] == expected

        { 'version' => value, 'tag' => tag, 'published_at' => publication['published_at'], 'url' => publication['url'],
          'channel' => record['prerelease'] ? 'prerelease' : 'stable', 'publication' => publication, 'source_identity' => source,
          'notes_sha256' => Digest::SHA256.hexdigest(record['body']), 'gaps' => [] }
      end
      before, after = publications
      gaps = []
      listings = AssessmentKotlinListings.new(repository, { 'complete' => false, 'tags' => publications.map { |row| row.fetch('tag') } })
      AssessmentKotlinListings::COORDINATES.each do |coordinate|
        reference = maven_reference(coordinate)
        listed, total, = maven_versions(http, reference)
        listings.capture(reference, listed.select { |value| versions.include?(value) }, reason: total > MAX_MAVEN_VERSIONS ? 'maven_version_count_limit' : nil)
      rescue Failure => error
        gaps << error.message
        listings.capture(reference, [], reason: error.message)
      end
      tuple = listings.apply({ candidate => after }, baseline, gaps)
      { 'state' => gaps.empty? && after.fetch('gaps').empty? ? 'collected' : 'incomplete', 'repository' => repository, 'baseline' => baseline,
        'baseline_tag' => before.fetch('tag'), 'baseline_published_at' => before.fetch('published_at'), 'baseline_publication' => before.fetch('publication'),
        'baseline_source_identity' => before.fetch('source_identity'), 'releases' => [after], 'gaps' => gaps.uniq,
        'kotlin_tuple_publication' => tuple, 'scope' => 'exact_retained_kotlin_pair', 'tag_advertisement_sha256' => inventory_sha }
    rescue Failure, KeyError, TypeError, ArgumentError => error
      { 'state' => 'incomplete', 'repository' => repository, 'baseline' => baseline, 'releases' => [], 'gaps' => [error.message] }
    end

    def kotlin_publication_coverage(catalog, candidate, age_cutoff:)
      upper = Gem::Version.new(candidate.fetch('version').downcase)
      blocking = catalog.fetch('releases').filter_map do |release|
        gaps = release.fetch('gaps')
        next if gaps.empty?
        in_interval = Gem::Version.new(release.fetch('version').downcase) <= upper
        next if !in_interval && kotlin_age_deferred?(release, age_cutoff)

        release.slice('version', 'tag', 'gaps').merge('scope' => in_interval ? 'selected_interval' : 'newer_release_eligibility')
      end
      # Acquisition and baseline gaps have no candidate-relative ordering.
      gaps = (catalog.fetch('gaps') + blocking.flat_map { |release| release.fetch('gaps') }).uniq
      { 'state' => gaps.empty? ? 'complete' : 'incomplete', 'baseline' => catalog.fetch('baseline'),
        'candidate' => candidate.fetch('version'), 'blocking_releases' => blocking, 'gaps' => gaps }
    end

    def maven_reference(spec)
      coordinate = spec.is_a?(Hash) ? spec.fetch('coordinate') : spec
      group, artifact = coordinate.split(':', 2)
      root = (spec.is_a?(Hash) ? spec.fetch('registry') : ENV.fetch('KOTLIN_DEFAULT_MAVEN_CENTRAL_URL', 'https://repo.maven.apache.org/maven2')).delete_suffix('/')
      { 'coordinate' => coordinate, 'url' => root + '/' + group.tr('.', '/') + '/' + artifact + '/maven-metadata.xml' }
    end

    def maven_versions(http, reference, **bounds)
      group, artifact = reference.fetch('coordinate').split(':', 2)
      body = http.get(reference.fetch('url'), json: false, **bounds)
      raise Failure, 'malformed_maven_metadata' unless body.is_a?(String)
      raise Failure, 'provider_response_size' if bounds[:max_bytes] && body.bytesize > bounds[:max_bytes]
      raise Failure, 'unsafe_maven_metadata_document' if body.match?(/<!DOCTYPE|<!ENTITY/i)
      document = REXML::Document.new(body)
      unless document.get_elements('metadata/groupId').map(&:text) == [group] && document.get_elements('metadata/artifactId').map(&:text) == [artifact]
        raise Failure, 'maven_metadata_coordinate_mismatch'
      end
      lists = document.get_elements('metadata/versioning/versions')
      raise Failure, 'malformed_maven_metadata' unless lists.size == 1
      versions = lists.first.get_elements('version').map(&:text)
      raise Failure, 'missing_maven_versions' if versions.empty? || versions.any? { |text| text.nil? || text.strip.empty? }
      [versions.take(MAX_MAVEN_VERSIONS), versions.size, Digest::SHA256.hexdigest(body)]
    end

    def interval(http, repository, baseline, release, baseline_identity: nil, git_fallback: nil)
      identity = AssessmentReleaseIdentity.pair!(baseline_identity, release['source_identity'], repository, baseline, release['tag'])
      raise Failure, 'release_source_binding_invalid' unless release['version'] == release.dig('source_identity', 'version') &&
        release.dig('publication', 'record_sha256') == release.dig('source_identity', 'publication_sha256')
      before = commit(http, repository, baseline)
      raise Failure, 'baseline_source_tag_identity_mismatch' unless before == baseline_identity['expected_object_sha']
      after = commit(http, repository, release.fetch('tag'))
      raise Failure, 'candidate_source_tag_identity_mismatch' unless after == release.dig('source_identity', 'expected_object_sha')
      identity['state'] = 'verified_against_advertisement'
      data = http.get("https://api.github.com/repos/#{repository}/compare/#{before}...#{after}")
      files = data.fetch('files')
      raise Failure, 'invalid_source_interval' unless files.is_a?(Array) && files.all? { |f| f.is_a?(Hash) && f['filename'].is_a?(String) }
      gaps = []
      gaps << 'source_interval_file_limit' if files.size >= 300
      gaps << 'source_interval_diverged' unless %w[ahead identical].include?(data['status']) && data.dig('base_commit', 'sha') == before && data.dig('merge_base_commit', 'sha') == before
      # This request has no pagination parameters. GitHub documents its last
      # returned commit as the comparison's most recent, even at the 250 limit.
      # There is no head_commit field; ambiguous ordering falls back to Git.
      commits = data['commits']; total = data['total_commits']
      commit_summary = total.is_a?(Integer) && total >= 0 && commits.is_a?(Array) && commits.size == [total, 250].min &&
        commits.all? { |row| row.is_a?(Hash) && row['sha'].is_a?(String) && row['sha'].match?(AssessmentReleaseIdentity::SHA) } &&
        commits.map { |row| row['sha'] }.uniq.size == commits.size
      head_matches = commit_summary && (data['status'] == 'identical' ? before == after && total.zero? && files.empty? :
        data['status'] == 'ahead' && total.positive? && commits.last['sha'] == after)
      gaps << 'source_interval_head_mismatch' unless head_matches
      gaps << 'source_interval_patch_missing' if files.any? { |f| !f['patch'].is_a?(String) }
      # These formats need whole endpoint files even when all diff hunks fit in
      # the compare response. The same bounded Git transport owns that evidence.
      gaps << 'source_format_endpoint_text_required' if files.any? { |f| AssessmentSourceFormats.needs_content?(f['filename']) }
      if !gaps.empty? && git_fallback
        result = git_fallback.call(repository, before, after, seconds: [http.remaining_seconds, 120].min)
        result['source_identity'] = identity
        raise Failure, 'source_interval_fallback_identity_mismatch' if result['state'] == 'collected' &&
          (result['baseline_commit'] != before || result['candidate_commit'] != after)
        result['api_fallback_reasons'] = gaps
        if result['state'] != 'collected'
          result['files'] = files if result['files'].empty?
          result['gaps'] = (gaps + result['gaps']).uniq
        end
        return result
      end
      { 'state' => gaps.empty? ? 'collected' : 'incomplete', 'baseline_commit' => before, 'candidate_commit' => after,
        'source_identity' => identity, 'files' => files, 'gaps' => gaps }
    rescue Failure, KeyError, TypeError => error
      { 'state' => 'incomplete', 'source_identity' => identity, 'files' => [], 'gaps' => [error.message] }
    end
  end

  module AssessmentImpact
    MAX_FORMAT_BYTES = 16 * 1024 * 1024
    DECLARATION = /\b(?:fun|func|class|struct|interface|protocol|enum|typealias|object|val|var)\s+([A-Za-z_][A-Za-z0-9_]*)/
    EFFECT = /\b(?:async|await|suspend|cancel|cancellation|CoroutineScope|Flow|Task|MainActor|nonisolated|Sendable|preconcurrency|withContext|Dispatchers|Clock|Timer)\b/i
    module_function

    def analyze(root, source, name, interval)
      changed = interval.fetch('files')
      format_bytes = 0
      # This model extracts explicit API/configuration/effect changes and their
      # actual consumers. It does not infer semantic equivalence or retirement.
      facts = changed.map do |file|
        path = file.fetch('filename')
        patch = file['patch'].is_a?(String) ? file['patch'] : ''
        lines = patch.lines
        removed = lines.grep(/\A-(?!-)/).map { |line| line[1..] }.join
        added = lines.grep(/\A\+(?!\+)/).map { |line| line[1..] }.join
        before = removed.scan(DECLARATION).flatten.uniq
        after = added.scan(DECLARATION).flatten.uniq
        format = AssessmentSourceFormats.format(path)
        analysis = nil
        if format
          if format_bytes <= MAX_FORMAT_BYTES
            analysis = AssessmentSourceFormats.analyze(file)
            format_bytes += JSON.generate(analysis).bytesize
          end
          if format_bytes > MAX_FORMAT_BYTES
            # No partial structural credit after the shared output allowance.
            analysis = { 'state' => 'incomplete', 'format' => format, 'gaps' => ['source_format_analysis_byte_limit'],
              'symbols' => [], 'qualified_names' => [], 'structural_change' => false }
          end
        end
        kind = if format == 'space_codeowners'
                 'upstream_review_configuration'
               elsif format == 'java_service_provider'
                 'service_registration'
               elsif format == 'protobuf_schema'
                 'protobuf_schema'
               elsif format
                 'binary_api_dump'
               elsif path.match?(/\.(?:png|jpe?g|gif|svg|webp|ico|woff2?|pdf)\z/i)
                 'package_or_documentation_resource'
               elsif path.match?(%r{(?:^|/)(?:tests?|test-integration|__tests__)/}i) || path.match?(/Tests?\.(?:swift|kt|java)\z/)
                 'test'
               elsif path.match?(/\.(?:md|rst|adoc|txt)\z/i) || path.match?(%r{(?:^|/)(?:LICENSE|NOTICE)(?:[-.]|$)}) ||
                     path.match?(%r{(?:^|/)[^/]+\.docc/(?:[^/]+/)*[^/]+\.tutorial\z})
                 'documentation'
               elsif path.match?(/\.(?:swift|kt|java|c|cpp|h|m|mm)\z/) && !path.end_with?('Package.swift')
                 'runtime_source'
               elsif path.match?(/(?:Package\.swift|\.(?:yaml|yml|json|toml|xml|properties|kts|gradle|sh|rb|bat|resolved|pbxproj|xcscheme|xctestplan|xcconfig|plist|podspec|lock))\z/) || path.start_with?('.github/') || %w[Makefile .editorconfig .gitattributes .gitignore .gitmodules].include?(File.basename(path)) ||
                     path.match?(%r{\.xcworkspace/(?:contents\.xcworkspacedata|xcshareddata/WorkspaceSettings\.xcsettings)\z})
                 'build_or_dependency_configuration'
               else
                 'unsupported_change_format'
               end
        fact = { 'path' => path, 'kind' => kind, 'status' => file['status'],
          'removed_declarations' => before - after, 'added_declarations' => after - before,
          'modified_declarations' => before & after,
          'effect_changes' => (removed + added).scan(EFFECT).map(&:downcase).uniq.sort,
          'patch_sha256' => Digest::SHA256.hexdigest(patch) }
        if analysis
          fact['format_analysis'] = analysis
          fact['effect_changes'] = [] if format == 'space_codeowners'
          # Simple names do not identify overload removals. The full signature
          # records below preserve them without claiming the whole name vanished.
          old = analysis.fetch('baseline_symbols', [])
          current = analysis.fetch('candidate_symbols', [])
          fact['removed_declarations'] = old - current
          fact['added_declarations'] = current - old
          fact['modified_declarations'] = analysis.fetch('symbols') & old & current
        end
        fact
      end
      tokens = facts.flat_map { |f| f.values_at('removed_declarations', 'added_declarations', 'modified_declarations').flatten }.uniq
      tokens += facts.flat_map { |fact| fact.dig('format_analysis', 'symbols') || [] }
      # Type-only matching misses lowercase functions; include all changed API
      # declarations, then type references for implementation-only changes.
      tokens += changed.reject { |file| AssessmentSourceFormats.format(file['filename']) }.flat_map { |f| (f['patch'].is_a?(String) ? f['patch'] : '').scan(/\b[A-Z][A-Za-z0-9_]{4,79}\b/) }
      tokens = tokens.uniq.sort
      gaps = interval.fetch('gaps', []).dup
      paths = source.files.keys.select do |path|
        path.match?(%r{\A(?:shared-[^/]+|android-app|ios-app|tools/swift-export)/}) && path.match?(/\.(?:kt|kts|java|swift|yaml|json)\z/)
      end
      actual_text = paths.to_h { |path| [path, File.read(File.join(root, path))] }
      actual_symbols = actual_text.transform_values { |text| text.scan(/\b[A-Za-z_][A-Za-z0-9_]*\b/).uniq }
      qualified_targets = facts.flat_map { |fact| fact.dig('format_analysis', 'qualified_names') || [] }.to_h { |value| [value, true] }
      # Scan authored text once, then intersect full qualified prefixes. This
      # also recognizes Foo.class and Foo.method() without a generic-name match.
      qualified_references = actual_text.transform_values do |text|
        matches = []
        unless qualified_targets.empty?
          text.tr('$', '.').scan(/(?<![A-Za-z0-9_$.])[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)+/).each do |reference|
            parts = reference.split('.')
            if parts.size > 64
              gaps << 'source_qualified_reference_limit'; next
            end
            prefix = parts.shift
            parts.each do |part|
              prefix += '.' + part
              matches << prefix if qualified_targets[prefix]
            end
          end
        end
        matches.uniq
      end
      qualified_names = qualified_references.values.flatten.uniq.sort
      gaps << 'source_qualified_symbol_limit' if qualified_names.size > 1000
      qualified_names = qualified_names.take(1000)
      # Bound relevant matches after intersecting actual consumers. Alphabetical
      # truncation of upstream-only symbols can hide the app's only real caller.
      tokens &= actual_symbols.values.flatten.uniq
      gaps << 'source_symbol_limit' if tokens.size > 1000
      tokens = tokens.take(1000)
      mappings = paths.filter_map do |path|
        matched = tokens & actual_symbols.fetch(path)
        next if matched.empty?
        { 'path' => path, 'symbols' => matched, 'sha256' => source.files.fetch(path).fetch('sha256') }
      end
      consumed = mappings.flat_map { |m| m['symbols'] }.uniq
      findings = facts.filter_map do |fact|
        if (analysis = fact['format_analysis'])
          gaps.concat(analysis['gaps'])
          names = analysis.fetch('qualified_names')
          fact['qualified_source_matches'] = qualified_references.filter_map do |path, references|
            # A nested binary name is matched as its full qualified source form,
            # never by the generic final segment (for example, Factory) alone.
            matches = names & references & qualified_names
            next if matches.empty?
            { 'path' => path, 'names' => matches, 'sha256' => source.files.fetch(path).fetch('sha256') }
          end
          next unless analysis['state'] == 'complete' && analysis['structural_change']
          if fact['kind'] == 'upstream_review_configuration'
            # Reviewer declarations describe upstream merge routing. Their names
            # are neither Mobi API consumers nor selected runtime/artifact owners.
            next { 'upstream_path' => fact['path'], 'risk' => 'upstream_review_metadata_changed',
              'consumed_removed_symbols' => [], 'effect_changes' => [], 'qualification' => [],
              'runtime_ownership_proven' => false, 'pattern_matching' => 'not_evaluated',
              'interpretation' => analysis.fetch('interpretation'), 'policy_validity' => analysis.fetch('policy_validity'),
              'effective_routing' => analysis.fetch('effective_routing'), 'ownerless_semantics' => analysis.fetch('ownerless_semantics') }
          elsif fact['kind'] == 'service_registration'
            gaps << 'service_provider_owner_unproven'
            risk = 'service_provider_configuration_changed'
            removed_consumed = []
          elsif fact['kind'] == 'protobuf_schema'
            gaps << 'protobuf_generated_owner_unproven'
            risk = 'protobuf_schema_changed'
            removed_consumed = []
          else
            removed_consumed = analysis.fetch('removed_signatures').flat_map { |entry| AssessmentSourceFormats.entry_symbols(entry) } & consumed
            risk = removed_consumed.empty? ? 'public_binary_api_change' : 'possible_consumed_binary_api_removed_or_changed'
          end
          next { 'upstream_path' => fact['path'], 'risk' => risk, 'consumed_removed_symbols' => removed_consumed,
            'effect_changes' => fact['effect_changes'], 'qualification' => %w[android-test ios-test android-build-debug ios-build-debug] }
        end
        next unless fact['kind'] == 'runtime_source' || fact['kind'] == 'build_or_dependency_configuration'
        removed_consumed = fact['removed_declarations'] & consumed
        { 'upstream_path' => fact['path'],
          'risk' => removed_consumed.empty? ? 'behavior_or_integration_change' : 'possible_consumed_api_removed_or_renamed',
          'consumed_removed_symbols' => removed_consumed, 'effect_changes' => fact['effect_changes'],
          'qualification' => %w[android-test ios-test android-build-debug ios-build-debug] }
      end
      gaps << 'unsupported_source_change_format' if facts.any? { |f| f['kind'] == 'unsupported_change_format' }
      gaps << 'missing_source_patch' if changed.any? { |f| !f['patch'].is_a?(String) && f['binary'] != true }
      gaps << 'opaque_runtime_binary_change' if changed.any? { |f| f['binary'] && f['filename'].match?(/\.(?:jar|klib|a|dylib)\z/) }
      gaps << 'source_interval_incomplete' unless interval['state'] == 'collected'
      registry = JSON.parse(File.read(File.join(root, InteropWorkarounds::REGISTRY)))
      workarounds = registry.fetch('entries').select { |entry| entry.fetch('recheck_on').include?(name) }.map do |entry|
        entry.slice('id', 'disposition', 'replacement', 'retirement_checks', 'paths')
      end
      { 'state' => gaps.empty? ? 'complete' : 'incomplete', 'model' => 'declaration_effect_configuration_usage_v2',
        'changed_files' => facts, 'actual_source_matches' => mappings, 'findings' => findings, 'workarounds' => workarounds,
        'semantic_equivalence' => 'not_claimed', 'retirement_authorized' => false,
        'limitations' => %w[private_behavior_beyond_selected_native_tests unexercised_platform_behavior symbol_owner_resolution_not_proven no_retirement_proof], 'gaps' => gaps.uniq }
    end
  end

  module AssessmentDecision
    REQUIRED = %w[upstream impact constraints qualification security cleanup evidence].freeze
    module_function

    def next_slices(row)
      stages = row.fetch('stages')
      slices = []
      baseline = stages.dig('qualification', 'baseline')
      if baseline && baseline != 'passed'
        failed = baseline == 'failed'
        slices << { 'action' => failed ? 'repair_adopted_baseline_before_comparison' : 'repair_baseline_qualification_prerequisites',
          'code' => failed ? ['scripts/ci/run_job.sh'] : ['scripts/maintenance/assessment_check.rb', 'scripts/dev/test_contracts.rb'], 'candidate_regression_established' => false }
      end
      if stages.dig('upstream', 'state') == 'incomplete'
        slices << { 'action' => 'extend_bounded_official_evidence_acquisition', 'code' => ['scripts/maintenance/lib/release_assessment.rb', 'scripts/maintenance/lib/assessment_authorities.rb'], 'gaps' => stages['upstream']['gaps'] }
      end
      if stages.dig('impact', 'state') == 'incomplete'
        paths = stages['impact'].fetch('changed_files', []).select { |file| file['kind'] == 'unsupported_change_format' }.map { |file| file['path'] }
        slices << { 'action' => 'extend_supported_source_analysis', 'code' => ['scripts/maintenance/lib/release_assessment.rb'], 'unsupported_upstream_paths' => paths.take(10) }
      end
      if stages.dig('security', 'state') == 'incomplete'
        slices << { 'action' => 'establish_missing_selected_input_provenance_and_provider_coverage',
          'code' => ['scripts/maintenance/assessment_provenance.py', 'scripts/maintenance/lib/build_inputs.rb', 'scripts/maintenance/lib/assessment_security.rb'], 'gaps' => stages['security']['gaps'] }
      end
      slices
    end

    def evaluate(stages, age_eligible:, source_verified:, channel: 'stable')
      require_relative 'assessment_exposure'
      gaps = REQUIRED.filter_map { |key| key unless stages.dig(key, 'state') == 'complete' }
      gaps << 'source_drift' unless source_verified
      baseline = stages.dig('qualification', 'baseline')
      if baseline && baseline != 'passed'
        recommendation = 'incomplete'; reason = 'baseline_inconclusive'
      elsif stages.dig('qualification', 'candidate') == 'failed' && stages.dig('qualification', 'baseline') == 'passed'
        recommendation = 'reject'; reason = 'candidate_qualification_failed'
      elsif !gaps.empty?
        recommendation = 'incomplete'; reason = 'required_evidence_missing'
      elsif !age_eligible
        recommendation = 'defer'; reason = 'release_age_blocked'
      elsif channel != 'stable'
        recommendation = 'defer'; reason = 'prerelease_adoption_requires_decision'
      elsif AssessmentExposure.blocking?(stages['security'])
        recommendation = 'defer'; reason = 'security_decision_required'
      else
        recommendation = 'adopt'; reason = 'exact_packet_ready_for_human_approval'
      end
      { 'recommendation' => recommendation, 'reason' => reason, 'missing_stages' => gaps,
        'adoption_authorized' => false, 'pr_creation_authorized' => false, 'retirement_authorized' => false }
    end
  end
end
