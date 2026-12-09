#!/usr/bin/env bash
# The daily check, which writes the organisation's hygiene report: the policy over every file in config/ (scripts/check-config.sh), and
# the dates the policy only warns about, so a date passing is caught without a pull request: an external's `review_due`, a member's
# `ends`, a repository exception's `exception_ends` (and an App's), each within EXPIRY_WARN_DAYS days or already past. A `review_due`
# is a reminder only: it never removes a grant. With the nightly drift job's reports it adds the Terraform drift of each root, the
# branch rules (scripts/drift-report.sh) and the live checks (scripts/hygiene-live.py). scripts/hygiene-render.py writes them as one
# Markdown report to the file it is given, verdict first, and this prints the result on stdout: fail (the policy fails, a root has
# drift, or a check could not run at all), warn (other findings, or a section that could not be read) or pass. It reads files only
# and always exits 0 once it has a result; the caller decides. docs/operations/daily-check.md says what each section means.
#
# Usage: scripts/daily-check.sh <report-file>
# Environment: EXPIRY_WARN_DAYS (default: limits.warn_days in policy/data/limits.yaml, the number the policy warns at), GITHUB_REPOSITORY,
#   GITHUB_SERVER_URL and GITHUB_RUN_ID (only for the report's links), ORGANIZATION (named in the report),
#   DRIFT_REPORT (optional: the nightly drift report, scripts/drift-report.sh, whose sections are the .json next to it; set but
#   missing means the drift check did not report), HYGIENE_REPORT (optional: the live checks' JSON; set but missing means they did
#   not report), CHECK_CONFIG (the policy script, default scripts/check-config.sh), EXTERNALS_DIR, MEMBERS_DIR, REPOS_DIR and
#   APPS_DIR (default config/externals, config/members, config/repos, config/apps), TODAY (YYYY-MM-DD, default today in UTC).
# Needs: conftest, jq, python3.
set -euo pipefail

report="${1:?usage: scripts/daily-check.sh <report-file>}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

warn_days="${EXPIRY_WARN_DAYS:-$(awk '/^ *warn_days:/ { print $2; exit }' policy/data/limits.yaml 2>/dev/null)}"
today="${TODAY:-$(date -u +%F)}"
check="${CHECK_CONFIG:-scripts/check-config.sh}"
max_listed=50

[[ "$warn_days" =~ ^[0-9]+$ ]] || { echo "EXPIRY_WARN_DAYS, or limits.warn_days in policy/data/limits.yaml, must be a whole number of days" >&2; exit 2; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

esc="$(printf '\033')"
code=0
output="$("$check" 2>&1)" || code=$?
# shellcheck disable=SC2001  # a regex, not a glob, strips the colours
output="$(sed "s/${esc}\[[0-9;]*m//g" <<<"$output")"
# A line cannot close the report's code fence, and none is longer than 300 characters.
clean() { awk -v q="'''" '{ gsub(/```/, q); print (length($0) > 300 ? substr($0, 1, 300) "..." : $0) }'; }
failures="$(grep '^FAIL ' <<<"$output" | clean || true)"
count=0
[ -n "$failures" ] && count="$(wc -l <<<"$failures" | tr -d ' ')"
summary="$(grep -E '^[0-9]+ tests?, ' <<<"$output" | tail -n 1 || true)"
tests="$(sed -nE 's/^([0-9]+) tests?, .*/\1/p' <<<"$summary")"

# --- Policy
policy_about="The policy (\`scripts/check-config.sh\`) over every file in \`config/\`."
result_line=""
[ -n "$summary" ] && result_line="Result: ${summary}. Warnings are advice and the known debt in \`policy/data/ignores.yaml\`; they are not listed."
if [ "$count" -gt 0 ]; then
  body="$({
    echo "${count} failing:"
    echo
    echo '```text'
    head -n "$max_listed" <<<"$failures"
    echo '```'
    [ "$count" -gt "$max_listed" ] && echo "(${max_listed} of ${count} shown; run \`scripts/check-config.sh\` for all.)"
    [ -n "$result_line" ] && { echo; echo "$result_line"; }
  })"
  jq -n --arg about "$policy_about" --arg body "$body" --argjson count "$count" --argjson tests "${tests:-0}" \
    '{id: "policy", title: "Policy", about: $about, state: "findings", fails: true, why: "the policy fails",
      checked: $tests, count: $count, body: $body}' >"$work/1-policy.json"
