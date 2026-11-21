#!/usr/bin/env bash
# terraform fmt and validate for the terraform-fmt-validate action. Runs in the Terraform root or module directory.
# Both checks always run, so a PR shows every problem at once.
#
# In:  FMT (true|false), VALIDATE (true|false), RECURSIVE (true|false, for fmt), GITHUB_STEP_SUMMARY, GITHUB_WORKSPACE,
#      RESULT_DIR (optional: a directory where the results are left as fmt=, init= and validate= lines, each one of
#      passed, failed, error or skipped, for terraform-lint-and-test, which then writes the heading and the verdict
#      itself), REPORT_BUDGET (optional: the most bytes the report may take, default RL_SUMMARY_BUDGET).
# Out: annotations (an unformatted file, a syntax error, a validate error: each at its file and line) and a section in the
#      job summary, always: the verdict (Passed, Failed or Skipped), and on a failure what to do and the details in folds.
#      Under RESULT_DIR only the details of a failure. Exit 1 when a check failed.
#
# Terraform's exit codes decide what a failure is: terraform fmt -check exits 3 when files need formatting (they are
# listed) and 2 when it could not read the configuration (the error is on stderr, not a list of files).
# init is its own step: when it fails, validate is skipped and the failure is reported as init's.
set -euo pipefail

# shellcheck source=../report-lib/report-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../report-lib/report-lib.sh"

summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
budget="${REPORT_BUDGET:-${RL_SUMMARY_BUDGET}}"
standalone=true
[ -z "${RESULT_DIR:-}" ] || standalone=false

# The directory as the repository sees it: "." for the repository root, else the path below it. Annotations use paths
# from the repository root, and Terraform prints them from this directory.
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
fmt_result="skipped"
init_result="skipped"
validate_result="skipped"
fmt_files=0
validate_errors=0
fmt_recursive=false
[ "${RECURSIVE:-true}" != "true" ] || fmt_recursive=true

if [ "${FMT:-true}" = "true" ]; then
  fmt_args=(-check -list=true -no-color)
  [ "${fmt_recursive}" != "true" ] || fmt_args+=(-recursive)
  echo "::group::terraform fmt ${fmt_args[*]}"
  set +e
  terraform fmt "${fmt_args[@]}" >"${work}/fmt.out" 2>"${work}/fmt.err"
  fmt_code=$?
  set -e
  rl_clean <"${work}/fmt.out"
  rl_clean <"${work}/fmt.err"
  echo "::endgroup::"
  case "${fmt_code}" in
    0) fmt_result="passed" ;;
    3)
      fmt_result="failed"
      # The listed files, one per line. With -check the list is on stdout; errors never are.
      fmt_files="$(grep -c . "${work}/fmt.out" || true)"
      n=0
      while IFS= read -r file; do
        [ -n "${file}" ] || continue
        n=$((n + 1))
        [ "${n}" -gt 50 ] || echo "::error file=$(rl_ann_prop "${prefix}${file}"),line=1,title=terraform fmt::Not formatted. Run terraform fmt." >&2
      done <"${work}/fmt.out"
      [ "${fmt_files}" -le 50 ] || echo "::notice::terraform fmt: $((fmt_files - 50)) more unformatted files are not annotated; the job summary lists them" >&2
      diff_args=(-check -diff -no-color)
      [ "${fmt_recursive}" != "true" ] || diff_args+=(-recursive)
      terraform fmt "${diff_args[@]}" >"${work}/fmt.diff" 2>/dev/null || true
      # Without the diff the list of files is still the finding.
      [ -s "${work}/fmt.diff" ] || cp "${work}/fmt.out" "${work}/fmt.diff"
      ;;
    *)
      # Exit 2 and anything else: Terraform could not check the files (a syntax error), which is not a formatting finding.
      fmt_result="error"
      message="$(sed -n 's/^Error: //p' "${work}/fmt.err" | head -1)"
      message="${message:-terraform fmt exited with code ${fmt_code}}"
      location="$(sed -n 's/^  on \(.*\) line \([0-9][0-9]*\).*/\1 \2/p' "${work}/fmt.err" | head -1)"
      if [ -n "${location}" ]; then
        echo "::error file=$(rl_ann_prop "${prefix}${location% *}"),line=${location##* },title=terraform fmt::$(rl_ann_msg "Could not check formatting: ${message}")" >&2
      else
        echo "::error title=terraform fmt::$(rl_ann_msg "Could not check formatting in ${dir_label}: ${message}")" >&2
      fi
      ;;
  esac
