#!/usr/bin/env bash
# Tests scripts/sync-from-live.py against a stub `gh`, so nothing talks to GitHub. Needs python3 and conftest.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config/ignored-teams"

# The stub organisation: an Owner and a developer in one team, an empty team, an ignored team, a repository the token can read
# (a team grant, a member's direct grant, an outside collaborator, a pending invitation), an archived one and one it cannot read.
# STUB_OPEN makes the unreadable one readable.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env python3
import json, sys
import os, re
path = sys.argv[2]
paginate = "--paginate" in sys.argv
if os.environ.get("STUB_FORBID") and re.search(os.environ["STUB_FORBID"], path):
    print("gh: Resource not accessible by integration (HTTP 403)", file=sys.stderr)
    sys.exit(1)
pages = {
    "orgs/example-org/members?per_page=100": [{"login": "example-lead", "id": 101}, {"login": "Example-Dev", "id": 102}],
    "orgs/example-org/members?role=admin&per_page=100": [{"login": "example-lead"}],
    "orgs/example-org/invitations?per_page=100": [{"login": "Example-Invited"}],
    "orgs/example-org/teams?per_page=100": [
        {"id": 11, "slug": "acme-web-developers", "name": "Acme Web Developers", "description": "The Acme API serves the web and mobile clients, the partner integrations, the reporting jobs and the back office tools, all of it.", "privacy": "closed"},
        {"id": 12, "slug": "acme-empty", "name": "Acme Empty", "privacy": "closed"},
        {"id": 13, "slug": "ent:cto", "name": "CTO", "privacy": "closed"},
    ],
    "orgs/example-org/teams/acme-web-developers/members?role=member&per_page=100": [{"login": "Example-Dev"}],
    "orgs/example-org/teams/acme-web-developers/members?role=maintainer&per_page=100": [{"login": "example-lead"}],
    "orgs/example-org/teams/acme-empty/members?role=member&per_page=100": [],
    "orgs/example-org/teams/acme-empty/members?role=maintainer&per_page=100": [],
    "orgs/example-org/repos?type=all&per_page=100": [
        {"id": 21, "name": "acme-api", "visibility": "private", "description": "The Acme API serves the web and mobile clients, the partner integrations, the reporting jobs and the back office tools of the whole company.  "},
        {"id": 22, "name": "acme-secret", "visibility": "private", "description": None},
        {"id": 23, "name": "acme-old", "visibility": "private", "description": None, "archived": True},
    ],
    "repos/example-org/acme-old/teams?per_page=100": [],
    "repos/example-org/acme-old/collaborators?affiliation=direct&per_page=100": [],
    "repos/example-org/acme-old/invitations?per_page=100": [],
    "repos/example-org/acme-api/teams?per_page=100": [
        {"slug": "acme-web-developers", "permission": "push"}, {"slug": "acme-security", "permission": "pull"}],
    "repos/example-org/acme-api/collaborators?affiliation=direct&per_page=100": [
        {"login": "Example-Dev", "id": 102, "role_name": "maintain"}, {"login": "example-vendor", "id": 202, "role_name": "write"}],
    "repos/example-org/acme-api/invitations?per_page=100": [{"invitee": {"login": "example-invitee"}, "permissions": "read"}],
    "orgs/example-org/teams/acme-web-developers/repos?per_page=100": [{"name": "acme-api", "role_name": "write"}],
    "orgs/example-org/teams/acme-empty/repos?per_page=100": [],
    "orgs/example-org/organization-roles/138/teams?per_page=100": [{"slug": "acme-web-developers"}],
    "orgs/example-org/organization-roles/138/users?per_page=100": [{"login": "example-lead"}],
    "orgs/example-org/properties/values?per_page=100": [
        {"repository_name": "acme-api", "properties": [{"property_name": "secret_scanning", "value": "true"}]}],
}
single = {
    "orgs/example-org": {"id": 1, "owned_private_repos": 3, "public_repos": 0, "billing_email": None,
                         "default_repository_permission": "read", "members_can_create_teams": True},
    "repos/example-org/acme-api/actions/permissions": {"enabled": True, "allowed_actions": "all"},
    "repos/example-org/acme-old/actions/permissions": {"enabled": False},
    "users/example-invitee": {"id": 303},
    "orgs/example-org/organization-roles": {"total_count": 1, "roles": [{"id": 138, "name": "security_manager"}]},
    "orgs/example-org/actions/permissions": {"enabled_repositories": "selected", "allowed_actions": "selected", "sha_pinning_required": False},
    "orgs/example-org/actions/permissions/selected-actions": {"github_owned_allowed": True, "verified_allowed": True,
                                                              "patterns_allowed": ["example-owner/example-action@*"]},
    "orgs/example-org/actions/permissions/workflow": {"default_workflow_permissions": "read", "can_approve_pull_request_reviews": False},
    "orgs/example-org/properties/schema": [{"property_name": "secret_scanning", "value_type": "true_false", "required": True,
                                            "default_value": "false", "values_editable_by": "org_actors"}],
}
# STUB_SYNC_GROUPS: the team synchronization groups GitHub links acme-web-developers to (JSON), STUB_IDP_GROUP its Enterprise
# Managed Users group's name; unset, the read is refused, as without Members write.
if os.environ.get("STUB_SYNC_GROUPS"):
    single["orgs/example-org/teams/acme-web-developers/team-sync/group-mappings"] = {"groups": json.loads(os.environ["STUB_SYNC_GROUPS"])}
