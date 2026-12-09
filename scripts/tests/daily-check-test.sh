#!/usr/bin/env bash
# Tests scripts/daily-check.sh (a stub policy script, real conftest parse over made-up externals, members and repositories) and scripts/daily-issue.sh
# (a stub `gh` that records its calls), so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/externals" "$tmp/members" "$tmp/repos" "$tmp/none"

status=0
check() { # name, expected, actual
  if [ "$2" != "$3" ]; then echo "daily-check test failed: $1 (wanted '$2', got '$3')"; status=1; fi
}
has() { # name, file, text
  if ! grep -qF -- "$3" "$2"; then echo "daily-check test failed: $1 (no '$3' in $2)"; status=1; fi
}
hasnt() { # name, file, text
  if grep -qF -- "$3" "$2"; then echo "daily-check test failed: $1 ('$3' is in $2)"; status=1; fi
}

# --- daily-check.sh ---------------------------------------------------------------------------------------------------------

cat >"$tmp/pass-policy" <<'STUB'
#!/usr/bin/env bash
echo "WARN - config/repos/x.yaml - github.repository - add a description"
echo
echo "12 tests, 11 passed, 1 warning, 0 failures, 0 exceptions"
STUB
cat >"$tmp/fail-policy" <<'STUB'
#!/usr/bin/env bash
echo "FAIL - Combined - github.access - member-is-identified: old-login is missing email"
echo 'FAIL - config/teams/a.yaml - github.team - team a is wrong ```'
echo
echo "12 tests, 10 passed, 0 warnings, 2 failures, 0 exceptions"
exit 1
STUB
cat >"$tmp/crash-policy" <<'STUB'
#!/usr/bin/env bash
echo "conftest: cannot read the policy"
exit 3
STUB
chmod +x "$tmp"/*-policy

report="$tmp/report.md"
run_check() { # policy script, externals, members, repositories and Apps directories (the last three default to none)
  CHECK_CONFIG="$1" EXTERNALS_DIR="$2" MEMBERS_DIR="${3:-$tmp/none}" REPOS_DIR="${4:-$tmp/none}" APPS_DIR="${5:-$tmp/none}" \
    TODAY=2026-11-17 EXPIRY_WARN_DAYS=14 "$root/scripts/daily-check.sh" "$report"
}

check "no externals, passing policy" "pass" "$(run_check "$tmp/pass-policy" "$tmp/none")"
has "the passing report says so" "$report" "Passes."
has "the report keeps the marker the issue starts with" "$report" "<!-- daily-check -->"

printf 'login: soon\nreview_due: 2026-11-20\n' >"$tmp/externals/soon.yaml"
printf 'login: later\nreview_due: 2027-03-01\n' >"$tmp/externals/later.yaml"
printf 'login: gone\nreview_due: 2026-11-01\n' >"$tmp/externals/gone.yaml"
printf 'login: undated\nreason: none\n' >"$tmp/externals/undated.yaml"
# A file still carrying the old `expires` is not a review date.
printf 'login: legacy\nexpires: 2026-11-01\n' >"$tmp/externals/legacy.yaml"
check "a review date within 14 days, or past, is a warning" "warn" "$(run_check "$tmp/pass-policy" "$tmp/externals")"
has "the near review is listed" "$report" "| External | \`soon\` | review due | 2026-11-20 | 3 |"
has "the overdue review is listed, with negative days" "$report" "| External | \`gone\` | review due | 2026-11-01 | -16 |"
hasnt "a far review date is not listed" "$report" "later"
hasnt "a file without a date is not listed" "$report" "undated"
# shellcheck disable=SC2016  # backticks in a regex, not a command
check "the ended come first, soonest passed first" "gone" "$(grep -oE '`(gone|soon)`' "$report" | head -n 1 | tr -d '`')"
has "what is overdue is under Act now" "$report" "Act now: these are overdue or have ended"
has "an overdue review says nothing is removed" "$report" "Nothing is removed automatically"
hasnt "an overdue review never says it is left out of the apply" "$report" "left out of the next apply"
hasnt "an overdue review never says to delete the file" "$report" "delete the file"
hasnt "the old expires is not read" "$report" "legacy"
hasnt "the known debt is not pointed at legacy.yaml" "$report" "legacy.yaml"
has "the known debt is pointed at ignores.yaml" "$report" "policy/data/ignores.yaml"
has "what is coming has its own heading" "$report" "Due or ending within 14 days"

# The window defaults to limits.warn_days in policy/data/limits.yaml, which the policy warns at; the environment overrides it.
limit="$(awk '/^ *warn_days:/ { print $2; exit }' "$root/policy/data/limits.yaml")"
[[ "$limit" =~ ^[0-9]+$ ]] || { echo "daily-check test failed: policy/data/limits.yaml has no whole-number warn_days"; status=1; }
env -u EXPIRY_WARN_DAYS CHECK_CONFIG="$tmp/pass-policy" EXTERNALS_DIR="$tmp/externals" MEMBERS_DIR="$tmp/none" REPOS_DIR="$tmp/none" TODAY=2026-11-17 \
  "$root/scripts/daily-check.sh" "$report" >/dev/null
has "the window defaults to limits.warn_days" "$report" "Due or ending within ${limit} days"
CHECK_CONFIG="$tmp/pass-policy" EXTERNALS_DIR="$tmp/externals" MEMBERS_DIR="$tmp/none" REPOS_DIR="$tmp/none" TODAY=2026-11-17 EXPIRY_WARN_DAYS=2 \
  "$root/scripts/daily-check.sh" "$report" >/dev/null
hasnt "EXPIRY_WARN_DAYS overrides it" "$report" "\`soon\`"

# A member's ends and a repository's exception_ends are listed the same way; a date of today counts as ended, as in the policy.
printf 'login: leaver\ntype: contractor\nends: 2026-11-10\n' >"$tmp/members/leaver.yaml"
printf 'login: leaving\ntype: contractor\nends: 2026-11-25\n' >"$tmp/members/leaving.yaml"
printf 'login: today\ntype: contractor\nends: 2026-11-17\n' >"$tmp/members/today.yaml"
printf 'login: staying\ntype: contractor\nends: 2027-06-30\n' >"$tmp/members/staying.yaml"
printf 'login: employee\ntype: employee\n' >"$tmp/members/employee.yaml"
printf 'name: old-exception\nexception_ends: 2026-11-02\n' >"$tmp/repos/old-exception.yaml"
printf 'name: new-exception\nexception_ends: 2026-11-30\n' >"$tmp/repos/new-exception.yaml"
printf 'name: far-exception\nexception_ends: 2027-01-31\n' >"$tmp/repos/far-exception.yaml"
printf 'name: plain\nteam: a\n' >"$tmp/repos/plain.yaml"
check "a member and a repository exception that end make a warning" "warn" "$(run_check "$tmp/pass-policy" "$tmp/none" "$tmp/members" "$tmp/repos")"
has "a member whose date passed is listed" "$report" "| Member | \`leaver\` | ends | 2026-11-10 | -7 |"
has "a member whose date is today counts as ended" "$report" "| Member | \`today\` | ends | 2026-11-17 | 0 |"
has "a member whose date is near is listed" "$report" "| Member | \`leaving\` | ends | 2026-11-25 | 8 |"
has "an exception that ended is listed" "$report" "| Repository | \`old-exception\` | exception ends | 2026-11-02 | -15 |"
has "an exception that ends soon is listed" "$report" "| Repository | \`new-exception\` | exception ends | 2026-11-30 | 13 |"
hasnt "a far member date is not listed" "$report" "staying"
hasnt "a far exception date is not listed" "$report" "far-exception"
hasnt "a member with no date is not listed" "$report" "employee"

hasnt "a repository with no exception is not listed" "$report" "plain"
# shellcheck disable=SC2016  # backticks in a regex, not a command
check "the list is in date order, what has ended first" "old-exception leaver today leaving new-exception" \
  "$(grep -oE '^\| [A-Za-z]+ \| `[a-z-]+`' "$report" | sed -E 's/.*`([a-z-]+)`/\1/' | tr '\n' ' ' | sed 's/ $//')"

# An App's exception_ends is listed too.
mkdir -p "$tmp/apps"
printf 'slug: personal-app\nexception: owned by a personal account\nexception_ends: 2026-11-20\n' >"$tmp/apps/personal-app.yaml"
printf 'slug: later-app\nexception: x\nexception_ends: 2027-05-27\n' >"$tmp/apps/later-app.yaml"
check "an App exception that ends soon makes a warning" "warn" "$(run_check "$tmp/pass-policy" "$tmp/none" "$tmp/none" "$tmp/none" "$tmp/apps")"
has "it is listed" "$report" "| App | \`personal-app\` | App exception ends | 2026-11-20 | 3 |"
hasnt "a far App date is not listed" "$report" "later-app"
# A directory with one file: conftest parses a lone file differently, and it must still be read.
mkdir -p "$tmp/one-member"
printf 'login: alone\ntype: contractor\nends: 2026-11-20\n' >"$tmp/one-member/alone.yaml"
check "a single dated file is read" "warn" "$(run_check "$tmp/pass-policy" "$tmp/none" "$tmp/one-member")"
has "and listed" "$report" "| Member | \`alone\` | ends | 2026-11-20 | 3 |"
check "an ended member makes the run a warning, not a failure" "warn" "$(run_check "$tmp/pass-policy" "$tmp/none" "$tmp/members")"
check "an end that is far away is a pass" "pass" "$(run_check "$tmp/pass-policy" "$tmp/none" "$tmp/members-none")"
printf 'login: [unterminated\n' >"$tmp/members/broken.yaml"
check "a directory that cannot be read fails" "fail" "$(run_check "$tmp/pass-policy" "$tmp/none" "$tmp/members")"
has "and says which" "$report" "The member dates could not be read"
rm "$tmp/members/broken.yaml"

check "a failing policy fails" "fail" "$(run_check "$tmp/fail-policy" "$tmp/none")"
has "the failure is listed" "$report" "member-is-identified: old-login is missing email"
has "the count is given" "$report" "2 failing:"
hasnt "a line cannot close the code fence" "$report" 'wrong ```'
check "a policy that crashes without naming a rule fails" "fail" "$(run_check "$tmp/crash-policy" "$tmp/none")"
has "the end of its output is shown" "$report" "cannot read the policy"

code=0
EXPIRY_WARN_DAYS=soon "$root/scripts/daily-check.sh" "$report" >/dev/null 2>&1 || code=$?
check "a window that is not a number is refused" "2" "$code"


# The headline: the verdict, the counts, the read-only note with the run, and the link to what to do.
GITHUB_REPOSITORY=example-org/example-repo GITHUB_RUN_ID=42 ORGANIZATION=example-org run_check "$tmp/pass-policy" "$tmp/none" >/dev/null
check "the marker, then the verdict" "<!-- daily-check -->|**Passed**: every check ran and found nothing to act on." \
  "$(head -n 2 "$report" | tr '\n' '|' | sed 's/|$//')"
check "the counts: the policy's tests, nothing found, nothing unread" "12 checked, 0 findings, 0 unreadable" "$(sed -n 3p "$report")"
has "the note says it is read-only, names the organisation and links the run" "$report" \
  "> Read-only report of \`example-org\`. It never changes the organisation. [The run](https://github.com/example-org/example-repo/actions/runs/42)."
has "the callout is a note" "$report" "> [!NOTE]"
has "what to do links the page" "$report" "[the hygiene report](https://github.com/example-org/example-repo/blob/main/docs/operations/daily-check.md)"
has "each section starts with what it compares" "$report" "The policy (\`scripts/check-config.sh\`) over every file in \`config/\`."

# The nightly drift report (DRIFT_REPORT, with its sections in the .json next to it, as scripts/drift-report.sh writes them) and the
# live checks (HYGIENE_REPORT); without the variables there are no such sections at all.
drift_check() { # drift report file (may be missing), live checks file (optional)
  env DRIFT_REPORT="$1" ${2:+"HYGIENE_REPORT=$2"} CHECK_CONFIG="$tmp/pass-policy" EXTERNALS_DIR="$tmp/none" MEMBERS_DIR="$tmp/none" \
    REPOS_DIR="$tmp/none" APPS_DIR="$tmp/none" TODAY=2026-11-17 EXPIRY_WARN_DAYS=14 "$root/scripts/daily-check.sh" "$report"
}
drift_report() { # name, identity result, identity changes, repos result, repos changes, today's rules
  IDENTITY="$2" IDENTITY_CHANGES="$3" REPOS="$4" REPOS_CHANGES="$5" DRIFT_JSON="$tmp/$1.json" \
    "$root/scripts/drift-report.sh" "$tmp/rules-before.json" "$6" >"$tmp/$1.md"
}
echo '[{"repo": "a", "branch": "main", "rules": [{"type": "deletion", "parameters": {}}]}]' >"$tmp/rules-before.json"
echo '[{"repo": "a", "branch": "main", "rules": []}]' >"$tmp/rules-changed.json"
check "without DRIFT_REPORT, no drift section" "pass" "$(run_check "$tmp/pass-policy" "$tmp/none")"
hasnt "and no drift heading" "$report" "### Terraform drift"
drift_report drift-none success false success false "$tmp/rules-before.json"
check "no drift passes" "pass" "$(drift_check "$tmp/drift-none.md")"
has "each root has its line" "$report" "- \`identity\`: no drift."
has "org is said not to be planned at night" "$report" "- \`org\`: not planned at night"
has "the branch rules are compared" "$report" "No change on any default branch."
check "the plans and the rules are counted" "15 checked, 0 findings, 0 unreadable" "$(sed -n 3p "$report")"
drift_report drift-found success false success true "$tmp/rules-before.json"
check "drift on a root fails" "fail" "$(drift_check "$tmp/drift-found.md")"
check "and says where" "**Failed**: drift in \`repos\`. This needs action." "$(sed -n 2p "$report")"
has "with the finding" "$report" "- \`repos\`: **changes pending**"
drift_report drift-rules success false success false "$tmp/rules-changed.json"
check "a branch rule that changed is a finding to look at" "warn" "$(drift_check "$tmp/drift-rules.md")"
check "named in the verdict" "**Needs a look**: findings in Branch rules." "$(sed -n 2p "$report")"
has "with the rules table" "$report" "| \`a\` | deletion | - |"
drift_report drift-incomplete failure "" success false "$tmp/rules-before.json"
check "a plan that did not finish means the check could not run: fail" "fail" "$(drift_check "$tmp/drift-incomplete.md")"
has "saying so" "$report" "Could not run: a plan did not finish"
check "no report from the drift check fails" "fail" "$(drift_check "$tmp/no-such-report.md")"
has "saying it did not report" "$report" "the nightly drift check did not report in the last 26 hours"
check "and counts it as unreadable" "12 checked, 0 findings, 1 unreadable" "$(sed -n 3p "$report")"
printf '<!-- drift: none -->\n' >"$tmp/drift-old.md"
check "a report without its sections did not report" "fail" "$(drift_check "$tmp/drift-old.md")"
check "a failing policy still fails, whatever the drift" "fail" "$(DRIFT_REPORT="$tmp/drift-none.md" run_check "$tmp/fail-policy" "$tmp/none")"

# The live checks: findings and a section that could not be read need a look; a missing report could not run.
cat >"$tmp/live.json" <<'JSON'
{"org": "example-org", "sections": [
 {"id": "unmanaged", "title": "Repositories with no file", "about": "Repositories against files.", "state": "findings", "checked": 3,
  "findings": [{"name": "no-file", "note": "no file in {0}", "args": ["config/repos/"]}]},
 {"id": "team_grants", "title": "Team grants that differ from the files", "about": "Teams against access.", "state": "unreadable",
  "checked": 0, "reason": {"text": "GitHub answered {1} to {0}", "args": ["GET /repos/{owner}/{repo}/teams", "HTTP 403"]}},
 {"id": "owners", "title": "Owners", "about": "Owners against owners.yaml.", "state": "clean", "checked": 2, "clean": "All match."}
]}
JSON
check "live findings and an unread section need a look" "warn" "$(drift_check "$tmp/drift-none.md" "$tmp/live.json")"
check "the verdict names both" "**Needs a look**: findings in Repositories with no file; Team grants that differ from the files could not be read." \
  "$(sed -n 2p "$report")"
check "the counts add every section" "20 checked, 1 findings, 1 unreadable" "$(sed -n 3p "$report")"
# Golden: the order is failing, then to look at, then clean; each section is its sentence and then its result.
sed -n '/^### Repositories with no file$/,/^### Policy$/p' "$report" >"$tmp/got.md"
cat >"$tmp/want.md" <<'MD'
### Repositories with no file

Repositories against files.

- `no-file`: no file in `config/repos/`

### Team grants that differ from the files

Teams against access.

Not read: GitHub answered `HTTP 403` to `GET /repos/{owner}/{repo}/teams`

### Policy
MD
if ! diff -u "$tmp/want.md" "$tmp/got.md"; then echo "daily-check test failed: the rendering of the live sections"; status=1; fi
check "the clean sections come last, Owners after the policy and the plans" "Policy|Access reviews and end dates|Terraform drift|Branch rules|Owners" \
  "$(sed -n '/^### Policy$/,$p' "$report" | sed -n 's/^### //p' | tr '\n' '|' | sed 's/|$//')"
check "no live report fails" "fail" "$(drift_check "$tmp/drift-none.md" "$tmp/no-such-live.json")"
check "saying the live checks could not run" "**Failed**: Live checks could not run. This needs action." "$(sed -n 2p "$report")"

# A long list folds after ten, a very long one is cut with a count, and the body stays under GitHub's limit for an issue.
python3 - "$tmp/long.json" <<'PY'
import json, sys
many = lambda n, w: [{"name": f"repo-{i:05d}-" + "x" * w, "note": "no file in {0}", "args": ["config/repos/"]} for i in range(n)]
sections = [{"id": f"s{k}", "title": f"Section {k}", "about": "Long.", "state": "findings", "checked": 3000, "findings": many(3000, 80)}
            for k in range(12)]
json.dump({"sections": [{"id": "short", "title": "Short", "about": "Short.", "state": "findings", "checked": 12,
                         "findings": many(12, 1)}] + sections}, open(sys.argv[1], "w"))
PY
check "a long report still needs a look" "warn" "$(drift_check "$tmp/drift-none.md" "$tmp/long.json")"
check "it stays under 65536 characters" "yes" "$(python3 -c 'import sys; print("yes" if len(open(sys.argv[1], encoding="utf-8").read()) < 65536 else "no")' "$report")"
has "twelve items fold the last two" "$report" "<details><summary>2 more</summary>"
has "a list of thousands is cut with a count" "$report" "And 2900 more, not listed here"
has "sections that do not fit keep their heading and a note" "$report" "Not shown: the report is at GitHub's size limit for an issue (3000 findings)."
check "every finding is counted, shown or not" "36012 findings" "$(sed -n 3p "$report" | grep -oE '[0-9]+ findings')"

# --- daily-issue.sh ---------------------------------------------------------------------------------------------------------

# The stub: `api` answers HAS_ISSUES, `issue list` answers OPEN, and every other call is recorded in $LOG.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
  "api repos/example-org/example-repo") echo "$HAS_ISSUES" ;;
  "issue list") echo "$OPEN" ;;
  *) echo "$*" >>"$LOG" ;;
esac
STUB
chmod +x "$tmp/bin/gh"

issue() { # status, issues enabled, open issue number (empty for none)
  : >"$tmp/log"
  : >"$tmp/summary"
  PATH="$tmp/bin:$PATH" LOG="$tmp/log" HAS_ISSUES="$2" OPEN="$3" STATUS="$1" REPORT="the report" \
    GITHUB_REPOSITORY=example-org/example-repo GITHUB_STEP_SUMMARY="$tmp/summary" GITHUB_RUN_ID=42 \
    "$root/scripts/daily-issue.sh" >/dev/null
}

issue fail true ""
has "a failure with no issue opens one" "$tmp/log" "issue create --repo example-org/example-repo --label daily-check --title Organisation hygiene: failed --body the report"
has "the label is made first" "$tmp/log" "label create daily-check"
has "the report is the job summary" "$tmp/summary" "the report"

issue warn true 7
has "an open issue is updated, with the title for the state" "$tmp/log" "issue edit 7 --repo example-org/example-repo --title Organisation hygiene: needs a look --body the report"
hasnt "and no second one is opened" "$tmp/log" "issue create"

issue pass true 7
has "a pass comments on the open issue" "$tmp/log" "issue comment 7 --repo example-org/example-repo --body The hygiene report passes again (https://github.com/example-org/example-repo/actions/runs/42)."
has "and closes it" "$tmp/log" "issue close 7"

issue pass true ""
check "a pass with no issue does nothing" "" "$(cat "$tmp/log")"

issue fail false ""
check "with issues off nothing is written but the summary" "" "$(cat "$tmp/log")"
has "the summary still holds the report" "$tmp/summary" "the report"

issue fail true ""
has "the label says what it is for" "$tmp/log" "label create daily-check --repo example-org/example-repo --color d93f0b --description The organisation's daily hygiene report"

[ "$status" -eq 0 ] && echo "daily-check: the hygiene report has its verdict, counts and sections in order, with failures, dates, drift and live findings, and the one labelled issue is opened, updated and closed as the result changes"
exit "$status"
