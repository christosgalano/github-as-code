#!/usr/bin/env bash
# Tests scripts/gen-imports.sh against a stub `gh`, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp"/config/{members,teams,repos,org/properties,org/rulesets}

# The stub knows one member, one team (id 101), one repository with one live property, one org property, one ruleset.
# `boom-*` repositories are a server error. Everything else is a 404.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
path="$2"
case "$path" in
  orgs/example-org/memberships/example-dev) echo active ;;
  orgs/example-org) echo 42 ;;
  orgs/example-org/teams/acme-web-developers) echo 101 ;;
  orgs/example-org/teams/acme-web-developers/external-groups) echo 9001 ;;
  repos/example-org/acme-api) echo 7 ;;
  repos/example-org/acme-api/properties/values) echo secret_scanning ;;
  orgs/example-org/properties/schema/secret_scanning) echo secret_scanning ;;
  orgs/example-org/teams/acme-boom) echo "gh: Server Error (HTTP 500)" >&2; exit 1 ;;
  orgs/example-org/rulesets)
    if [ -n "${STUB_NO_RULESETS:-}" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
    printf '555\tSecret Scanning\n' ;;
  repos/example-org/boom-*) echo "gh: Server Error (HTTP 500)" >&2; exit 1 ;;
  repos/example-org/flaky-*) # fails once, then answers: a blip, not an error
    marker="${STUB_DIR}/flaky-seen"
    if [ -e "$marker" ]; then echo 9; else touch "$marker"; echo 'Get "https://api.github.com/x": unexpected EOF' >&2; exit 1; fi ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

cd "$tmp/config"
printf 'login: example-dev\nrole: member\nteams:\n  acme-web-developers: member\n' >members/example-dev.yaml
printf 'login: example-new\nrole: member\nteams:\n  acme-new-team: member\n' >members/example-new.yaml
printf 'slug: acme-web-developers\nname: Acme Web Developers\n' >teams/acme-web-developers.yaml
printf 'slug: acme-new-team\nname: Acme New Team\n' >teams/acme-new-team.yaml
printf 'name: acme-api\nteam: acme-web-developers\nvisibility: private\naccess:\n  acme-web-developers: push\nproperties:\n  secret_scanning: true\n  branch_protection: standard\n' >repos/acme-api.yaml
printf 'name: acme-fresh\nteam: acme-new-team\nvisibility: private\naccess:\n  acme-new-team: push\nproperties:\n  secret_scanning: true\n' >repos/acme-fresh.yaml
printf 'type: true_false\n' >org/properties/secret_scanning.yaml
printf 'type: string\n' >org/properties/brand-new-prop.yaml
printf 'name: Secret Scanning\nenforcement: active\n' >org/rulesets/secret-scan.yaml
printf 'name: Strict\nenforcement: active\n' >org/rulesets/strict.yaml
cd "$root"

status=0
export STUB_DIR="$tmp" GEN_IMPORTS_RETRY_SLEEP=0
run() { PATH="$tmp/bin:$PATH" "$root/scripts/gen-imports.sh" "$1" example-org "$tmp/config" 2>/dev/null; }
has() { # name, text, output
  if ! grep -qF -- "$2" <<<"$3"; then echo "gen-imports test failed: $1 (missing: $2)"; status=1; fi
}
hasnt() {
  if grep -qF -- "$2" <<<"$3"; then echo "gen-imports test failed: $1 (unexpected: $2)"; status=1; fi
}

access="$(run access)"
has "an existing member is imported" 'github_membership.this["example-dev"]' "$access"
has "its id is org:login" 'id = "example-org:example-dev"' "$access"
hasnt "a missing member is created" 'example-new' "$access"
has "an existing team is imported by its id" 'id = "101"' "$access"
has "and its members" 'github_team_members.this["acme-web-developers"]' "$access"
hasnt "a missing team is created" 'acme-new-team' "$access"
has "an existing repository's access is imported" 'github_repository_collaborators.this["acme-api"]' "$access"
has "a property that is set live is imported" 'github_repository_custom_property.this["acme-api/secret_scanning"]' "$access"
hasnt "a property that is not set live is created" 'branch_protection' "$access"
hasnt "a missing repository is created" 'acme-fresh' "$access"