if "STUB_IDP_GROUP" in os.environ:
    name = os.environ["STUB_IDP_GROUP"]
    single["orgs/example-org/teams/acme-web-developers/external-groups"] = {
        "groups": [{"group_id": 7, "group_name": name, "updated_at": "2026-01-01T00:00:00Z"}] if name else []}
if os.environ.get("STUB_OPEN"):
    pages.update({"repos/example-org/acme-secret/teams?per_page=100": [],
                  "repos/example-org/acme-secret/collaborators?affiliation=direct&per_page=100": [],
                  "repos/example-org/acme-secret/invitations?per_page=100": []})
    single["repos/example-org/acme-secret/actions/permissions"] = {"enabled": False}
if path in pages:
    print(json.dumps([pages[path]] if paginate else pages[path]))
elif path in single:
    print(json.dumps([single[path]] if paginate else single[path]))
else:
    print("gh: Not Found (HTTP 404)", file=sys.stderr)
    sys.exit(1)
STUB
chmod +x "$tmp/bin/gh"

printf 'slug: acme-security\nreason: A security manager role.\n' >"$tmp/config/ignored-teams/acme-security.yaml"
printf 'owners:\n  logins: []\n' >"$tmp/owners.yaml"
printf '[]\n' >"$tmp/rulesets.json"

status=0
sync() { PATH="$tmp/bin:$PATH" python3 "$root/scripts/sync-from-live.py" --org example-org --config "$tmp/config" \
  --owners "$tmp/owners.yaml" --rulesets "$tmp/rulesets.json" "$@" 2>"$tmp/report"; }
has() { grep -qF -- "$2" "$3" 2>/dev/null || { echo "sync-from-live test failed: $1 (no '$2' in ${3#"$tmp"/})"; status=1; }; }
hasnt() { if grep -qF -- "$2" "$3" 2>/dev/null; then echo "sync-from-live test failed: $1 ('$2' in ${3#"$tmp"/})"; status=1; fi; }
absent() { [ ! -e "$2" ] || { echo "sync-from-live test failed: $1 (${2#"$tmp"/} exists)"; status=1; }; }

