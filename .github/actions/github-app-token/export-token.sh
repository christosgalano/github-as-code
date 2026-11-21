#!/usr/bin/env bash
# Masks the installation token and exports it as an environment variable for the rest of the job.
#
# In: TOKEN, EXPORT_AS (default GITHUB_TOKEN, the variable the GitHub Terraform provider reads), GITHUB_ENV.
# The name follows the rules of env-names.sh: a name that changes how the job, Terraform or git runs is refused.
set -euo pipefail

# shellcheck source=env-names.sh
source "$(dirname "${BASH_SOURCE[0]}")/env-names.sh"

: "${TOKEN:?}"
name="${EXPORT_AS:-GITHUB_TOKEN}"

if ! valid_env_name "${name}"; then
  echo "::error::github-app-token: '${name}' is not a valid variable name" >&2
  exit 2
fi
if denied_env_name "${name}"; then
  echo "::error::github-app-token: '${name}' cannot be used for the token: it changes how the job, Terraform or git runs" >&2
  exit 2
fi

echo "::add-mask::${TOKEN}"
echo "${name}=${TOKEN}" >>"${GITHUB_ENV:-/dev/null}"
remember_secret_names "${name}"
echo "The installation token is exported as ${name} for the rest of the job"
