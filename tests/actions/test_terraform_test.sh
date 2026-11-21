#!/usr/bin/env bash
# terraform-test: test.sh on the fixture module (passing), a broken copy (failing), a directory without tests, a filter that
# selects nothing, and stub terraform runs for the cases real Terraform cannot be made to produce on demand.
# shellcheck disable=SC2016 # backticks are Markdown in the expected text
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=markup.sh
source "$(dirname "${BASH_SOURCE[0]}")/markup.sh"

need_tool terraform
script="${ACTIONS}/terraform-test/test.sh"
WORK="$(new_tmp)"

run_tests() { # <name> <dir> [env...]: summary in $WORK/<name>.md, console in $WORK/<name>.console
  local name="$1" dir="$2"
  shift 2
  : >"${WORK}/${name}.md"
  (cd "${dir}" && env GITHUB_STEP_SUMMARY="${WORK}/${name}.md" GITHUB_WORKSPACE="${WORK}" "$@" "${script}" >"${WORK}/${name}.console" 2>&1)
}

mkdir -p "${WORK}/good"
cp -R "${FIXTURES}/module/." "${WORK}/good/"
if run_tests good "${WORK}/good"; then pass "passing tests pass"; else fail "passing tests pass" "$(tail -15 "${WORK}/good.console")"; fi
assert_contains "pass: heading names the directory" "$(cat "${WORK}/good.md")" "### terraform test: \`good\`"
assert_contains "pass: the standard verdict, not Terraform's own" "$(cat "${WORK}/good.md")" "Passed: 2 tests passed."
assert_not_contains "pass: no Success! opening" "$(cat "${WORK}/good.md")" "Success!"
assert_not_contains "pass: no output fold when green" "$(cat "${WORK}/good.md")" "<details"
assert_eq "pass: the verdict is the first line after the heading" "Passed: 2 tests passed." "$(sed -n 3p "${WORK}/good.md")"

# A failing assertion fails the step; the failing test and its message come before the output.
mkdir -p "${WORK}/bad"
cp -R "${FIXTURES}/module/." "${WORK}/bad/"
sed -i.bak 's/== "example"/== "something else"/' "${WORK}/bad/tests/basic.tftest.hcl"
rm "${WORK}/bad/tests/basic.tftest.hcl.bak"
if run_tests bad "${WORK}/bad"; then fail "a failing assertion fails the step"; else pass "a failing assertion fails the step"; fi
bad="$(cat "${WORK}/bad.md")"
assert_contains "failure: the verdict" "${bad}" "Failed: 1 of 2 tests failed."
assert_not_contains "failure: no Failure! opening" "$(sed -n 1,5p "${WORK}/bad.md")" "Failure!"
assert_contains "failure: the failing run, its place and its message in a table" "${bad}" "| \`name_is_passed_to_the_resource\` | \`tests/basic.tftest.hcl:"
assert_contains "failure: the assertion message is in the table" "${bad}" "the name must reach the resource |"
assert_contains "failure: annotation at the test file" "$(cat "${WORK}/bad.console")" "::error file=bad/tests/basic.tftest.hcl,line="
assert_contains "failure: Terraform's output stays in a fold, open" "${bad}" "<details open><summary>Full output</summary>"
case "${bad}" in
  *"| Run | Location | Message |"*"<summary>Full output</summary>"*) pass "failure: the failing tests come before the long output" ;;
  *) fail "failure: the failing tests come before the long output" ;;
esac
assert_markup_closed "failure: markup closed" "${WORK}/bad.md"

# filter runs only the named files (one per line, the lines may have spaces around them).
printf 'run "other" {\n  command = plan\n  variables {\n    name = "x"\n  }\n}\n' >"${WORK}/good/tests/other.tftest.hcl"
if run_tests filtered "${WORK}/good" FILTER=tests/other.tftest.hcl; then pass "filter runs one file"; else fail "filter runs one file" "$(tail -15 "${WORK}/filtered.console")"; fi
assert_contains "filter: only that file ran" "$(cat "${WORK}/filtered.md")" "Passed: 1 test passed."
if run_tests filtered2 "${WORK}/good" FILTER=$'  tests/other.tftest.hcl\n\ntests/basic.tftest.hcl\r\n'; then pass "a multi-line filter runs each file"; else fail "a multi-line filter runs each file" "$(tail -15 "${WORK}/filtered2.console")"; fi
assert_contains "filter: both files ran" "$(cat "${WORK}/filtered2.md")" "Passed: 3 tests passed."

