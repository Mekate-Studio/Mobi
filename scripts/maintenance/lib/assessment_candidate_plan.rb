# frozen_string_literal: true

require_relative 'assessment_inventory'
require_relative 'assessment_release_names'
require_relative 'assessment_metro_candidate_compatibility'

module Maintenance
  module AssessmentCandidatePlan
    MEMBERS = %w[kotlin metro toolchain].freeze
    module_function

    def parse(value)
      pairs = value.to_s.split(',', -1).map { |entry| entry.split('=', 2) }
      unless pairs.size.between?(2, MEMBERS.size) && pairs.map(&:first).uniq.size == pairs.size &&
             pairs.all? { |name, version| MEMBERS.include?(name) && AssessmentReleaseNames.strict?(version) }
        raise Failure, 'Use --candidate-set with distinct kotlin, metro or toolchain entries of the form NAME=VERSION'
      end
      MEMBERS.filter_map { |name| pairs.find { |pair| pair.first == name } }.to_h
    end

    def build(inventory, candidates)
      baseline = inventory.fetch('baseline').slice(*MEMBERS)
      delegated = inventory.fetch('delegated_android')
      changed = candidates.reject { |name, version| baseline[name] == version }
      blockers = candidates.keys.filter_map { |name| "#{name}:baseline_unavailable" unless baseline[name] }
      blockers << 'coupled_set_requires_two_changes' if changed.size < 2
      if changed.key?('toolchain')
        blockers << 'toolchain_requires_delegated_gradle_pin_review'
      end
      groups = inventory.fetch('required_groupings')
      evidence = inventory.fetch('constraint_evidence').dup
      components = inventory.fetch('components')
      kotlin_modules = components.filter_map { |row| row['source'] if row['name'] == 'Kotlin compiler' }
      metro_modules = components.filter_map { |row| row['source'] if row['name'] == 'dev.zacsweers.metro:compiler' }
      shared_modules = kotlin_modules & metro_modules
      unless shared_modules.empty?
        evidence << { 'components' => %w[kotlin metro], 'relation' => 'metro_plugin_runs_in_the_selected_kotlin_compiler',
          'declarations' => shared_modules.sort }
      end
      plan = { 'state' => blockers.empty? ? 'requires_paired_qualification' : 'blocked',
        'baseline' => baseline, 'candidate' => baseline.merge(candidates), 'changed' => changed,
        'delegated_android' => delegated, 'groupings' => groups, 'constraint_evidence' => evidence,
        'qualification_scope' => 'one_combined_diff_against_the_current_baseline',
        'qualification_order' => blockers.empty? ? %w[unchanged_baseline combined_candidate] : [],
        'blockers' => blockers, 'adoption_authorized' => false }
      if changes_metro_pair?(baseline, changed)
        pair = plan.fetch('candidate').slice('metro', 'kotlin')
        plan['metro_compatibility'] = pair.merge('state' => 'requires_publisher_evidence')
      end
      plan
    end

    def changes_metro_pair?(baseline, changes)
      %w[metro kotlin].any? { |name| changes.key?(name) && changes[name] != baseline[name] }
    end

    def plan_pair(baseline, changes, document)
      pair = baseline.merge(changes).slice('metro', 'kotlin')
      gate = AssessmentMetroCandidateCompatibility.evaluate(pair, document)
      { 'state' => gate['state'] == 'complete' ? 'requires_paired_qualification' : 'blocked',
        'baseline' => baseline.slice('metro', 'kotlin'), 'candidate' => pair,
        'metro_compatibility' => gate, 'blockers' => gate.fetch('gaps'), 'adoption_authorized' => false }
    end

    def bind_metro_compatibility(plan, gate)
      blockers = plan.fetch('blockers') | gate.fetch('gaps')
      result = plan.merge('metro_compatibility' => gate, 'blockers' => blockers)
      result.merge!('state' => 'blocked', 'qualification_order' => []) unless blockers.empty?
      result
    end

    # Apply each existing family adapter to a private intermediate source. The
    # final patch has one edit per path, even when both families edit a module.
    def prepare(source, entries, http:)
      source.verify!
      edits = nil
      Dir.mktmpdir('mobi-candidate-set-') do |copy|
        source.copy_to(copy)
        source.verify_copy!(copy)
        view = Struct.new(:root, :files).new(File.realpath(copy), source.files.transform_values(&:dup))
        changed = {}
        entries.each do |name, member|
          AssessmentPatch.prepare(view, name, member.fetch('baseline'), member.fetch('release'),
            member.fetch('interval'), http: http).each do |edit|
            path = edit.fetch('path')
            content = edit.fetch('content')
            raise Failure, 'Candidate member patch preimage changed' unless view.files.fetch(path)['sha256'] == edit.fetch('before_sha256')

            File.binwrite(File.join(copy, path), content)
            view.files.fetch(path)['sha256'] = edit.fetch('after_sha256')
            changed[path] = content
          end
        end
        source.verify_copy!(copy, expected: view.files)
        edits = changed.sort.map { |path, text| AssessmentPatch.edit(source, path, text) }
      end
      source.verify!
      edits
    end
  end
end
