#!/usr/bin/env bash
# terraform test for the terraform-test action. Runs in the module (or root) directory that holds the tests.
#
# In:  FILTER (test files to run, one per line, relative to the directory; empty runs all), VERBOSE (true|false),
#      GITHUB_STEP_SUMMARY, GITHUB_WORKSPACE, RESULT_DIR (optional: a directory where the result is left as a
#      test=passed|failed|error|skipped line, for terraform-lint-and-test, which then writes the heading and the verdict
#      itself), REPORT_BUDGET (optional: the most bytes the report may take, default RL_SUMMARY_BUDGET).
# Out: a section in the job summary: the verdict (Passed, Failed or Skipped), the failing tests with their assertion
#      messages, and the output of terraform test in a fold (the end of it when it is long). Under RESULT_DIR only what
#      follows the verdict, and only for a failure. Exit 1 when a test fails, when terraform init fails, when
#      terraform test stops without a result, or when FILTER selects no tests. A directory without tests is skipped
#      (exit 0).
#
# Write tests with `command = plan` and mocked providers where you can: they need no credentials and create
# nothing. A `command = apply` run block really applies, so it needs credentials and cleans up after itself.
set -euo pipefail

# shellcheck source=../report-lib/report-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../report-lib/report-lib.sh"

summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
budget="${REPORT_BUDGET:-${RL_SUMMARY_BUDGET}}"
standalone=true
[ -z "${RESULT_DIR:-}" ] || standalone=false

# The directory as the repository sees it: "." for the repository root, else the path below it.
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
body="${work}/body"
: >"${body}"

# Leaves the result for the bundle, and writes the report: heading and verdict when standalone, then the body. Under
# RESULT_DIR only a failure writes anything, and only its body: the bundle's table says the rest.
finish_report() { # <verdict> <passed|failed|error|skipped>
  [ -z "${RESULT_DIR:-}" ] || echo "test=$2" >>"${RESULT_DIR}/results"
  if [ "${standalone}" = "true" ]; then
    {
      printf '### terraform test: %s\n\n%s\n' "$(rl_md_code "${dir_label}")" "$1"
      if [ -s "${body}" ]; then
        echo
        cat "${body}"
      fi
    } >>"${summary_file}"
  elif [ "$2" = "failed" ] || [ "$2" = "error" ]; then
    cat "${body}" >>"${summary_file}"
  fi
}

stop() { # <result> <verdict> <annotation> <advice>: a run that cannot go on, with the reason in the log and the summary
  echo "::error title=terraform test::$(rl_ann_msg "$3")" >&2
  printf '%s\n' "$4" >"${body}"
  finish_report "$2" "$1"
  exit 1
}

