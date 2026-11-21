#!/usr/bin/env bash
# Decides the permissions the installation token asks for, for actions/create-github-app-token.
#
# In:  PERMISSIONS (optional: a JSON object of permission to level, for example {"members": "read"}), and one
#      PERMISSION_<NAME> per permission input of the action (MEMBERS, ADMINISTRATION, ...), GITHUB_OUTPUT.
# Out: one output per permission, named as the input of create-github-app-token without "permission-" (members,
#      organization-custom-org-roles). Empty means "not asked for".
#
# PERMISSIONS and the single inputs are two ways to say the same thing, so only one may be used. Once any permission is
# asked for, the token has only those (plus metadata read), so a permission left out of PERMISSIONS is not granted.
# A key that is not in the list below is refused, not dropped: dropping it would give a token that cannot do what the
# caller expects, or, with no other key, the App's full permissions.
set -euo pipefail

out="${GITHUB_OUTPUT:-/dev/null}"
known="members administration actions contents pull_requests pages repository_custom_properties organization_administration organization_custom_properties organization_custom_roles organization_custom_org_roles"

single() { # <permission>: the value of its PERMISSION_<NAME> input, empty when unset
  printenv "PERMISSION_$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')" || true
}

singles=""
for k in ${known}; do
  [ -z "$(single "${k}")" ] || singles="${singles} ${k//_/-}"
done

if [ -z "${PERMISSIONS:-}" ]; then
  for k in ${known}; do
    echo "${k//_/-}=$(single "${k}")" >>"${out}"
  done
  exit 0
fi

if [ -n "${singles}" ]; then
  echo "::error::github-app-token: use either permissions or the permission-* inputs, not both (permissions is set, and so is${singles// / permission-})" >&2
  exit 2
fi

if ! jq -e 'type == "object" and length > 0 and all(.[]; type == "string")' <<<"${PERMISSIONS}" >/dev/null 2>&1; then
  echo '::error::github-app-token: permissions must be a JSON object of permission to level, for example {"members": "read"}' >&2
  exit 2
fi

problems="$(jq -r --arg known "${known}" '
  ($known | split(" ")) as $k
  | to_entries[]
  | if (.key | IN($k[]) | not) then "\(.key) is not a permission this action can ask for (one of: \($k | join(", ")))"
    elif (.value | IN("read", "write", "admin") | not) then "\(.key): the level must be read, write or admin, got \(.value)"
    else empty end' <<<"${PERMISSIONS}")"
if [ -n "${problems}" ]; then
  while IFS= read -r p; do echo "::error::github-app-token: ${p}" >&2; done <<<"${problems}"
  exit 2
fi

for k in ${known}; do
  echo "${k//_/-}=$(jq -r --arg k "${k}" '.[$k] // empty' <<<"${PERMISSIONS}")" >>"${out}"
done
echo "The token asks for: $(jq -r 'to_entries | map("\(.key) \(.value)") | join(", ")' <<<"${PERMISSIONS}")"
