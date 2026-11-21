#!/usr/bin/env bash
# trivy config (misconfiguration scan of Terraform) for the terraform-trivy action. Runs in the repository root.
#
# The policy lives in the repository's trivy.yaml. Inputs only override what they set; empty ones leave the
# config file in charge.
#
# In:  TARGET, CONFIG (path to trivy.yaml, may be empty for none), SEVERITY, EXIT_CODE, REPORT_ONLY (true|false),
#      IGNOREFILE, SKIP_DIRS (comma separated), TF_VARS (one var file per line), REPORT_DIR (default RUNNER_TEMP),
#      GITHUB_STEP_SUMMARY, GITHUB_OUTPUT.
# Out: outputs report-path (Markdown, usable as extra-markdown-path of terraform-plan) and exit-code (trivy's own).
#      The report lists each finding and, once per check, why it matters and how to fix it; each finding is also an
#      annotation on its file and line. Exits with trivy's exit code, so findings above the configured severity fail
#      the step unless REPORT_ONLY is true.
#      Trivy exits 0 when it logs an error and scans on (a .tf file that does not parse, for instance), so its exit
#      code is not enough: the log and the report are read too, and any error, an empty scan of a target that has
#      .tf files, an unreadable report or a crash fails the step. Report-only softens findings, never these.
#      The report stays within RL_SUMMARY_BUDGET bytes (report-lib).
set -euo pipefail
# shellcheck source=../report-lib/report-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../report-lib/report-lib.sh"

target="${TARGET:-.}"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
out="${GITHUB_OUTPUT:-/dev/null}"
report_dir="${REPORT_DIR:-${RUNNER_TEMP:-/tmp}}"
mkdir -p "${report_dir}"
results="${report_dir}/terraform-trivy.json"
report="${report_dir}/terraform-trivy.md"
log="${report_dir}/terraform-trivy.log"
clean_log="${log}.clean"
errors="${report_dir}/terraform-trivy.errors"
parts="${report_dir}/terraform-trivy.part"
report_only="${REPORT_ONLY:-false}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Paths in the results are from the scan target; annotations need them from the repository root.
prefix=""
case "${target}" in
  . | ./) ;;
  *) prefix="${target%/}/" ;;
esac
render() { # <mode>
  jq -r -L "$(rl_jq_dir)" --arg mode "$1" --arg prefix "${prefix}" --arg report_only "${report_only}" -f "${here}/report.jq" "${results}"
}
# trivy quotes the source around a parse error in a cause="..." attribute; that can be a line with a secret in it,
# and err="..." already says where and what, so it is dropped from everything shown.
strip_cause() { sed -E 's/[[:space:]]cause="([^"\\]|\\.)*"//g'; }
count() { if [ "$1" -eq 1 ]; then echo "1 $2"; else echo "$1 $2s"; fi; }

args=(config --format json --output "${results}")
if [ -n "${CONFIG:-}" ]; then
  if [ ! -f "${CONFIG}" ]; then
    echo "::error::terraform-trivy: config file not found: ${CONFIG}. Add a trivy.yaml to the repository root, or set config to an empty string." >&2
    exit 2
  fi
  args+=(--config "${CONFIG}")
fi
[ -z "${SEVERITY:-}" ] || args+=(--severity "${SEVERITY}")
[ -z "${IGNOREFILE:-}" ] || args+=(--ignorefile "${IGNOREFILE}")
[ -z "${SKIP_DIRS:-}" ] || args+=(--skip-dirs "${SKIP_DIRS}")
if [ -n "${TF_VARS:-}" ]; then
  joined=""
  while IFS= read -r line; do
    [ -z "${line}" ] || joined="${joined:+${joined},}${line}"
  done <<<"${TF_VARS}"
  [ -z "${joined}" ] || args+=(--tf-vars "${joined}")
fi
if [ "${report_only}" = "true" ]; then
  args+=(--exit-code 0)
elif [ -n "${EXIT_CODE:-}" ]; then
  args+=(--exit-code "${EXIT_CODE}")
fi
args+=("${target}")

