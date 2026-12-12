# frozen_string_literal: true

require 'rbconfig'

root = File.expand_path('../..', __dir__)
abort 'Provider trace contracts failed' unless system(RbConfig.ruby, File.join(root, 'scripts/maintenance/test_provider_trace.rb'), chdir: root)
%w[scripts/ci/test_cold_cache.rb scripts/ci/test_android_aab.rb scripts/ci/test_pr_gate.rb scripts/ci/test_ios_builder.rb scripts/dev/test_quality.rb scripts/dev/test_validate.rb scripts/maintenance/test_inventory.rb scripts/maintenance/test_executor.rb scripts/maintenance/test_kotlin_rehearsal.rb scripts/maintenance/test_support_policy.rb scripts/maintenance/test_compatibility.rb scripts/maintenance/test_watch.rb scripts/maintenance/test_release_assessment.rb scripts/maintenance/test_historical_families.rb scripts/maintenance/test_source_formats.rb scripts/maintenance/test_assessment_ownership.rb scripts/maintenance/test_compiler_plugin_owners.rb scripts/maintenance/test_compiler_classpaths.rb scripts/maintenance/test_compiler_libraries.rb scripts/maintenance/test_android_sdk_platform.rb scripts/maintenance/test_publication_queue.rb scripts/maintenance/test_upgrade_graph.rb scripts/maintenance/test_direct_roundtrip.rb scripts/maintenance/test_direct_resolution.rb scripts/maintenance/test_build_inputs.rb scripts/maintenance/test_plugin_attribution.rb scripts/maintenance/test_bundled_attribution.rb scripts/maintenance/test_adoption_gates.rb scripts/maintenance/test_jetifier_conditions.rb scripts/maintenance/test_risk_acceptance.rb scripts/maintenance/test_toolchain_risk_packet.rb].each do |suite|
  puts "[contracts] #{suite} (Ruby #{RUBY_VERSION})"
  exit 1 unless system(RbConfig.ruby, File.join(root, suite), chdir: root)
end
