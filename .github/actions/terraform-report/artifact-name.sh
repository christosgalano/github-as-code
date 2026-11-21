#!/usr/bin/env bash
# The name of the plan artifact, shared by terraform-plan (upload) and terraform-apply (download) so both agree.
#
# In:  NAME (the report name, free text), ARTIFACT_NAME (an explicit name; empty derives one), GITHUB_OUTPUT.
# Out: outputs name (the report name every later step uses), artifact-name, and status-name: the artifact that holds the
#      status record of the plan (plan.sh writes it, terraform-overview reads it).
#
# An explicit name is used as given. Otherwise tfplan-<name>, with every character an artifact name does not allow
# (upload-artifact refuses : < > | * ? \ / and more) replaced by an underscore.
set -euo pipefail

NAME="${NAME:-}"
if [ -z "${NAME}" ]; then
  echo "::error::name is required: the report name of this plan or apply, for example the root's name." >&2
  exit 2
fi
case "${NAME}" in *$'\n'*)
  echo "::error::name must be one line." >&2
  exit 2 ;;
esac
safe="$(printf '%s' "${NAME}" | tr -c 'A-Za-z0-9._-' '_')"
name="${ARTIFACT_NAME:-tfplan-${safe}}"
{
  echo "name=${NAME}"
  echo "artifact-name=${name}"
  # Always derived from the report name, so the job that reads the records finds each root's by its name.
  echo "status-name=tfstatus-${safe}"
} >>"${GITHUB_OUTPUT:-/dev/null}"