echo "::group::trivy ${args[*]}"
# sed reads to the end, unlike head: under pipefail a closed pipe would fail the step.
trivy --version | sed -n 1p
# The JSON goes to a file, progress and errors to stderr: both are kept, because an error is logged and the exit code
# stays 0.
rm -f "${results}"
set +e
trivy "${args[@]}" >"${log}" 2>&1
code=$?
set -e
rl_clean <"${log}" | strip_cause >"${clean_log}"
rm -f "${log}"
# A line of the output must not start a workflow command.
sed 's/^::/ ::/' "${clean_log}"

# The errors and fatal errors trivy logged, without the timestamp, one line each, the same line once.
awk '
  /^[0-9][0-9T:.+Z-]*[[:space:]]+(ERROR|FATAL)[[:space:]]/ {
    sub(/^[^[:space:]]+[[:space:]]+/, "")
    gsub(/\t/, "  ")
    if (length($0) > 1000) $0 = substr($0, 1, 1000) "..."
    if (!seen[$0]++) print
  }' "${clean_log}" >"${errors}"
n_errors="$(wc -l <"${errors}" | tr -d ' ')"

# Annotations for the errors: the file when trivy names one. They are capped like the findings.
error_annotations() {
  awk '
    function unq(s) { gsub(/\\"/, "\"", s); gsub(/\\n/, " ", s); gsub(/\\\\/, "\\", s); return s }
    {
      file = ""; err = ""
      if (match($0, /file_path="([^"\\]|\\.)*"/)) file = unq(substr($0, RSTART + 11, RLENGTH - 12))
      if (match($0, /err="([^"\\]|\\.)*"/)) err = unq(substr($0, RSTART + 5, RLENGTH - 6))
      if (err == "") { err = $0; sub(/^(ERROR|FATAL)[[:space:]]+/, "", err) }
      printf "%s\037%s\n", file, err
    }' "${errors}" | {
    local n=0 file message
    while IFS=$'\037' read -r file message; do
      n=$((n + 1))
      if [ "${n}" -gt 50 ]; then continue; fi
      if [ -n "${file}" ]; then
        echo "::error file=$(rl_ann_prop "${prefix}${file}"),title=Trivy error::$(rl_ann_msg "${message}")"
      else
        echo "::error::$(rl_ann_msg "trivy: ${message}")"
      fi
    done
    if [ "${n}" -gt 50 ]; then
      echo "::notice::Trivy: $((n - 50)) of ${n} errors are not annotated (the limit is 50); the job log has them all"
    fi
  }
}

# The failure report: heading, the verdict (cause and next step), then the output in a fold, within the budget.
finish_failed() { # <verdict> <fold title> <fold file> <mode>
  {
    echo "### trivy: $(rl_md_code "${target}")"
    echo
    echo "$1"
    echo
  } >"${report}"
  if [ -s "$3" ]; then
    rl_output_fold "${report}" "$2" true "The job log has the full output." $((RL_SUMMARY_BUDGET - $(rl_file_bytes "${report}") - 8)) "$4" "$3"
  fi
  echo >>"${report}"
  cat "${report}" >>"${summary_file}"
  { echo "report-path=${report}"; echo "exit-code=${code}"; } >>"${out}"
  [ "${code}" -ne 0 ] || code=1
  exit "${code}"
}

if [ "$(jq -r 'if type == "object" then "yes" else "no" end' "${results}" 2>/dev/null)" != "yes" ]; then
  echo "::endgroup::"
  if [ "${code}" -ne 0 ]; then
    cause="trivy could not scan the target (exit code ${code})"
  else
    cause="trivy exited with code 0 but wrote no readable report, so nothing was checked"
  fi
  echo "::error::$(rl_ann_msg "${cause}; the output is in the job log and the summary")" >&2
  if [ "${n_errors}" -gt 0 ]; then error_annotations; fi
  verdict="Failed: ${cause}. Read the output below, fix the cause and run the scan again."
  [ "${report_only}" != "true" ] || verdict="${verdict} Report-only mode only softens findings, not this."
  if [ "${n_errors}" -gt 0 ]; then
    finish_failed "${verdict}" "Errors (${n_errors})" "${errors}" head
  fi
  finish_failed "${verdict}" "Full output" "${clean_log}" tail
fi

