# frozen_string_literal: true

require_relative '../adapters/kotlin'
require_relative '../adapters/kotlin_watch'
require_relative 'assessment_kotlin_tuple'
require_relative 'dependency_sources'

module Maintenance
  module AssessmentInventory
    METRO = %w[dev.zacsweers.metro:runtime dev.zacsweers.metro:compiler].freeze
    DELEGATION = 'scripts/ci/delegated_kotlin.rb'
    NATIVE_CI = '.github/workflows/mobile-ci.yml'
    module_function

    def aligned_version(components, names)
      versions = names.map do |name|
        components.select { |row| row['name'] == name }.map { |row| row['version'] }.uniq
      end
      return unless versions.all?(&:one?) && versions.flatten.uniq.one?

      versions.first.first
    end

    def scalar(source, path, pattern)
      return unless source.files.key?(path)

      matches = File.read(File.join(source.root, path)).scan(pattern).flatten
      matches.first if matches.one?
    end

    def capture(source)
      snapshot = Kotlin.new(source.root, source.files, {}, {}).repository_inventory
      components = snapshot.fetch('components')
      companions = ['Kotlin compiler', *AssessmentKotlinTuple::COMPANIONS.map { |name| "org.jetbrains.kotlin:#{name}" }]
      # Preserve the pin ordering used to bind scheduled history.
      baseline = {
        'toolchain' => aligned_version(components, ['Kotlin Toolchain']),
        'metro' => aligned_version(components, METRO),
        'kotlin' => aligned_version(components, companions)
      }.merge(ReleaseWatch.new.swift_versions(source))
      gaps = baseline.filter_map { |name, value| "#{name}:missing_or_conflicting_declarations" unless value }
      gaps.concat(%w[delegated_agp_selected_version_unavailable native_selected_graph_unavailable])
      declarations = DependencySources.new(source, snapshot).capture
      delegated = {
        'gradle' => scalar(source, DELEGATION, /^  VERSION = '([\d.]+)'$/),
        'jdk_ci_selector' => scalar(source, NATIVE_CI, /^  NATIVE_CI_JAVA_VERSION: '([^']+)'$/),
        'agp' => nil
      }
      source.verify!
      snapshot.merge('schema' => 1, 'state' => 'inventory_recorded',
        'source_sha256' => Maintenance.digest(source.files), 'baseline' => baseline,
        'delegated_android' => delegated,
        'required_groupings' => [
          { 'family' => 'kotlin', 'members' => companions, 'source' => 'scripts/maintenance/lib/assessment_kotlin_tuple.rb' },
          { 'family' => 'metro', 'members' => METRO, 'source' => 'scripts/maintenance/adapters/assessment_qualification.rb' }
        ],
        'constraint_evidence' => [
          { 'components' => %w[toolchain gradle], 'relation' => 'bootstrap_pin_review_required_on_toolchain_change', 'source' => DELEGATION },
          { 'components' => %w[gradle agp jdk], 'relation' => 'selected_android_tuple_proof_required', 'source' => NATIVE_CI }
        ],
        'dependency_occurrences' => declarations.fetch('entries'),
        'gaps' => gaps + declarations.fetch('gaps'),
        'adoption_authorized' => false)
    rescue Quality::Failure => error
      raise Failure, "Repository inventory unavailable: #{error.message}"
    end
  end
end
