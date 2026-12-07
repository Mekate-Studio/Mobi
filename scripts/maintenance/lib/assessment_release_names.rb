# frozen_string_literal: true

require_relative 'core'
require 'cgi'

module Maintenance
  # Official tag/title correspondences support naming inferences only. They
  # never establish canonical artifacts, current source identity or retirement.
  module AssessmentReleaseNames
    VERSION = /\A\d+\.\d+\.\d+(?:-[0-9A-Za-z]+(?:[.\-][0-9A-Za-z]+)*)?\z/
    MAX_RECORDS = 400
    MAX_PROOFS = 4
    REPOSITORY = 'JetBrains/kotlin'
    IDENTITY = %w[id tag_name name draft prerelease published_at html_url].freeze
    module_function

    def strict?(value)
      value.is_a?(String) && value.bytesize <= 120 && value.match?(VERSION)
    end

    def core(value)
      match = value.to_s.match(/\A(\d+)\.(\d+)\.(\d+)(?:-|\z)/)
      raise Failure, 'release_name_baseline_invalid' unless match
      match.captures.map { |part| Integer(part, 10) }
    end

    def build_version(tag)
      return nil unless tag.is_a?(String) && tag.start_with?('build-')
      value = tag.delete_prefix('build-')
      strict?(value) ? value : nil
    end

    def publication?(row, now)
      tag = row['tag_name']
      return false unless tag.is_a?(String) && tag.bytesize <= 126 && row['id'].is_a?(Integer) && row['id'].positive? &&
        row['draft'] == false && [true, false].include?(row['prerelease']) && row['name'].is_a?(String) && row['name'].bytesize <= 200 &&
        row['html_url'] == "https://github.com/#{REPOSITORY}/releases/tag/#{CGI.escape(tag)}"
      Time.iso8601(row.fetch('published_at')) <= now
    rescue KeyError, TypeError, ArgumentError
      false
    end

    def short_name(text, title: false)
      return nil unless text.is_a?(String) && text.bytesize <= 200
      pattern = title ? /\A(?:Kotlin )?(\d+)\.(\d+)(?:[ -](M\d+|RC\d*|Beta\d*))?(?: \(Early Access Preview\))?\z/i :
        /\A(?:v|build-)(\d+)\.(\d+)(?:-(M\d+|RC\d*|Beta\d*))?\z/i
      match = text.match(pattern)
      return nil unless match
      match[1] + '.' + match[2] + '.0' + (match[3] ? '-' + match[3].downcase : '')
    end

    def proof(row, value, rule)
      { 'tag' => row['tag_name'], 'version_lead' => value, 'rule' => rule, 'release_id' => row['id'],
        'url' => row['html_url'], 'record_sha256' => Maintenance.digest(row) }
    end

    def historical(row, lower, build_active, now)
      return nil unless publication?(row, now)
      value = short_name(row['tag_name'])
      if value && value == short_name(row['name'], title: true) && (core(value).take(2) <=> lower.take(2)) == -1
        return proof(row, value, 'exact_published_short_name_correspondence')
      end
      value = build_version(row['tag_name'])
      return nil unless build_active && value && (core(value) <=> lower) == -1
      title_core = row['name'].match(/\A(?:Kotlin )?(\d+)\.(\d+)(?:\.(\d+))?(?:\D|\z)/)
      return nil if title_core && title_core.captures.map { |part| part ? Integer(part, 10) : 0 } != core(value)
      proof(row, value, 'corroborated_historical_build_naming_inference')
    end

    def analyze(rows, repository, baseline, now:)
      raise Failure, 'release_name_record_limit' unless rows.is_a?(Array) && rows.size <= MAX_RECORDS
      model = { 'state' => 'not_applicable', 'repository' => repository, 'baseline' => baseline, 'baseline_core' => core(baseline.delete_prefix('v')),
        'deriver_sha256' => Maintenance.file_sha(__FILE__), 'build_prefix_proofs' => [], 'historical_aliases' => {}, 'unresolved_published_tags' => {} }
      return model unless repository.downcase == REPOSITORY.downcase
      model['state'] = 'naming_evidence_only'
      published = rows.select { |row| row.is_a?(Hash) && row['draft'] == false && row['tag_name'].is_a?(String) }
      groups = published.group_by { |row| row['tag_name'] }
      ambiguous = groups.select { |_tag, list| list.map { |row| Maintenance.digest(IDENTITY.to_h { |key| [key, row[key]] }) }.uniq.size > 1 }.keys
      published.group_by { |row| row['id'] }.each_value do |list|
        ambiguous.concat(list.map { |row| row['tag_name'] }) if list.map { |row| row['tag_name'] }.uniq.size > 1
      end
      ambiguous = ambiguous.uniq.to_h { |tag| [tag, true] }
      records = groups.values.map(&:first)
      proofs = records.filter_map do |row|
        next if ambiguous[row['tag_name']] || !publication?(row, now)
        value = build_version(row['tag_name'])
        title = row['name'].delete_prefix('Kotlin ')
        next unless value && strict?(title) && value.downcase == title.downcase && (core(value) <=> model['baseline_core']) == -1
        proof(row, value, 'official_published_tag_title_correspondence')
      end.sort_by { |row| row['tag'] }.uniq { |row| row['release_id'] }.uniq { |row| core(row['version_lead']) }.take(MAX_PROOFS)
      model['build_prefix_proofs'] = proofs
      model['build_prefix_state'] = proofs.size >= 2 ? 'corroborated_naming_inference' : 'uncorroborated'
      records.each do |row|
        tag = row['tag_name']
        next if strict?(tag.delete_prefix('v'))
        evidence = ambiguous[tag] ? nil : historical(row, model['baseline_core'], proofs.size >= 2, now)
        if evidence
          model['historical_aliases'][tag] = evidence
        else
          model['unresolved_published_tags'][tag] = { 'record_sha256' => Maintenance.digest(row),
            'reason' => ambiguous[tag] ? 'inconsistent_publication_identity' : 'unbound_published_name' }
        end
      end
      model
    end

    def historical_namespace(tag)
      return nil unless tag.is_a?(String) && tag.bytesize <= 1024
      text = tag.delete_prefix('build-').delete_prefix('v')
      prefix = text.match(/\A(\d+)\.(\d+)\.\d+_\/(.+)\z/)
      if prefix
        expected = prefix.captures.take(2).map { |part| Integer(part, 10) }
        text = prefix[3]
      else
        text = text.sub(/\A(?:M\d+(?:\.\d+)?_?\/|beta\d*_?\/|rc_?\/|idea\d+-|rc(?=\d+\.\d+\.))/i, '')
      end
      match = text.match(/\A(\d+)\.(\d+)(?:\.\d+)?(?:[.\-][0-9A-Za-z][0-9A-Za-z_.-]*)?\z/)
      return nil unless match
      namespace = match.captures.map { |part| Integer(part, 10) }
      namespace if !prefix || expected == namespace
    end

    def witness(row, model)
      value = row['name'].delete_prefix('v')
      value = build_version(row['name']) unless strict?(value)
      return row.merge('version_lead' => value, 'namespace' => core(value).take(2)) if value
      proof = model && model.fetch('historical_aliases')[row['name']]
      return nil unless proof && proof['rule'] == 'exact_published_short_name_correspondence' && proof['tag'] == row['name'] &&
        strict?(proof['version_lead']) && proof['record_sha256'].to_s.match?(/\A[0-9a-f]{64}\z/)
      # The existing short-name lead supplies a namespace only. Its synthetic
      # patch/ordinal precision never enters canonical publication binding.
      row.merge('namespace' => core(proof['version_lead']).take(2), 'witness_kind' => 'published_short_namespace',
        'publication_sha256' => proof['record_sha256'], 'short_name_proof_sha256' => Maintenance.digest(proof))
    end

    def source_aliases(rows, model, repository, baseline, inventory_sha)
      validate_binding!(model, repository, baseline)
      raise Failure, 'release_name_inventory_binding_invalid' unless inventory_sha.match?(/\A[0-9a-f]{64}\z/)
      summary = { 'state' => 'uncorroborated', 'repository' => repository, 'baseline' => baseline,
        'inventory_sha256' => inventory_sha, 'name_evidence_sha256' => Maintenance.digest(model), 'deriver_sha256' => Maintenance.file_sha(__FILE__),
        'classified_tags' => 0, 'classified_tags_sha256' => Maintenance.digest([]), 'witness_group_count' => 0,
        'witness_groups_sha256' => Maintenance.digest([]), 'examples' => [], 'witness_groups' => [],
        'authority' => 'historical_namespace_naming_only', 'canonical_identity_established' => false }
      eligible = model && model['state'] == 'naming_evidence_only' && repository == REPOSITORY && model['build_prefix_proofs'].size >= 2
      return { 'by_tag' => {}, 'summary' => summary } unless eligible
      lower = model['baseline_core'].take(2)
      unresolved_targets = rows.select { |row| model['unresolved_published_tags'].key?(row['name']) }.to_h { |row| [row['peeled_sha'] || row['object_sha'], true] }
      witnesses = rows.filter_map { |row| witness(row, model) }.group_by { |row| row['peeled_sha'] || row['object_sha'] }.transform_values do |members|
        sorted = members.sort_by { |row| row['name'] }
        { 'count' => sorted.size, 'sha256' => Maintenance.digest(sorted), 'namespaces' => sorted.map { |row| row['namespace'] }.uniq.sort,
          'examples' => sorted.take(MAX_PROOFS) }
      end
      classified = {}; used = {}
      rows.each do |row|
        next if strict?(row['name'].delete_prefix('v')) || disposition(row['name'], model)
        namespace = historical_namespace(row['name'])
        next unless namespace && (namespace <=> lower) == -1
        target = row['peeled_sha'] || row['object_sha']; group = witnesses[target]
        # A contradictory publication vetoes the entire target, even when a
        # second clean-looking version name could otherwise corroborate it.
        next if unresolved_targets[target]
        # Equality is only an advertisement observation. Namespace agreement is
        # required too; no inferred alias enters canonical release/source binding.
        next unless group && group['namespaces'] == [namespace]
        classified[row['name']] = { 'tag' => row, 'namespace' => namespace, 'target_sha' => target,
          'witness_count' => group['count'], 'witnesses_sha256' => group['sha256'] }
        used[target] = group
      end
      membership = classified.values.sort_by { |row| row['tag']['name'] }
      groups = used.sort.map { |target, group| group.merge('target_sha' => target) }
      summary.merge!('state' => 'naming_evidence_only', 'classified_tags' => membership.size, 'classified_tags_sha256' => Maintenance.digest(membership),
        'witness_group_count' => groups.size, 'witness_groups_sha256' => Maintenance.digest(groups),
        'examples' => membership.take(MAX_PROOFS), 'witness_groups' => groups.take(MAX_PROOFS))
      { 'by_tag' => classified, 'summary' => summary }
    end

    def validate_binding!(model, repository, baseline)
      return unless model
      raise Failure, 'release_name_evidence_binding_changed' unless model['repository'].to_s.downcase == repository.downcase && model['baseline'] == baseline &&
        model['baseline_core'] == core(baseline.delete_prefix('v')) && model['deriver_sha256'] == Maintenance.file_sha(__FILE__)
    end

    def disposition(tag, model)
      return nil unless model && model['state'] == 'naming_evidence_only'
      return :historical_alias if model['historical_aliases'].key?(tag)
      return :unresolved_publication if model['unresolved_published_tags'].key?(tag)
      value = build_version(tag)
      return nil unless value && model['build_prefix_proofs'].size >= 2
      # Same-core prereleases cannot borrow the baseline's source identity, even
      # when a version comparator orders their label before the selected RC.
      comparison = core(value) <=> model['baseline_core']
      comparison == -1 ? :historical_build : comparison.zero? ? :same_core_build : :newer_core_build
    end
  end
end
