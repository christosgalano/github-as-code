#!/usr/bin/env bash
# terraform-lint-and-test action: lint-and-test.sh over several directories with real terraform and tflint. Skipped without
# tflint; test_lint_and_test.sh covers the rest of the action with no tflint.
# shellcheck disable=SC2016 # backticks are Markdown in the expected text
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=markup.sh
source "$(dirname "${BASH_SOURCE[0]}")/markup.sh"
# shellcheck source=../../.github/actions/report-lib/report-lib.sh
source "${ACTIONS}/report-lib/report-lib.sh"

need_tool terraform
need_tool tflint
script="${ACTIONS}/terraform-lint-and-test/lint-and-test.sh"
# The physical path: tflint --recursive prints ../../ file names when its working directory is reached through a symlink.
WORK="$(cd "$(new_tmp)" && pwd -P)"

mkdir -p "${WORK}/ws/clean" "${WORK}/ws/ugly" "${WORK}/ws/also-clean"
cp -R "${FIXTURES}/root/." "${WORK}/ws/clean/"
cp -R "${FIXTURES}/root/." "${WORK}/ws/also-clean/"
cp -R "${FIXTURES}/root/." "${WORK}/ws/ugly/"
printf 'resource "terraform_data" "x" {\ninput    =   "x"\n}\n' >"${WORK}/ws/ugly/extra.tf"
cp "${FIXTURES}/tflint.hcl" "${WORK}/ws/tflint.hcl"

lint_and_test() { # <name> <directories json> [env...]: summary in $WORK/<name>.md, console in $WORK/<name>.console
  local name="$1" dirs="$2"
  shift 2
  : >"${WORK}/${name}.md"
  env GITHUB_WORKSPACE="${WORK}/ws" GITHUB_STEP_SUMMARY="${WORK}/${name}.md" DIRECTORIES="${dirs}" TFLINT_CONFIG=tflint.hcl TESTS=false "$@" \
    "${script}" >"${WORK}/${name}.console" 2>&1
}

# --- a clean run: one heading, one verdict, the matrix with an enabled column per tool, no "Checks:" line ---
if lint_and_test ok '["clean","also-clean"]'; then pass "clean directories pass"; else fail "clean directories pass" "$(tail -5 "${WORK}/ok.console")"; fi
assert_contains "says how many passed" "$(cat "${WORK}/ok.console")" "All 2 directories passed."
ok="$(cat "${WORK}/ok.md")"
assert_eq "clean: one heading for the job" "1" "$(grep -c '^### ' "${WORK}/ok.md")"
assert_contains "clean: the heading" "${ok}" "### lint-and-test"
assert_contains "clean: the verdict" "${ok}" "Passed: 2 directories checked, no findings."
assert_contains "clean: a column per enabled tool" "${ok}" "| Directory | terraform fmt | terraform validate | tflint |"
assert_contains "clean: the clean rows are there, with their statuses" "${ok}" "| \`clean\` | Passed | Passed | Passed |"
assert_contains "clean: the disabled tool is named once, short" "${ok}" "Not run: terraform test (turned off by the workflow)."
assert_not_contains "clean: no Checks: prose line" "${ok}" "Checks:"
assert_not_contains "clean: no child verdicts or headings repeated" "${ok}" "####"
assert_not_contains "clean: no fold for a short list" "${ok}" "<details"
assert_markup_closed "clean: markup closed" "${WORK}/ok.md"

# --- tests on: a directory without tests is Skipped, not a silent pass ---
if lint_and_test tests '["clean","also-clean"]' TESTS=true; then pass "directories without tests pass"; else fail "directories without tests pass" "$(tail -5 "${WORK}/tests.console")"; fi
assert_contains "no tests: the column is there" "$(cat "${WORK}/tests.md")" "| Directory | terraform fmt | terraform validate | tflint | terraform test |"
assert_contains "no tests: each row says Skipped (no tests)" "$(cat "${WORK}/tests.md")" "| \`clean\` | Passed | Passed | Passed | Skipped (no tests) |"
assert_not_contains "no tests: nothing is turned off" "$(cat "${WORK}/tests.md")" "Not run:"
mkdir -p "${WORK}/ws/tested"
cp -R "${FIXTURES}/module/." "${WORK}/ws/tested/"
if lint_and_test sometests '["clean","tested"]' TESTS=true TFLINT=false; then pass "a directory with tests passes"; else fail "a directory with tests passes" "$(tail -5 "${WORK}/sometests.console")"; fi
assert_contains "some tests: the tested directory passed them" "$(cat "${WORK}/sometests.md")" "| \`tested\` | Passed | Passed | Passed |"
assert_contains "some tests: the other one is skipped" "$(cat "${WORK}/sometests.md")" "| \`clean\` | Passed | Passed | Skipped (no tests) |"
assert_contains "some tests: tflint is named as turned off" "$(cat "${WORK}/sometests.md")" "Not run: tflint (turned off by the workflow)."

