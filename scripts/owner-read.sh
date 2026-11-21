#!/usr/bin/env bash
# For an organisation Owner to run once. Reads what a token without admin:org cannot see, so the permissions model
# (docs/design/permissions-model/) and the schemas can be checked against the live organisation: the base permission and member
# privileges, 2FA, SAML SSO, Actions approval, the Owners, organisation and custom repository roles, outside collaborators and
# pending invitations, the ruleset bypass lists, the installed Apps and the custom properties. Reads only (GET), changes nothing.
#
# Writes one JSON file per question and summary.txt to out-dir, then packs them into out-dir.tar.gz: that one file is what to
# send back. A call that fails is reported and skipped, so a partial run still leaves what it could read. The output holds
# logins and who has 2FA off, never emails or secret values: send it in a direct message, not a channel, and keep it out of git.
#
# Usage: bash owner-read.sh <org> [out-dir]   (out-dir defaults to ./owner-read-<org>-<date>)
# Needs: bash, gh logged in as an Owner, jq. When the token lacks the admin:org scope the script offers to add it (gh opens the
# browser) and to remove it again at the end.
set -euo pipefail

org="${1:?usage: bash owner-read.sh <org> [out-dir]}"
out="${2:-owner-read-${org}-$(date +%F)}"

for tool in gh jq; do
  command -v "$tool" >/dev/null || { echo "needs ${tool}: install it (on a Mac: brew install ${tool}) and run this again" >&2; exit 1; }
done
gh auth status -h github.com >/dev/null 2>&1 || { echo "gh is not logged in: run gh auth login, then this again" >&2; exit 1; }

ask() { # question; true on yes. Without a terminal the answer is no.
  local reply
  [ -t 0 ] || return 1
  read -r -p "$1 [y/N] " reply
  case "$reply" in [yY]*) return 0 ;; *) return 1 ;; esac
}
token_scopes() { gh api --include user 2>/dev/null | tr -d '\r' | awk -F': ' 'tolower($1)=="x-oauth-scopes"{print $2}'; }
has_admin_org() { case ",$(token_scopes | tr -d ' ')," in *,admin:org,*) return 0 ;; *) return 1 ;; esac; }

login="$(gh api user --jq .login)"
role="$(gh api "orgs/${org}/memberships/${login}" --jq .role 2>/dev/null || echo none)"
echo "reading ${org} as ${login} (role in the organisation: ${role})"
if [ "$role" != "admin" ] && [ -z "${ALLOW_NON_OWNER:-}" ]; then
  echo "${login} is not an Owner of ${org}, so GitHub would refuse most of the reads. Ask an Owner to run it." >&2
  exit 1
fi

added_scope=""
if ! has_admin_org; then
  echo "The token has no admin:org scope, which the reads need (the script still only reads)."
  if ask "Add it now? gh opens the browser to confirm."; then
    gh auth refresh -h github.com -s admin:org
    added_scope=1
  else
    echo "Continuing without it: most reads will be refused." >&2
  fi
fi

mkdir -p "$out"
chmod 700 "$out"
failed=()

# one <name> <path> <jq> [gh args]: a single answer, reduced by a jq filter.
one() {
  local name="$1" path="$2" filter="$3" err method=GET
  shift 3
  [ "$path" = graphql ] && method=POST # GraphQL queries are POSTs; the query itself only reads
  if ! gh api --method "$method" "$path" --jq "$filter" "$@" >"${out}/${name}.json" 2>"${out}/.err"; then
    err="$(head -c 200 "${out}/.err" | tr '\n' ' ')"
    echo "  could not read ${path}: ${err}" >&2
    rm -f "${out}/${name}.json"
    failed+=("${name}")
    return 1
  fi
}

# list <name> <path> <jq>: every page, the jq filter emitting one item at a time; saved as one array.
# gh --jq prints strings raw (alice, not "alice"), so each item is re-encoded with tojson before jq -s reads it.
list() {
  local name="$1" path="$2" filter="$3" err
  if ! gh api --method GET --paginate "$path" --jq "(${filter}) | tojson" 2>"${out}/.err" | jq -s . >"${out}/${name}.json"; then
    err="$(head -c 200 "${out}/.err" | tr '\n' ' ')"
    echo "  could not read ${path}: ${err}" >&2
    rm -f "${out}/${name}.json"
    failed+=("${name}")
    return 1
  fi
}

echo "organisation settings and member privileges"
one org "orgs/${org}" '{plan: .plan.name, default_repository_permission, two_factor_requirement_enabled, web_commit_signoff_required,
  members_can_create_repositories, members_can_create_public_repositories, members_can_create_private_repositories,
  members_can_create_internal_repositories, members_allowed_repository_creation_type, members_can_delete_repositories,
  members_can_change_repo_visibility, members_can_invite_outside_collaborators, members_can_create_teams,
  members_can_fork_private_repositories, members_can_delete_issues, members_can_create_pages, deploy_keys_enabled_for_repositories,
  secret_scanning_enabled_for_new_repositories, secret_scanning_push_protection_enabled_for_new_repositories}' || true