filters=()
while IFS= read -r file; do
  file="${file%$'\r'}"
  file="${file#"${file%%[![:space:]]*}"}"
  file="${file%"${file##*[![:space:]]}"}"
  [ -z "${file}" ] || filters+=("${file}")
done <<<"${FILTER:-}"
args=(-no-color)
[ "${VERBOSE:-false}" != "true" ] || args+=(-verbose)
for file in ${filters[@]+"${filters[@]}"}; do
  args+=("-filter=${file}")
  # Terraform only warns about a file it cannot find and passes with no tests, so a typo would be a green run.
  [ -f "${file}" ] || stop error "Failed: the filter names a test file that does not exist: $(rl_md_code "${file}")." \
    "terraform test: the filter names a test file that does not exist in ${dir_label}: ${file}" \
    "The filter lists test files relative to the working directory (${dir_label}), one per line. Check the path."
done

init_out="${work}/init.out"
echo "::group::terraform init -backend=false"
set +e
terraform init -backend=false -input=false -no-color >"${init_out}" 2>&1
init_code=$?
set -e
rl_clean <"${init_out}"
echo "::endgroup::"
if [ "${init_code}" -ne 0 ]; then
  echo "::error title=terraform test::$(rl_ann_msg "terraform test did not run in ${dir_label}: terraform init failed (exit code ${init_code})")" >&2
  printf 'Check module sources, provider access and credentials. The tests did not run.\n\n' >"${body}"
  rl_output_fold "${body}" "terraform init output" true "The job log has the full output." "$((budget - 2000))" tail "${init_out}"
  finish_report "Failed: terraform init failed (exit code ${init_code}); the tests did not run." error
  exit 1
fi

out="${work}/test.out"
echo "::group::terraform test ${args[*]}"
set +e
terraform test "${args[@]}" >"${out}" 2>&1
code=$?
set -e
rl_clean <"${out}"
echo "::endgroup::"

# Terraform's own result line: "Success! 2 passed, 0 failed." / "Failure! 2 passed, 2 failed, 1 skipped."
result_line="$(grep -E '^(Success|Failure)! [0-9]+ passed, [0-9]+ failed' "${out}" | tail -1 || true)"
passed=0
failed=0
skipped=0
if [ -n "${result_line}" ]; then
  passed="$(sed -n 's/^[A-Za-z]*! \([0-9][0-9]*\) passed.*/\1/p' <<<"${result_line}")"
  failed="$(sed -n 's/.* \([0-9][0-9]*\) failed.*/\1/p' <<<"${result_line}")"
  skipped="$(sed -n 's/.* \([0-9][0-9]*\) skipped.*/\1/p' <<<"${result_line}")"
  skipped="${skipped:-0}"
fi
total=$((passed + failed + skipped))

# The errors Terraform printed, one tab-separated line each: file, line, run, summary, detail. The detail is the first
# paragraph after the code excerpt, which for a failed assertion is its error_message.
failures="${work}/failures.tsv"
awk '
  function clean(s) { gsub(/\t/, " ", s); return s }
  function flush() {
    if (have) { printf "%s\t%s\t%s\t%s\t%s\n", file, line, run, summary, detail }
    have = 0; state = 0; summary = ""; detail = ""; file = ""; line = ""; run = ""
  }
  function marker(l) {
    return (l ~ /\.\.\. (in progress|tearing down|pass|fail|skip)$/ || l ~ /^(Success|Failure)! / || l ~ /^(Error|Warning): /)
  }
  {
    l = $0
    if (state == 3) {
      if (l == "" || marker(l)) { flush() } else { detail = detail " " clean(l); next }
    }
    if (state == 2) {
      if (marker(l)) { flush() }
      else if (l == "" || l ~ /^ /) { next }
      else { detail = clean(l); state = 3; next }
    }
    if (state == 1) {
      if (l ~ /^  on .* line [0-9]+/) {
        s = substr(l, 6)
        i = index(s, " line ")
        file = substr(s, 1, i - 1)
        rest = substr(s, i + 6)
        line = rest; sub(/[^0-9].*$/, "", line)
        run = ""
        j = index(rest, "in run \"")
        if (j > 0) { run = substr(rest, j + 8); sub(/"[^"]*$/, "", run) }
        state = 2
        next
      }
      if (l == "") { next }
      if (marker(l)) { flush() } else { detail = clean(l); state = 3; next }
    }
    if (l ~ /^Error: /) { flush(); summary = clean(substr(l, 8)); have = 1; state = 1 }
  }
  END { flush() }' "${out}" >"${failures}"
failure_count="$(wc -l <"${failures}" | tr -d ' ')"

# An annotation on the line of each error: the first 50, and a notice for the rest.
annotate() {
  local file line run summary detail n=0 message props
  while IFS=$'\t' read -r file line run summary detail; do
    n=$((n + 1))
    [ "${n}" -le 50 ] || break
    message="${summary}"
    [ -z "${run}" ] || message="run \"${run}\": ${message}"
    [ -z "${detail}" ] || message="${message}: ${detail}"
    props=" title=terraform test"
    if [ -n "${file}" ] && [ -n "${line}" ]; then
      props=" file=$(rl_ann_prop "${prefix}${file}"),line=${line},title=terraform test"
    fi
    echo "::error${props}::$(rl_ann_msg "${message}")" >&2
  done <"${failures}"
  if [ "${failure_count}" -gt 50 ]; then
    echo "::notice::terraform test: $((failure_count - 50)) more errors are not annotated; the job summary lists them" >&2
  fi
}