fi

if [ "${VALIDATE:-true}" = "true" ]; then
  echo "::group::terraform init -backend=false"
  set +e
  terraform init -backend=false -input=false -no-color >"${work}/init.out" 2>&1
  init_code=$?
  set -e
  rl_clean <"${work}/init.out"
  echo "::endgroup::"
  if [ "${init_code}" -ne 0 ]; then
    init_result="failed"
    echo "::error title=terraform init::$(rl_ann_msg "terraform init failed in ${dir_label} (exit code ${init_code}); validate was skipped")" >&2
  else
    init_result="passed"
    echo "::group::terraform validate"
    set +e
    terraform validate -no-color >"${work}/validate.out" 2>&1
    validate_code=$?
    set -e
    rl_clean <"${work}/validate.out"
    echo "::endgroup::"
    if [ "${validate_code}" -eq 0 ]; then
      validate_result="passed"
    else
      validate_result="failed"
      # The same run as JSON, for the file and line of each diagnostic.
      terraform validate -json -no-color >"${work}/validate.json" 2>/dev/null || true
      if jq -s -e 'length == 1 and (.[0] | type == "object" and (.diagnostics | type == "array"))' "${work}/validate.json" >/dev/null 2>&1; then
        validate_errors="$(jq '[.diagnostics[] | select(.severity == "error")] | length' "${work}/validate.json")"
        jq -r -L "$(rl_jq_dir)" --arg prefix "${prefix}" '
          include "report-lib";
          .diagnostics | to_entries[] | select(.key < 50) | .value
          | "::\(if .severity == "error" then "error" else "warning" end)"
            + (if .range then " file=\($prefix + .range.filename | ann_prop),line=\(.range.start.line),title=terraform validate" else " title=terraform validate" end)
            + "::\((.summary + (if (.detail // "") != "" then ": " + .detail else "" end)) | ann_msg)"' "${work}/validate.json" >&2
        extra="$(jq '(.diagnostics | length) - 50' "${work}/validate.json")"
        [ "${extra}" -le 0 ] || echo "::notice::terraform validate: ${extra} more diagnostics are not annotated; the job summary lists them" >&2
      else
        echo "::error title=terraform validate::$(rl_ann_msg "terraform validate failed in ${dir_label}")" >&2
      fi
      [ "${validate_errors}" -gt 0 ] || validate_errors="$(grep -c '^Error: ' "${work}/validate.out" || true)"
      [ "${validate_errors}" -gt 0 ] || validate_errors=1
    fi
  fi
fi

# The verdict.
plural() { # <count> <one> <many>
  if [ "$1" -eq 1 ]; then printf '1 %s' "$2"; else printf '%s %s' "$1" "$3"; fi
}
problems=""
add_problem() { problems="${problems:+${problems}; }$1"; }
case "${fmt_result}" in
  failed) if [ "${fmt_files}" -eq 1 ]; then add_problem "1 file is not formatted"; else add_problem "${fmt_files} files are not formatted"; fi ;;
  error) add_problem "terraform fmt could not read the configuration" ;;
esac
[ "${init_result}" != "failed" ] || add_problem "terraform init failed, so validate was skipped"
[ "${validate_result}" != "failed" ] || add_problem "terraform validate found $(plural "${validate_errors}" error errors)"

if [ -n "${problems}" ]; then
  verdict="Failed: ${problems}."
elif [ "${fmt_result}" = "skipped" ] && [ "${validate_result}" = "skipped" ]; then
  verdict="Skipped: terraform fmt and validate are both turned off."
elif [ "${fmt_result}" = "skipped" ]; then
  verdict="Passed: terraform validate (fmt is turned off)."
