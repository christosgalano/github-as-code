#!/usr/bin/env bash
# tflint for the terraform-tflint action. Runs in the directory to lint.
#
# In:  CONFIG (path to .tflint.hcl; relative paths are from the workspace root), RECURSIVE (true|false),
#      MIN_SEVERITY (error|warning|notice, optional: the lowest severity that fails; empty keeps tflint's default),
#      GITHUB_STEP_SUMMARY. GITHUB_TOKEN, when set, is used by tflint --init to download rulesets. RESULT_DIR (optional:
#      a directory where the result is left as tflint=... lines and the findings as tflint.json, for
#      terraform-lint-and-test, which writes one summary over all directories).
# Out: when there are findings, a section in the job summary (a findings table, with why each rule matters and how to fix it)
#      and an annotation per finding (the first 50); nothing in the summary for a clean directory. Exit 1 when tflint fails
#      the run or cannot run. When it cannot run (no config, a bad threshold, a failed tflint --init, broken syntax), the
#      summary says why.
set -euo pipefail

: "${CONFIG:?}"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
dir_label="${PWD#"${GITHUB_WORKSPACE:-}/"}"
# Paths in annotations are from the repository root; tflint prints them from this directory.
prefix=""
if [ "${dir_label}" != "${PWD}" ]; then prefix="${dir_label}/"; else dir_label="."; fi
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

could_not_run() { # <exit code> <what happened> [output]: the reason goes to the summary, not only to the log
  echo "::error::terraform-tflint: $2${3:+ The job summary has the output.}" >&2
  {
    echo "### tflint: \`${dir_label}\`"
    echo
    echo "Failed: tflint could not run. $2"
    echo
    if [ -n "${3:-}" ]; then
      echo '```'
      printf '%s\n' "$3"
      echo '```'
      echo
    fi
  } >>"${summary_file}"
  [ -z "${RESULT_DIR:-}" ] || printf 'tflint=failed\ntflint_findings=0\ntflint_error=true\n' >>"${RESULT_DIR}/results"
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
  *) could_not_run 2 "minimum-failure-severity must be error, warning or notice, got '${MIN_SEVERITY}'" ;;
esac

echo "::group::tflint --init"
set +e
init_out="$(tflint --version 2>&1 && tflint --init --config "${config}" 2>&1)"
init_code=$?
set -e
echo "${init_out}"
echo "::endgroup::"
if [ "${init_code}" -ne 0 ]; then
  could_not_run "${init_code}" "tflint --init failed in ${dir_label} (exit code ${init_code}): it could not read the config or download a ruleset." "$(tail -c 1000 <<<"${init_out}")"
fi

report() { # <mode>
  jq -r --arg mode "$1" --arg prefix "${prefix}" --argjson rules "$(cat "${here}/rules.json")" -f "${here}/report.jq" <<<"${json}"
}

echo "::group::tflint ${args[*]}"
# JSON on stdout, anything that went wrong on stderr. Exit code 2 means findings at or above the threshold.
err="$(mktemp)"
trap 'rm -f "${err}"' EXIT
set +e
json="$(tflint "${args[@]}" 2>"${err}")"
code=$?
set -e
if [ "$(jq -r 'if type == "object" then "yes" else "no" end' <<<"${json}" 2>/dev/null)" != "yes" ]; then
  # Not a report: tflint failed before it could lint (bad config, broken syntax).
  cat "${err}"
  echo "::endgroup::"
  message="$(head -c 1000 "${err}")"
  [ "${code}" -ne 0 ] || code=1
  could_not_run "${code}" "It stopped in ${dir_label} before it could lint (exit code ${code})." "${message}"
fi
report log
cat "${err}"
echo "::endgroup::"

count="$(jq '(.issues // []) | length' <<<"${json}")"
# Errors are problems tflint ran into (invalid syntax, a failing rule), not findings. Their text can carry colour codes.
strip_ansi='gsub("\u001b\\[[0-9;]*m"; "")'
errors="$(jq -r "(.errors // [])[] | (if .range then \"\(.range.filename):\(.range.start.line): \" else \"\" end) + (.message | ${strip_ansi})" <<<"${json}")"
[ -z "${errors}" ] || [ "${code}" -ne 0 ] || code=1
report annotations
jq -r --arg prefix "${prefix}" "
  def esc: gsub(\"%\"; \"%25\") | gsub(\"\\r\"; \"%0D\") | gsub(\"\\n\"; \"%0A\");
  def prop: esc | gsub(\":\"; \"%3A\") | gsub(\",\"; \"%2C\");
  (.errors // [])[] | \"::error\" + (if .range then \" file=\\(\$prefix + .range.filename | prop),line=\\(.range.start.line)\" else \"\" end) + \"::\\(.message | ${strip_ansi} | esc)\"
" <<<"${json}"
if [ "${code}" -ne 0 ]; then
  echo "::error::tflint failed in ${dir_label} (exit code ${code})" >&2
fi

if [ "${code}" -eq 0 ]; then
  if [ "${count}" -eq 0 ]; then
    result="Passed: no findings."
  else
    result="Passed: ${count} finding(s), none at or above the failure threshold (${MIN_SEVERITY:-any})."
  fi
elif [ -n "${errors}" ]; then
  if [ "${count}" -eq 0 ]; then result="Failed: tflint reported errors (below)."; else result="Failed: ${count} finding(s), and tflint reported errors (below)."; fi
else
  if [ -n "${MIN_SEVERITY:-}" ]; then
    threshold="Findings at ${MIN_SEVERITY} or above fail."
  else
    threshold="Any finding fails; minimum-failure-severity sets a threshold, and .tflint.hcl which rules run."
  fi
  result="Failed: ${count} finding(s). ${threshold}"
fi

if [ -n "${RESULT_DIR:-}" ]; then
  tflint_result="passed"
  [ "${code}" -eq 0 ] || tflint_result="failed"
  printf 'tflint=%s\ntflint_findings=%s\n' "${tflint_result}" "${count}" >>"${RESULT_DIR}/results"
  [ -z "${errors}" ] || echo "tflint_error=true" >>"${RESULT_DIR}/results"
  jq -c --arg prefix "${prefix}" '{prefix: $prefix, issues: (.issues // [])}' <<<"${json}" >"${RESULT_DIR}/tflint.json"
fi

# A clean directory writes nothing: with many directories a "passed" section for each would bury the ones with findings.
if [ "${code}" -eq 0 ] && [ "${count}" -eq 0 ]; then
  echo "tflint: no findings in ${dir_label}"
  exit 0
fi

{
  echo "### tflint: \`${dir_label}\`"
  echo
  echo "${result}"
  if [ -n "${errors}" ]; then
    echo
    echo '```'
    printf '%s\n' "${errors}"
    echo '```'
  fi
  if [ "${count}" -gt 0 ]; then
    echo
    report markdown
  fi
  echo
} >>"${summary_file}"

exit "${code}"
