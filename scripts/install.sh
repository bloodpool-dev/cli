#!/usr/bin/env sh
# Bloodpool CLI SHA-256 verified installer (POSIX sh, zero bashisms).
#
# Usage:
#   curl -fsSL https://bloodpool.dev/install.sh | sh
#   ./scripts/install.sh [--version v0.1.0] [--install-dir ~/.local/bin] [--no-bp-alias] [--verify-attestation] [--dry-run]
#
# Security guarantees:
# - Strict HTTPS (TLS 1.2+), zero arbitrary code eval, 0700 temp scratch with signal-safe cleanup
# - Mandatory exact-filename SHA-256 verification against release `SHA256SUMS.txt` BEFORE extraction
# - Tarball member mode/uniqueness/allowlist inspection blocks symlinks, hardlinks, traversal, and extra files
# - Optional SLSA build provenance verification bound strictly to workflow path and tag ref via `gh`
set -eu

REPO="bloodpool-dev/cli"
VERSION=""
INSTALL_DIR="${BLOODPOOL_INSTALL_DIR:-${HOME}/.local/bin}"
VERIFY_ATTESTATION=0
INSTALL_BP_ALIAS=1
DRY_RUN=0

usage() {
    cat <<'USAGE'
Usage: install.sh [options]

Options:
  --version <tag>        Exact CLI release tag (e.g. v0.1.0). Defaults to latest GitHub release
                         (or example tag v0.1.0 when --dry-run is passed without --version).
  --install-dir <dir>    Target directory for the `bloodpool` binary (default: $HOME/.local/bin).
  --no-bp-alias          Skip creating the default best-effort `bp -> bloodpool` short alias symlink.
  --verify-attestation   Also verify GitHub SLSA build provenance bound to release.yml + tag ref via `gh`.
  --dry-run              Show detected target, version, and download URLs without downloading or installing.
  -h, --help             Show this help message.
USAGE
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version)
            [ "$#" -ge 2 ] || { echo "error: --version requires a value" >&2; exit 2; }
            VERSION="$2"
            shift 2
            ;;
        --install-dir)
            [ "$#" -ge 2 ] || { echo "error: --install-dir requires a value" >&2; exit 2; }
            INSTALL_DIR="$2"
            shift 2
            ;;
        --verify-attestation)
            VERIFY_ATTESTATION=1
            shift
            ;;
        --no-bp-alias)
            INSTALL_BP_ALIAS=0
            shift
            ;;
        --with-bp-alias)
            INSTALL_BP_ALIAS=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            usage >&2
            exit 2
            ;;
    esac
done

detect_target() {
    os="$(uname -s)"
    arch="$(uname -m)"
    case "${os}:${arch}" in
        Linux:x86_64|Linux:amd64)
            echo "linux-x86_64"
            ;;
        Linux:aarch64|Linux:arm64)
            echo "linux-arm64"
            ;;
        Darwin:arm64|Darwin:aarch64)
            echo "macos-arm64"
            ;;
        *)
            echo "error: unsupported platform '${os}/${arch}' for prebuilt bloodpool CLI" >&2
            echo "hint: build from source: https://github.com/${REPO}" >&2
            exit 1
            ;;
    esac
}

validate_tag() {
    case "$1" in
        ""|*[!0-9A-Za-z.-]*|*..*)
            echo "error: invalid release tag '$1' (expected vX.Y.Z)" >&2
            exit 2
            ;;
    esac
    if ! printf '%s\n' "$1" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z-]+)*$'; then
        echo "error: invalid release tag '$1' (expected vX.Y.Z)" >&2
        exit 2
    fi
}

resolve_latest_tag() {
    api_url="https://api.github.com/repos/${REPO}/releases/latest"
    json="$(curl -q -fsSL --proto '=https' --tlsv1.2 -H "Accept: application/vnd.github+json" -H "User-Agent: bloodpool-installer/0.1" "${api_url}")"
    tag="$(printf '%s\n' "${json}" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    if [ -z "${tag}" ]; then
        echo "error: failed to resolve latest release tag from ${api_url}" >&2
        echo "hint: pass --version v0.1.0 explicitly or build from source" >&2
        exit 1
    fi
    printf '%s' "${tag}"
}

