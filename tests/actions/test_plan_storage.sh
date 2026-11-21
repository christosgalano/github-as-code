#!/usr/bin/env bash
# A saved plan next to the state: store-plan.sh (terraform-plan) and fetch-plan.sh (terraform-apply) with a stub aws (S3)
# and a stub az (Azure Blob).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

store="${ACTIONS}/terraform-plan/store-plan.sh"
fetch="${ACTIONS}/terraform-apply/fetch-plan.sh"
WORK="$(new_tmp)"
mkdir -p "${WORK}/s3" "${WORK}/az"

# A root after `terraform init`, and what plan.sh leaves in the artifact directory.
new_root() { # <name> [s3|azurerm|local]
  local dir="${WORK}/$1"
  mkdir -p "${dir}/root/.terraform" "${dir}/artifact"
  case "${2:-s3}" in
    s3) echo '{"backend":{"type":"s3","config":{"bucket":"state-bucket","key":"accounts/dev/vpc/terraform.tfstate","region":"eu-west-2"}}}' >"${dir}/root/.terraform/terraform.tfstate" ;;
    azurerm) echo '{"backend":{"type":"azurerm","config":{"storage_account_name":"acmestate","container_name":"tfstate","key":"dev/vpc.tfstate"}}}' >"${dir}/root/.terraform/terraform.tfstate" ;;
    *) echo '{"backend":{"type":"local","config":{"path":"x"}}}' >"${dir}/root/.terraform/terraform.tfstate" ;;
  esac
  echo "the binary plan" >"${dir}/artifact/tfplan"
  echo '{"commit":"abc","plan_file":"tfplan"}' >"${dir}/artifact/plan-meta.json"
}
store_in() { # <name> [env...]
  local name="$1"
  shift
  (cd "${WORK}/${name}/root" && env PATH="${STUBS}:${PATH}" STUB_CLI_LOG="${WORK}/${name}/cli.log" STUB_S3="${WORK}/s3" STUB_AZ="${WORK}/az" \
    ARTIFACT_DIR="${WORK}/${name}/artifact" "$@" "${store}" >"${WORK}/${name}/store.console" 2>&1)
}
fetch_in() { # <name> [env...]: the reason of a refusal is in $WORK/<name>/fetch.out
  local name="$1"
  shift
  env PATH="${STUBS}:${PATH}" STUB_CLI_LOG="${WORK}/${name}/cli.log" STUB_S3="${WORK}/s3" STUB_AZ="${WORK}/az" PLAN_DIR="${WORK}/${name}/artifact" \
    "$@" "${fetch}" >"${WORK}/${name}/fetch.out" 2>&1
}
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
object="${WORK}/s3/state-bucket/plans/accounts/dev/vpc/terraform.tfstate.tfplan.gz"

# --- state in S3: the plan goes to the bucket, the artifact keeps only the metadata -----------------------------------
new_root main
if store_in main; then pass "store: a plan with state in S3 is stored"; else fail "store: a plan with state in S3 is stored" "$(cat "${WORK}/main/store.console")"; fi
assert_file "store: next to the state, under plans/" "${object}"
assert_eq "store: the stored object is the gzipped plan" "the binary plan" "$(gzip -dc "${object}")"
assert_eq "store: the artifact keeps only the metadata" "plan-meta.json" "$(ls "${WORK}/main/artifact")"
meta="${WORK}/main/artifact/plan-meta.json"
assert_eq "store: the metadata says S3" "s3" "$(jq -r .storage.type "${meta}")"
assert_eq "store: and names the bucket" "state-bucket" "$(jq -r .storage.bucket "${meta}")"
assert_eq "store: and the key" "plans/accounts/dev/vpc/terraform.tfstate.tfplan.gz" "$(jq -r .storage.key "${meta}")"
assert_eq "store: and the region" "eu-west-2" "$(jq -r .storage.region "${meta}")"
assert_eq "store: and the S3 version" "v-123" "$(jq -r .storage.version_id "${meta}")"
assert_eq "store: and the SHA-256 of the object" "$(sha "${object}")" "$(jq -r .storage.sha256 "${meta}")"
assert_eq "store: the rest of the metadata is kept" "abc" "$(jq -r .commit "${meta}")"
assert_contains "store: one upload to the bucket of the state, in its region" "$(cat "${WORK}/main/cli.log")" "s3api put-object --bucket state-bucket --key plans/accounts/dev/vpc/terraform.tfstate.tfplan.gz"
assert_contains "store: in the region of the state" "$(cat "${WORK}/main/cli.log")" "--region eu-west-2"
assert_contains "store: says where the plan is" "$(cat "${WORK}/main/store.console")" "s3://state-bucket/plans/accounts/dev/vpc/terraform.tfstate.tfplan.gz"

