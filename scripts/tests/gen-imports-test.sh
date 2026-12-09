#!/usr/bin/env bash
# Tests scripts/gen-imports.sh against a stub `gh`, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp"/config/{members,teams,repos,org/properties,org/rulesets,org/repository-roles}

# The stub knows: members example-dev (active), Example-Case (active) and example-pending (invited); teams acme-web-developers
# (id 101), acme-pending-team (id 102, only the invited person), acme-new-team (missing); repository acme-api with one live
# property, Dependabot alerts on and security updates off; one org
# property, one ruleset, one custom repository role (id 31, GitHub spelling its name its own way), the Actions policy and its
# workflow permissions. `boom-*` and `acme-boom` are server errors, `flaky-*` fails once. Everything else is a 404. It logs every
# call, so the test can check that nothing but a plain GET was sent.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"${STUB_DIR}/calls"
path="$2"
case "$path" in
  orgs/example-org) echo 4242 ;;
  orgs/example-org/memberships/example-dev) echo active ;;
  orgs/example-org/memberships/Example-Case) echo active ;;
  orgs/example-org/memberships/example-pending) echo pending ;;
  orgs/example-org/teams/acme-web-developers) echo 101 ;;
  orgs/example-org/teams/acme-pending-team) echo 102 ;;
  orgs/example-org/teams/acme-web-developers/external-groups) echo 9001 ;;
  orgs/example-org/teams/acme-web-qa) echo 103 ;;
  orgs/example-org/teams/acme-web-qa/team-sync/group-mappings) echo 2 ;;
  orgs/example-org/teams/acme-sync-unlinked) echo 104 ;;
  orgs/example-org/teams/acme-sync-unlinked/team-sync/group-mappings) echo 0 ;;
  orgs/example-org/teams/acme-sync-forbidden) echo 105 ;;
  orgs/example-org/teams/acme-sync-forbidden/team-sync/group-mappings) echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1 ;;
  repos/example-org/acme-api) echo 7 ;;
  repos/example-org/acme-api/properties/values) echo secret_scanning ;;
  repos/example-org/acme-api/vulnerability-alerts) ;;
  repos/example-org/acme-api/automated-security-fixes) echo false ;;
  orgs/example-org/properties/schema/secret_scanning) echo secret_scanning ;;
  "orgs/example-org/organization-roles?per_page=100")
    if [ -n "${STUB_NO_ROLES:-}" ]; then echo "gh: Forbidden (HTTP 403)" >&2; exit 1; fi
    printf '138\tsecurity_manager\n' ;;
  "orgs/example-org/organization-roles/138/teams?per_page=100") echo acme-web-developers ;;
  "orgs/example-org/organization-roles/138/users?per_page=100") echo example-dev ;;
  orgs/example-org/teams/acme-boom) echo "gh: Server Error (HTTP 500)" >&2; exit 1 ;;
  orgs/example-org/rulesets)
    if [ -n "${STUB_NO_RULESETS:-}" ]; then echo "gh: Forbidden (HTTP 403)" >&2; exit 1; fi
    printf '555\tSecret Scanning\n' ;;
  orgs/example-org/custom-repository-roles)
    if [ -n "${STUB_NO_REPO_ROLES:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    printf '31\tMaintain-Deployments\n' ;;
  orgs/example-org/actions/permissions)
    if [ -n "${STUB_NO_ACTIONS:-}" ]; then echo "gh: Forbidden (HTTP 403)" >&2; exit 1; fi
    echo selected ;;
  orgs/example-org/actions/permissions/workflow)
    if [ -n "${STUB_NO_WORKFLOW:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    echo read ;;
  repos/example-org/boom-*) echo "gh: Server Error (HTTP 500)" >&2; exit 1 ;;
  repos/example-org/flaky-*) # fails once, then answers: a blip, not an error
    marker="${STUB_DIR}/flaky-seen"
    if [ -e "$marker" ]; then echo 9; else touch "$marker"; echo 'Get "https://api.github.com/x": unexpected EOF' >&2; exit 1; fi ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

