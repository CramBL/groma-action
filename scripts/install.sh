#!/usr/bin/env bash
set -euo pipefail

readonly REPO="CramBL/groma"
readonly API_URL="https://api.github.com"
readonly DOWNLOAD_BASE="https://github.com/${REPO}/releases/download"

fail() {
  echo "::error::groma-action: $*" >&2
  exit 1
}

detect_target() {
  local os arch
  os="${RUNNER_OS:-$(uname -s)}"
  arch="${RUNNER_ARCH:-$(uname -m)}"

  case "${os}" in
    Linux | linux)
      case "${arch}" in
        X64 | x86_64 | amd64)
          TARGET="x86_64-unknown-linux-gnu"
          ARCHIVE_EXT="tar.gz"
          BIN_NAME="groma"
          ;;
        ARM64 | aarch64 | arm64)
          TARGET="aarch64-unknown-linux-gnu"
          ARCHIVE_EXT="tar.gz"
          BIN_NAME="groma"
          ;;
        *)
          fail "Unsupported Linux architecture: ${arch}"
          ;;
      esac
      ;;
    macOS | Darwin | darwin)
      case "${arch}" in
        ARM64 | aarch64 | arm64)
          TARGET="aarch64-apple-darwin"
          ARCHIVE_EXT="tar.gz"
          BIN_NAME="groma"
          ;;
        X64 | x86_64 | amd64)
          TARGET="x86_64-apple-darwin"
          ARCHIVE_EXT="tar.gz"
          BIN_NAME="groma"
          ;;
        *)
          fail "Unsupported macOS architecture: ${arch}"
          ;;
      esac
      ;;
    Windows | MINGW* | MSYS* | CYGWIN*)
      case "${arch}" in
        X64 | x86_64 | amd64)
          TARGET="x86_64-pc-windows-msvc"
          ARCHIVE_EXT="zip"
          BIN_NAME="groma.exe"
          ;;
        *)
          fail "Unsupported Windows architecture: ${arch}"
          ;;
      esac
      ;;
    *)
      fail "Unsupported operating system: ${os}"
      ;;
  esac
}

resolve_version() {
  local raw="${GROMA_VERSION:-latest}"
  if [[ "${raw}" == "latest" ]]; then
    local -a curl_args=(
      -fsSL
      --proto '=https'
      --connect-timeout 15
      --max-time 60
      --retry 3
      --retry-delay 2
      -H "Accept: application/vnd.github+json"
      -H "X-GitHub-Api-Version: 2022-11-28"
    )

    local response tag
    if [[ -n "${GROMA_GITHUB_TOKEN:-}" ]]; then
      response="$(printf 'header = "Authorization: Bearer %s"\n' "${GROMA_GITHUB_TOKEN}" \
        | curl "${curl_args[@]}" -K - "${API_URL}/repos/${REPO}/releases/latest")" \
        || fail "Failed to resolve latest ${REPO} release from GitHub API"
    else
      response="$(curl "${curl_args[@]}" "${API_URL}/repos/${REPO}/releases/latest")" \
        || fail "Failed to resolve latest ${REPO} release from GitHub API"
    fi

    if command -v jq > /dev/null 2>&1; then
      tag="$(printf '%s' "${response}" | jq -r '.tag_name // empty')"
    else
      tag="$(printf '%s' "${response}" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    fi

    [[ -n "${tag}" ]] || fail "GitHub API response did not contain a tag_name"
    VERSION="${tag#v}"
  else
    VERSION="${raw#v}"
  fi

  if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.+-]+)?$ ]]; then
    fail "Invalid groma version: '${raw}'"
  fi
}

sha256_file() {
  local file="$1"
  if command -v sha256sum > /dev/null 2>&1; then
    sha256sum < "${file}" | awk '{ print tolower($1) }'
  elif command -v shasum > /dev/null 2>&1; then
    shasum -a 256 < "${file}" | awk '{ print tolower($1) }'
  else
    fail "Neither sha256sum nor shasum is available to verify download integrity"
  fi
}