if fetch_in main; then pass "fetch: the stored plan comes back"; else fail "fetch: the stored plan comes back" "$(cat "${WORK}/main/fetch.out")"; fi
assert_eq "fetch: the plan is the one that was stored" "the binary plan" "$(cat "${WORK}/main/artifact/tfplan")"
assert_contains "fetch: asks for the exact version" "$(cat "${WORK}/main/cli.log")" "--version-id v-123"

# --- the store can be written by other runs: a replaced plan is refused ---------------------------------------------------
new_root swapped
store_in swapped
echo "another plan" | gzip -c >"${object}"
if fetch_in swapped; then fail "fetch: a plan that was replaced in the bucket is refused"; else pass "fetch: a plan that was replaced in the bucket is refused"; fi
assert_contains "replaced plan: says why" "$(cat "${WORK}/swapped/fetch.out")" "is not the one this run's plan job stored"
assert_no_file "replaced plan: nothing is unpacked" "${WORK}/swapped/artifact/tfplan"

# The plan is gone (lifecycle rule) or the identity cannot read it.
new_root gone
store_in gone
rm -f "${object}"
if fetch_in gone; then fail "fetch: a plan that is gone is refused"; else pass "fetch: a plan that is gone is refused"; fi
assert_contains "gone: says what to do and which permission" "$(cat "${WORK}/gone/fetch.out")" "It may have expired (start a new run), or the identity lacks s3:GetObject"

# Metadata that does not point under plans/ is refused before any download.
new_root badmeta
store_in badmeta
jq '.storage.key = "accounts/dev/vpc/terraform.tfstate"' "${WORK}/badmeta/artifact/plan-meta.json" >"${WORK}/badmeta/meta.new"
mv "${WORK}/badmeta/meta.new" "${WORK}/badmeta/artifact/plan-meta.json"
: >"${WORK}/badmeta/cli.log"
if fetch_in badmeta; then fail "fetch: a key outside plans/ is refused"; else pass "fetch: a key outside plans/ is refused"; fi
assert_eq "bad metadata: no download" "" "$(cat "${WORK}/badmeta/cli.log")"

new_root nohash
store_in nohash
jq 'del(.storage.sha256)' "${WORK}/nohash/artifact/plan-meta.json" >"${WORK}/nohash/meta.new"
mv "${WORK}/nohash/meta.new" "${WORK}/nohash/artifact/plan-meta.json"
if fetch_in nohash; then fail "fetch: metadata without a SHA-256 is refused"; else pass "fetch: metadata without a SHA-256 is refused"; fi

new_root unknown
store_in unknown
jq '.storage.type = "gcs"' "${WORK}/unknown/artifact/plan-meta.json" >"${WORK}/unknown/meta.new"
mv "${WORK}/unknown/meta.new" "${WORK}/unknown/artifact/plan-meta.json"
if fetch_in unknown; then fail "fetch: an unknown storage is refused"; else pass "fetch: an unknown storage is refused"; fi
assert_contains "unknown storage: names it" "$(cat "${WORK}/unknown/fetch.out")" "unknown plan storage ('gcs')"