cd "$tmp/config"
printf 'login: example-dev\nrole: member\norg_roles:\n  - security_manager\nteams:\n  acme-web-developers: member\n' >members/example-dev.yaml
printf 'login: Example-Case\nrole: member\nteams:\n  acme-web-developers: member\n' >members/Example-Case.yaml
printf 'login: example-pending\nrole: member\norg_roles:\n  - security_manager\nteams:\n  acme-pending-team: member\n' >members/example-pending.yaml
printf 'login: example-new\nrole: member\norg_roles:\n  - security_manager\nteams:\n  acme-new-team: member\n' >members/example-new.yaml
printf 'slug: acme-web-developers\nname: Acme Web Developers\norg_roles:\n  - security_manager\n' >teams/acme-web-developers.yaml
printf 'slug: acme-pending-team\nname: Acme Pending Team\n' >teams/acme-pending-team.yaml
printf 'slug: acme-new-team\nname: Acme New Team\n' >teams/acme-new-team.yaml
cat >repos/acme-api.yaml <<'YAML'
name: acme-api
id: 7
team: acme-web-developers
visibility: private
access:
  acme-web-developers: push
properties:
  secret_scanning: true
  branch_protection: standard
dependabot:
  alerts: true
  security_updates: true
environments:
  dev: {}
  staging:
    branches: [main]
  prod:
    reviewers: [acme-web-developers]
    branches: [main, 'release/*']
YAML
printf 'name: acme-fresh\nteam: acme-new-team\nvisibility: private\naccess:\n  acme-new-team: push\nproperties:\n  secret_scanning: true\n' >repos/acme-fresh.yaml
printf 'type: true_false\n' >org/properties/secret_scanning.yaml
printf 'type: string\n' >org/properties/brand-new-prop.yaml
printf 'name: Secret Scanning\nenforcement: active\n' >org/rulesets/secret-scan.yaml
printf 'name: Strict\nenforcement: active\n' >org/rulesets/strict.yaml
printf 'name: maintain-deployments\nbase: maintain\n' >org/repository-roles/maintain-deployments.yaml
printf 'name: brand-new-role\nbase: push\n' >org/repository-roles/brand-new-role.yaml
cd "$root"

status=0
export STUB_DIR="$tmp" GEN_IMPORTS_RETRY_SLEEP=0
# run <root> [config-dir]: the output in $out and the exit code in $code (not a subshell, so both stay set).
out="" code=0
run() {
  code=0
  out="$(PATH="$tmp/bin:$PATH" "$root/scripts/gen-imports.sh" "$1" example-org "${2:-$tmp/config}" 2>"$tmp/stderr")" || code=$?
}
has() { # name, text, output
  if ! grep -qF -- "$2" <<<"$(tr -s " " <<<"$3")"; then echo "gen-imports test failed: $1 (missing: $2)"; status=1; fi
}
hasnt() {
  if grep -qF -- "$2" <<<"$(tr -s " " <<<"$3")"; then echo "gen-imports test failed: $1 (unexpected: $2)"; status=1; fi
}
adopted() { # resource type, generated output
  awk -v type="$1" '$1 == type && $2 == "=" { copying = 1 } copying { print } copying && /}/ { exit }' <<<"$2"
}
exits() { # name, wanted
  if [ "$code" != "$2" ]; then echo "gen-imports test failed: $1 (wanted exit $2, got $code): $(tail -3 "$tmp/stderr")"; status=1; fi
}

# ---- identity
run identity
exits "a complete read exits 0" 0
has "an existing member is imported" '"example-dev"' "$out"
has "its id is org:login" '"example-org:example-dev"' "$out"
has "a login with capitals is imported at its lowercase key" '"example-case"' "$out"
has "with the login as GitHub spells it" '"example-org:Example-Case"' "$out"
has "a pending invitation is imported as a membership" '"example-org:example-pending"' "$out"
hasnt "a missing member is created" 'example-new' "$out"
has "an existing team is imported by its id" '"acme-web-developers" = "101"' "$out"
has "a team with only a pending member still gets its team" '"acme-pending-team"' "$out"
hasnt "a missing team is created" 'acme-new-team' "$out"
has "the filters read the config maps" 'contains(keys(local.members), k)' "$out"
has "the team members map has its own filter" 'length(try(local.active_team_members[k], {})) > 0' "$out"
# team members: 101 has active members, 102 only a pending one
members_map="$(awk '/github_team_members = \{/,/^    \}/' <<<"$out")"
has "a team with an active member gets its members resource" '"acme-web-developers" = "101"' "$members_map"
hasnt "a team with only a pending member gets none" '"acme-pending-team"' "$members_map"
has "a team that holds its role live is imported" '"security_manager/acme-web-developers" = "138:acme-web-developers"' "$out"
has "a person who holds it live is imported" '"security_manager/example-dev"' "$out"
has "by role id and login" '"138:example-dev"' "$out"
hasnt "a person who does not hold it yet is given it" 'security_manager/example-pending' "$out"
hasnt "no unreadable line when everything was read" 'UNREADABLE' "$out"
# the output is formatted the way terraform fmt wants it, when terraform is here
if command -v terraform >/dev/null 2>&1; then
  mkdir -p "$tmp/fmt"
  printf '%s\n' "$out" >"$tmp/fmt/imports.tf"
  if ! terraform fmt -check "$tmp/fmt/imports.tf" >/dev/null 2>&1; then echo "gen-imports test failed: identity output is not terraform fmt clean"; status=1; fi
