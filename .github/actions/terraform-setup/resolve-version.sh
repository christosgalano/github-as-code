#!/usr/bin/env bash
# Chooses the Terraform version for the terraform-setup action.
#
# In:  VERSION (the action's terraform-version input, may be empty), WORKING_DIRECTORY (from the workspace root),
#      GITHUB_WORKSPACE, GITHUB_OUTPUT.
# Out: output version.
#
# An explicit VERSION wins. Without one the version comes from a .terraform-version file, the convention tfenv and
# mise read too: first in the working directory (a root that needs its own version), then in the repository root. The
# file must hold one exact version, so every run of the same commit installs the same Terraform; there is no "latest".
set -euo pipefail

out="${GITHUB_OUTPUT:-/dev/null}"
workspace="${GITHUB_WORKSPACE:-${PWD}}"

# Every later step runs in the working directory; a missing one would only say "could not start /usr/bin/bash".
if [ -n "${WORKING_DIRECTORY:-}" ] && [ ! -d "${workspace}/${WORKING_DIRECTORY}" ]; then
  echo "::error::terraform-setup: working-directory '${WORKING_DIRECTORY}' does not exist in this checkout (is the path from the repository root, and did actions/checkout run?)" >&2
  exit 1
fi

# One exact version, whether it comes from the input or from the file: a range or "latest" would make two runs of the same
# commit install different Terraform, and the apply refuses a plan made with another version.
exact='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z][0-9A-Za-z.-]*)?(\+[0-9A-Za-z][0-9A-Za-z.-]*)?$'

if [ -n "${VERSION:-}" ]; then
  if [[ ! "${VERSION}" =~ ${exact} ]]; then
    echo "::error::terraform-setup: terraform-version must be one exact version, for example 1.17.1 (not a range, not latest), got '${VERSION}'" >&2
    exit 1
  fi
  echo "version=${VERSION}" >>"${out}"
  exit 0
fi

file=""
for candidate in "${workspace}/${WORKING_DIRECTORY:-.}/.terraform-version" "${workspace}/.terraform-version"; do
  if [ -f "${candidate}" ]; then
    file="${candidate}"
    break
  fi
done

if [ -z "${file}" ]; then
  echo "::error::terraform-setup: no Terraform version. Set terraform-version, or add a .terraform-version file (for example 1.17.1) to the repository root or the working directory." >&2
  exit 1
fi

version="$(tr -d '\r' <"${file}" | head -1 | tr -d '[:space:]')"
label="${file#"${workspace}/"}"
if [[ ! "${version}" =~ ${exact} ]]; then
  echo "::error file=${label}::${label} must contain one exact Terraform version, for example 1.17.1 (not a range, not latest)." >&2
  exit 1
fi

echo "Terraform ${version} from ${label}"
echo "version=${version}" >>"${out}"
