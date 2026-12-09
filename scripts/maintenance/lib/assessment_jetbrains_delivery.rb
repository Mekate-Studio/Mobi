# frozen_string_literal: true

require 'uri'

module Maintenance
  module AssessmentJetBrainsDelivery
    HOST = 'db2uklzeiyqq6.cloudfront.net'
    module_function

    def signed_target(path, headers, failure:)
      locations = headers.lines.filter_map { |line| line[/\ALocation:[ \t]*([^\r\n]+)\r?\n?\z/i, 1] }
      raise Failure, failure unless path && locations.size == 1

      target = URI(locations.first)
      unless target.is_a?(URI::HTTPS) && target.host == HOST && target.port == 443 && !target.userinfo && !target.fragment &&
          target.path == path && target.query&.bytesize.to_i.between?(1, 2048) &&
          target.query.match?(/\A[A-Za-z0-9._~%&=+-]+\z/)
        raise Failure, failure
      end
      pairs = URI.decode_www_form(target.query)
      keys = pairs.map(&:first).sort
      unless [%w[Expires Key-Pair-Id Signature], %w[Expires Key-Pair-Id Signature v]].include?(keys) && pairs.all? { |_, value| !value.empty? }
        raise Failure, failure
      end
      target
    rescue URI::InvalidURIError, ArgumentError
      raise Failure, failure
    end
  end
end
