alias l := lint
alias t := test

default:
    @just --list

shellcheck:
    shellcheck scripts/*.sh

fmt:
    shfmt -d -i 2 -ci -bn -sr scripts/*.sh

fmt-fix:
    shfmt -w -i 2 -ci -bn -sr scripts/*.sh

actionlint:
    # actionlint does not recognize GitHub's `$/` self-repository syntax yet
    actionlint -ignore 'specifying action "\$/" in invalid format'

typos:
    typos

audit-workflows:
    zizmor --offline --persona=auditor .

lint: shellcheck fmt actionlint typos audit-workflows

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
    GROMA_BIN="${bin}" GROMA_COMMAND=validate-config GROMA_ACTION_CONFIG="${tmp}/groma.toml" bash scripts/run.sh
    # Also test auto-discovery with empty GROMA_ACTION_CONFIG (matching default action input)
    mkdir -p "${tmp}/repo"
    printf 'schema_version = 1\n' > "${tmp}/repo/.groma.toml"
    (cd "${tmp}/repo" && GROMA_BIN="${bin}" GROMA_COMMAND=validate-config GROMA_ACTION_CONFIG="" bash "${OLDPWD}/scripts/run.sh")

ci: lint test

# Tag vX.Y.Z on trunk, move the floating vX major tag, push both, and create a draft GitHub Release
release version="":
    #!/usr/bin/env bash
    set -euo pipefail

    version={{ quote(version) }}
    if [ -z "${version}" ]; then
        read -r -p "Release version (e.g. 1.0.0): " version || {
            echo "error: no version given" >&2
            exit 1
        }
    fi
    version="${version#v}"
    if [[ ! "${version}" =~ ^([0-9]+)\.[0-9]+\.[0-9]+$ ]]; then
        echo "error: '${version}' is not a valid semver release version (expected X.Y.Z)" >&2
        exit 1
    fi
    major="${BASH_REMATCH[1]}"
    tag="v${version}"
    major_tag="v${major}"

    [ -z "$(git status --porcelain)" ] || { echo "error: the working tree is not clean" >&2; exit 1; }
    branch="$(git rev-parse --abbrev-ref HEAD)"
    [ "${branch}" = "trunk" ] || { echo "error: run this from trunk, not '${branch}'" >&2; exit 1; }
    git fetch --quiet origin trunk --tags
    [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/trunk)" ] || {
        echo "error: trunk differs from origin/trunk; pull or push first" >&2
        exit 1
    }

    if git rev-parse --verify --quiet "refs/tags/${tag}" > /dev/null \
        || git ls-remote --exit-code --tags origin "refs/tags/${tag}" > /dev/null 2>&1; then
        echo "error: tag ${tag} already exists" >&2
        exit 1
    fi

    command -v gh > /dev/null || { echo "error: 'gh' is not installed" >&2; exit 1; }

    sha="$(git rev-parse HEAD)"
    conclusion="$(gh run list --commit "${sha}" --workflow ci.yml --limit 1 --json conclusion --jq '.[0].conclusion // ""')"
    url="$(gh run list --commit "${sha}" --workflow ci.yml --limit 1 --json url --jq '.[0].url // ""')"
    if [ "${conclusion}" != "success" ]; then
        echo "error: CI for $(git rev-parse --short HEAD) is '${conclusion:-not run yet}'; wait for a successful run before releasing${url:+ (${url})}" >&2
        exit 1
    fi

    read -r -p "Tag ${tag}, move ${major_tag} -> ${tag} at $(git rev-parse --short HEAD), and create draft GitHub Release? [y/N] " reply || reply=""
    case "${reply}" in
        y | Y | yes | Yes) ;;
        *)
            echo "Aborted; nothing was tagged"
            exit 1
            ;;
    esac

    git tag --annotate "${tag}" --message "groma-action ${tag}"
    git tag --force "${major_tag}" "${tag}"
    git push origin "${tag}"
    git push --force origin "${major_tag}"
    release_url="$(gh release create "${tag}" --draft --title "${tag}" --generate-notes)"
    echo "Created draft release: ${release_url}"
    echo "Open it in GitHub, check 'Publish this Action to the GitHub Marketplace', and click 'Publish release'."
