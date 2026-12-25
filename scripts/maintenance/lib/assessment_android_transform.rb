# frozen_string_literal: true

require_relative 'assessment_compiler_libraries'

module Maintenance
  module AssessmentAndroidTransform
    BUILD = '_android-app_buildAndroidDebug'
    TASK = ':android-app:mergeDebugNativeLibs'
    ACTION = 'com.android.build.gradle.internal.dependency.ExtractAarTransform'
    ARTIFACT = 'android-sdk-13.3.0'
    INPUT = "{home}/Library/Caches/JetBrains/Kotlin/.m2.cache/org/maplibre/gl/android-sdk/13.3.0/#{ARTIFACT}.aar"
    MEMBER = 'jni/arm64-v8a/libmaplibre.so'
    MERGED = "{work}/build/tasks/#{BUILD}/gradle-project/build/_android-app/intermediates/merged_native_libs/debug/mergeDebugNativeLibs/out/lib/arm64-v8a/libmaplibre.so"
    MARKER = "o/#{ARTIFACT}\n"
    MAX_MEMBER_BYTES = 16 * 1024 * 1024
    GAP = 'maplibre_android_transform_bytes_unproven'
    GRADLE_VERSIONS = %w[9.8.0 9.8.1].freeze
    PRODUCER_REASONS = %w[exact_transform_input_unavailable native_merge_execution_unproven
      native_merge_task_unobserved selected_transform_workspace_unbound transform_input_or_member_bytes_differ
      selected_transform_bytes_unavailable].freeze
    module_function

    def derive(packets)
      result = { 'scope' => 'maplibre_arm64_android_debug_native_merge', 'state' => 'incomplete' }
      builds = packets.select { |packet| packet.dig('data', 'generated_task') == BUILD }
      return result.merge('reason' => 'exact_android_debug_producer_unavailable') unless builds.one?

      packet = builds.first
      data = packet.fetch('data')
      row = data['maplibre_native_transform']
      return result.merge('reason' => 'transform_observation_unavailable') unless row
      if row['state'] == 'incomplete' && PRODUCER_REASONS.include?(row['reason'])
        return result.merge('reason' => row['reason'])
      end

      gradle = data.fetch('gradle')
      raise Failure, 'Unsupported native transform producer' unless GRADLE_VERSIONS.include?(gradle) && data['build_outcome'] == 'passed' &&
        packet['raw_sha256'].to_s.match?(/\A[0-9a-f]{64}\z/) && row.values_at('state', 'action', 'task') == ['observed', ACTION, TASK]

      workspace = row.fetch('workspace')
      input, member, output, merged = row.values_at('input', 'member', 'output', 'merged')
      raise Failure, 'Unbound native transform paths' unless workspace.to_s.match?(/\A[0-9a-f]{32}\z/) &&
        input['path'] == INPUT && member['path'] == MEMBER && merged['path'] == MERGED &&
        output['path'] == "{gradle-home}/caches/#{gradle}/transforms/#{workspace}/transformed/#{ARTIFACT}/#{MEMBER}"

      input_identity = input.fetch('identity')
      member_identity = member.fetch('identity')
      [input_identity, member_identity].each { |identity| AssessmentOwnership.identity!(identity) }
      raise Failure, 'Invalid native transform byte identity' unless input_identity['bytes'] <= AssessmentCompilerLibraries::MAPLIBRE_AAR_MAX &&
        member_identity['bytes'] <= MAX_MEMBER_BYTES && output.values_at('before', 'after') == [member_identity, member_identity] &&
        merged['identity'] == member_identity &&
        row['result_identity'] == { 'kind' => 'file', 'sha256' => Digest::SHA256.hexdigest(MARKER), 'bytes' => MARKER.bytesize }

      selected = BuildInputs.delegated!(data).select do |configuration|
        configuration.values_at('project', 'owner', 'configuration', 'state') == [':android-app', 'project', 'debugRuntimeClasspath', 'resolved']
      end
      archives = selected.flat_map { |configuration| configuration.fetch('artifacts') }.select do |artifact|
        artifact['name'] == "#{ARTIFACT}.aar" && artifact.dig('variant', 'attributes', 'artifactType') == 'aar'
      end
      raise Failure, 'Native transform input is not the selected runtime AAR' unless archives.one? && archives.first['identity'] == input_identity

      result.merge('state' => 'selected_transform_member_matches', 'source_raw_sha256' => packet['raw_sha256'],
        'receipt_sha256' => Maintenance.digest(row), 'input_identity' => input_identity, 'member_identity' => member_identity)
    rescue Failure, ArgumentError, KeyError, TypeError, NoMethodError
      result.merge('reason' => 'transform_receipt_unbound')
    end
  end
end
