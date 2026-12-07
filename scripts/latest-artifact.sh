#!/usr/bin/env bash
# Downloads an artifact of the newest run of terraform.yml on the given branch that kept it (not expired), made within the given
# number of hours, into the given directory, and prints that run's id. Prints nothing when there is none. Any event counts: on main
# the nightly run or a run by hand with the drift input; on a branch, a run by hand with the drift input. Reads only, with GH_TOKEN (actions: read on this
# repository).
#   - the daily check: the drift report of the last 20 hours (none: the drift check did not report);
#   - the drift job: the branch rules of the run before it (EXCLUDE_RUN, its own), within 35 days (none: nothing to compare with);
#   - the weekly stale-repositories check: the stale-repos report of the last 30 hours on main (none: a warning in its issue).
#
# Usage: scripts/latest-artifact.sh <owner/repo> <branch> <artifact> <directory> <hours>
# Environment: EXCLUDE_RUN (a run id to skip), NOW (seconds since the epoch, for tests; default now).
set -euo pipefail

usage="usage: latest-artifact.sh <owner/repo> <branch> <artifact> <directory> <hours>"
repo="${1:?$usage}"
branch="${2:?$usage}"
name="${3:?$usage}"
dir="${4:?$usage}"
hours="${5:?$usage}"
[[ "$hours" =~ ^[0-9]+$ ]] || { echo "latest-artifact: hours must be a whole number" >&2; exit 2; }
now="${NOW:-$(date -u +%s)}"
exclude="${EXCLUDE_RUN:-0}"

branch_encoded="$(jq -rn --arg branch "$branch" '$branch | @uri')"
runs="$(gh api "repos/${repo}/actions/workflows/terraform.yml/runs?branch=${branch_encoded}&status=completed&per_page=50" \
  --jq ".workflow_runs[] | select(.id != ${exclude}) | select((.created_at | fromdateiso8601) >= (${now} - ${hours} * 3600)) | .id")"

for id in $runs; do
  found="$(gh api "repos/${repo}/actions/runs/${id}/artifacts" \
    --jq "[.artifacts[] | select(.name == \"${name}\" and (.expired | not))] | .[0].id // empty")"
  [ -n "$found" ] || continue
  gh run download "$id" --repo "$repo" --name "$name" --dir "$dir" >/dev/null
  echo "$id"
  exit 0
done
