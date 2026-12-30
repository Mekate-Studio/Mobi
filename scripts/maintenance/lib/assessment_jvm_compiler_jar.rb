# frozen_string_literal: true

require_relative 'assessment_jvm_system_image'

module Maintenance
  module AssessmentJvmCompilerJar
    PROOF = 'jvm_compiler_defining_jar'
    CAPTURE = 'jvm_compiler_jar_observer_requested'
    GAP = 'jvm_compiler_defining_jar_bytes_unproven'
    MATCHED = 'selected_jvm_compiler_jar_matches_published_bytes'
    IMAGE_PROOFS = [AssessmentJvmSystemImage::PROOF, AssessmentJvmSystemImage::SHARED_PROOF, AssessmentJvmSystemImage::EXPORTER_PROOF].freeze
    SHA = /\A[a-f0-9]{64}\z/
    module_function

    def selection(jvm_images, version)
      result = { 'state' => 'incomplete', 'scope' => 'defining_jar_per_observed_kotlin_jvm_compiler_span', 'gaps' => [GAP] }
      version_spec = AssessmentCompilerLibraries::KOTLIN_COMPILER_JARS.values.find { |jar| jar['version'] == version }
      return result unless version_spec

      # The image binder already proves the executing PID, compiler module,
      # trace span and command window for each successful invocation.
      bindings = IMAGE_PROOFS.flat_map do |key|
        image = jvm_images.fetch(key)
        return result unless image['state'] == AssessmentJvmSystemImage::MATCHED

        image.fetch('bindings')
      end
      modules = AssessmentJvmSystemImage::ANDROID_MODULES + [AssessmentJvmSystemImage::EXPORTER_MODULE]
      return result unless bindings.map { |row| row.fetch('compiler_module') }.sort == modules.sort &&
        bindings.map { |row| row.values_at('trace_id', 'span_id') }.uniq.size == modules.size

      jars = bindings.map { |row| row.fetch('compiler_jar') }.uniq
      return result unless jars.one?

      observed = jars.first
      return result unless observed.values_at('name', 'bytes') == ["kotlin-compiler-embeddable-#{version}.jar", version_spec.fetch('bytes')] &&
        SHA.match?(observed['sha256'].to_s)

      result.merge('state' => 'selected', 'kotlin' => version, 'observed' => observed,
        'bindings' => bindings.map { |row| row.slice('trace_id', 'span_id', 'command', 'compiler_module') })
    rescue KeyError, TypeError, NoMethodError
      result
    end

    def bind(selection, references, phase:, now:, max_age_seconds:, registry: nil)
      return selection unless selection['state'] == 'selected'

      incomplete = selection.merge('state' => 'incomplete')
      jar = AssessmentCompilerLibraries::KOTLIN_COMPILER_JARS.fetch(phase)
      version = jar.fetch('version')
      url = AssessmentCompilerLibraries.kotlin_compiler_jar_url(version, registry)
      return incomplete unless selection['kotlin'] == version && max_age_seconds.is_a?(Integer) && max_age_seconds.positive?

      matched = references.select do |reference|
        reference.values_at('url', 'state', 'authority', 'range_proof_phase', 'extension') ==
          [url, 'collected', 'published_artifact_range_replay', phase, 'jar'] &&
          reference['identity'] == selection.fetch('observed').slice('sha256', 'bytes') &&
          reference.values_at('receipt_sha256', 'range_proof_sha256', 'range_proof_packet_sha256').all? { |digest| SHA.match?(digest.to_s) }
      end
      return incomplete unless matched.one?

      reference = matched.first
      retrieved = Time.iso8601(reference.fetch('retrieved_at'))
      return incomplete unless retrieved <= now && now - retrieved <= max_age_seconds

      selection.merge('state' => MATCHED, 'gaps' => [], 'publisher_reference' => reference.slice('url', 'identity', 'authority',
        'retrieved_at', 'receipt_sha256', 'range_proof_sha256', 'range_proof_packet_sha256'))
    rescue KeyError, ArgumentError, TypeError
      incomplete
    end
  end
end