render log
echo "::endgroup::"
render annotations
if [ "${n_errors}" -gt 0 ]; then error_annotations; fi
findings="$(jq '[.Results[]? | (.Misconfigurations // [])[] | select(.Status == "FAIL")] | length' "${results}")"
successes="$(jq '[.Results[]? | (.MisconfSummary.Successes // 0)] | add // 0' "${results}")"
results_n="$(jq '[.Results[]?] | length' "${results}")"
counts="$(render counts)"

# An empty scan of a target that has Terraform is not a clean scan: the files were not read.
empty_scan=""
if [ "${results_n}" -eq 0 ]; then
  first_tf="$({ find "${target}" -name '*.tf' -not -path '*/.terraform/*' 2>/dev/null || true; } | sed -n 1p)"
  [ -z "${first_tf}" ] || empty_scan="${first_tf}"
fi

# --- the verdict ------------------------------------------------------------------------------------------------------
callout=""
if [ "${n_errors}" -gt 0 ] || [ -n "${empty_scan}" ]; then
  if [ "${n_errors}" -gt 0 ]; then
    files="$(awk '
      match($0, /file_path="([^"\\]|\\.)*"/) { f = substr($0, RSTART + 11, RLENGTH - 12); if (!seen[f]++) { n++; if (n <= 3) list = list (n > 1 ? ", " : "") f } }
      END { if (n > 3) list = list " and " (n - 3) " more"; print list }' "${errors}")"
    where=""
    [ -z "${files}" ] || where=" in $(rl_md_code "${files}")"
    verdict="Failed: trivy logged $(count "${n_errors}" error)${where}, so part of the code was not checked. Fix the errors below and run the scan again."
    [ "${findings}" -eq 0 ] || verdict="${verdict} The findings below come from the code it could read."
  else
    verdict="Failed: trivy scanned no Terraform in $(rl_md_code "${target}") although it has .tf files (for example $(rl_md_code "${empty_scan}")), so nothing was checked. Check skip-dirs and the trivy.yaml, and the job log for errors."
  fi
  [ "${report_only}" != "true" ] || verdict="${verdict} Report-only mode only softens findings, not this."
  echo "::error::trivy did not check all the code in ${target}: $(count "${n_errors}" error) logged${empty_scan:+, no Terraform scanned}. See the job summary." >&2
elif [ "${code}" -ne 0 ] && [ "${findings}" -eq 0 ]; then
  verdict="Failed: trivy exited with code ${code} without reporting a finding. Read its output below and run the scan again."
  echo "::error::trivy exited with code ${code} in ${target} without reporting a finding" >&2
elif [ "${code}" -ne 0 ]; then
  verdict="Failed: ${counts}. Which severities fail is set in the repository's trivy.yaml (severity, exit-code); to accept one finding, see the last line."
  echo "::error::trivy found misconfigurations in ${target} (exit code ${code}). Fix them, or accept them with a reason: #trivy:ignore:<id>:exp:<date> <reason>" >&2
elif [ "${findings}" -gt 0 ] && [ "${report_only}" = "true" ]; then
  verdict="Passed: ${counts}, not blocking in report-only mode."
  callout="> [!WARNING]"$'\n'"> Report-only mode is on, so $(count "${findings}" finding) of trivy do not fail the job. Set report-only to false to enforce the severity and exit-code policy in trivy.yaml."
elif [ "${findings}" -gt 0 ]; then
  verdict="Passed: ${counts}. The exit code is 0, so they do not fail the job; set exit-code in trivy.yaml to fail on findings."
elif [ "${results_n}" -eq 0 ]; then
  # Nothing to scan is not a clean scan, but it fails nothing; the callout keeps it from being missed.
  verdict="Skipped: trivy found no configuration files to scan in $(rl_md_code "${target}")."
  callout="> [!WARNING]"$'\n'"> Nothing was checked. If $(rl_md_code "${target}") should hold Terraform, check the target path and skip-dirs."
  [ "${report_only}" != "true" ] || verdict="${verdict} Report-only mode is on."
else
  verdict="Passed: no findings"
  [ -z "${SEVERITY:-}" ] || verdict="${verdict} at ${SEVERITY}; other severities are not checked"
  [ "${successes}" -eq 0 ] || verdict="${verdict} ($(count "${successes}" check) passed)"
  verdict="${verdict}."
  [ "${report_only}" != "true" ] || verdict="${verdict} Report-only mode is on."
