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
