# frozen_string_literal: true

require_relative 'assessment_release_identity'
require 'uri'

module Maintenance
  module AssessmentKotlinBuildRecords
    HOST = 'teamcity.jetbrains.com'
    PATH = '/guestAuth/app/rest/builds'
    CONFIGURATION = 'Kotlin_KotlinPublic_CompilerDistAndMavenArtifacts'
    PROJECT = 'Kotlin_KotlinPublic_Builds'
    DEV_BUILD = /\A\d+\.\d+\.\d+-dev-\d+\z/
    SEARCH_LIMIT = 5000
    ROW_LIMIT = 2
    FIELDS = 'count,nextHref,build(id,number,status,state,personal,buildType(id,projectId),revisions(count,revision(version,vcs-root-instance(id,vcs-root-id,vcsName))))'
    module_function

    def eligible?(version)
      AssessmentReleaseNames.strict?(version) && DEV_BUILD.match?(version)
    end

    def query(version)
      raise Failure, 'kotlin_ci_build_number_invalid' unless eligible?(version)
      locator = "buildType:(id:#{CONFIGURATION}),number:#{version},branch:(default:any),defaultFilter:false,lookupLimit:#{SEARCH_LIMIT},count:#{ROW_LIMIT}"
      URI.encode_www_form('locator' => locator, 'fields' => FIELDS)
    end

    def url(version)
      "https://#{HOST}#{PATH}?#{query(version)}"
    end

    def valid_request?(uri)
      return false unless uri.host == HOST && uri.path == PATH && uri.query && uri.query.bytesize <= 1024
      fields = URI.decode_www_form(uri.query).to_h
      version = fields['locator'].to_s[/,number:([^,]+),/, 1]
      eligible?(version) && uri.query == query(version)
    rescue ArgumentError
      false
    end

    def checkout(body, version, target)
      page = JSON.parse(body)
      unless page.is_a?(Hash) && page['count'].is_a?(Integer) && page['build'].is_a?(Array) && page['count'] == page['build'].size
        raise Failure, 'kotlin_ci_build_response_invalid'
      end
      raise Failure, 'kotlin_ci_build_lookup_truncated' if page['nextHref']
      raise Failure, 'kotlin_ci_build_not_observed' if page['count'].zero?
      raise Failure, 'kotlin_ci_build_ambiguous' if page['count'] != 1

      build = page['build'].first
      unless build.is_a?(Hash) && build['id'].is_a?(Integer) && build['id'].positive? && build['number'] == version &&
          build['state'] == 'finished' && build['status'] == 'SUCCESS' && build['personal'] == false &&
          build['buildType'] == { 'id' => CONFIGURATION, 'projectId' => PROJECT }
        raise Failure, 'kotlin_ci_build_record_unproven'
      end

      revisions = build['revisions']
      unless revisions.is_a?(Hash) && revisions['count'] == 1 && revisions['revision'].is_a?(Array) &&
          revisions['revision'].size == 1 && revisions['revision'].first.is_a?(Hash)
        raise Failure, 'kotlin_ci_checkout_ambiguous'
      end
      revision = revisions['revision'].first
      root = revision['vcs-root-instance']
      unless root.is_a?(Hash) && root['vcsName'] == 'jetbrains.git' && root['id'].to_s.match?(/\A[0-9]{1,20}\z/) &&
          root['vcs-root-id'].is_a?(String) && root['vcs-root-id'].match?(/\A[A-Za-z0-9_.-]{1,128}\z/)
        raise Failure, 'kotlin_ci_checkout_unproven'
      end
      unless revision['version'].is_a?(String) && revision['version'].match?(AssessmentReleaseIdentity::SHA) && revision['version'] == target
        raise Failure, 'kotlin_ci_checkout_revision_mismatch'
      end

      { 'state' => 'checkout_revision_corroborated', 'build_id' => build['id'], 'configuration' => CONFIGURATION,
        'revision' => target, 'vcs_root_id' => root['vcs-root-id'], 'authority' => 'public_ci_checkout_and_resolved_tag_only' }
    rescue JSON::ParserError
      raise Failure, 'kotlin_ci_build_response_invalid'
    end
  end
end
