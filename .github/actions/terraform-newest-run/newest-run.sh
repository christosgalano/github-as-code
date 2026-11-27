#!/usr/bin/env bash
# Refuses an apply when a newer run of the calling workflow could apply over it, for the terraform-newest-run action.
#
# In:  GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_RUN_ATTEMPT, GITHUB_EVENT_NAME, WORKFLOW_REF (github.workflow_ref: the
#      calling workflow at its ref), BRANCH (github.ref_name), GH_TOKEN (needs actions: read).
# Out: exit 0 when this run may apply; exit 1 with the reason and the run to approve instead when it may not.
#
# A newer run of the same workflow on the same branch has the later changes, and it plans from them. Applying this older
# plan after it would put the older code back on top. Two cases:
#   first attempt  a newer run that has started a job has its own plan; this run must not apply. A newer run that has
#                  not started waits for this one in the concurrency group of the calling workflow, then plans from
#                  the state this run leaves, so this run may go on.
#   re-run         the plan of an old run is made again from the old commit against today's state. Any newer run
#                  makes that wrong, so this run is refused.
# Every run of the workflow on the branch that can apply counts, whatever started it (a push, a manual run): a run
# started by hand after this one is newer too. Pull request runs do not count. They never apply, and one workflow file
# often serves both the pull request and the deploy; a pull request from a branch of the same name (a fork's main) would
# otherwise stop every deploy. An API error, or a listing that does not contain this run, refuses: the check fails closed.
#
# First, by the event alone: a run for a pull request or a merge queue never applies, whatever the inputs say. Its code
# is not on the branch yet.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}" "${GITHUB_RUN_ID:?}" "${GITHUB_EVENT_NAME:?}" "${WORKFLOW_REF:?}" "${BRANCH:?}"
attempt="${GITHUB_RUN_ATTEMPT:-1}"

case "${GITHUB_EVENT_NAME}" in
  pull_request* | merge_group)
    echo "::error::terraform-newest-run: this run was started by ${GITHUB_EVENT_NAME}, and such a run never applies: its code is not on a branch yet. The deploy after the merge applies it." >&2
    exit 1
    ;;
esac

# owner/repo/.github/workflows/deploy.yml@refs/heads/main -> deploy.yml
path="${WORKFLOW_REF%%@*}"
file="${path##*/}"
if ! [[ "${file}" =~ ^[A-Za-z0-9._-]+\.ya?ml$ ]]; then
  echo "::error::terraform-newest-run: cannot tell which workflow file started this run ('${WORKFLOW_REF}'); not applying" >&2
  exit 1
fi

runs="repos/${GITHUB_REPOSITORY}/actions/workflows/${file}/runs"
select_runs='.workflow_runs[] | select(.event != "pull_request" and .event != "pull_request_target" and .event != "merge_group")'
if [ -n "${READ_ONLY_RUN_NAME:-}" ]; then
  title="$(jq -cn --arg title "$READ_ONLY_RUN_NAME" '$title')"
  select_runs+=" | select(.event != \"schedule\" and .display_title != $title)"
fi
if ! ids="$(gh api -X GET "${runs}" -f branch="${BRANCH}" -F per_page=100 --jq "$select_runs | .id" 2>/dev/null)"; then
  echo "::error::terraform-newest-run: could not list the runs of ${file}; not applying (the job needs actions: read)" >&2
  exit 1
fi
if ! grep -qxF "${GITHUB_RUN_ID}" <<<"${ids}"; then
  echo "::error::terraform-newest-run: run ${GITHUB_RUN_ID} is not among the latest runs of ${file} on ${BRANCH}; not applying" >&2
  exit 1
fi

newer="$(awk -v run="${GITHUB_RUN_ID}" '$1 + 0 > run + 0' <<<"${ids}")"
if [ -z "${newer}" ]; then
  echo "This is the newest run of ${file} on ${BRANCH}."
  exit 0
fi

if [ "${attempt}" -gt 1 ]; then
  newer_list="$(tr '\n' ' ' <<<"${newer}")"
  echo "::error::This is attempt ${attempt} of run ${GITHUB_RUN_ID}, and newer runs of ${file} exist on ${BRANCH} (${newer_list% }). A re-run plans again from the old commit and would undo the newer changes. Approve or re-run the newest run instead." >&2
  exit 1
fi

for id in ${newer}; do
  if ! count="$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs/${id}/jobs?per_page=1" --jq '.total_count' 2>/dev/null)"; then
    echo "::error::terraform-newest-run: could not read the jobs of run ${id}; not applying" >&2
    exit 1
  fi
  if [ "${count}" != "0" ]; then
    echo "::error::Run ${id} of ${file} on ${BRANCH} is newer and has started: it plans from the later changes, and this older run must not apply after it. Approve or re-run run ${id} instead." >&2
    exit 1
  fi
  echo "Run ${id} is newer but has not started; it waits for this run in the concurrency group, then plans from what this run leaves."
done
