#!/usr/bin/env bash
# Tests scripts/export-org.sh against a stub `gh`, so nothing talks to GitHub: the export must pass this repository's own
# checks wherever a person has nothing to decide, and the report must name every place where they do.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/api"

# One response per path, in $tmp/api (see the stub below). A path with no file is a 404.
api() { printf '%s' "$2" >"$tmp/api/$(tr '/' '_' <<<"$1").json"; }
# Members: the one Owner and two members. A team with a maintainer and a member, a secret team with no members, a team that
# holds an organisation role, and a team GitHub fills from two identity provider groups (team synchronization; the groups of
# `hidden` cannot be read). A repository with an owner_team property, one whose owner is the single admin team, a public
# one with no clear owner (an outside collaborator, a member granted directly, a custom role), and an archived one.
api "orgs/example-org/teams" '[
  {"id":1,"slug":"acme-web-developers","name":"Acme Web Developers","description":"Builds the web","privacy":"closed","notification_setting":"notifications_enabled","parent":null},
  {"id":2,"slug":"hidden","name":"Hidden","description":"","privacy":"secret","notification_setting":"notifications_disabled","parent":null},
  {"id":4,"slug":"ent:platform","name":"platform","description":"","privacy":"closed","notification_setting":"notifications_enabled","parent":null},
  {"id":3,"slug":"acme-security-managers","name":"Acme Security Managers","description":"","privacy":"closed","notification_setting":"notifications_enabled","parent":null},
  {"id":5,"slug":"acme-web-qa","name":"Acme Web QA","description":"","privacy":"closed","notification_setting":"notifications_enabled","parent":null}]'
api "orgs/example-org/teams/acme-web-qa/team-sync/group-mappings" '{"groups":[
  {"group_id":"4b1f6c2e-8d3a-4f6e-9c51-2a7d0e3b9f10","group_name":"Acme Web QA","group_description":"Quality assurance"},
  {"group_id":"7e2a9d41-3c5b-4a8f-b6d2-1f0c8e7a5b33","group_name":"Acme Web QA (contractors)","group_description":null}]}'
api "orgs/example-org/teams/acme-web-developers/team-sync/group-mappings" '{"groups":[]}'
api "orgs/example-org/teams/acme-security-managers/team-sync/group-mappings" '{"groups":[]}'
api "orgs/example-org/teams/acme-web-developers/members" '[{"login":"example-dev"}]'
api "orgs/example-org/teams/acme-security-managers/members" '[{"login":"example-owner"}]'
api "orgs/example-org/repos" '[
  {"id":11,"name":"acme-api","description":"The API","visibility":"private","archived":false},
  {"id":12,"name":"acme-frontend","description":null,"visibility":"internal","archived":false},
  {"id":13,"name":"Website","description":"Public site","visibility":"public","archived":false},
  {"id":14,"name":"old-thing","description":null,"visibility":"private","archived":true},
  {"id":15,"name":"acme-locked","description":null,"visibility":"internal","archived":false}]'
api "repos/example-org/acme-api/teams" '[{"slug":"acme-web-developers","permission":"push","role_name":"write"},{"slug":"ent:platform","permission":"admin","role_name":"admin"},{"slug":"acme-security-managers","permission":"pull","role_name":"read"}]'
api "repos/example-org/acme-api/collaborators" '[]'
api "repos/example-org/acme-frontend/teams" '[{"slug":"acme-web-developers","permission":"admin","role_name":"admin"},{"slug":"hidden","permission":"pull","role_name":"read"}]'
api "repos/example-org/acme-frontend/collaborators" '[]'
api "repos/example-org/Website/teams" '[{"slug":"acme-web-developers","permission":"push","role_name":"write"},{"slug":"hidden","permission":"push","role_name":"write"},{"slug":"acme-web-developers-2","permission":"push","role_name":"release-manager"}]'
api "repos/example-org/Website/collaborators" '[{"login":"example-vendor","role_name":"write"},{"login":"example-dev","role_name":"admin"}]'
api "repos/example-org/acme-frontend/invitations" '[{"invitee":{"login":"example-invitee"},"permissions":"read"},{"invitee":null,"permissions":"write"}]'
api "orgs/example-org/properties/schema" '[
  {"property_name":"owner_team","value_type":"string","required":false,"description":"Owner"},
  {"property_name":"secret_scanning","value_type":"true_false","required":false,"default_value":"true","values_editable_by":"org_actors"},
  {"property_name":"links","value_type":"url","required":false}]'