org="$(run org)"
has "an existing organisation property is imported" 'github_organization_custom_properties.this["secret_scanning"]' "$org"
hasnt "a missing organisation property is created" 'brand-new-prop' "$org"
has "a ruleset is imported by its live id" 'github_organization_ruleset.this["secret-scan"]' "$org"
has "with the id" 'id = "555"' "$org"
hasnt "a ruleset with no live twin is created" 'strict' "$org"

printf 'name: flaky-api\nteam: acme-web-developers\nvisibility: private\naccess:\n  acme-web-developers: push\n' >"$tmp/config/repos/flaky-api.yaml"
has "one failed call is tried again, and the repository is found" 'github_repository_collaborators.this["flaky-api"]' "$(run access)"
rm "$tmp/config/repos/flaky-api.yaml"

printf 'name: boom-service\nteam: acme-web-developers\nvisibility: private\naccess:\n  acme-web-developers: push\n' >"$tmp/config/repos/boom-service.yaml"
code=0
run access >/dev/null || code=$?
if [ "$code" != "2" ]; then echo "gen-imports test failed: a server error must stop the script (wanted 2, got $code)"; status=1; fi
rm "$tmp/config/repos/boom-service.yaml"

# An error on a team lookup, and a failed listing of the rulesets, must stop the script too, not look like "missing".
mkdir -p "$tmp/boom/members" "$tmp/boom/teams" "$tmp/boom/org/rulesets"
printf 'slug: acme-boom\nname: Acme Boom\n' >"$tmp/boom/teams/acme-boom.yaml"
code=0
PATH="$tmp/bin:$PATH" "$root/scripts/gen-imports.sh" access example-org "$tmp/boom" >/dev/null 2>&1 || code=$?
if [ "$code" != "2" ]; then echo "gen-imports test failed: an error on a team lookup must stop the script (wanted 2, got $code)"; status=1; fi
code=0
STUB_NO_RULESETS=1 PATH="$tmp/bin:$PATH" "$root/scripts/gen-imports.sh" org example-org "$tmp/config" >/dev/null 2>&1 || code=$?
if [ "$code" != "2" ]; then echo "gen-imports test failed: a failed listing of the rulesets must stop the script (wanted 2, got $code)"; status=1; fi

hasnt "without settings in organization.yaml, none are imported" 'github_organization_settings' "$org"
printf 'organization:\n  membership: files\n  settings:\n    billing_email: b@example.com\n  actions:\n    enabled_repositories: all\n    workflow:\n      default_workflow_permissions: read\n' >"$tmp/config/org/organization.yaml"
org="$(run org)"
has "the settings are imported by the organisation's id" 'id = "42"' "$org"
has "the Actions permissions by its login" 'github_actions_organization_permissions.this[0]' "$org"
has "and the workflow permissions" 'github_actions_organization_workflow_permissions.this[0]' "$org"

printf 'organization:\n  membership: identity-provider\n' >"$tmp/config/org/organization.yaml"
access="$(run access)"
hasnt "with an identity provider, members are not imported" 'github_membership' "$access"
hasnt "nor team members" 'github_team_members' "$access"
has "a team's group mapping is imported as group:slug" 'id = "9001:acme-web-developers"' "$access"
hasnt "a team with no linked group has no mapping to import" 'github_emu_group_mapping.this["acme-new-team"]' "$access"
rm "$tmp/config/org/organization.yaml"

[ "$status" -eq 0 ] && echo "gen-imports: existing things are imported, missing ones are left to be created, an error never looks like missing"
exit "$status"