# --- a failure in the middle does not stop the directories after it ---
if lint_and_test mixed '["clean","ugly","also-clean"]'; then fail "one bad directory fails the step"; else pass "one bad directory fails the step"; fi
assert_contains "the failed directory is named" "$(cat "${WORK}/mixed.console")" "::error::terraform-lint-and-test: 1 of 3 directories failed: ugly"
assert_contains "the directory after the failure was still checked" "$(cat "${WORK}/mixed.console")" "== also-clean"
mixed="$(cat "${WORK}/mixed.md")"
assert_eq "one top-level section for the whole job" "1" "$(grep -c '^### ' "${WORK}/mixed.md")"
assert_contains "one verdict, naming the directory" "${mixed}" "Failed: 1 of 3 directories failed (\`ugly\`)."
assert_eq "one verdict line only" "1" "$(grep -c '^\(Failed\|Passed\):' "${WORK}/mixed.md")"
assert_contains "the failing directory is the first row" "${mixed}" $'| --- | --- | --- | --- |\n| `ugly` | Failed | Passed | Passed |'
assert_contains "the passing rows follow" "${mixed}" "| \`clean\` | Passed | Passed | Passed |"
assert_contains "the child section is a #### heading" "${mixed}" "#### terraform fmt and validate: \`ugly\`"
assert_eq "no child ### heading" "0" "$(grep -c '^### terraform' "${WORK}/mixed.md")"
assert_contains "the formatting diff is kept" "${mixed}" '```diff'
assert_not_contains "no repeated verdict from the child" "${mixed}" "Failed: 1 file is not formatted"
assert_markup_closed "mixed: markup closed" "${WORK}/mixed.md"

# --- findings below the failure threshold: the job passes, and the summary has them once, by rule ---
mkdir -p "${WORK}/ws/warn-a" "${WORK}/ws/warn-b"
for d in warn-a warn-b; do
  cp -R "${FIXTURES}/root/." "${WORK}/ws/${d}/"
  printf 'variable "unused" {\n  type = string\n}\n' >"${WORK}/ws/${d}/unused.tf"
done
if lint_and_test findings '["clean","warn-a","warn-b"]' MIN_SEVERITY=error; then pass "findings below the threshold pass"; else fail "findings below the threshold pass" "$(tail -5 "${WORK}/findings.console")"; fi
findings="$(cat "${WORK}/findings.md")"
assert_contains "findings: the verdict counts them, and is Passed" "${findings}" "Passed: 3 directories checked; 2 tflint findings (2 warnings), none at or above the failure threshold (error)."
assert_contains "findings: the matrix shows the count in the tflint column" "${findings}" "| \`warn-a\` | Passed | Passed | Passed (1 finding) |"
assert_contains "findings: one row per rule, over all directories" "${findings}" "| warning | \`terraform_unused_declarations\` | 2 | 2 |"
assert_eq "findings: why and how to fix is said once, not per directory" "1" "$(grep -c 'Why: A variable, local value or data source that nothing uses' "${WORK}/findings.md")"
assert_contains "findings: each finding is listed with its directory" "${findings}" "| warning | \`terraform_unused_declarations\` | \`warn-a/unused.tf:1\` | variable \"unused\" is declared but not used |"
assert_not_contains "findings: no section per directory" "${findings}" "#### tflint: \`"
assert_markup_closed "findings: markup closed" "${WORK}/findings.md"
# The same findings fail the job when any finding fails.
if lint_and_test strict '["warn-a"]'; then fail "findings fail without a threshold"; else pass "findings fail without a threshold"; fi
assert_contains "strict: the matrix marks tflint Failed" "$(cat "${WORK}/strict.md")" "| \`warn-a\` | Passed | Passed | Failed (1 finding) |"
assert_contains "strict: the summary says what makes a finding fail" "$(cat "${WORK}/strict.md")" "To fail only on errors, set tflint-minimum-failure-severity: error."
assert_contains "strict: the list of findings is open when they fail" "$(cat "${WORK}/strict.md")" "<details open><summary>Findings (1)</summary>"