# Metadata that was never stored (no storage record) names nowhere to fetch from.
new_root unstored
if fetch_in unstored; then fail "fetch: metadata without a storage record is refused"; else pass "fetch: metadata without a storage record is refused"; fi
assert_contains "unstored: says where the plan should be" "$(cat "${WORK}/unstored/fetch.out")" "does not say where the plan is stored"

# --- a bucket without versioning: the hash alone decides ---------------------------------------------------------------
new_root unversioned
store_in unversioned STUB_UNVERSIONED=1
assert_eq "unversioned bucket: no version recorded" "" "$(jq -r .storage.version_id "${WORK}/unversioned/artifact/plan-meta.json")"
if fetch_in unversioned; then pass "unversioned bucket: the plan comes back"; else fail "unversioned bucket: the plan comes back" "$(cat "${WORK}/unversioned/fetch.out")"; fi
assert_not_contains "unversioned bucket: no version asked for" "$(cat "${WORK}/unversioned/cli.log")" "--version-id"

# --- the identity cannot write under plans/ ----------------------------------------------------------------------------
new_root denied
if store_in denied STUB_FAIL=1; then fail "store: a refused upload fails the step"; else pass "store: a refused upload fails the step"; fi
assert_contains "refused upload: names the permission" "$(cat "${WORK}/denied/store.console")" "s3:PutObject on arn:aws:s3:::state-bucket/plans/*"
assert_file "refused upload: the plan is not lost from the runner" "${WORK}/denied/artifact/tfplan"

# --- state in Azure Blob Storage --------------------------------------------------------------------------------------
blob="${WORK}/az/acmestate/tfstate/plans/dev/vpc.tfstate.tfplan.gz"
new_root azure azurerm
if store_in azure; then pass "store: a plan with state in Azure is stored"; else fail "store: a plan with state in Azure is stored" "$(cat "${WORK}/azure/store.console")"; fi
assert_file "azure: next to the state, under plans/" "${blob}"
assert_eq "azure: the stored blob is the gzipped plan" "the binary plan" "$(gzip -dc "${blob}")"
ameta="${WORK}/azure/artifact/plan-meta.json"
assert_eq "azure: the metadata says azurerm" "azurerm" "$(jq -r .storage.type "${ameta}")"
assert_eq "azure: and names the account" "acmestate" "$(jq -r .storage.account "${ameta}")"
assert_eq "azure: and the container" "tfstate" "$(jq -r .storage.container "${ameta}")"
assert_eq "azure: and the key" "plans/dev/vpc.tfstate.tfplan.gz" "$(jq -r .storage.key "${ameta}")"
assert_eq "azure: and the SHA-256 of the blob" "$(sha "${blob}")" "$(jq -r .storage.sha256 "${ameta}")"
assert_eq "azure: the artifact keeps only the metadata" "plan-meta.json" "$(ls "${WORK}/azure/artifact")"
assert_contains "azure: signs in with the identity of the job" "$(cat "${WORK}/azure/cli.log")" "--auth-mode login"
assert_contains "azure: says where the plan is" "$(cat "${WORK}/azure/store.console")" "https://acmestate.blob.core.windows.net/tfstate/plans/dev/vpc.tfstate.tfplan.gz"
if fetch_in azure; then pass "azure fetch: the stored plan comes back"; else fail "azure fetch: the stored plan comes back" "$(cat "${WORK}/azure/fetch.out")"; fi
assert_eq "azure fetch: the plan is the one that was stored" "the binary plan" "$(cat "${WORK}/azure/artifact/tfplan")"
echo "another plan" | gzip -c >"${blob}"
rm -f "${WORK}/azure/artifact/tfplan"
if fetch_in azure; then fail "azure fetch: a blob that was replaced is refused"; else pass "azure fetch: a blob that was replaced is refused"; fi
assert_contains "azure replaced blob: says why" "$(cat "${WORK}/azure/fetch.out")" "is not the one this run's plan job stored"
rm -f "${blob}"
if fetch_in azure; then fail "azure fetch: a blob that is gone is refused"; else pass "azure fetch: a blob that is gone is refused"; fi
assert_contains "azure gone: names the permission" "$(cat "${WORK}/azure/fetch.out")" "Storage Blob Data Reader"
new_root azdenied azurerm
if store_in azdenied STUB_FAIL=1; then fail "azure store: a refused upload fails the step"; else pass "azure store: a refused upload fails the step"; fi
assert_contains "azure refused upload: names the permission" "$(cat "${WORK}/azdenied/store.console")" "Storage Blob Data Contributor"
assert_file "azure refused upload: the plan is not lost from the runner" "${WORK}/azdenied/artifact/tfplan"

