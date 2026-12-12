# frozen_string_literal: true

require_relative 'assessment_release_names'

module Maintenance
  module AssessmentHistoricalPublications
    SHORT = /\A(\d+)\.(\d+)\.0-(rc|beta|m)(\d*)\z/
    BUILD = /\A\d+\.\d+\.\d+-(?:rc|beta|m)-\d+\z/i
    PRERELEASE = /\A\d+\.\d+\.\d+-(rc|beta|m)\d*(?:-\d+)?\z/i
    # Reviewed pre-1.0 publications with non-version labels. The exact record,
    # ref and commit must agree again in each capture before accounting for them.
    EARLY_PUBLICATIONS = {
      'M11.1-bootstrap' => {
        'publication_id' => 1099297, 'published_at' => '2015-03-27T18:16:15Z',
        'object_sha' => '52de883fed405464d55d12dbd84c49512ba09783',
        'peeled_sha' => 'c9e43fdf971416519ece1c530a99aa97bc861b91'
      }.freeze,
      'dot-operator' => {
        'publication_id' => 250943, 'published_at' => '2014-04-01T13:14:22Z',
        'object_sha' => '322d884b6295d14fea28aa1dfd23b5a77e80a731',
        'peeled_sha' => nil
      }.freeze
    }.freeze
    module_function

    def inputs(rows, names, unreadable_count, baseline_publication:, now:)
      unresolved = names.fetch('unresolved_published_tags')
      records = rows.select { |row| !row['draft'] && unresolved.key?(row['tag_name']) }.group_by { |row| row['tag_name'] }
      leads = records.filter_map do |tag, entries|
        next unless entries.size == 1 && unresolved[tag]['reason'] == 'unbound_published_name'
        row = entries.first
        next unless row['prerelease'] && AssessmentReleaseNames.publication?(row, now)
        if EARLY_PUBLICATIONS.key?(tag)
          next early_lead(row, baseline_publication, names)
        end
        tag_label = SHORT.match(AssessmentReleaseNames.short_name(tag).to_s)
        title_label = SHORT.match(AssessmentReleaseNames.short_name(row['name'], title: true).to_s)
        next unless tag_label && title_label && tag_label.captures.take(3) == title_label.captures.take(3)
        next unless tag_label[4].empty? != title_label[4].empty?
        namespace = tag_label.captures.take(2).map { |part| Integer(part, 10) }
        next unless (namespace <=> names.fetch('baseline_core').take(2)) == -1

        { 'tag' => tag, 'namespace' => namespace, 'prerelease_family' => tag_label[3],
          'publication_id' => row['id'], 'publication_sha256' => unresolved[tag]['record_sha256'] }
      end.sort_by { |lead| lead['tag'] }
      { 'unreadable_count' => unreadable_count, 'leads' => leads }
    end

    def early_lead(row, baseline_publication, names)
      anchor = EARLY_PUBLICATIONS.fetch(row['tag_name'])
      return unless row['id'] == anchor['publication_id'] && row['published_at'] == anchor['published_at']
      return unless names['baseline_core'].first >= 1 && baseline_publication&.fetch('state') == 'captured'
      return unless Time.iso8601(row['published_at']) < Time.iso8601(baseline_publication.fetch('published_at'))

      { 'tag' => row['tag_name'], 'rule' => 'reviewed_early_prerelease', 'publication_id' => row['id'],
        'published_at' => row['published_at'], 'publication_sha256' => Maintenance.digest(row) }
    end

    def collect(rows, names, input, inventory_sha, resolve_commit:)
      leads = input.fetch('leads').to_h { |lead| [lead['tag'], lead] }
      targets = rows.filter_map { |row| target(row) if leads.key?(row['name']) }.to_h { |sha| [sha, true] }
      groups = rows.select { |row| targets.key?(target(row)) }.group_by { |row| target(row) }
      unresolved = names.fetch('unresolved_published_tags')
      resolved = groups.values.filter_map do |group|
        # Visit each target group once, even when many unrelated names point
        # at the same object. Multiple unresolved publications veto it.
        publications = group.select { |row| unresolved.key?(row['name']) }
        next unless publications.size == 1
        ref = publications.first
        lead = leads[ref['name']]
        next unless lead
        if lead['rule'] == 'reviewed_early_prerelease'
          early_proof(lead, ref, group, names, resolve_commit)
        else
          proof(lead, ref, group, names)
        end
      end.sort_by { |row| row['tag'] }
      remaining = input.fetch('unreadable_count') - resolved.size
      limit = AssessmentReleaseNames::MAX_PROOFS
      { 'by_tag' => resolved.to_h { |row| [row['tag'], row] },
        'summary' => { 'state' => remaining.zero? ? 'accounted' : 'incomplete', 'repository' => names['repository'],
          'baseline' => names['baseline'], 'inventory_sha256' => inventory_sha, 'name_evidence_sha256' => Maintenance.digest(names),
          'deriver_sha256' => Maintenance.file_sha(__FILE__), 'eligible_records' => leads.size,
          'classified_records' => resolved.size, 'unreadable_records_remaining' => remaining,
          'classifications_sha256' => Maintenance.digest(resolved), 'examples' => resolved.take(limit),
          'authority' => 'historical_publication_accounting_only' } }
    end

    def target(ref)
      ref['peeled_sha'] || ref.fetch('object_sha')
    end

    def early_proof(lead, ref, group, names, resolve_commit)
      anchor = EARLY_PUBLICATIONS.fetch(lead['tag'])
      return unless ref.values_at('object_sha', 'peeled_sha') == anchor.values_at('object_sha', 'peeled_sha')
      return if group.any? do |row|
        witness = AssessmentReleaseNames.witness(row, names)
        witness && witness['namespace'].first >= 1
      end

      commit = resolve_commit.call(lead['tag'])
      return unless commit == target(ref)

      lead.merge('advertised_ref' => ref, 'target_sha' => target(ref), 'resolved_commit_sha' => commit)
    rescue Failure, KeyError, TypeError
      nil
    end

    def proof(lead, ref, group, names)
      witnesses = group.filter_map { |row| AssessmentReleaseNames.witness(row, names) }.sort_by { |row| row['name'] }
      # The numbered tag corroborates a historical channel and namespace. Its
      # numeric suffix is never assigned to the publication's release ordinal.
      numbered = witnesses.select { |row| row['name'].start_with?('build-') && BUILD.match?(row['version_lead'].to_s) }
      return if numbered.empty? || names['build_prefix_state'] != 'corroborated_naming_inference'
      return unless witnesses.all? do |row|
        value = row['version_lead'] || names.dig('historical_aliases', row['name'], 'version_lead')
        row['namespace'] == lead['namespace'] && PRERELEASE.match(value.to_s)&.[](1)&.downcase == lead['prerelease_family']
      end

      lead.merge('advertised_ref' => ref, 'target_sha' => target(ref),
        'witness_count' => witnesses.size, 'witnesses_sha256' => Maintenance.digest(witnesses),
        'numbered_witness' => numbered.first)
    end
  end
end