# The failing tests as a table, then Terraform's own output in a fold (its end when it is long: the result is there).
failure_body() { # <advice>
  [ -z "$1" ] || printf '%s\n\n' "$1" >>"${body}"
  if [ "${failure_count}" -gt 0 ]; then
    jq -Rr -L "$(rl_jq_dir)" --argjson budget "$((budget / 3))" --argjson total "${failure_count}" '
      include "report-lib";
      [., inputs | split("\t")
        | "| \(if .[2] == "" then "-" else (.[2] | clip_bytes(200) | md_code_cell) end) | \((.[0] + (if .[1] != "" then ":" + .[1] else "" end)) | clip_bytes(300) | md_code_cell) | \(((.[3] + (if .[4] != "" then ": " + .[4] else "" end)) | clip_bytes(400)) | md_cell) |"
      ] as $rows
      | ($rows | fit_rows($budget)) as $fit
      | (if $fit.n < $total then showing($fit.n; $total; "errors"; "The full output has the rest.") + "\n" else empty end),
        "| Run | Location | Message |", "| --- | --- | --- |",
        $rows[:$fit.n][]' <"${failures}" >>"${body}"
    echo >>"${body}"
  fi
  rl_output_fold "${body}" "Full output" true "The job log has the full output." "$((budget - $(rl_file_bytes "${body}") - 1500))" tail "${out}"
}

if [ -z "${result_line}" ]; then
  annotate
  if [ "${code}" -eq 0 ]; then
    echo "::error title=terraform test::$(rl_ann_msg "terraform test printed no result in ${dir_label}, so the tests cannot be counted")" >&2
    verdict="Failed: terraform test exited 0 but printed no result, so the tests cannot be counted."
  else
    echo "::error title=terraform test::$(rl_ann_msg "terraform test stopped without a result in ${dir_label} (exit code ${code})")" >&2
    verdict="Failed: terraform test stopped without a result (exit code ${code})."
  fi
  failure_body "The tests did not finish. The errors are the cause; check the test files and the module."
  finish_report "${verdict}" error
  exit 1
fi

if [ "${code}" -ne 0 ] || [ "${failed}" -gt 0 ]; then
  [ "${code}" -ne 0 ] || code=1
  if [ "${failure_count}" -gt 0 ]; then
    annotate
  else
    echo "::error title=terraform test::$(rl_ann_msg "terraform test failed in ${dir_label}: ${failed} of ${total} tests failed")" >&2
  fi
  failure_body ""
  verdict="Failed: ${failed} of ${total} tests failed"
  [ "${total}" -ne 1 ] || verdict="Failed: 1 of 1 test failed"
  [ "${skipped}" -eq 0 ] || verdict="${verdict}, ${skipped} skipped"
  finish_report "${verdict}." failed
  exit "${code}"
fi

if [ "${total}" -eq 0 ]; then
  if [ "${#filters[@]}" -gt 0 ]; then
    stop error "Failed: the filter selected no tests." "terraform test: the filter selected no tests in ${dir_label}" \
      "The files named in the filter hold no run blocks. Check the filter against the test files in ${dir_label}."
  fi
  echo "terraform test: no tests in ${dir_label}"
  finish_report "Skipped: no tests found (no *.tftest.hcl or *.tftest.json files with run blocks)." skipped
  exit 0
fi

# A pass is one line. The output the caller asked for with verbose stays in a closed fold.
verdict="Passed: ${passed} tests passed"
[ "${passed}" -ne 1 ] || verdict="Passed: 1 test passed"
[ "${skipped}" -eq 0 ] || verdict="${verdict}, ${skipped} skipped"
if [ "${VERBOSE:-false}" = "true" ] && [ "${standalone}" = "true" ]; then
  rl_output_fold "${body}" "Full output" false "The job log has the full output." "$((budget - 1500))" tail "${out}"
fi
finish_report "${verdict}." passed
exit 0
