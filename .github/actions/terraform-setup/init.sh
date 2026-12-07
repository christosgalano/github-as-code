#!/usr/bin/env bash
# terraform init for the terraform-setup action. Runs in the Terraform root.
#
# In: INIT (true|false), BACKEND (s3, azurerm or empty: see backend.sh), BACKEND_CONFIG (one key=value per line, or a JSON object {"bucket": "...", "key": "...", ...}),
#     BACKEND_KEY, LOCKFILE (value for -lockfile, may be empty).
# A failed init with azurerm that the state store refused (403) also says how to create a missing state.
set -euo pipefail

{
  echo "TF_IN_AUTOMATION=true"
  echo "TF_INPUT=false"
} >>"${GITHUB_ENV:-/dev/null}"

echo "::group::terraform version"
terraform version
echo "::endgroup::"

if [ "${INIT:-true}" != "true" ]; then
  echo "init skipped (init: ${INIT})"
  exit 0
fi

args=(-input=false)
[ -z "${LOCKFILE:-}" ] || args+=("-lockfile=${LOCKFILE}")

backend_config="${BACKEND_CONFIG:-}"
case "${backend_config#"${backend_config%%[![:space:]]*}"}" in
  "{"*)
    if ! backend_config="$(jq -r 'if type == "object" and all(.[]; type == "string") then to_entries[] | "\(.key)=\(.value)" else error("not an object of strings") end' <<<"${BACKEND_CONFIG}" 2>/dev/null)"; then
      echo '::error::terraform-setup: a JSON backend-config must be an object of setting to value, for example {"bucket": "state-bucket", "region": "eu-west-2"}' >&2
      exit 2
    fi
    ;;
esac

while IFS= read -r line; do
  case "${line}" in
    "" | "#"*) continue ;;
    *=*) args+=("-backend-config=${line}") ;;
    *)
      echo "::error::terraform-setup: backend-config lines must be key=value, got '${line}'" >&2
      exit 2
      ;;
  esac
done <<<"${backend_config}"

if [ -n "${BACKEND:-}" ]; then
  # backend.sh sets the key itself (with TF_STATE_PREFIX); extra backend-config lines still apply on top.
  generated="$("$(dirname "${BASH_SOURCE[0]}")/backend.sh")"
  while IFS= read -r line; do
    [ -z "${line}" ] || args+=("-backend-config=${line}")
  done <<<"${generated}"
elif [ -n "${BACKEND_KEY:-}" ]; then
  args+=("-backend-config=key=${BACKEND_KEY}")
fi

echo "::group::terraform init"
echo "terraform init ${args[*]}"
log="$(mktemp)"
trap 'rm -f "${log}"' EXIT
status=0
terraform init "${args[@]}" 2>&1 | tee "${log}" || status=$?
echo "::endgroup::"
if [ "${status}" -ne 0 ]; then
  # With azurerm, init writes an empty state when the blob is missing, even with -lock=false, and a read-only plan identity
  # gets a 403 for it. Name the fix rather than leave a bare authorisation error.
  if [ "${BACKEND:-}" = azurerm ] && grep -qE 'StatusCode=403|status code 403|AuthorizationPermissionMismatch|AuthorizationFailure' "${log}"; then
    key="${TF_STATE_PREFIX:+${TF_STATE_PREFIX%/}/}${BACKEND_KEY:-}"
    echo "::error::terraform-setup: the state store refused this identity (403). If ${key} does not exist yet, init tries to write it empty, which a read-only plan identity cannot: upload the empty state once with the apply identity (docs/operations/pipeline.md, the state store)." >&2
  fi
  exit "${status}"
fi