fi

# --- the report -------------------------------------------------------------------------------------------------------
{
  echo "### trivy: $(rl_md_code "${target}")"
  echo
  echo "${verdict}"
  if [ -n "${callout}" ]; then
    echo
    echo "${callout}"
  fi
  echo
} >"${report}"

# The diagnosis comes before the findings.
if [ "${n_errors}" -gt 0 ]; then
  rl_output_fold "${report}" "Errors (${n_errors})" true "The job log has the full output." $(((RL_SUMMARY_BUDGET - $(rl_file_bytes "${report}")) / 2)) head "${errors}"
  echo >>"${report}"
elif [ "${code}" -ne 0 ] && [ "${findings}" -eq 0 ]; then
  rl_output_fold "${report}" "Full output" true "The job log has the full output." $(((RL_SUMMARY_BUDGET - $(rl_file_bytes "${report}")) / 2)) tail "${clean_log}"
  echo >>"${report}"
fi

if [ "${findings}" -gt 0 ]; then
  # shellcheck disable=SC2016 # the backticks are Markdown
  hint='To accept a finding, put `#trivy:ignore:<check id>:exp:<date> <reason>` above the resource.'
  remaining=$((RL_SUMMARY_BUDGET - $(rl_file_bytes "${report}") - $(rl_bytes "${hint}") - 64))

  # The table: one row per check, the most severe first.
  table_head="| Severity | Rule | Count | Location | Message |"$'\n'"| --- | --- | --- | --- | --- |"
  render rows >"${parts}.rows"
  notice_max="$(rl_showing 99999999 99999999 checks "The job log lists every finding.")"
  room=$((remaining * 40 / 100 - $(rl_bytes "${table_head}${notice_max}") - 4))
  counts_rows="$(rl_clip head "${room}" "${parts}.rows" "${parts}.rows.shown")"
  {
    if [ "${counts_rows% *}" -lt "${counts_rows#* }" ]; then
      rl_showing "${counts_rows% *}" "${counts_rows#* }" checks "The job log lists every finding."
      echo
      echo
    fi
    echo "${table_head}"
    cat "${parts}.rows.shown"
    echo
  } >"${parts}.table"
  cat "${parts}.table" >>"${report}"
  remaining=$((remaining - $(rl_file_bytes "${parts}.table")))

  # Why it matters and how to fix, once per check.
  render why >"${parts}.why"
  why_title="**Why it matters and how to fix**"
  notice_max="$(rl_showing 99999999 99999999 checks "The job log lists every finding.")"
  room=$((remaining * 50 / 100 - $(rl_bytes "${why_title}${notice_max}") - 6))
  counts_why="$(rl_clip head "${room}" "${parts}.why" "${parts}.why.shown")"
  {
    echo "${why_title}"
    echo
    if [ "${counts_why% *}" -lt "${counts_why#* }" ]; then
      rl_showing "${counts_why% *}" "${counts_why#* }" checks "The job log lists every finding."
      echo
      echo
    fi
    tr '\001' '\n' <"${parts}.why.shown"
    echo
  } >"${parts}.why.md"
  cat "${parts}.why.md" >>"${report}"
  remaining=$((remaining - $(rl_file_bytes "${parts}.why.md")))

  # Every place, when a check fires in several: the rest of the budget.
  render locations >"${parts}.locations"
  if [ "${counts_rows#* }" -lt "${findings}" ]; then
    rl_output_fold "${report}" "Locations (${findings})" false "The job log lists every finding." "${remaining}" head "${parts}.locations"
    echo >>"${report}"
  fi
  echo "${hint}" >>"${report}"
fi

cat "${report}" >>"${summary_file}"
rm -f "${parts}".*
{
  echo "report-path=${report}"
  echo "exit-code=${code}"
} >>"${out}"

# A problem found here fails the step even when trivy exited 0; findings above the threshold keep trivy's own code.
if [ "${n_errors}" -gt 0 ] || [ -n "${empty_scan}" ]; then
  [ "${code}" -ne 0 ] || code=1
fi
exit "${code}"
