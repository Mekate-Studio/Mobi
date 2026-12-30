# frozen_string_literal: true

require_relative 'assessment_toolchain_stable_history'

module Maintenance
  # Continue an already verified launch-era rotation with the official
  # announcement URL discovered in its December article, on the same ledger.
  module AssessmentToolchainLaunchAnnouncement
    NOTES = AssessmentToolchainNotes
    LAUNCH = AssessmentToolchainLaunchNotes
    SOURCE_IMPACT = AssessmentToolchainSourceImpact
    LEDGER = 'provider-budget.json'
    module_function

    def replay(path, verify_only: false, now: Time.now.utc)
      file = File.realpath(path)
      directory = File.dirname(file)
      root = File.expand_path('../../..', directory)
      parent, _, seal = AssessmentPacket.read(root, file)
      fixture = AssessmentRotationFixture.new(directory, parent.fetch('rotation_fixture'))
      initial = AssessmentMetroGate.budget(parent, directory)
      unless parent.dig('toolchain_stable_history', 'publisher_notes_search', 'control', 'state') == 'matched' &&
             AssessmentPacket.verify(root, file, now: now).values_at('state', 'packet_sha256') == ['packet_verified', seal]
        raise Failure, 'Toolchain launch announcement requires a verified launch-era packet'
      end

      earlier = parent.fetch('toolchain_stable_history').fetch('publisher_notes_search')
      url = discovery(directory, initial, earlier)
      binding = initial.fetch('binding').merge('toolchain_launch_announcement' => {
        'parent_packet_sha256' => seal, 'source_ledger_sha256' => initial.fetch('sha256'),
        'source_url' => LAUNCH::DECEMBER, 'announcement_url' => url,
        'deriver_sha256' => Maintenance.file_sha(__FILE__) })
      policy = JSON.parse(File.read(File.join(root, 'maintenance-policy.json')))
      age_limit = policy.fetch('release_evidence_max_age_hours') * 3600
      AssessmentPublicationQueue.with_assessment_lease(root) do
        storage = File.join(directory, 'launch-announcement')
        evidence = File.join(storage, 'evidence')
        report = File.join(storage, 'report.json')
        raise Failure, 'Symlinked Toolchain launch evidence' if [storage, evidence, report].any? { |entry| File.symlink?(entry) }

        if !File.exist?(storage) && !verify_only
          raise Failure, 'Toolchain launch assessment deadline exhausted' if now >= Time.iso8601(initial.fetch('deadline_at'))

          SOURCE_IMPACT.start(storage, directory, initial, binding)
        end
        ledger, extra = checked_ledger(evidence, initial, binding, url, now: now, age_limit: age_limit)
        if !verify_only && !File.exist?(report)
          http = AssessmentHTTP.new(evidence, max_requests: initial.fetch('request_limit'),
            max_total_bytes: initial.fetch('byte_limit'), checkpoint: File.join(evidence, LEDGER),
            checkpoint_binding: binding, resume: true, catalog_fixture: fixture, release_max_age: age_limit)
          begin
            observe(http, url)
          rescue Failure => error
            raise unless error.message.match?(AssessmentToolchainStableHistory::RETRYABLE)

            ledger, = checked_ledger(evidence, initial, binding, url, now: Time.now.utc, age_limit: age_limit)
            return result(parent, seal, ledger, earlier, { 'state' => 'paused_for_provider', 'reason' => error.message, 'url' => url })
          end
          ledger, extra = checked_ledger(evidence, initial, binding, url, now: Time.now.utc, age_limit: age_limit)
        end

        raise Failure, 'Toolchain launch announcement has no sealed report' if verify_only && !File.file?(report)

        reader = AssessmentToolchainCatalog::RetainedResponses.new(storage, ledger.merge(
          'receipts' => extra, 'failures' => ledger.fetch('failures').drop(initial.fetch('failures').size)))
        article = observe(reader, url)
        raise Failure, 'Toolchain launch announcement evidence does not replay' unless reader.replayed?

        review = result(parent, seal, ledger, earlier, article)
        if File.exist?(report)
          raise Failure, 'Toolchain launch announcement report changed' unless JSON.parse(DependencyPatch.input(report)) == review
        else
          RunStore.atomic(report, review)
        end
        review
      end
    end

    def discovery(directory, initial, earlier)
      receipt = initial.fetch('receipts').select { |row| row.fetch('url') == LAUNCH::DECEMBER }
      unless receipt.one? && earlier.fetch('observations').any? { |row| row.values_at('url', 'state') == [LAUNCH::DECEMBER, 'collected'] }
        raise Failure, 'Toolchain launch announcement requires the captured December article'
      end

      reader = AssessmentToolchainCatalog::RetainedResponses.new(directory, initial.merge('receipts' => receipt))
      post = NOTES.read_article(reader, LAUNCH::DECEMBER)
      link = LAUNCH.announcement_link(post)
      raise Failure, 'Toolchain launch announcement link is missing or ambiguous' unless link && reader.replayed?

      link
    end

    def checked_ledger(evidence, initial, binding, url, now:, age_limit:)
      ledger = SOURCE_IMPACT.ledger(File.join(evidence, LEDGER))
      receipts = initial.fetch('receipts')
      failures = initial.fetch('failures')
      unless ledger.fetch('binding') == binding && ledger.fetch('receipts').take(receipts.size) == receipts &&
             ledger.fetch('failures').take(failures.size) == failures &&
             ledger.values_at('deadline_at', 'request_limit', 'byte_limit') == initial.values_at('deadline_at', 'request_limit', 'byte_limit') &&
             ledger.fetch('requests').between?(initial.fetch('requests'), initial.fetch('request_limit')) &&
             ledger.fetch('charged_bytes').between?(initial.fetch('charged_bytes'), initial.fetch('byte_limit'))
        raise Failure, 'Toolchain launch announcement must extend the original provider budget'
      end

      extra = ledger.fetch('receipts').drop(receipts.size)
      attempts = ledger.fetch('failures').drop(failures.size)
      deadline = Time.iso8601(ledger.fetch('deadline_at'))
      earliest = receipts.map { |row| Time.iso8601(row.fetch('retrieved_at')) }.max
      unless extra.size <= 1 && (extra + attempts).all? { |row| row.fetch('url') == url &&
               row.fetch('request_sha256') == Maintenance.digest(nil) &&
               Time.iso8601(row.fetch('retrieved_at')).between?(earliest, deadline) } &&
             extra.all? { |row| row.values_at('transport', 'transport_sha256') == ['https', Maintenance.file_sha('/usr/bin/curl')] &&
               !row['redirect'] && row.fetch('bytes').between?(1, NOTES::MAX_BYTES) &&
               (now - Time.iso8601(row.fetch('retrieved_at'))).between?(0, age_limit) } &&
             ledger.fetch('requests') - initial.fetch('requests') >= extra.size + attempts.size &&
             ledger.fetch('charged_bytes') - initial.fetch('charged_bytes') >= extra.sum { |row| row.fetch('bytes') }
        raise Failure, 'Toolchain launch announcement receipts are outside the verified route, window or budget'
      end
      ledger.fetch('receipts').each do |row|
        sha = row.fetch('sha256')
        AssessmentPacket.reference!(File.join(evidence, sha + '.body'), sha)
      end
      [ledger, extra]
    end

    def observe(http, url)
      post = NOTES.read_article(http, url)
      { 'state' => 'collected', 'url' => url, 'post' => post }
    rescue Failure => error
      raise if error.message.match?(AssessmentToolchainStableHistory::RETRYABLE)

      { 'state' => 'unavailable', 'url' => url, 'reason' => error.message }
    end

    def result(parent, seal, ledger, earlier, article)
      matches = earlier.fetch('matches').dup
      if (post = article['post'])
        parent.fetch('toolchain_stable_history').fetch('releases').each do |release|
          tag = release.fetch('tag')
          next unless LAUNCH::EARLY_TAGS.include?(tag) && matches.dig(tag, 'state') == 'unmatched'

          authority = LAUNCH.match_article(post, tag)
          matches[tag] = LAUNCH.bind(authority, release) if authority
        end
      end
      gaps = matches.values.all? { |match| match['state'] == 'matched' } ? [] : ['missing_release_notes']
      state = article['state'] == 'paused_for_provider' ? 'paused_for_provider' : (gaps.empty? ? 'complete' : 'incomplete')
      review = { 'schema' => 1, 'kind' => 'historical_toolchain_launch_announcement', 'state' => state,
        'run_id' => parent.fetch('run_id'), 'source_packet_sha256' => seal, 'provider_budget_sha256' => ledger.fetch('sha256'),
        'budget' => ledger.slice('requests', 'charged_bytes', 'request_limit', 'byte_limit', 'deadline_at'),
        'control' => earlier.fetch('control'), 'matches' => matches, 'discovered_from' => LAUNCH::DECEMBER,
        'announcement' => article.except('post').merge(article.fetch('post', {}).except('body')),
        'gaps' => gaps, 'adoption_authorized' => false, 'pr_creation_authorized' => false }
      review.merge('packet_sha256' => Maintenance.digest(review))
    end
  end
end
