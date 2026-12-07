#!/usr/bin/env bash
# Keeps one issue, labelled daily-check, in step with the report of scripts/daily-check.sh. Failing or warning: open it if none is
# open, otherwise update its title and body. Passing: comment on the open one and close it. The report is also the job summary, so
# a repository without issues still shows it. Never creates more than one issue and never touches an issue without the label.
# The weekly stale-repositories check (stale-repos.yml) uses it too, with its own label, name and title.
#
# Usage: STATUS=<fail|warn|pass> REPORT=<markdown> scripts/daily-issue.sh
# Environment: GH_TOKEN (needs issues: write), GITHUB_REPOSITORY, GITHUB_STEP_SUMMARY and the run's GITHUB_SERVER_URL and
#   GITHUB_RUN_ID (all set by Actions; the last three are optional). For another check than the daily one: ISSUE_LABEL (default
#   daily-check), ISSUE_NAME (used in the comments; default "daily check"), ISSUE_TITLE (the title for fail and warn; default the
#   daily check's two titles) and ISSUE_DESCRIPTION (the label's; default "The daily check of config/").
# Needs: gh.
set -euo pipefail

status="${STATUS:?STATUS must be fail, warn or pass}"
report="${REPORT:?REPORT must hold the report}"
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY must be owner/name}"
label="${ISSUE_LABEL:-daily-check}"
name="${ISSUE_NAME:-daily check}"
description="${ISSUE_DESCRIPTION:-The daily check of config/}"
case "$status" in
  fail) title="${ISSUE_TITLE:-Daily check: the policy fails}" ;;
  warn) title="${ISSUE_TITLE:-Daily check: review dates, end dates or drift need a look}" ;;
  pass) title="" ;;
  *) echo "STATUS must be fail, warn or pass, not ${status}" >&2; exit 2 ;;
esac

[ -z "${GITHUB_STEP_SUMMARY:-}" ] || printf '%s\n' "$report" >>"$GITHUB_STEP_SUMMARY"

if [ "$(gh api "repos/${repo}" --jq .has_issues)" != "true" ]; then
  echo "::warning::Issues are off in ${repo}, so the result (${status}) is only in the job summary."
  exit 0
fi

# The oldest open one, should a person ever have opened a second.
number="$(gh issue list --repo "$repo" --label "$label" --state open --json number --jq 'map(.number) | sort | .[0] // empty')"
run="${GITHUB_SERVER_URL:-https://github.com}/${repo}/actions/runs/${GITHUB_RUN_ID:-}"

if [ "$status" = pass ]; then
  if [ -n "$number" ]; then
    gh issue comment "$number" --repo "$repo" --body "The ${name} passes again (${run})."
    gh issue close "$number" --repo "$repo"
  else
    echo "The ${name} passes and no issue is open."
  fi
  exit 0
fi

if [ -n "$number" ]; then
  gh issue edit "$number" --repo "$repo" --title "$title" --body "$report"
else
  # Fails harmlessly when the label exists.
  gh label create "$label" --repo "$repo" --color d93f0b --description "$description" 2>/dev/null || true
  gh issue create --repo "$repo" --label "$label" --title "$title" --body "$report"
fi