sync >/dev/null || { echo "sync-from-live test failed: the run failed"; cat "$tmp/report"; exit 1; }
c="$tmp/config"
has "an Owner is a member with role admin" 'role: admin' "$c/members/example-lead.yaml"
has "an Owner is added to the list of Owners" '- example-lead' "$tmp/owners.yaml"
has "a member's team comes from the team's members" 'acme-web-developers: maintainer' "$c/members/example-lead.yaml"
has "a member has the GitHub user id" 'id: 102' "$c/members/Example-Dev.yaml"
hasnt "a member file has no repos" 'repos:' "$c/members/Example-Dev.yaml"
has "a member's direct grant is written under users in the repository" 'Example-Dev: maintain' "$c/repos/acme-api.yaml"
has "a repository has its id" 'id: 21' "$c/repos/acme-api.yaml"
hasnt "a repository that is not archived does not say so" 'archived' "$c/repos/acme-api.yaml"
has "an archived repository says so" 'archived: true' "$c/repos/acme-old.yaml"
has "a repository grants its teams" 'acme-web-developers: push' "$c/repos/acme-api.yaml"
hasnt "an ignored team is not granted" 'acme-security' "$c/repos/acme-api.yaml"
has "a repository gets an owner team" 'team: acme-web-developers' "$c/repos/acme-api.yaml"
has "a live property value is written" 'secret_scanning: true' "$c/repos/acme-api.yaml"
has "a repository that runs Actions says so" 'actions: true' "$c/repos/acme-api.yaml"
has "a team's organisation role is written" '- security_manager' "$c/teams/acme-web-developers.yaml"
has "a person's organisation role is written" '- security_manager' "$c/members/example-lead.yaml"
has "the Actions allowlist is written in the API's fields" 'example-owner/example-action@*' "$c/org/actions.yaml"
has "with the default token" 'default_workflow_permissions: read' "$c/org/actions.yaml"
hasnt "nobody else holds it" 'security_manager' "$c/members/Example-Dev.yaml"
has "an outside collaborator is an external" 'login: example-vendor' "$c/externals/example-vendor.yaml"
has "with the id of the grant" 'id: 202' "$c/externals/example-vendor.yaml"
has "and the grant is under users in the repository" 'example-vendor: push' "$c/repos/acme-api.yaml"
has "a pending invitation counts as a grant" 'example-invitee: pull' "$c/repos/acme-api.yaml"
has "an invitee without an id in the invitation is read by name" 'id: 303' "$c/externals/example-invitee.yaml"
hasnt "an external file has no repos" 'repos:' "$c/externals/example-vendor.yaml"
absent "a repository whose access cannot be read gets no file" "$c/repos/acme-secret.yaml"
has "and that is reported" 'repository acme-secret: no file written' "$tmp/report"
absent "an empty team gets no file" "$c/teams/acme-empty.yaml"
absent "an enterprise team gets no file" "$c/teams/ent:cto.yaml"
has "a setting the provider cannot set is reported" 'members_can_create_teams' "$tmp/report"
absent "without a billing email the settings are not written" "$c/org/settings.yaml"
same() { [ "$(conftest parse "$3" | python3 -c "import json,sys; print(json.load(sys.stdin)['description'])")" = "$2" ] \
  || { echo "sync-from-live test failed: $1"; status=1; }; }
