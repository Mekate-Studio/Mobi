#!/usr/bin/env bash

set -euo pipefail

usage() {
  printf 'Usage: %s [--assessment-routing] [--full | --paths-file <path> | --paths0-file <path> | <base-revision> <head-revision>]\n' "$0" >&2
}

assessment_routing=false
if [[ "${1:-}" == --assessment-routing ]]; then
  assessment_routing=true
  shift
fi

paths_file=""
read_options=(-d $'\n')

if [[ "${1:-}" == "--full" && $# -eq 1 ]]; then
  paths_file="$(mktemp "${TMPDIR:-/tmp}/mobi-full-validation.XXXXXX")"
  trap 'rm -f "${paths_file}"' EXIT
elif [[ "${1:-}" == "--paths-file" || "${1:-}" == "--paths0-file" ]]; then
  [[ "$1" != --paths0-file ]] || read_options=(-d '')
  paths_file="${2:-}"
  if [[ -z "${paths_file}" || $# -ne 2 ]]; then
    usage
    exit 2
  fi
elif [[ $# -eq 2 ]]; then
  base_revision="$1"
  head_revision="$2"
  paths_file="$(mktemp "${TMPDIR:-/tmp}/mobi-changed-paths.XXXXXX")"
  trap 'rm -f "${paths_file}"' EXIT
  git diff --name-only --no-renames --no-ext-diff --no-textconv -z "${base_revision}" "${head_revision}" -- >"${paths_file}"
  read_options=(-d '')
else
  usage
  exit 2
fi

if [[ ! -f "${paths_file}" ]]; then
  printf 'Changed-path input does not exist: %s\n' "${paths_file}" >&2
  exit 2
fi

docs_only=true
shared_tests=false
android_tests=false
ios_tests=false
android_build=false
ios_build=false
full_validation=false
assessment_paths=false
assessment_contracts=false
assessment_only=false
path_count=0

select_full_validation() {
  docs_only=false
  shared_tests=true
  android_tests=true
  ios_tests=true
  android_build=true
  ios_build=true
  full_validation=true
}

while IFS= read -r "${read_options[@]}" changed_path || [[ -n "${changed_path}" ]]; do
  [[ -n "${changed_path}" ]] || continue
  path_count=$((path_count + 1))

  case "${changed_path}" in
    scripts/maintenance/assessment_library_member.py|\
    scripts/maintenance/lib/assessment_adopted_metro.rb|\
    scripts/maintenance/lib/assessment_compiler_libraries.rb|\
    scripts/maintenance/lib/assessment_completion.rb|\
    scripts/maintenance/lib/assessment_metro_archives.rb|\
    scripts/maintenance/lib/assessment_publication_queue.rb|\
    scripts/maintenance/lib/maintenance_queue.rb|\
    scripts/maintenance/lib/release_assessment.rb|\
    scripts/maintenance/lib/watch_history.rb|\
    scripts/maintenance/test_compiler_libraries.rb|\
    scripts/maintenance/test_publication_queue.rb|\
    scripts/maintenance/test_renovate_parity.rb|\
    scripts/maintenance/test_release_assessment.rb|\
    scripts/maintenance/test_watch.rb)
      if [[ "${assessment_routing}" == true ]]; then
        assessment_paths=true
        assessment_contracts=true
      else
        select_full_validation
      fi
      ;;

    .github/workflows/mobile-ci.yml|scripts/ci/classify_changes.sh|scripts/ci/test_classify_changes.sh|\
    scripts/ci/check_pr_gate.sh|scripts/ci/test_pr_gate.rb|scripts/ci/test_assessment_contracts.rb)
      assessment_contracts="${assessment_routing}"
      select_full_validation
      ;;

    project.yaml|kotlin|kotlin.bat|justfile|Justfile|Gemfile|Gemfile.lock|.ruby-version|quality-tools.json|gradle/*|gradle-bridge/*|fastlane/*|scripts/*|.github/workflows/*|*/module.yaml|android-app/AndroidManifest.xml|ios-app/Info.plist|ios-app/Dependencies/*|ios-app/module.xcodeproj/*)
      select_full_validation
      ;;

    README.md|CONTRIBUTING.md|SECURITY.md|CODE_OF_CONDUCT.md|LICENSE*|NOTICE*|docs/*|openspec/*|.github/ISSUE_TEMPLATE/*|.github/PULL_REQUEST_TEMPLATE*)
      ;;

    shared-core/src/*|shared-core/test/*|shared-core/src@*/*|shared-core/test@*/*|shared-feature-*/src/*|shared-feature-*/test/*|shared-feature-*/src@*/*|shared-feature-*/test@*/*)
      docs_only=false
      shared_tests=true
      android_tests=true
      ios_tests=true
      ;;

    android-app/test/*)
      docs_only=false
      android_tests=true
      ;;

    android-app/src/*Presenter*|android-app/src/*StateProducer*|android-app/src/*Screen.kt)
      docs_only=false
      android_tests=true
      ;;

    android-app/src/*|android-app/resources/*)
      docs_only=false
      android_tests=true
      android_build=true
      ;;

    ios-app/tests/*)
      docs_only=false
      ios_tests=true
      ;;

    ios-app/src/*Feature*.swift|ios-app/src/*Client.swift|ios-app/src/*Loadable.swift)
      docs_only=false
      ios_tests=true
      ;;

    ios-app/src/*|ios-app/resources/*)
      docs_only=false
      ios_tests=true
      ios_build=true
      ;;

    shared-ios-app/*)
      docs_only=false
      ios_tests=true
      ios_build=true
      ;;

    shared-di/*|shared-ui-*/*)
      docs_only=false
      shared_tests=true
      android_tests=true
      ios_tests=true
      android_build=true
      ios_build=true
      ;;

    *)
      printf 'Unrecognized changed path; selecting full validation: %s\n' "${changed_path}" >&2
      select_full_validation
      ;;
  esac
done <"${paths_file}"

if [[ "${path_count}" -eq 0 ]]; then
  printf 'No changed paths were resolved; selecting full validation.\n' >&2
  select_full_validation
fi

# Keep the full selection when assessment files accompany any non-documentation change.
if [[ "${assessment_paths}" == true ]]; then
  if [[ "${docs_only}" == true ]]; then
    docs_only=false
    assessment_only=true
  else
    select_full_validation
  fi
fi

emit_output() {
  local key="$1"
  local value="$2"

  printf '%s=%s\n' "${key}" "${value}"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    printf '%s=%s\n' "${key}" "${value}" >>"${GITHUB_OUTPUT}"
  fi
}

emit_output docs_only "${docs_only}"
emit_output assessment_only "${assessment_only}"
emit_output assessment_contracts "${assessment_contracts}"
emit_output shared_tests "${shared_tests}"
emit_output android_tests "${android_tests}"
emit_output ios_tests "${ios_tests}"
emit_output android_build "${android_build}"
emit_output ios_build "${ios_build}"
emit_output full_validation "${full_validation}"
emit_output path_count "${path_count}"
