#!/usr/bin/env bash
# trivy config (misconfiguration scan of Terraform) for the terraform-trivy action. Runs in the repository root.
#
# The policy lives in the repository's trivy.yaml. Inputs only override what they set; empty ones leave the
# config file in charge.
#
# In:  TARGET, CONFIG (path to trivy.yaml, may be empty for none), SEVERITY, EXIT_CODE, REPORT_ONLY (true|false),
#      IGNOREFILE, SKIP_DIRS (comma separated), TF_VARS (one var file per line), REPORT_DIR (default RUNNER_TEMP),
#      GITHUB_STEP_SUMMARY, GITHUB_OUTPUT.
# Out: outputs report-path (Markdown, usable as extra-markdown-path of terraform-plan) and exit-code. The report
#      lists each finding and, once per check, why it matters and how to fix it; each finding is also an annotation
#      on its file and line. Exits with trivy's exit code, so findings above the configured severity fail the step
#      unless REPORT_ONLY is true.
set -euo pipefail

target="${TARGET:-.}"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
out="${GITHUB_OUTPUT:-/dev/null}"
report_dir="${REPORT_DIR:-${RUNNER_TEMP:-/tmp}}"
mkdir -p "${report_dir}"
results="${report_dir}/terraform-trivy.json"
report="${report_dir}/terraform-trivy.md"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Paths in the results are from the scan target; annotations need them from the repository root.
prefix=""
case "${target}" in
  . | ./) ;;
  *) prefix="${target%/}/" ;;
esac
render() { # <mode>
  jq -r --arg mode "$1" --arg prefix "${prefix}" --arg report_only "${REPORT_ONLY:-false}" -f "${here}/report.jq" "${results}"
}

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
if [ "${REPORT_ONLY:-false}" = "true" ]; then
  args+=(--exit-code 0)
elif [ -n "${EXIT_CODE:-}" ]; then
  args+=(--exit-code "${EXIT_CODE}")
fi
args+=("${target}")

echo "::group::trivy ${args[*]}"
trivy --version | head -1
# The JSON goes to a file, progress and errors to stderr.
rm -f "${results}"
set +e
trivy "${args[@]}"
code=$?
set -e

if [ "$(jq -r 'if type == "object" then "yes" else "no" end' "${results}" 2>/dev/null)" != "yes" ]; then
  echo "::endgroup::"
  echo "::error::trivy could not scan ${target} (exit code ${code}); see the log above" >&2
  {
    echo "### trivy: \`${target}\`"
    echo
    echo "Failed: trivy could not scan the target (exit code ${code}). The job log has the error."
    echo
  } >"${report}"
  cat "${report}" >>"${summary_file}"
  { echo "report-path=${report}"; echo "exit-code=${code}"; } >>"${out}"
  [ "${code}" -ne 0 ] || code=1
  exit "${code}"
fi

render log
echo "::endgroup::"
render annotations
count="$(jq '[.Results[]? | (.Misconfigurations // [])[] | select(.Status == "FAIL")] | length' "${results}")"

if [ "${code}" -eq 0 ]; then
  if [ "${count}" -eq 0 ]; then result="Passed: no findings."
  elif [ "${REPORT_ONLY:-false}" = "true" ]; then result="Report only: the findings below do not fail the job."
  else result="No exit code is set, so the findings below do not fail the job."; fi
else
  result="Failed: the findings below fail the job. Which severities fail is set in the repository's trivy.yaml (severity, exit-code); to accept one finding, see the last line."
  echo "::error::trivy found misconfigurations in ${target} (exit code ${code}). Fix them, or accept them with a reason: #trivy:ignore:<id>:exp:<date> <reason>" >&2
fi

{
  echo "### trivy: \`${target}\`"
  echo
  echo "${result}"
  if [ "${count}" -gt 0 ]; then
    echo
    render markdown
  fi
  echo
} >"${report}"

cat "${report}" >>"${summary_file}"
{
  echo "report-path=${report}"
  echo "exit-code=${code}"
} >>"${out}"

exit "${code}"