# shellcheck disable=SC2016 # $org is a GraphQL variable, not a shell one
one sso graphql '.data.organization' -f org="$org" -f query='query($org: String!) { organization(login: $org) {
  requiresTwoFactorAuthentication ipAllowListEnabledSetting samlIdentityProvider { issuer ssoUrl } } }' || true
one actions "orgs/${org}/actions/permissions" . || true
one actions-workflow "orgs/${org}/actions/permissions/workflow" . || true
# Which repositories may run Actions (config/repos/*.yaml `actions: true` must match), and the names the API gives the
# permissions a custom repository role can add (config/org/repository-roles/ uses them).
list actions-repositories "orgs/${org}/actions/permissions/repositories?per_page=100" '.repositories[] | .name' || true
list repository-fine-grained-permissions "orgs/${org}/repository-fine-grained-permissions" '.[] | {name, description}' || true

echo "people"
list owners "orgs/${org}/members?role=admin&per_page=100" '.[].login' || true
list members-2fa-disabled "orgs/${org}/members?filter=2fa_disabled&per_page=100" '.[].login' || true
list members-2fa-insecure "orgs/${org}/members?filter=2fa_insecure&per_page=100" '.[].login' || true
list outside-collaborators "orgs/${org}/outside_collaborators?per_page=100" '.[].login' || true
list outside-collaborators-2fa-disabled "orgs/${org}/outside_collaborators?filter=2fa_disabled&per_page=100" '.[].login' || true
list invitations "orgs/${org}/invitations?per_page=100" \
  '.[] | {login, by_email: (.email != null), role, created_at, inviter: .inviter.login, team_count, invitation_source}' || true
list failed-invitations "orgs/${org}/failed_invitations?per_page=100" \
  '.[] | {login, by_email: (.email != null), role, failed_at, failed_reason, inviter: .inviter.login}' || true

# names <path> <jq>: every page as a JSON array of strings, or null when it cannot be read.
# (With pipefail, "a | jq -s . || echo null" printed "[] null" on a failed read, which broke --argjson and set -e ended the run.)
names() {
  local v
  if v="$(gh api --method GET --paginate "$1" --jq "($2) | tojson" 2>/dev/null)"; then jq -s . <<<"$v"; else echo null; fi
}

echo "roles"
if one organization-roles-list "orgs/${org}/organization-roles" '[.roles[] | {id, name, description, base_role, permissions, source}]'; then
  jq -c '.[]' "${out}/organization-roles-list.json" | while read -r r; do
    id="$(jq -r .id <<<"$r")"
    teams="$(names "orgs/${org}/organization-roles/${id}/teams" '.[].slug')"
    users="$(names "orgs/${org}/organization-roles/${id}/users" '.[].login')"
    jq -c --argjson t "$teams" --argjson u "$users" '. + {teams: $t, users: $u}' <<<"$r"
  done | jq -s . >"${out}/organization-roles.json"
  rm -f "${out}/organization-roles-list.json"
fi
one custom-repository-roles "orgs/${org}/custom-repository-roles" '[.custom_roles[] | {name, base_role, permissions}]' || true

echo "rulesets"
if list rulesets-list "orgs/${org}/rulesets?includes_parents=true&per_page=100" '.[].id'; then
  jq -r '.[]' "${out}/rulesets-list.json" | while read -r id; do
    gh api --method GET "orgs/${org}/rulesets/${id}" \
      --jq '{id, name, target, enforcement, source_type, source, bypass_actors, conditions, rules}' 2>"${out}/.err" ||
      echo "  could not read ruleset ${id}: $(head -c 200 "${out}/.err")" >&2
  done | jq -s . >"${out}/rulesets.json"
  rm -f "${out}/rulesets-list.json"
fi

echo "apps and properties"
one installations "orgs/${org}/installations?per_page=100" \
  '[.installations[] | {app_slug, repository_selection, permissions, events, suspended_at}]' || true
one properties "orgs/${org}/properties/schema" '[.[] | {property_name, value_type, required, default_value, values_editable_by}]' || true

echo "pending repository invitations (externals who have not accepted yet)"
if repos="$(gh api --method GET --paginate "orgs/${org}/repos?type=all&per_page=100" --jq '.[] | select(.archived | not) | .name')"; then
  # One call per repository, 8 at a time, each into its own file so parallel output cannot interleave.
  echo "  $(grep -c . <<<"$repos") repositories, 8 at a time (a few minutes)"
  inv="${out}/.inv"
  mkdir -p "$inv"
  # shellcheck disable=SC2016 # expanded by the inner bash
  grep . <<<"$repos" | xargs -P 8 -I{} bash -c '
    gh api --method GET --paginate "repos/$1/$2/invitations?per_page=100" \
      --jq ".[] | {repository: \"$2\", invitee: .invitee.login, permissions, created_at, expired} | tojson" >"$3/$2" 2>/dev/null ||
      jq -nc --arg r "$2" "{repository: \$r, unread: true}" >"$3/$2"' _ "$org" {} "$inv"
  find "$inv" -type f -exec cat {} + | jq -s . >"${out}/repository-invitations.json"
  rm -rf "$inv"
else
  failed+=(repository-invitations)
