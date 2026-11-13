#!/usr/bin/env bash
# The per-directory checks of several directories in one job, for the terraform-lint-and-test action: terraform fmt and validate
# (terraform-fmt-validate), tflint (terraform-tflint) and terraform test (terraform-test), each directory in turn. One job
# shares one provider cache and one runner, where a job per directory would download the providers and bill a runner
# for each. Every directory is checked even after a failure, so a pull request shows every problem at once.
#
# In:  DIRECTORIES (JSON array of directories from the repository root; [] checks nothing), FMT_VALIDATE, TFLINT, TESTS
#      (true|false), TFLINT_CONFIG, MIN_SEVERITY (see terraform-tflint), GITHUB_WORKSPACE, GITHUB_STEP_SUMMARY.
#      DETAILS_MAX_BYTES (optional, default 600000: how much failure output the summary takes; GitHub drops a job summary
#      over 1 MiB, so the output of the directories past that stays in the job log and the summary says which).
# Out: the annotations the three scripts write, and ONE section in the job summary for the whole job: the verdict and
#      which checks ran (always, also when nothing was found), a table of the directories that failed or have findings,
#      the tflint findings by rule with why each matters and how to fix it (once, not per directory), and the output of
#      each failed fmt, validate or test. Exit 1 when a check failed in any directory. Exit 2, before anything runs and
#      with the reason in the summary, when DIRECTORIES is not a list of directories inside the repository, the tflint
#      config is missing or MIN_SEVERITY is not a severity.
set -euo pipefail

: "${DIRECTORIES:?}"
workspace="${GITHUB_WORKSPACE:-${PWD}}"
actions="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"

refuse() { # <message>: a mistake in the calling workflow, so nothing runs
  echo "::error::terraform-lint-and-test: $1" >&2
  printf '### lint-and-test\n\nFailed before any check ran: %s\n\n' "$1" >>"${summary_file}"
  exit 2
}

if [ "$(jq -r 'if type == "array" and all(.[]; type == "string") then "yes" else "no" end' <<<"${DIRECTORIES}" 2>/dev/null)" != "yes" ]; then
  refuse 'directories must be a JSON array of strings, for example ["."] or ["terraform/access"]'
fi