api "orgs/example-org/properties/values" '[
  {"repository_name":"acme-api","properties":[{"property_name":"owner_team","value":"acme-web-developers"},{"property_name":"secret_scanning","value":"true"},{"property_name":"links","value":"https://x"}]},
  {"repository_name":"acme-frontend","properties":[{"property_name":"owner_team","value":null}]}]'
api "orgs/example-org/organization-roles" '{"total_count":2,"roles":[{"id":7,"name":"security_manager"},{"id":8,"name":"all_repo_admin"}]}'
api "orgs/example-org/organization-roles/7/teams" '[{"slug":"acme-security-managers"}]'
api "orgs/example-org/organization-roles/8/teams" '[{"slug":"acme-web-developers"}]'
api "orgs/example-org/rulesets" '[{"id":501},{"id":502}]'
api "orgs/example-org/rulesets/501" '{"id":501,"name":"Branch protection","target":"branch","enforcement":"active",
  "conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]},"repository_name":{"include":["~ALL"],"exclude":["acme-sandbox"],"protected":false}},
  "bypass_actors":[{"actor_id":1,"actor_type":"OrganizationAdmin","bypass_mode":"always"},{"actor_id":1,"actor_type":"Team","bypass_mode":"pull_request"}],
  "rules":[{"type":"deletion"},{"type":"non_fast_forward"},{"type":"pull_request","parameters":{"required_approving_review_count":1,"dismiss_stale_reviews_on_push":true,"require_code_owner_review":false,"require_last_push_approval":false,"required_review_thread_resolution":false,"allowed_merge_methods":["squash"]}},
           {"type":"workflows","parameters":{"do_not_enforce_on_create":true,"workflows":[{"repository_id":11,"path":".github/workflows/scan.yml","ref":"refs/heads/main"}]}}]}'
api "orgs/example-org/rulesets/502" '{"id":502,"name":"Signed","target":"branch","enforcement":"active",
  "conditions":{"ref_name":{"include":["~ALL"],"exclude":[]},"repository_name":{"include":["~ALL"],"exclude":[]}},
  "rules":[{"type":"required_signatures"}]}'
api "orgs/example-org" '{"login":"example-org","id":42,"billing_email":"billing@example.com","name":"Example","blog":"","default_repository_permission":"read",
  "members_can_create_repositories":true,"members_can_create_public_repositories":false,"members_can_create_private_repositories":true,"members_can_create_internal_repositories":true,
  "members_can_create_pages":true,"members_can_create_public_pages":false,"members_can_create_private_pages":true,"members_can_fork_private_repositories":false,
  "web_commit_signoff_required":false,"has_organization_projects":true,"has_repository_projects":true,"advanced_security_enabled_for_new_repositories":false,
  "dependabot_alerts_enabled_for_new_repositories":true,"dependabot_security_updates_enabled_for_new_repositories":true,"dependency_graph_enabled_for_new_repositories":true,
  "secret_scanning_enabled_for_new_repositories":true,"secret_scanning_push_protection_enabled_for_new_repositories":true}'
api "orgs/example-org/actions/permissions" '{"enabled_repositories":"selected","allowed_actions":"selected","sha_pinning_required":false}'
api "orgs/example-org/actions/permissions/repositories" '{"total_count":2,"repositories":[{"name":"acme-api"},{"name":"acme-frontend"}]}'
api "orgs/example-org/actions/permissions/selected-actions" '{"github_owned_allowed":true,"verified_allowed":false,"patterns_allowed":["example-org/tools@*"]}'
api "orgs/example-org/actions/permissions/workflow" '{"default_workflow_permissions":"read","can_approve_pull_request_reviews":false}'

