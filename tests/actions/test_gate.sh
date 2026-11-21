#!/usr/bin/env bash
# terraform-gate action: gate.sh over canned results.
# shellcheck disable=SC2016 # the backticks in the expected text are Markdown, not commands
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-gate/gate.sh"
WORK="$(new_tmp)"

gate() { # <name> <results> [env...]: summary in $WORK/<name>.md, console in $WORK/<name>.console
  local name="$1" results="$2"
  shift 2
  : >"${WORK}/${name}.md"
  env GITHUB_STEP_SUMMARY="${WORK}/${name}.md" RESULTS="${results}" "$@" "${script}" >"${WORK}/${name}.console" 2>&1
}

bytes_of() { wc -c <"$1" | tr -d ' '; }

if gate pass "$(printf 'lint-and-test=success\ntrivy=success\n')"; then pass "all jobs succeeded"; else fail "all jobs succeeded" "$(cat "${WORK}/pass.console")"; fi
assert_eq "pass: a heading and one line of totals, nothing else" $'### gate\n\nPassed: all 2 jobs succeeded.' "$(cat "${WORK}/pass.md")"
assert_not_contains "pass: no table" "$(cat "${WORK}/pass.md")" "| Job"
assert_not_contains "pass: no run link" "$(cat "${WORK}/pass.md")" "Run:"
gate one "lint-and-test=success"
assert_contains "pass: one job" "$(cat "${WORK}/one.md")" "Passed: the job succeeded."
gate named "a=success" NAME=checks
assert_contains "the heading carries the name of the gate" "$(cat "${WORK}/named.md")" '### gate: `checks`'
gate unnamed "a=success" NAME=
assert_eq "an empty name is the plain heading" "### gate" "$(head -1 "${WORK}/unnamed.md")"
gate skip "a=success b=skipped" || true
assert_contains "skipped: shown as allowed, not as a warning" "$(cat "${WORK}/skip.md")" 'Passed: 1 of 2 jobs succeeded, 1 skipped (allowed): `b`.'
gate allskip "a=skipped b=skipped"
assert_contains "all skipped: Skipped:, not Passed:" "$(cat "${WORK}/allskip.md")" "Skipped: all 2 jobs were skipped, which this gate allows."

if gate oneline "lint-and-test=success trivy=success"; then pass "pairs may be blank separated"; else fail "pairs may be blank separated" "$(cat "${WORK}/oneline.console")"; fi

if gate failed "$(printf 'lint-and-test=failure\ntrivy=success\n')" GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=5; then fail "a failed job fails the gate"; else pass "a failed job fails the gate"; fi
assert_contains "failed: names the job on the console" "$(cat "${WORK}/failed.console")" "::error::terraform-gate: not passing: lint-and-test (failure)"
assert_contains "failed: verdict with the counts" "$(cat "${WORK}/failed.md")" 'Failed: 1 of 2 jobs did not pass: `lint-and-test` (failure).'
assert_contains "failed: what else passed" "$(cat "${WORK}/failed.md")" "Other jobs: 1 succeeded."
assert_contains "failed: where to look" "$(cat "${WORK}/failed.md")" "Open the failed jobs of this run"
assert_contains "failed: the run link" "$(cat "${WORK}/failed.md")" "Run: https://github.com/o/r/actions/runs/5"
gate nolink "lint-and-test=failure" || true
assert_not_contains "failed: no link without a run" "$(cat "${WORK}/nolink.md")" "Run:"
gate failnamed "lint-and-test=failure" NAME=units || true
assert_contains "failed: the heading carries the name too" "$(cat "${WORK}/failnamed.md")" '### gate: `units`'

if gate cancelled "lint-and-test=cancelled"; then fail "a cancelled job fails the gate"; else pass "a cancelled job fails the gate"; fi
assert_contains "cancelled: said as cancelled" "$(cat "${WORK}/cancelled.md")" '`lint-and-test` (cancelled)'

