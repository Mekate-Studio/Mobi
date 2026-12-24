# frozen_string_literal: true

require_relative 'lib/release_assessment'
require_relative 'adapters/assessment_qualification'
require_relative 'lib/assessment_authorities'
require_relative 'lib/assessment_git'
require_relative 'lib/assessment_bundle'
require_relative 'lib/assessment_completion'

module Maintenance
  class ReleaseAssessment
    COMPONENTS = %w[metro tca clocks concurrency_extras toolchain kotlin].freeze
    attr_reader :output

    def initialize(root, http: nil, qualifier: AssessmentQualification.method(:run), now: Time.now.utc, previous: nil, output: nil, component: nil)
      raise Failure, 'Unknown assessment component' unless component.nil? || COMPONENTS.include?(component)
      @root, @http, @qualifier, @now = File.realpath(root), http, qualifier, now
      @previous, @requested_output = previous, output
      @component = component
    end

    def declarations(source)
      wrapper = File.read(File.join(@root, 'kotlin'))
      module_text = source.files.keys.grep(%r{(?:^|/)module\.yaml\z}).map { |path| File.read(File.join(@root, path)) }.join("\n")
      metro = module_text.scan(/dev\.zacsweers\.metro:[A-Za-z0-9_.-]+:([^\s]+)/).flatten.uniq
      kotlin = module_text.scan(/org\.jetbrains\.kotlin:swift-export-embeddable:([^\s]+)/).flatten.uniq
      swift = ReleaseWatch.new.swift_versions(source)
      { 'toolchain' => wrapper[/^kotlin_cli_version=(\S+)/, 1],
        'metro' => metro.size == 1 ? metro.first : nil,
        'kotlin' => kotlin.size == 1 ? kotlin.first : nil }.merge(swift)
    end

    def run
      parent = File.join(@root, '.maintenance')
      raise Failure, 'Symlinked maintenance store' if File.symlink?(parent)
      FileUtils.mkdir_p(parent)
      lock_path = File.join(parent, 'release-assessment.lock')
      raise Failure, 'Symlinked assessment lease' if File.symlink?(lock_path)
      File.open(lock_path, File::RDWR | File::CREAT, 0o600) do |lease|
        raise Failure, 'Assessment already active' unless lease.flock(File::LOCK_EX | File::LOCK_NB)
        assess(parent)
      end
    end

    def assess(parent)
      AssessmentQualification.maven_endpoint(ENV['KOTLIN_DEFAULT_MAVEN_CENTRAL_URL'])
      source = Source.new(@root)
      policy_path = File.join(@root, 'maintenance-policy.json')
      policy = JSON.parse(File.read(policy_path))
      raise Failure, 'Automatic adoption must stay disabled' unless policy['automatic_adoption'] == false
      run_id = SecureRandom.hex(16)
      reports = File.join(parent, 'release-assessments')
      raise Failure, 'Symlinked assessment reports' if File.symlink?(reports)
      FileUtils.mkdir_p(reports)
      @output = @requested_output ? File.expand_path(@requested_output, @root) : File.join(reports, run_id)
      raise Failure, 'Assessment output must be a new ignored report directory' unless
        @output.start_with?(reports + '/') || @output.start_with?(File.join(parent, 'watch-reports') + '/')
      relative = @output.delete_prefix(@root + '/')
      parts = relative.split('/')
      raise Failure, 'Symlinked or existing assessment output' if File.exist?(@output) || parts.each_index.any? { |i| File.symlink?(File.join(@root, *parts.take(i + 1))) }
      FileUtils.mkdir_p(File.dirname(@output))
      Dir.mkdir(@output, 0o700)
      evidence = File.join(@output, 'evidence'); Dir.mkdir(evidence, 0o700)
      http = @http || AssessmentHTTP.new(evidence, token: ENV['MOBI_WATCH_GITHUB_TOKEN'], max_requests: AssessmentPublicationQueue::ASSESSMENT_REQUESTS,
        max_total_bytes: AssessmentPublicationQueue::ASSESSMENT_BYTES)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2700
      report = { 'schema' => 1, 'run_id' => run_id, 'created_at' => @now.iso8601, 'kind' => 'local_release_assessment',
        'source' => source.public_identity, 'source_sha256' => Maintenance.digest(source.files), 'git' => source.git_identity, 'policy_sha256' => Maintenance.file_sha(policy_path),
        'bounds' => { 'seconds' => 2700, 'official_evidence_api_requests' => AssessmentPublicationQueue::ASSESSMENT_REQUESTS,
          'official_request_accounting' => 'http_requests_plus_git_inventory_acquisitions', 'official_response_bytes' => AssessmentPublicationQueue::ASSESSMENT_BYTES, 'publication_queue' => AssessmentPublicationQueue::LIMITS,
          'release_pages_per_provider' => 4, 'release_name_records' => AssessmentReleaseNames::MAX_RECORDS, 'release_name_proofs' => AssessmentReleaseNames::MAX_PROOFS, 'source_aliases_per_version' => AssessmentReleaseIdentity::MAX_ALIASES, 'tag_inventory_seconds' => 30, 'tag_inventory_records' => AssessmentCatalog::MAX_TAG_RECORDS, 'tag_inventory_bytes' => AssessmentHTTP::MAX_BYTES, 'tag_inventory_acquisitions_per_repository' => 1, 'qualified_candidates' => 1, 'concurrency' => 1, 'source_git_seconds' => 120, 'source_git_storage_bytes' => AssessmentGit::MAX_STORAGE, 'source_git_changed_file_limit' => AssessmentGit::MAX_FILES, 'cache' => 'fresh_per_run_with_bound_publication_recovery_and_fresh_local_checksum_reuse',
          'retained_publication_checksums' => AssessmentPublicationChecksumCache::MAX_SIDECARS },
        'adoption_authorized' => false, 'retirement_authorized' => false, 'pr_creation_authorized' => false,
        'assessment_prerequisite_complete' => false, 'catalogs' => {}, 'assessments' => [], 'gaps' => [] }
      report['bounds']['android_sdk_platform'] = {
        'requests' => AssessmentAndroidSDKPlatform::REQUEST_LIMIT, 'catalog_bytes' => AssessmentAndroidSDKPlatform::CATALOG_LIMIT,
        'archive_bytes' => AssessmentAndroidSDKPlatform::ARCHIVE_LIMIT }
      report['bounds']['authority_documents'] = AssessmentAuthorityDocuments.limits
      report['bounds']['historical_namespace_families'] = AssessmentHistoricalFamilies.limits
      report['bounds']['kotlin_build_channels'] = AssessmentKotlinBuildChannels::LIMITS
      report['bounds']['toolchain_publication_recovery'] = AssessmentToolchainPublications::LIMITS
      report['bounds']['toolchain_distribution_checksum'] = AssessmentToolchainDistribution::LIMITS
      pins = declarations(source)
      scope = { 'adapter' => 'local-release-assessment-v1', 'tuple_sha256' => Maintenance.digest(pins),
        'policy_sha256' => report['policy_sha256'], 'channel' => ENV.fetch('MOBI_WATCH_SCOPE', 'local') }
      # Focused verification uses the same pipeline and budgets, but cannot
      # consume or advance the scheduled/default rotation's history.
      scope['component'] = @component if @component
      history_path = File.join(parent, @component ? "release-assessment-#{@component}-state.json" : 'release-assessment-state.json')
      previous_path = @previous ? File.expand_path(@previous, @root) : history_path
      raise Failure, 'Assessment history must be inside ignored maintenance storage' unless previous_path.start_with?(parent + '/')
      raise Failure, 'Symlinked assessment history' if File.exist?(previous_path) && File.realpath(previous_path) != previous_path
      prior, continuity = Watch.previous(previous_path, scope, now: @now)
      if ENV['MOBI_WATCH_HISTORY'] == 'incomplete'
        prior = nil; continuity = 'restore_incomplete'
      end
      report['history_state'] = continuity
      order = @component ? [@component] : COMPONENTS.dup
      cursor = prior && prior.dig('observation', 'selection_cursor')
      cursor = {} unless cursor.is_a?(Hash)
      last_component = cursor['last_component']
      order = order.rotate(order.index(last_component) + 1) if order.include?(last_component)
      descriptor_after = AssessmentKotlinBuildChannels.descriptor_cursor(cursor['kotlin_build_descriptor_after'])
      report['selection_order'] = order
      report['selection'] = @component ? { 'mode' => 'component', 'component' => @component } : { 'mode' => 'rotation' }

      compiler_sample = nil
      repositories = ReleaseWatch::REPOSITORIES.reject { |key, _| key == 'skie' }.merge(ReleaseWatch::SWIFT_PACKAGES.transform_values { |value| 'pointfreeco/' + value })
      repositories = repositories.slice(@component) if @component
      repositories.each do |name, repository|
        report['catalogs'][name] = if pins[name]
          catalog = AssessmentCatalog.collect(http, repository, pins[name], now: @now)
          coordinates = { 'toolchain' => [{ 'coordinate' => AssessmentToolchainPublications::COORDINATE, 'registry' => AssessmentToolchainPublications::REGISTRY }],
            'metro' => %w[dev.zacsweers.metro:runtime dev.zacsweers.metro:compiler] }.fetch(name, [])
          AssessmentCatalog.channels(http, repository, pins[name], catalog, maven: coordinates, kotlin_tuple: name == 'kotlin',
            recover_toolchain: name == 'toolchain', kotlin_descriptor_after: descriptor_after, now: @now) do |sample|
            compiler_sample = sample
          end
        else
          { 'state' => 'incomplete', 'repository' => repository, 'releases' => [], 'gaps' => ['current_declaration_missing_or_ambiguous'] }
        end
        checkpoint(report, http)
      end
      age_cutoff = @now - policy.fetch('minimum_release_age_days') * 86_400
      qualified = 0
      store = nil
      # Newest eligible supported leads first; every other version stays visible
      # as budget-deferred, never silently passed or dropped from the packet.
      order.each do |name|
        catalog = report.fetch('catalogs').fetch(name)
        catalog.fetch('releases').reverse_each do |release|
          age_eligible = release['published_at'] && Time.iso8601(release['published_at']) <= age_cutoff
          row = { 'component' => name, 'baseline' => pins[name], 'release' => release.reject { |key, _| key == 'notes' },
            'age_eligible' => age_eligible, 'stages' => {}, 'adoption_authorized' => false }
          report['assessments'] << row
          if name == 'kotlin' && AssessmentCatalog.kotlin_age_deferred?(release, age_cutoff)
            row['decision'] = { 'recommendation' => 'defer', 'reason' => 'release_age_blocked', 'adoption_authorized' => false }
            next
          end
          unless Array(release['gaps']).empty?
            row['decision'] = { 'recommendation' => 'incomplete', 'reason' => 'official_release_metadata_missing', 'gaps' => release['gaps'], 'adoption_authorized' => false }
            next
          end
          if !age_eligible || qualified >= 1 || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
            row['decision'] = { 'recommendation' => 'defer', 'reason' => !age_eligible ? 'release_age_blocked' : 'candidate_budget_deferred', 'adoption_authorized' => false }
            next
          end
          qualified += 1
          row['assessment_started'] = true
          report['last_component'] = name
          interval = AssessmentCatalog.interval(http, catalog['repository'], catalog['baseline_tag'] || pins[name], release,
            baseline_identity: catalog['baseline_source_identity'], git_fallback: AssessmentGit.method(:collect))
          authorities = if %w[kotlin toolchain].include?(name)
            AssessmentAuthorities.collect(http, baseline_published: catalog['baseline_published_at'], candidate_published: release['published_at'])
          else
            { 'state' => 'complete', 'role' => 'not_a_swift_export_owner_update', 'gaps' => [] }
          end
          authority_file = 'authorities-' + name + '-' + release['version'] + '.json'
          RunStore.atomic(File.join(@output, authority_file), authorities)
          interval_file = 'interval-' + name + '-' + release['version'] + '.json'
          RunStore.atomic(File.join(@output, interval_file), interval)
          publication_coverage = if name == 'kotlin'
            AssessmentCatalog.kotlin_publication_coverage(catalog, release, age_cutoff: age_cutoff)
          end
          catalog_gaps = publication_coverage ? publication_coverage.fetch('gaps') : catalog.fetch('gaps')
          row['stages']['upstream'] = { 'state' => interval['state'] == 'collected' && catalog['state'] == 'collected' &&
              catalog_gaps.empty? && authorities['state'] == 'complete' ? 'complete' : 'incomplete',
            'interval_reference' => { 'file' => interval_file, 'sha256' => Maintenance.file_sha(File.join(@output, interval_file)) },
            'authorities_reference' => { 'file' => authority_file, 'sha256' => Maintenance.file_sha(File.join(@output, authority_file)) },
            'baseline_commit' => interval['baseline_commit'], 'candidate_commit' => interval['candidate_commit'], 'gaps' => catalog_gaps + interval['gaps'] + authorities['gaps'], 'authorities' => authorities.reject { |key, _| %w[primary_document supporting_sample].include?(key) } }
          row['stages']['upstream']['publication_coverage'] = publication_coverage if publication_coverage
          row['stages']['impact'] = AssessmentImpact.analyze(@root, source, name, interval)
          row['stages']['constraints'] = { 'state' => 'complete', 'source' => 'maintenance-policy.json',
            'sha256' => report.fetch('policy_sha256'), 'gaps' => [] }
          begin
            edits = AssessmentPatch.prepare(source, name, pins[name], release, interval, http: http)
            row['patch_sha256'] = Maintenance.digest(edits)
            row['patch_file'] = 'candidate-patch-' + name + '-' + release['version'] + '.json'
            RunStore.atomic(File.join(@output, row['patch_file']), edits)
            store ||= RunStore.new(File.join(parent, 'runs-release-assessment'))
            leads = interval['provider_filter_leads']
            provider_targets = leads.fetch('targets', []) if leads && leads['state'] != 'not_requested'
            qualification, security, cleanup = @qualifier.call(@root, source, edits, store, deadline: deadline, http: http, provider_targets: provider_targets)
            row['stages'].merge!('qualification' => qualification, 'security' => security, 'cleanup' => cleanup)
            row['stages']['impact'] = AssessmentServices.relate(row['stages']['impact'], security)
            row['stages']['evidence'] = AssessmentBundle.export(@root, @output, qualification, security: security)
          rescue Failure => error
            row['stages']['qualification'] = { 'state' => 'incomplete', 'reason' => error.message }
            row['stages']['security'] = { 'state' => 'incomplete', 'gaps' => ['selected_graph_pair_unavailable'] }
            row['stages']['cleanup'] = { 'state' => 'complete', 'result' => 'no_qualification_resources_allocated' }
            row['stages']['evidence'] = { 'state' => 'complete', 'files' => {}, 'bytes' => 0 }
          end
          source.verify!
          row['decision'] = AssessmentDecision.evaluate(row['stages'], age_eligible: age_eligible, source_verified: true, channel: release['channel'])
          row['next_slices'] = AssessmentDecision.next_slices(row)
          checkpoint(report, http)
        end
      end
      # This independent development sample uses only the capacity left after
      # the selected candidate, including its paired security evidence.
      compiler_sample&.call
      source.verify!
      raise Failure, 'Source Git identity changed during assessment' unless source.git_identity == report['git']
      report['coverage'] = { 'components' => repositories.keys.sort, 'release_channels' => %w[stable prerelease],
        'catalog_source' => 'official_github_releases_tags_and_selected_maven_metadata', 'outside_scope' => %w[unpublished_nightlies additional_dependency_families],
        'qualification_limit' => 1, 'adoption_readiness' => 'per_candidate_exact_packet_only' }
      report['coverage']['outside_scope'] << 'unselected_declared_components' if @component
      report['catalogs'].each { |name, catalog| catalog['gaps'].each { |gap| report['gaps'] << name + ':' + gap } }
      report['assessments'].each do |row|
        report['gaps'] << row['component'] + ':' + row['release']['version'] + ':official_release_metadata_missing' if row.dig('decision', 'recommendation') == 'incomplete' && !row['assessment_started']
      end
      started = report['assessments'].select { |row| row['assessment_started'] }
      started.each do |row|
        row['stages'].each do |stage, result|
          next if result['state'] == 'complete'
          report['gaps'] << row['component'] + ':' + row['release']['version'] + ':' + stage
        end
      end
      report['gaps'] = report['gaps'].uniq.sort
      report['state'] = report['gaps'].empty? ? 'complete' : 'incomplete'
      # A recorded run is useful evidence even when blocked. It cannot close the
      # operational prerequisite while implemented coverage still has gaps.
      report['assessment_prerequisite_complete'] = @component.nil? && report['state'] == 'complete' && !started.empty?
      report['operation_state'] = 'assessment_packet_recorded'
      next_descriptor = report.dig('catalogs', 'kotlin', 'tag_inventory', 'blocked_build_group',
        'build_channel_coverage', 'descriptor_selection', 'next_after') || descriptor_after
      next_cursor = { 'last_component' => report['last_component'] }
      next_cursor['kotlin_build_descriptor_after'] = next_descriptor if next_descriptor
      observation = {
        'assessment_state' => report['state'], 'selection_cursor' => next_cursor,
        'catalogs' => report['catalogs'].transform_values { |catalog| catalog.slice('state', 'baseline', 'gaps').merge('versions' => catalog['releases'].map { |release| release.slice('version', 'channel') }) },
        'decisions' => report['assessments'].map { |row| [row['component'], row.dig('release', 'version'), row['decision']] }
      }
      snapshot = Watch.snapshot(scope, observation, now: @now)
      # Rotation is scheduling state, not a new release/capability finding.
      semantic = ->(value) { value && value.merge('observation' => value['observation'].reject { |key, _| key == 'selection_cursor' }) }
      report['notification'] = Watch.compare(semantic.call(snapshot), semantic.call(prior), continuity: continuity)
      RunStore.atomic(File.join(@output, 'snapshot.json'), snapshot)
      RunStore.atomic(history_path, snapshot)

      checkpoint(report, http)
      AssessmentPublicationChecksumCache.new(@root, policy_sha256: report.fetch('policy_sha256')).remember(@output, report)
      AssessmentArchiveJarCache.new(@root, policy_sha256: report.fetch('policy_sha256'),
        max_age_seconds: policy.fetch('release_evidence_max_age_hours') * 3600).remember_assessment(@output, report)
      report
    rescue StandardError, Interrupt => error
      if report
        report['state'] = 'incomplete'
        report['operation_state'] = 'assessment_operation_failed'
        report['gaps'] << 'operation_' + error.class.name
        report['assessments'].each do |row|
          row['decision'] ||= { 'recommendation' => 'incomplete', 'reason' => 'assessment_operation_failed', 'adoption_authorized' => false }
        end
      end
      raise
    ensure
      checkpoint(report, http) if report && http && @output
    end

    def checkpoint(report, http)
      report['provider_evidence'] = http.receipts
      report['provider_requests'] = http.requests
      report['provider_failures'] = http.failures
      report['completion'] = AssessmentCompletion.build(report, components: COMPONENTS)
      report['packet_sha256'] = Maintenance.digest(report.reject { |key, _| key == 'packet_sha256' })
      RunStore.atomic(File.join(@output, 'report.json'), report)
      lines = ['# Local release assessment', '', 'State: ' + report.fetch('state', 'running') + '. Adoption is not authorized.',
        '', '| Component | Candidate | Recommendation | Reason |', '| --- | --- | --- | --- |']
      visible = report.fetch('assessments').select { |row| row['assessment_started'] } + report.fetch('assessments').reject { |row| row['assessment_started'] }.take(40)
      visible.each do |row|
        decision = row['decision'] || { 'recommendation' => 'running', 'reason' => 'assessment_in_progress' }
        lines << '| ' + [row['component'], row.dig('release', 'version'), decision['recommendation'], decision['reason']].join(' | ') + ' |'
      end
      recovery = report.dig('catalogs', 'toolchain', 'toolchain_publication_recovery')
      if recovery
        recovered = recovery.fetch('attempts').count { |attempt| attempt['state'] == 'canonical_publication_recovered' }
        lines += ['', "Toolchain publication recovery: #{recovery.fetch('attempted_count')} attempted, #{recovered} canonical records recovered, " +
          "#{recovery.fetch('deferred_count')} deferred."]
        checksum = recovery.fetch('distribution_checksum')
        detail = checksum['version'] ? " for #{checksum['version']}" : ''
        lines << "Toolchain distribution declaration#{detail}: #{checksum.fetch('state')}. Archive bytes remain unverified."

      end
      inventory = report.dig('catalogs', 'kotlin', 'tag_inventory')
      if inventory && inventory['state'] == 'collected' && inventory.key?('diagnostic_gaps')
        lines += ['', "Wider Kotlin tag inventory (diagnostic): #{inventory.fetch('unrecognized_tags')} unrecognized tags, " +
          "#{inventory.dig('blocked_build_group', 'count')} build tags without publication binding."]
      end
      historical = report.dig('catalogs', 'kotlin', 'tag_inventory', 'historical_publications')
      if historical
        lines += ['', "Kotlin historical publication targets: #{historical.fetch('classified_records')} corroborated, " +
          "#{historical.fetch('unreadable_records_remaining')} unreadable records remaining."]
      end
      coverage = report.dig('catalogs', 'kotlin', 'tag_inventory', 'blocked_build_group', 'listing_coverage', 'counts')
      if coverage
        lines += ['', "Unbound Kotlin build tags in checked listings: #{coverage.fetch(AssessmentKotlinListings::LISTED)} listed, " +
          "#{coverage.fetch(AssessmentKotlinListings::UNLISTED)} absent from checked sources, #{coverage.fetch(AssessmentKotlinListings::UNAVAILABLE)} without complete coverage."]
      end
      channels = report.dig('catalogs', 'kotlin', 'tag_inventory', 'blocked_build_group', 'build_channel_coverage')
      if channels
        counts = channels.fetch('counts')
        corroborated = channels.fetch('descriptor_attempts').count { |attempt| attempt['state'] == 'descriptor_source_corroborated' }
        lines << "Kotlin dev/bootstrap evidence: #{counts.fetch(AssessmentKotlinBuildChannels::LISTED)} listed, " +
          "#{counts.fetch(AssessmentKotlinBuildChannels::UNLISTED)} absent from checked scopes, " +
          "#{counts.fetch(AssessmentKotlinBuildChannels::UNAVAILABLE)} without complete coverage. #{corroborated} descriptor source claims corroborated."
        selection = channels.fetch('descriptor_selection')
        lines << "Kotlin descriptor rotation attempted #{channels.fetch('descriptor_attempts').size} leads and deferred " +
          "#{channels.fetch('descriptor_deferred')} in this run. Cursor #{selection.fetch('state')} " +
          "(#{selection['after'] || 'start'} to #{selection['next_after'] || 'start'})."
        if selection['priority_version']
          lines << "Kotlin dev artifact priority sample used one descriptor for #{selection.fetch('priority_version')}."
        end
        checks = channels.fetch('descriptor_attempts').filter_map { |attempt| attempt['build_record'] }
        if checks.any?
          tags = checks.count { |record| record['resolved_git_target'] }
          checkouts = checks.count { |record| record['state'] == 'checkout_revision_corroborated' }
          lines << "Kotlin public CI build evidence: #{tags} exact Git targets verified, #{checkouts} checkouts corroborated across #{checks.size} attempts."
        end
        bindings = channels.fetch('descriptor_attempts').filter_map { |attempt| attempt['artifact_binding'] }
        if bindings.any?
          matches = bindings.count { |entry| entry['state'] == 'published_bytes_match_checkout' }
          lines << "Kotlin/Native utility artifacts: #{matches} exact published JARs matched CI bytes across #{bindings.size} attempts."
        end
        exporter = channels.fetch('descriptor_attempts').filter_map { |attempt| attempt['swift_export_artifact_binding'] }.first
        if exporter
          detail = exporter['reason'] || exporter.fetch('state')
          lines << "Kotlin Swift exporter dev artifact #{exporter.fetch('version')} reported #{detail}."
        end
        compiler = channels.fetch('descriptor_attempts').first&.dig(AssessmentKotlinBuildArtifactBinding::COMPILER_PROOF)
        if compiler
          detail = compiler['reason'] || compiler.fetch('state')
          lines << "Kotlin embeddable compiler dev artifact #{compiler.fetch('version')} reported #{detail}."
        end
        archive_states = (bindings + [exporter, compiler]).compact.filter_map { |entry| entry.dig('archive_metadata', 'state') }.tally
        if archive_states.any?
          lines << "Kotlin CI archive metadata for empty member responses was observed for #{archive_states.fetch('observed', 0)} checks, " +
            "unavailable for #{archive_states.fetch('unavailable', 0)} and incomplete for #{archive_states.fetch('incomplete', 0)}."
        end
      end
      omitted = report['assessments'].size - visible.size
      lines << '' << "#{omitted} additional version decisions are retained in report.json." if omitted.positive?
      report.fetch('assessments').select { |row| row['assessment_started'] }.each do |row|
        lines += ['', row['component'] + ' ' + row['release']['version'] + ':']
        row['stages'].each do |stage, result|
          reasons = Array(result['gaps']) + Array(result['reason'])
          lines << '- ' + stage + ': ' + result['state'].to_s + (reasons.empty? ? '' : ' (' + reasons.join(', ') + ')')
        end
        checks = row.dig('stages', 'qualification')
        primary = row.dig('stages', 'upstream', 'authorities', 'primary_document_summary')
        if primary
          lines << '- Primary guide: acquisition ' + primary.fetch('acquisition_state') + ', assessment ' + primary.fetch('state') +
            ', retained history snapshots ' + primary.fetch('retained_history_snapshots').to_s + '; acquisition alone grants no applicability or retirement credit.'
        end
        lines << '- Native comparison: baseline ' + checks.fetch('baseline', 'unavailable') + ', candidate ' + checks.fetch('candidate', 'unavailable') + '.' if checks
        sdk_platform = row.dig('stages', 'security', 'android_sdk_platform')
        if sdk_platform
          phases = sdk_platform.fetch('phases').map { |phase, capture| phase + ' ' + capture.fetch('state') }
          cost = sdk_platform.fetch('provider_cost')
          detail = sdk_platform['reason'] ? " (#{sdk_platform['reason']})" : ''
          lines << "- Android SDK platform publication: #{phases.join(', ')}#{detail}; #{cost.fetch('requests')} requests, #{cost.fetch('charged_bytes')} charged bytes."
          bindings = %w[baseline candidate].map do |phase|
            libraries = row.dig('stages', 'security', 'advisories', phase, 'compiler_library_ownership')
            publisher = libraries&.dig('coverage', 'android_sdk_platform_publisher_matches') == 1 ? 'matched' : 'unproven'
            span_count = libraries&.dig('coverage', 'android_sdk_platform_window_spans').to_i
            windows = span_count.positive? ? "#{span_count} spans enclosed" : 'unproven'
            exact_reads = libraries&.dig('coverage', 'android_sdk_platform_compiler_read_spans')
            selected_spans = libraries&.dig('coverage', 'android_sdk_platform_selected_spans')
            reads = exact_reads && selected_spans ? ", exact compiler reads #{exact_reads}/#{selected_spans}" : ''
            "#{phase} #{publisher}, command-window coverage #{windows}#{reads}"
          end
          lines << "- Android SDK compiler input binding: #{bindings.join(', ')}."
        end
        klib_coverage = %w[baseline candidate].filter_map do |phase|
          coverage = row.dig('stages', 'security', 'advisories', phase, 'compiler_library_ownership', 'coverage')
          selected = coverage&.fetch('local_klib_producer_observations', 0).to_i
          next unless selected.positive?

          verified = coverage.fetch('local_klib_snapshot_matches', 0)
          consumers = coverage.fetch('local_klib_snapshot_consumer_pairs', 0)
          links = coverage.fetch('local_klib_simulator_test_link_pairs', 0)
          "#{phase} #{verified}/#{selected} KLib snapshots across #{consumers} consumer pairs (#{links} in the simulator test link)"
        end
        lines << "- Local iOS simulator KLibs: #{klib_coverage.join(', ')}." if klib_coverage.any?
        directory_coverage = %w[baseline candidate].filter_map do |phase|
          coverage = row.dig('stages', 'security', 'advisories', phase, 'compiler_library_ownership', 'coverage')
          selected = coverage&.fetch('android_output_directory_producer_observations', 0).to_i
          next unless selected.positive?

          verified = coverage.fetch('android_output_directory_snapshot_matches', 0)
          consumers = coverage.fetch('android_output_directory_snapshot_consumer_pairs', 0)
          "#{phase} #{verified}/#{selected} directory snapshots across #{consumers} consumer pairs"
        end
        lines << "- Android compiler output directories: #{directory_coverage.join(', ')}." if directory_coverage.any?
        queue = row.dig('stages', 'security', 'advisories', 'baseline', 'compiler_library_ownership', 'publication_queue')
        if queue
          lines << "- Library publications: #{queue.fetch('finished_publications')} processed, #{queue.fetch('pending_publications')} pending, " +
            "with #{queue.fetch('byte_deferred_publications')} explicitly deferred by the aggregate byte limit. " +
            "Reused #{queue.fetch('retained_checksum_publications', 0)} fresh local checksum receipts."
        end
        advisory_comparison = row.dig('stages', 'security', 'advisory_query_comparison')
        if advisory_comparison && advisory_comparison['state'] == 'complete'
          counts = advisory_comparison.fetch('query_counts')
          lines << "- Recorded OSV query comparison: #{counts.fetch('shared')} shared queries, #{counts.fetch('baseline_only')} baseline only, " +
            "#{counts.fetch('candidate_only')} candidate only, #{advisory_comparison.fetch('differences').size} advisories with differences."
        elsif advisory_comparison
          lines << "- Recorded OSV query comparison: incomplete (#{advisory_comparison.fetch('gaps').join(', ')})."
        end
        reused_archives = (row.dig('stages', 'security', 'advisories') || {}).filter_map do |phase, advisory|
          count = advisory['reused_archive_publications']
          "#{phase} #{count}" if count&.positive?
        end
        lines << "- Archive claims evaluated with existing JAR receipts: #{reused_archives.join(', ')}." if reused_archives.any?
        membership = row.dig('stages', 'impact', 'selected_service_membership')
        if membership
          phases = membership.fetch('phases').map { |phase, value| phase + ' ' + value.fetch('state') }
          lines << '- Selected compiler service metadata: ' + membership.fetch('state') + ' (' + phases.join(', ') + '); membership alone establishes no execution or complete classloader coverage.'
        end
        %w[baseline candidate].each do |phase|
          trace = row.dig('stages', 'security', 'advisories', phase, 'provider_method_observations')
          next unless trace
          attempts = trace.fetch('executions', []).sum { |event| event.fetch('attempts') }
          lines << '- Provider selection-path method observation (' + phase + '): ' + trace.fetch('state') + ' (' + attempts.to_s + ' create attempts); successful return, defining bytes and complete classloader coverage remain unproven.'
        end
        ids = row.dig('stages', 'impact', 'workarounds').to_a.map { |entry| entry['id'] }
        lines << '- Workaround rechecks: ' + ids.join(', ') + '; retirement remains unqualified.' unless ids.empty?
        Array(row['next_slices']).each { |slice| lines << '- Proposed next slice: ' + slice['action'] + ' (`' + slice['code'].join('`, `') + '`).' }
      end
      lines += ['', 'The automation prerequisite remains open while required assessment stages are incomplete.',
        'No assessment PR is created. Complete local assessment precedes exact-packet human approval and one adoption PR.']
      lines += AssessmentCompletion.summary(report.fetch('completion'))
      lines += ['', 'Packet: `' + report['packet_sha256'] + '`.']
      File.write(File.join(@output, 'summary.md'), lines.join("\n") + "\n")
    end
  end

  module AssessmentCLI
    module_function

    def call(root, args)
      options = {}
      until args.empty?
        flag = args.shift
        raise Failure, 'Usage: assess-releases [--previous FILE] [--output DIR] [--component NAME]' unless %w[--previous --output --component].include?(flag) && args.first && !options.key?(flag)
        options[flag] = args.shift
      end
      runner = ReleaseAssessment.new(root, previous: options['--previous'], output: options['--output'], component: options['--component'])
      report = runner.run
      if ENV['GITHUB_STEP_SUMMARY']
        File.open(ENV.fetch('GITHUB_STEP_SUMMARY'), 'a') { |file| file.write(File.read(File.join(runner.output, 'summary.md'))) }
      end
      puts JSON.pretty_generate(report.slice('run_id', 'state', 'operation_state', 'packet_sha256', 'gaps', 'provider_requests',
        'assessment_prerequisite_complete', 'adoption_authorized', 'pr_creation_authorized').merge(
          'report_directory' => runner.output.delete_prefix(root + '/'),
          'decision_counts' => report['assessments'].group_by { |row| row.dig('decision', 'recommendation') }.transform_values(&:size),
          'assessments' => report['assessments'].select { |row| row['assessment_started'] }.map { |row| row.slice('component', 'baseline', 'release', 'decision') }))
      report['state'] == 'complete' ? 0 : 2
    end
  end
end
