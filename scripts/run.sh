#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "::error::groma-action: $*" >&2
  exit 1
}

main() {
  local bin="${GROMA_BIN:-groma}"
  local command="${GROMA_COMMAND:-run}"

  local -a args=(
    "--color" "${GROMA_COLOR:-auto}"
    "--log-format" "${GROMA_LOG_FORMAT:-pretty}"
  )

  case "${command}" in
    setup)
      exit 0
      ;;

    validate-config)
      unset GITHUB_TOKEN
      args+=("validate-config")
      if [[ -n "${GROMA_ACTION_CONFIG:-}" ]]; then
        args+=("--config" "${GROMA_ACTION_CONFIG}")
      fi
      ;;

    analyze)
      unset GITHUB_TOKEN
      local artifact_path="${GROMA_ARTIFACT_PATH:-groma-analysis.json}"
      if [[ "${artifact_path}" == *$'\n'* || "${artifact_path}" == *$'\r'* ]]; then
        fail "artifact-path must not contain newline characters"
      fi
      mkdir -p "$(dirname "${artifact_path}")"

      args+=("analyze" "--output" "${artifact_path}")
      if [[ -n "${GROMA_ACTION_CONFIG:-}" ]]; then
        args+=("--config" "${GROMA_ACTION_CONFIG}")
      fi
      if [[ -n "${GROMA_BASE_REF:-}" ]]; then
        args+=("--base" "${GROMA_BASE_REF}")
      fi
      if [[ -n "${GROMA_HEAD_SHA:-}" ]]; then
        args+=("--head" "${GROMA_HEAD_SHA}")
      fi
      if [[ -n "${GROMA_REVIEW_NUMBER:-}" ]]; then
        args+=("--review-number" "${GROMA_REVIEW_NUMBER}")
      fi

      if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
        printf 'artifact-path=%s\n' "${artifact_path}" >> "${GITHUB_OUTPUT}"
      fi
      ;;

    publish)
      local artifact_path="${GROMA_ARTIFACT_PATH:-}"
      [[ -n "${artifact_path}" ]] || fail "publish requires an analysis artifact path"
      [[ -f "${artifact_path}" ]] || fail "Analysis artifact not found at '${artifact_path}'"
      [[ -n "${GROMA_HEAD_SHA:-}" ]] || fail "publish requires 'head-sha' (or a workflow_run event)"

      args+=(
        "publish"
        "--artifact" "${artifact_path}"
        "--expected-head" "${GROMA_HEAD_SHA}"
        "--format" "${GROMA_FORMAT:-pretty}"
      )
      if [[ -n "${GROMA_ACTION_CONFIG:-}" ]]; then
        args+=("--config" "${GROMA_ACTION_CONFIG}")
      fi
      if [[ -n "${GROMA_REVIEW_NUMBER:-}" ]]; then
        args+=("--review-number" "${GROMA_REVIEW_NUMBER}")
      fi
      if [[ "${GROMA_DRY_RUN:-false}" == "true" ]]; then
        args+=("--dry-run")
      fi
      ;;

    run)
      [[ -n "${GROMA_REVIEW_NUMBER:-}" ]] || fail "run requires 'review-number' (or a pull_request event)"

      args+=(
        "run"
        "--review-number" "${GROMA_REVIEW_NUMBER}"
        "--format" "${GROMA_FORMAT:-pretty}"
      )
      if [[ -n "${GROMA_ACTION_CONFIG:-}" ]]; then
        args+=("--config" "${GROMA_ACTION_CONFIG}")
      fi
      if [[ "${GROMA_DRY_RUN:-false}" == "true" ]]; then
        args+=("--dry-run")
      fi
      ;;

    *)
      fail "Unknown command '${command}'. Expected one of: setup, validate-config, analyze, publish, run"
      ;;
  esac

  exec "${bin}" "${args[@]}"
}

main "$@"
