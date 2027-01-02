# frozen_string_literal: true

require 'base64'
require_relative '../../ci/delegated_kotlin'
require_relative 'assessment_packet'

module Maintenance
  module AssessmentEmbeddedPublisher
    TOOL_DIRECTORY = 'embedded-publisher-tools'
    VERIFIER = File.expand_path('../MobiPublisherSignature.java', __dir__)
    PACKAGING = File.expand_path('../assessment_embedded_classes.py', __dir__)
    CURL = '/usr/bin/curl'
    OPENPGP_KEY = %r{\Ahttps://keys\.openpgp\.org/vks/v1/by-fingerprint/[A-F0-9]{40}\z}
    UBUNTU_KEY = %r{\Ahttps://keyserver\.ubuntu\.com/pks/lookup\?op=get&search=0x[A-F0-9]{40}\z}
    NETTY = %r{\Ahttps://(?:repo\.maven\.apache\.org|maven-central\.storage-download\.googleapis\.com)/maven2/io/netty/netty-common/([0-9A-Za-z_.+-]+)/netty-common-\1\.jar\z}
    NETTY_MEMBER = 'META-INF/maven/io.netty/netty-common/pom.xml'
    BYTE_BUDDY_SIGNER = 'A7892505CF1A58076453E52D7999BEFBA1039E8B'
    BYTE_BUDDY_KEYS = 'https://api.github.com/users/raphw/gpg_keys'
    SIGNATURE_BYTES = 4096
    KEY_BYTES = 32 * 1024
    DIRECTORY_BYTES = 64 * 1024
    MEMBER_BYTES = 16 * 1024
    GRADLE_JARS = {
      'bcpg-jdk18on-1.85.jar' => '39426367dc247dfaae9b1253457a39298b6b9a6c28a39b908bca829e315323dd',
      'bcprov-jdk18on-1.85.jar' => '20af26bf6060bb8005cc2389916812c1e0e998dc48d2ced7131b89461b54cff7',
      'bcutil-jdk18on-1.85.jar' => '590f55ed5d68529239898a4a5c4f730b6e37f45d1cfa3fbe51f8485abe32c42d'
    }.freeze
    module_function

    def capture_tools(cache, control)
      archive = File.join(cache, 'download.cache', DelegatedKotlin::CACHE_KEY)
      return unless File.file?(archive) && !File.symlink?(archive)

      DelegatedKotlin.verify!(archive)
      folder = File.join(control, TOOL_DIRECTORY)
      staging = Dir.mktmpdir('embedded-publisher-tools-', control)
      begin
        GRADLE_JARS.each do |name, sha|
          member = "gradle-#{DelegatedKotlin::VERSION}/lib/plugins/#{name}"
          bytes, _, status = Open3.capture3('/usr/bin/unzip', '-p', archive, member, binmode: true)
          raise Failure, 'embedded_signature_verifier_bytes_changed' unless status.success? && Digest::SHA256.hexdigest(bytes) == sha

          File.binwrite(File.join(staging, name), bytes)
        end
        raise Failure, 'embedded_signature_verifier_already_exists' if File.exist?(folder) || File.symlink?(folder)

        File.rename(staging, folder)
      ensure
        FileUtils.remove_entry_secure(staging) if File.directory?(staging)
      end
      GRADLE_JARS
    rescue RuntimeError, SystemCallError
      nil
    end

    def retain_body(directory, bytes, original)
      sha = original.fetch('sha256')
      unless File.realpath(directory) == directory && AssessmentPacket::SHA.match?(sha) &&
             [Digest::SHA256.hexdigest(bytes), bytes.bytesize] == original.values_at('sha256', 'bytes')
        raise Failure, 'Embedded publisher retained body identity changed'
      end

      path = File.join(directory, sha + '.body')
      if File.exist?(path) || File.symlink?(path)
        AssessmentPacket.reference!(path, sha)
      else
        Tempfile.create(['embedded-publisher-', '.partial'], directory, binmode: true) do |staging|
          staging.write(bytes)
          staging.flush
          File.rename(staging.path, path)
        end
      end
      path
    rescue SystemCallError
      raise Failure, 'Embedded publisher retained body unavailable'
    end

    def signature_command(context)
      folder, java_home = context.values_at('publisher_tools', 'java_home')
      return unless folder && java_home && File.directory?(folder) && File.realpath(folder) == folder

      java = File.join(java_home, 'bin/java')
      return unless File.executable?(java)

      jars = GRADLE_JARS.map do |name, sha|
        path = File.join(folder, name)
        AssessmentPacket.reference!(path, sha)
        path
      end
      [java, '--class-path', jars.join(File::PATH_SEPARATOR), VERIFIER]
    end

    def direct_receipt(http, url, body, now, max_age)
      identity = [Digest::SHA256.hexdigest(body), body.bytesize]
      accept = URI(url).host == 'api.github.com' ? 'application/vnd.github+json' : '*/*'
      receipt = http.receipts.reverse.find do |row|
        row.values_at('url', 'sha256', 'bytes', 'transport', 'request_sha256', 'request_accept', 'redirect') ==
          [url, *identity, 'https', Maintenance.digest(nil), accept, nil] &&
          row['transport_sha256'] == Maintenance.file_sha(CURL) && (now - Time.iso8601(row.fetch('retrieved_at'))).between?(0, max_age)
      end
      raise Failure, 'embedded_publisher_evidence_receipt_missing' unless receipt

      receipt
    end

    def evidence_time(http)
      http.respond_to?(:evidence_time) ? http.evidence_time : Time.now.utc
    end

    def response(http, url, bytes, max_age)
      if http.respond_to?(:failures) && http.receipts.none? { |receipt| receipt['url'] == url }
        missing = http.failures.reverse.find do |failure|
          failure.values_at('url_sha256', 'request_sha256', 'retry_after') ==
            [Digest::SHA256.hexdigest(url), Maintenance.digest(nil), nil] &&
            %w[provider_http_404 provider_http_410].include?(failure['reason']) &&
            (evidence_time(http) - Time.iso8601(failure.fetch('retrieved_at'))).between?(0, max_age)
        end
        raise Failure, missing.fetch('reason') if missing
      end

      http.get(url, json: false, max_bytes: bytes)
    end

    def key_routes(url, fingerprint)
      routes = ["https://keys.openpgp.org/vks/v1/by-fingerprint/#{fingerprint}",
        "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x#{fingerprint}"]
      byte_buddy = url.match?(%r{/net/bytebuddy/byte-buddy(?:-dep)?/})
      byte_buddy && fingerprint == BYTE_BUDDY_SIGNER ? [BYTE_BUDDY_KEYS, *routes] : routes
    end

    def public_key(http, url, key_id, fingerprint, max_age, key_url: nil)
      routes = key_routes(url, fingerprint)
      if key_url
        raise Failure, 'Embedded publisher signer key route changed' unless routes.include?(key_url)

        routes = [key_url]
      end
      routes.each do |route|
        body = response(http, route, KEY_BYTES, max_age)
        receipt = direct_receipt(http, route, body, evidence_time(http), max_age)
        if route == BYTE_BUDDY_KEYS
          owner = JSON.parse(body).find do |entry|
            entry['revoked'] == false && Array(entry['subkeys']).any? { |key| key['revoked'] == false && key['key_id'] == key_id }
          end
          next unless owner

          body = owner.fetch('raw_key')
        end
        return [body, receipt]
      rescue Failure => error
        raise unless %w[provider_http_404 provider_http_410].include?(error.message)
      end
      nil
    end

    def signed_body(http, url, retained_body, context, max_age, key_url: nil)
      command = signature_command(context)
      return unless command

      signature_url = url + '.asc'
      bytes = response(http, signature_url, SIGNATURE_BYTES, max_age)
      receipt = direct_receipt(http, signature_url, bytes, evidence_time(http), max_age)
      Dir.mktmpdir('mobi-embedded-signature-') do |dir|
        signature = File.join(dir, 'publisher.asc')
        key_file = File.join(dir, 'key.asc')
        File.binwrite(signature, bytes)
        text, status = Open3.capture2e(*command, signature)
        signature_id = /\A([0-9A-F]{16}) (\d{1,2}) ([0-9A-F]{0,40}) \S+\n\z/.match(text)
        raise Failure, 'embedded_publisher_signature_malformed' unless status.success? && signature_id
        next unless %w[8 9 10].include?(signature_id[2]) && signature_id[3].size == 40

        key, key_receipt = public_key(http, url, signature_id[1], signature_id[3], max_age, key_url: key_url)
        next unless key

        File.binwrite(key_file, key)
        artifact = File.join(dir, 'publisher.jar')
        File.binwrite(artifact, retained_body)
        output, checked = Open3.capture2e(*command, signature, key_file, artifact, signature_id[3])
        unless checked.success? && output.lines.last == "verified\n"
          raise Failure, 'embedded_publisher_signature_invalid'
        end
        { 'authority' => 'published_openpgp_signature', 'signature_receipt_sha256' => Maintenance.digest(receipt),
          'signature_url' => signature_url, 'key_receipt_sha256' => Maintenance.digest(key_receipt),
          'key_url' => key_receipt.fetch('url'), 'issuer_fingerprint' => signature_id[3],
          'signature_hash_algorithm' => signature_id[2].to_i, 'verifier_libraries' => GRADLE_JARS }
      end
    rescue Failure => error
      raise unless %w[provider_http_404 provider_http_410].include?(error.message)
    rescue JSON::ParserError, KeyError, TypeError, SystemCallError
      raise Failure, 'embedded_publisher_signature_evidence_invalid'
    end

    def range_request(offset, length, etag)
      { 'range' => "bytes=#{offset}-#{offset + length - 1}", 'if_match' => etag }
    end

    def range_receipt?(row, url, total, offset, length, etag, now, max_age)
      row.values_at('url', 'offset', 'bytes', 'total_bytes', 'request_sha256', 'transport', 'transport_sha256', 'scope') ==
        [url, offset, length, total, Maintenance.digest(range_request(offset, length, etag)), 'https',
          Maintenance.file_sha(CURL), 'embedded_packaging_range'] &&
        row['etag'].to_s.match?(/\A"[!#-~]{1,128}"\z/) && (!etag || row['etag'] == etag) &&
        (now - Time.iso8601(row.fetch('retrieved_at'))).between?(0, max_age)
    rescue ArgumentError, KeyError, TypeError
      false
    end

    def netty_packaging(http, url, path, identity)
      return unless NETTY.match?(url) && http.respond_to?(:embedded_packaging_range)

      text, status = Open3.capture2e('/usr/bin/python3', '-B', PACKAGING, '--packaging-member', path,
        identity.fetch('sha256'), identity.fetch('bytes').to_s, NETTY_MEMBER)
      raise Failure, 'embedded_publisher_packaging_layout_invalid' unless status.success? && text.bytesize <= 512

      member = JSON.parse(text)
      directory, entry = member.values_at('directory', 'entry')
      raise Failure, 'embedded_publisher_packaging_layout_invalid' unless directory.fetch('length').between?(1, DIRECTORY_BYTES) &&
        entry.fetch('length').between?(1, MEMBER_BYTES) && entry.fetch('offset') + entry.fetch('length') <= directory.fetch('offset') &&
        directory.fetch('offset') + directory.fetch('length') == identity.fetch('bytes')

      etag = nil
      ranges = [[0, 1], directory.values_at('offset', 'length'), entry.values_at('offset', 'length')].map do |offset, length|
        data, receipt = http.embedded_packaging_range(url, identity.fetch('bytes'), offset, length, etag: etag)
        etag ||= receipt.fetch('etag')
        unless data == File.binread(path, length, offset)
          raise Failure, 'embedded_publisher_packaging_bytes_changed'
        end
        Maintenance.digest(receipt)
      end
      { 'authority' => 'published_archive_packaging_member_ranges', 'member' => NETTY_MEMBER,
        'member_sha256' => member.fetch('sha256'), 'range_receipt_sha256' => ranges }
    rescue JSON::ParserError, KeyError, TypeError, SystemCallError
      raise Failure, 'embedded_publisher_packaging_layout_invalid'
    end
  end
end