same "a long description reads back the same" "The Acme API serves the web and mobile clients, the partner integrations, the reporting jobs and the back office tools, all of it." "$c/teams/acme-web-developers.yaml"
same "and one with spaces a fold would lose" "The Acme API serves the web and mobile clients, the partner integrations, the reporting jobs and the back office tools of the whole company.  " "$c/repos/acme-api.yaml"
lines=$(awk 'length > 140' "$c"/*/*.yaml)
[ -z "$lines" ] || { echo "sync-from-live test failed: a line is longer than yamllint allows: $lines"; status=1; }
has "every file names its schema" "yaml-language-server: \$schema=../../schemas/member.schema.json" "$c/members/example-lead.yaml"

code=0
sync --check >/dev/null || code=$?
[ "$code" = 0 ] || { echo "sync-from-live test failed: a second run must change nothing (exit $code)"; status=1; }
has "the second run says so" 'would create 0, would update 0, would delete 0' "$tmp/report"

# An id the file already has is not overwritten: a different live id is reported, and --check fails on it.
perl -pi -e 's/^id: 101/id: 999/' "$c/members/example-lead.yaml"
code=0
sync --check >/dev/null || code=$?
[ "$code" = 1 ] || { echo "sync-from-live test failed: --check must fail on an id mismatch (exit $code)"; status=1; }
has "an id mismatch is reported" 'id mismatch: members/example-lead.yaml' "$tmp/report"
sync >/dev/null
has "and the file keeps its id" 'id: 999' "$c/members/example-lead.yaml"
perl -pi -e 's/^id: 999/id: 101/' "$c/members/example-lead.yaml"
sync --check >/dev/null || { echo "sync-from-live test failed: the matching id must not count as drift"; status=1; }

# What only people know is kept: the owner team, a reason, a review date. A comment survives an unchanged file.
perl -pi -e 's/^team: .*/team: acme-web-developers\nexception: Kept by people./' "$c/repos/acme-api.yaml"
printf '# A vendor.\n' | cat - "$c/externals/example-vendor.yaml" >"$tmp/x" && mv "$tmp/x" "$c/externals/example-vendor.yaml"
printf 'reason: Contract work\nowner: example-lead\nreview_due: 2099-12-31\n' >>"$c/externals/example-vendor.yaml"
printf 'type: contractor\ncompany: Example Co\nends: 2099-12-31\n' >>"$c/members/Example-Dev.yaml"
sync --check >/dev/null || { echo "sync-from-live test failed: fields only people set must not count as drift"; status=1; }
sync >/dev/null || { echo "sync-from-live test failed: the run failed"; cat "$tmp/report"; exit 1; }
has "a kept field stays" 'exception: Kept by people.' "$c/repos/acme-api.yaml"
has "a reason stays" 'reason: Contract work' "$c/externals/example-vendor.yaml"
has "a review date stays" 'review_due: 2099-12-31' "$c/externals/example-vendor.yaml"
has "an unchanged file keeps its comment" '# A vendor.' "$c/externals/example-vendor.yaml"

# The old shape is migrated: repos go (their grants are in the repository files) and expires becomes review_due.
printf 'repos:\n  acme-api: pull\nexpires: 2098-01-01\n' >>"$c/externals/example-invitee.yaml"
printf 'repos:\n  acme-api: maintain\n' >>"$c/members/Example-Dev.yaml"
sync --check >/dev/null && { echo "sync-from-live test failed: the old shape must count as drift"; status=1; }
sync >/dev/null
hasnt "an old repos is removed from an external" 'repos:' "$c/externals/example-invitee.yaml"
hasnt "and from a member" 'repos:' "$c/members/Example-Dev.yaml"
hasnt "expires is gone" 'expires' "$c/externals/example-invitee.yaml"
has "and its date is the review date" 'review_due: 2098-01-01' "$c/externals/example-invitee.yaml"
sync --check >/dev/null || { echo "sync-from-live test failed: a second run must change nothing after the migration"; status=1; }

# Drift: a grant changed by hand is put back, and --check fails on it.
perl -pi -e 's/acme-web-developers: push/acme-web-developers: admin/' "$c/repos/acme-api.yaml"
perl -pi -e 's/^role: member/role: admin/' "$c/members/Example-Dev.yaml"
code=0
sync --check >/dev/null || code=$?
[ "$code" = 1 ] || { echo "sync-from-live test failed: --check must fail on drift (exit $code)"; status=1; }
sync >/dev/null || { echo "sync-from-live test failed: the run failed"; cat "$tmp/report"; exit 1; }
has "a run puts the live grant back" 'acme-web-developers: push' "$c/repos/acme-api.yaml"
has "a rewritten member file keeps the contractor's end date" 'ends: 2099-12-31' "$c/members/Example-Dev.yaml"

# Someone invited and not yet joined keeps their file, even with --prune.
printf 'login: Example-Invited\nrole: member\nteams:\n  acme-web-developers: member\n' >"$c/members/Example-Invited.yaml"
sync --prune >/dev/null
has "an invited member's file stays" 'login: Example-Invited' "$c/members/Example-Invited.yaml"
hasnt "and is not reported as gone" 'Example-Invited.yaml' "$tmp/report"
rm -f "$c/members/Example-Invited.yaml"

# A file for something that is gone is reported, fails --check, and is deleted only with --prune.
printf 'name: acme-gone\nteam: acme-web-developers\nvisibility: private\n' >"$c/repos/acme-gone.yaml"
sync >/dev/null || { echo "sync-from-live test failed: the run failed"; cat "$tmp/report"; exit 1; }
has "a file for a missing repository is reported" 'repos/acme-gone.yaml: no such repository' "$tmp/report"
code=0
sync --check >/dev/null || code=$?
[ "$code" = 1 ] || { echo "sync-from-live test failed: --check must fail on a stale file (exit $code)"; status=1; }
[ -e "$c/repos/acme-gone.yaml" ] || { echo "sync-from-live test failed: without --prune nothing is deleted"; status=1; }
sync --prune >/dev/null
absent "with --prune it is deleted" "$c/repos/acme-gone.yaml"

# A custom repository role is kept by name, not lowered to its base.
PYTHONDONTWRITEBYTECODE=1 python3 - "$root/scripts/sync-from-live.py" <<'PY' || { echo "sync-from-live test failed: a custom role is kept by name"; status=1; }
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sync", sys.argv[1])
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)
assert sync.permission_of({"role_name": "maintain-deployments", "permissions": {"maintain": True, "push": True}}) == "maintain-deployments"
assert sync.permission_of({"role_name": "write", "permissions": {"push": True}}) == "push"
PY

