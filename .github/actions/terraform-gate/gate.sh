#!/usr/bin/env bash
# One stable check over several jobs, for the terraform-gate action.
#
# In:  RESULTS (one job=result per line or blank separated: success, failure, cancelled or skipped), ALLOW_SKIPPED (true,
#      the default, or false), GITHUB_STEP_SUMMARY.
# Out: a table of the results in the job summary; exit 1 when a job failed or was cancelled, was skipped and ALLOW_SKIPPED is
#      false, or has no result; exit 2 when RESULTS holds anything that is not job=result.
set -euo pipefail
set -f # RESULTS is split on blanks: no globbing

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

bad=()
i=0
while [ "${i}" -lt "${#jobs[@]}" ]; do
  case "${results[${i}]}" in
    success) ;;
    skipped) [ "${allow_skipped}" = "true" ] || bad+=("${jobs[${i}]} (skipped)") ;;
    failure | cancelled) bad+=("${jobs[${i}]} (${results[${i}]})") ;;
    *) bad+=("${jobs[${i}]} (${results[${i}]:-no result})") ;;
  esac
  i=$((i + 1))
done

joined=""
for b in ${bad[@]+"${bad[@]}"}; do joined="${joined:+${joined}, }${b}"; done
{
  echo "### gate"
  echo
  if [ "${#bad[@]}" -eq 0 ]; then echo "Passed."; else echo "Failed: ${joined}. Open the failed jobs of this run (a name here can cover one job per matrix entry): the summary of each says what failed and how to fix it."; fi
  echo
  echo "| Job | Result |"
  echo "| --- | --- |"
  i=0
  while [ "${i}" -lt "${#jobs[@]}" ]; do
    echo "| \`${jobs[${i}]}\` | ${results[${i}]:-no result} |"
    i=$((i + 1))
  done
  echo
} >>"${summary_file}"

if [ "${#bad[@]}" -gt 0 ]; then
  echo "::error::terraform-gate: not passing: ${joined}" >&2
  exit 1
fi
echo "All jobs passed or were skipped."
