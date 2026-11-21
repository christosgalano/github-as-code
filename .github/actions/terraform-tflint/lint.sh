#!/usr/bin/env bash
# tflint for the terraform-tflint action. Runs in the directory to lint.
#
# In:  CONFIG (path to .tflint.hcl; relative paths are from the workspace root), RECURSIVE (true|false),
#      MIN_SEVERITY (error|warning|notice, optional: the lowest severity that fails; empty keeps tflint's default),
#      GITHUB_STEP_SUMMARY, GITHUB_WORKSPACE. GITHUB_TOKEN, when set, is used by tflint --init to download rulesets.
#      REPORT_BUDGET (optional: the most bytes the report may take, default RL_SUMMARY_BUDGET).
#      RESULT_DIR (optional: for terraform-lint-and-test, which writes one summary over all directories: the result is
#      left as tflint= (passed, failed or error) and tflint_findings= lines in RESULT_DIR/results, and the findings in
#      RESULT_DIR/tflint.json as {prefix, issues}; the summary then gets only what tflint ran into).
# Out: annotations (a finding each, the first 50, and a notice for the rest) and a section in the job summary, always: the
#      verdict (Passed or Failed), and on findings a table grouped by rule, a fold with every finding, and why each rule
#      matters and how to fix it. Exit 1 when tflint fails the run or cannot run. When it cannot run (no config, a bad
#      threshold, a failed tflint --init, broken syntax) the summary says why and shows tflint's output.
set -euo pipefail

: "${CONFIG:?}"
# shellcheck source=../report-lib/report-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../report-lib/report-lib.sh"

summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
budget="${REPORT_BUDGET:-${RL_SUMMARY_BUDGET}}"
standalone=true
[ -z "${RESULT_DIR:-}" ] || standalone=false
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# The directory as the repository sees it: "." for the repository root, else the path below it. Annotations use paths
# from the repository root, and tflint prints them from this directory.
workspace="${GITHUB_WORKSPACE:-}"
workspace="${workspace%/}"
if [ -n "${workspace}" ] && [ "${PWD}" = "${workspace}" ]; then
  dir_label="."
  prefix=""
elif [ -n "${workspace}" ] && [ "${PWD#"${workspace}/"}" != "${PWD}" ]; then
  dir_label="${PWD#"${workspace}/"}"
  prefix="${dir_label}/"
else
  dir_label="${PWD}"
  prefix=""
fi

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
body="${work}/body.md"
: >"${body}"

could_not_run() { # <exit code> <what happened> [output file]: the reason goes to the summary, not only to the log
  echo "::error::terraform-tflint: $2${3:+ The job summary has the output.}" >&2
  if [ "${standalone}" = "true" ]; then
    printf '### tflint: %s\n\nFailed: tflint could not run. %s\n' "$(rl_md_code "${dir_label}")" "$2" >"${work}/head.md"
  else
    printf 'tflint could not run. %s\n' "$2" >"${work}/head.md"
  fi
  {
    cat "${work}/head.md"
    if [ -n "${3:-}" ]; then
      echo
      rl_output_fold "${work}/head.fold" "tflint output" true "The job log has the full output." $((budget - $(rl_file_bytes "${work}/head.md") - 2)) tail "$3"
      cat "${work}/head.fold" 2>/dev/null || true
    fi
  } >>"${summary_file}"
  [ -z "${RESULT_DIR:-}" ] || printf 'tflint=error\ntflint_findings=0\n' >>"${RESULT_DIR}/results"
  exit "$1"
}