# A filter that selects nothing is a failure, not a green run: Terraform only warns about an unknown file.
if run_tests nofilter "${WORK}/good" FILTER=tests/typo.tftest.hcl; then fail "a filter naming no file fails"; else pass "a filter naming no file fails"; fi
assert_contains "no file: the verdict says why" "$(cat "${WORK}/nofilter.md")" "Failed: the filter names a test file that does not exist: \`tests/typo.tftest.hcl\`."
assert_contains "no file: annotation" "$(cat "${WORK}/nofilter.console")" "::error title=terraform test::terraform test: the filter names a test file that does not exist"
printf '# no run blocks here\n' >"${WORK}/good/tests/empty.tftest.hcl"
if run_tests emptyfilter "${WORK}/good" FILTER=tests/empty.tftest.hcl; then fail "a filter that selects no tests fails"; else pass "a filter that selects no tests fails"; fi
assert_contains "no tests selected: the verdict says so" "$(cat "${WORK}/emptyfilter.md")" "Failed: the filter selected no tests."

# No tests at all: skipped, and the report says so (no longer a silent pass).
mkdir -p "${WORK}/none"
printf 'terraform {\n  required_version = ">= 1.6"\n}\n' >"${WORK}/none/main.tf"
if run_tests none "${WORK}/none"; then pass "a directory without tests passes"; else fail "a directory without tests passes"; fi
assert_contains "no tests: says so in the log" "$(cat "${WORK}/none.console")" "terraform test: no tests in none"
assert_contains "no tests: the summary says Skipped" "$(cat "${WORK}/none.md")" "Skipped: no tests found"
assert_not_contains "no tests: not a pass" "$(cat "${WORK}/none.md")" "Passed:"

# terraform init fails (a module that is not there): the tests did not run, and that is not an assertion failure.
mkdir -p "${WORK}/noinit"
printf 'module "x" {\n  source = "./does-not-exist"\n}\n' >"${WORK}/noinit/main.tf"
if run_tests noinit "${WORK}/noinit"; then fail "a failed init fails the step"; else pass "a failed init fails the step"; fi
assert_contains "failed init: the verdict says the tests did not run" "$(cat "${WORK}/noinit.md")" "Failed: terraform init failed (exit code 1); the tests did not run."
assert_contains "failed init: with the init output" "$(cat "${WORK}/noinit.md")" "does-not-exist"
assert_contains "failed init: annotation" "$(cat "${WORK}/noinit.console")" "::error title=terraform test::terraform test did not run in noinit: terraform init failed"
assert_not_contains "failed init: not reported as failed tests" "$(cat "${WORK}/noinit.md")" "tests failed"

# The repository root is ".", and annotations carry paths from the repository root.
mkdir -p "${WORK}/rootws"
cp -R "${FIXTURES}/module/." "${WORK}/rootws/"
sed -i.bak 's/== "example"/== "something else"/' "${WORK}/rootws/tests/basic.tftest.hcl"
rm "${WORK}/rootws/tests/basic.tftest.hcl.bak"
if run_tests rootdir "${WORK}/rootws" GITHUB_WORKSPACE="${WORK}/rootws"; then fail "root: a failing assertion fails"; else pass "root: a failing assertion fails"; fi
assert_contains "root: the heading is ." "$(cat "${WORK}/rootdir.md")" "### terraform test: \`.\`"
assert_contains "root: the annotation path is from the repository root" "$(cat "${WORK}/rootdir.console")" "::error file=tests/basic.tftest.hcl,line="

# Stub terraform, for output real Terraform does not produce on demand.
mkdir -p "${WORK}/bin" "${WORK}/stub"
cat >"${WORK}/bin/terraform" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  init) exit 0 ;;
  test) cat "${STUB_OUT}"; exit "${STUB_CODE:-0}" ;;
esac
STUB
chmod +x "${WORK}/bin/terraform"
printf 'terraform {}\n' >"${WORK}/stub/main.tf"
printf 'run "x" {\n}\n' >"${WORK}/stub/a.tftest.hcl"
stub() { # <name> <exit code> [env...]: stub terraform prints $WORK/<name>.out
  local name="$1" code="$2"
  shift 2
  run_tests "${name}" "${WORK}/stub" PATH="${WORK}/bin:${PATH}" STUB_OUT="${WORK}/${name}.out" STUB_CODE="${code}" "$@"
}
# Crashed: no result line and a non-zero exit.
printf 'a.tftest.hcl... in progress\nError: Failed to load plugin schemas\n\nthe plugin crashed\n' >"${WORK}/crash.out"
if stub crash 1; then fail "a crashed terraform test fails"; else pass "a crashed terraform test fails"; fi
assert_contains "crash: the verdict is about the missing result, not assertions" "$(cat "${WORK}/crash.md")" "Failed: terraform test stopped without a result (exit code 1)."
assert_contains "crash: the output is kept" "$(cat "${WORK}/crash.md")" "the plugin crashed"
# Exit 0 without a result line.
printf 'something unexpected\n' >"${WORK}/noresult.out"
if stub noresult 0; then fail "exit 0 without a result fails"; else pass "exit 0 without a result fails"; fi
assert_contains "no result: the verdict says so" "$(cat "${WORK}/noresult.md")" "Failed: terraform test exited 0 but printed no result"

