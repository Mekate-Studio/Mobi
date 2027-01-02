# frozen_string_literal: true

require_relative 'assessment_selected_embedded_replay'
require_relative 'assessment_toolchain_source_impact'

module Maintenance
  # Verify the retained body and replay the recorded authority without a live
  # transport. Both phase receipts and the packet summary bind the result.
  module AssessmentEmbeddedPublisherVerification
    PUBLISHER = AssessmentEmbeddedPublisher
    CLASSES = AssessmentEmbeddedClasses
    PHASES = %w[baseline candidate].freeze
    METADATA = %w[url identity retained_from_packet_sha256 publisher_receipt_sha256 publisher_receipt].freeze
    module_function

    def verify!(root, directory, row, report, now:, max_age:)
      qualification = row.fetch('stages').fetch('qualification')
      native = qualification.fetch('run_id')
      files = row.dig('stages', 'evidence', 'files') || {}
      summaries = row.dig('stages', 'security', 'advisories') || {}
      comparisons = PHASES.to_h do |phase|
        name = "native/#{native}/assessment-advisories-#{phase}.json"
        data = read_bound(directory, files, name)
        attribution = data&.fetch('embedded_class_attribution', nil)
        proofs = attribution&.fetch('publisher_revalidations', nil)
        digest = summaries.dig(phase, 'embedded_class_attribution', 'publisher_revalidations_sha256')
        if proofs || digest
          unless proofs.is_a?(Array) && proofs.size.between?(1, CLASSES::MAX_PUBLICATIONS + CLASSES::MAX_WRAPPER_PROBES + CLASSES::MAX_VARIANT_PROBES) &&
                 Maintenance.digest(proofs) == digest && summaries.dig(phase, 'receipt_sha256') == files[name]
            raise Failure, 'Embedded publisher proof differs from its bound phase receipt'
          end
        end
        [phase, { 'proofs' => proofs, 'archives' => attribution&.fetch('archives', []) }]
      end
      paired = comparisons.values.map { |phase| phase.fetch('proofs') }
      return if paired.all?(&:nil?)
      unless paired.first && paired.first == paired.last && paired.first.uniq { |proof| proof.fetch('url') }.size == paired.first.size
        raise Failure, 'Embedded publisher proof differs between the paired phases'
      end

      evidence = File.join(directory, 'evidence')
      raise Failure, 'Embedded publisher evidence directory changed' unless File.realpath(evidence) == evidence

      ledger = verify_ledger!(evidence, report)
      reader = AssessmentSelectedEmbeddedReplay::RecordedHTTP.new(directory, ledger, now, max_age)
      has_signatures = paired.first.any? { |proof| proof['authority'] == 'published_openpgp_signature' }
      context = signature_context(root, directory, qualification, files) if has_signatures
      paired.first.each do |proof|
        verify_proof!(reader, proof, comparisons, context, max_age)
      end
    end

    def verify_ledger!(evidence, report)
      ledger = AssessmentToolchainSourceImpact.ledger(File.join(evidence, 'provider-budget.json'))
      keys = %w[run_id git source_sha256 policy_sha256]
      limits = [AssessmentPublicationQueue::ASSESSMENT_REQUESTS, AssessmentPublicationQueue::ASSESSMENT_BYTES]
      deadline = Time.iso8601(ledger.fetch('deadline_at'))
      unless ledger.fetch('binding').values_at(*keys) == report.values_at(*keys) &&
             ledger.values_at('request_limit', 'byte_limit') == limits &&
             ledger.values_at('requests', 'charged_bytes', 'receipts') ==
               report.values_at('provider_requests', 'provider_charged_bytes', 'provider_evidence') &&
             %w[requests charged_bytes].zip(limits).all? { |key, limit| ledger.fetch(key).is_a?(Integer) && ledger.fetch(key).between?(0, limit) } &&
             ledger.fetch('receipts').all? { |receipt| Time.iso8601(receipt.fetch('retrieved_at')) <= deadline }
        raise Failure, 'Embedded publisher proof differs from its provider ledger'
      end
      ledger
    end

    def read_bound(directory, files, name)
      return unless files.key?(name)

      AssessmentClasspathReplay.native_json(directory, name, files)
    end

    def signature_context(root, directory, qualification, files)
      native = qualification.fetch('run_id')
      execution = qualification.dig('binding', 'execution_files').to_h { |entry| entry.values_at('name', 'sha256') }
      AssessmentPacket.reference!(PUBLISHER::VERIFIER, execution.fetch(File.basename(PUBLISHER::VERIFIER)))
      PHASES.each do |phase|
        prefix = "native/#{native}/steps/#{phase}-toolchain-mobile/"
        tools = read_bound(directory, files, prefix + 'embedded-publisher-tools.json')
        next unless tools
        raise Failure, 'Embedded publisher verification tools changed' unless tools == PUBLISHER::GRADLE_JARS

        resources = read_bound(directory, files, prefix + 'native-resources.json')
        java_home = resources.fetch('java_home')
        AssessmentPacket.reference!(File.join(java_home, 'bin/java'), execution.fetch('java'))
        control = File.join(root, '.maintenance', 'runs-release-assessment', native, 'steps', phase + '-toolchain-mobile')
        return { 'java_home' => java_home, 'publisher_tools' => File.join(control, PUBLISHER::TOOL_DIRECTORY) }
      end
      raise Failure, 'Embedded publisher signature verification tools missing'
    rescue KeyError, TypeError, NoMethodError
      raise Failure, 'Embedded publisher signature verification tools missing or changed'
    end

    def verify_proof!(reader, proof, comparisons, context, max_age)
      url, identity, original, donor = proof.values_at('url', 'identity', 'publisher_receipt', 'retained_from_packet_sha256')
      unless url.is_a?(String) && url.end_with?('.jar') && AssessmentRetainedProvider::MAVEN.match?(url) &&
             AssessmentPacket::SHA.match?(donor.to_s) && original.is_a?(Hash) &&
             proof.fetch('publisher_receipt_sha256') == Maintenance.digest(original) &&
             identity == original.slice('sha256', 'bytes') && CLASSES.direct_publisher_response?(original, url) &&
             identity['bytes'].is_a?(Integer) && identity['bytes'].between?(1, AssessmentCompilerLibraries::MAX_BODY)
        raise Failure, 'Embedded publisher retained receipt changed'
      end
      sha = identity.fetch('sha256')
      path = File.join(reader.output, sha + '.body')
      AssessmentPacket.reference!(path, sha)
      raise Failure, 'Embedded publisher body size changed' unless File.size(path) == identity.fetch('bytes')

      authority = case proof['authority']
                  when 'published_openpgp_signature'
                    PUBLISHER.signed_body(reader, url, File.binread(path), context, max_age, key_url: proof.fetch('key_url'))
                  when 'published_archive_packaging_member_ranges'
                    verify_wrapper!(url, identity, comparisons)
                    PUBLISHER.netty_packaging(reader, url, path, identity)
                  when nil
                    checksum = CLASSES.revalidate_publisher_checksum(reader, url, original, max_age)
                    checksum && { 'checksum_url' => checksum.fetch('url'), 'checksum_receipt_sha256' => Maintenance.digest(checksum) }
                  end
      unless authority && authority == proof.except(*METADATA)
        raise Failure, 'Embedded publisher authority does not match the recorded proof'
      end
    end

    def verify_wrapper!(url, identity, comparisons)
      match = PUBLISHER::NETTY.match(url)
      wrapper = { 'group' => 'io.netty', 'name' => 'netty-common', 'version' => match[1] } if match
      selected = comparisons.values.flat_map { |phase| phase.fetch('archives') }.any? do |archive|
        archive.values_at('publisher_wrapper', 'identity') == [wrapper, identity]
      end
      raise Failure, 'Netty range proof is outside the paired wrapper selection' unless match && selected
    end
  end
end
