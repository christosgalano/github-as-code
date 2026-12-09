#!/usr/bin/env bash
# Tests scripts/check-change.py on made-up base and head trees shaped like config/: each check has a pull request that passes it and
# one that fails it with a message naming the check, and the exit codes are 0 (clean), 1 (findings) and 2 (cannot read).
# Needs conftest (it reads the YAML, as the script does).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
status=0
n=0

# fresh: a new base tree and a head that starts as a copy of it. Sets $base and $head.
fresh() {
  n=$((n + 1))
  base="$tmp/$n/base"
  head="$tmp/$n/head"
  mkdir -p "$base/repos" "$base/teams" "$base/org/properties" "$base/org/repository-roles"
  printf 'slug: platform-admins\nleads: [lead]\n' >"$base/teams/platform-admins.yaml"
  printf 'slug: web\nleads: [lead]\n' >"$base/teams/web.yaml"
  printf 'slug: old\nleads: [lead]\n' >"$base/teams/old.yaml"
  printf 'type: true_false\n' >"$base/org/properties/secret_scanning.yaml"
  printf 'name: app\nteam: web\nvisibility: private\naccess:\n  web: admin\n  platform-admins: admin\n' >"$base/repos/app.yaml"
  printf 'name: tool\nteam: platform-admins\nvisibility: private\ndescription: a tool\naccess:\n  platform-admins: admin\n  web: push\n' >"$base/repos/tool.yaml"
  printf 'name: frozen\nteam: platform-admins\nvisibility: private\narchived: true\naccess:\n  platform-admins: admin\n' >"$base/repos/frozen.yaml"
  printf 'name: deploys\nteam: platform-admins\nvisibility: private\naccess:\n  platform-admins: admin\n  web: push\nenvironments:\n  prod:\n    reviewers: [web]\n' >"$base/repos/deploys.yaml"
  cp -R "$base" "$head"
}

run() { "$root/scripts/check-change.py" "$base" "$head" 2>&1; }

passes() { # name
  local out code=0
  out="$(run)" || code=$?
  if [ "$code" -ne 0 ]; then echo "check-change test failed: $1 should pass (exit $code): $out"; status=1; fi
}
fails() { # name, check, text the finding must contain
  local out code=0
  out="$(run)" || code=$?
  if [ "$code" -ne 1 ]; then echo "check-change test failed: $1 should exit 1, got $code: $out"; status=1; return; fi
  case "$out" in *"FAIL $2: "*"$3"*) ;; *) echo "check-change test failed: $1: no '$2' finding with '$3' in: $out"; status=1 ;; esac
}

fresh
passes "identical trees"

# --- archive-only
fresh
printf 'archived: true\n' >>"$head/repos/tool.yaml"
passes "archiving alone"
fresh
printf 'archived: true\ndescription: gone\n' >>"$head/repos/tool.yaml"
fails "archiving with another change" archive-only "repos/tool.yaml"
fresh
sed -i.bak 's/platform-admins: admin/platform-admins: maintain/' "$head/repos/tool.yaml" && rm "$head/repos/tool.yaml.bak"
passes "a change to a repository that is not archived"
fresh
printf 'name: fresh\nteam: platform-admins\nvisibility: private\narchived: true\naccess:\n  platform-admins: admin\n' >"$head/repos/fresh.yaml"
passes "a new file that starts archived has nothing to compare"

# --- archived-is-frozen
fresh
sed -i.bak '/^archived: true/d' "$head/repos/frozen.yaml" && rm "$head/repos/frozen.yaml.bak"
passes "unarchiving alone"
fresh
sed -i.bak 's/^archived: true/archived: false/' "$head/repos/frozen.yaml" && rm "$head/repos/frozen.yaml.bak"
passes "archived: false alone"
fresh
printf 'name: frozen\nteam: platform-admins\nvisibility: private\narchived: true\naccess:\n  platform-admins: admin\n  web: pull\n' >"$head/repos/frozen.yaml"
fails "a change while it stays archived" archived-is-frozen "still archived"
fresh
printf 'name: frozen\nteam: platform-admins\nvisibility: public\naccess:\n  platform-admins: admin\n' >"$head/repos/frozen.yaml"
fails "unarchiving with another change" archived-is-frozen "unarchived"
fresh
printf 'name: reader\nteam: web\nvisibility: private\narchived: true\naccess:\n  platform-admins: admin\n  web: pull\n' >"$base/repos/reader.yaml"
printf 'name: reader\nteam: web\nvisibility: private\naccess:\n  platform-admins: admin\n  web: push\n' >"$head/repos/reader.yaml"
passes "unarchiving and raising the owner team's grant"
printf 'name: reader\nteam: web\nvisibility: private\naccess:\n  platform-admins: maintain\n  web: push\n' >"$head/repos/reader.yaml"
fails "unarchiving and changing another grant" archived-is-frozen "unarchived"
fresh
rm "$head/repos/frozen.yaml"
passes "deleting the file of an archived repository"

