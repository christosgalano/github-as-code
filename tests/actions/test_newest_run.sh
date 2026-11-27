#!/usr/bin/env bash
# terraform-newest-run: newest-run.sh with a stub gh (the runs of the calling workflow).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-newest-run/newest-run.sh"
WORK="$(new_tmp)"
stub="${WORK}/bin"
mkdir -p "${stub}"
# STUB_RUNS: the runs the listing returns, one "<id> [event]" per line (event: push by default). The stub applies the
# --jq filter of the call to them, as gh does. STUB_JOBS_<id>: total_count of that run (default 0).
# STUB_FAIL=list|jobs makes that call fail.
cat >"${stub}/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"${STUB_LOG}"
case "$*" in
  *"/jobs?per_page=1"*)
    [ "${STUB_FAIL:-}" != jobs ] || { echo "gh: boom" >&2; exit 1; }
    id="$(sed -E 's#.*/runs/([0-9]+)/jobs.*#\1#' <<<"$*")"
    var="STUB_JOBS_${id}"
    echo "${!var:-0}"
    ;;
  *)
    [ "${STUB_FAIL:-}" != list ] || { echo "gh: boom" >&2; exit 1; }
    filter="."
    while [ "$#" -gt 0 ]; do
      if [ "$1" = "--jq" ]; then filter="$2"; fi
      shift
    done
    printf '%s\n' "${STUB_RUNS}" | jq -R -s '{workflow_runs: [split("\n")[] | select(length > 0) | split(" ") | {id: (.[0] | tonumber), event: (.[1] // "push"), display_title: (.[2:] | join(" "))}]}' | jq -r "${filter}"
    ;;
esac
STUB
chmod +x "${stub}/gh"

newest() { # <name> [env...]: console in $WORK/<name>.console, gh calls in $WORK/<name>.args
  local name="$1"
  shift
  : >"${WORK}/${name}.args"
  env PATH="${stub}:${PATH}" STUB_LOG="${WORK}/${name}.args" GITHUB_REPOSITORY=org/repo GITHUB_RUN_ID=200 GITHUB_EVENT_NAME=push \
    WORKFLOW_REF="org/repo/.github/workflows/deploy.yml@refs/heads/main" BRANCH=main GH_TOKEN=x \
    "$@" "${script}" >"${WORK}/${name}.console" 2>&1
}
runs_of() { printf '%s\n' "$@"; }

if newest latest STUB_RUNS="$(runs_of 200 150 100)"; then pass "the newest run may apply"; else fail "the newest run may apply" "$(cat "${WORK}/latest.console")"; fi
assert_contains "newest: says so" "$(cat "${WORK}/latest.console")" "newest run of deploy.yml on main"
assert_contains "lists the runs of the calling workflow file" "$(cat "${WORK}/latest.args")" "repos/org/repo/actions/workflows/deploy.yml/runs"
assert_contains "filters by branch" "$(cat "${WORK}/latest.args")" "branch=main"
# A run started by hand after this one is newer too: every run on the branch that can apply counts, whatever started it.
assert_not_contains "does not ask for one event only" "$(cat "${WORK}/latest.args")" "event="
if newest dispatch STUB_RUNS="$(runs_of "250 workflow_dispatch" 200 100)" STUB_JOBS_250=3; then fail "a newer run started by hand stops this one"; else pass "a newer run started by hand stops this one"; fi
# A pull request run never applies. One workflow file often serves the pull request and the deploy, so its runs are in
# the same listing; they must not stop a deploy (seen on GitHub on 2026-11-13: both applies of a run were refused).
if newest prrun STUB_RUNS="$(runs_of "250 pull_request" 200 "150 pull_request_target" 100)" STUB_JOBS_250=3; then pass "a newer pull request run does not stop this one"; else fail "a newer pull request run does not stop this one" "$(cat "${WORK}/prrun.console")"; fi
assert_contains "pull request runs: this is still the newest run that can apply" "$(cat "${WORK}/prrun.console")" "newest run of deploy.yml on main"
if newest drift READ_ONLY_RUN_NAME="Terraform drift (read-only)" \
  STUB_RUNS="$(runs_of "260 schedule" "250 workflow_dispatch Terraform drift (read-only)" 200)" STUB_JOBS_250=3 STUB_JOBS_260=3; then
  pass "a later nightly or manual drift run does not supersede a deployment"
