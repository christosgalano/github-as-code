#!/usr/bin/env bash
# Tests scripts/latest-artifact.sh against a stub `gh`, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/artifacts"

# The stub answers the run list from $tmp/runs.json (newest first), each run's artifacts from $tmp/artifacts/<id>.json (missing:
# none), applying --jq as gh does; `gh run download <id> --name <n>` writes <dir>/<n>.out naming the run.
cat >"$tmp/bin/gh" <<STUB
#!/usr/bin/env bash
if [ "\$1" = run ] && [ "\$2" = download ]; then
  dir=""; name=""
  for ((i = 1; i <= \$#; i++)); do
    j=\$((i + 1)); [ "\${!i}" = --dir ] && dir="\${!j}"; [ "\${!i}" = --name ] && name="\${!j}"
  done
  mkdir -p "\$dir"; echo "\$name of run \$3" >"\$dir/\$name.out"; exit 0
fi
path="\$2"; filter="\$4"
case "\$path" in
  */workflows/terraform.yml/runs*) jq -r "\$filter" "$tmp/runs.json" ;;
  */runs/*/artifacts) id="\${path#*/runs/}"; id="\${id%%/*}"
    if [ -f "$tmp/artifacts/\$id.json" ]; then jq -r "\$filter" "$tmp/artifacts/\$id.json"; else echo '{"artifacts": []}' | jq -r "\$filter"; fi ;;
esac
STUB
chmod +x "$tmp/bin/gh"

now="$(jq -n '"2026-11-28T05:17:00Z" | fromdateiso8601')"
run() { # artifact, hours
  rm -rf "$tmp/out"
  PATH="$tmp/bin:$PATH" NOW="$now" "$root/scripts/latest-artifact.sh" example-org/example-repo main "$1" "$tmp/out" "$2"
}
status=0
check() { # name, expected, actual
  if [ "$2" != "$3" ]; then echo "latest-artifact test failed: $1 (wanted '$2', got '$3')"; status=1; fi
}

cat >"$tmp/runs.json" <<'JSON'
{"workflow_runs": [
  {"id": 40, "event": "pull_request", "created_at": "2026-11-28T05:10:00Z"},
  {"id": 30, "event": "workflow_dispatch", "created_at": "2026-11-28T05:00:00Z"},
  {"id": 20, "event": "schedule", "created_at": "2026-11-28T04:47:00Z"},
  {"id": 10, "event": "schedule", "created_at": "2026-11-27T04:47:00Z"}]}
JSON
echo '{"artifacts": [{"id": 1, "name": "drift-report", "expired": false}]}' >"$tmp/artifacts/20.json"
# A pull request's run (a fork's branch can share the name) can upload an artifact of the same name: it never counts.
echo '{"artifacts": [{"id": 9, "name": "drift-report", "expired": false}]}' >"$tmp/artifacts/40.json"
echo '{"artifacts": [{"id": 2, "name": "drift-report", "expired": false}, {"id": 4, "name": "effective-rules", "expired": false}]}' \
  >"$tmp/artifacts/10.json"

check "the newest run with the artifact, skipping one without" "20" "$(run drift-report 20)"
check "it is downloaded" "drift-report of run 20" "$(cat "$tmp/out/drift-report.out")"
check "a run outside the window does not count" "" "$(run effective-rules 20)"
check "the night before, 24.5 hours ago, is within the daily check's 26 hours" "10" "$(run effective-rules 26)"
check "and not within 24" "" "$(run effective-rules 24)"
check "within a longer window it does" "10" "$(run effective-rules 840)"
echo '{"artifacts": [{"id": 3, "name": "effective-rules", "expired": false}]}' >"$tmp/artifacts/30.json"
check "the newest run that kept it" "30" "$(run effective-rules 840)"
check "the run to skip (the caller's own) is skipped" "10" "$(EXCLUDE_RUN=30 run effective-rules 840)"

echo '{"artifacts": [{"id": 1, "name": "drift-report", "expired": true}]}' >"$tmp/artifacts/20.json"
check "an expired artifact does not count" "" "$(run drift-report 20)"

echo '{"workflow_runs": []}' >"$tmp/runs.json"
check "no run: nothing" "" "$(run drift-report 20)"

code=0
PATH="$tmp/bin:$PATH" "$root/scripts/latest-artifact.sh" example-org/example-repo main x "$tmp/out" soon >/dev/null 2>&1 || code=$?
check "hours that are not a number are refused" "2" "$code"

if [ "$status" -eq 0 ]; then echo "latest-artifact: the newest run's artifact within the window, or nothing"; fi
exit "$status"
