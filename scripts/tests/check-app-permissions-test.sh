#!/usr/bin/env bash
# Tests scripts/check-app-permissions.py: the real workflows pass, and copies of the repository with one permission taken away (from
# an App token's inputs, from a workflow token, from an App in docs/operations/pipeline.md), with a call the data does not know, or
# with a team that names an identity provider group while the member files are the membership, each fail with an ::error:: that
# names the call or the gap. With membership: identity-provider and a team that names a group, or with team_sync: true, the real
# workflow passes, because it plans identity with the elevated App; a workflow that still plans it with the read-only App fails.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
check="$root/scripts/check-app-permissions.py"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
status=0
n=0

pass() { echo "ok: $1"; }
fail() { echo "FAIL: $1" >&2; status=1; }

# copy: a fresh copy of what the check reads, in $dir
copy() {
  n=$((n + 1))
  dir="$tmp/$n"
  mkdir -p "$dir/docs"
  cp -R "$root/.github" "$root/scripts" "$root/config" "$root/terraform" "$dir/"
  cp -R "$root/docs/operations" "$dir/docs/"
}

# drop_in_job <file> <job> <line>: removes the first line equal to <line> after the job's key `  <job>:`
drop_in_job() {
  awk -v job="  $2:" -v line="$3" '
    $0 == job { in_job = 1 }
    in_job && !done && $0 == line { done = 1; next }
    { print }' "$1" >"$1.new"
  cmp -s "$1" "$1.new" && { echo "test setup: no line '$3' in job $2 of $1" >&2; exit 2; }
  mv "$1.new" "$1"
}

# emu: the copy in $dir takes its team members from the identity provider, and one team names a group
emu() {
  printf 'organization:\n  membership: identity-provider\n' >"$dir/config/org/organization.yaml"
  printf 'name: platform\nidp_group: platform-engineers\n' >"$dir/config/teams/platform.yaml"
}

# expect_success <name>: runs the check on $dir
expect_success() {
  local out code=0
  out="$(python3 "$check" --root "$dir" 2>&1)" || code=$?
  if [ "$code" -ne 0 ]; then
    fail "$1: exit $code, expected 0"
    printf '%s\n' "$out" >&2
  else
    pass "$1"
  fi
}

# expect_failure <name> <text the error must contain>: runs the check on $dir
expect_failure() {
  local out code=0
  out="$(python3 "$check" --root "$dir" 2>&1)" || code=$?
  if [ "$code" -ne 1 ]; then
    fail "$1: exit $code, expected 1"
  elif ! grep -qF -- "$2" <<<"$(grep -F '::error::' <<<"$out")"; then
    fail "$1: no error naming '$2'"
    printf '%s\n' "$out" >&2
  else
    pass "$1"
  fi
}

if out="$(python3 "$check" 2>&1)"; then
  pass "the real workflows"
else
  fail "the real workflows"
  printf '%s\n' "$out" >&2
fi

copy
drop_in_job "$dir/.github/workflows/terraform.yml" apply-org "          pages: read"
expect_failure "apply-org without pages: read" "apply-org / .github/actions/terraform-apply / Apply the plan -> terraform terraform/org (data.github_repository, apply): GET /repos/{owner}/{repo}/pages needs {pages:read}"

copy
sed -i.bak 's/^          members: write$/          members: read/' "$dir/.github/workflows/terraform.yml"
expect_failure "apply-identity with members: read" "PUT /orgs/{org}/memberships/{username} needs {members:write}"

copy
drop_in_job "$dir/.github/workflows/terraform.yml" changes "      actions: read"
expect_failure "changes without the workflow token's actions: read" \
  "changes / Find roots since their baseline -> scripts/synced-commit.sh: GET /repos/{owner}/{repo}/actions/workflows/{workflow_id}/runs needs {actions:read}"

copy
sed -i.bak 's/^| Repository permissions: \*\*Pages\*\* | Read-only |/| Repository permissions: **Pages** | No access |/' "$dir/docs/operations/pipeline.md"
expect_failure "a read-only App without Pages" "plan-repos / .github/actions/terraform-plan / Plan -> terraform terraform/repos (data.github_repository, refresh): GET /repos/{owner}/{repo}/pages"

copy
sed -i.bak 's/^| Organization permissions: \*\*Members\*\* | Read-only |/| Organization permissions: **Members** | No access |/' "$dir/docs/operations/pipeline.md"
expect_failure "a read-only App without Members: the live checks cannot list the outside collaborators" \
  "drift / Organisation hygiene -> scripts/hygiene-live.py: GET /orgs/{org}/outside_collaborators needs {members:read}"

copy
sed -i.bak 's/^          organization-custom-roles: write$/          organization-custom-roles: admin/' "$dir/.github/workflows/terraform.yml"
expect_failure "a token that asks for more than its App holds" "asks for organization_custom_roles: admin, but the elevated App holds write"

