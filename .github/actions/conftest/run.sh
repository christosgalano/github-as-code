#!/usr/bin/env bash
# conftest test for the conftest action. Runs in the working directory, with conftest on PATH.
#
# In:  TEST_PATHS (files or directories, one per line), POLICY (default policy), NAMESPACE (empty = all namespaces),
#      DATA (files or directories, one per line), COMBINE (true|false), FAIL_ON_WARN (true|false), EXTRA_ARGS (more
#      conftest test arguments, split on spaces), LABEL (heading in the summary), GITHUB_STEP_SUMMARY, GITHUB_OUTPUT.
# Out: annotations (file and message), a section in the job summary, outputs failures, warnings and report-path.
#      Exit 1 on a failure (or a warning with FAIL_ON_WARN), and when conftest cannot run at all (a missing path,
#      unparsable input). A run in which no check was evaluated stays green and says so in a warning callout.
#      The report stays within RL_SUMMARY_BUDGET bytes (report-lib). Failures come first in the table, so a cut
#      takes warnings before failures.
set -euo pipefail
# shellcheck source=../report-lib/report-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../report-lib/report-lib.sh"

: "${TEST_PATHS:?}"
policy="${POLICY:-policy}"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
out="${GITHUB_OUTPUT:-/dev/null}"
report_dir="${REPORT_DIR:-${RUNNER_TEMP:-/tmp}}"
mkdir -p "${report_dir}"
report="${report_dir}/conftest.md"
results="${report_dir}/conftest.json"
errors="${report_dir}/conftest.err"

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

lib_jq() { jq -L "$(rl_jq_dir)" "$@"; }
# The heading: the label as inline code, cut so that a huge one cannot use up the budget.
heading="### conftest: $(rl_md_code "$(printf '%s' "${label}" | lib_jq -Rrs 'include "report-lib"; clip_bytes(300)')")"

# The report is the heading, the verdict and the detail, written to $report and appended to the job summary.
publish() {
  echo >>"${report}"
  cat "${report}" >>"${summary_file}"
}

echo "::group::conftest ${args[*]}"
conftest --version
# JSON on stdout, errors on stderr; the exit code is not used, the counts are.
set +e
conftest "${args[@]}" >"${results}" 2>"${errors}"
code=$?
set -e
# Tool output reaches the log cleaned, and a line of it cannot start a workflow command.
rl_clean <"${errors}" | sed 's/^::/ ::/'
echo "::endgroup::"

# Empty or non-JSON output is not a report. Compare jq's answer instead of its exit code: -e on empty input differs
# between jq versions.
if [ "$(jq -r 'if type == "array" then "yes" else "no" end' "${results}" 2>/dev/null)" != "yes" ]; then
  diag="${report_dir}/conftest.diag"
  { cat "${errors}"; cat "${results}"; } | rl_clean >"${diag}"
  if [ "${code}" -ne 0 ]; then
    cause="conftest could not run (exit code ${code})"
  else
    cause="conftest could not run (it printed no JSON report)"
  fi
  # The annotation carries the start of the diagnostics; it says when it cuts.
  note_file="${diag}.start"
  rl_clip head 1000 "${diag}" "${note_file}" >/dev/null
  annotation="${cause}"
  if [ -s "${note_file}" ]; then annotation="${annotation}: $(cat "${note_file}")"; fi
  if [ "$(rl_file_bytes "${note_file}")" -lt "$(rl_file_bytes "${diag}")" ]; then
    annotation="${annotation} [cut; the job log has the full output]"
  fi
  echo "::error::$(rl_ann_msg "${annotation}")" >&2
  { echo "${heading}"; echo; echo "Failed: ${cause}. Check that the paths and the policy directory exist and that the files parse."; echo; } >"${report}"
  if [ -s "${diag}" ]; then
    rl_output_fold "${report}" "Full output" true "The job log has the full output." $((RL_SUMMARY_BUDGET - $(rl_file_bytes "${report}"))) head "${diag}"
  fi
  publish
  {
    echo "failures=0"
    echo "warnings=0"
    echo "report-path=${report}"
  } >>"${out}"
  exit 1
fi

failures="$(jq '[.[] | (.failures // []) | length] | add // 0' "${results}")"
warnings="$(jq '[.[] | (.warnings // []) | length] | add // 0' "${results}")"
successes="$(jq '[.[] | (.successes // 0)] | add // 0' "${results}")"
checks=$((successes + failures + warnings))

