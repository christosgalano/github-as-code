#!/usr/bin/env bash
# terraform-setup: resolve-version.sh (an explicit version, or one exact version from .terraform-version).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-setup/resolve-version.sh"
WORK="$(new_tmp)"

resolve() { # <name> [env...]: output in $WORK/<name>.out, console in $WORK/<name>.console; runs in $WORK/ws
  local name="$1"
  shift
  : >"${WORK}/${name}.out"
  env GITHUB_WORKSPACE="${WORK}/ws" GITHUB_OUTPUT="${WORK}/${name}.out" "$@" "${script}" >"${WORK}/${name}.console" 2>&1
}

mkdir -p "${WORK}/ws/stack/a" "${WORK}/ws/stack/b"

# An explicit version wins over any file.
printf '1.9.0\n' >"${WORK}/ws/.terraform-version"
resolve explicit VERSION=1.17.1 WORKING_DIRECTORY=stack/a
assert_eq "explicit version wins over the file" "version=1.17.1" "$(cat "${WORK}/explicit.out")"

# The input is held to the same rule as the file: one exact version.
for bad in latest "~> 1.9" ">= 1.9.0" "1.9" "v1.17.1" "1.17.1
extra"; do
  if resolve badinput VERSION="${bad}" WORKING_DIRECTORY=stack/a; then fail "refuses terraform-version '${bad}'"; else pass "refuses terraform-version '${bad}'"; fi
done
assert_contains "refusal: says what is expected" "$(cat "${WORK}/badinput.console")" "must be one exact version"
assert_eq "refusal: nothing is output" "" "$(cat "${WORK}/badinput.out")"

# From the repository root.
resolve root VERSION= WORKING_DIRECTORY=stack/a
assert_eq "root file: the version" "version=1.9.0" "$(cat "${WORK}/root.out")"
assert_contains "root file: says where it came from" "$(cat "${WORK}/root.console")" "Terraform 1.9.0 from .terraform-version"

# A file in the working directory beats the root's.
printf '1.12.2\n' >"${WORK}/ws/stack/a/.terraform-version"
resolve own VERSION= WORKING_DIRECTORY=stack/a
assert_eq "working directory file wins over the root's" "version=1.12.2" "$(cat "${WORK}/own.out")"
resolve sibling VERSION= WORKING_DIRECTORY=stack/b
assert_eq "a directory without its own file uses the root's" "version=1.9.0" "$(cat "${WORK}/sibling.out")"

# Windows line endings and stray blanks are tolerated.
printf '1.13.5\r\n' >"${WORK}/ws/stack/a/.terraform-version"
resolve crlf VERSION= WORKING_DIRECTORY=stack/a
assert_eq "CRLF: the version without the carriage return" "version=1.13.5" "$(cat "${WORK}/crlf.out")"

# Pre-release versions are exact versions too.
printf '1.15.0-rc1\n' >"${WORK}/ws/stack/a/.terraform-version"
resolve rc VERSION= WORKING_DIRECTORY=stack/a
assert_eq "a pre-release version is accepted" "version=1.15.0-rc1" "$(cat "${WORK}/rc.out")"

# Anything that is not one exact version is refused.
for bad in latest "~> 1.9" ">= 1.9.0" "1.9" "v1.9.0" ""; do
  printf '%s\n' "${bad}" >"${WORK}/ws/stack/a/.terraform-version"
  if resolve bad VERSION= WORKING_DIRECTORY=stack/a; then fail "refuses '${bad}'"; else pass "refuses '${bad}'"; fi
done
assert_contains "refusal: says what is expected" "$(cat "${WORK}/bad.console")" "must contain one exact Terraform version"
assert_eq "refusal: nothing is output" "" "$(cat "${WORK}/bad.out")"

# A working directory that does not exist is named, even when the version is explicit.
if resolve nodir VERSION=1.17.1 WORKING_DIRECTORY=stack/nope; then fail "a missing working directory fails"; else pass "a missing working directory fails"; fi
assert_contains "missing directory: names it" "$(cat "${WORK}/nodir.console")" "working-directory 'stack/nope' does not exist"
assert_eq "missing directory: nothing is output" "" "$(cat "${WORK}/nodir.out")"

# No version anywhere: a clear error, not "latest".
rm -f "${WORK}/ws/.terraform-version" "${WORK}/ws/stack/a/.terraform-version"
if resolve none VERSION= WORKING_DIRECTORY=stack/a; then fail "no version anywhere fails"; else pass "no version anywhere fails"; fi
assert_contains "no version: the message names both ways" "$(cat "${WORK}/none.console")" "Set terraform-version, or add a .terraform-version file"

finish
