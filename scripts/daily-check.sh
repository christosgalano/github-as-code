#!/usr/bin/env bash
# The daily check: the policy over every file in config/ (scripts/check-config.sh), and the dates the policy only warns about,
# so a date passing is caught without a pull request: an external's `review_due`, a member's `ends`, a repository exception's
# `exception_ends` (and an App's), each within EXPIRY_WARN_DAYS days or already past. A `review_due` is a reminder only: it never removes a
# grant. Writes a Markdown report to the file it is given and prints
# the result on stdout: fail (the policy fails, or a check could not run), warn (the policy passes; a date is near or past, or the
# nightly drift check found drift, could not tell, or did not report) or pass. It reads files only and always exits 0 once it has a result; the caller decides.
#
# Usage: scripts/daily-check.sh <report-file>
# Environment: EXPIRY_WARN_DAYS (default: limits.warn_days in policy/data/limits.yaml, the number the policy warns at), GITHUB_REPOSITORY and GITHUB_SHA (only for the report's links),
#   DRIFT_REPORT (optional: the nightly drift report, scripts/drift-report.sh; set but missing means the drift check did not report),
#   CHECK_CONFIG (the policy script, default scripts/check-config.sh), EXTERNALS_DIR, MEMBERS_DIR, REPOS_DIR and APPS_DIR
#   (default config/externals, config/members, config/repos), TODAY (YYYY-MM-DD, default today in UTC).
# Needs: conftest, jq.
set -euo pipefail

report="${1:?usage: scripts/daily-check.sh <report-file>}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

warn_days="${EXPIRY_WARN_DAYS:-$(awk '/^ *warn_days:/ { print $2; exit }' policy/data/limits.yaml 2>/dev/null)}"
today="${TODAY:-$(date -u +%F)}"
check="${CHECK_CONFIG:-scripts/check-config.sh}"
max_listed=50

[[ "$warn_days" =~ ^[0-9]+$ ]] || { echo "EXPIRY_WARN_DAYS, or limits.warn_days in policy/data/limits.yaml, must be a whole number of days" >&2; exit 2; }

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

# Dates that are due or end something, from the files themselves: kind, name, date, days left (negative once passed), one tab-separated
# line each (or ERROR and a message when a directory could not be read). The policy only warns about these, so this is where they surface.
dates() { # kind, directory, name field, date field
  local files=() f parsed
  for f in "$2"/*.yaml; do [ -e "$f" ] && files+=("$f"); done
  [ "${#files[@]}" -gt 0 ] || return 0
  if parsed="$(conftest parse "${files[@]}" 2>&1)"; then
    jq -r --argjson warn "$warn_days" --arg today "$today" --arg kind "$1" --arg name "$3" --arg field "$4" '
      ($today | strptime("%Y-%m-%d") | mktime) as $t
      | to_entries[] | .value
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

# The nightly drift check (terraform.yml, job drift), when the caller gives its report: none, found, incomplete, or missing.
drift=""
if [ -n "${DRIFT_REPORT+set}" ]; then
  drift=missing
  if [ -s "$DRIFT_REPORT" ]; then
    drift="$(head -n 1 "$DRIFT_REPORT" | sed -nE 's/^<!-- drift: (none|found|incomplete) -->$/\1/p')"
    [ -n "$drift" ] || drift=incomplete
  fi
fi

status=pass
if [ "$code" -ne 0 ] || [ "$count" -gt 0 ] || [ -n "$expiry_error" ]; then
  status=fail
elif [ -n "$ending" ] || { [ -n "$drift" ] && [ "$drift" != none ]; }; then
  status=warn
fi

repo="${GITHUB_REPOSITORY:-}"
sha="${GITHUB_SHA:-}"
{
  echo "<!-- daily-check -->"
  echo "Daily check of \`config/\` on ${today}${sha:+, commit \`${sha:0:7}\`}. This issue is kept up to date by the check and closes itself when it passes."
  echo
  echo "### Policy"
  echo
  if [ "$count" -gt 0 ]; then
    echo "${count} failing:"
    echo
    echo '```text'
    head -n "$max_listed" <<<"$failures"
    echo '```'
    [ "$count" -gt "$max_listed" ] && echo "(${max_listed} of ${count} shown; run \`scripts/check-config.sh\` for all.)"
  elif [ "$code" -ne 0 ]; then
    echo "\`scripts/check-config.sh\` failed without naming a rule; the end of its output:"
    echo
    echo '```text'
    tail -n 20 <<<"$output" | clean
    echo '```'
  else
    echo "Passes."
  fi
  [ -n "$summary" ] && { echo; echo "Result: ${summary}. Warnings are advice and the known debt in \`policy/data/ignores.yaml\`; they are not listed."; }
  echo
  echo "### Access reviews and end dates"
  echo
  if [ -n "$expiry_error" ]; then
    echo "$expiry_error"
  elif [ -z "$ending" ]; then
    echo "No review is due and nothing ends within ${warn_days} days."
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
        echo "| ${kind} | \`${name}\` | ${means} | ${date} | ${days} |"
      done <<<"$1"
    }
    has_kind() { grep -q "^$2"$'\t' <<<"$1"; } # a list, a kind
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
  fi
  if [ -n "$drift" ]; then
    echo
    if [ "$drift" = missing ]; then
      echo "### Drift"
      echo
      echo "The nightly drift check did not report in the last 20 hours. Look at the last scheduled run of \`terraform\`, or run it by hand with the drift input."
    else
      tail -n +2 "$DRIFT_REPORT"
    fi
  fi
  echo
  echo "What to do: [the daily check](${repo:+https://github.com/${repo}/blob/main/}docs/operations/daily-check.md)."
} >"$report"

echo "$status"
