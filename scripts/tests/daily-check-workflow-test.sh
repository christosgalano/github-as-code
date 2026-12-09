#!/usr/bin/env bash
# Tests .github/workflows/daily-check.yml for what keeps it read-only but for its one issue:
#   - no permission at the workflow level; the check job reads only (contents, and actions for the drift job's reports)
#   - only the issue job writes, and only issues
#   - the drift report and the hygiene report of the night are fetched before the report step, into the places it reads them from,
#     from the last 26 hours
#   - it runs when terraform.yml completes on main (a late drift run is still read), only for a scheduled or manual run and with
#     the drift run on, with a daily schedule after the drift run's as a fallback and Run workflow; the triggering run's data
#     never reaches a step
#   - the weekly stale-repositories workflow is gone: its list is a section of the same issue
# Usage: scripts/tests/daily-check-workflow-test.sh [daily-check workflow]   (default .github/workflows/daily-check.yml)
# Needs conftest (it reads the YAML) and jq.
# shellcheck disable=SC2016 # the single-quoted strings are jq filters
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
daily="$(conftest parse "${1:-$root/.github/workflows/daily-check.yml}" | jq -c '.')"
status=0
check() { # workflow JSON, description, jq filter that must be true
  if ! jq -e "$3" <<<"$1" >/dev/null; then echo "issue workflow test failed: $2"; status=1; fi
}

check "$daily" "no permission at the workflow level" '.permissions == {}'
check "$daily" "it runs when terraform.yml completes on main, and on a schedule and by hand" '
  (.on // .true) as $on | $on.workflow_run == {"workflows": ["terraform"], "types": ["completed"], "branches": ["main"]} and
  ($on.schedule | length == 1) and ($on | has("workflow_dispatch"))'
check "$daily" "the fallback schedule runs after the drift run's" '
  ((.on // .true).schedule[0].cron | split(" ") | (.[1] | tonumber) * 60 + (.[0] | tonumber)) > (4 * 60 + 47)'
check "$daily" "after terraform.yml, only its scheduled or manual runs, with the drift run on" '
  .jobs.check.if | contains("github.event_name != '"'"'workflow_run'"'"'") and
    contains("github.event.workflow_run.event == '"'"'schedule'"'"'") and
    contains("github.event.workflow_run.event == '"'"'workflow_dispatch'"'"'") and contains("vars.TF_DRIFT_ENABLED == '"'"'true'"'"'") and
    (contains("pull_request") | not)'
check "$daily" "nothing of the triggering run reaches a step" '[.jobs[].steps[] | tostring | select(contains("workflow_run"))] | length == 0'
check "$daily" "the reports are read from the last 26 hours" '
  [.jobs.check.steps[] | .run // "" | select(test("latest-artifact.sh")) | scan("latest-artifact.sh [^\n]* ([0-9]+)[)]") | .[0]] | unique == ["26"]'
check "$daily" "the check job only reads" '.jobs.check.permissions == {"actions": "read", "contents": "read"}'
check "$daily" "only the issue job writes, and only issues" '
  [.jobs[] | .permissions // {} | to_entries[] | select(.value == "write") | .key] == ["issues"] and
  .jobs.issue.permissions == {"contents": "read", "issues": "write"}'
check "$daily" "no App, no cloud sign-in, no environment, no secret" '
  ([.jobs[] | has("environment")] | any | not) and
  ([.jobs[].steps[] | .uses // "" | select(test("cloud-login|github-app-token"))] | length == 0) and
  (tostring | contains("secrets.") | not)'
check "$daily" "the drift report and the hygiene report are fetched before the report and passed to it" '
  .jobs.check.steps | (map(.run // "" | test("scripts/latest-artifact.sh .* drift-report \"[$]RUNNER_TEMP/drift\" ")) | index(true)) as $drift |
    (map(.run // "" | test("scripts/latest-artifact.sh .* hygiene \"[$]RUNNER_TEMP/hygiene\" ")) | index(true)) as $hygiene |
    (map(.id == "report") | index(true)) as $report |
    $drift != null and $hygiene != null and $report != null and $drift < $report and $hygiene < $report and
    (.[$report].run | contains("DRIFT_REPORT=\"$RUNNER_TEMP/drift/drift-report.md\"") and
      contains("HYGIENE_REPORT=\"$RUNNER_TEMP/hygiene/hygiene.json\""))'
check "$daily" "the reports are read only while the drift run is on" '
  .jobs.check.steps | map(select(.run // "" | test("latest-artifact.sh"))) | length == 1 and
    (.[0].if | contains("vars.TF_BACKEND") and contains("vars.GH_ORGANIZATION") and contains("vars.TF_DRIFT_ENABLED == '"'"'true'"'"'"))'
check "$daily" "the issue is kept by scripts/daily-issue.sh, and a failed report turns the run red" '
  (.jobs.issue.steps | map(.run // "" | test("scripts/daily-issue.sh")) | any) and
  (.jobs.issue.steps | map(select(.if == "needs.check.outputs.status == '"'"'fail'"'"'")) | length == 1)'

if [ -e "$root/.github/workflows/stale-repos.yml" ]; then
  echo "issue workflow test failed: stale-repos.yml is back; the stale repositories are a section of the daily-check issue"
  status=1
fi
others="$(grep -rlF -- "stale-repos.yml" "$root/.github" "$root/scripts" || true)"
if [ -n "$(grep -v '/daily-check-workflow-test[.]sh$' <<<"$others" || true)" ]; then
  echo "issue workflow test failed: something still names stale-repos.yml"
  status=1
fi

if [ "$status" -eq 0 ]; then
  echo "issue workflows: the daily check reads only, fetches the drift and hygiene reports, and writes its one issue"
fi
exit "$status"