elif [ "${validate_result}" = "skipped" ]; then
  verdict="Passed: terraform fmt (validate is turned off)."
else
  verdict="Passed: terraform fmt and validate."
fi

# The details: what to do, and the output in folds. What stops the checks comes first, the formatting diff last.
body="${work}/body"
: >"${body}"
avail=$((budget - 4000))
used=0
if [ "${fmt_result}" = "failed" ]; then error_budget=$((avail * 2 / 3)); else error_budget="${avail}"; fi
fold() { # <title> <open> <budget> <mode> <input>: appends a fold to the body and counts what it took
  awk 'NF { p = 1 } p { buf[++n] = $0 } END { while (n > 0 && buf[n] ~ /^[ \t]*$/) n--; for (i = 1; i <= n; i++) print buf[i] }' "$5" >"${work}/trimmed"
  rl_output_fold "${body}" "$1" "$2" "The job log has the full output." "$3" "$4" "${work}/trimmed"
  used=$((used + RL_USED))
  if [ "${RL_USED}" -gt 0 ]; then
    echo >>"${body}"
    used=$((used + 1))
  fi
}
if [ "${fmt_result}" = "error" ]; then
  printf 'terraform fmt could not read the configuration, so it could not check the formatting. Fix the error first.\n\n' >>"${body}"
  errors="$(grep -c '^Error: ' "${work}/fmt.err" || true)"
  fold "Errors (${errors:-1})" true $((error_budget - used)) head "${work}/fmt.err"
fi
if [ "${init_result}" = "failed" ] && [ "${fmt_result}" = "error" ]; then
  printf 'terraform init failed for the same reason, so validate did not run.\n\n' >>"${body}"
elif [ "${init_result}" = "failed" ]; then
  printf 'Check module sources, provider access and credentials. validate did not run.\n\n' >>"${body}"
  fold "Init output" true $((error_budget - used)) tail "${work}/init.out"
fi
if [ "${validate_result}" = "failed" ]; then
  fold "Errors (${validate_errors})" true $((error_budget - used)) head "${work}/validate.out"
fi
if [ "${fmt_result}" = "failed" ]; then
  # shellcheck disable=SC2016 # backticks are Markdown here
  fix='Run `terraform fmt`'
  # shellcheck disable=SC2016
  [ "${fmt_recursive}" != "true" ] || fix='Run `terraform fmt -recursive`'
  printf '%s in %s and commit the result.\n\n' "${fix}" "$(rl_md_code "${dir_label}")" >>"${body}"
  # The diff is in a diff fence, so the lines show as added and removed.
  : >"${work}/changes"
  rl_output_fold "${work}/changes" "Changes (${fmt_files})" true "The job log has the full output." $((avail - used)) head "${work}/fmt.diff"
  awk '!done && /^`+text$/ { sub(/text$/, "diff"); done = 1 } { print }' "${work}/changes" >>"${body}"
fi

if [ "${standalone}" = "true" ]; then
  {
    printf '### terraform fmt and validate: %s\n\n%s\n' "$(rl_md_code "${dir_label}")" "${verdict}"
    if [ -n "${problems}" ]; then
      echo
      echo "| Check | Status |"
      echo "| --- | --- |"
      show() { printf '| %s | %s |\n' "$1" "$(printf '%s' "$2" | awk '{ print toupper(substr($0, 1, 1)) substr($0, 2) }')"; }
      [ "${fmt_result}" = "skipped" ] || show "fmt" "${fmt_result}"
      if [ "${init_result}" != "skipped" ]; then
        show "init" "${init_result}"
        show "validate" "${validate_result}"
      fi
    fi
    if [ -s "${body}" ]; then
      echo
      cat "${body}"
    fi
  } >>"${summary_file}"
elif [ -s "${body}" ]; then
  cat "${body}" >>"${summary_file}"
fi

[ -z "${RESULT_DIR:-}" ] || printf 'fmt=%s\ninit=%s\nvalidate=%s\n' "${fmt_result}" "${init_result}" "${validate_result}" >>"${RESULT_DIR}/results"

[ -z "${problems}" ]
