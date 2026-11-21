#!/usr/bin/env bash
# Moves a saved plan from the runner to plans/ next to the state, for the terraform-plan action. Runs in the Terraform
# root, after plan.sh, when the plan has changes and is to be saved.
#
# In:  ARTIFACT_DIR (from plan.sh: the plan and plan-meta.json), TF_DATA_DIR (optional).
# Out: the plan is stored as plans/<state key>.tfplan.gz, in the S3 bucket or Azure storage container that holds the
#      state, and ARTIFACT_DIR keeps only plan-meta.json, which records where the plan is and its SHA-256.
#
# Why: a plan holds every planned value in clear text. Next to the state it is readable only by those who can already
# read the state; a GitHub artifact is readable by everyone who can read the repository. The artifact still carries the
# metadata, and that makes the store safe to use: an artifact belongs to one run and nobody else can write it, so the
# apply takes exactly the object its own plan job recorded and refuses one whose hash differs.
#
# A root without a remote backend fails here: the plan is never left in the artifact by accident.
# Rights: the identity of the job that saves plans may write plans/* and nothing else of the store (docs/operations/pipeline.md).
# To add another backend, add a case here and in terraform-apply/fetch-plan.sh.
set -euo pipefail

: "${ARTIFACT_DIR:?}"
meta="${ARTIFACT_DIR}/plan-meta.json"
[ -f "${meta}" ] || { echo "::error::terraform-plan: no plan-meta.json in ${ARTIFACT_DIR}" >&2; exit 1; }

record() { # <jq object for .storage> [jq args...]
  local filter="$1"
  shift
  jq "$@" ".storage = ${filter}" "${meta}" >"${meta}.new"
  mv "${meta}.new" "${meta}"
}

# Terraform writes this file only for a root that has a backend. A file that cannot be read is not "no backend".
backend_file="${TF_DATA_DIR:-.terraform}/terraform.tfstate"
if ! backend_type="$(jq -er '.backend.type | strings | select(length > 0)' "${backend_file}" 2>/dev/null)"; then
  echo "::error::terraform-plan: could not confirm the backend from ${backend_file}, so the plan was not stored. A saved plan is stored next to the state: set the backend input of terraform-setup, or save: false." >&2
  exit 1
fi
cfg() { jq -r --arg k "$1" '.backend.config[$k] // empty' "${backend_file}"; }

key="$(cfg key)"
case "${backend_type}" in
  s3 | azurerm) [ -n "${key}" ] || { echo "::error::terraform-plan: the ${backend_type} backend has no key to store the plan next to" >&2; exit 1; } ;;
  *)
    echo "::error::terraform-plan: a saved plan is stored next to the state, and this root has no s3 or azurerm backend (${backend_type:-none}). Set the backend input of terraform-setup, or save: false." >&2
    exit 1
    ;;
esac
object="plans/${key#/}.tfplan.gz"

plan_file="$(jq -r '.plan_file' "${meta}")"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
gzip -c "${ARTIFACT_DIR}/${plan_file}" >"${work}/plan.gz"
if command -v sha256sum >/dev/null 2>&1; then sha="$(sha256sum "${work}/plan.gz" | cut -d' ' -f1)"; else sha="$(shasum -a 256 "${work}/plan.gz" | cut -d' ' -f1)"; fi

case "${backend_type}" in
  s3)
    bucket="$(cfg bucket)"
    region="$(cfg region)"
    if ! aws s3api put-object --bucket "${bucket}" --key "${object}" --body "${work}/plan.gz" --region "${region}" --output json >"${work}/put.json" 2>"${work}/put.err"; then
      echo "::error::terraform-plan: could not store the plan at s3://${bucket}/${object}: $(tail -1 "${work}/put.err"). The identity needs s3:PutObject on arn:aws:s3:::${bucket}/plans/*." >&2
      exit 1
    fi
    version="$(jq -r '.VersionId // empty' "${work}/put.json" 2>/dev/null || true)"
    location="s3://${bucket}/${object}"
    # shellcheck disable=SC2016 # jq variables, not shell
    record '{type: "s3", bucket: $bucket, key: $key, region: $region, version_id: $version, sha256: $sha}' \
      --arg bucket "${bucket}" --arg key "${object}" --arg region "${region}" --arg version "${version}" --arg sha "${sha}"
    ;;
  azurerm)
    account="$(cfg storage_account_name)"
    container="$(cfg container_name)"
    if ! az storage blob upload --auth-mode login --only-show-errors --overwrite \
      --account-name "${account}" --container-name "${container}" --name "${object}" --file "${work}/plan.gz" >/dev/null 2>"${work}/put.err"; then
      echo "::error::terraform-plan: could not store the plan at ${account}/${container}/${object}: $(tail -1 "${work}/put.err"). The identity needs Storage Blob Data Contributor on plans/* of the container." >&2
      exit 1
    fi
    location="https://${account}.blob.core.windows.net/${container}/${object}"
    # shellcheck disable=SC2016 # jq variables, not shell
    record '{type: "azurerm", account: $account, container: $container, key: $key, sha256: $sha}' \
      --arg account "${account}" --arg container "${container}" --arg key "${object}" --arg sha "${sha}"
    ;;
esac

# Only the metadata stays in the GitHub artifact.
rm -f "${ARTIFACT_DIR:?}/${plan_file}"
echo "The plan is stored at ${location}. The GitHub artifact holds only its location and SHA-256."
