#!/usr/bin/env bash
# terraform test for the terraform-test action. Runs in the module (or root) directory that holds the tests.
#
# In:  FILTER (test files to run, one per line, relative to the directory; empty runs all), VERBOSE (true|false),
#      GITHUB_STEP_SUMMARY, RESULT_DIR (optional: a directory where the result is left as a test=... line, for
#      terraform-lint-and-test).
# Out: a section in the job summary, and nothing for a directory that has no tests; exit 1 when a test fails or
#      terraform init fails (the summary then has the init output).
#
# Write tests with `command = plan` and mocked providers where you can: they need no credentials and create
# nothing. A `command = apply` run block really applies, so it needs credentials and cleans up after itself.
set -euo pipefail

summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
dir_label="${PWD#"${GITHUB_WORKSPACE:-}/"}"

args=(-no-color)
[ "${VERBOSE:-false}" != "true" ] || args+=(-verbose)
while IFS= read -r file; do
  [ -z "${file}" ] || args+=("-filter=${file}")
done <<<"${FILTER:-}"

echo "::group::terraform init -backend=false"
set +e
init_out="$(terraform init -backend=false -input=false -no-color 2>&1)"
init_code=$?
set -e
echo "${init_out}"
echo "::endgroup::"
if [ "${init_code}" -ne 0 ]; then
  echo "::error::terraform test did not run in ${dir_label}: terraform init failed (exit code ${init_code})" >&2
  [ -z "${RESULT_DIR:-}" ] || echo "test=failed" >>"${RESULT_DIR}/results"
  {
    echo "### terraform test: \`${dir_label}\`"
    echo
    echo "Failed: the tests did not run, because terraform init failed (exit code ${init_code})."
    echo
    echo "<details open><summary>terraform init output</summary>"
    echo
    echo '```'
    printf '%s\n' "${init_out:0:20000}"
    echo '```'
    echo "</details>"
    echo
  } >>"${summary_file}"
  exit 1
fi

echo "::group::terraform test ${args[*]}"
set +e
output="$(terraform test "${args[@]}" 2>&1)"
code=$?
set -e
echo "${output}"
echo "::endgroup::"

result_line="$(printf '%s\n' "${output}" | grep -E '^(Success|Failure)!' | tail -1 || true)"
[ -n "${result_line}" ] || result_line="no result line (exit code ${code})"
if [ "${code}" -ne 0 ]; then
  echo "::error::terraform test failed in ${dir_label}: ${result_line}" >&2
fi
result="passed"
[ "${code}" -eq 0 ] || result="failed"
case "${result_line}" in
  *"0 passed, 0 failed"*) [ "${code}" -ne 0 ] || result="none" ;;
esac
[ -z "${RESULT_DIR:-}" ] || echo "test=${result}" >>"${RESULT_DIR}/results"
# A directory without tests writes nothing: with many directories a line for each would bury the ones that have tests.
if [ "${result}" = "none" ]; then
  echo "terraform test: no tests in ${dir_label}"
  exit 0
fi

{
  echo "### terraform test: \`${dir_label}\`"
  echo
  echo "${result_line}"
  if [ "${code}" -ne 0 ]; then
    echo
    echo "<details open><summary>Test output</summary>"
    echo
    echo '```'
    printf '%s\n' "${output:0:20000}"
    echo '```'
    echo "</details>"
  fi
  echo
} >>"${summary_file}"

exit "${code}"
