# frozen_string_literal: true

require_relative 'assessment_release_names'

module Maintenance
  # Calibrated grammars describe old namespaces, never canonical versions.
  module AssessmentHistoricalFamilies
    MODEL_LIMIT = 16
    REQUIRED_TARGETS = 2
    GRAMMARS = {
      'short-build' => /\Abuild-\d+\.\d+-(?:M|RC|Beta)\d*(?:-(?:eap|release|dev|candidate)-\d+)?\z/i,
      'milestone-dotted-ide' => /\AM\d+(?:\.\d+)?_?\/\d+\.\d+(?:\.\d+)*(?:\.prepare)?\.Idea\d+(?:\.\d+)*-\d+(?:\.\d+)*\z/i,
      'beta-qualified-ide' => /\Abeta\d+_?\/\d+\.\d+\.\d+-(?:beta|rc|dev)-\d+-(?:IJ|Idea|Studio)\d+(?:\.\d+)*-\d+-(?:\d+(?:\.\d+)*|relay)\z/i,
      'milestone-qualified-ide' => /\AM\d+(?:\.\d+)?_?\/\d+\.\d+\.\d+-(?:beta|rc|dev)-\d+-(?:IJ|Idea|Studio)\d+(?:\.\d+)*-\d+-(?:\d+(?:\.\d+)*|relay)\z/i,
      'rc-qualified-ide' => /\Arc(?:_?\/)?\d+\.\d+\.\d+-(?:beta|rc|dev)-\d+-(?:IJ|Idea|Studio)\d+(?:\.\d+)*-\d+-(?:\d+(?:\.\d+)*|relay)\z/i,
      'numeric-directory-ide' => /\A\d+\.\d+\.\d+_\/\d+\.\d+\.\d+-(?:beta|rc|dev)-\d+-(?:IJ|Idea|Studio)\d+(?:\.\d+)*-\d+-(?:\d+(?:\.\d+)*|relay)\z/i,
      'short-milestone-ide' => /\A\d+\.\d+-M\d+(?:-candidate)?-(?:IJ|Idea|Studio)\d+(?:\.\d+)*-\d+-\d+(?:\.\d+)*\z/i,
      'idea-prefix' => /\Aidea\d+-\d+\.\d+\.\d+\z/i
    }.freeze
    module_function

    def limits
      { 'models' => MODEL_LIMIT, 'independent_targets' => REQUIRED_TARGETS, 'examples_per_list' => AssessmentReleaseNames::MAX_PROOFS }
    end

    def grammar(tag)
      return nil unless tag.is_a?(String) && tag.bytesize <= 1024 && tag.ascii_only?
      GRAMMARS.find { |_id, pattern| tag.match?(pattern) }&.first
    end

    def collect(rows, names, repository, baseline, inventory_sha)
      mod = AssessmentReleaseNames
      direct = mod.source_aliases(rows, names, repository, baseline, inventory_sha)
      binding = { 'repository' => repository, 'baseline' => baseline, 'inventory_sha256' => inventory_sha,
        'name_evidence_sha256' => Maintenance.digest(names), 'source_aliases_sha256' => Maintenance.digest(direct), 'deriver_sha256' => Maintenance.file_sha(__FILE__) }
      summary = binding.merge('state' => 'uncorroborated', 'limits' => limits, 'gaps' => [],
        'eligible_model_count' => 0, 'model_count' => 0, 'models' => [], 'models_sha256' => Maintenance.digest([]),
        'classified_tags' => 0, 'classified_tags_sha256' => Maintenance.digest([]), 'examples' => [],
        'authority' => 'historical_namespace_naming_only', 'canonical_identity_established' => false)
      groups = direct['by_tag'].values.group_by { |proof| [grammar(proof['tag']['name']), proof['namespace']] }
      models = groups.filter_map do |(id, namespace), proofs|
        next unless id
        sorted = proofs.sort_by { |proof| proof['tag']['name'] }
        independent = sorted.uniq { |proof| proof['target_sha'] }
        next unless independent.size >= REQUIRED_TARGETS
        { 'grammar' => id, 'namespace' => namespace, 'scope_sha256' => Maintenance.digest(binding),
          'direct_proof_count' => sorted.size, 'independent_target_count' => independent.size,
          'proofs_sha256' => Maintenance.digest(sorted), 'targets_sha256' => Maintenance.digest(independent.map { |proof| proof['target_sha'] }.sort),
          'proofs' => independent.take(mod::MAX_PROOFS) }
      end.sort_by { |model| [model['grammar'], *model['namespace']] }
      summary['eligible_model_count'] = models.size
      summary['eligible_models_sha256'] = Maintenance.digest(models)
      # Refuse the whole inference layer on overflow. Direct observations remain
      # intact; a truncated model list must never look like complete coverage.
      if models.size > MODEL_LIMIT
        summary.merge!('state' => 'incomplete', 'gaps' => ['historical_namespace_family_model_limit'])
        return { 'direct' => direct, 'family' => { 'by_tag' => {}, 'summary' => summary } }
      end
      by_scope = models.to_h { |model| [[model['grammar'], model['namespace']], model] }
      known = rows.filter_map { |row| mod.witness(row, names) }.group_by { |row| row['peeled_sha'] || row['object_sha'] }.transform_values { |members| members.map { |row| row['namespace'] }.uniq }
      vetoed = rows.select { |row| names && names.fetch('unresolved_published_tags').key?(row['name']) }.to_h { |row| [row['peeled_sha'] || row['object_sha'], true] }
      classified = {}
      rows.each do |row|
        next if mod.strict?(row['name'].delete_prefix('v')) || mod.disposition(row['name'], names) || direct['by_tag'].key?(row['name'])
        namespace = mod.historical_namespace(row['name']); id = grammar(row['name']); model = by_scope[[id, namespace]]
        next unless model && (namespace <=> mod.core(baseline.delete_prefix('v')).take(2)) == -1
        target = row['peeled_sha'] || row['object_sha']
        # Calibration cannot override stronger target/publication evidence.
        next if vetoed[target] || known[target] && known[target] != [namespace]
        classified[row['name']] = { 'tag' => row, 'grammar' => id, 'namespace' => namespace, 'target_sha' => target,
          'model_sha256' => Maintenance.digest(model), 'precision' => 'historical_namespace_only' }
      end
      membership = classified.values.sort_by { |proof| proof['tag']['name'] }
      summary.merge!('state' => models.empty? ? 'uncorroborated' : 'naming_evidence_only', 'model_count' => models.size, 'models' => models,
        'models_sha256' => Maintenance.digest(models), 'classified_tags' => membership.size,
        'classified_tags_sha256' => Maintenance.digest(membership), 'examples' => membership.take(mod::MAX_PROOFS))
      { 'direct' => direct, 'family' => { 'by_tag' => classified, 'summary' => summary } }
    end
  end
end
