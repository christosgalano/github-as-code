#!/usr/bin/env bash
# What every unit's plan found, and which units to apply, for the terraform-overview action.
#
# In:  UNITS (a JSON array of objects, each with a string "name": the same name given to terraform-plan), STATUS_DIR
#      (the downloaded status records of this run: <STATUS_DIR>/tfstatus-<name>/status.json, written by plan.sh),
#      PLAN_RESULT (required: the result of the plan jobs, success, failure, cancelled or skipped; nothing is assumed
#      when it is missing, since anything but success must apply nothing), DEPLOY (true when the units
#      with changes are applied), DESTROY (true when the plans are destroy plans; only changes the heading), REPORT_DIR
#      (default RUNNER_TEMP), GITHUB_WORKFLOW (the name of the calling workflow), GITHUB_STEP_SUMMARY, GITHUB_OUTPUT.
#      NOT_PLANNED (optional, default []): a JSON array of {name, reason}, the units the run leaves out on purpose; the
#      report names each with its reason (Markdown from the caller), and nothing else reads them.
#      GH_TOKEN (optional): read the run's jobs to link units to their plan details.
# Out: one overview in the job summary: a verdict (Passed:, Failed: or Skipped:), the planned apply order of each group, and
#      a table of the units that need a look (status, plan counts, and for a deploy the approval environment); the units
#      without changes as a collapsed list. The same report, within the size budget of a comment, is the pull request
#      comment, with a marker and a footer that the job summary does not have (overview.jq).
#      The approval is the environment the apply job of the unit waits on: the unit's apply_environment, and for a member of
#      an apply group the environment of the group's first unit, which is the environment the group job waits on.
#      output units: the units to apply, as a JSON array on one line. Only a deploy whose plans ALL passed applies
#      anything, and only the units whose record says "changes". A unit without changes asks for no approval.
#      output groups: the units to apply that name an apply_group, one object {name, units} per group, units in the
#      order to apply them: apply_order, lowest first, then the order of the list; a destroy reverses it, so what was
#      applied last is destroyed first. These units are not in units: one job applies each group.
#      The order exists only within a group: groups and the other units run at the same time.
#      output deferred: how many units were deferred (a deploy only). The caller can fail on it.
#      output comment-path: the overview as a pull request comment, and output marker: its first line, by which the
#      comment is found again and updated. The marker names the calling workflow, so two workflows on one pull request
#      each keep their own comment. Two calls from ONE workflow share it: the call that ends last wins.
#      Exit 1 when a unit has no record although every plan job passed: a deploy applies nothing, a pull request fails.
#
# Each plan uploads a status record on every run, and a re-run replaces it. So there is one record per unit, of the
# latest attempt: a plan saved by an earlier attempt is not applied when the latest plan of that unit has no changes.
# The name of the record is the one terraform-plan derives (tfstatus-<name>, artifact-name.sh).
set -euo pipefail

: "${UNITS:?}" "${STATUS_DIR:?}" "${PLAN_RESULT:?}"
out="${GITHUB_OUTPUT:-/dev/null}"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
report_dir="${REPORT_DIR:-${RUNNER_TEMP:-/tmp}}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../report-lib/report-lib.sh
source "${here}/../report-lib/report-lib.sh"
deploy="${DEPLOY:-false}"
destroy="${DESTROY:-false}"
plan_result="${PLAN_RESULT}"

if ! jq -s -e 'length == 1 and (.[0] | type == "array" and all(.[]; type == "object" and (.name | type == "string") and (.name != "")))' <<<"${UNITS}" >/dev/null 2>&1; then
  echo "::error::terraform-overview: units must be a JSON array of objects that each have a name" >&2
  exit 2
fi

not_planned="${NOT_PLANNED:-[]}"
if ! jq -s -e 'length == 1 and (.[0] | type == "array" and all(.[]; type == "object" and (.name | type == "string") and (.name != "") and (.reason | type == "string")))' <<<"${not_planned}" >/dev/null 2>&1; then
  echo "::error::terraform-overview: not-planned must be a JSON array of objects that each have a name and a reason" >&2
  exit 2