# --- staged-team-removal
fresh
rm "$head/teams/old.yaml"
passes "deleting a team nothing uses"
fresh
rm "$head/teams/web.yaml"
fails "deleting an owner team" staged-team-removal "the owner team of app"
fresh
rm "$head/teams/web.yaml"
fails "deleting an environment reviewer" staged-team-removal "a reviewer of deploys environment prod"
fresh
rm "$head/teams/platform-admins.yaml"
fails "deleting the team that owns several repositories" staged-team-removal "the owner team of tool"
fresh
sed -i.bak 's/^team: web/team: platform-admins/' "$head/repos/app.yaml" && rm "$head/repos/app.yaml.bak"
sed -i.bak 's/reviewers: \[web\]/reviewers: [platform-admins]/' "$head/repos/deploys.yaml" && rm "$head/repos/deploys.yaml.bak"
rm "$head/teams/web.yaml"
fails "replacing the team and deleting it in one pull request" staged-team-removal "teams/web.yaml"

# --- org-setting-before-new-repository
enforcing() { printf 'billing_email: billing@example.com\nweb_commit_signoff_required: true\nmembers_can_fork_private_repositories: false\n' >"$1/org/settings.yaml"; }
new_repo() { printf 'name: fresh\nteam: web\nvisibility: private\naccess:\n  web: push\n  platform-admins: admin\n' >"$head/repos/fresh.yaml"; }
fresh; enforcing "$base"; enforcing "$head"; new_repo
passes "a new repository while the organisation keeps enforcing sign-off and no private forks"
fresh; enforcing "$base"; enforcing "$head"
sed -i.bak 's/web_commit_signoff_required: true/web_commit_signoff_required: false/' "$head/org/settings.yaml" && rm "$head/org/settings.yaml.bak"
passes "relaxing sign-off with no new repository"
fresh; enforcing "$base"; enforcing "$head"; new_repo
sed -i.bak 's/web_commit_signoff_required: true/web_commit_signoff_required: false/' "$head/org/settings.yaml" && rm "$head/org/settings.yaml.bak"
fails "relaxing sign-off and adding a repository" org-setting-before-new-repository "relaxes web_commit_signoff_required and repos/fresh.yaml is added"
fresh; enforcing "$base"; enforcing "$head"; new_repo
sed -i.bak 's/members_can_fork_private_repositories: false/members_can_fork_private_repositories: true/' "$head/org/settings.yaml" && rm "$head/org/settings.yaml.bak"
fails "allowing private forks and adding a repository" org-setting-before-new-repository "relaxes members_can_fork_private_repositories"
fresh; enforcing "$head"; new_repo
passes "a settings file added with a new repository (nothing relaxed against the base)"
fresh; printf 'billing_email: billing@example.com\n' >"$base/org/settings.yaml"
printf 'billing_email: billing@example.com\nmembers_can_fork_private_repositories: true\n' >"$head/org/settings.yaml"; new_repo
fails "a base that does not state private forking forbids it; allowing it with a new repository" org-setting-before-new-repository "relaxes members_can_fork_private_repositories"
fresh; printf 'billing_email: billing@example.com\nweb_commit_signoff_required: false\n' >"$head/org/settings.yaml"; new_repo
fails "no settings file in the base means sign-off is enforced; relaxing it with a new repository" org-setting-before-new-repository "relaxes web_commit_signoff_required"
fresh; printf 'web_commit_signoff_required: false\nmembers_can_fork_private_repositories: true\n' >"$base/org/settings.yaml"
cp "$base/org/settings.yaml" "$head/org/settings.yaml"; new_repo
passes "a new repository where the base already relaxed both"
fresh; enforcing "$base"; enforcing "$head"
sed -i.bak 's/members_can_fork_private_repositories: false/members_can_fork_private_repositories: true/' "$head/org/settings.yaml" && rm "$head/org/settings.yaml.bak"
printf 'name: fresh\nteam: web\nvisibility: public\naccess:\n  web: push\n  platform-admins: admin\n' >"$head/repos/fresh.yaml"
passes "allowing private forks with a new public repository (forking is sent to a public one anyway)"
fresh; enforcing "$base"; enforcing "$head"; new_repo
printf 'id: 123\n' >>"$head/repos/fresh.yaml"
sed -i.bak 's/web_commit_signoff_required: true/web_commit_signoff_required: false/' "$head/org/settings.yaml" && rm "$head/org/settings.yaml.bak"
passes "an adopted repository (a file with an id) with a relaxed setting: nothing is created"

