#!/usr/bin/env bash

set -euo pipefail

# Hosted jobs cache Gradle dependencies, while daemon state starts fresh.
ci_guard_hosted_gradle_home() {
  local daemon_dir="${GRADLE_USER_HOME}/daemon"
  if [[ "${GITHUB_ACTIONS:-}" == true && ( -e "${daemon_dir}" || -L "${daemon_dir}" ) ]]; then
    printf 'Hosted Android job found pre-existing Gradle daemon state at %s\n' "${daemon_dir}" >&2
    return 1
  fi
}

ci_prepare_android_validation_job() {
  export MOBI_VALIDATION=1
  ci_detect_context
  export GRADLE_USER_HOME="${GRADLE_USER_HOME:-${CI_PROJECT_DIR}/.gradle-user-home}"
  ci_prepare_workspace
  ci_guard_hosted_gradle_home
  ci_set_java_home
  ci_resolve_android_sdk_root || true
  ci_configure_path
  ci_log_android_sdk_env
  # Synthetic local signing only; never read release credentials or rewrite versions.
  (
    cd "${CI_PROJECT_DIR}"
    ./scripts/ci/ensure_android_debug_signing_files.sh
  )
}

ci_prepare_android_job() {
  ci_detect_context
  export GRADLE_USER_HOME="${GRADLE_USER_HOME:-${CI_PROJECT_DIR}/.gradle-user-home}"
  ci_prepare_workspace
  ci_guard_hosted_gradle_home
  ci_set_java_home
  ci_resolve_android_sdk_root || true
  ci_bundle_install

  ci_log_android_sdk_env

  (
    cd "${CI_PROJECT_DIR}"
    ./scripts/ci/apply_android_version.sh
  )

  if [[ -n "${ANDROID_KEYSTORE_FILE:-}" || -n "${ANDROID_KEYSTORE_BASE64:-}" ]]; then
    ci_log "Android signing material detected"
    (
      cd "${CI_PROJECT_DIR}"
      ./scripts/ci/write_android_signing_files.sh
    )
  else
    case "${CI_ANDROID_SIGNING_MODE:-auto}" in
      debug-smoke)
        ci_log "Android signing material missing; generating local debug signing files for smoke flow"
        (
          cd "${CI_PROJECT_DIR}"
          ./scripts/ci/ensure_android_debug_signing_files.sh
        )
        ;;
      release)
        ci_log "Android signing material missing for release-oriented flow"
        ;;
      *)
        ci_log "Android signing material missing"
        ;;
    esac
  fi
}

ci_prepare_android_promotion_job() {
  ci_prepare_android_job
  export GOOGLE_PLAY_JSON_KEY_FILE="${CI_PROJECT_DIR}/google_play_api_key.json"

  (
    cd "${CI_PROJECT_DIR}"
    ./scripts/ci/write_google_play_key.sh "${GOOGLE_PLAY_JSON_KEY_FILE}" >/dev/null
  )
}

ci_cleanup_google_play_key() {
  rm -f "${CI_PROJECT_DIR}/google_play_api_key.json"
}
