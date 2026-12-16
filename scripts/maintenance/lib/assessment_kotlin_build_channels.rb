# frozen_string_literal: true

require_relative 'assessment_kotlin_listings'
require_relative 'assessment_kotlin_build_records'
require_relative 'assessment_kotlin_build_artifact_binding'
require_relative 'assessment_maven_source'
require_relative 'assessment_jetbrains_delivery'

module Maintenance
  module AssessmentKotlinBuildChannels
    ROOT = AssessmentKotlinBuildArtifactBinding::REGISTRY
    REPOSITORY = AssessmentReleaseNames::REPOSITORY
    DEV = AssessmentKotlinTuple::COMPANIONS
    DEV_DELIVERY_ROOT = '/1104134873431408896/maven/492247395649240443'
    MAX_DESCRIPTORS = 3
    DESCRIPTOR_PREFLIGHT_REFUSALS = %w[provider_request_budget provider_total_byte_budget provider_deadline provider_retry_after_active].freeze
    SCOPES = (DEV.map { |artifact| ['dev', artifact].freeze } + [%w[bootstrap kotlin-compiler].freeze]).freeze
    LISTED = AssessmentKotlinListings::LISTED
    UNLISTED = 'not_listed_in_checked_build_channels'
    UNAVAILABLE = AssessmentKotlinListings::UNAVAILABLE
    LIMITS = { 'listings' => SCOPES.size, 'descriptors' => MAX_DESCRIPTORS,
      'provider_reads' => SCOPES.size + (4 + AssessmentKotlinBuildArtifactBinding::READS_PER_BINDING) * MAX_DESCRIPTORS +
        2 * AssessmentKotlinBuildArtifactBinding::READS_PER_BINDING,
      'listing_bytes' => 128 * 1024, 'descriptor_bytes' => 64 * 1024, 'commit_bytes' => 128 * 1024, 'build_record_bytes' => 32 * 1024, 'seconds_per_read' => 10,
      'build_record_rows' => AssessmentKotlinBuildRecords::ROW_LIMIT, 'build_record_lookup_limit' => AssessmentKotlinBuildRecords::SEARCH_LIMIT,
      'ci_artifact_metadata_bytes' => AssessmentKotlinBuildArtifactBinding::METADATA_BYTES, 'ci_artifact_bytes' => AssessmentKotlinBuildArtifactBinding::ARTIFACT_BYTES,
      'swift_export_artifact_attempts' => 1, 'swift_export_artifact_bytes' => AssessmentKotlinBuildArtifactBinding::SWIFT_EXPORT_BYTES,
      'compiler_artifact_attempts' => 1, 'compiler_artifact_bytes' => AssessmentKotlinBuildArtifactBinding::COMPILER_BYTES,
      'compiler_artifact_content_seconds' => AssessmentKotlinBuildArtifactBinding::COMPILER_CONTENT_SECONDS }.freeze
    module_function

    def redirect_match(url)
      registry = ROOT + '/dev'
      return unless url.start_with?(registry + '/')

      path = url.delete_prefix(registry)
      match = %r{\A/org/jetbrains/kotlin/(?<artifact>[a-z-]+)/(?<version>[^/]+)/\k<artifact>-\k<version>\.(?<extension>pom|jar)\z}.match(path)
      return unless match && DEV.include?(match[:artifact]) && AssessmentReleaseNames.strict?(match[:version])
      if match[:extension] == 'jar'
        return unless AssessmentKotlinBuildArtifactBinding::CONTENT_BYTES.key?(match[:artifact]) &&
          AssessmentKotlinBuildRecords.eligible?(match[:version])
      end
      match
    end

    def redirect_path(url)
      match = redirect_match(url)
      DEV_DELIVERY_ROOT + match[0] if match
    end

    def redirect_bytes(url)
      match = redirect_match(url)
      return unless match
      return LIMITS.fetch('descriptor_bytes') if match[:extension] == 'pom'
      AssessmentKotlinBuildArtifactBinding::CONTENT_BYTES.fetch(match[:artifact])
    end

    def redirect_target(url, headers)
      AssessmentJetBrainsDelivery.signed_target(redirect_path(url), headers, failure: 'kotlin_build_descriptor_redirect_scope')
    end

    def version_order(version)
      [Gem::Version.new(version.downcase), version]
    end

    def descriptor_cursor(value)
      value if AssessmentReleaseNames.strict?(value)
    end

    def priority_lead(leads, listings_complete)
      return unless listings_complete && leads.size > MAX_DESCRIPTORS

      binding = AssessmentKotlinBuildArtifactBinding
      leads.find do |row|
        listed = row.fetch('listed_sources')
        AssessmentKotlinBuildRecords.eligible?(row.fetch('version_lead')) &&
          listed.include?(binding::LISTING) && listed.include?(binding::SWIFT_EXPORT_LISTING)
      end
    end

    def descriptor_window(leads, after, limit)
      if after
        boundary = version_order(after)
        # Compare versions so a removed listing cannot strand the cursor.
        start = leads.index { |row| (version_order(row.fetch('version_lead')) <=> boundary).negative? }
        leads = leads.rotate(start) if start
      end
      leads.take(limit)
    end

    def descriptor_progress(after, attempts, listings_complete)
      # A POM with a captured digest has already been acquired. Its Git or
      # CI refusal remains visible without holding the descriptor cursor.
      refused = attempts.index do |attempt|
        DESCRIPTOR_PREFLIGHT_REFUSALS.include?(attempt['reason']) && !attempt.fetch('evidence').first.key?('sha256')
      end
      attempted = attempts.take(refused || attempts.size)
      state = if !listings_complete
                'listing_incomplete'
              elsif refused
                'provider_refused'
              elsif attempts.empty?
                'no_listed_leads'
              else
                'advanced'
              end
      next_after = attempted.last.fetch('version_lead') if listings_complete && !attempted.empty?
      { 'state' => state, 'after' => after, 'next_after' => next_after || after }
    end

    def collect(http, rows, baseline, inventory_sha, descriptor_after: nil, &schedule_compiler)
      sources = SCOPES.map { |scope, artifact| listing(http, scope, artifact) }
      complete = sources.all? { |source, _| source['state'] == 'complete' }
      members = rows.sort_by { |row| row.fetch('name') }.map do |row|
        version = AssessmentReleaseNames.build_version(row.fetch('name'))
        sources_listed = sources.filter_map { |source, index| source['id'] if index.key?(version) }
        state = sources_listed.any? ? LISTED : (complete ? UNLISTED : UNAVAILABLE)
        { 'tag' => row, 'version_lead' => version, 'state' => state, 'listed_sources' => sources_listed }
      end
      counts = members.each_with_object({ LISTED => 0, UNLISTED => 0, UNAVAILABLE => 0 }) { |row, counts| counts[row.fetch('state')] += 1 }
      by_id = sources.to_h { |source, _| [source['id'], source] }
      leads = members.select { |row| row['state'] == LISTED }.sort_by { |row| version_order(row.fetch('version_lead')) }.reverse
      after = descriptor_cursor(descriptor_after)
      priority = [priority_lead(leads, complete)].compact
      window = descriptor_window(leads - priority, after, MAX_DESCRIPTORS - priority.size)
      attempts = (priority + window).map do |row|
        listed = row.fetch('listed_sources')
        attempt = probe(http, row, by_id.fetch(listed.first))
        checkout = attempt['build_record']
        binding = AssessmentKotlinBuildArtifactBinding
        if checkout && checkout['state'] == 'checkout_revision_corroborated' && listed.include?(binding::LISTING)
          attempt['artifact_binding'] = binding.observe(http, row['version_lead'], checkout, by_id.fetch(binding::LISTING))
        end
        attempt
      end
      bind_swift_export(http, attempts, sources)
      bind_compiler(http, attempts.first, sources, &schedule_compiler) unless priority.empty?
      # A repeated priority sample does not advance or hold the rotating
      # window. Compute progress only from the attempts selected by the cursor.
      selection = descriptor_progress(after, attempts.drop(priority.size), complete)
      selection['priority_version'] = priority.first.fetch('version_lead') unless priority.empty?
      { 'repository' => REPOSITORY, 'baseline' => baseline, 'inventory_sha256' => inventory_sha,
        'deriver_sha256' => Maintenance.file_sha(__FILE__), 'descriptor_parser_sha256' => Maintenance.file_sha(File.join(__dir__, 'assessment_maven_source.rb')),
        'build_record_parser_sha256' => Maintenance.file_sha(File.join(__dir__, 'assessment_kotlin_build_records.rb')),
        'artifact_binding_deriver_sha256' => Maintenance.file_sha(File.join(__dir__, 'assessment_kotlin_build_artifact_binding.rb')),
        'limits' => LIMITS, 'authority' => 'exact_build_channel_scopes_only', 'sources' => sources.map(&:first),
        'counts' => counts, 'membership_sha256' => Maintenance.digest(members),
        'examples' => leads.take(AssessmentReleaseNames::MAX_PROOFS), 'descriptor_attempts' => attempts,
        'descriptor_selection' => selection,
        'descriptor_deferred' => leads.size - attempts.size }
    end

    def bind_swift_export(http, attempts, sources)
      binding = AssessmentKotlinBuildArtifactBinding
      source, versions = sources.find { |reference, _| reference['id'] == binding::SWIFT_EXPORT_LISTING }
      attempt = attempts.find do |row|
        row.dig('build_record', 'state') == 'checkout_revision_corroborated' && versions.key?(row['version_lead'])
      end
      return unless attempt

      attempt['swift_export_artifact_binding'] = binding.observe(http, attempt['version_lead'], attempt.fetch('build_record'), source,
        artifact: binding::SWIFT_EXPORT)
    end

    def companion_bytes_matched?(attempt)
      matched = AssessmentKotlinBuildArtifactBinding::MATCHED
      attempt.dig('artifact_binding', 'state') == matched && attempt.dig('swift_export_artifact_binding', 'state') == matched
    end

    def bind_compiler(http, attempt, sources)
      binding = AssessmentKotlinBuildArtifactBinding
      version = attempt.fetch('version_lead')
      source, versions = sources.find { |reference, _| reference['id'] == binding::COMPILER_LISTING }
      # This proof costs two large reads. Use them only when they can
      # complete the exact priority build's three-coordinate byte comparison.
      reason = if !companion_bytes_matched?(attempt)
                 'kotlin_ci_compiler_companions_unproven'
               elsif !versions.key?(version)
                 'kotlin_ci_compiler_dev_listing_unavailable'
               end
      key = binding::COMPILER_PROOF
      proof = { 'state' => 'incomplete', 'version' => version, 'coordinate' => 'org.jetbrains.kotlin:' + binding::COMPILER }
      if reason
        attempt[key] = proof.merge('reason' => reason)
      elsif block_given?
        attempt[key] = proof.merge('reason' => 'kotlin_ci_compiler_deferred_until_selected_evidence')
        yield -> { attempt[key] = collect_deferred_compiler(http, attempt, source, proof) }
      else
        attempt[key] = binding.observe(http, version, attempt.fetch('build_record'), source, artifact: binding::COMPILER)
      end
    end

    def collect_deferred_compiler(http, attempt, source, proof)
      binding = AssessmentKotlinBuildArtifactBinding
      content_seconds = 2 * binding::COMPILER_CONTENT_SECONDS
      # The registry route can consume one additional request for delivery.
      http.require_capacity!(requests: binding::READS_PER_BINDING, bytes: binding::METADATA_BYTES,
        seconds: binding::SECONDS_PER_READ + content_seconds)
      binding.observe(http, proof.fetch('version'), attempt.fetch('build_record'), source, artifact: binding::COMPILER) do |size|
        http.require_capacity!(requests: 3, bytes: 2 * size, seconds: content_seconds)
      end
    rescue Failure => error
      proof.merge('reason' => error.message)
    end

    def listing(http, scope, artifact)
      source = AssessmentCatalog.maven_reference('coordinate' => 'org.jetbrains.kotlin:' + artifact, 'registry' => ROOT + '/' + scope)
      source.merge!('id' => scope + '/' + artifact, 'channel' => scope)
      versions, count, sha = AssessmentCatalog.maven_versions(http, source, max_bytes: LIMITS['listing_bytes'], seconds: LIMITS['seconds_per_read'])
      source.merge!('sha256' => sha, 'version_count' => count)
      if count > AssessmentCatalog::MAX_MAVEN_VERSIONS
        raise Failure, 'maven_version_count_limit'
      end
      [source.merge('state' => 'complete'), versions.to_h { |version| [version, true] }]
    rescue Failure, REXML::ParseException => error
      reason = error.is_a?(Failure) ? error.message : 'malformed_maven_metadata'
      [source.merge('state' => 'incomplete', 'reason' => reason), {}]
    end

    def probe(http, lead, source)
      tag = lead.fetch('tag')
      version = lead.fetch('version_lead')
      group, artifact = source.fetch('coordinate').split(':', 2)
      target = tag['peeled_sha'] || tag.fetch('object_sha')
      result = { 'state' => 'incomplete', 'tag' => tag.fetch('name'), 'version_lead' => version,
        'listing_id' => source.fetch('id'), 'listing_sha256' => source.fetch('sha256'),
        'advertised_target' => target, 'coordinate_verified' => false, 'evidence' => [] }
      base = source.fetch('url').delete_suffix('/maven-metadata.xml')
      body = read(http, result, base + "/#{version}/#{artifact}-#{version}.pom", 'descriptor_bytes')
      project = AssessmentMavenSource.project(body, group, artifact, version, failure: 'kotlin_build_descriptor')
      result['coordinate_verified'] = true
      begin
        revision = AssessmentMavenSource.revision(project, REPOSITORY, failure: 'kotlin_build_descriptor')
      rescue Failure => error
        if error.message == 'kotlin_build_descriptor_immutable_revision_unavailable' &&
            source['channel'] == 'dev' && AssessmentKotlinBuildRecords.eligible?(version)
          result['build_record'] = observe_checkout(http, result, tag.fetch('name'), version, target)
        end
        raise
      end
      raise Failure, 'kotlin_build_descriptor_advertised_target_mismatch' unless revision == target

      result['descriptor_revision'] = revision
      verify_tag(http, result, tag.fetch('name'), revision)

      # This scope binds a POM's source claim. Byte verification and canonical
      # publication authority remain with their existing stages.
      result.merge('state' => 'descriptor_source_corroborated', 'authority' => 'exact_build_descriptor_and_resolved_tag_only')
    rescue Failure => error
      result.merge('reason' => error.message)
    rescue REXML::ParseException, JSON::ParserError
      result.merge('reason' => 'kotlin_build_publication_response_invalid')
    end

    def observe_checkout(http, result, tag, version, target)
      observation = { 'state' => 'incomplete', 'configuration' => AssessmentKotlinBuildRecords::CONFIGURATION,
        'resolved_git_target' => nil }
      verify_tag(http, result, tag, target)
      observation['resolved_git_target'] = target
      body = read(http, result, AssessmentKotlinBuildRecords.url(version), 'build_record_bytes')
      # The build record describes its checkout. It cannot supply the missing
      # immutable revision for the selected Maven publication on its own.
      observation.merge(AssessmentKotlinBuildRecords.checkout(body, version, target))
    rescue Failure => error
      observation.merge('reason' => error.message)
    rescue JSON::ParserError
      observation.merge('reason' => 'kotlin_ci_git_tag_response_invalid')
    end

    def verify_tag(http, result, tag, revision)
      url = "https://api.github.com/repos/#{REPOSITORY}/commits/#{CGI.escape('refs/tags/' + tag)}"
      commit = JSON.parse(read(http, result, url, 'commit_bytes'))
      unless commit.is_a?(Hash) && commit['sha'] == revision && commit['html_url'] == "https://github.com/#{REPOSITORY}/commit/#{revision}"
        raise Failure, 'kotlin_build_descriptor_resolved_target_mismatch'
      end
    end

    def read(http, result, url, bound)
      receipt = { 'url' => url }
      result.fetch('evidence') << receipt
      body = http.get(url, json: false, max_bytes: LIMITS.fetch(bound), seconds: LIMITS['seconds_per_read'])
      raise Failure, 'kotlin_build_publication_response_invalid' unless body.is_a?(String) && body.bytesize <= LIMITS.fetch(bound)

      receipt['sha256'] = Digest::SHA256.hexdigest(body)
      body
    end
  end
end
