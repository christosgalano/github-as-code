#!/usr/bin/env bash
# Installs a pinned conftest from its GitHub release, verified against a checksum, and puts it on PATH for the later
# steps of the job. There is no maintained vendor action for conftest, so this is the whole install.
#
# In: VERSION (for example v0.71.1), SHA256 (optional: the checksum of the archive for this runner), INSTALL_DIR
#     (default RUNNER_TEMP/conftest-bin), GITHUB_PATH.
#
# The checksum comes from, in this order: SHA256; checksums.txt next to this script, for the versions listed there (it
# changes only through review, so a release that was tampered with does not pass); the release's own checksums.txt, with
# a warning, for a version that is not listed. That last one only proves the download is the file the release page names.
# Does nothing when that conftest version is already on PATH, so several calls in a job install it once.
set -euo pipefail

: "${VERSION:?}"
version="${VERSION#v}"
if ! [[ "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "::error::conftest: version must be a release such as v0.71.1, got '${VERSION}'" >&2
  exit 2
fi

if command -v conftest >/dev/null 2>&1 && grep -q "^Conftest: ${version}$" <<<"$(conftest --version 2>/dev/null)"; then
  echo "conftest ${version} is already installed"
  exit 0
fi

case "$(uname -s)" in
  Linux) os=Linux ;;
  Darwin) os=Darwin ;;
  *) echo "::error::conftest: unsupported OS $(uname -s)" >&2; exit 2 ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) arch=x86_64 ;;
  arm64 | aarch64) arch=arm64 ;;
  *) echo "::error::conftest: unsupported architecture $(uname -m)" >&2; exit 2 ;;
esac

archive="conftest_${version}_${os}_${arch}.tar.gz"
base="https://github.com/open-policy-agent/conftest/releases/download/v${version}"
install_dir="${INSTALL_DIR:-${RUNNER_TEMP:-/tmp}/conftest-bin}"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

curl -fsSL --retry 5 --retry-all-errors -o "${work}/${archive}" "${base}/${archive}"

expected="${SHA256:-}"
if [ -z "${expected}" ]; then
  expected="$(awk -v a="v${version}/${archive}" '$2 == a { print $1 }' "$(dirname "${BASH_SOURCE[0]}")/checksums.txt")"
fi
if [ -z "${expected}" ]; then
  echo "::warning::conftest: v${version} is not in the checksums.txt of this action, so the archive is checked against the checksums.txt of its own release page only. Add the version there to pin it."
  curl -fsSL --retry 5 --retry-all-errors -o "${work}/checksums.txt" "${base}/checksums.txt"
  expected="$(awk -v a="${archive}" '$2 == a { print $1 }' "${work}/checksums.txt")"
  [ -n "${expected}" ] || { echo "::error::conftest: ${archive} is not in the release's checksums.txt" >&2; exit 1; }
fi
if command -v sha256sum >/dev/null 2>&1; then actual="$(sha256sum "${work}/${archive}" | cut -d' ' -f1)"; else actual="$(shasum -a 256 "${work}/${archive}" | cut -d' ' -f1)"; fi
if [ "${actual}" != "${expected}" ]; then
  echo "::error::conftest: checksum of ${archive} does not match (expected ${expected}, got ${actual})" >&2
  exit 1
fi

mkdir -p "${install_dir}"
tar -xzf "${work}/${archive}" -C "${install_dir}" conftest
chmod +x "${install_dir}/conftest"
echo "${install_dir}" >>"${GITHUB_PATH:-/dev/null}"
echo "installed conftest ${version} (${os} ${arch}) in ${install_dir}"