fi
rm -f "${out}/.err"

# The answers in one page. A missing file prints as "not read".
q() { [ -s "${out}/$1.json" ] && jq -r "$2" "${out}/$1.json" || echo "not read"; }
{
  echo "Owner read of ${org} by ${login}, $(date -u +%FT%TZ)"
  echo
  echo "== Organisation baseline (docs/design/permissions-model/org-baseline.md)"
  q org 'to_entries[] | "\(.key): \(.value)"'
  echo "SAML SSO: $(q sso 'if .samlIdentityProvider then "on (\(.samlIdentityProvider.issuer))" else "off at the organisation (it may be set at the enterprise)" end')"
  echo "IP allow list: $(q sso '.ipAllowListEnabledSetting')"
  echo "Actions can approve pull requests: $(q actions-workflow '.can_approve_pull_request_reviews')"
  echo "Actions default GITHUB_TOKEN: $(q actions-workflow '.default_workflow_permissions')"
  echo "Actions allowed: $(q actions '"\(.enabled_repositories) repositories, \(.allowed_actions) actions"')"
  echo "Repositories that may run Actions ($(q actions-repositories 'length')): $(q actions-repositories 'sort | join(", ")')"
  echo
  echo "== People"
  echo "Owners ($(q owners 'length')): $(q owners 'join(", ")')"
  echo "Members with 2FA off: $(q members-2fa-disabled 'length'), insecure 2FA: $(q members-2fa-insecure 'length')"
  echo "Outside collaborators: $(q outside-collaborators 'length') (2FA off: $(q outside-collaborators-2fa-disabled 'length'))"
  echo "Pending organisation invitations: $(q invitations 'length'), failed: $(q failed-invitations 'length')"
  echo "Pending repository invitations: $(q repository-invitations '[.[] | select(.unread | not)] | length') ($(q repository-invitations '[.[] | select(.expired == true)] | length') expired; repositories not read: $(q repository-invitations '[.[] | select(.unread)] | length'))"
  echo
  echo "== Roles"
  q organization-roles '.[] | "\(.name) (\(.source // "custom")): teams \(.teams // [] | join(",")), users \(.users // [] | join(","))"'
  echo "Custom repository roles: $(q custom-repository-roles 'if length == 0 then "none" else map("\(.name) (base \(.base_role))") | join(", ") end')"
  echo "Permissions a custom repository role can add (environments, secrets, webhooks):"
  q repository-fine-grained-permissions '.[] | select(.name | test("environment|secret|variable|webhook|deploy")) | "  \(.name): \(.description)"'
  echo
  echo "== Rulesets and who can bypass them"
  q rulesets '.[] | "\(.name) [\(.source_type) \(.target) \(.enforcement)]: " +
    (if (.bypass_actors // []) == [] then "no bypass" else ([.bypass_actors[] | "\(.actor_type) \(.actor_id // "") \(.bypass_mode)"] | join("; ")) end)'
  echo
  echo "== What the schemas in this repository cannot express yet (each should be empty or none)"
  echo "Bypass actors of another type: $(q rulesets '[.[] | .bypass_actors // [] | .[] | select(.actor_type | IN("Integration","OrganizationAdmin","RepositoryRole","Team","DeployKey") | not) | .actor_type] | unique | join(", ") | if . == "" then "none" else . end')"
  echo "Bypass mode exempt: $(q rulesets '[.[] | select(any(.bypass_actors // [] | .[]; .bypass_mode == "exempt")) | .name] | join(", ") | if . == "" then "none" else . end')"
  echo "Ruleset targets other than branch and tag: $(q rulesets '[.[] | select(.target | IN("branch","tag") | not) | "\(.name) (\(.target))"] | join(", ") | if . == "" then "none" else . end')"
  echo "Custom repository roles: $(q custom-repository-roles 'map(.name) | join(", ") | if . == "" then "none" else . end')"
  echo "Property types other than string, single_select, true_false: $(q properties '[.[] | select(.value_type | IN("string","single_select","true_false") | not) | "\(.property_name) (\(.value_type))"] | join(", ") | if . == "" then "none" else . end')"
  echo
  echo "== Apps installed"
  q installations '.[] | "\(.app_slug): \(.repository_selection)\(if .suspended_at then " (suspended)" else "" end)"'
  echo
  [ "${#failed[@]}" -eq 0 ] && echo "Everything was read." || echo "Not read: ${failed[*]}"
} >"${out}/summary.txt"

COPYFILE_DISABLE=1 tar -czf "${out}.tar.gz" "$out" # no macOS ._ files
chmod 600 "${out}.tar.gz"

echo
cat "${out}/summary.txt"
echo
echo "Done. Send back this one file, in a direct message (not a channel): $(pwd)/${out}.tar.gz"
echo "It lists logins and who has 2FA off, so delete it and ${out}/ once it has been received."
if [ -n "$added_scope" ] && ask "Remove the admin:org scope that was added for this run?"; then
  gh auth refresh -h github.com --remove-scopes admin:org
elif [ -n "$added_scope" ]; then
  echo "To remove the scope later: gh auth refresh -h github.com --remove-scopes admin:org"
fi