else
  fail "a later nightly or manual drift run does not supersede a deployment" "$(cat "${WORK}/drift.console")"
fi
# An apply inside a pull request run is refused: that run is not in the listing.
if newest inpr STUB_RUNS="$(runs_of "200 pull_request" 100)"; then fail "an apply in a pull request run is refused"; else pass "an apply in a pull request run is refused"; fi
# And by its event alone, before any API call: a pull request or merge queue run never applies.
for event in pull_request pull_request_target pull_request_review merge_group; do
  if newest "event-${event}" GITHUB_EVENT_NAME="${event}" STUB_RUNS="$(runs_of 200 100)"; then fail "a ${event} run is refused by its event"; else pass "a ${event} run is refused by its event"; fi
  assert_contains "${event}: says why" "$(cat "${WORK}/event-${event}.console")" "started by ${event}, and such a run never applies"
  assert_eq "${event}: refused before any API call" "" "$(cat "${WORK}/event-${event}.args")"
done
for event in push workflow_dispatch schedule; do
  if newest "event-${event}" GITHUB_EVENT_NAME="${event}" STUB_RUNS="$(runs_of 200 100)"; then pass "a ${event} run may apply"; else fail "a ${event} run may apply" "$(cat "${WORK}/event-${event}.console")"; fi
done
if newest noevent GITHUB_EVENT_NAME= STUB_RUNS="$(runs_of 200 100)"; then fail "an unknown event is refused"; else pass "an unknown event is refused"; fi

# A newer run that has not started waits for this one in the concurrency group: this run goes on.
if newest queued STUB_RUNS="$(runs_of 250 200 100)" STUB_JOBS_250=0; then pass "a newer run that has not started does not stop this one"; else fail "a newer run that has not started does not stop this one" "$(cat "${WORK}/queued.console")"; fi
assert_contains "queued: says the newer run waits" "$(cat "${WORK}/queued.console")" "Run 250 is newer but has not started"

# A newer run that has started has its own plan from the later changes.
if newest started STUB_RUNS="$(runs_of 250 200 100)" STUB_JOBS_250=3; then fail "a newer run that has started stops this one"; else pass "a newer run that has started stops this one"; fi
assert_contains "started: names the run to approve" "$(cat "${WORK}/started.console")" "Approve or re-run run 250 instead"

# A re-run is refused when any newer run exists, started or not.
if newest rerun GITHUB_RUN_ATTEMPT=2 STUB_RUNS="$(runs_of 250 200 100)" STUB_JOBS_250=0; then fail "a re-run is refused when a newer run exists"; else pass "a re-run is refused when a newer run exists"; fi
assert_contains "re-run: says why" "$(cat "${WORK}/rerun.console")" "would undo the newer changes"
assert_contains "re-run: names the newer run" "$(cat "${WORK}/rerun.console")" "250"
if newest rerunlatest GITHUB_RUN_ATTEMPT=2 STUB_RUNS="$(runs_of 200 100)"; then pass "a re-run of the newest run may apply"; else fail "a re-run of the newest run may apply" "$(cat "${WORK}/rerunlatest.console")"; fi

# Fail closed.
if newest missing STUB_RUNS="$(runs_of 300 250)"; then fail "a listing without this run refuses"; else pass "a listing without this run refuses"; fi
assert_contains "missing: says so" "$(cat "${WORK}/missing.console")" "is not among the latest runs"
if newest listfail STUB_FAIL=list STUB_RUNS=""; then fail "a failing listing refuses"; else pass "a failing listing refuses"; fi
assert_contains "list error: names the permission" "$(cat "${WORK}/listfail.console")" "actions: read"
if newest jobsfail STUB_FAIL=jobs STUB_RUNS="$(runs_of 250 200)"; then fail "a failing jobs lookup refuses"; else pass "a failing jobs lookup refuses"; fi
for bad in "org/repo/.github/workflows/deploy.yml.txt@refs/heads/main" "weird@refs/heads/main" "org/repo/.github/workflows/..@x"; do
  if newest badref WORKFLOW_REF="${bad}" STUB_RUNS="$(runs_of 200)"; then fail "refuses workflow ref '${bad}'"; else pass "refuses workflow ref '${bad}'"; fi
done
assert_eq "an unusable workflow ref makes no API call" "" "$(cat "${WORK}/badref.args")"

finish