extract_archive() {
  local archive_path="$1"
  local dest_dir="$2"

  if [[ "${ARCHIVE_EXT}" == "tar.gz" ]]; then
    tar -xzf "${archive_path}" -C "${dest_dir}"
  elif command -v unzip > /dev/null 2>&1; then
    unzip -qo "${archive_path}" -d "${dest_dir}"
  elif command -v 7z > /dev/null 2>&1; then
    7z x -y "-o${dest_dir}" "${archive_path}" > /dev/null
  else
    fail "Neither unzip nor 7z is available to extract ${archive_path}"
  fi
}

main() {
  detect_target
  resolve_version

  local cache_root install_dir bin_path
  cache_root="${RUNNER_TOOL_CACHE:-${RUNNER_TEMP:-/tmp}/groma-tool-cache}"
  install_dir="${cache_root}/groma/${VERSION}/${TARGET}"
  bin_path="${install_dir}/${BIN_NAME}"

  if [[ -x "${bin_path}" ]] || [[ "${ARCHIVE_EXT}" == "zip" && -f "${bin_path}" ]]; then
    echo "Using cached groma v${VERSION} (${TARGET}) from ${install_dir}"
  else
    local tmp_dir extract_dir staged_bin archive archive_url sums_url expected_sha actual_sha
    tmp_dir="$(mktemp -d "${RUNNER_TEMP:-/tmp}/groma-install.XXXXXX")"
    trap 'rm -rf "${tmp_dir:-}"' EXIT

    archive="groma-${TARGET}.${ARCHIVE_EXT}"
    archive_url="${DOWNLOAD_BASE}/v${VERSION}/${archive}"
    sums_url="${DOWNLOAD_BASE}/v${VERSION}/SHA256SUMS"

    echo "Downloading groma v${VERSION} (${TARGET})..."
    local -a dl_args=(
      -fsSL
      --proto '=https'
      --connect-timeout 15
      --max-time 120
      --retry 3
      --retry-delay 2
    )
    curl "${dl_args[@]}" -o "${tmp_dir}/${archive}" "${archive_url}" \
      || fail "Failed to download ${archive_url}"
    curl "${dl_args[@]}" -o "${tmp_dir}/SHA256SUMS" "${sums_url}" \
      || fail "Failed to download ${sums_url}"

    expected_sha="$(awk -v file="${archive}" '$2 == file { print tolower($1); exit }' "${tmp_dir}/SHA256SUMS")"
    [[ -n "${expected_sha}" ]] || fail "No checksum entry for ${archive} in SHA256SUMS"

    actual_sha="$(sha256_file "${tmp_dir}/${archive}")"
    if [[ "${actual_sha}" != "${expected_sha}" ]]; then
      fail "SHA-256 mismatch for ${archive}: expected ${expected_sha}, got ${actual_sha}"
    fi
    echo "Verified SHA-256 for ${archive}"

    if [[ "${GROMA_VERIFY_ATTESTATION:-false}" == "true" ]]; then
      command -v gh > /dev/null 2>&1 || fail "verify-attestation requires the GitHub CLI (gh)"
      echo "Verifying artifact attestation..."
      GH_TOKEN="${GROMA_GITHUB_TOKEN:-}" gh attestation verify "${tmp_dir}/${archive}" --repo "${REPO}"
    fi

    extract_dir="${tmp_dir}/extract"
    mkdir -p "${extract_dir}"
    extract_archive "${tmp_dir}/${archive}" "${extract_dir}"

    [[ -f "${extract_dir}/${BIN_NAME}" ]] || fail "Expected binary not found after extraction: ${BIN_NAME}"
    if [[ "${ARCHIVE_EXT}" != "zip" ]]; then
      chmod +x "${extract_dir}/${BIN_NAME}"
    fi

    mkdir -p "${install_dir}"
    staged_bin="${install_dir}/${BIN_NAME}.tmp.$$"
    cp "${extract_dir}/${BIN_NAME}" "${staged_bin}"
    mv -f "${staged_bin}" "${bin_path}"
  fi

  if [[ -n "${GITHUB_PATH:-}" ]]; then
    printf '%s\n' "${install_dir}" >> "${GITHUB_PATH}"
  fi

  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    {
      printf 'version=%s\n' "${VERSION}"
      printf 'binary-path=%s\n' "${bin_path}"
    } >> "${GITHUB_OUTPUT}"
  fi

  echo "Installed groma v${VERSION} at ${bin_path}"
}

main "$@"
