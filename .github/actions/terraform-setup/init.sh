#!/usr/bin/env bash
# terraform init for the terraform-setup action. Runs in the Terraform root.
#
# In: INIT (true|false), BACKEND (s3, azurerm or empty: see backend.sh), BACKEND_CONFIG (one key=value per line, or a JSON object {"bucket": "...", "key": "...", ...}),
#     BACKEND_KEY, LOCKFILE (value for -lockfile, may be empty).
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
terraform init "${args[@]}"
echo "::endgroup::"