fi

# ---- repos
run repos
exits "a complete repos read exits 0" 0
has "an existing repository is imported by name" '"acme-api" = "acme-api"' "$out"
has "with its collaborators" 'github_repository_collaborators = {' "$out"
hasnt "a missing repository is created" 'acme-fresh' "$out"
has "a property that is set live is imported" '"acme-api/secret_scanning" = "example-org:acme-api:secret_scanning"' "$out"
hasnt "a property that is not set live is created" 'branch_protection' "$out"
vuln_map="$(awk '/github_repository_vulnerability_alerts = \{/,/^    \}/' <<<"$out")"
has "alerts that are on live are imported by name" '"acme-api" = "acme-api"' "$vuln_map"
sec_map="$(awk '/github_repository_dependabot_security_updates = \{/,/^    \}/' <<<"$out")"
has "security updates that are off live are not imported" 'github_repository_dependabot_security_updates = {}' "$sec_map"
hasnt "environments are left to the repos root (scripts/existing-envs.sh)" 'github_repository_environment' "$out"
hasnt "and so are their deployment policies" 'deployment_policy' "$out"
hasnt "no environment or policy id is in the output" 'acme-api:prod' "$out"
hasnt "the environments are not even read" 'environments' "$(cat "$tmp/calls")"
has "the dependabot filter reads the opt-in set" 'contains(module.config.dependabot_alerts, k)' "$out"
if command -v terraform >/dev/null 2>&1; then
  printf '%s\n' "$out" >"$tmp/fmt/imports.tf"
  if ! terraform fmt -check "$tmp/fmt/imports.tf" >/dev/null 2>&1; then echo "gen-imports test failed: repos output is not terraform fmt clean"; status=1; fi
fi
GEN_IMPORTS_CONFIG_REF=local run repos
has "the config reference can be changed" 'contains(keys(local.repos), k)' "$out"

# ---- org
run org
exits "a complete org read exits 0" 0
has "an existing organisation property is imported" '"secret_scanning" = "secret_scanning"' "$(adopted github_organization_custom_properties "$out")"
has "only where the configuration defines it" 'if contains(keys(local.properties), k)' "$out"
hasnt "a missing organisation property is created" 'brand-new-prop' "$out"
has "a ruleset is imported by its live id" '"secret-scan" = "555"' "$(adopted github_organization_ruleset "$out")"
hasnt "a ruleset with no live twin is created" 'strict' "$out"
has "without a settings file the settings are not imported" 'github_organization_settings = {}' "$out"
printf 'billing_email: billing@example.com\n' >"$tmp/config/org/settings.yaml"
run org
has "with a settings file the settings are imported, by the organisation's id" '"0" = "4242"' "$(adopted github_organization_settings "$out")"
has "at index 0 of a counted resource" 'to = github_organization_settings.this[0]' "$out"
rm "$tmp/config/org/settings.yaml"
has "a custom repository role is imported by the live role's id, keyed by its file name, its name matched case-insensitively" \
  '"maintain-deployments" = "31"' "$(adopted github_organization_repository_role "$out")"
hasnt "a role with no live twin is created" 'brand-new-role' "$out"
has "without actions.yaml the Actions policy is not imported" 'github_actions_organization_permissions = {}' "$out"
has "nor its workflow permissions" 'github_actions_organization_workflow_permissions = {}' "$out"
printf 'enabled_repositories: selected\nallowed_actions: all\n' >"$tmp/config/org/actions.yaml"
run org
exits "an Actions read exits 0" 0
has "with actions.yaml the Actions policy is imported, by the organisation's name" '"0" = "example-org"' \
  "$(adopted github_actions_organization_permissions "$out")"
