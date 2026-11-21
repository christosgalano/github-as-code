#!/usr/bin/env bash
# github-app-token: export-token.sh (the token as an environment variable) and permissions.sh (what the token asks for).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

export_script="${ACTIONS}/github-app-token/export-token.sh"
permissions_script="${ACTIONS}/github-app-token/permissions.sh"
WORK="$(new_tmp)"

export_token() { # <name> [env...]
  local name="$1"
  shift
  : >"${WORK}/${name}.env"
  env TOKEN=ghs_secrettoken GITHUB_ENV="${WORK}/${name}.env" "$@" "${export_script}" >"${WORK}/${name}.console" 2>&1
}

export_token tok
assert_eq "token exported as GITHUB_TOKEN by default, and its name remembered for redaction" "GITHUB_TOKEN=ghs_secrettoken
TERRAFORM_REDACT_ENV=GITHUB_TOKEN" "$(cat "${WORK}/tok.env")"
assert_contains "token is masked" "$(cat "${WORK}/tok.console")" "::add-mask::ghs_secrettoken"
assert_not_contains "console never shows the token" "$(grep -v '::add-mask::' "${WORK}/tok.console")" "ghs_secrettoken"

export_token named EXPORT_AS=APP_TOKEN
assert_eq "export-as names the variable, and that name is remembered" "APP_TOKEN=ghs_secrettoken
TERRAFORM_REDACT_ENV=APP_TOKEN" "$(cat "${WORK}/named.env")"
export_token tfvar EXPORT_AS=TF_VAR_github_token
assert_eq "export-as can be a Terraform variable" "TF_VAR_github_token=ghs_secrettoken" "$(head -1 "${WORK}/tfvar.env")"

# The names env-names.sh refuses, not a list of its own: TF_LOG, GH_TOKEN and GIT_* are among them.
for bad in lower TF_VAR_ PATH GITHUB_ENV AWS_SESSION_TOKEN LD_PRELOAD TF_CLI_ARGS TF_LOG GH_TOKEN GIT_ASKPASS HTTPS_PROXY; do
  if export_token "bad-${bad}" EXPORT_AS="${bad}"; then fail "export-as ${bad} is refused"; else pass "export-as ${bad} is refused"; fi
  assert_eq "export-as ${bad}: nothing written" "" "$(cat "${WORK}/bad-${bad}.env")"
done

# --- permissions.sh: what the token asks for ----------------------------------------------------------------------------
permissions() { # <name> [env...]
  local name="$1"
  shift
  : >"${WORK}/${name}.perm"
  env GITHUB_OUTPUT="${WORK}/${name}.perm" "$@" "${permissions_script}" >"${WORK}/${name}.console" 2>&1
}

permissions singles PERMISSION_MEMBERS=read PERMISSION_ADMINISTRATION=read
assert_eq "single inputs: passed on as they are" "read read" "$(output_value "${WORK}/singles.perm" members) $(output_value "${WORK}/singles.perm" administration)"
assert_eq "single inputs: the others stay empty" "" "$(output_value "${WORK}/singles.perm" organization-custom-org-roles)"
assert_eq "single inputs: one output per permission" "11" "$(wc -l <"${WORK}/singles.perm" | tr -d ' ')"

permissions pages PERMISSION_PAGES=read
assert_eq "single input: pages is passed on" "read" "$(output_value "${WORK}/pages.perm" pages)"

permissions actions PERMISSION_ACTIONS=read
assert_eq "single input: actions is passed on" "read" "$(output_value "${WORK}/actions.perm" actions)"

permissions none
assert_eq "nothing asked for: every output empty (the App's own permissions)" "" "$(tr -d '\n' <"${WORK}/none.perm" | sed 's/[a-z-]*=//g')"

permissions json PERMISSIONS='{"members":"read","organization_custom_org_roles":"read"}'
assert_eq "permissions: members" "read" "$(output_value "${WORK}/json.perm" members)"
assert_eq "permissions: a key with _ becomes the output with -" "read" "$(output_value "${WORK}/json.perm" organization-custom-org-roles)"
assert_eq "permissions: what is left out is not asked for" "" "$(output_value "${WORK}/json.perm" administration)"
assert_contains "permissions: the log says what is asked for" "$(cat "${WORK}/json.console")" "members read, organization_custom_org_roles read"

permissions jsonactions PERMISSIONS='{"actions":"read"}'
assert_eq "permissions: actions, so a token can read environments" "read" "$(output_value "${WORK}/jsonactions.perm" actions)"
assert_eq "permissions: actions alone leaves the others empty" "" "$(output_value "${WORK}/jsonactions.perm" members)"

if permissions both PERMISSIONS='{"members":"read"}' PERMISSION_ADMINISTRATION=read; then fail "permissions and a single input together are refused"; else pass "permissions and a single input together are refused"; fi
assert_contains "both: names the single input" "$(cat "${WORK}/both.console")" "not both (permissions is set, and so is permission-administration)"
assert_eq "both: no output" "" "$(cat "${WORK}/both.perm")"

if permissions unknown PERMISSIONS='{"members":"read","organization_secrets":"read"}'; then fail "an unknown permission is refused"; else pass "an unknown permission is refused"; fi
assert_contains "unknown: names it and the known ones" "$(cat "${WORK}/unknown.console")" "organization_secrets is not a permission this action can ask for (one of: members, "
assert_eq "unknown: no output" "" "$(cat "${WORK}/unknown.perm")"

if permissions badlevel PERMISSIONS='{"members":"all"}'; then fail "an unknown level is refused"; else pass "an unknown level is refused"; fi
assert_contains "bad level: says which" "$(cat "${WORK}/badlevel.console")" "members: the level must be read, write or admin, got all"

for bad in '[]' '{}' '{"members":1}' 'members=read'; do
  if permissions notobject PERMISSIONS="${bad}"; then fail "permissions ${bad} is refused"; else pass "permissions ${bad} is refused"; fi
done
assert_contains "not an object: shows the shape" "$(cat "${WORK}/notobject.console")" 'for example {"members": "read"}'

finish
