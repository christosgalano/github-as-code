#!/usr/bin/env bash
# Brings the saved plan back from plans/ next to the state, for apply.sh. Runs before any check of the plan file.
#
# In:  PLAN_DIR (the downloaded GitHub artifact: plan-meta.json).
# Out: PLAN_DIR also holds the plan. On a refusal: one line that says why on stdout, exit 1.
#
# plan-meta.json comes from the GitHub artifact of this run, which nobody outside the run can write. It names the object
# and its SHA-256. The object itself is in a store that other runs can write, so it is trusted only when its hash
# matches: a plan that was replaced or changed is refused.
set -euo pipefail

: "${PLAN_DIR:?}"
meta="${PLAN_DIR}/plan-meta.json"
[ -f "${meta}" ] || exit 0 # apply.sh reports the missing metadata

m() { jq -r --arg k "$1" '.storage[$k] // empty' "${meta}"; }
type="$(m type)"
key="$(m key)"
want="$(m sha256)"
plan_file="$(jq -r '.plan_file // empty' "${meta}")"
if ! [[ "${key}" == plans/* ]] || ! [[ "${want}" =~ ^[0-9a-f]{64}$ ]] || [ -z "${plan_file}" ]; then
  echo "plan-meta.json does not say where the plan is stored (a key under plans/ and a sha256)"
  exit 1
fi

case "${plan_file}" in
  */*)
    echo "plan-meta.json has an invalid plan file name ('${plan_file}')"
    exit 1
    ;;
esac

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
case "${type}" in
  s3)
    args=(--bucket "$(m bucket)" --key "${key}" --region "$(m region)")
    version="$(m version_id)"
    [ -z "${version}" ] || args+=(--version-id "${version}")
    location="s3://$(m bucket)/${key}"
    if ! aws s3api get-object "${args[@]}" "${work}/plan.gz" >/dev/null 2>"${work}/get.err"; then
      echo "could not download the plan from ${location}: $(tail -1 "${work}/get.err"). It may have expired (start a new run), or the identity lacks s3:GetObject (and s3:GetObjectVersion) on plans/*"
      exit 1
    fi
    ;;
  azurerm)
    location="$(m account)/$(m container)/${key}"
    if ! az storage blob download --auth-mode login --only-show-errors \
      --account-name "$(m account)" --container-name "$(m container)" --name "${key}" --file "${work}/plan.gz" >/dev/null 2>"${work}/get.err"; then
      echo "could not download the plan from ${location}: $(tail -1 "${work}/get.err"). It may have expired (start a new run), or the identity lacks Storage Blob Data Reader on plans/*"
      exit 1
    fi
    ;;
  *)
    echo "plan-meta.json names an unknown plan storage ('${type}')"
    exit 1
    ;;
esac

if command -v sha256sum >/dev/null 2>&1; then have="$(sha256sum "${work}/plan.gz" | cut -d' ' -f1)"; else have="$(shasum -a 256 "${work}/plan.gz" | cut -d' ' -f1)"; fi
if [ "${have}" != "${want}" ]; then
  echo "the plan at ${location} is not the one this run's plan job stored (its SHA-256 differs); start a new run"
  exit 1
fi
gzip -dc "${work}/plan.gz" >"${PLAN_DIR}/${plan_file}"