# --- definition-before-use
fresh
printf 'type: text\n' >"$head/org/properties/tier.yaml"
passes "a new property nothing uses"
fresh
printf 'name: deployer\nbase: push\n' >"$head/org/repository-roles/deployer.yaml"
passes "a new role nothing uses"
fresh
printf 'properties:\n  secret_scanning: true\n' >>"$head/repos/tool.yaml"
passes "an existing property used"
fresh
printf 'type: text\n' >"$head/org/properties/tier.yaml"
printf 'properties:\n  tier: gold\n' >>"$head/repos/tool.yaml"
fails "a new property used in the same pull request" definition-before-use "Define tier in its own pull request first"
fresh
printf 'name: deployer\nbase: push\n' >"$head/org/repository-roles/deployer.yaml"
sed -i.bak 's/web: push/web: deployer/' "$head/repos/tool.yaml" && rm "$head/repos/tool.yaml.bak"
fails "a new role granted to a team in the same pull request" definition-before-use "Define deployer in its own pull request"
fresh
printf 'name: deployer\nbase: push\n' >"$head/org/repository-roles/deployer.yaml"
printf 'users:\n  someone: deployer\n' >>"$head/repos/tool.yaml"
fails "a new role granted to a user in the same pull request" definition-before-use "the repository role deployer"

# --- reviewer-team-before-use
fresh
printf 'slug: approvers\nleads: [lead]\n' >"$head/teams/approvers.yaml"
sed -i.bak 's/reviewers: \[web\]/reviewers: [web, approvers]/' "$head/repos/deploys.yaml" && rm "$head/repos/deploys.yaml.bak"
fails "a new team named as a reviewer in the same pull request" reviewer-team-before-use "Add the team in its own pull request first"
fresh
printf 'slug: approvers\nleads: [lead]\n' >"$head/teams/approvers.yaml"
passes "a new team no environment names"
fresh
sed -i.bak 's/reviewers: \[web\]/reviewers: [web, platform-admins]/' "$head/repos/deploys.yaml" && rm "$head/repos/deploys.yaml.bak"
passes "an existing team named as a new reviewer"
fresh
printf 'slug: approvers\nleads: [lead]\n' >"$base/teams/approvers.yaml"
cp "$base/teams/approvers.yaml" "$head/teams/approvers.yaml"
sed -i.bak 's/reviewers: \[web\]/reviewers: [approvers]/' "$head/repos/deploys.yaml" && rm "$head/repos/deploys.yaml.bak"
passes "a team added on the base branch, named as a reviewer in head"

