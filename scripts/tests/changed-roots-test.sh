#!/usr/bin/env bash
# Tests scripts/changed-roots.sh in a throwaway git repository, with a stub synced-commit, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# The stub prints the commit named by SYNCED_<ROOT> (empty: no commit known).
cat >"$tmp/synced" <<'STUB'
#!/usr/bin/env bash
var="SYNCED_$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')"
printf '%s\n' "${!var:-}"
STUB
chmod +x "$tmp/synced"

repo="$tmp/repo"
git init -q "$repo"
g() { git -C "$repo" -c user.name=t -c user.email=t@example.com "$@"; }
commit() { # path: change it and commit; prints the new commit
  mkdir -p "$repo/$(dirname "$1")"; echo "$RANDOM" >>"$repo/$1"; g add -A; g commit -q -m "$1"; g rev-parse HEAD
}
put() { # path, line: append the line to the file and commit; prints the new commit
  mkdir -p "$repo/$(dirname "$1")"; printf '%s\n' "$2" >>"$repo/$1"; g add -A; g commit -q -m "$1"; g rev-parse HEAD
}
sync_all() { export SYNCED_IDENTITY="$1" SYNCED_REPOS="$1" SYNCED_ORG="$1"; }

status=0
# A run on main unless a case says otherwise (GITHUB_REF, as Actions sets it).
export GITHUB_REF=refs/heads/main
all() { # event [base]: every line, joined by spaces
  (cd "$repo" && SYNCED_COMMIT="$tmp/synced" "$root/scripts/changed-roots.sh" example-org/example-repo "$@" | paste -sd' ' -)
}
run() { # event [base]: the three roots' lines, joined by spaces
  (cd "$repo" && SYNCED_COMMIT="$tmp/synced" "$root/scripts/changed-roots.sh" example-org/example-repo "$@" |
    grep -E '^(identity|repos|org)=' | paste -sd' ' -)
}
check() { # name, expected, actual
  if [ "$2" != "$3" ]; then echo "changed-roots test failed: $1 (wanted '$2', got '$3')"; status=1; fi
}

base="$(commit README.md)"

commit docs/design/pipeline.md >/dev/null
check "a pull request that changes docs only plans nothing" "identity=false repos=false org=false" "$(run pull_request "$base")"

commit config/org/settings.yaml >/dev/null
check "an org setting plans no preview" "identity=false repos=false org=false" "$(run pull_request "$base")"
export SYNCED_IDENTITY="$base" SYNCED_REPOS="$base" SYNCED_ORG="$base"
check "on main, an org setting plans org only" "identity=false repos=false org=true" "$(run push)"

base2="$(g rev-parse HEAD)"
export SYNCED_IDENTITY="$base2" SYNCED_REPOS="$base2" SYNCED_ORG="$base2"
commit config/repos/app.yaml >/dev/null
check "a repository file plans identity and repos, not org" "identity=true repos=true org=false" "$(run push)"
check "the same on a pull request" "identity=true repos=true org=false" "$(run pull_request "$base2")"
put config/repos/app.yaml "actions: true" >/dev/null
check "a repository that turns Actions on plans org" "identity=true repos=true org=true" "$(run push)"
sync_all "$(g rev-parse HEAD)"
put config/repos/app.yaml "team: platform" >/dev/null
check "a change to a repository that runs Actions, not to actions, plans no org" "identity=true repos=true org=false" "$(run push)"
put config/repos/new.yaml "actions: true  # runs the scan" >/dev/null
check "a new repository with Actions plans org" "identity=true repos=true org=true" "$(run push)"
sync_all "$(g rev-parse HEAD)"
put config/repos/quiet.yaml "actions: false" >/dev/null
check "a new repository without Actions plans no org" "identity=true repos=true org=false" "$(run push)"
sed -i.bak 's/^actions: true$/actions: false/' "$repo/config/repos/app.yaml" && rm "$repo/config/repos/app.yaml.bak"
g add -A && g commit -q -m off
check "a repository that turns Actions off plans org" "identity=true repos=true org=true" "$(run push)"
sync_all "$(g rev-parse HEAD)"
g rm -q config/repos/new.yaml && g commit -q -m remove
check "removing a repository with Actions plans org" "identity=true repos=true org=true" "$(run push)"
sync_all "$(g rev-parse HEAD)"
commit config/teams/web.yaml >/dev/null
commit policy/github/access/access.rego >/dev/null
commit schemas/repo.schema.json >/dev/null
commit terraform/modules/config/main.tf >/dev/null
commit .github/workflows/daily-check.yml >/dev/null
commit .github/actions/terraform-trivy/scan.sh >/dev/null
check "a team, the policy, schemas, the shared module, another workflow or action plan no org" \
  "identity=true repos=true org=false" "$(run push)"