verify_sha256() {
    file="$1"
    sums="$2"
    base="$(basename "${file}")"
    expected_hash="$(awk -v target="${base}" '
        $2 == target {
            count++
            h = tolower($1)
        }
        END {
            if (count == 1 && length(h) == 64 && h !~ /[^0-9a-f]/) print h
        }
    ' "${sums}")"
    if [ -z "${expected_hash}" ]; then
        echo "error: unique valid SHA-256 entry for '${base}' not found in SHA256SUMS.txt" >&2
        exit 1
    fi
    if command -v sha256sum >/dev/null 2>&1; then
        hash_out="$(sha256sum "${file}")"
    elif command -v shasum >/dev/null 2>&1; then
        hash_out="$(shasum -a 256 "${file}")"
    else
        echo "error: neither sha256sum nor shasum is installed (refusing unverified binary)" >&2
        exit 1
    fi
    actual_hash="$(printf '%s\n' "${hash_out}" | awk '{print tolower($1)}')"
    if [ "${actual_hash}" != "${expected_hash}" ]; then
        echo "error: SHA-256 mismatch for ${base}!" >&2
        echo "  expected: ${expected_hash}" >&2
        echo "  actual:   ${actual_hash}" >&2
        exit 1
    fi
}

inspect_tarball() {
    tar_path="$1"
    names_file="$2"
    modes_file="$3"
    tar -tzf "${tar_path}" > "${names_file}"
    seen_bin=0
    seen_lic=0
    while IFS= read -r name; do
        case "${name}" in
            bloodpool|./bloodpool)
                seen_bin=$((seen_bin + 1))
                [ "${seen_bin}" -eq 1 ] || { echo "error: duplicate bloodpool entry in tarball" >&2; exit 1; }
                ;;
            LICENSE|./LICENSE)
                seen_lic=$((seen_lic + 1))
                [ "${seen_lic}" -eq 1 ] || { echo "error: duplicate LICENSE entry in tarball" >&2; exit 1; }
                ;;
            *)
                echo "error: unexpected tarball member '${name}' (refusing extraction)" >&2
                exit 1
                ;;
        esac
    done < "${names_file}"
    [ "${seen_bin}" -eq 1 ] || { echo "error: tarball did not contain a regular 'bloodpool' binary" >&2; exit 1; }

    tar -tvzf "${tar_path}" > "${modes_file}"
    while IFS= read -r line; do
        [ -n "${line}" ] || continue
        mode="$(printf '%s\n' "${line}" | awk '{print $1}')"
        case "${mode}" in
            -*)
                ;;
            *)
                echo "error: refusing non-regular tarball entry '${line}'" >&2
                exit 1
                ;;
        esac
        case "${line}" in
            *" -> "*|*" link to "*)
                echo "error: refusing link entry in tarball '${line}'" >&2
                exit 1
                ;;
        esac
    done < "${modes_file}"
}

check_gh_attestation_version() {
    gh_ver="$(gh --version | head -n 1 | awk '{print $3}')"
    gh_ok="$(printf '%s\n' "${gh_ver}" | awk -F. '
        NF >= 2 {
            maj = $1 + 0; min = $2 + 0;
            if (maj > 2 || (maj == 2 && min >= 102)) print "ok"
        }
    ')"
    if [ "${gh_ok}" != "ok" ]; then
        echo "error: --verify-attestation requires GitHub CLI (gh) >= 2.102.0 (found '${gh_ver}')" >&2
        exit 1
    fi
}

TARGET="$(detect_target)"

if [ -z "${VERSION}" ]; then
    if [ "${DRY_RUN}" -eq 1 ]; then
        VERSION="v0.1.0"
    else
        VERSION="$(resolve_latest_tag)"
    fi
fi
validate_tag "${VERSION}"

VER_NUM="${VERSION#v}"
TARBALL="bloodpool-${VER_NUM}-${TARGET}.tar.gz"
BASE_DL="https://github.com/${REPO}/releases/download/${VERSION}"
TAR_URL="${BASE_DL}/${TARBALL}"
SUMS_URL="${BASE_DL}/SHA256SUMS.txt"