# --- a root that cannot say where its state is ------------------------------------------------------------------------
new_root local local
if store_in local; then fail "store: local state is refused"; else pass "store: local state is refused"; fi
assert_contains "local state: reason names the backend" "$(cat "${WORK}/local/store.console")" "no s3 or azurerm backend (local)"
assert_file "local state: the plan is still on the runner" "${WORK}/local/artifact/tfplan"
assert_eq "local state: no call to a cloud" "" "$(cat "${WORK}/local/cli.log" 2>/dev/null || true)"

new_root nobackend local
rm -f "${WORK}/nobackend/root/.terraform/terraform.tfstate"
if store_in nobackend; then fail "store: missing backend metadata is refused"; else pass "store: missing backend metadata is refused"; fi
assert_contains "missing backend: says why" "$(cat "${WORK}/nobackend/store.console")" "could not confirm the backend"

new_root unreadable
echo "not json" >"${WORK}/unreadable/root/.terraform/terraform.tfstate"
if store_in unreadable; then fail "store: an unreadable backend file fails"; else pass "store: an unreadable backend file fails"; fi
assert_contains "unreadable backend: says why" "$(cat "${WORK}/unreadable/store.console")" "could not confirm the backend"

new_root nokey
echo '{"backend":{"type":"s3","config":{"bucket":"state-bucket","region":"eu-west-2"}}}' >"${WORK}/nokey/root/.terraform/terraform.tfstate"
if store_in nokey; then fail "store: a backend without a key is refused"; else pass "store: a backend without a key is refused"; fi
assert_contains "no key: says why" "$(cat "${WORK}/nokey/store.console")" "has no key to store the plan next to"

new_root abs_data
mv "${WORK}/abs_data/root/.terraform" "${WORK}/abs_data/custom-data"
if store_in abs_data TF_DATA_DIR="${WORK}/abs_data/custom-data"; then pass "store: TF_DATA_DIR locates the backend"; else fail "store: TF_DATA_DIR locates the backend"; fi
assert_eq "TF_DATA_DIR: the plan went to the state bucket" "s3" "$(jq -r .storage.type "${WORK}/abs_data/artifact/plan-meta.json")"

# --- apply.sh: a refusal reaches the apply report -------------------------------------------------------------------
new_root report
store_in report
rm -f "${object}"
mkdir -p "${WORK}/report/ws"
if (cd "${WORK}/report/ws" && env PATH="${STUBS}:${PATH}" STUB_CLI_LOG="${WORK}/report/cli.log" STUB_S3="${WORK}/s3" ENVIRONMENT=unit \
  PLAN_DIR="${WORK}/report/artifact" LOG_DIR="${WORK}/report/logs" GITHUB_OUTPUT="${WORK}/report/out" GITHUB_SHA=abc \
  "${ACTIONS}/terraform-apply/apply.sh" >"${WORK}/report/console" 2>&1); then fail "apply: a plan that cannot be fetched is not applied"; else pass "apply: a plan that cannot be fetched is not applied"; fi
assert_contains "apply: the report log says why" "$(cat "$(output_value "${WORK}/report/out" log-path)")" "could not download the plan from s3://state-bucket/plans/"
assert_contains "apply: and that nothing was applied" "$(cat "$(output_value "${WORK}/report/out" log-path)")" "The saved plan was not applied."

finish