commit policy/github/plan/org/org.rego >/dev/null
check "org's plan gate plans org" "identity=true repos=true org=true" "$(run push)"
sync_all "$(g rev-parse HEAD)"
commit .github/actions/terraform-plan/plan.sh >/dev/null
check "an action the org jobs use plans org" "identity=true repos=true org=true" "$(run push)"
sync_all "$(g rev-parse HEAD)"
commit .terraform-version >/dev/null
check "the Terraform version plans every root" "identity=true repos=true org=true" "$(run push)"

base3="$(g rev-parse HEAD)"
export SYNCED_IDENTITY="$base3" SYNCED_REPOS="$base3" SYNCED_ORG="$base3"
commit terraform/repos/main.tf >/dev/null
check "the repos root plans repos only" "identity=false repos=true org=false" "$(run push)"
commit terraform/identity/main.tf >/dev/null
check "the identity root plans repos too" "identity=true repos=true org=false" "$(run push)"

base4="$(g rev-parse HEAD)"
export SYNCED_IDENTITY="$base4" SYNCED_REPOS="$base4" SYNCED_ORG="$base4"
commit scripts/active-members.sh >/dev/null
check "a shared script plans identity and repos, not org" "identity=true repos=true org=false" "$(run push)"
commit .github/workflows/terraform.yml >/dev/null
check "the workflow plans every root" "identity=true repos=true org=true" "$(run push)"
sync_all "$(g rev-parse HEAD)"
commit config/org/organization.yaml >/dev/null
check "how people join (org/organization.yaml), which identity and repos read, plans them" "identity=true repos=true org=true" "$(run push)"

base5="$(g rev-parse HEAD)"
export SYNCED_IDENTITY="$base5" SYNCED_REPOS="$base5" SYNCED_ORG="$base5"
check "nothing changed since each root synced: nothing" "identity=false repos=false org=false" "$(run push)"
check "a run by hand plans identity and repos" "identity=true repos=true org=false" "$(run workflow_dispatch)"

export SYNCED_IDENTITY="" SYNCED_REPOS="$base5" SYNCED_ORG="0000000000000000000000000000000000000000"
check "no known commit, or an unknown one, plans the root" "identity=true repos=true org=true" "$(run push)"

check "a pull request without its base is refused" "" "$(run pull_request 2>/dev/null || true)"
check "the nightly drift check plans identity and repos, never org" "identity=true repos=true org=false" "$(run schedule)"
check "an unknown event is refused" "" "$(run release 2>/dev/null || true)"

check "manual drift leaves org alone" "identity=true repos=true org=false" "$(DRIFT_ONLY=true run workflow_dispatch)"

# The App identity plans with: read-only with member files, elevated with membership: identity-provider, whose groups only an
# App with Members write reads. Held back where the elevated App is not reached: a pull request, a drift run, another branch.
files_mode="identity=true repos=true org=false identity-app=read-only identity-held=false"
check "member files: identity plans with the read-only App, on a pull request" "$files_mode" "$(all pull_request "$base4")"
check "member files: and at night" "$files_mode" "$(all schedule)"
emu_base="$(g rev-parse HEAD)"
sync_all "$emu_base"
printf 'organization:\n  membership: identity-provider  # Enterprise Managed Users\n' >"$repo/config/org/organization.yaml"
g add -A && g commit -q -m identity-provider
emu_head="$(commit config/teams/web.yaml)"
check "identity-provider: on main identity plans with the elevated App" \
  "identity=true repos=true org=true identity-app=elevated identity-held=false" "$(all push)"
check "identity-provider: a run by hand on main too" \
  "identity=true repos=true org=true identity-app=elevated identity-held=false" "$(all workflow_dispatch)"
check "identity-provider: a pull request holds identity back and still plans repos" \
  "identity=false repos=true org=false identity-app=elevated identity-held=true" "$(all pull_request "$emu_base")"
check "identity-provider: the nightly drift check holds identity back" \
  "identity=false repos=true org=false identity-app=elevated identity-held=true" "$(all schedule)"
check "identity-provider: a drift run by hand too" \
  "identity=false repos=true org=false identity-app=elevated identity-held=true" "$(DRIFT_ONLY=true all workflow_dispatch)"
check "identity-provider: a standard run by hand on another branch too" \
  "identity=false repos=true org=true identity-app=elevated identity-held=true" "$(GITHUB_REF=refs/heads/topic all workflow_dispatch)"
sync_all "$emu_head"
commit docs/design/pipeline.md >/dev/null
check "identity-provider: a pull request that plans nothing holds nothing back" \
  "identity=false repos=false org=false identity-app=elevated identity-held=false" "$(all pull_request "$emu_head")"
check "identity-provider: nothing to plan on main" \
  "identity=false repos=false org=false identity-app=elevated identity-held=false" "$(all push)"
