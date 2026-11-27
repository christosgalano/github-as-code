#!/usr/bin/env bash
# Tests scripts/synced-commit.sh against a stub `gh`, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/jobs"

# The stub answers the run list from $tmp/runs (one "<id> <sha> [event]" per line, newest first; the event defaults to push) and each run's jobs from
# $tmp/jobs/<id>.json, applying --jq with jq as gh does.
cat >"$tmp/bin/gh" <<STUB
#!/usr/bin/env bash
path="\$2"; filter="\$4"
case "\$path" in
  */workflows/terraform.yml/runs*)
    jq -R 'split(" ") | {id: (.[0] | tonumber), head_sha: .[1], event: (.[2] // "push"), display_title: (.[3:] | join(" "))}' "$tmp/runs" | jq -s '{workflow_runs: .}' | jq -r "\$filter" ;;
  */runs/*/jobs*)
    id="\${path#*/runs/}"; id="\${id%%/*}"
    jq -r "\$filter" "$tmp/jobs/\${id}.json" ;;
esac
STUB
chmod +x "$tmp/bin/gh"

ROOT=org
jobs() { # id, plan conclusion, apply conclusion (empty: the job is not in the run), for $ROOT
  local list="[]"
  [ -z "$2" ] || list="$(jq -c --arg c "$2" --arg n "plan (${ROOT})" '. + [{name: $n, conclusion: $c}]' <<<"$list")"
  [ -z "$3" ] || list="$(jq -c --arg c "$3" --arg n "apply (${ROOT})" '. + [{name: $n, conclusion: $c}]' <<<"$list")"
  jq -n --argjson j "$list" '{jobs: ([{name: "checks", conclusion: "success"}] + $j)}' >"$tmp/jobs/$1.json"
}
run() { PATH="$tmp/bin:$PATH" "$root/scripts/synced-commit.sh" example-org/example-repo "${1:-$ROOT}"; }

status=0
check() { # name, expected, actual
  if [ "$2" != "$3" ]; then echo "synced-commit test failed: $1 (wanted '$2', got '$3')"; status=1; fi
}

: >"$tmp/runs"
check "no runs: nothing, so org is planned" "" "$(run)"

printf '3 ccc\n2 bbb\n1 aaa\n' >"$tmp/runs"
jobs 3 "" ""                # org was not part of the newest run
jobs 2 "success" "failure"  # planned, but the apply was rejected or failed: not in sync
jobs 1 "success" "success"
check "the newest run that applied org" "aaa" "$(run)"

jobs 2 "success" "skipped"
check "a plan with no changes counts as in sync" "bbb" "$(run)"

jobs 2 "success" "cancelled"
jobs 1 "failure" ""
check "a cancelled apply or a failed plan never counts" "" "$(run)"

printf '7 ggg workflow_dispatch Terraform drift (read-only)\n6 fff schedule\n5 eee workflow_dispatch\n4 ddd pull_request\n' >"$tmp/runs"
jobs 5 "success" "success"
jobs 4 "success" "success"
check "a deployment started by hand counts, excluding scheduled and manual drift" "eee" "$(run)"
printf '4 ddd pull_request\n' >"$tmp/runs"
check "a pull request run never counts" "" "$(run)"

# Each root reads its own jobs: a run where org applied says nothing about identity, and a run where identity had nothing to
# plan (its apply skipped) counts for identity.
printf '7 ggg\n6 fff\n' >"$tmp/runs"
ROOT=org jobs 7 "success" "success"
ROOT=identity jobs 6 "success" "skipped"
check "org's jobs do not count for identity" "fff" "$(run identity)"
check "identity's jobs do not count for org" "ggg" "$(run org)"
check "an unknown root is refused" "" "$(run nope 2>/dev/null || true)"

if [ "$status" -eq 0 ]; then echo "synced-commit: the newest commit a root applied on, or nothing"; fi
exit "$status"