# The owner of a new repository file: the strongest team, not a cross-cutting one, and a placeholder when nobody has access.
PYTHONDONTWRITEBYTECODE=1 python3 - "$root/scripts/sync-from-live.py" <<'PY' || { echo "sync-from-live test failed: the owner team of a new repository"; status=1; }
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sync", sys.argv[1])
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)
access = {"acme-platform-admins": "admin", "acme-web-developers": "push", "acme-api-developers": "push"}
assert sync.owner_team(access) == "acme-platform-admins"
assert sync.owner_team(access, {"acme-platform-admins"}) == "acme-api-developers"
assert sync.owner_team({"acme-platform-admins": "admin"}, {"acme-platform-admins"}) == "acme-platform-admins"
assert sync.owner_team({}) == "<owner-team-slug>"
PY

# A read that fails is unknown, not empty: the files keep what they say.
sync >/dev/null
STUB_FORBID='organization-roles/138/users' sync >/dev/null || { echo "sync-from-live test failed: the run failed"; cat "$tmp/report"; exit 1; }
has "a person keeps an organisation role whose holders cannot be read" '- security_manager' "$c/members/example-lead.yaml"
has "a team keeps it too" '- security_manager' "$c/teams/acme-web-developers.yaml"
has "and the holders are reported as unreadable" 'organisation role holders (security_manager users)' "$tmp/report"
STUB_FORBID='actions/permissions/selected-actions' sync >/dev/null || { echo "sync-from-live test failed: the run failed"; cat "$tmp/report"; exit 1; }
has "the Actions allowlist stays when it cannot be read" 'example-owner/example-action@*' "$c/org/actions.yaml"
has "and the policy is reported as unreadable" 'organisation Actions policy: its allowlist' "$tmp/report"
STUB_FORBID='actions/permissions/workflow' sync >/dev/null || { echo "sync-from-live test failed: the run failed"; cat "$tmp/report"; exit 1; }
has "the workflow defaults stay when they cannot be read" 'default_workflow_permissions: read' "$c/org/actions.yaml"

# An id that cannot be read keeps the one in the file.
STUB_FORBID='users/example-invitee' sync >/dev/null || { echo "sync-from-live test failed: the run failed"; cat "$tmp/report"; exit 1; }
has "an external keeps its id when it cannot be read" 'id: 303' "$c/externals/example-invitee.yaml"
has "and that is reported" 'user example-invitee: id' "$tmp/report"
sync >/dev/null

# An external file with no grant is stale. It is deleted with --prune only when every repository's grants were read.
printf 'login: example-gone\n' >"$c/externals/example-gone.yaml"
sync --prune >/dev/null
[ -e "$c/externals/example-gone.yaml" ] || { echo "sync-from-live test failed: nothing is pruned while a repository is unreadable"; status=1; }
hasnt "and it is not called stale then" 'example-gone' "$tmp/report"
STUB_OPEN=1 sync --check >/dev/null && { echo "sync-from-live test failed: --check must fail on a stale external"; status=1; }
has "a stale external is reported" 'externals/example-gone.yaml: no grant left' "$tmp/report"
STUB_OPEN=1 sync --prune >/dev/null
absent "and deleted with --prune" "$c/externals/example-gone.yaml"
[ -e "$c/externals/example-vendor.yaml" ] || { echo "sync-from-live test failed: an external with a grant is kept"; status=1; }

