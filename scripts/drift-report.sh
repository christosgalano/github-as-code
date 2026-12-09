#!/usr/bin/env bash
# Writes the nightly drift report (terraform.yml, job drift) to stdout, as Markdown for the run summary. Its first line is a marker:
# `<!-- drift: none -->`, `<!-- drift: found -->` (a plan has changes, or a branch rule changed since the last night) or
# `<!-- drift: incomplete -->` (a plan did not run to the end, or the rules could not be read or compared, so the check could not
# tell). With DRIFT_JSON set it also writes the same report as two sections of the hygiene report (scripts/hygiene-render.py) to
# that file, which the daily check reads: `Terraform drift` (one line per root; a root with changes fails the report, unless its
# apply waits for approval, which needs a look; a plan that did not finish means the check could not run) and `Branch rules` (a change is a finding to look at; rules that could not be read or
# compared are not read). Always exits 0 once it has written the report; the daily check decides.
#
# Usage: scripts/drift-report.sh <last night's effective-rules.json, may be missing> <today's effective-rules.json>
# Environment: IDENTITY and REPOS (the plan jobs' results: success, failure, ...), IDENTITY_CHANGES and REPOS_CHANGES (true when the
#   plan has changes), IDENTITY_HELD (true when the run did not plan identity on purpose: with membership: identity-provider or
#   team_sync: true its plan needs the elevated App, which a read-only run does not use; scripts/changed-roots.sh), PREVIOUS_FAILED
#   (true when last night's rules could not be downloaded), RUN_URL (optional, linked in the report), DRIFT_JSON (optional, above),
#   PENDING_ROOTS (optional: the roots whose apply waits for approval, scripts/pending-approval.sh, separated by spaces or lines;
#   their changes are what that apply will make, so they are "changes pending approval" and do not fail the report).
#   A root held back is reported as not planned and leaves the marker as the rest makes it. `org` is never planned at night.
# Needs: jq, python3.
set -euo pipefail

previous="${1:?usage: drift-report.sh <previous.json> <today.json>}"
today="${2:?usage: drift-report.sh <previous.json> <today.json>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

state=none
planned=0 changed=0 pending=0 unfinished=0 changed_roots=()
pending_roots=" $(tr '\n' ' ' <<<"${PENDING_ROOTS:-}") "
waits() { [[ "$pending_roots" == *" $1 "* ]]; } # root: its apply waits for approval
plan_line() { # root, job result, has changes, held back: one line of the report
  if [ "${4:-false}" = true ]; then
    echo "- \`$1\`: not planned: with \`membership: identity-provider\` or \`team_sync: true\` its plan needs the elevated App, which a read-only run does not use. Each run on \`main\` that plans it compares it with GitHub."
  elif [ "$2" != success ]; then
    echo "- \`$1\`: the plan did not finish (${2:-not run}); nothing can be said about its drift."
  elif [ "$3" = true ] && waits "$1"; then
    echo "- \`$1\`: **changes pending approval**: a run on \`main\` waits for approval on \`$1-apply\`, and this plan shows what it will apply. Approve or reject that run; drift, if any, shows once it is settled."
  elif [ "$3" = true ]; then
    echo "- \`$1\`: **changes pending**: GitHub differs from the files. Read the plan in the run, then fix GitHub or the files."
  else
    echo "- \`$1\`: no drift."
  fi
}
count_plan() { # root, job result, has changes, held back
  [ "${4:-false}" = true ] && return 0
  if [ "$2" != success ]; then unfinished=$((unfinished + 1)); return 0; fi
  planned=$((planned + 1))
  if [ "$3" = true ] && waits "$1"; then pending=$((pending + 1))
  elif [ "$3" = true ]; then changed=$((changed + 1)); changed_roots+=("\`$1\`"); fi
}
org_line="- \`org\`: not planned at night: its plan needs the elevated App. Each run on \`main\` that changes \`org\` plans it."
plans="$(plan_line identity "${IDENTITY:-}" "${IDENTITY_CHANGES:-}" "${IDENTITY_HELD:-false}"; plan_line repos "${REPOS:-}" "${REPOS_CHANGES:-}")"
count_plan identity "${IDENTITY:-}" "${IDENTITY_CHANGES:-}" "${IDENTITY_HELD:-false}"
count_plan repos "${REPOS:-}" "${REPOS_CHANGES:-}"
if [ "$unfinished" -gt 0 ]; then state=incomplete
elif [ "$changed" -gt 0 ] || [ "$pending" -gt 0 ]; then state=found
fi