if gate both "$(printf 'a=failure\nb=cancelled\nc=success\n')"; then fail "several bad jobs fail the gate"; else pass "several bad jobs fail the gate"; fi
assert_contains "several: all named, with the count" "$(cat "${WORK}/both.md")" 'Failed: 2 of 3 jobs did not pass: `a` (failure), `b` (cancelled).'

# A skip passes only while allow-skipped is exactly true, and a refused skip is not called a failure.
skipped="$(printf 'lint-and-test=success\ntrivy=skipped\n')"
if gate skipped "${skipped}"; then pass "a skipped job is fine by default"; else fail "a skipped job is fine by default" "$(cat "${WORK}/skipped.console")"; fi
if gate noskip "${skipped}" ALLOW_SKIPPED=false; then fail "allow-skipped false fails on a skipped job"; else pass "allow-skipped false fails on a skipped job"; fi
assert_contains "no skip: says it was skipped, not allowed" "$(cat "${WORK}/noskip.md")" '`trivy` (skipped, not allowed)'
assert_not_contains "no skip: not called failed" "$(cat "${WORK}/noskip.md")" "(failure)"
assert_contains "no skip: explains that it did not run" "$(cat "${WORK}/noskip.md")" "It did not run"
for v in no False 0; do
  if gate "allow-${v}" "${skipped}" ALLOW_SKIPPED="${v}"; then fail "allow-skipped '${v}' is not true, so a skip fails"; else pass "allow-skipped '${v}' is not true, so a skip fails"; fi
done
if gate allowtrue "${skipped}" ALLOW_SKIPPED=true; then pass "allow-skipped true allows a skip"; else fail "allow-skipped true allows a skip"; fi

# A job without a result (an expression that came out empty) is not a pass, and is not said to have failed.
if gate noresult "lint-and-test="; then fail "a job without a result fails the gate"; else pass "a job without a result fails the gate"; fi
assert_contains "no result: says so" "$(cat "${WORK}/noresult.md")" '`lint-and-test` (no result)'
assert_not_contains "no result: not called failed" "$(cat "${WORK}/noresult.md")" "(failure)"
if gate weird "lint-and-test=maybe"; then fail "an unknown result fails the gate"; else pass "an unknown result fails the gate"; fi
assert_contains "invalid value: says which" "$(cat "${WORK}/weird.md")" "(invalid result value 'maybe')"
assert_not_contains "invalid value: not called failed" "$(cat "${WORK}/weird.md")" "(failure)"
if gate upper "a=Success"; then fail "only the literal success passes"; else pass "only the literal success passes"; fi
# An invalid value with Markdown in it cannot break the report or inject an annotation.
if gate evil 'a=x|`y`::error::z' GITHUB_RUN_ID=1 GITHUB_REPOSITORY=o/r; then fail "a hostile value fails the gate"; else pass "a hostile value fails the gate"; fi
assert_not_contains "hostile value: a pipe is escaped in the summary" "$(cat "${WORK}/evil.md")" "x|"
assert_eq "hostile value: one annotation, at the start of its line" "1" "$(grep -c '^::error::' "${WORK}/evil.console")"

# Input that is not a list of pairs is refused, not guessed at.
if gate nothing "   "; then fail "no results is refused"; else pass "no results is refused"; fi
assert_contains "no results: message" "$(cat "${WORK}/nothing.console")" "no results given"
if gate notpairs "lint-and-test"; then fail "a name without a result is refused"; else pass "a name without a result is refused"; fi
assert_contains "not pairs: message" "$(cat "${WORK}/notpairs.console")" "results must be job=result pairs"
if gate badname 'a;b=success'; then fail "a bad job name is refused"; else pass "a bad job name is refused"; fi

# A glob character is not expanded against the filesystem.
mkdir -p "${WORK}/g" && touch "${WORK}/g/x=success"
if (cd "${WORK}/g" && gate star "*=success"); then fail "a glob in the results is refused"; else pass "a glob in the results is refused"; fi

