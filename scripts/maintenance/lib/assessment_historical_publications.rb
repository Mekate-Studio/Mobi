# frozen_string_literal: true

require_relative 'assessment_release_names'

module Maintenance
  module AssessmentHistoricalPublications
    SHORT = /\A(\d+)\.(\d+)\.0-(rc|beta|m)(\d*)\z/
    BUILD = /\A\d+\.\d+\.\d+-(?:rc|beta|m)-\d+\z/i
    PRERELEASE = /\A\d+\.\d+\.\d+-(rc|beta|m)\d*(?:-\d+)?\z/i
    module_function

    def inputs(rows, names, unreadable_count, now:)
      unresolved = names.fetch('unresolved_published_tags')
      records = rows.select { |row| !row['draft'] && unresolved.key?(row['tag_name']) }.group_by { |row| row['tag_name'] }
      leads = records.filter_map do |tag, entries|
        next unless entries.size == 1 && unresolved[tag]['reason'] == 'unbound_published_name'
        row = entries.first
        next unless row['prerelease'] && AssessmentReleaseNames.publication?(row, now)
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

    def collect(rows, names, input, inventory_sha)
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
        proof(lead, ref, group, names) if lead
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