dirs=()
while IFS= read -r dir; do
  case "${dir}" in
    "" | /* | .. | ../* | */.. | */../*) refuse "'${dir}' is not a directory inside the repository" ;;
  esac
  dirs+=("${dir}")
done < <(jq -r '.[]' <<<"${DIRECTORIES}")

# Checked once here: in the loop the same mistake would fail every directory, each with the same message.
if [ "${TFLINT:-true}" = "true" ]; then
  tflint_config="${TFLINT_CONFIG:-.tflint.hcl}"
  case "${tflint_config}" in
    /*) ;;
    *) tflint_config="${workspace}/${tflint_config}" ;;
  esac
  [ -f "${tflint_config}" ] || refuse "tflint config file not found: ${TFLINT_CONFIG:-.tflint.hcl}. Add a .tflint.hcl to the repository root, or set tflint-config."
  case "${MIN_SEVERITY:-}" in
    "" | error | warning | notice) ;;
    *) refuse "tflint-minimum-failure-severity must be error, warning or notice, got '${MIN_SEVERITY}'" ;;
  esac
fi

if [ "${#dirs[@]}" -eq 0 ]; then
  echo "No directories to check."
  printf '### lint-and-test: 0 directories\n\nNothing to check: the list of directories is empty.\n\n' >>"${summary_file}"
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

# Each script leaves its result in a directory of its own (RESULT_DIR) and writes its summary section to a file there, so
# this script can write one summary for the job.
failed=()
n=0
for dir in "${dirs[@]}"; do
  n=$((n + 1))
  echo "== ${dir}"
  result_dir="${work}/${n}"
  mkdir -p "${result_dir}"
  printf '%s' "${dir}" >"${result_dir}/dir"
  : >"${result_dir}/results"
  if [ ! -d "${workspace}/${dir}" ]; then
    echo "::error::terraform-lint-and-test: directory '${dir}' does not exist in this checkout" >&2
    echo "exists=false" >"${result_dir}/results"
    failed+=("${dir}")
    continue
  fi
  ok=true
  if [ "${FMT_VALIDATE:-true}" = "true" ]; then
    (cd "${workspace}/${dir}" && RESULT_DIR="${result_dir}" GITHUB_STEP_SUMMARY="${result_dir}/fmt-validate.md" "${actions}/terraform-fmt-validate/fmt-validate.sh") || ok=false
  fi
  if [ "${TFLINT:-true}" = "true" ]; then
    (cd "${workspace}/${dir}" && RESULT_DIR="${result_dir}" GITHUB_STEP_SUMMARY="${result_dir}/tflint.md" CONFIG="${TFLINT_CONFIG:-.tflint.hcl}" "${actions}/terraform-tflint/lint.sh") || {
      ok=false
      # In case tflint died before it left a result.
      grep -q '^tflint=' "${result_dir}/results" 2>/dev/null || printf 'tflint=failed\ntflint_findings=0\ntflint_error=true\n' >>"${result_dir}/results"
    }
  fi
  if [ "${TESTS:-true}" = "true" ]; then
    (cd "${workspace}/${dir}" && RESULT_DIR="${result_dir}" GITHUB_STEP_SUMMARY="${result_dir}/test.md" "${actions}/terraform-test/test.sh") || {
      ok=false
      grep -q '^test=' "${result_dir}/results" 2>/dev/null || echo "test=failed" >>"${result_dir}/results"
    }
  fi
  if [ "${ok}" != "true" ]; then
    failed+=("${dir}")
    # Also for a check that died without leaving its own result: the directory is never shown as passed.
    echo "failed=true" >>"${result_dir}/results"
  fi
done

# One object per directory for summary.jq.
i=0
: >"${work}/all.jsonl"
while [ "${i}" -lt "${n}" ]; do
  i=$((i + 1))
  result_dir="${work}/${i}"
  tflint_json='{"prefix": "", "issues": []}'
  [ ! -f "${result_dir}/tflint.json" ] || tflint_json="$(cat "${result_dir}/tflint.json")"
  jq -n -c --rawfile dir "${result_dir}/dir" --rawfile results "${result_dir}/results" --argjson tflint "${tflint_json}" '
    ($results | split("\n") | map(select(test("=")) | split("=") | {key: .[0], value: (.[1:] | join("="))}) | from_entries) as $r
    | {dir: $dir, exists: ($r.exists != "false"), fmt: ($r.fmt // "-"), validate: ($r.validate // "-"),
       tflint: ($r.tflint // "-"), tflint_findings: (($r.tflint_findings // "0") | tonumber), tflint_error: ($r.tflint_error == "true"),
       test: ($r.test // "-"), failed: ($r.failed == "true"), prefix: $tflint.prefix, issues: $tflint.issues}
    | .fmt |= (if . == "skipped" then "-" else . end) | .validate |= (if . == "skipped" then "-" else . end)' >>"${work}/all.jsonl"
done
{
  jq -r -s --argjson rules "$(cat "${actions}/terraform-tflint/rules.json")" --arg threshold "${MIN_SEVERITY:-}" \
    --arg fmt_validate "${FMT_VALIDATE:-true}" --arg tflint "${TFLINT:-true}" --arg tests "${TESTS:-true}" \
    -f "${actions}/terraform-lint-and-test/summary.jq" "${work}/all.jsonl"
  # The output of what failed, per directory: fmt, validate and test (tflint findings are in the table above; a tflint
  # that could not run says why here). Up to DETAILS_MAX_BYTES; past that the summary names the directories.
  budget="${DETAILS_MAX_BYTES:-600000}"
  omitted=""
  i=0
  while [ "${i}" -lt "${n}" ]; do
    i=$((i + 1))
    result_dir="${work}/${i}"
    : >"${result_dir}/details.md"
    [ ! -s "${result_dir}/fmt-validate.md" ] || cat "${result_dir}/fmt-validate.md" >>"${result_dir}/details.md"
    also=""
    ! grep -q '^tflint_error=true' "${result_dir}/results" || also="tflint"
    ! grep -q '^test=failed' "${result_dir}/results" || also="${also:+${also} and }terraform test"
    if grep -q '^validate=failed' "${result_dir}/results" && [ -n "${also}" ]; then
      # Code that does not validate stops tflint and terraform test with the same error: it is shown once.
      printf '%s\n\n' "${also} also failed in \`$(cat "${result_dir}/dir")\`, most likely for the same reason. Fix the error above first; the job log has their output." >>"${result_dir}/details.md"
    else
      if grep -q '^test=failed' "${result_dir}/results" && [ -s "${result_dir}/test.md" ]; then
        cat "${result_dir}/test.md" >>"${result_dir}/details.md"
      fi
      if grep -q '^tflint_error=true' "${result_dir}/results" && [ -s "${result_dir}/tflint.md" ]; then
        cat "${result_dir}/tflint.md" >>"${result_dir}/details.md"
      fi
    fi
    [ -s "${result_dir}/details.md" ] || continue
    size="$(wc -c <"${result_dir}/details.md" | tr -d ' ')"
    if [ "${size}" -le "${budget}" ]; then
      cat "${result_dir}/details.md"
      budget=$((budget - size))
    else
      omitted="${omitted:+${omitted}, }\`$(cat "${result_dir}/dir")\`"
    fi
  done
  if [ -n "${omitted}" ]; then
    printf 'The output of these failed directories is in the job log, not here (a job summary has a size limit): %s.\n\n' "${omitted}"
  fi
} >>"${summary_file}"

if [ "${#failed[@]}" -gt 0 ]; then
  echo "::error::terraform-lint-and-test: ${#failed[@]} of ${#dirs[@]} directories failed: ${failed[*]}" >&2
  exit 1
fi
echo "All ${#dirs[@]} directories passed."
