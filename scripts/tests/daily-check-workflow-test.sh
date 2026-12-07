#!/usr/bin/env bash
# Tests the two issue workflows for what keeps them read-only but for their one issue.
#   .github/workflows/daily-check.yml:
#   - no permission at the workflow level; the check job reads only (contents, and actions for the drift report)
#   - only the issue job writes, and only issues
#   - the drift report of the night is fetched before the report step, into the place the report step reads it from
#   .github/workflows/stale-repos.yml:
#   - no permission at the workflow level; its one job reads artifacts and writes only issues, with the workflow's own token
#   - it reads the stale-repos artifact and keeps its own issue (label stale-repositories), and is off while drift is
# Usage: scripts/tests/daily-check-workflow-test.sh [daily-check workflow] [stale-repos workflow]
#   (default .github/workflows/daily-check.yml and .github/workflows/stale-repos.yml)
# Needs conftest (it reads the YAML) and jq.
# shellcheck disable=SC2016 # the single-quoted strings are jq filters
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
daily="$(conftest parse "${1:-$root/.github/workflows/daily-check.yml}" | jq -c '.')"
stale="$(conftest parse "${2:-$root/.github/workflows/stale-repos.yml}" | jq -c '.')"
status=0
check() { # workflow JSON, description, jq filter that must be true
  if ! jq -e "$3" <<<"$1" >/dev/null; then echo "issue workflow test failed: $2"; status=1; fi
}

check "$daily" "daily check: no permission at the workflow level" '.permissions == {}'
check "$daily" "daily check: the check job only reads" '.jobs.check.permissions == {"actions": "read", "contents": "read"}'
check "$daily" "daily check: only the issue job writes, and only issues" '
  [.jobs[] | .permissions // {} | to_entries[] | select(.value == "write") | .key] == ["issues"] and
  .jobs.issue.permissions == {"contents": "read", "issues": "write"}'
check "$daily" "daily check: the drift report is fetched before the report and passed to it" '
  .jobs.check.steps | (map(.run // "" | test("scripts/latest-artifact.sh .* drift-report \"[$]RUNNER_TEMP/drift\" ")) | index(true)) as $fetch |
    (map(.id == "report") | index(true)) as $report |
    $fetch != null and $report != null and $fetch < $report and
    (.[$report].run | contains("DRIFT_REPORT=\"$RUNNER_TEMP/drift/drift-report.md\""))'

check "$stale" "stale repositories: no permission at the workflow level" '.permissions == {}'
check "$stale" "stale repositories: one job, which reads artifacts and writes only issues" '
  (.jobs | keys) == ["issue"] and .jobs.issue.permissions == {"actions": "read", "contents": "read", "issues": "write"}'
check "$stale" "stale repositories: no App, no cloud sign-in, no environment, no secret" '
  (.jobs.issue | has("environment") | not) and
  ([.jobs.issue.steps[] | .uses // "" | select(test("cloud-login|github-app-token"))] | length == 0) and
  (tostring | contains("secrets.") | not)'
check "$stale" "stale repositories: off until the pipeline and its drift run are on" '
  .jobs.issue.if | contains("vars.TF_BACKEND") and contains("vars.GH_ORGANIZATION") and contains("vars.TF_DRIFT_ENABLED == '"'"'true'"'"'")'
check "$stale" "stale repositories: the report of main is read before its own issue is kept" '
  .jobs.issue.steps | (map(.run // "" | test("scripts/latest-artifact.sh .* main stale-repos ")) | index(true)) as $fetch |
    (map(.run // "" | test("scripts/daily-issue.sh")) | index(true)) as $issue |
    $fetch != null and $issue != null and $fetch < $issue and .[$issue].env.ISSUE_LABEL == "stale-repositories" and
    (.[$issue].env.ISSUE_TITLE | length > 0)'

if [ "$status" -eq 0 ]; then
  echo "issue workflows: the daily check and the stale-repositories check read only, write one issue each, and carry their reports"
fi
exit "$status"