if [ "${DRY_RUN}" -eq 1 ]; then
    echo "target:      ${TARGET}"
    echo "version:     ${VERSION}"
    echo "tarball_url: ${TAR_URL}"
    echo "sums_url:    ${SUMS_URL}"
    echo "install_dir: ${INSTALL_DIR}"
    exit 0
fi

command -v curl >/dev/null 2>&1 || { echo "error: curl is required" >&2; exit 1; }
command -v tar >/dev/null 2>&1 || { echo "error: tar is required" >&2; exit 1; }

WORK="$(mktemp -d)"
chmod 700 "${WORK}"
trap 'rm -rf "${WORK}"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "Downloading ${TARBALL} and SHA256SUMS.txt (${VERSION})..."
curl -q -fsSL --proto '=https' --tlsv1.2 --max-time 60 -o "${WORK}/SHA256SUMS.txt" "${SUMS_URL}"
curl -q -fsSL --proto '=https' --tlsv1.2 --max-time 180 -o "${WORK}/${TARBALL}" "${TAR_URL}"

echo "Verifying SHA-256 checksum..."
verify_sha256 "${WORK}/${TARBALL}" "${WORK}/SHA256SUMS.txt"

if [ "${VERIFY_ATTESTATION}" -eq 1 ]; then
    command -v gh >/dev/null 2>&1 || { echo "error: --verify-attestation requires GitHub CLI (gh)" >&2; exit 1; }
    check_gh_attestation_version
    echo "Verifying SLSA build provenance attestation..."
    gh attestation verify "${WORK}/${TARBALL}" \
        --repo "${REPO}" \
        --signer-workflow "${REPO}/.github/workflows/release.yml" \
        --source-ref "refs/tags/${VERSION}"
fi

inspect_tarball "${WORK}/${TARBALL}" "${WORK}/tar-names.txt" "${WORK}/tar-modes.txt"

mkdir -p "${WORK}/extract"
tar -xzf "${WORK}/${TARBALL}" -C "${WORK}/extract"
[ -f "${WORK}/extract/bloodpool" ] && [ ! -L "${WORK}/extract/bloodpool" ] || {
    echo "error: extracted 'bloodpool' is missing or not a regular file" >&2
    exit 1
}

mkdir -p "${INSTALL_DIR}"
install -m 0755 "${WORK}/extract/bloodpool" "${INSTALL_DIR}/bloodpool"

echo "Installed: ${INSTALL_DIR}/bloodpool"
if [ "${INSTALL_BP_ALIAS}" -eq 1 ]; then
    BP_TARGET="${INSTALL_DIR}/bp"
    EXISTING_BP="$(command -v bp 2>/dev/null || true)"
    if [ -L "${BP_TARGET}" ] && [ "$(readlink "${BP_TARGET}")" = "bloodpool" ]; then
        echo "Alias intact: ${BP_TARGET} -> bloodpool"
    elif [ -e "${BP_TARGET}" ] || [ -L "${BP_TARGET}" ]; then
        echo "info: '${BP_TARGET}' already exists (not a bloodpool alias); keeping 'bloodpool' only"
    elif [ -n "${EXISTING_BP}" ] && [ "${EXISTING_BP}" != "${BP_TARGET}" ]; then
        echo "info: another 'bp' already exists at '${EXISTING_BP}'; keeping 'bloodpool' only"
    else
        if ln -s "bloodpool" "${BP_TARGET}" 2>/dev/null; then
            echo "Installed short alias: ${BP_TARGET} -> bloodpool"
        else
            echo "info: could not create '${BP_TARGET}'; keeping 'bloodpool' only"
        fi
    fi
fi
"${INSTALL_DIR}/bloodpool" --version
case ":${PATH}:" in
    *":${INSTALL_DIR}:"*)
        ;;
    *)
        echo "hint: add '${INSTALL_DIR}' to your PATH (e.g. export PATH=\"${INSTALL_DIR}:\$PATH\")"
        ;;
esac
