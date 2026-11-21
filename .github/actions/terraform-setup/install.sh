#!/usr/bin/env bash
# Installs a pinned Terraform from releases.hashicorp.com, verified, and puts it on PATH for the later steps of the job.
# hashicorp/setup-terraform downloads the zip without checking it, and the binary runs with the apply's tokens, so the
# install is done here, as for conftest.
#
# In: VERSION (one exact version, for example 1.17.1; resolve-version.sh checks it), INSTALL_DIR (default
#     RUNNER_TEMP/terraform-bin), DOWNLOAD_URL (default https://releases.hashicorp.com/terraform; tests point it at a
#     local copy), GITHUB_PATH.
#
# The zip is accepted only when its SHA-256 is in the release's SHA256SUMS and that file carries a valid signature of
# the HashiCorp release key. The key is hashicorp-pgp.asc next to this script, and its fingerprint is checked here
# again; it changes only through a reviewed pull request. A checksum file from the same server as the zip would prove
# nothing, the signature is what does. The wrapper that setup-terraform adds is not installed: nothing here uses it.
# Does nothing when that version is already in INSTALL_DIR, so several calls in a job install it once.
set -euo pipefail

# https://www.hashicorp.com/trust/security
fingerprint=C874011F0AB405110D02105534365D9472D7468F

: "${VERSION:?}"
if ! [[ "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z][0-9A-Za-z.-]*)?$ ]]; then
  echo "::error::terraform-setup: terraform-version must be one exact release such as 1.17.1, got '${VERSION}'" >&2
  exit 2
fi

for tool in curl gpg unzip; do
  command -v "${tool}" >/dev/null 2>&1 || { echo "::error::terraform-setup: ${tool} is needed to install and verify Terraform and is not on PATH" >&2; exit 2; }
done

case "$(uname -s)" in
  Linux) os=linux ;;
  Darwin) os=darwin ;;
  *) echo "::error::terraform-setup: unsupported OS $(uname -s)" >&2; exit 2 ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) arch=amd64 ;;
  arm64 | aarch64) arch=arm64 ;;
  *) echo "::error::terraform-setup: unsupported architecture $(uname -m)" >&2; exit 2 ;;
esac

install_dir="${INSTALL_DIR:-${RUNNER_TEMP:-/tmp}/terraform-bin}/${VERSION}"
if [ -x "${install_dir}/terraform" ] && "${install_dir}/terraform" version 2>/dev/null | head -1 | grep -qx "Terraform v${VERSION}"; then
  echo "terraform ${VERSION} is already installed"
  echo "${install_dir}" >>"${GITHUB_PATH:-/dev/null}"
  exit 0
fi

zip="terraform_${VERSION}_${os}_${arch}.zip"
base="${DOWNLOAD_URL:-https://releases.hashicorp.com/terraform}/${VERSION}"
here="$(dirname "${BASH_SOURCE[0]}")"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

for f in "${zip}" "terraform_${VERSION}_SHA256SUMS" "terraform_${VERSION}_SHA256SUMS.sig"; do
  curl -fsSL --retry 5 --retry-all-errors -o "${work}/${f}" "${base}/${f}"
done

# A keyring of its own, so nothing on the runner decides who is trusted.
export GNUPGHOME="${work}/gnupg"
mkdir -m 700 "${GNUPGHOME}"
gpg --batch --quiet --import "${here}/hashicorp-pgp.asc" 2>/dev/null
imported="$(gpg --batch --with-colons --list-keys | awk -F: '$1 == "fpr" { print $10; exit }')"
if [ "${imported}" != "${fingerprint}" ]; then
  echo "::error::terraform-setup: hashicorp-pgp.asc is not the HashiCorp release key (fingerprint ${imported}, expected ${fingerprint})" >&2
  exit 1
fi
status="$(gpg --batch --status-fd 1 --verify "${work}/terraform_${VERSION}_SHA256SUMS.sig" "${work}/terraform_${VERSION}_SHA256SUMS" 2>/dev/null || true)"
if ! awk -v fpr="${fingerprint}" '$2 == "VALIDSIG" && $NF == fpr { ok = 1 } END { exit !ok }' <<<"${status}"; then
  echo "::error::terraform-setup: the signature of terraform_${VERSION}_SHA256SUMS is not a valid HashiCorp release signature, so Terraform ${VERSION} is not installed" >&2
  exit 1
fi

expected="$(awk -v z="${zip}" '$2 == z { print $1 }' "${work}/terraform_${VERSION}_SHA256SUMS")"
[ -n "${expected}" ] || { echo "::error::terraform-setup: ${zip} is not in the release's SHA256SUMS" >&2; exit 1; }
if command -v sha256sum >/dev/null 2>&1; then actual="$(sha256sum "${work}/${zip}" | cut -d' ' -f1)"; else actual="$(shasum -a 256 "${work}/${zip}" | cut -d' ' -f1)"; fi
if [ "${actual}" != "${expected}" ]; then
  echo "::error::terraform-setup: checksum of ${zip} does not match the signed SHA256SUMS (expected ${expected}, got ${actual})" >&2
  exit 1
fi

mkdir -p "${install_dir}"
unzip -o -q "${work}/${zip}" terraform -d "${install_dir}"
chmod +x "${install_dir}/terraform"
echo "${install_dir}" >>"${GITHUB_PATH:-/dev/null}"
echo "installed terraform ${VERSION} (${os} ${arch}), signature and checksum verified, in ${install_dir}"