printf 'organization:\n  membership: "identity-provider"\n' >"$repo/config/org/organization.yaml"
g add -A && g commit -q -m quoted
check "identity-provider, quoted" "identity-app=elevated" "$(all push | grep -oE 'identity-app=[a-z-]+')"
printf 'organization:\n  membership: files\n' >"$repo/config/org/organization.yaml"
g add -A && g commit -q -m files
check "leaving identity-provider: the pull request holds identity back, as the base still reads the links" \
  "identity=false repos=true org=false identity-app=elevated identity-held=true" "$(all pull_request "$emu_head")"
check "leaving identity-provider: on main the elevated App plans it, from the base it synced at" \
  "identity=true repos=true org=true identity-app=elevated identity-held=false" "$(all push)"
sync_all "$(g rev-parse HEAD)"
commit config/teams/web.yaml >/dev/null
check "member files again, once identity synced after the change" \
  "identity=true repos=true org=false identity-app=read-only identity-held=false" "$(all push)"

# Team synchronization: GitHub requires Members write to read a team's group mappings too, so team_sync: true is planned like
# identity-provider, and so is the change that turns it off.
sync_base="$(g rev-parse HEAD)"
sync_all "$sync_base"
printf 'organization:\n  membership: files\n  team_sync: false\n' >"$repo/config/org/organization.yaml"
g add -A && g commit -q -m sync-off
check "team_sync: false plans with the read-only App" "identity-app=read-only" "$(all push | grep -oE 'identity-app=[a-z-]+')"
sync_all "$(g rev-parse HEAD)"
printf 'organization:\n  membership: files\n  team_sync: true  # Entra ID\n' >"$repo/config/org/organization.yaml"
g add -A && g commit -q -m team-sync
sync_head="$(commit config/teams/web.yaml)"
check "team_sync: on main identity plans with the elevated App" \
  "identity=true repos=true org=true identity-app=elevated identity-held=false" "$(all push)"
check "team_sync: a pull request holds identity back and still plans repos" \
  "identity=false repos=true org=false identity-app=elevated identity-held=true" "$(all pull_request "$sync_base")"
check "team_sync: the nightly drift check holds identity back" \
  "identity=false repos=true org=false identity-app=elevated identity-held=true" "$(all schedule)"
sync_all "$sync_head"
printf 'organization:\n  membership: files\n  team_sync: false\n' >"$repo/config/org/organization.yaml"
g add -A && g commit -q -m sync-off-again
check "leaving team_sync: the pull request holds identity back, as the base still reads the mappings" \
  "identity=false repos=true org=false identity-app=elevated identity-held=true" "$(all pull_request "$sync_head")"
check "leaving team_sync: on main the elevated App plans it" \
  "identity=true repos=true org=true identity-app=elevated identity-held=false" "$(all push)"
# The change that left team_sync is merged, but its identity apply failed or still waits: identity's synced commit still says
# team_sync: true, and its state still holds links. Later pull requests, nightly and drift runs hold identity back.
sync_off="$(g rev-parse HEAD)"
after_off="$(commit config/teams/web.yaml)"
check "left team_sync, not applied: a later pull request holds identity back" \
  "identity=false repos=true org=false identity-app=elevated identity-held=true" "$(all pull_request "$sync_off")"
check "left team_sync, not applied: the nightly drift check holds identity back" \
  "identity=false repos=true org=false identity-app=elevated identity-held=true" "$(all schedule)"
check "left team_sync, not applied: a drift run by hand too" \
  "identity=false repos=true org=false identity-app=elevated identity-held=true" "$(DRIFT_ONLY=true all workflow_dispatch)"
sync_all "$after_off"
check "left team_sync and applied: a pull request plans identity with the read-only App" \
  "identity=true repos=true org=false identity-app=read-only identity-held=false" "$(all pull_request "$sync_off")"
check "left team_sync and applied: and at night" \
  "identity=true repos=true org=false identity-app=read-only identity-held=false" "$(all schedule)"

# org/organization.yaml is read by scripts/org-mode.sh: another indentation is read; a form it cannot read stops the run rather
# than plan with the read-only App.
printf 'organization:\n    membership: identity-provider\n' >"$repo/config/org/organization.yaml"
g add -A && g commit -q -m four-spaces
check "identity-provider, indented by four" "identity-app=elevated" "$(all push | grep -oE 'identity-app=[a-z-]+')"
flow="$(put config/org/organization.yaml 'other: {membership: identity-provider}')"
printf 'organization: {membership: identity-provider}\n' >"$repo/config/org/organization.yaml"
g add -A && g commit -q -m flow
for event in push pull_request schedule; do
  code=0
  out="$(cd "$repo" && SYNCED_COMMIT="$tmp/synced" "$root/scripts/changed-roots.sh" example-org/example-repo "$event" "$flow" 2>&1)" ||
    code=$?
  check "organization.yaml in flow style stops a ${event} run (exit 2)" "2" "$code"
  case "$out" in *"cannot read config/org/organization.yaml"*) ;; *) check "a ${event} run names the file it cannot read" "a message" "$out" ;; esac
done

if [ "$status" -eq 0 ]; then echo "changed-roots: a root plans when a file it reads changed"; fi
exit "$status"
