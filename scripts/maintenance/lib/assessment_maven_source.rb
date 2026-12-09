# frozen_string_literal: true

require_relative 'assessment_release_identity'
require 'rexml/document'

module Maintenance
  module AssessmentMavenSource
    module_function

    def project(body, group, artifact, version, failure:)
      raise Failure, failure + '_unsafe' if body.match?(/<!DOCTYPE|<!ENTITY/i)

      project = REXML::Document.new(body).root
      expected = { 'groupId' => group, 'artifactId' => artifact, 'version' => version }
      unless project&.name == 'project' && expected.all? { |key, value| project.get_elements(key).map(&:text) == [value] }
        raise Failure, failure + '_coordinate_mismatch'
      end
      project
    end

    def revision(project, repository, failure:)
      scm = project.get_elements('scm')
      raise Failure, failure + '_scm_unavailable' if scm.empty?
      raise Failure, failure + '_scm_ambiguous' if scm.size != 1

      source = 'https://github.com/' + repository
      official = [source, source + '.git', 'scm:git:' + source, 'scm:git:' + source + '.git',
        'scm:git:git@github.com:' + repository + '.git']
      fields = %w[url connection developerConnection].map { |key| scm.first.get_elements(key) }
      locations = fields.flatten.map(&:text)
      unless fields.all? { |nodes| nodes.size <= 1 } && locations.any? && locations.all? { |value| official.include?(value) }
        raise Failure, failure + '_repository_unproven'
      end
      revisions = scm.first.get_elements('tag').map(&:text)
      unless revisions.size == 1 && revisions.first&.match?(AssessmentReleaseIdentity::SHA)
        raise Failure, failure + '_immutable_revision_unavailable'
      end
      revisions.first
    end
  end
end