has "without a workflow section the workflow permissions are not imported" 'github_actions_organization_workflow_permissions = {}' "$out"
printf 'workflow:\n  default_workflow_permissions: read\n' >>"$tmp/config/org/actions.yaml"
run org
has "with a workflow section the workflow permissions are imported, by the organisation's name too" '"0" = "example-org"' \
  "$(adopted github_actions_organization_workflow_permissions "$out")"
has "only when actions.yaml has a workflow section" 'if try(local.actions.workflow, null) != null' "$out"

if command -v terraform >/dev/null 2>&1; then
  printf '%s\n' "$out" >"$tmp/fmt/imports.tf"
  if ! terraform fmt -check "$tmp/fmt/imports.tf" >/dev/null 2>&1; then echo "gen-imports test failed: org output is not terraform fmt clean"; status=1; fi
fi

# ---- identity, with the identity provider owning membership
printf 'organization:\n  membership: identity-provider\n' >"$tmp/config/org/organization.yaml"
rm -f "$tmp/calls"
run identity
exits "an identity provider read exits 0" 0
hasnt "with an identity provider, members are not imported" 'github_membership' "$out"
hasnt "nor team members" 'github_team_members' "$out"
hasnt "nor are their memberships read" 'memberships' "$(cat "$tmp/calls")"
has "a team already linked to its group has the mapping imported as group:slug" '"acme-web-developers" = "9001:acme-web-developers"' "$out"
has "the mapping filter reads the teams that name a group" 'contains(keys(local.team_idp_groups), k)' "$out"
has "an existing team is still imported" '"acme-web-developers" = "101"' "$out"
if command -v terraform >/dev/null 2>&1; then
  printf '%s\n' "$out" >"$tmp/fmt/imports.tf"
  if ! terraform fmt -check "$tmp/fmt/imports.tf" >/dev/null 2>&1; then echo "gen-imports test failed: identity-provider output is not terraform fmt clean"; status=1; fi
fi
rm "$tmp/config/org/organization.yaml"

# ---- identity, with team synchronization: the member files are the membership, and a team can be filled from groups
printf 'organization:\n  membership: files\n  team_sync: true  # Entra ID\n' >"$tmp/config/org/organization.yaml"
for t in acme-web-qa acme-sync-unlinked acme-sync-forbidden; do
  printf 'slug: %s\nname: %s\nteam_sync_groups:\n  - id: "1"\n    name: Group 1\n    description: ""\n' "$t" "$t" \
    >"$tmp/config/teams/${t}.yaml"
done
rm -f "$tmp/calls"
run identity
exits "a team synchronization mapping that cannot be read flags the run" 3
has "a team already linked to groups has the mapping imported by its slug" '"acme-web-qa" = "acme-web-qa"' \
  "$(adopted github_team_sync_group_mapping "$out")"
hasnt "a team GitHub links to no group yet gets no import" '"acme-sync-unlinked" = "acme-sync-unlinked"' "$out"
has "an unreadable mapping is named" '# UNREADABLE team synchronization groups of team acme-sync-forbidden' "$out"
has "the mapping filter reads team_sync and the teams that name groups" \
  'if local.team_sync && contains(keys(local.team_sync_groups), k)' "$out"
has "the memberships are still imported" '"example-dev" = "example-org:example-dev"' "$out"
hasnt "a team that names no groups has no mapping read" 'acme-web-developers/team-sync' "$(cat "$tmp/calls")"
if command -v terraform >/dev/null 2>&1; then
  printf '%s\n' "$out" >"$tmp/fmt/imports.tf"
  if ! terraform fmt -check "$tmp/fmt/imports.tf" >/dev/null 2>&1; then echo "gen-imports test failed: team-sync output is not terraform fmt clean"; status=1; fi
fi
printf 'organization:\n  membership: files\n  team_sync: false\n' >"$tmp/config/org/organization.yaml"
rm -f "$tmp/calls"
run identity
hasnt "with team_sync: false no mapping is read" 'team-sync' "$(cat "$tmp/calls")"
hasnt "nor imported" 'github_team_sync_group_mapping' "$out"
# org/organization.yaml is read by scripts/org-mode.sh: four spaces are read, flow style stops the run.
printf 'organization:\n    membership: files\n    team_sync: true\n' >"$tmp/config/org/organization.yaml"
run identity
has "team_sync indented by four is read" '"acme-web-qa" = "acme-web-qa"' "$(adopted github_team_sync_group_mapping "$out")"
printf 'organization: {membership: files, team_sync: true}\n' >"$tmp/config/org/organization.yaml"
run identity
exits "organization.yaml in flow style stops the run" 2
has "and names the file" 'cannot read' "$(cat "$tmp/stderr")"
rm "$tmp/config/org/organization.yaml" "$tmp"/config/teams/acme-web-qa.yaml "$tmp"/config/teams/acme-sync-*.yaml