copy
printf 'name: platform\nidp_group: platform-engineers\n' >"$dir/config/teams/platform.yaml"
expect_failure "a team with an identity provider group, with member files" "plan-identity / .github/actions/terraform-plan / Plan -> terraform terraform/identity (data.github_external_groups, refresh): GET /orgs/{org}/external-groups needs {members:write}"

copy
emu
expect_success "membership: identity-provider and a team with a group: identity plans with the elevated App"

# The identity plan's job and steps choose by needs.changes.outputs.identity-app; these copies undo that choice.
wf_env="    environment: \${{ needs.changes.outputs.identity-app == 'elevated' \&\& 'identity-apply' || 'identity-plan' }}"
copy
emu
sed -i.bak "s/^${wf_env}\$/    environment: identity-plan/" "$dir/.github/workflows/terraform.yml"
expect_failure "identity-provider, the identity plan in identity-plan: its token cannot be made" \
  "plan-identity / Get the App token: asks for members: write, but the read-only App holds read"

copy
emu
sed -i.bak -e "s/^${wf_env}\$/    environment: identity-plan/" \
  -e "s/^        if: needs.changes.outputs.identity-app == 'elevated'\$/        if: false/" \
  -e "s/^        if: needs.changes.outputs.identity-app != 'elevated'\$/        if: true/" "$dir/.github/workflows/terraform.yml"
expect_failure "identity-provider, the identity plan with the read-only App" \
  "plan-identity / .github/actions/terraform-plan / Plan -> terraform terraform/identity (data.github_external_groups, refresh): GET /orgs/{org}/external-groups needs {members:write}"
expect_failure "identity-provider, the identity plan with the read-only App: a team's link too" \
  "plan-identity / .github/actions/terraform-plan / Plan -> terraform terraform/identity (github_emu_group_mapping, refresh): GET /orgs/{org}/teams/{team_slug}/external-groups needs {members:write}"

# team_sync: true reads each synchronized team's group mappings, which needs Members write as the identity provider's groups do.
team_sync() {
  printf 'organization:\n  membership: files\n  team_sync: true\n' >"$dir/config/org/organization.yaml"
}

copy
team_sync
expect_success "team_sync: identity plans with the elevated App"

copy
team_sync
sed -i.bak -e "s/^${wf_env}\$/    environment: identity-plan/" \
  -e "s/^        if: needs.changes.outputs.identity-app == 'elevated'\$/        if: false/" \
  -e "s/^        if: needs.changes.outputs.identity-app != 'elevated'\$/        if: true/" "$dir/.github/workflows/terraform.yml"
expect_failure "team_sync, the identity plan with the read-only App" \
  "plan-identity / .github/actions/terraform-plan / Plan -> terraform terraform/identity (github_team_sync_group_mapping, refresh): GET /orgs/{org}/teams/{team_slug}/team-sync/group-mappings needs {members:write}"

# org/organization.yaml is read by scripts/org-mode.sh, as the routing reads it: four spaces are read, flow style is refused.
copy
printf 'organization:\n    membership: files\n    team_sync: true\n' >"$dir/config/org/organization.yaml"
expect_success "team_sync, indented by four: identity plans with the elevated App"

copy
printf 'organization: {membership: files, team_sync: true}\n' >"$dir/config/org/organization.yaml"
code=0
out="$(python3 "$check" --root "$dir" 2>&1)" || code=$?
if [ "$code" -ne 0 ] && grep -qF "org-mode.sh:" <<<"$out"; then
  pass "organization.yaml in flow style stops the check"
else
  fail "organization.yaml in flow style stops the check (exit $code): $out"
fi

copy
printf 'organization:\n  membership: identity-provider\n' >"$dir/config/org/organization.yaml"
sed -i.bak "s/^${wf_env}\$/    environment: \${{ needs.changes.outputs.identity-plan-app }}/" "$dir/.github/workflows/terraform.yml"
expect_failure "an environment from an output the data does not list" "plan-identity / Get the App token: the job's environment"

copy
printf '#!/usr/bin/env bash\ngh api "orgs/$1/hooks"\n' >"$dir/scripts/active-members.sh"
python3 - "$dir/scripts/app-permissions.json" <<'EOF'
import json, sys
path = sys.argv[1]
data = json.load(open(path))
del data["callers"]["scripts/active-members.sh"]
json.dump(data, open(path, "w"))
EOF
expect_failure "a script that calls GitHub with no entry" "scripts/active-members.sh calls GitHub but has no entry under callers"

copy
printf 'resource "github_actions_secret" "x" {\n}\n' >"$dir/terraform/repos/secret.tf"
expect_failure "a type the data does not know" "github_actions_secret has no entry under provider.types"

exit "$status"
