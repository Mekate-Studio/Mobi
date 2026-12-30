# frozen_string_literal: true

require 'uri'
require 'digest'

module Maintenance
  # GitHub's attestation API can return a short-lived URL for its bundle.
  module AssessmentAttestationDelivery
    HOST = 'tmaproduction.blob.core.windows.net'
    PATH = %r{\A/attestations/([1-9][0-9]{0,15})/[0-9]{4}/[0-9]{2}/[0-9]{2}/[0-9]{1,24}\.json\.sn\z}
    MAX_BYTES = 256 * 1024
    module_function

    def request(url, repository_id)
      raise Failure, 'attestation_delivery_location_unbound' unless url.is_a?(String) && url.bytesize <= 4096

      uri = URI(url)
      unless uri.is_a?(URI::HTTPS) && uri.host == HOST && uri.port == 443 && !uri.userinfo && !uri.fragment &&
             uri.path[PATH, 1] == repository_id.to_s &&
             uri.query&.match?(/\A[A-Za-z0-9%&=+_.~:\/-]+\z/) && URI.decode_www_form(uri.query).count { |key, value| key == 'sig' && !value.empty? } == 1
        raise Failure, 'attestation_delivery_location_unbound'
      end

      # The receipt binds the request without exposing the signed query.
      [uri.dup.tap { |public_uri| public_uri.query = nil }.to_s, { 'signed_url_sha256' => Digest::SHA256.hexdigest(url) }]
    rescue ArgumentError, URI::InvalidURIError
      raise Failure, 'attestation_delivery_location_unbound'
    end
  end
end
