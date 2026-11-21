#!/usr/bin/env bash
# One stable check over several jobs, for the terraform-gate action.
#
# In:  RESULTS (one job=result per line or blank separated: success, failure, cancelled or skipped), ALLOW_SKIPPED (true,
#      the default, or false), NAME (optional: what this gate is, for the heading, "checks" gives "### gate: `checks`"),
#      GITHUB_STEP_SUMMARY, GITHUB_SERVER_URL, GITHUB_REPOSITORY and GITHUB_RUN_ID (the run link on a failure).
# Out: a report in the job summary: one line of totals when every job passed (no table), and on a failure the first few
#      jobs that did not pass in the verdict, with the complete count and, past those, a table within the size budget.
#      Exit 1 when a job failed or was cancelled, was skipped and ALLOW_SKIPPED is not "true", has no result, or has a
#      result that is not success, failure, cancelled or skipped; exit 2 when RESULTS holds anything that is not
#      job=result. A skipped job passes only while ALLOW_SKIPPED is "true".
set -euo pipefail
set -f # RESULTS is split on blanks: no globbing
# shellcheck source=../report-lib/report-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../report-lib/report-lib.sh"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

: "${RESULTS:?}"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
allow_skipped="${ALLOW_SKIPPED:-true}"

jobs=()
results=()
for pair in ${RESULTS}; do
  case "${pair}" in
    *=*) ;;
    *)
      echo "::error::terraform-gate: results must be job=result pairs, got '${pair}'" >&2
      exit 2
      ;;
  esac
  name="${pair%%=*}"
  result="${pair#*=}"
  if ! [[ "${name}" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "::error::terraform-gate: '${name}' is not a job name" >&2
    exit 2
  fi
  jobs+=("${name}")
  results+=("${result}")
done
if [ "${#jobs[@]}" -eq 0 ]; then
  echo "::error::terraform-gate: no results given; pass job=result for every job the gate waits for" >&2
  exit 2
fi

pairs=""
i=0
while [ "${i}" -lt "${#jobs[@]}" ]; do
  pairs="${pairs}${jobs[${i}]}"$'\t'"${results[${i}]}"$'\n'
  i=$((i + 1))
done

link=""
if [ -n "${GITHUB_REPOSITORY:-}" ] && [ -n "${GITHUB_RUN_ID:-}" ]; then
  link="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
fi

# The jobs are classified, and the report composed, in one jq run: success is only the literal result, and what is not
# success, an allowed skip or a failure is said as what it is (no result, an invalid value, a skip that is not allowed).
report="$(printf '%s' "${pairs}" | jq -Rn -L "$(rl_jq_dir)" -f "${here}/gate.jq" \
  --arg name "${NAME:-}" --arg allow "${allow_skipped}" --arg link "${link}" --argjson budget "${RL_SUMMARY_BUDGET}")"
jq -j '.md' <<<"${report}" >>"${summary_file}"

bad="$(jq '.bad' <<<"${report}")"
if [ "${bad}" -gt 0 ]; then
  # The complete list goes to the log; the annotation names the first few.
  jq -r '.lines[] | "terraform-gate: not passing: " + .' <<<"${report}" >&2
  echo "::error::terraform-gate: not passing: $(jq -r '.ann' <<<"${report}")" >&2
  exit 1
fi
echo "All jobs passed or were skipped."
