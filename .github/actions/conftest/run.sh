#!/usr/bin/env bash
# conftest test for the conftest action. Runs in the working directory, with conftest on PATH.
#
# In:  TEST_PATHS (files or directories, one per line), POLICY (default policy), NAMESPACE (empty = all namespaces),
#      DATA (files or directories, one per line), COMBINE (true|false), FAIL_ON_WARN (true|false), EXTRA_ARGS (more
#      conftest test arguments, split on spaces), LABEL (heading in the summary), GITHUB_STEP_SUMMARY, GITHUB_OUTPUT.
# Out: annotations (file and message), a section in the job summary, outputs failures, warnings and report-path.
#      Exit 1 on a failure (or a warning with FAIL_ON_WARN), and when conftest cannot run at all (a missing path,
#      unparsable input).
set -euo pipefail

: "${TEST_PATHS:?}"
policy="${POLICY:-policy}"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
out="${GITHUB_OUTPUT:-/dev/null}"
report_dir="${REPORT_DIR:-${RUNNER_TEMP:-/tmp}}"
mkdir -p "${report_dir}"
report="${report_dir}/conftest.md"

args=(test)
paths=()
while IFS= read -r line; do
  [ -z "${line}" ] || paths+=("${line}")
done <<<"${TEST_PATHS}"
[ "${#paths[@]}" -gt 0 ] || { echo "::error::conftest: path is empty" >&2; exit 2; }
label="${LABEL:-${paths[0]}}"

[ "${COMBINE:-false}" != "true" ] || args+=(--combine)
args+=("${paths[@]}" --policy "${policy}")
while IFS= read -r line; do
  [ -z "${line}" ] || args+=(--data "${line}")
done <<<"${DATA:-}"
if [ -n "${NAMESPACE:-}" ]; then args+=(--namespace "${NAMESPACE}"); else args+=(--all-namespaces); fi
if [ -n "${EXTRA_ARGS:-}" ]; then
  read -r -a extra <<<"${EXTRA_ARGS}"
  args+=("${extra[@]}")
fi
args+=(--output json --no-color)

echo "::group::conftest ${args[*]}"
conftest --version
# JSON on stdout, errors on stderr; the exit code is not used, the counts are.
set +e
json="$(conftest "${args[@]}" 2>"${report_dir}/conftest.err")"
code=$?
set -e
cat "${report_dir}/conftest.err"
echo "::endgroup::"

# Empty or non-JSON output is not a report. Compare jq's answer instead of its exit code: -e on empty input differs
# between jq versions.
if [ "$(printf '%s' "${json}" | jq -r 'if type == "array" then "yes" else "no" end' 2>/dev/null)" != "yes" ]; then
  message="$(head -c 1000 "${report_dir}/conftest.err")"
  echo "::error::conftest could not run (exit code ${code}): ${message}" >&2
  {
    echo "### conftest: \`${label}\`"
    echo
    echo "Result: error (conftest did not produce a report)"
    echo
    echo '```'
    printf '%s\n' "${message}"
    echo '```'
    echo
  } >"${report}"
  cat "${report}" >>"${summary_file}"
  {
    echo "failures=0"
    echo "warnings=0"
    echo "report-path=${report}"
  } >>"${out}"
  exit 1
fi

failures="$(printf '%s' "${json}" | jq '[.[] | (.failures // []) | length] | add // 0')"
warnings="$(printf '%s' "${json}" | jq '[.[] | (.warnings // []) | length] | add // 0')"
successes="$(printf '%s' "${json}" | jq '[.[] | (.successes // 0)] | add // 0')"

# Annotations, one line each: the message cannot start a new workflow command.
printf '%s' "${json}" | jq -r '
  def esc: gsub("%"; "%25") | gsub("\r"; "%0D") | gsub("\n"; "%0A");
  .[] | .filename as $f |
  ((.failures // [])[] | "::error" + (if $f != "Combined" then " file=" + ($f | esc) else "" end) + "::" + (.msg | esc)),
  ((.warnings // [])[] | "::warning" + (if $f != "Combined" then " file=" + ($f | esc) else "" end) + "::" + (.msg | esc))
'

result=passed
if [ "${failures}" -gt 0 ] || { [ "${FAIL_ON_WARN:-false}" = "true" ] && [ "${warnings}" -gt 0 ]; }; then result=failed; fi

{
  echo "### conftest: \`${label}\`"
  echo
  echo "Result: ${result}. ${failures} failure(s), ${warnings} warning(s), ${successes} passed."
  if [ "$((failures + warnings))" -gt 0 ]; then
    echo
    echo "| | File | Message |"
    echo "| --- | --- | --- |"
    printf '%s' "${json}" | jq -r '
      def cell: gsub("\\|"; "\\|") | gsub("\n"; " ");
      .[] | .filename as $f |
      ((.failures // [])[] | "| failure | `" + ($f | cell) + "` | " + (.msg | cell) + " |"),
      ((.warnings // [])[] | "| warning | `" + ($f | cell) + "` | " + (.msg | cell) + " |")' | head -100
  fi
  echo
} >"${report}"
cat "${report}" >>"${summary_file}"
{
  echo "failures=${failures}"
  echo "warnings=${warnings}"
  echo "report-path=${report}"
} >>"${out}"

[ "${result}" = "passed" ]