elif [ "$code" -ne 0 ]; then
  body="$(echo '```text'; tail -n 20 <<<"$output" | clean; echo '```')"
  jq -n --arg about "$policy_about" --arg body "$body" \
    '{id: "policy", title: "Policy", about: $about, state: "failed", checked: 0, body: $body,
      reason: {text: "{0} failed without naming a rule; the end of its output is below", args: ["scripts/check-config.sh"]}}' \
    >"$work/1-policy.json"
else
  jq -n --arg about "$policy_about" --arg body "Passes.${result_line:+ ${result_line}}" --argjson tests "${tests:-0}" \
    '{id: "policy", title: "Policy", about: $about, state: "clean", checked: $tests, body: $body}' >"$work/1-policy.json"
fi

# --- Access reviews and end dates
# Dates that are due or end something, from the files themselves: kind, name, date, days left (negative once passed), one tab-separated
# line each (or ERROR and a message when a directory could not be read). The policy only warns about these, so this is where they surface.
dated=0
dates() { # kind, directory, name field, date field
  local files=() f parsed
  for f in "$2"/*.yaml; do [ -e "$f" ] && files+=("$f"); done
  [ "${#files[@]}" -gt 0 ] || return 0
  # --combine: one list of {path, contents} however many files; without it, a single file comes back as its contents alone.
  if parsed="$(conftest parse --combine "${files[@]}" 2>&1)"; then
    jq -r --argjson warn "$warn_days" --arg today "$today" --arg kind "$1" --arg name "$3" --arg field "$4" '
      ($today | strptime("%Y-%m-%d") | mktime) as $t
      | .[] | .contents
      | select(type == "object" and .[$field] != null)
      | try (
          (.[$field] | tostring | .[0:10]) as $d
          | ((($d | strptime("%Y-%m-%d") | mktime) - $t) / 86400 | floor) as $days
          | select($days <= $warn)
          | [$kind, (.[$name] // "?"), $d, $days] | @tsv
        ) catch empty' <<<"$parsed"
  else
    printf 'ERROR\tThe %s dates could not be read (conftest parse failed).\n' "$(tr '[:upper:]' '[:lower:]' <<<"$1")"
  fi
}
for d in "${EXTERNALS_DIR:-config/externals}" "${MEMBERS_DIR:-config/members}" "${REPOS_DIR:-config/repos}" "${APPS_DIR:-config/apps}"; do
  for f in "$d"/*.yaml; do [ -e "$f" ] && dated=$((dated + 1)); done
done
found="$({
  dates External "${EXTERNALS_DIR:-config/externals}" login review_due
  dates Member "${MEMBERS_DIR:-config/members}" login ends
  dates Repository "${REPOS_DIR:-config/repos}" name exception_ends
  dates App "${APPS_DIR:-config/apps}" slug exception_ends
} | sort -t$'\t' -k4,4n -k2,2)"
expiry_error="$(awk -F'\t' '$1 == "ERROR" { print $2 }' <<<"$found")"
ending="$(awk -F'\t' '$1 != "ERROR"' <<<"$found")"
# Ended (today counts, as in the policy) and still to come.
ended="$(awk -F'\t' '$4 <= 0' <<<"$ending")"
soon="$(awk -F'\t' '$4 > 0' <<<"$ending")"

dates_about="Each \`review_due\`, \`ends\` and \`exception_ends\` in \`config/\` against ${today}: past, or within ${warn_days} days."
if [ -n "$expiry_error" ]; then
  jq -n --arg about "$dates_about" --arg reason "$(head -n 1 <<<"$expiry_error")" \
    '{id: "dates", title: "Access reviews and end dates", about: $about, state: "failed", checked: 0, reason: $reason}' \
    >"$work/2-dates.json"
elif [ -z "$ending" ]; then
  jq -n --arg about "$dates_about" --argjson checked "$dated" \
    '{id: "dates", title: "Access reviews and end dates", about: $about, state: "clean", checked: $checked, clean: "None."}' \
    >"$work/2-dates.json"
else
  table() { # a list of kind, name, date, days
    echo "| Kind | Name | Date means | Date | Days left |"
    echo "| --- | --- | --- | --- | --- |"
    while IFS=$'\t' read -r kind name date days; do
      case "$kind" in
        External) means="review due" ;;
        Member) means="ends" ;;
        App) means="App exception ends" ;;
        *) means="exception ends" ;;
      esac
      echo "| ${kind} | \`${name//[\`|]/\'}\` | ${means} | ${date} | ${days} |"
    done <<<"$1"
  }
  has_kind() { grep -q "^$2"$'\t' <<<"$1"; } # a list, a kind
  body="$({
    if [ -n "$ended" ]; then
      echo "**Act now: these are overdue or have ended.**"
      echo
      has_kind "$ended" External && echo "- An external's review is overdue. Nothing is removed automatically: the owner reviews the access and sets a new \`review_due\`, or removes the grants."
      has_kind "$ended" Member && echo "- A member is still in the organisation: offboard them, or move \`ends\` if the engagement goes on."
      has_kind "$ended" Repository && echo "- A repository exception: lower the team's access, or move \`exception_ends\`."
      has_kind "$ended" App && echo "- An App exception: settle it (the reason is gone, or the App is removed), or move \`exception_ends\`."
      echo
      table "$ended"
      echo
    fi
    if [ -n "$soon" ]; then
      echo "**Due or ending within ${warn_days} days.** The owner sets the new date in a pull request, or lets it pass: a review that is due only reminds, and the access stays until someone changes the files."
      echo
      table "$soon"
    fi
  })"
  jq -n --arg about "$dates_about" --arg body "$body" --argjson checked "$dated" --argjson count "$(grep -c . <<<"$ending")" \
    '{id: "dates", title: "Access reviews and end dates", about: $about, state: "findings", checked: $checked, count: $count,
      body: $body}' >"$work/2-dates.json"
fi

# --- The nightly drift job's reports, when the caller gives them. Set but missing: that check could not run.
not_run() { # file, id, title, about, reason
  jq -n --arg id "$2" --arg title "$3" --arg about "$4" --arg reason "$5" \
    '{id: $id, title: $title, about: $about, state: "failed", checked: 0,
      reason: {text: $reason, args: ["terraform"]}}' >"$1"
}
if [ -n "${DRIFT_REPORT+set}" ]; then
  drift_json="${DRIFT_REPORT%.md}.json"
  if [ -s "$drift_json" ] && jq -e '.sections | type == "array"' "$drift_json" >/dev/null 2>&1; then
    cp "$drift_json" "$work/3-drift.json"
  else
    not_run "$work/3-drift.json" drift "Terraform drift" "The nightly read-only plan of each root against GitHub." \
      "the nightly drift check did not report in the last 26 hours: look at the last scheduled run of {0}, or run it by hand with the drift input"
  fi
fi
if [ -n "${HYGIENE_REPORT+set}" ]; then
  if [ -s "$HYGIENE_REPORT" ] && jq -e '.sections | type == "array"' "$HYGIENE_REPORT" >/dev/null 2>&1; then
    cp "$HYGIENE_REPORT" "$work/4-hygiene.json"
  else
    not_run "$work/4-hygiene.json" live "Live checks" "What GitHub has against the files, read by the nightly drift job." \
      "the nightly drift job left no live checks in the last 26 hours: its warning in the last scheduled run of {0} says why"
  fi
fi

repo="${GITHUB_REPOSITORY:-}"
python3 scripts/hygiene-render.py --out "$report" --marker daily-check ${ORGANIZATION:+--org "$ORGANIZATION"} \
  --docs-url "${repo:+https://github.com/${repo}/blob/main/}docs/operations/daily-check.md" "$work"/*.json
