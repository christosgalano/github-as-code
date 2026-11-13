#!/usr/bin/env bash
# The name of the plan artifact, shared by terraform-plan (upload) and terraform-apply (download) so both agree.
#
# In:  ENVIRONMENT (the report name, free text), ARTIFACT_NAME (an explicit name; empty derives one), GITHUB_OUTPUT.
# Out: output artifact-name.
#
# An explicit name is used as given. Otherwise tfplan-<environment>, with every character an artifact name does not allow
# (upload-artifact refuses : < > | * ? \ / and more) replaced by an underscore.
set -euo pipefail

: "${ENVIRONMENT:?}"
safe="$(printf '%s' "${ENVIRONMENT}" | tr -c 'A-Za-z0-9._-' '_')"
echo "artifact-name=${ARTIFACT_NAME:-tfplan-${safe}}" >>"${GITHUB_OUTPUT:-/dev/null}"