# --- internal-needs-an-exception
fresh
printf 'name: shared\nteam: platform-admins\nvisibility: internal\naccess:\n  platform-admins: admin\n' >"$head/repos/shared.yaml"
fails "a repository added as internal without an exception" internal-needs-an-exception "repos/shared.yaml is added as internal"
fresh
printf 'name: shared\nteam: platform-admins\nvisibility: internal\nexception: Shared tooling every member reads\naccess:\n  platform-admins: admin\n' >"$head/repos/shared.yaml"
passes "a repository added as internal with an exception"
fresh
printf 'name: shared\nteam: platform-admins\nvisibility: internal\nexception: "  "\naccess:\n  platform-admins: admin\n' >"$head/repos/shared.yaml"
fails "an internal repository whose exception is blank" internal-needs-an-exception "repos/shared.yaml"
fresh
sed -i.bak 's/^visibility: private/visibility: internal/' "$head/repos/tool.yaml" && rm "$head/repos/tool.yaml.bak"
fails "a repository changed to internal without an exception" internal-needs-an-exception "changed from private to internal"
fresh
sed -i.bak 's/^visibility: private/visibility: internal/' "$head/repos/tool.yaml" && rm "$head/repos/tool.yaml.bak"
printf 'exception: Shared tooling\n' >>"$head/repos/tool.yaml"
passes "a repository changed to internal with an exception"
fresh
sed -i.bak 's/^visibility: private/visibility: internal/' "$base/repos/tool.yaml" "$head/repos/tool.yaml" && rm "$base/repos/tool.yaml.bak" "$head/repos/tool.yaml.bak"
passes "a repository that was already internal is not judged again"
fresh
printf 'name: shared\nteam: platform-admins\nvisibility: private\naccess:\n  platform-admins: admin\n' >"$head/repos/shared.yaml"
passes "a repository added as private"

# --- debt-only-shrinks (policy data directories, given as a pair)
debt() { # name, base ignores entries (rule|subject lines), head ignores entries, base legacy repositories, head legacy repositories
  mkdir -p "$tmp/$n/base-data" "$tmp/$n/head-data"
  local side entries repos
  for side in base head; do
    if [ "$side" = base ]; then entries="$1"; repos="$3"; else entries="$2"; repos="$4"; fi
    {
      echo "ignores:"; echo "  access:"
      while IFS='|' read -r rule subject; do [ -n "$rule" ] && printf '    - rule: %s\n      subject: %s\n' "$rule" "$subject"; done <<<"$entries"
      [ -z "$entries" ] && echo "    []"
    } >"$tmp/$n/$side-data/ignores.yaml"
    {
      echo "legacy:"; echo "  repositories:"
      for r in $repos; do echo "    - $r"; done
      [ -z "$repos" ] && echo "    []"
      echo "  teams: []"
    } >"$tmp/$n/$side-data/legacy.yaml"
  done
}
run_debt() { "$root/scripts/check-change.py" "$base" "$head" --base-policy-data "$tmp/$n/base-data" --head-policy-data "$tmp/$n/head-data" 2>&1; }
debt_passes() { # name
  local out code=0
  out="$(run_debt)" || code=$?
  if [ "$code" -ne 0 ]; then echo "check-change test failed: $1 should pass (exit $code): $out"; status=1; fi
}
debt_fails() { # name, text the finding must contain
  local out code=0
  out="$(run_debt)" || code=$?
  if [ "$code" -ne 1 ]; then echo "check-change test failed: $1 should exit 1, got $code: $out"; status=1; return; fi
  case "$out" in *"FAIL debt-only-shrinks: "*"$2"*) ;; *) echo "check-change test failed: $1: no 'debt-only-shrinks' finding with '$2' in: $out"; status=1 ;; esac
}
fresh
debt $'member-has-no-direct-grants|a on b has push\nmember-has-no-direct-grants|c on d has pull' $'member-has-no-direct-grants|a on b has push' "bastion legacy-tool" "bastion"
debt_passes "debt that shrinks"
fresh
debt $'member-has-no-direct-grants|a on b has push' $'member-has-no-direct-grants|a on b has push' "bastion" "bastion"
debt_passes "debt that stays the same"
fresh
debt $'member-has-no-direct-grants|a on b has push' $'member-has-no-direct-grants|a on b has push\nmember-is-identified|e is missing email' "bastion" "bastion"
debt_fails "an ignore added" "an ignore for member-is-identified: e is missing email"
fresh
debt $'member-has-no-direct-grants|a on b has push' $'member-has-no-direct-grants|a on b has admin' "bastion" "bastion"
debt_fails "an ignore replaced by a higher permission" "a on b has admin"
fresh
debt "" "" "bastion" $'bastion\nstyle-guide'
debt_fails "a legacy repository added" "the repository name style-guide"
fresh
debt "" "" "bastion" "bastion"
printf '  teams:\n    - old-team\n' >>"$tmp/$n/head-data/legacy.yaml"
sed -i.bak 's/^  teams: \[\]$//' "$tmp/$n/head-data/legacy.yaml" && rm "$tmp/$n/head-data/legacy.yaml.bak"
debt_fails "a legacy team added" "the team name old-team"
fresh
mkdir "$tmp/$n/base-data" "$tmp/$n/head-data"
debt_passes "policy data directories that hold no files"
fresh
debt $'member-has-no-direct-grants|a on b has push' "" "bastion" ""
sed -i.bak 's/^    \[\]$//' "$tmp/$n/head-data/ignores.yaml" && rm "$tmp/$n/head-data/ignores.yaml.bak"
debt_passes "all of the debt removed"
fresh
code=0
"$root/scripts/check-change.py" "$base" "$head" --base-policy-data "$tmp/$n" >/dev/null 2>&1 || code=$?
[ "$code" -eq 2 ] || { echo "check-change test failed: one policy data directory should exit 2, got $code"; status=1; }
code=0
"$root/scripts/check-change.py" "$base" "$head" --base-policy-data "$tmp/$n" --head-policy-data "$tmp/missing" >/dev/null 2>&1 || code=$?
[ "$code" -eq 2 ] || { echo "check-change test failed: a missing policy data directory should exit 2, got $code"; status=1; }

