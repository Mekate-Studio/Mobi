#!/usr/bin/env bash

set -euo pipefail

project_root="$(cd "$(dirname "$0")/../.." && pwd)"
classifier="${project_root}/scripts/ci/classify_changes.sh"
fixture_dir="$(mktemp -d "${TMPDIR:-/tmp}/mobi-classifier-tests.XXXXXX")"
trap 'rm -rf "${fixture_dir}"' EXIT

"${classifier}" --full >"${fixture_dir}/manual-full.output"
for flag in shared_tests android_tests ios_tests android_build ios_build full_validation; do
  grep -Fqx "${flag}=true" "${fixture_dir}/manual-full.output"
done
grep -Fqx 'docs_only=false' "${fixture_dir}/manual-full.output"
grep -Fqx 'assessment_only=false' "${fixture_dir}/manual-full.output"
grep -Fqx 'assessment_contracts=false' "${fixture_dir}/manual-full.output"

assert_output() {
  local fixture_name="$1"
  local expected_key="$2"
  local expected_value="$3"
  local output_file="${fixture_dir}/${fixture_name}.output"

  if ! grep -Fqx "${expected_key}=${expected_value}" "${output_file}"; then
    printf 'Fixture %s expected %s=%s\n' "${fixture_name}" "${expected_key}" "${expected_value}" >&2
    sed -n '1,80p' "${output_file}" >&2
    exit 1
  fi
}

run_fixture() {
  local fixture_name="$1"
  shift
  local options=()
  if [[ "${1:-}" == --assessment-routing ]]; then
    options+=("$1")
    shift
  fi
  local paths_file="${fixture_dir}/${fixture_name}.paths"
  local output_file="${fixture_dir}/${fixture_name}.output"

  printf '%s\n' "$@" >"${paths_file}"
  "${classifier}" "${options[@]+"${options[@]}"}" --paths-file "${paths_file}" >"${output_file}"
}

run_fixture docs docs/reference/mobile-architecture.md README.md
assert_output docs docs_only true
assert_output docs android_tests false
assert_output docs ios_build false

run_fixture hosted_docs --assessment-routing README.md
assert_output hosted_docs docs_only true
assert_output hosted_docs assessment_only false
assert_output hosted_docs assessment_contracts false

provenance_file=scripts/maintenance/lib/assessment_compiler_libraries.rb
run_fixture local_assessment "${provenance_file}"
assert_output local_assessment full_validation true
assert_output local_assessment assessment_contracts false
assert_output local_assessment assessment_only false

run_fixture hosted_assessment --assessment-routing "${provenance_file}" scripts/maintenance/test_publication_queue.rb docs/maintenance/release-assessment.md
assert_output hosted_assessment assessment_only true
assert_output hosted_assessment assessment_contracts true
for flag in docs_only shared_tests android_tests ios_tests android_build ios_build full_validation; do
  assert_output hosted_assessment "${flag}" false
done

run_fixture hosted_maintenance_queue --assessment-routing scripts/maintenance/lib/maintenance_queue.rb \
  scripts/maintenance/test_renovate_parity.rb docs/maintenance/release-assessment.md
assert_output hosted_maintenance_queue assessment_only true
assert_output hosted_maintenance_queue assessment_contracts true
for flag in shared_tests android_tests ios_tests android_build ios_build full_validation; do
  assert_output hosted_maintenance_queue "${flag}" false
done

metro_watch_paths=(
  scripts/maintenance/lib/assessment_adopted_metro.rb
  scripts/maintenance/lib/assessment_metro_archives.rb
  scripts/maintenance/lib/watch_history.rb
  scripts/maintenance/test_watch.rb
)
run_fixture hosted_metro_watch --assessment-routing "${metro_watch_paths[@]}" docs/maintenance/release-assessment.md
assert_output hosted_metro_watch assessment_only true
assert_output hosted_metro_watch assessment_contracts true
for flag in docs_only shared_tests android_tests ios_tests android_build ios_build full_validation; do
  assert_output hosted_metro_watch "${flag}" false
done

run_fixture local_metro_watch "${metro_watch_paths[@]}"
assert_output local_metro_watch assessment_only false
assert_output local_metro_watch assessment_contracts false
assert_output local_metro_watch full_validation true

for mixed_path in ios-app/src/Features/Home/HomeFeature.swift project.yaml   scripts/maintenance/assessment_cli.rb scripts/maintenance/lib/assessment_packet.rb; do
  run_fixture hosted_mixed --assessment-routing "${metro_watch_paths[@]}" "${mixed_path}"
  assert_output hosted_mixed assessment_only false
  assert_output hosted_mixed assessment_contracts true
  for flag in shared_tests android_tests ios_tests android_build ios_build full_validation; do
    assert_output hosted_mixed "${flag}" true
  done
done

run_fixture hosted_unlisted --assessment-routing scripts/maintenance/assessment_check.rb
assert_output hosted_unlisted assessment_only false
assert_output hosted_unlisted assessment_contracts false
assert_output hosted_unlisted full_validation true

run_fixture hosted_routing --assessment-routing .github/workflows/mobile-ci.yml
assert_output hosted_routing assessment_only false
assert_output hosted_routing assessment_contracts true
assert_output hosted_routing full_validation true

run_fixture shared_behavior shared-feature-home/src/HomeFeatureService.kt
assert_output shared_behavior shared_tests true
assert_output shared_behavior android_tests true
assert_output shared_behavior ios_tests true
assert_output shared_behavior android_build false
assert_output shared_behavior ios_build false

run_fixture android_logic android-app/src/home/HomePresenterStateProducer.kt
assert_output android_logic android_tests true
assert_output android_logic android_build false
assert_output android_logic ios_tests false

run_fixture ios_logic ios-app/src/Features/Home/HomeFeature.swift
assert_output ios_logic ios_tests true
assert_output ios_logic ios_build false
assert_output ios_logic android_tests false

run_fixture shared_ui shared-ui-home/src/HomeContent.kt
assert_output shared_ui android_build true
assert_output shared_ui ios_build true

run_fixture build_system project.yaml scripts/ci/run_job.sh
assert_output build_system full_validation true
assert_output build_system android_build true
assert_output build_system ios_build true

run_fixture unknown unexpected/new-surface.txt
assert_output unknown full_validation true

for manifest in android-app/module.yaml ios-app/module.yaml android-app/AndroidManifest.xml ios-app/Info.plist; do
  run_fixture manifest "${manifest}"
  assert_output manifest full_validation true
  assert_output manifest android_tests true
  assert_output manifest ios_tests true
  assert_output manifest android_build true
  assert_output manifest ios_build true
done

run_fixture dependencies ios-app/Dependencies/Package.swift quality-tools.json kotlin.bat justfile
assert_output dependencies full_validation true
run_fixture platform_behavior shared-feature-home/src@ios/Home.kt
assert_output platform_behavior android_tests true
assert_output platform_behavior ios_tests true
assert_output platform_behavior ios_build false
run_fixture empty
assert_output empty full_validation true

printf '%s\0' $'docs/new\nname.md' >"${fixture_dir}/nul.paths"
"${classifier}" --paths0-file "${fixture_dir}/nul.paths" >"${fixture_dir}/nul.output"
assert_output nul docs_only true
assert_output nul path_count 1
printf '%s\0' $'unknown/new\nname.kt' '-leading' >"${fixture_dir}/nul.paths"
"${classifier}" --paths0-file "${fixture_dir}/nul.paths" >"${fixture_dir}/nul.output"
assert_output nul full_validation true
assert_output nul path_count 2

printf 'Changed-path classifier fixtures passed.\n'