# ---- retries, and what stops or flags the run
printf 'name: flaky-api\nteam: acme-web-developers\nvisibility: private\naccess:\n  acme-web-developers: push\n' >"$tmp/config/repos/flaky-api.yaml"
run repos
has "one failed call is tried again, and the repository is found" '"flaky-api"' "$out"
exits "a blip does not flag the run" 0
rm "$tmp/config/repos/flaky-api.yaml"

printf 'name: boom-service\nteam: acme-web-developers\nvisibility: private\naccess:\n  acme-web-developers: push\n' >"$tmp/config/repos/boom-service.yaml"
run repos
exits "a server error flags the run" 3
has "the gap is a comment in the output" '# UNREADABLE repository boom-service' "$out"
has "the rest is still listed" '"acme-api" = "acme-api"' "$out"
hasnt "the unreadable one has no block" '"boom-service" =' "$out"
has "and a warning on stderr" 'UNREADABLE repository boom-service' "$(cat "$tmp/stderr")"
rm "$tmp/config/repos/boom-service.yaml"

printf 'name: gone-api\nid: 99\nteam: acme-web-developers\nvisibility: private\naccess:\n  acme-web-developers: push\n' >"$tmp/config/repos/gone-api.yaml"
run repos
exits "a bound repository that answers 404 flags the run" 3
has "as unreadable" '# UNREADABLE repository gone-api' "$out"
rm "$tmp/config/repos/gone-api.yaml"

mkdir -p "$tmp/boom/members" "$tmp/boom/teams" "$tmp/boom/org/rulesets"
printf 'slug: acme-boom\nname: Acme Boom\n' >"$tmp/boom/teams/acme-boom.yaml"
run identity "$tmp/boom"
exits "an error on a team lookup flags the run" 3
has "naming the team" '# UNREADABLE team acme-boom' "$out"

STUB_NO_RULESETS=1 run org
exits "a failed listing of the rulesets flags the run" 3
has "naming the list" '# UNREADABLE organisation rulesets (the list)' "$out"
has "properties are still read" 'secret_scanning' "$out"

STUB_NO_REPO_ROLES=1 run org
exits "a failed listing of the custom repository roles flags the run" 3
has "naming the list" '# UNREADABLE custom repository roles (the list)' "$out"
has "and emits no role IDs" 'github_organization_repository_role = {}' "$out"
has "the Actions policy is still read" 'github_actions_organization_permissions.this[0]' "$out"

STUB_NO_ACTIONS=1 run org
exits "an unreadable Actions policy flags the run" 3
has "naming it" '# UNREADABLE the Actions permissions of example-org' "$out"
has "with no import IDs for it" 'github_actions_organization_permissions = {}' "$out"

STUB_NO_WORKFLOW=1 run org
exits "unreadable workflow permissions flag the run" 3
has "naming them" '# UNREADABLE the Actions workflow permissions of example-org' "$out"
has "with no import IDs for them" 'github_actions_organization_workflow_permissions = {}' "$out"
rm "$tmp/config/org/actions.yaml"

STUB_NO_ROLES=1 run identity
exits "a failed listing of the organisation roles flags the run" 3
has "naming the list" '# UNREADABLE organisation roles (the list)' "$out"
has "memberships are still read" '"example-org:example-dev"' "$out"

code=0
PATH="$tmp/bin:$PATH" "$root/scripts/gen-imports.sh" access example-org "$tmp/config" >/dev/null 2>&1 || code=$?
exits "the retired root name is refused" 2

# ---- GET only: no method flag, no field, no body, ever
if grep -qE -- '(^| )(-X|--method|-f|-F|--field|--raw-field|--input)( |=)' "$tmp/calls"; then
  echo "gen-imports test failed: a call was not a plain GET"
  status=1
fi

[ "$status" -eq 0 ] && echo "gen-imports: existing things are imported, missing ones are left to be created, an unreadable one is flagged and never looks like missing"
exit "$status"