# --- group-change-alone
synced() { # file, group ids...: a team linked to team synchronization groups
  local file="$1"
  shift
  printf 'slug: qa\nleads: [lead]\nteam_sync_groups:\n' >"$file"
  for id in "$@"; do printf '  - {id: "%s", name: Group %s, description: ""}\n' "$id" "$id" >>"$file"; done
}
fresh
synced "$base/teams/qa.yaml" g1
synced "$head/teams/qa.yaml" g1 g2
passes "a synced team's groups change alone"
printf 'name: tool\nteam: platform-admins\nvisibility: private\ndescription: another\naccess:\n  platform-admins: admin\n  web: push\n' >"$head/repos/tool.yaml"
fails "a synced team's groups change with a repository" group-change-alone "teams/qa.yaml changes its identity provider groups, and the pull request also changes repos/tool.yaml"
fresh
synced "$base/teams/qa.yaml" g1
printf 'slug: qa\nleads: [lead]\n' >"$head/teams/qa.yaml"
passes "a synced team's groups removed alone (its members come from member files again)"
printf 'slug: qa\nleads: [other]\n' >"$head/teams/qa.yaml"
fails "a synced team's groups removed with another change to the team" group-change-alone "teams/qa.yaml (leads)"
fresh
synced "$base/teams/qa.yaml" g1
synced "$head/teams/qa.yaml" g1
synced "$head/teams/ops.yaml" g9
printf 'name: tool\nteam: platform-admins\nvisibility: private\ndescription: another\naccess:\n  platform-admins: admin\n  web: push\n' >"$head/repos/tool.yaml"
passes "a new synced team, and a synced team whose groups stay, with other changes"
fresh
printf 'slug: qa\nleads: [lead]\n' >"$base/teams/qa.yaml"
synced "$head/teams/qa.yaml" g1
printf 'name: tool\nteam: platform-admins\nvisibility: private\ndescription: another\naccess:\n  platform-admins: admin\n  web: push\n' >"$head/repos/tool.yaml"
passes "groups added to a team that had none, with other changes"
fresh
printf 'slug: web-devs\nidp_group: Web Developers\n' >"$base/teams/web-devs.yaml"
printf 'slug: web-devs\nidp_group: Web Engineers\n' >"$head/teams/web-devs.yaml"
passes "an EMU team's idp_group changes alone"
rm "$head/teams/old.yaml"
fails "an EMU team's idp_group changes with a team removal" group-change-alone "also changes teams/old.yaml"
# Member files, external collaborators and the organisation files count as other changes too.
member() { # file, login, teams...: a member file naming its teams
  local file="$1" login="$2"
  shift 2
  mkdir -p "$(dirname "$file")"
  printf 'login: %s\nrole: member\n' "$login" >"$file"
  [ "$#" -eq 0 ] || printf 'teams:\n' >>"$file"
  for t in "$@"; do printf '  %s: member\n' "$t" >>"$file"; done
}
fresh
synced "$base/teams/qa.yaml" g1
synced "$head/teams/qa.yaml" g2
member "$base/members/example-dev.yaml" example-dev web
member "$head/members/example-dev.yaml" example-dev web
passes "a synced team's groups change alone, member files unchanged"
member "$head/members/newbie.yaml" newbie web
fails "a synced team's groups change with a new member file" group-change-alone "also changes members/newbie.yaml"
fresh
synced "$base/teams/qa.yaml" g1
synced "$head/teams/qa.yaml" g2
member "$base/members/example-dev.yaml" example-dev web
member "$head/members/example-dev.yaml" example-dev web qa
fails "a synced team's groups change, and a member file names the team (it keeps groups)" group-change-alone "also changes members/example-dev.yaml"
fresh
synced "$base/teams/qa.yaml" g1
synced "$head/teams/qa.yaml" g2
mkdir -p "$head/externals"
printf 'login: example-vendor\ncompany: Example\n' >"$head/externals/example-vendor.yaml"
fails "a synced team's groups change with an external collaborator" group-change-alone "also changes externals/example-vendor.yaml"
fresh
synced "$base/teams/qa.yaml" g1
synced "$head/teams/qa.yaml" g2
printf 'organization:\n  membership: files\n  team_sync: true\n' >"$base/org/organization.yaml"
printf 'organization:\n  membership: files\n  team_sync: true\n  secret_protection: true\n' >"$head/org/organization.yaml"
fails "a synced team's groups change with organization.yaml" group-change-alone "also changes org/organization.yaml"
# Back to the member files: the team's people name it in their files, in the same pull request, and nothing else changes there.
fresh
synced "$base/teams/qa.yaml" g1
printf 'slug: qa\nleads: [lead]\n' >"$head/teams/qa.yaml"
member "$base/members/example-dev.yaml" example-dev web
member "$head/members/example-dev.yaml" example-dev web qa
member "$base/members/example-qa.yaml" example-qa
member "$head/members/example-qa.yaml" example-qa qa
passes "a synced team's groups removed, its people's member files name it"
printf 'login: example-dev\nrole: admin\nteams:\n  web: member\n  qa: member\n' >"$head/members/example-dev.yaml"
fails "a synced team's groups removed, and a member file changes more than its teams" group-change-alone "also changes members/example-dev.yaml"
member "$head/members/example-dev.yaml" example-dev qa
fails "a synced team's groups removed, and a member file leaves another team" group-change-alone "also changes members/example-dev.yaml"
member "$head/members/example-dev.yaml" example-dev web qa
member "$head/members/newbie.yaml" newbie qa
fails "a synced team's groups removed, with a new member file" group-change-alone "also changes members/newbie.yaml"