# Many jobs (a large matrix, as one list): the success report stays one line, however many.
big="$(for n in $(seq 1 300); do echo "unit-${n}=success"; done)"
if gate big "${big}"; then pass "300 jobs pass"; else fail "300 jobs pass" "$(tail -3 "${WORK}/big.console")"; fi
assert_eq "300 jobs: the report is still a heading and one line" $'### gate\n\nPassed: all 300 jobs succeeded.' "$(cat "${WORK}/big.md")"
bigskip="$(for n in $(seq 1 300); do echo "unit-${n}=success"; done; for n in $(seq 1 50); do echo "skip-${n}=skipped"; done)"
gate bigskip "${bigskip}"
assert_contains "300 jobs and 50 skipped: the totals, the names bounded" "$(cat "${WORK}/bigskip.md")" 'Passed: 300 of 350 jobs succeeded, 50 skipped (allowed): `skip-1`'
assert_contains "300 jobs and 50 skipped: and how many more" "$(cat "${WORK}/bigskip.md")" "and 45 more."
assert_eq "300 jobs and 50 skipped: no table" "0" "$(grep -c '^|' "${WORK}/bigskip.md" || true)"

# Many failures: a bounded verdict with the complete counts, a table within the budget, the full list in the step log.
many="$(for n in $(seq 1 12); do echo "unit-${n}=failure"; done; echo ok=success)"
gate many "${many}" || true
assert_contains "12 failures: the verdict counts all of them" "$(cat "${WORK}/many.md")" "Failed: 12 of 13 jobs did not pass:"
assert_contains "12 failures: the names are bounded" "$(cat "${WORK}/many.md")" "and 7 more."
assert_contains "12 failures: the table has the rest" "$(cat "${WORK}/many.md")" '| `unit-12` | failure |'
assert_contains "12 failures: the table is a fold that is open" "$(cat "${WORK}/many.md")" "<details open><summary>Not passing (12)</summary>"
assert_eq "12 failures: the fold is closed" "1" "$(grep -c '^</details>' "${WORK}/many.md")"
assert_contains "12 failures: the step log lists every job" "$(cat "${WORK}/many.console")" "terraform-gate: not passing: unit-12: failure"
assert_eq "12 failures: one annotation, bounded" "1" "$(grep -c '^::error::' "${WORK}/many.console")"
assert_contains "12 failures: the annotation says how many more" "$(grep '^::error::' "${WORK}/many.console")" "and 7 more"
# The results arrive in one environment variable, which Linux limits to 128 KiB: about 2000 jobs, the most a gate can be given.
huge="$(for n in $(seq 1 2000); do echo "a-rather-long-job-name-for-a-unit-${n}=failure"; done)"
gate huge "${huge}" GITHUB_RUN_ID=1 GITHUB_REPOSITORY=o/r || true
if [ "$(bytes_of "${WORK}/huge.md")" -le 400000 ]; then pass "2000 failures: the summary is within 400,000 bytes ($(bytes_of "${WORK}/huge.md"))"; else fail "2000 failures: the summary is within 400,000 bytes ($(bytes_of "${WORK}/huge.md"))"; fi
assert_contains "2000 failures: the complete count" "$(cat "${WORK}/huge.md")" "Failed: 2000 of 2000 jobs did not pass:"
assert_contains "2000 failures: the fold counts them all" "$(cat "${WORK}/huge.md")" "<summary>Not passing (2000)</summary>"
assert_eq "2000 failures: the fold is closed" "1" "$(grep -c '^</details>' "${WORK}/huge.md")"
assert_eq "2000 failures: the run link is kept" "1" "$(grep -c '^Run: https://github.com/o/r/actions/runs/1$' "${WORK}/huge.md")"
assert_contains "2000 failures: the step log has the last one" "$(cat "${WORK}/huge.console")" "not passing: a-rather-long-job-name-for-a-unit-2000: failure"

finish
