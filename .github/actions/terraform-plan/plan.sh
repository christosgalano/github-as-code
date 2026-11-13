#!/usr/bin/env bash
# terraform plan for the terraform-plan action. Runs in the Terraform root.
#
# In:  ENVIRONMENT, PLAN_FILE (a file name, default tfplan), LOCK (true|false, default false), VAR_FILES (one per
#      line), EXTRA_ARGS (extra plan arguments, split on spaces), PLAN_JSON (true writes the plan as JSON for a policy
#      check), RETRIES (extra attempts after a failed plan, default 0) and RETRY_WAIT_SECONDS (default 150),
#      LOG_DIR (default RUNNER_TEMP), GITHUB_OUTPUT.
# Out: outputs has_changes, exit-code, log-path, command, plan-path, artifact-dir, plan-json.
#      artifact-dir holds the plan and plan-meta.json (what terraform-apply checks before it applies) when the plan has
#      changes. plan-json is an owner-only file in LOG_DIR, never uploaded or printed.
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

lock_hash=""
[ ! -f .terraform.lock.hcl ] || lock_hash="$(sha256 .terraform.lock.hcl)"

# A failed plan is tried again RETRIES times (a provider API that ran out of its request budget recovers after a wait).
# The report shows the last attempt.
attempt=1
while :; do
  echo "::group::${command}"
  # set +e around the pipeline: 0 (no changes) and 2 (changes) are both fine and must not abort the step.
  set +e
  terraform plan "${args[@]}" 2>&1 | tee "${raw}"
  code="${PIPESTATUS[0]}"
  set -e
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

case "${code}" in
  0)
    echo "No changes: nothing to apply."
    ;;
  2)
    echo "has_changes=true" >>"${out}"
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
    if [ "${PLAN_JSON:-false}" = "true" ]; then
      json_file="${log_dir}/plan.json"
      if ! (umask 077; terraform show -json "${plan_file}" >"${json_file}" 2>"${log_dir}/show.err"); then
        cat "${log_dir}/show.err" >&2
        echo "::error::could not write the plan as JSON" >&2
        exit 1
      fi
      echo "plan-json=${json_file}" >>"${out}"
    fi
    {
      echo "plan-path=${PWD}/${plan_file}"
      echo "artifact-dir=${artifact_dir}"
    } >>"${out}"
    echo "Plan has changes. Saved as ${plan_file} (not printed: it holds planned values in clear text)."
    ;;
  *)
    echo "::error::terraform plan failed with exit code ${code}" >&2
    exit "${code}"
    ;;
esac