# A team whose file names team synchronization groups is filled by GitHub from them: its members are not written into member
# files, and its groups stay as the file has them.
printf '  - id: "1"\n    name: Developers\n    description: ""\n' >"$tmp/groups.yaml"
{ cat "$c/teams/acme-web-developers.yaml"; printf 'team_sync_groups:\n'; cat "$tmp/groups.yaml"; } >"$tmp/team.yaml"
mv "$tmp/team.yaml" "$c/teams/acme-web-developers.yaml"
sync >/dev/null || { echo "sync-from-live test failed: the run failed"; cat "$tmp/report"; exit 1; }
hasnt "a member file does not name a synchronized team" 'acme-web-developers' "$c/members/Example-Dev.yaml"
has "the team keeps its groups when they cannot be read" 'name: Developers' "$c/teams/acme-web-developers.yaml"
has "and says they were not compared" 'team acme-web-developers: its team_sync_groups (needs organisation Members write), not compared' \
  "$tmp/report"
# Groups changed in GitHub and never recorded: --check fails on them, and a run writes what GitHub holds.
export STUB_SYNC_GROUPS='[{"group_id": "1", "group_name": "Developers", "group_description": ""}]'
sync --check >/dev/null || { echo "sync-from-live test failed: groups that match GitHub must not count as drift"; cat "$tmp/report"; status=1; }
export STUB_SYNC_GROUPS='[{"group_id": "2", "group_name": "Engineers", "group_description": "All engineers"},
  {"group_id": "1", "group_name": "Developers", "group_description": null}]'
code=0
sync --check >"$tmp/out" || code=$?
[ "$code" = 1 ] || { echo "sync-from-live test failed: --check must fail on groups changed in GitHub (exit $code)"; status=1; }
has "the team is named" 'would update: teams/acme-web-developers.yaml' "$tmp/out"
sync >/dev/null
has "a run writes the groups GitHub holds" 'name: Engineers' "$c/teams/acme-web-developers.yaml"
has "with their descriptions as GitHub keeps them" 'description: All engineers' "$c/teams/acme-web-developers.yaml"
export STUB_SYNC_GROUPS='[{"group_id": "1", "group_name": "Developers", "group_description": ""},
  {"group_id": "2", "group_name": "Engineers", "group_description": "All engineers"}]'
sync --check >/dev/null || { echo "sync-from-live test failed: the same groups in another order must not count as drift"; status=1; }
unset STUB_SYNC_GROUPS
# Under Enterprise Managed Users, the team's group by name.
awk '/^team_sync_groups:/ { skip = 1; next } skip && /^  / { next } { skip = 0; print }' "$c/teams/acme-web-developers.yaml" >"$tmp/team.yaml"
printf 'idp_group: Developers\n' >>"$tmp/team.yaml"
mv "$tmp/team.yaml" "$c/teams/acme-web-developers.yaml"
STUB_IDP_GROUP=Developers sync --check >"$tmp/out" || true
hasnt "an idp_group that matches GitHub is not drift" 'teams/acme-web-developers.yaml' "$tmp/out"
STUB_IDP_GROUP=Engineers sync --check >"$tmp/out" || true
has "an idp_group changed in GitHub is drift" 'would update: teams/acme-web-developers.yaml' "$tmp/out"
STUB_IDP_GROUP=Engineers sync >/dev/null
has "a run writes the group GitHub links" 'idp_group: Engineers' "$c/teams/acme-web-developers.yaml"
STUB_IDP_GROUP='' sync >/dev/null
hasnt "a link removed in GitHub is removed from the file" 'idp_group' "$c/teams/acme-web-developers.yaml"

[ "$status" -eq 0 ] && echo "sync-from-live: config/ follows GitHub, a second run changes nothing, and what only people know is kept"
exit "$status"
