#!/usr/bin/env bash
# Writes the nightly drift report (terraform.yml, job drift) to stdout, as Markdown. Its first line is a marker the daily check
# reads: `<!-- drift: none -->`, `<!-- drift: found -->` (a plan has changes, or a branch rule changed since the last night) or
# `<!-- drift: incomplete -->` (a plan did not run to the end, so the check could not tell). Always exits 0 once it has written the
# report; the daily check decides.
#
# Usage: scripts/drift-report.sh <last night's effective-rules.json, may be missing> <today's effective-rules.json>
# Environment: IDENTITY and REPOS (the plan jobs' results: success, failure, ...), IDENTITY_CHANGES and REPOS_CHANGES (true when the
#   plan has changes), IDENTITY_HELD (true when the run did not plan identity on purpose: with membership: identity-provider or
#   team_sync: true its plan needs the elevated App, which a read-only run does not use; scripts/changed-roots.sh), RUN_URL
#   (optional, linked in the report). A root held back is reported as not checked and leaves the marker as the rest makes it.
set -euo pipefail

previous="${1:?usage: drift-report.sh <previous.json> <today.json>}"
today="${2:?usage: drift-report.sh <previous.json> <today.json>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

state=none
plan_line() { # root, job result, has changes, held back: one line of the report
  if [ "${4:-false}" = true ]; then
    echo "- \`$1\`: not checked: with \`membership: identity-provider\` or \`team_sync: true\` its plan needs the elevated App, which a read-only run does not use. Each run on \`main\` that plans it compares it with GitHub."
  elif [ "$2" != success ]; then
    echo "- \`$1\`: the plan did not finish (${2:-not run}); nothing can be said about its drift."
  elif [ "$3" = true ]; then
    echo "- \`$1\`: **the plan has changes**: GitHub differs from the files. Read the plan in the run, then fix GitHub or the files."
  else
    echo "- \`$1\`: no change."
  fi
}
plans="$(plan_line identity "${IDENTITY:-}" "${IDENTITY_CHANGES:-}" "${IDENTITY_HELD:-false}"; plan_line repos "${REPOS:-}" "${REPOS_CHANGES:-}")"
if grep -q 'did not finish' <<<"$plans"; then state=incomplete
elif grep -q 'the plan has changes' <<<"$plans"; then state=found
fi

if [ ! -s "$today" ]; then
  rules="#### Branch rules"$'\n\n'"Today's rules could not be read; nothing can be said about them."
  state=incomplete
elif [ "${PREVIOUS_FAILED:-false}" = true ]; then
  rules="#### Branch rules"$'\n\n'"The earlier snapshot could not be downloaded."
  state=incomplete
elif [ ! -s "$previous" ]; then
  rules="#### Branch rules"$'\n\n'"No earlier run on this branch to compare with (the first, or none in the last 35 days). Today's are kept for the next run."
else
  code=0
  rules="$(python3 "$here/rules-diff.py" "$previous" "$today")" || code=$?
  case "$code" in
    0) ;;
    1) [ "$state" = incomplete ] || state=found ;;
    *) rules="#### Branch rules"$'\n\n'"The two nights could not be compared."; state=incomplete ;;
  esac
fi

echo "<!-- drift: ${state} -->"
echo "### Drift${RUN_URL:+ ([run](${RUN_URL}))}"
echo
echo "#### Plans (read-only)"
echo
echo "$plans"
echo
echo "$rules"