case "${CONFIG}" in
  /*) config="${CONFIG}" ;;
  *) config="${GITHUB_WORKSPACE:-${PWD}}/${CONFIG}" ;;
esac
if [ ! -f "${config}" ]; then
  could_not_run 2 "config file not found: ${CONFIG}. Add a .tflint.hcl to the repository root."
fi

args=(--config "${config}" --format json --no-color)
[ "${RECURSIVE:-true}" != "true" ] || args+=(--recursive)
case "${MIN_SEVERITY:-}" in
  "") ;;
  error | warning | notice) args+=("--minimum-failure-severity=${MIN_SEVERITY}") ;;
  *) could_not_run 2 "minimum-failure-severity must be error, warning or notice, got '${MIN_SEVERITY}'." ;;
esac

echo "::group::tflint --init"
set +e
{ tflint --version && tflint --init --config "${config}"; } >"${work}/init.out" 2>&1
init_code=$?
set -e
rl_clean <"${work}/init.out"
echo "::endgroup::"
if [ "${init_code}" -ne 0 ]; then
  could_not_run "${init_code}" "tflint --init failed in ${dir_label} (exit code ${init_code}): it could not read the config or download a ruleset." "${work}/init.out"
fi

rules_json="$(cat "${here}/rules.json")"
report() { # <mode> [extra jq arguments]: renders the findings in ${work}/tflint.json
  local mode="$1"
  shift
  jq -r -L "$(rl_jq_dir)" --arg mode "${mode}" --arg prefix "${prefix}" --argjson rules "${rules_json}" "$@" -f "${here}/report.jq" "${work}/tflint.json"
}

echo "::group::tflint ${args[*]}"
# JSON on stdout, anything that went wrong on stderr. Exit code 2 means findings at or above the threshold.
set +e
tflint "${args[@]}" >"${work}/tflint.json" 2>"${work}/tflint.err"
code=$?
set -e
if ! jq -s -e 'length == 1 and (.[0] | type == "object")' "${work}/tflint.json" >/dev/null 2>&1; then
  # Not a report: tflint failed before it could lint (bad config, broken syntax).
  rl_clean <"${work}/tflint.err"
  echo "::endgroup::"
  [ "${code}" -ne 0 ] || code=1
  could_not_run "${code}" "It stopped in ${dir_label} before it could lint (exit code ${code})." "${work}/tflint.err"
fi
report log
rl_clean <"${work}/tflint.err"
echo "::endgroup::"

count="$(jq '(.issues // []) | length' "${work}/tflint.json")"
[ "${count}" -ne 0 ] || echo "tflint: no findings in ${dir_label}"
# Errors are problems tflint ran into (invalid syntax, a failing rule), not findings.
error_count="$(report error-count)"
[ "${error_count}" -eq 0 ] || [ "${code}" -ne 0 ] || code=1
report annotations
report error-annotations
if [ "${code}" -ne 0 ]; then
  echo "::error::tflint failed in ${dir_label} (exit code ${code})" >&2
fi

# "1 finding", "2 findings".
findings="${count} findings"
[ "${count}" -ne 1 ] || findings="1 finding"
counts="$(report counts)"
errors_word="${error_count} errors"
[ "${error_count}" -ne 1 ] || errors_word="1 error"

hint=""
if [ "${code}" -eq 0 ]; then
  tflint_result="passed"
  if [ "${count}" -eq 0 ]; then
    verdict="Passed: no findings."
  else
    verdict="Passed: ${findings} (${counts}), none at or above the failure threshold${MIN_SEVERITY:+ (${MIN_SEVERITY})}."
  fi
elif [ "${error_count}" -gt 0 ]; then
  tflint_result="error"
  if [ "${count}" -eq 0 ]; then
    verdict="Failed: tflint reported ${errors_word}."
  else
    verdict="Failed: ${findings} (${counts}), and tflint reported ${errors_word}."
  fi
else
  tflint_result="failed"
  verdict="Failed: ${findings} (${counts})."
  if [ -n "${MIN_SEVERITY:-}" ]; then
    hint="Findings at ${MIN_SEVERITY} or above fail the run. Which rules run is set in .tflint.hcl."
  else
    hint="To fail only on errors, set minimum-failure-severity: error. Which rules run is set in .tflint.hcl."
  fi
fi

if [ -n "${RESULT_DIR:-}" ]; then
  printf 'tflint=%s\ntflint_findings=%s\n' "${tflint_result}" "${count}" >>"${RESULT_DIR}/results"
  jq -c --arg prefix "${prefix}" '{prefix: $prefix, issues: (.issues // [])}' "${work}/tflint.json" >"${RESULT_DIR}/tflint.json"
fi

# What tflint ran into: the fix comes first, then the text.
if [ "${error_count}" -gt 0 ]; then
  report errors >"${work}/errors.txt"
  # shellcheck disable=SC2016 # backticks are Markdown here
  printf 'Fix the error (usually invalid syntax or configuration), then run `terraform validate` in %s.\n\n' "$(rl_md_code "${dir_label}")" >>"${body}"
  rl_output_fold "${body}" "Errors (${error_count})" true "The job log has the full output." $((budget / 4)) head "${work}/errors.txt"
  [ ! -s "${body}" ] || echo >>"${body}"
fi

if [ "${standalone}" = "true" ]; then
  {
    printf '### tflint: %s\n\n%s\n' "$(rl_md_code "${dir_label}")" "${verdict}"
    [ -z "${hint}" ] || printf '\n%s\n' "${hint}"
  } >"${work}/head.md"
  if [ "${count}" -gt 0 ]; then
    report table >"${work}/table.md"
    report guidance >"${work}/guidance.md"
    used=$(($(rl_file_bytes "${work}/head.md") + $(rl_file_bytes "${body}") + $(rl_file_bytes "${work}/table.md") + $(rl_file_bytes "${work}/guidance.md") + 8))
    open="false"
    [ "${code}" -eq 0 ] || open="true"
    report findings --argjson budget $((budget - used)) --arg open "${open}" >"${work}/findings.md"
  fi
  {
    cat "${work}/head.md"
    if [ -s "${body}" ]; then
      echo
      cat "${body}"
    fi
    if [ "${count}" -gt 0 ]; then
      echo
      cat "${work}/table.md"
      if [ -s "${work}/findings.md" ]; then
        echo
        cat "${work}/findings.md"
      fi
      echo
      cat "${work}/guidance.md"
    fi
    echo
  } >>"${summary_file}"
elif [ -s "${body}" ]; then
  cat "${body}" >>"${summary_file}"
fi

[ "${code}" -eq 0 ]