# Annotations, one line each: the file is a property and the message is the part after ::, each with its own escape,
# so nothing in them can start a new workflow command.
# shellcheck disable=SC2016 # $f is a jq variable
lib_jq -r 'include "report-lib";
  .[] | .filename as $f
  | ((.failures // [])[] | "::error" + (if $f != "Combined" then " file=" + ($f | ann_prop) else "" end) + "::" + (.msg | tostring | ann_msg)),
    ((.warnings // [])[] | "::warning" + (if $f != "Combined" then " file=" + ($f | ann_prop) else "" end) + "::" + (.msg | tostring | ann_msg))
' "${results}"

result=passed
if [ "${failures}" -gt 0 ] || { [ "${FAIL_ON_WARN:-false}" = "true" ] && [ "${warnings}" -gt 0 ]; }; then result=failed; fi

# "1 warning", "2 warnings".
count() { if [ "$1" -eq 1 ]; then echo "1 $2"; else echo "$1 $2s"; fi; }

callout=""
if [ "${failures}" -gt 0 ] && [ "${warnings}" -gt 0 ]; then
  headline="Failed: $(count "${failures}" failure) and $(count "${warnings}" warning) ($((checks - failures - warnings)) of ${checks} checks passed). Fix the findings below, or the rule in the policy."
elif [ "${failures}" -gt 0 ]; then
  headline="Failed: $(count "${failures}" failure) ($((checks - failures)) of ${checks} checks passed). Fix the finding below, or the rule in the policy."
elif [ "${result}" = "failed" ]; then
  headline="Failed: $(count "${warnings}" warning) ($((checks - warnings)) of ${checks} checks passed), and fail-on-warn makes a warning fail the job."
elif [ "${warnings}" -gt 0 ]; then
  headline="Passed: $(count "${warnings}" warning), no failures ($((checks - warnings)) of ${checks} checks passed)."
elif [ "${checks}" -eq 0 ]; then
  # Nothing was evaluated: green, because the step cannot tell a wrong namespace from a policy that has no rule for
  # these files, but never silent.
  headline="Passed: no findings, but no check ran."
  callout="> [!WARNING]"$'\n'"> No policy rule was evaluated, so nothing was checked. Check that the namespace names a package in the policy directory and that the policy applies to these files. The step stays green."
  echo "::warning::conftest: no check ran. Check the namespace and the policy directory." >&2
else
  headline="Passed: no findings ($(count "${checks}" check) passed)."
fi

{
  echo "${heading}"
  echo
  echo "${headline}"
  if [ -n "${callout}" ]; then
    echo
    echo "${callout}"
  fi
} >"${report}"

total=$((failures + warnings))
if [ "${total}" -gt 0 ]; then
  # Folded when the step passes, so a long list of warnings does not bury the next section; open when it fails.
  open=""
  [ "${result}" = "passed" ] || open=" open"
  # With --combine every finding is on "Combined", so the Location column says nothing and is left out.
  combined="$(jq -r 'all(.[]; .filename == "Combined")' "${results}")"
  if [ "${combined}" = "true" ]; then
    table_head="| Severity | Message |"$'\n'"| --- | --- |"
  else
    table_head="| Severity | Location | Message |"$'\n'"| --- | --- | --- |"
  fi
  # Failures first, then by file and message, so a cut takes warnings before failures and a rerun lists the same rows.
  # One cell is cut at 2000 bytes (a location at 500), so a single runaway message cannot use up the budget.
  rows="${report_dir}/conftest.rows"
  # shellcheck disable=SC2016 # $f is a jq variable
  lib_jq -r --argjson combined "${combined}" 'include "report-lib";
    [.[] | .filename as $f
      | ((.failures // [])[] | {k: 0, kind: "failure", f: $f, m: (.msg | tostring)}),
        ((.warnings // [])[] | {k: 1, kind: "warning", f: $f, m: (.msg | tostring)})]
    | sort_by([.k, .f, .m])[]
    | "| \(.kind) | " + (if $combined then "" else (.f | clip_bytes(500) | md_code_cell) + " | " end) + (.m | clip_bytes(2000) | md_cell) + " |"
  ' "${results}" >"${rows}"

  fold_head="<details${open}><summary>Findings (${total})</summary>"$'\n\n'
  fold_tail=$'\n</details>\n'
  # The longest notice that can be added, so the reserve holds whatever is cut.
  notice_max="$(rl_showing 99999999 99999999 findings "Only 99999999 of 99999999 failures are shown. The job log has every finding.")"
  used=$(($(rl_file_bytes "${report}") + $(rl_bytes $'\n'"${fold_head}${table_head}${fold_tail}${notice_max}") + 8))
  room=$((RL_SUMMARY_BUDGET - used))
  if [ "${room}" -lt 300 ]; then
    printf '\nFindings left out: the size budget is used up. The job log has every finding.\n' >>"${report}"
  else
    shown_rows="${report_dir}/conftest.shown"
    counts="$(rl_clip head "${room}" "${rows}" "${shown_rows}")"
    shown="${counts% *}"
    all="${counts#* }"
    {
      echo
      printf '%s' "${fold_head}"
      if [ "${shown}" -lt "${all}" ]; then
        if [ "${failures}" -eq 0 ]; then
          where="The job log has every finding."
        elif [ "${shown}" -ge "${failures}" ]; then
          where="All ${failures} failures are shown. The job log has every finding."
          [ "${failures}" -ne 1 ] || where="The failure is shown. The job log has every finding."
        else
          where="Only ${shown} of ${failures} failures are shown. The job log has every finding."
        fi
        printf '%s\n\n' "$(rl_showing "${shown}" "${all}" findings "${where}")"
      fi
      printf '%s\n' "${table_head}"
      cat "${shown_rows}"
      printf '%s' "${fold_tail}"
    } >>"${report}"
  fi
fi

publish
{
  echo "failures=${failures}"
  echo "warnings=${warnings}"
  echo "report-path=${report}"
} >>"${out}"

[ "${result}" = "passed" ]

