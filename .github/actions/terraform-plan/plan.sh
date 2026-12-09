#!/usr/bin/env bash
# terraform plan for the terraform-plan action. Runs in the Terraform root.
#
# In:  ENVIRONMENT, PLAN_FILE (a file name, default tfplan), LOCK (true|false, default false), VAR_FILES (one per
#      line), EXTRA_ARGS (extra plan arguments, split on spaces), PLAN_JSON (true writes the plan as JSON),
#      PLAN_CHECK_COMMAND (a policy command, run from the checkout root on a plan with changes before it is saved, with the
#      JSON path in PLAN_JSON), PLAN_CHECK_CONTEXT (passed to that command as is), RETRIES (extra attempts
#      after a failed plan, default 0) and RETRY_WAIT_SECONDS (default 150), LOG_DIR (default RUNNER_TEMP), GITHUB_OUTPUT.
# Out: outputs has_changes, exit-code, log-path, command, plan-path, artifact-dir, plan-json, status-dir, note-path.
#      artifact-dir holds the plan and plan-meta.json (what terraform-apply checks before it applies) when the plan has
#      changes.
#      plan-json is the path of the plan as JSON (owner-only file in LOG_DIR, never uploaded or printed: like the plan
#      file it holds planned values in clear text).
#      status-dir holds status.json, with the final plan status (changes, no-changes, policy-failed or failed) and a short
#      reason. It holds no planned values. terraform-plan uploads it on every run, and terraform-overview reads the records
#      of all roots: one overview, and the list of roots to apply.
#      note-path adds the reason a plan was refused to the report.
#
# The plan file holds every planned value in clear text. It is never printed here.
set -euo pipefail

: "${ENVIRONMENT:?}"
plan_file="${PLAN_FILE:-tfplan}"
out="${GITHUB_OUTPUT:-/dev/null}"

