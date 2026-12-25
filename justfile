alias l := lint
alias t := test

default:
    @just --list

shellcheck:
    shellcheck scripts/*.sh

typos:
    typos

audit-workflows:
    zizmor --offline --persona=auditor .

lint: shellcheck typos audit-workflows

# Smoke-test cold download, warm tool-cache reuse, and validate-config locally
test version="latest":
    #!/usr/bin/env bash
    set -euo pipefail
    tmp="$(mktemp -d)"
    trap 'rm -rf "${tmp}"' EXIT
    export RUNNER_TOOL_CACHE="${tmp}/cache"
    export RUNNER_TEMP="${tmp}/temp"
    export GITHUB_PATH="${tmp}/path"
    export GITHUB_OUTPUT="${tmp}/output"
    mkdir -p "${RUNNER_TOOL_CACHE}" "${RUNNER_TEMP}"
    touch "${GITHUB_PATH}" "${GITHUB_OUTPUT}"

    GROMA_VERSION={{ quote(version) }} bash scripts/install.sh
    ver="$(grep '^version=' "${GITHUB_OUTPUT}" | tail -n 1 | cut -d= -f2)"
    bin="$(grep '^binary-path=' "${GITHUB_OUTPUT}" | tail -n 1 | cut -d= -f2)"

    # Second run should hit the tool cache
    GROMA_VERSION="${ver}" bash scripts/install.sh

    printf 'schema_version = 1\n' > "${tmp}/groma.toml"
    GROMA_BIN="${bin}" GROMA_COMMAND=validate-config GROMA_CONFIG="${tmp}/groma.toml" bash scripts/run.sh

ci: lint test
