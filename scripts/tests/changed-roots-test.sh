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
run() { # event [base]: the three lines, joined by spaces
  (cd "$repo" && SYNCED_COMMIT="$tmp/synced" "$root/scripts/changed-roots.sh" example-org/example-repo "$@" | paste -sd' ' -)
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

if [ "$status" -eq 0 ]; then echo "changed-roots: a root plans when a file it reads changed"; fi
exit "$status"
