#!/usr/bin/env bash
# terraform-setup action: install.sh against the real release (download, signature, checksum, PATH), and against
# copies of it that have been tampered with.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-setup/install.sh"
WORK="$(new_tmp)"
version="1.17.1"
releases="https://releases.hashicorp.com/terraform"
# A PATH without terraform, so the installer really installs; gpg and unzip must still be found.
tools="$(dirname "$(command -v gpg)"):/usr/bin:/bin"

install() { # <name> [env...]; the console is $WORK/<name>.console, the install directory $WORK/<name>
  local name="$1"
  shift
  : >"${WORK}/${name}.path"
  env PATH="${tools}" VERSION="${version}" INSTALL_DIR="${WORK}/${name}" GITHUB_PATH="${WORK}/${name}.path" "$@" "${script}" >"${WORK}/${name}.console" 2>&1
}

if install real; then
  pass "install: downloads, verifies and installs the release"
else
  fail "install: downloads, verifies and installs the release" "$(tail -5 "${WORK}/real.console")"
fi
assert_contains "install: the binary has the requested version" "$("${WORK}/real/${version}/terraform" version | head -1)" "Terraform v${version}"
assert_contains "install: says it was verified" "$(cat "${WORK}/real.console")" "signature and checksum verified"
assert_eq "install: the directory is added to PATH for later steps" "${WORK}/real/${version}" "$(cat "${WORK}/real.path")"

# Nothing is downloaded the second time: an address that serves nothing still passes.
install again INSTALL_DIR="${WORK}/real" DOWNLOAD_URL="file://${WORK}/nothing"
assert_contains "install: an installed version is not downloaded again" "$(cat "${WORK}/again.console")" "already installed"
assert_eq "install: and still goes on PATH" "${WORK}/real/${version}" "$(cat "${WORK}/again.path")"

# A copy of the release on disk, to tamper with. The names are those of releases.hashicorp.com.
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) zip="terraform_${version}_linux_amd64.zip" ;;
  Linux-aarch64) zip="terraform_${version}_linux_arm64.zip" ;;
  Darwin-arm64) zip="terraform_${version}_darwin_arm64.zip" ;;
  Darwin-x86_64) zip="terraform_${version}_darwin_amd64.zip" ;;
  *) zip="" ;;
esac
if [ -n "${zip}" ]; then
  mirror() { # <name>: a fresh copy of the release in $WORK/<name>-mirror/<version>
    local d="${WORK}/$1-mirror/${version}" f
    mkdir -p "${d}"
    for f in "${zip}" "terraform_${version}_SHA256SUMS" "terraform_${version}_SHA256SUMS.sig"; do
      [ -f "${WORK}/release/${f}" ] || { mkdir -p "${WORK}/release"; curl -fsSL --retry 5 --retry-all-errors -o "${WORK}/release/${f}" "${releases}/${version}/${f}"; }
      cp "${WORK}/release/${f}" "${d}/${f}"
    done
  }
  refused() { # <name> <message>: install from the mirror of that name is refused, and nothing is installed
    local name="$1"
    if install "${name}" DOWNLOAD_URL="file://${WORK}/${name}-mirror"; then fail "install: ${name} is refused"; else pass "install: ${name} is refused"; fi
    assert_contains "install: ${name}: says why" "$(cat "${WORK}/${name}.console")" "$2"
    assert_no_file "install: ${name}: nothing is installed" "${WORK}/${name}/${version}/terraform"
  }

  mirror untouched
  if install untouched DOWNLOAD_URL="file://${WORK}/untouched-mirror"; then pass "install: an untouched copy of the release passes"; else fail "install: an untouched copy of the release passes" "$(tail -3 "${WORK}/untouched.console")"; fi

  # The attacker serves a zip of their own and a SHA256SUMS that lists it: the signature no longer fits.
  mirror sums
  printf '%s  %s\n' "$(printf 'x' | shasum -a 256 | cut -d' ' -f1)" "${zip}" >"${WORK}/sums-mirror/${version}/terraform_${version}_SHA256SUMS"
  printf 'x' >"${WORK}/sums-mirror/${version}/${zip}"
  refused sums "not a valid HashiCorp release signature"

  # A zip that is not the one that was signed.
  mirror zip
  printf 'not terraform' >"${WORK}/zip-mirror/${version}/${zip}"
  refused zip "does not match the signed SHA256SUMS"

  # A signature that is missing is an error, not a reason to skip the check.
  mirror nosig
  rm "${WORK}/nosig-mirror/${version}/terraform_${version}_SHA256SUMS.sig"
  refused nosig "SHA256SUMS.sig"
fi

# What is not one exact version is refused before anything is downloaded.
for bad in latest "~> 1.9" 1.9 v1.9.0 "1.9.0; rm -rf /" "1.9.0/../../x" ""; do
  if install none VERSION="${bad}"; then fail "refuses version '${bad}'"; else pass "refuses version '${bad}'"; fi
done
assert_no_file "a refused version installs nothing" "${WORK}/none"

# A version that does not exist is an error, not an empty install.
if install missing VERSION=0.0.0-nope; then fail "an unknown release fails"; else pass "an unknown release fails"; fi

finish