# --- a mistake in the calling workflow is refused once, before any directory, with the reason in the summary ---
if lint_and_test noconfig '["clean","also-clean"]' TFLINT_CONFIG=nope.hcl; then fail "a missing tflint config is refused"; else pass "a missing tflint config is refused"; fi
assert_contains "no config: the summary says why and what to do" "$(cat "${WORK}/noconfig.md")" "Failed: no check ran. tflint config file not found: nope.hcl. Add a .tflint.hcl to the repository root"
assert_not_contains "no config: nothing ran" "$(cat "${WORK}/noconfig.console")" "== "
if lint_and_test badsev '["clean"]' MIN_SEVERITY=loud; then fail "an unknown severity is refused"; else pass "an unknown severity is refused"; fi
assert_contains "bad severity: the summary says so" "$(cat "${WORK}/badsev.md")" "tflint-minimum-failure-severity must be error, warning or notice, got 'loud'"
# Every check turned off with directories to check is a mistake, not a green run.
if lint_and_test alloff '["clean"]' FMT_VALIDATE=false TFLINT=false TESTS=false; then fail "every check disabled is refused"; else pass "every check disabled is refused"; fi
assert_contains "all off: Failed, and why" "$(cat "${WORK}/alloff.md")" "Failed: no check ran. fmt-validate, tflint and tests are all turned off, so there is nothing to check."
assert_contains "all off: the console says so" "$(cat "${WORK}/alloff.console")" "::error::terraform-lint-and-test: fmt-validate, tflint and tests are all turned off"
assert_not_contains "all off: nothing ran" "$(cat "${WORK}/alloff.console")" "== "
assert_not_contains "all off: not a Passed" "$(cat "${WORK}/alloff.md")" "Passed:"
# ... but an empty list with every check off is just an empty list.
if lint_and_test alloffempty '[]' FMT_VALIDATE=false TFLINT=false TESTS=false; then pass "an empty list with every check off is skipped"; else fail "an empty list with every check off is skipped"; fi

# --- a check that cannot start says why in the summary ---
printf 'plugin "terraform" {\n' >"${WORK}/ws/broken.hcl"
if lint_and_test tfinit '["clean"]' TFLINT_CONFIG=broken.hcl; then fail "a broken tflint config fails"; else pass "a broken tflint config fails"; fi
assert_contains "broken config: the matrix says tflint errored, not that it found something" "$(cat "${WORK}/tfinit.md")" "| \`clean\` | Passed | Passed | Error |"
assert_contains "broken config: the reason follows under its own heading" "$(cat "${WORK}/tfinit.md")" "#### tflint: \`clean\`"
assert_contains "broken config: tflint's reason" "$(cat "${WORK}/tfinit.md")" "tflint could not run. tflint --init failed in clean"
mkdir -p "${WORK}/ws/noinit"
printf 'module "x" {\n  source = "./does-not-exist"\n}\n' >"${WORK}/ws/noinit/main.tf"
if lint_and_test noinit '["noinit"]' FMT_VALIDATE=false TFLINT=false TESTS=true; then fail "a failed init fails the tests"; else pass "a failed init fails the tests"; fi
assert_contains "failed init: the matrix marks terraform test Error" "$(cat "${WORK}/noinit.md")" "| \`noinit\` | Error |"
assert_contains "failed init: the summary says the tests did not run" "$(cat "${WORK}/noinit.md")" "The tests did not run."
assert_contains "failed init: with the init output" "$(cat "${WORK}/noinit.md")" "does-not-exist"
# Code that does not validate fails tflint and the tests with the same error: the summary shows it once, init failure in the validate column.
mkdir -p "${WORK}/ws/invalid"
cp -R "${FIXTURES}/root/." "${WORK}/ws/invalid/"
printf 'variable "v" {\n  type = strin\n}\n' >"${WORK}/ws/invalid/bad.tf"
if lint_and_test invalid '["invalid"]' TESTS=true; then fail "invalid code fails"; else pass "invalid code fails"; fi
assert_eq "invalid: the error is shown once" "1" "$(grep -c 'is not a valid type specification\.$' "${WORK}/invalid.md")"
assert_contains "invalid: init failure is in the validate column, validate is not blamed" "$(cat "${WORK}/invalid.md")" "| \`invalid\` | Passed | Failed (init) | Error | Error |"
assert_contains "invalid: the other checks are named" "$(cat "${WORK}/invalid.md")" "tflint and terraform test also failed in \`invalid\`, most likely for the same reason."
assert_markup_closed "invalid: markup closed" "${WORK}/invalid.md"

# --- the toggles reach the scripts ---
if lint_and_test nofmt '["ugly"]' FMT_VALIDATE=false; then pass "fmt-validate false skips the format check"; else fail "fmt-validate false skips the format check" "$(tail -5 "${WORK}/nofmt.console")"; fi
assert_contains "fmt off: the column is not there and the note says why" "$(cat "${WORK}/nofmt.md")" "Not run: terraform fmt and terraform validate, terraform test (turned off by the workflow)."
assert_contains "fmt off: the matrix has only tflint" "$(cat "${WORK}/nofmt.md")" "| Directory | tflint |"
if lint_and_test notflint '["clean"]' TFLINT=false TFLINT_CONFIG=nope.hcl; then pass "tflint false needs no tflint config"; else fail "tflint false needs no tflint config" "$(tail -5 "${WORK}/notflint.console")"; fi

finish