# --- exit codes
fresh
code=0
"$root/scripts/check-change.py" "$base" >/dev/null 2>&1 || code=$?
[ "$code" -eq 2 ] || { echo "check-change test failed: one argument should exit 2, got $code"; status=1; }
code=0
"$root/scripts/check-change.py" "$base" "$tmp/missing" >/dev/null 2>&1 || code=$?
[ "$code" -eq 2 ] || { echo "check-change test failed: a missing directory should exit 2, got $code"; status=1; }
printf 'name: [unterminated\n' >"$head/repos/broken.yaml"
code=0
run >/dev/null || code=$?
[ "$code" -eq 2 ] || { echo "check-change test failed: unreadable YAML should exit 2, got $code"; status=1; }
rm "$head/repos/broken.yaml"
code=0
"$root/scripts/check-change.py" "$tmp/$n/nothing-base" "$tmp/$n/nothing-head" >/dev/null 2>&1 || code=$?
[ "$code" -eq 2 ] || { echo "check-change test failed: directories that do not exist should exit 2, got $code"; status=1; }
mkdir "$tmp/empty-a" "$tmp/empty-b"
code=0
"$root/scripts/check-change.py" "$tmp/empty-a" "$tmp/empty-b" >/dev/null 2>&1 || code=$?
[ "$code" -eq 0 ] || { echo "check-change test failed: two empty trees should pass, got $code"; status=1; }

if [ "$status" -eq 0 ]; then echo "check-change: each check passes a clean change and fails the one it guards against, and the exit codes hold"; fi
exit "$status"