# The branch rules: rules_state is clean, findings or unreadable, with a reason or a body for the hygiene report.
rules_state=clean rules_reason="" rules_body="" rules_count=0 rules_checked=0
[ -s "$today" ] && rules_checked="$(jq 'length' "$today" 2>/dev/null || echo 0)"
if [ ! -s "$today" ]; then
  rules="#### Branch rules"$'\n\n'"Today's rules could not be read; nothing can be said about them."
  rules_state=unreadable rules_reason="today's rules could not be read; the run's warning says why"
  state=incomplete
elif [ "${PREVIOUS_FAILED:-false}" = true ]; then
  rules="#### Branch rules"$'\n\n'"The earlier snapshot could not be downloaded."
  rules_state=unreadable rules_reason="the earlier snapshot could not be downloaded"
  state=incomplete
elif [ ! -s "$previous" ]; then
  rules="#### Branch rules"$'\n\n'"No earlier run on this branch to compare with (the first, or none in the last 35 days). Today's are kept for the next run."
  rules_body="No earlier run to compare with (the first, or none in the last 35 days). Today's rules are kept for the next run."
else
  code=0
  rules="$(python3 "$here/rules-diff.py" "$previous" "$today")" || code=$?
  case "$code" in
    0) ;;
    1)
      [ "$state" = incomplete ] || state=found
      rules_state=findings
      rules_body="$(tail -n +3 <<<"$rules")"
      rules_count="$(sed -nE '3s/^([0-9]+) of [0-9]+ repositories changed.*/\1/p' <<<"$rules")"
      ;;
    *)
      rules="#### Branch rules"$'\n\n'"The two nights could not be compared."
      rules_state=unreadable rules_reason="the two nights could not be compared"
      state=incomplete
      ;;
  esac
fi

echo "<!-- drift: ${state} -->"
echo "### Drift${RUN_URL:+ ([run](${RUN_URL}))}"
echo
echo "#### Plans (read-only)"
echo
echo "$plans"
echo "$org_line"
echo
echo "$rules"

[ -n "${DRIFT_JSON:-}" ] || exit 0
drift_state=clean
if [ "$unfinished" -gt 0 ]; then drift_state=failed
elif [ "$changed" -gt 0 ] || [ "$pending" -gt 0 ]; then drift_state=findings
fi
why=""
if [ "$changed" -gt 0 ]; then why="$(printf '%s and ' "${changed_roots[@]}")"; why="drift in ${why% and }"; fi
jq -n --arg plans "$plans"$'\n'"$org_line" --arg state "$drift_state" --argjson planned "$planned" --argjson changed "$changed" \
  --argjson pending "$pending" --arg why "$why" --arg run "${RUN_URL:-}" \
  --arg rstate "$rules_state" --arg rreason "$rules_reason" --arg rbody "$rules_body" \
  --argjson rcount "${rules_count:-0}" --argjson rchecked "${rules_checked:-0}" '
  ($run | if . == "" then "" else " ([the run](\(.)))" end) as $link
  | {sections: [
      {id: "drift", title: "Terraform drift", fails: ($changed > 0), why: $why,
       about: "Tonight'"'"'s read-only plan of each root against GitHub\($link); a plan with changes means GitHub differs from the files, or, when that root'"'"'s apply waits for approval, shows what it will apply.",
       state: $state, checked: $planned, count: ($changed + $pending), body: $plans,
       reason: (if $state == "failed" then "a plan did not finish, so its drift is unknown" else null end)},
      ({id: "rules", title: "Branch rules",
        about: "The rules GitHub applies to each default branch tonight, against the run before; a change no pull request explains is drift.",
        state: $rstate, checked: $rchecked, count: $rcount, clean: "No change on any default branch."}
       + (if $rbody != "" then {body: $rbody} else {} end)
       + (if $rreason != "" then {reason: $rreason} else {} end))
    ]}' >"$DRIFT_JSON"