case "${plan_file}" in
  "" | */*)
    echo "::error::terraform-plan: plan-file must be a file name, not a path ('${plan_file}')" >&2
    exit 2
    ;;
esac

retries="${RETRIES:-0}"
retry_wait="${RETRY_WAIT_SECONDS:-150}"
if ! [[ "${retries}" =~ ^[0-9]+$ ]] || ! [[ "${retry_wait}" =~ ^[0-9]+$ ]]; then
  echo "::error::terraform-plan: retries and retry-wait-seconds must be whole numbers, got '${retries}' and '${retry_wait}'" >&2
  exit 2
fi

safe_env="$(printf '%s' "${ENVIRONMENT}" | tr -c 'A-Za-z0-9._-' '_')"
log_dir="${LOG_DIR:-${RUNNER_TEMP:-/tmp}}/terraform-${safe_env}"
mkdir -p "${log_dir}"
raw="${log_dir}/plan.raw"
log="${log_dir}/plan.out"
artifact_dir="${log_dir}/artifact"
rm -rf "${artifact_dir}"
rm -f "${log_dir}/note.md" "${log_dir}/plan.json"

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

args=(-input=false -detailed-exitcode "-out=${plan_file}")
# Plans run with a read-only identity that cannot write the state lock, and a plan changes nothing.
[ "${LOCK:-false}" = "true" ] || args+=(-lock=false)
while IFS= read -r line; do
  [ -z "${line}" ] || args+=("-var-file=${line}")
done <<<"${VAR_FILES:-}"
if [ -n "${EXTRA_ARGS:-}" ]; then
  read -r -a extra <<<"${EXTRA_ARGS}"
  args+=("${extra[@]}")
fi
command="terraform plan ${args[*]}"

# Defaults first, so the report step has something to read even if this script dies early.
{
  echo "has_changes=false"
  echo "exit-code=1"
  echo "log-path=${log}"
  echo "command=${command}"
} >>"${out}"

# The record of how this plan ended, for the overview of all roots and the choice of what to apply.
status_dir="${log_dir}/status"
rm -rf "${status_dir}"
write_status() { # <changes|no-changes|policy-failed|failed> <summary>
  mkdir -p "${status_dir}"
  jq -n --arg name "${ENVIRONMENT}" --arg status "$1" --arg summary "$2" \
    --arg sha "${GITHUB_SHA:-local}" --arg run "${GITHUB_RUN_ID:-local}" --arg attempt "${GITHUB_RUN_ATTEMPT:-1}" \
    '{name: $name, status: $status, summary: $summary, mocks: false, commit: $sha, run_id: $run, run_attempt: $attempt}' \
    >"${status_dir}/status.json"
  echo "status-dir=${status_dir}" >>"${out}"
}

lock_hash=""
[ ! -f .terraform.lock.hcl ] || lock_hash="$(sha256 .terraform.lock.hcl)"

# A failed plan is tried again RETRIES times (a provider API that ran out of its request budget recovers after a wait).
# The report shows the last attempt.
attempt=1
while :; do
  echo "::group::${command}"
  # What Terraform prints can hold a value read from a live system. Until the token below, the runner treats none of
  # it as a workflow command (::error::, ::add-mask::, ::set-output::), and only this script knows the token.
  stop_token="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  echo "::stop-commands::${stop_token}"
  # set +e around the pipeline: 0 (no changes) and 2 (changes) are both fine and must not abort the step.
  set +e
  terraform plan "${args[@]}" 2>&1 | tee "${raw}"
  code="${PIPESTATUS[0]}"
  set -e
  echo "::${stop_token}::"
  echo "::endgroup::"
  case "${code}" in 0 | 2) break ;; esac
  [ "${attempt}" -le "${retries}" ] || break
  echo "::warning::terraform-plan: attempt ${attempt} of $((retries + 1)) failed with exit code ${code}; trying again in ${retry_wait}s"
  sleep "${retry_wait}"
  attempt=$((attempt + 1))
done

# The report copy has no ANSI colour codes.
awk '{ gsub(/\033\[[0-9;]*[[:alpha:]]/, ""); print }' "${raw}" >"${log}"
rm -f "${raw}"

echo "exit-code=${code}" >>"${out}"
plan_line="$(grep -E '^[ \t]*(Plan: |No changes\.)' "${log}" | tail -1 | sed -E 's/^[ \t]+//' || true)"

refuse_plan() { # <policy-failed|failed> <reason>
  rm -f "${plan_file}"
  write_status "$1" "$2"
  printf '\n%s\n' "$2" >>"${log_dir}/note.md"
  printf 'note-path=%s\nexit-code=1\n' "${log_dir}/note.md" >>"${out}"
  echo "::error::terraform-plan: $2" >&2
  exit 1
}

# Terraform exits 2 when only outputs change, with no "Plan:" line. That changes no resource: nothing to review or apply, and
# not drift (an output can follow a live input, such as the environments that already exist).
if [ "${code}" = 2 ] && [[ "${plan_line}" != Plan:* ]]; then
  rm -f "${plan_file}"
  echo "Only outputs change: nothing to apply."
  write_status no-changes "No resource changes; only outputs change."
else case "${code}" in
  0)
    echo "No changes: nothing to apply."
    write_status no-changes "${plan_line:-No changes.}"
    ;;
  2)
    if [ "${PLAN_JSON:-false}" = "true" ] || [ -n "${PLAN_CHECK_COMMAND:-}" ]; then
      json_file="${log_dir}/plan.json"
      if ! (umask 077; terraform show -json "${PWD}/${plan_file}" >"${json_file}" 2>"${log_dir}/show.err"); then
        refuse_plan failed "Could not write the plan as JSON for policy checks."
      fi
      echo "plan-json=${json_file}" >>"${out}"
      if [ -n "${PLAN_CHECK_COMMAND:-}" ]; then
        checked_plan_sha="$(sha256 "${plan_file}")"
        if ! (
          cd "${GITHUB_WORKSPACE:-${PWD}}" &&
            PLAN_JSON="${json_file}" bash -euo pipefail -c "${PLAN_CHECK_COMMAND}"
        ); then
          refuse_plan policy-failed "Policy failed. Check the policy output for this root and make a fresh plan after fixing the findings."
        fi
        if [ ! -f "${plan_file}" ] || [ "$(sha256 "${plan_file}")" != "${checked_plan_sha}" ]; then
          refuse_plan policy-failed "Policy changed the saved plan. Update the policy to read the plan JSON and make a fresh plan."
        fi
      fi
    fi
    mkdir -p "${artifact_dir}"
    cp "${plan_file}" "${artifact_dir}/${plan_file}"
    jq -n \
      --arg sha "${GITHUB_SHA:-local}" \
      --arg terraform "$(terraform version -json | jq -r .terraform_version)" \
      --arg lock "${lock_hash}" \
      --arg workdir "${PWD#"${GITHUB_WORKSPACE:-}/"}" \
      --arg plan "${plan_file}" \
      --arg run "${GITHUB_RUN_ID:-local}" \
      '{commit: $sha, terraform_version: $terraform, lockfile_sha256: $lock, working_directory: $workdir, plan_file: $plan, run_id: $run}' \
      >"${artifact_dir}/plan-meta.json"
    write_status changes "${plan_line:-The plan has changes.}"
    {
      echo "has_changes=true"
      echo "plan-path=${PWD}/${plan_file}"
      echo "artifact-dir=${artifact_dir}"
    } >>"${out}"
    echo "Plan has changes. Saved as ${plan_file} (not printed: it holds planned values in clear text)."
    ;;
  *)
    write_status failed "The plan failed (exit code ${code})."
    echo "::error::terraform plan failed with exit code ${code}" >&2
    exit "${code}"
    ;;
esac; fi
