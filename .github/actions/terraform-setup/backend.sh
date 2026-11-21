#!/usr/bin/env bash
# Writes the state backend for the terraform-setup action. Runs in the Terraform root, before init.
#
# In:  BACKEND (s3, azurerm, or empty for none), BACKEND_KEY (the state file name, for example identity.tfstate),
#      and the backend's settings from the environment (repository or environment variables in the workflow):
#        s3:      TF_STATE_BUCKET, TF_STATE_REGION
#        azurerm: TF_STATE_STORAGE_ACCOUNT, TF_STATE_CONTAINER, TF_STATE_RESOURCE_GROUP (optional)
#      TF_STATE_PREFIX (optional, both): a folder for the state files, for example github-as-code.
# Out: _backend.tf (gitignored) declaring the backend, and the backend settings on stdout, one key=value per line,
#      which init.sh passes as -backend-config.
#
# The code declares no backend, so the checks run without one (init -backend=false) and an organisation picks where
# its state lives without editing the Terraform. Sign-in is not here: cloud-login sets the credentials (OIDC) that the
# backend reads from the environment. To add another backend (gcs, remote), add a case below and its variables.
set -euo pipefail

backend="${BACKEND:-}"
[ -n "${backend}" ] || exit 0

need() { # <variable name>
  if [ -z "${!1:-}" ]; then
    echo "::error::terraform-setup: backend ${backend} needs ${1} (a repository or environment variable)" >&2
    exit 2
  fi
}

: "${BACKEND_KEY:?terraform-setup: backend-key is required with a backend}"
key="${TF_STATE_PREFIX:+${TF_STATE_PREFIX%/}/}${BACKEND_KEY}"

case "${backend}" in
  s3)
    need TF_STATE_BUCKET
    need TF_STATE_REGION
    lines="bucket=${TF_STATE_BUCKET}
region=${TF_STATE_REGION}
key=${key}
encrypt=true
use_lockfile=true"
    ;;
  azurerm)
    need TF_STATE_STORAGE_ACCOUNT
    need TF_STATE_CONTAINER
    # Entra ID (OIDC) for both the sign-in and the blob access: no storage account key is ever read.
    lines="storage_account_name=${TF_STATE_STORAGE_ACCOUNT}
container_name=${TF_STATE_CONTAINER}
key=${key}
use_oidc=true
use_azuread_auth=true"
    [ -z "${TF_STATE_RESOURCE_GROUP:-}" ] || lines="${lines}
resource_group_name=${TF_STATE_RESOURCE_GROUP}"
    ;;
  *)
    echo "::error::terraform-setup: backend must be s3 or azurerm (or empty for none), got '${backend}'. Add a case to backend.sh for another one." >&2
    exit 2
    ;;
esac

printf 'terraform {\n  backend "%s" {}\n}\n' "${backend}" >_backend.tf
echo "Backend ${backend}, key ${key} (written to _backend.tf)" >&2
printf '%s\n' "${lines}"
