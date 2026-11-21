#!/usr/bin/env bash
# terraform-setup: backend.sh writes _backend.tf and prints the -backend-config lines for s3 and azurerm.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-setup/backend.sh"
WORK="$(new_tmp)"

backend() { # <name> [env...]: stdout in $WORK/<name>.out, stderr in $WORK/<name>.err, run in $WORK/<name>/
  local name="$1"
  shift
  mkdir -p "${WORK}/${name}"
  (cd "${WORK}/${name}" && env -i PATH="${PATH}" "$@" "${script}" >"${WORK}/${name}.out" 2>"${WORK}/${name}.err")
}

# No backend: nothing is written, nothing is printed.
if backend none; then pass "no backend: succeeds"; else fail "no backend: succeeds"; fi
assert_eq "no backend: no output" "" "$(cat "${WORK}/none.out")"
assert_no_file "no backend: no _backend.tf" "${WORK}/none/_backend.tf"

# s3.
if backend s3 BACKEND=s3 BACKEND_KEY=identity.tfstate TF_STATE_BUCKET=acme-state TF_STATE_REGION=eu-west-1; then pass "s3: succeeds"; else fail "s3: succeeds" "$(cat "${WORK}/s3.err")"; fi
assert_eq "s3: the settings" "bucket=acme-state
region=eu-west-1
key=identity.tfstate
encrypt=true
use_lockfile=true" "$(cat "${WORK}/s3.out")"
assert_eq "s3: the declaration" 'terraform {
  backend "s3" {}
}' "$(cat "${WORK}/s3/_backend.tf")"

# A prefix is a folder in front of the key, with one slash however it is written.
backend s3prefix BACKEND=s3 BACKEND_KEY=identity.tfstate TF_STATE_BUCKET=b TF_STATE_REGION=r TF_STATE_PREFIX=acme-as-code/ || true
assert_contains "s3: the prefix is a folder" "$(cat "${WORK}/s3prefix.out")" "key=acme-as-code/identity.tfstate"

# azurerm: Entra ID for the sign-in and the blobs, a resource group only when given.
backend az BACKEND=azurerm BACKEND_KEY=identity.tfstate TF_STATE_STORAGE_ACCOUNT=acmestate TF_STATE_CONTAINER=tfstate TF_STATE_PREFIX=acme || true
assert_eq "azurerm: the settings" "storage_account_name=acmestate
container_name=tfstate
key=acme/identity.tfstate
use_oidc=true
use_azuread_auth=true" "$(cat "${WORK}/az.out")"
assert_contains "azurerm: the declaration" "$(cat "${WORK}/az/_backend.tf")" 'backend "azurerm" {}'
backend azrg BACKEND=azurerm BACKEND_KEY=k.tfstate TF_STATE_STORAGE_ACCOUNT=acmestate TF_STATE_CONTAINER=tfstate TF_STATE_RESOURCE_GROUP=rg-state || true
assert_contains "azurerm: the resource group when set" "$(cat "${WORK}/azrg.out")" "resource_group_name=rg-state"
assert_not_contains "azurerm: no storage account key" "$(cat "${WORK}/azrg.out")" "access_key"

# Refusals: each names what is missing, and writes nothing.
refuse() { # <name> <expected text> [env...]
  local name="$1" text="$2"
  shift 2
  if backend "${name}" "$@"; then fail "${name}: is refused"; else pass "${name}: is refused"; fi
  assert_contains "${name}: says why" "$(cat "${WORK}/${name}.err")" "${text}"
  assert_no_file "${name}: no _backend.tf" "${WORK}/${name}/_backend.tf"
}
refuse s3nobucket "backend s3 needs TF_STATE_BUCKET" BACKEND=s3 BACKEND_KEY=k TF_STATE_REGION=r
refuse s3noregion "backend s3 needs TF_STATE_REGION" BACKEND=s3 BACKEND_KEY=k TF_STATE_BUCKET=b
refuse aznoaccount "backend azurerm needs TF_STATE_STORAGE_ACCOUNT" BACKEND=azurerm BACKEND_KEY=k TF_STATE_CONTAINER=c
refuse aznocontainer "backend azurerm needs TF_STATE_CONTAINER" BACKEND=azurerm BACKEND_KEY=k TF_STATE_STORAGE_ACCOUNT=a
refuse nokey "backend-key is required" BACKEND=s3 TF_STATE_BUCKET=b TF_STATE_REGION=r
refuse gcs "backend must be s3 or azurerm" BACKEND=gcs BACKEND_KEY=k

finish