# The stub: member lists by the role in the query, everything else from $tmp/api. `--slurp` wraps the page as gh does.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
slurp=false path=""
for a in "$@"; do
  case "$a" in --slurp) slurp=true ;; -*|api) ;; *) path="$a" ;; esac
done
[ -z "${STUB_LOG:-}" ] || echo "$path" >>"$STUB_LOG"
case "$path" in
  */teams/*/members\?role=maintainer*) case "$path" in */acme-web-developers/*) body='[{"login":"example-dev"}]' ;; *) body='[]' ;; esac ;;
  */teams/*/members\?role=member*)
    case "$path" in */acme-security-managers/*) body='[{"login":"example-owner"}]' ;; */acme-web-qa/*) body='[{"login":"example-dev"}]' ;; *) body='[]' ;; esac ;;
  */members\?role=admin*) body='[{"login":"example-owner"}]' ;;
  */members\?role=member*) body='[{"login":"example-dev"},{"login":"example-owner"}]' ;; # GitHub can list an Owner here too
  *)
    f="${STUB_API}/$(printf '%s' "${path%%\?*}" | tr '/' '_').json"
    [ -f "$f" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    body="$(cat "$f")" ;;
esac
if [ "$slurp" = true ]; then printf '[%s]' "$body"; else printf '%s' "$body"; fi
STUB
chmod +x "$tmp/bin/gh"

status=0
export STUB_API="$tmp/api" EXPORT_RETRY_SLEEP=0
out="$tmp/out"
PATH="$tmp/bin:$PATH" "$root/scripts/export-org.sh" example-org "$out" 2>"$tmp/export.log" || { cat "$tmp/export.log"; exit 1; }

fail() { echo "export-org test failed: $1"; status=1; }
has() { # name, file, text
  grep -qF -- "$3" "$out/$2" 2>/dev/null || fail "$1 (missing in $2: $3)"
}
hasnt() {
  if grep -qF -- "$3" "$out/$2" 2>/dev/null; then fail "$1 (unexpected in $2: $3)"; fi
}

has "an Owner keeps the admin role" config/members/example-owner.yaml 'role: admin'
has "an Owner listed as a team member is its maintainer, as GitHub stores it" config/members/example-owner.yaml 'acme-security-managers: maintainer'
has "a team maintainer who is not an Owner is a member" config/members/example-dev.yaml 'acme-web-developers: member'
has "and the team's lead" config/teams/acme-web-developers.yaml '- example-dev'
has "a team with an organisation role is still a team, with the role" config/teams/acme-security-managers.yaml '- security_manager'
hasnt "all_repo_admin is never written to a team file" config/teams/acme-web-developers.yaml 'all_repo_admin'
has "the report names a team that holds all_repo_admin" REPORT.md '### Teams holding all_repo_admin'
has "the Owner is listed" policy/data/owners.yaml '- example-owner'
has "the schema line points at schemas/" config/teams/acme-web-developers.yaml 'schema=../../schemas/team.schema.json'
has "a team keeps its description" config/teams/acme-web-developers.yaml 'description: Builds the web'
has "a team keeps notifications off" config/teams/hidden.yaml 'notifications: notifications_disabled'
has "a team with an organisation role is ignored, with the reason" config/ignored-teams/acme-security-managers.yaml 'security_manager'
has "the owner_team property names the owner" config/repos/acme-api.yaml 'team: acme-web-developers'
hasnt "an ignored team's grant is left out" config/repos/acme-api.yaml 'acme-security-managers'
[ -e "$out/config/ignored-teams/ent:platform.yaml" ] && fail "an enterprise team is not ignored by a file: the policy wants a role for that"
hasnt "and its grant left out" config/repos/acme-api.yaml 'ent:platform'
[ -e "$out/config/teams/ent:platform.yaml" ] && fail "an enterprise team is not an organisation team"
has "a true_false property is a boolean" config/repos/acme-api.yaml 'secret_scanning: true'
hasnt "a property of an unsupported type is left out" config/repos/acme-api.yaml 'links'
has "the single admin team owns" config/repos/acme-frontend.yaml 'team: acme-web-developers'
hasnt "no owner when it is unclear" config/repos/Website.yaml 'team:'
hasnt "a custom role is left out" config/repos/Website.yaml 'acme-web-developers-2'
[ -e "$out/config/repos/old-thing.yaml" ] && fail "an archived repository is left out"
[ -e "$out/config/repos/acme-locked.yaml" ] && fail "a repository whose access cannot be read is left out"
has "an outside collaborator is an external" config/externals/example-vendor.yaml 'login: example-vendor'
has "a pending invitation is kept" config/repos/acme-frontend.yaml 'example-invitee: pull'
[ -e "$out/config/externals/example-dev.yaml" ] && fail "a member granted directly is not an external"
has "a ruleset is converted" config/org/rulesets/branch-protection.yaml 'name: Branch protection'
has "with its excluded repositories" config/org/rulesets/branch-protection.yaml '- acme-sandbox'
has "a team bypass by slug" config/org/rulesets/branch-protection.yaml 'team: acme-web-developers'
has "a required workflow by repository name" config/org/rulesets/branch-protection.yaml 'repository: acme-api'
has "the ref pattern is quoted only when it must be" config/org/rulesets/branch-protection.yaml '- ~DEFAULT_BRANCH'
[ -e "$out/config/org/rulesets/signed.yaml" ] && fail "a ruleset with an unsupported rule is not exported"
has "the property type" config/org/properties/secret_scanning.yaml 'type: true_false'
has "the default is a string" config/org/properties/secret_scanning.yaml 'default: "true"'
has "membership is by files" config/org/organization.yaml 'membership: files'
has "a team linked to groups turns team synchronization on" config/org/organization.yaml 'team_sync: true'
has "a synchronized team has its groups" config/teams/acme-web-qa.yaml 'id: 4b1f6c2e-8d3a-4f6e-9c51-2a7d0e3b9f10'
has "with the description GitHub keeps" config/teams/acme-web-qa.yaml 'description: Quality assurance'
has "an empty description is written as one" config/teams/acme-web-qa.yaml 'description: ""'
hasnt "a team linked to no group has none" config/teams/acme-web-developers.yaml 'team_sync_groups'
hasnt "a member file does not name a synchronized team" config/members/example-dev.yaml 'acme-web-qa'
has "the report counts the synchronized teams and the unreadable ones" REPORT.md '| Teams synchronized from identity provider groups | 1 (1 not readable: see Not exported) |'
has "and names the team whose groups it could not read" REPORT.md '  - hidden'
hasnt "the settings are not in organization.yaml" config/org/organization.yaml 'billing_email'
has "the base permission is none, as the schema requires" config/org/settings.yaml 'default_repository_permission: none'
has "the settings, with the billing email" config/org/settings.yaml 'billing_email: billing@example.com'
hasnt "an empty setting is left out" config/org/settings.yaml 'blog'
has "the Actions permissions" config/org/actions.yaml '- example-org/tools@*'
has "the workflow token" config/org/actions.yaml 'default_workflow_permissions: read'
has "a repository Actions is enabled for, from every page" config/repos/acme-frontend.yaml 'actions: true'
hasnt "a repository Actions is not enabled for" config/repos/Website.yaml 'actions:'
has "an external's grant is in the repository file" config/repos/Website.yaml 'example-vendor: push'
has "Website breaks the naming rules: legacy" policy/data/legacy.yaml '- Website'
has "hidden too" policy/data/legacy.yaml '- hidden'
hasnt "a managers team with an organisation role is a standard team name" policy/data/legacy.yaml '- acme-security-managers'

for item in "Website" "acme-frontend: acme-web-developers (the only admin team)" "example-vendor: Website push" \
  "Website: example-dev" "acme-frontend: example-invitee" "### Members to identify" "### Enterprise teams" "- ent:platform" "### Base permission" "- now read" "acme-frontend: acme-web-developers" "### The control repository" "Website: acme-web-developers-2 (release-manager)" "hidden: secret" \
  "Signed: rule required_signatures" "links (url)" "- acme-locked" "Archived repositories (read-only, so their access cannot be applied): 1"; do
  has "the report names: $item" REPORT.md "$item"
done

# The export checks against this repository's own schemas and policies, but for what the report asks a person to decide.
work="$tmp/repo"
mkdir -p "$work"
cp -R "$root/policy" "$root/schemas" "$root/scripts" "$work/"
cp -R "$out/config" "$work/config"
cp "$out/policy/data/"*.yaml "$work/policy/data/"
check="$(cd "$work" && scripts/check-config.sh 2>&1 | sed $'s/\x1b\\[[0-9;]*m//g' || true)"
for want in 'repository entry: "team" is required' 'visibility "public" needs an exception' \
  'external-has-reason-owner-and-review: example-vendor has no reason'; do
  grep -qF -- "$want" <<<"$check" || fail "the checks should ask for: $want"
done
unexpected="$(grep -E '^FAIL' <<<"$check" | grep -vE 'Website|example-vendor|example-invitee|team-has-members: hidden|control-repository-runs-actions|member-is-identified|team-admin-needs-an-exception' || true)"
[ -z "$unexpected" ] || fail "the export breaks checks no person was asked about: ${unexpected}"
if command -v check-jsonschema >/dev/null; then
  for kind in members:member teams:team repos:repo externals:external ignored-teams:ignored-team org/properties:org-property org/rulesets:org-ruleset; do
    files=("$out/config/${kind%%:*}"/*.yaml)
    [ -e "${files[0]}" ] || continue
    [ "${kind%%:*}" = repos ] && files=("$out/config/repos/acme-api.yaml" "$out/config/repos/acme-frontend.yaml")
    check-jsonschema -q --schemafile "$root/schemas/${kind##*:}.schema.json" "${files[@]}" || fail "${kind%%:*} do not fit their schema"
  done
  for kind in organization:organization settings:org-settings actions:org-actions; do
    check-jsonschema -q --schemafile "$root/schemas/${kind##*:}.schema.json" "$out/config/org/${kind%%:*}.yaml" || fail "${kind%%:*}.yaml does not fit its schema"
  done
fi

code=0
PATH="$tmp/bin:$PATH" "$root/scripts/export-org.sh" example-org "$out" >/dev/null 2>&1 || code=$?
[ "$code" = 2 ] || fail "a non-empty output directory must stop the export (wanted 2, got $code)"

# An organisation without team synchronization refuses every team's groups: the first refusal stops the reads, and the report
# says so in one line instead of naming every team.
cp -R "$tmp/api" "$tmp/api-no-sync"
rm "$tmp/api-no-sync/"*team-sync*
STUB_API="$tmp/api-no-sync" STUB_LOG="$tmp/no-sync.log" PATH="$tmp/bin:$PATH" "$root/scripts/export-org.sh" example-org "$tmp/out-no-sync" \
  2>"$tmp/export.log" || { cat "$tmp/export.log"; exit 1; }
out="$tmp/out-no-sync"
reads="$(grep -c 'team-sync/group-mappings' "$tmp/no-sync.log" || true)"
[ "$reads" = 1 ] || fail "without team synchronization, the groups are read once, not for every team (read $reads times)"
has "the report says once that the groups could not be read" REPORT.md "- Team synchronization groups could not be read: GitHub refused the first team's"
has "and the summary says they were not read" REPORT.md '| Teams synchronized from identity provider groups | not read: see Not exported |'
hasnt "and names no team one by one" REPORT.md 'could not be read for these teams'
hasnt "team synchronization stays off" config/org/organization.yaml 'team_sync'
hasnt "no team has groups" config/teams/acme-web-qa.yaml 'team_sync_groups'

[ "$status" -eq 0 ] && echo "export-org: the export passes the checks but for what the report asks a person to decide"
exit "$status"
