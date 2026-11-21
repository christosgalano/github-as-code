#!/usr/bin/env bash
# The per-directory checks of several directories in one job, for the terraform-lint-and-test action: terraform fmt and validate
# (terraform-fmt-validate), tflint (terraform-tflint) and terraform test (terraform-test), each directory in turn. One job
# shares one provider cache and one runner, where a job per directory would download the providers and bill a runner
# for each. Every directory is checked even after a failure, so a pull request shows every problem at once.
#
# In:  DIRECTORIES (JSON array of directories from the repository root; [] checks nothing), DIRECTORIES_GLOB (optional,
#      one pattern per line, from the repository root: adds every directory that holds a *.tf file and matches; * stays
#      within one path segment, ** crosses them, so modules/* is every module and modules/** also their subdirectories;
#      .terraform and .git are skipped), FMT_VALIDATE, TFLINT, TESTS
#      (true|false), TFLINT_CONFIG, MIN_SEVERITY (see terraform-tflint), GITHUB_WORKSPACE, GITHUB_STEP_SUMMARY.
#      REPORT_BUDGET (optional, default RL_SUMMARY_BUDGET: the most bytes the whole summary takes) and CHILD_BUDGET
#      (optional, default 20000: the most bytes one tool's report takes for one directory, so that one directory cannot
#      use up the budget of the others).
# Out: the annotations the three scripts write, and ONE section in the job summary for the whole job, `### lint-and-test`:
#      the verdict and a matrix of directories by tool (one column per enabled tool, always), the details of what failed
#      under `####` headings, the tflint findings by rule with why each matters and how to fix it (once, not per
#      directory), and for many directories a closed fold with every directory. Exit 1 when a check failed in any
#      directory. Exit 2, before anything runs and with the reason in the summary (`Failed: no check ran.`), when
#      DIRECTORIES is not a list of directories inside the repository, a pattern in DIRECTORIES_GLOB leaves the repository
#      or matches no directory, every check is turned off for a non-empty list, the tflint config is missing or
#      MIN_SEVERITY is not a severity. An empty list is green and says Skipped.
#
# Each script leaves its result in RESULT_DIR/results as key=value lines (fmt, init, validate, tflint, test: passed, failed,
# error or skipped; tflint_findings; the tflint findings in tflint.json) and writes the details of a failure, without a
# heading or a verdict, to the summary file it is given. summary.jq renders the parts from the results.
set -euo pipefail

: "${DIRECTORIES:?}"
# shellcheck source=../report-lib/report-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../report-lib/report-lib.sh"

workspace="${GITHUB_WORKSPACE:-${PWD}}"
actions="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
total_budget="${REPORT_BUDGET:-${RL_SUMMARY_BUDGET}}"
child_budget="${CHILD_BUDGET:-20000}"

refuse() { # <message>: a mistake in the calling workflow, so nothing runs
  echo "::error::terraform-lint-and-test: $1" >&2
  printf '### lint-and-test\n\nFailed: no check ran. %s\n\n' "$1" >>"${summary_file}"
  exit 2
}

if [ "$(jq -r 'if type == "array" and all(.[]; type == "string") then "yes" else "no" end' <<<"${DIRECTORIES}" 2>/dev/null)" != "yes" ]; then
  refuse 'directories must be a JSON array of strings, for example ["."] or ["terraform/identity"].'
fi