# A long run: thousands of passing lines, then the only failure. The diagnosis survives a small budget, and what was
# left out is counted.
{
  echo 'big.tftest.hcl... in progress'
  i=0
  while [ "${i}" -lt 4000 ]; do printf '  run "r%s"... pass\n' "${i}"; i=$((i + 1)); done
  printf '  run "last"... fail\nError: Test assertion failed\n\n  on big.tftest.hcl line 7, in run "last":\n   7:     condition = false\n\nthe 日本語 value | is wrong with `ticks`\n\nbig.tftest.hcl... tearing down\nFailure! 4000 passed, 1 failed.\n'
} >"${WORK}/long.out"
if stub long 1 REPORT_BUDGET=6000; then fail "a long failing run fails"; else pass "a long failing run fails"; fi
long="$(cat "${WORK}/long.md")"
assert_contains "long: the verdict counts all the tests" "${long}" "Failed: 1 of 4001 tests failed."
assert_contains "long: the failing test and its message are not cut" "${long}" "the 日本語 value \\| is wrong with \\\`ticks\\\`"
assert_contains "long: the output fold keeps the end and says how much it shows" "${long}" "lines (the last ones)."
assert_eq "long: within the budget" "yes" "$([ "$(wc -c <"${WORK}/long.md")" -le 6000 ] && echo yes || echo no)"
assert_markup_closed "long: markup closed" "${WORK}/long.md"
assert_valid_text "long: no cut through a multibyte character" "${WORK}/long.md"
# Many failures: the table is cut by whole rows with an accurate count, and the annotations stop at 50 with a notice.
{
  echo 'm.tftest.hcl... in progress'
  i=0
  while [ "${i}" -lt 120 ]; do printf '  run "r%s"... fail\nError: Test assertion failed\n\n  on m.tftest.hcl line %s, in run "r%s":\n   1:   condition = false\n\nmessage number %s\n\n' "${i}" "$((i + 1))" "${i}" "${i}"; i=$((i + 1)); done
  printf 'm.tftest.hcl... tearing down\nFailure! 0 passed, 120 failed.\n'
} >"${WORK}/many.out"
if stub many 1 REPORT_BUDGET=9000; then fail "many failures fail"; else pass "many failures fail"; fi
assert_eq "many: annotations stop at 50" "50" "$(grep -c '^::error file=' "${WORK}/many.console")"
assert_contains "many: a notice says how many are not annotated" "$(cat "${WORK}/many.console")" "::notice::terraform test: 70 more errors are not annotated"
assert_contains "many: the table says how many rows it shows" "$(cat "${WORK}/many.md")" "of 120 errors."
assert_contains "many: the first failure is in the table" "$(cat "${WORK}/many.md")" "message number 0 |"
assert_markup_closed "many: markup closed" "${WORK}/many.md"
# Verbose: a pass keeps Terraform's output in a closed fold.
printf 'a.tftest.hcl... in progress\n  run "x"... pass\na.tftest.hcl... tearing down\nSuccess! 1 passed, 0 failed.\n' >"${WORK}/verbose.out"
if stub verbose 0 VERBOSE=true; then pass "a verbose pass passes"; else fail "a verbose pass passes" "$(cat "${WORK}/verbose.console")"; fi
assert_contains "verbose: the output is in a closed fold" "$(cat "${WORK}/verbose.md")" "<details><summary>Full output</summary>"
assert_markup_closed "verbose: markup closed" "${WORK}/verbose.md"

# Under RESULT_DIR (terraform-lint-and-test) the result is a line, a pass writes nothing, and a failure writes no heading or verdict.
mkdir -p "${WORK}/rd-pass" "${WORK}/rd-fail" "${WORK}/rd-none"
if run_tests rdpass "${WORK}/good" RESULT_DIR="${WORK}/rd-pass" FILTER=tests/other.tftest.hcl; then pass "bundle: a pass"; else fail "bundle: a pass"; fi
assert_eq "bundle: pass result" "test=passed" "$(cat "${WORK}/rd-pass/results")"
assert_eq "bundle: a pass writes nothing" "" "$(cat "${WORK}/rdpass.md")"
if run_tests rdfail "${WORK}/bad" RESULT_DIR="${WORK}/rd-fail"; then fail "bundle: a failure"; else pass "bundle: a failure"; fi
assert_eq "bundle: failed result" "test=failed" "$(cat "${WORK}/rd-fail/results")"
assert_not_contains "bundle: no heading of its own" "$(cat "${WORK}/rdfail.md")" "###"
assert_not_contains "bundle: no verdict of its own" "$(cat "${WORK}/rdfail.md")" "Failed:"
assert_contains "bundle: the failing tests follow" "$(cat "${WORK}/rdfail.md")" "| Run | Location | Message |"
run_tests rdnone "${WORK}/none" RESULT_DIR="${WORK}/rd-none"
assert_eq "bundle: skipped result" "test=skipped" "$(cat "${WORK}/rd-none/results")"

finish