fi

scratch="$(mktemp)"
trap 'rm -f "${scratch}"' EXIT
rows='[]'
while IFS= read -r unit; do
  unit_name="$(jq -r '.name' <<<"${unit}")"
  : >"${scratch}"
  NAME="${unit_name}" GITHUB_OUTPUT="${scratch}" "${here}/../terraform-report/artifact-name.sh"
  record="${STATUS_DIR}/$(sed -n 's/^status-name=//p' "${scratch}")/status.json"
  row='{"status": "missing", "summary": "", "mocks": false}'
  if [ -f "${record}" ]; then
    # A record that is not one of ours counts as no record.
    row="$(jq -c 'if type == "object" and (.status as $s | ["changes", "no-changes", "deferred", "policy-failed", "failed"] | index($s) != null)
                  then {status, summary: ((.summary // "") | tostring), mocks: (.mocks == true)}
                  else {status: "missing", summary: "", mocks: false} end' "${record}" 2>/dev/null)" || row=""
    [ -n "${row}" ] || row='{"status": "missing", "summary": "", "mocks": false}'
  fi
  rows="$(jq -c --argjson row "${row}" --argjson unit "${unit}" '. + [$row + {name: $unit.name, environment: (($unit.apply_environment // "") | tostring), group: (($unit.apply_group // "") | tostring)}]' <<<"${rows}")"
done < <(jq -c '.[]' <<<"${UNITS}")

# Leave links out if the Jobs API is unavailable or a job name is ambiguous.
if [ -n "${GH_TOKEN:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ] && [[ "${GITHUB_RUN_ID:-}" =~ ^[0-9]+$ ]] &&
  jobs="$(gh api --paginate --slurp -X GET "repos/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}/jobs" \
    -f filter=latest -F per_page=100 2>/dev/null)" &&
  linked_rows="$(jq -c --slurpfile pages <(printf '%s' "${jobs}") \
    --arg base "${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}/job" '
      [$pages[0][].jobs[] | select((.id | type) == "number" and (.name | type) == "string")] as $jobs
      | map(
          ("plan (" + .name + ")") as $name
          | [$jobs[] | select(.name == $name or (.name | endswith(" / " + $name))) | .id] as $ids
          | if ($ids | length) == 1 then .job_url = ($base + "/" + ($ids[0] | tostring)) else . end
        )' <<<"${rows}" 2>/dev/null)"; then
  rows="${linked_rows}"
fi

# What the apply jobs take, decided before the report is written, because the report shows the approval of each unit and
# the order of each group. A plan that left no record is a plan nobody can read: that applies nothing, and fails a pull
# request too, not only a deploy.
missing="$(jq '[.[] | select(.status == "missing")] | length' <<<"${rows}")"
failed="$(jq '[.[] | select(.status == "failed" or .status == "policy-failed")] | length' <<<"${rows}")"
selected='[]'
deferred=0
if [ "${deploy}" = "true" ] && [ "${plan_result}" = "success" ] && [ "${missing}" -eq 0 ] && [ "${failed}" -eq 0 ]; then
  selected="$(jq -c '[.[] | select(.status == "changes") | .name]' <<<"${rows}")"
  deferred="$(jq '[.[] | select(.status == "deferred")] | length' <<<"${rows}")"
fi
selected_units="$(jq -c --slurpfile names <(printf '%s' "${selected}") '[.[] | select(.name as $n | $names[0] | index($n))]' <<<"${UNITS}")"
units="$(jq -c '[.[] | select(((.apply_group // "") | tostring) == "")]' <<<"${selected_units}")"
# sort_by is stable: units with the same apply_order keep the order of the list.
groups="$(jq -c --arg destroy "${destroy}" '
  [ .[] | select(((.apply_group // "") | tostring) != "") ]
  | group_by(.apply_group)
  | map({name: .[0].apply_group, units: (sort_by(.apply_order // 0) | if $destroy == "true" then reverse else . end)})' <<<"${selected_units}")"

mkdir -p "${report_dir}"
# One report, composed twice: the job summary has the whole budget of a summary, the comment the budget of a comment minus
# its marker and footer. The order of the groups is part of the report, so both have it.
render() { # <budget> <where>
  jq -n -L "$(rl_jq_dir)" -L "${here}" --slurpfile rows <(printf '%s' "${rows}") --slurpfile groups <(printf '%s' "${groups}") --arg deploy "${deploy}" \
    --slurpfile not_planned <(printf '%s' "${not_planned}") \
    --arg destroy "${destroy}" --arg plan_result "${plan_result}" --argjson budget "$1" --arg where "$2" \
    '{rows: $rows[0], groups: $groups[0], not_planned: $not_planned[0], deploy: ($deploy == "true"), destroy: ($destroy == "true"), plan_result: $plan_result, budget: $budget, where: $where}' \
    | jq -j -L "$(rl_jq_dir)" -f "${here}/overview.jq"
}
overview="${report_dir}/terraform-overview.md"
render "${RL_SUMMARY_BUDGET}" "The plan job of each unit has its plan." >"${overview}"
cat "${overview}" >>"${summary_file}"

comment="${report_dir}/terraform-overview-comment.md"
marker="<!-- terraform-report:overview:$(printf '%s' "${GITHUB_WORKFLOW:-workflow}" | tr -c 'A-Za-z0-9._-' '_') -->"
footer=""
if [ -n "${GITHUB_RUN_ID:-}" ]; then
  footer="$(printf '\n<sub>Commit %s · [workflow run](%s/%s/actions/runs/%s): the plan of each unit is in the summary of its job</sub>\n' \
    "$(printf '%.8s' "${GITHUB_SHA:-}")" "${GITHUB_SERVER_URL:-https://github.com}" "${GITHUB_REPOSITORY:-}" "${GITHUB_RUN_ID}")"
  footer="${footer}"$'\n'
fi
comment_budget=$((RL_COMMENT_BUDGET - $(rl_bytes "${marker}"$'\n') - $(rl_bytes "${footer}")))
{
  echo "${marker}"
  render "${comment_budget}" "The job summary of this workflow run lists more of them; the plan job of each unit has its plan."
  printf '%s' "${footer}"
} >"${comment}"
{
  echo "comment-path=${comment}"
  echo "marker=${marker}"
} >>"${out}"

if [ "${plan_result}" = "success" ] && [ "${missing}" -gt 0 ]; then
  printf 'units=[]\ngroups=[]\ndeferred=0\n' >>"${out}"
  names="$(jq -r -L "$(rl_jq_dir)" 'include "report-lib"; [.[] | select(.status == "missing") | .name | clip_bytes(100)] | (.[:10] | join(", ")) + (if length > 10 then ", and \(length - 10) more" else "" end) | ann_msg' <<<"${rows}")"
  echo "::error::terraform-overview: ${missing} unit(s) have no status record although the plan jobs passed: ${names}.$([ "${deploy}" = "true" ] && echo " Nothing is applied;") Start a new run." >&2
  exit 1
fi
if [ "${plan_result}" = "success" ] && [ "${failed}" -gt 0 ]; then
  printf 'units=[]\ngroups=[]\ndeferred=0\n' >>"${out}"
  echo "::error::terraform-overview: ${failed} unit(s) reported a failure although the plan jobs passed. Start a new run." >&2
  exit 1
fi
{
  echo "units=${units}"
  echo "groups=${groups}"
  echo "deferred=${deferred}"
} >>"${out}"
if [ "${deploy}" != "true" ]; then
  echo "Plans only: nothing is applied."
elif [ "${plan_result}" != "success" ]; then
  echo "The plan jobs ended as ${plan_result}: nothing is applied."
else
  echo "$(jq 'length' <<<"${selected_units}") of $(jq 'length' <<<"${UNITS}") unit(s) have a saved plan to apply ($(jq 'length' <<<"${groups}") apply group(s)); ${deferred} deferred."
fi