dirs=()
while IFS= read -r dir; do
  case "${dir}" in
    "") refuse "directories contains an empty entry." ;;
    /* | .. | ../* | */.. | */../*) refuse "'${dir}' is not a directory inside the repository." ;;
  esac
  dirs+=("${dir}")
done < <(jq -r '.[]' <<<"${DIRECTORIES}")

glob_regex() { # <pattern>: the pattern as an anchored extended regular expression
  local pattern="$1" out="" i=0 c
  while [ "${i}" -lt "${#pattern}" ]; do
    c="${pattern:${i}:1}"
    case "${c}" in
      '*')
        if [ "${pattern:$((i + 1)):1}" = '*' ]; then
          if [ "${pattern:$((i + 2)):1}" = '/' ]; then
            out="${out}(.*/)?"
            i=$((i + 3))
          else
            out="${out}.*"
            i=$((i + 2))
          fi
          continue
        fi
        out="${out}[^/]*"
        ;;
      '?') out="${out}[^/]" ;;
      '.' | '^' | '$' | '+' | '(' | ')' | '{' | '}' | '|' | "\\" | '[' | ']') out="${out}\\${c}" ;;
      *) out="${out}${c}" ;;
    esac
    i=$((i + 1))
  done
  printf '^%s$' "${out}"
}

