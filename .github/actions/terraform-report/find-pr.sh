#!/usr/bin/env bash
# Finds the pull request a report belongs to, for the sticky comment.
#
# In:  PR_NUMBER (the pull request of the event, empty on a push), GITHUB_EVENT_NAME, GITHUB_REPOSITORY, GITHUB_SHA,
#      GH_TOKEN, GITHUB_OUTPUT.
# Out: output number: the pull request, or empty when there is none (a direct push to the branch, or a run that was
#      started by hand or on a schedule).
#
# On a pull request event the number is already known. After a merge the apply runs on a push: the pull request is the
# MERGED one that introduced the commit, so the apply report lands where the reviewers look. An open pull request that
# merely contains the commit (a push to a branch) is never used: the report must not land on an unrelated pull request. A
# lookup that fails never fails the run: the job summary already has the report. A run that no push started (a destroy
# started by hand) belongs to no pull request: the newest commit of main is somebody else's change.
set -euo pipefail

out="${GITHUB_OUTPUT:-/dev/null}"

if [ -n "${PR_NUMBER:-}" ]; then
  echo "number=${PR_NUMBER}" >>"${out}"
  exit 0
fi

case "${GITHUB_EVENT_NAME:-push}" in
  push) ;;
  *)
    echo "This run was started by ${GITHUB_EVENT_NAME}, not by a push: it belongs to no pull request; no comment is posted."
    echo "number=" >>"${out}"
    exit 0
    ;;
esac

: "${GITHUB_REPOSITORY:?}" "${GITHUB_SHA:?}"
set +e
prs="$(gh api "repos/${GITHUB_REPOSITORY}/commits/${GITHUB_SHA}/pulls" 2>/dev/null)"
code=$?
set -e
if [ "${code}" -ne 0 ]; then
  echo "::warning::Could not look up the pull request of ${GITHUB_SHA:0:8}; no comment is posted (needs contents: read and pull-requests: read)." >&2
  echo "number=" >>"${out}"
  exit 0
fi

# Among the merged pull requests: the one whose merge commit this is (a squash or merge commit), else the first listed (a
# rebase merge gives each commit a new SHA, but the pull request is still the one that introduced it).
number="$(jq -r --arg sha "${GITHUB_SHA}" '[.[] | select(.merged_at != null)] | (map(select(.merge_commit_sha == $sha)) + .)[0].number // empty' <<<"${prs}" 2>/dev/null || true)"
if [ -z "${number}" ]; then
  echo "No merged pull request is associated with ${GITHUB_SHA:0:8} (a direct push, or a branch); no comment is posted."
fi
echo "number=${number}" >>"${out}"