if [ -n "${DIRECTORIES_GLOB:-}" ]; then
  # Every directory with a *.tf file, once, sorted, from the repository root.
  tf_dirs="$(cd "${workspace}" && find . \( -name .terraform -o -name .git \) -prune -o -type f -name '*.tf' -print |
    sed -e 's|/[^/]*$||' -e 's|^\./||' | LC_ALL=C sort -u)"
  listed="$(printf '%s\n' "${dirs[@]+"${dirs[@]}"}")"
  while IFS= read -r pattern; do
    pattern="${pattern#"${pattern%%[![:space:]]*}"}"
    pattern="${pattern%"${pattern##*[![:space:]]}"}"
    [ -n "${pattern}" ] || continue
    case "${pattern}" in
      /* | .. | ../* | */.. | */../*) refuse "directories-glob: '${pattern}' is not a pattern inside the repository." ;;
    esac
    regex="$(glob_regex "${pattern}")"
    matched=false
    while IFS= read -r dir; do
      [ -n "${dir}" ] || continue
      [[ "${dir}" =~ ${regex} ]] || continue
      matched=true
      if ! grep -Fxq -- "${dir}" <<<"${listed}"; then
        dirs+=("${dir}")
        listed="${listed}"$'\n'"${dir}"
      fi
    done <<<"${tf_dirs}"
    # A pattern with a typo would otherwise check nothing and pass.
    [ "${matched}" = "true" ] || refuse "directories-glob: '${pattern}' matches no directory with a .tf file."
  done <<<"${DIRECTORIES_GLOB}"
fi

# A request to check directories with every check turned off would pass having checked nothing.
if [ "${#dirs[@]}" -gt 0 ] && [ "${FMT_VALIDATE:-true}" != "true" ] && [ "${TFLINT:-true}" != "true" ] && [ "${TESTS:-true}" != "true" ]; then
  refuse "fmt-validate, tflint and tests are all turned off, so there is nothing to check. Turn one on, or do not run this job."
fi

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
    *) refuse "tflint-minimum-failure-severity must be error, warning or notice, got '${MIN_SEVERITY}'." ;;
  esac
fi

if [ "${#dirs[@]}" -eq 0 ]; then
  echo "Skipped: no directories to check."
  printf '### lint-and-test\n\nSkipped: no directories to check (the list of directories is empty).\n\n' >>"${summary_file}"
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

# Each script leaves its result in a directory of its own (RESULT_DIR) and writes its details to a file there, so this
# script can write one summary for the job.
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
    (cd "${workspace}/${dir}" && RESULT_DIR="${result_dir}" REPORT_BUDGET="${child_budget}" GITHUB_STEP_SUMMARY="${result_dir}/fmt-validate.md" "${actions}/terraform-fmt-validate/fmt-validate.sh") || ok=false
    # In case it died before it left a result.
    grep -q '^fmt=' "${result_dir}/results" 2>/dev/null || printf 'fmt=error\ninit=skipped\nvalidate=skipped\n' >>"${result_dir}/results"
  fi
  if [ "${TFLINT:-true}" = "true" ]; then
    (cd "${workspace}/${dir}" && RESULT_DIR="${result_dir}" REPORT_BUDGET="${child_budget}" GITHUB_STEP_SUMMARY="${result_dir}/tflint.md" CONFIG="${TFLINT_CONFIG:-.tflint.hcl}" "${actions}/terraform-tflint/lint.sh") || ok=false
    grep -q '^tflint=' "${result_dir}/results" 2>/dev/null || printf 'tflint=error\ntflint_findings=0\n' >>"${result_dir}/results"
  fi
  if [ "${TESTS:-true}" = "true" ]; then
    (cd "${workspace}/${dir}" && RESULT_DIR="${result_dir}" REPORT_BUDGET="${child_budget}" GITHUB_STEP_SUMMARY="${result_dir}/test.md" "${actions}/terraform-test/test.sh") || ok=false
    grep -q '^test=' "${result_dir}/results" 2>/dev/null || echo "test=error" >>"${result_dir}/results"
  fi
  if [ "${ok}" != "true" ]; then
    failed+=("${dir}")
    # Also for a check that failed without a result of its own: the directory is never shown as passed.
    echo "failed=true" >>"${result_dir}/results"
  fi
done

# One object per directory for summary.jq.
i=0
: >"${work}/all.jsonl"
while [ "${i}" -lt "${n}" ]; do
  i=$((i + 1))
  result_dir="${work}/${i}"
  tflint_file="${result_dir}/tflint.json"
  [ -f "${tflint_file}" ] || { tflint_file="${work}/no-tflint.json"; echo '{"prefix": "", "issues": []}' >"${tflint_file}"; }
  jq -n -c --rawfile dir "${result_dir}/dir" --rawfile results "${result_dir}/results" --slurpfile tflint_all "${tflint_file}" '
    $tflint_all[0] as $tflint
    | ($results | split("\n") | map(select(test("=")) | split("=") | {key: .[0], value: (.[1:] | join("="))}) | from_entries) as $r
    | {dir: $dir, exists: ($r.exists != "false"), fmt: ($r.fmt // "-"), init: ($r.init // "-"), validate: ($r.validate // "-"),
       tflint: ($r.tflint // "-"), tflint_findings: (($r.tflint_findings // "0") | tonumber),
       test: ($r.test // "-"), failed: ($r.failed == "true"), prefix: $tflint.prefix, issues: $tflint.issues}' >>"${work}/all.jsonl"
done

part() { # <part> <budget>: one part of the summary, from the results of every directory
  jq -r -s -L "$(rl_jq_dir)" --arg part "$1" --argjson budget "$2" \
    --argjson rules "$(cat "${actions}/terraform-tflint/rules.json")" --arg threshold "${MIN_SEVERITY:-}" \
    --arg fmt_validate "${FMT_VALIDATE:-true}" --arg tflint "${TFLINT:-true}" --arg tests "${TESTS:-true}" \
    -f "${actions}/terraform-lint-and-test/summary.jq" "${work}/all.jsonl"
}

trimmed() { # <file>: the file without blank lines at the start and the end
  awk 'NF { while (blanks > 0) { print ""; blanks-- } print; started = 1; next } started { blanks++ }' "$1"
}
emit() { # <file>: a tool's details, and one blank line after
  trimmed "$1"
  echo
}

# The details of each failed directory, one section per tool that has something to say, under #### headings. What a tool
# wrote about the directory is its own failure details; the verdict and the status are in the matrix.
fail_dirs=()
i=0
while [ "${i}" -lt "${n}" ]; do
  i=$((i + 1))
  result_dir="${work}/${i}"
  dir="$(cat "${result_dir}/dir")"
  if ! grep -q '^exists=false' "${result_dir}/results" && ! grep -q '^failed=true' "${result_dir}/results"; then
    continue
  fi
  fail_dirs+=("${i}")
  code_dir="$(rl_md_code "${dir}")"
  {
    if grep -q '^exists=false' "${result_dir}/results"; then
      printf '#### directory: %s\n\nThe directory does not exist in this checkout. Check the path in directories, and that the checkout has it.\n\n' "${code_dir}"
    else
      shown=false
      # Findings below tflint's threshold or above it are in the findings section, not here.
      ! grep -q '^tflint=failed' "${result_dir}/results" || shown=true
      also=""
      ! grep -q '^tflint=error' "${result_dir}/results" || also="tflint"
      ! grep -Eq '^test=(failed|error)' "${result_dir}/results" || also="${also:+${also} and }terraform test"
      if [ -s "${result_dir}/fmt-validate.md" ]; then
        printf '#### terraform fmt and validate: %s\n\n' "${code_dir}"
        emit "${result_dir}/fmt-validate.md"
        shown=true
      fi
      if grep -Eq '^(init|validate)=failed' "${result_dir}/results" && [ -n "${also}" ]; then
        # Code that does not validate stops tflint and terraform test with the same error: it is shown once.
        printf '%s also failed in %s, most likely for the same reason. Fix the error above first; the job log has their output.\n\n' "${also}" "${code_dir}"
      else
        if [ -s "${result_dir}/test.md" ]; then
          printf '#### terraform test: %s\n\n' "${code_dir}"
          emit "${result_dir}/test.md"
          shown=true
        fi
        if [ -s "${result_dir}/tflint.md" ]; then
          printf '#### tflint: %s\n\n' "${code_dir}"
          emit "${result_dir}/tflint.md"
          shown=true
        fi
      fi
      [ "${shown}" = "true" ] || printf '#### %s\n\nA check failed without a report. The job log has its output.\n\n' "${code_dir}"
    fi
  } >"${result_dir}/details.md"
done

# The budget: the matrix first, then the part of the tflint findings that is always there, then the inventory and the
# details of the failures. What is left goes to the list of findings, so a clean run with many findings has room for them.
part head $((total_budget / 3)) >"${work}/head.md"
remaining=$((total_budget - $(rl_file_bytes "${work}/head.md") - 16))
part findings 0 >"${work}/findings-min.md"
findings_min="$(rl_file_bytes "${work}/findings-min.md")"
part inventory $((remaining / 5)) >"${work}/inventory.md"
available=$((remaining - $(rl_file_bytes "${work}/inventory.md") - findings_min))
details_cap=$((available * 6 / 10))
details_used=0
shown_dirs=0
: >"${work}/details.md"
for i in "${fail_dirs[@]+"${fail_dirs[@]}"}"; do
  size="$(rl_file_bytes "${work}/${i}/details.md")"
  [ $((details_used + size)) -le "${details_cap}" ] || break
  cat "${work}/${i}/details.md" >>"${work}/details.md"
  details_used=$((details_used + size))
  shown_dirs=$((shown_dirs + 1))
done
if [ "${shown_dirs}" -lt "${#fail_dirs[@]}" ]; then
  names=""
  k=0
  for i in "${fail_dirs[@]:${shown_dirs}}"; do
    k=$((k + 1))
    [ "${k}" -gt 5 ] || names="${names:+${names}, }$(rl_md_code "$(cat "${work}/${i}/dir")")"
  done
  [ "${k}" -le 5 ] || names="${names}, and $((k - 5)) more"
  printf 'Showing details for %d of %d failing directories. The job log has the output of the rest: %s.\n\n' "${shown_dirs}" "${#fail_dirs[@]}" "${names}" >>"${work}/details.md"
fi
part findings $((remaining - details_used - $(rl_file_bytes "${work}/inventory.md"))) >"${work}/findings.md"

{
  cat "${work}/head.md"
  for f in details findings inventory; do
    if [ -s "${work}/${f}.md" ]; then
      echo
      trimmed "${work}/${f}.md"
    fi
  done
  echo
} >>"${summary_file}"

if [ "${#failed[@]}" -gt 0 ]; then
  echo "::error::terraform-lint-and-test: ${#failed[@]} of ${#dirs[@]} directories failed: ${failed[*]}" >&2
  exit 1
fi
echo "All ${#dirs[@]} directories passed."
