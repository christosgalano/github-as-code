#!/usr/bin/env bash
# terraform apply of a saved plan, for the terraform-apply action. Runs in the Terraform root, after the same
# terraform-setup (same Terraform version, same lock file) as the plan job.
#
# In:  ENVIRONMENT, PLAN_DIR (the downloaded artifact: plan-meta.json from terraform-plan; or, with LOCAL_PLAN true,
#      the artifact-dir of a plan made earlier in this job, which already holds the plan),
#      PARALLELISM (optional), LOG_DIR (default RUNNER_TEMP), GITHUB_OUTPUT.
# Out: outputs exit-code, log-path, command. The script exits with Terraform's exit code.
#
# The plan is applied only when it was made from this commit, with this Terraform version and this lock file, in
# this directory, and when the stored plan has the SHA-256 the plan job recorded (fetch-plan.sh). Terraform itself rejects
# a plan made against state that has moved since.
set -euo pipefail

: "${ENVIRONMENT:?}" "${PLAN_DIR:?}"
out="${GITHUB_OUTPUT:-/dev/null}"

safe_env="$(printf '%s' "${ENVIRONMENT}" | tr -c 'A-Za-z0-9._-' '_')"
log_dir="${LOG_DIR:-${RUNNER_TEMP:-/tmp}}/terraform-${safe_env}-apply"
mkdir -p "${log_dir}"
raw="${log_dir}/apply.raw"
log="${log_dir}/apply.out"
meta="${PLAN_DIR}/plan-meta.json"

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# Fail before Terraform runs: the report step shows the reason, since it reads the same log file.
refuse() {
  echo "::error::terraform-apply: $1" >&2
  printf 'The saved plan was not applied.\n%s\n' "$1" >"${log}"
  echo "exit-code=1" >>"${out}"
  exit 1
}

# Defaults first, so the report step has something to read even if this script dies early.
plan_file="tfplan"
{
  echo "exit-code=1"
  echo "log-path=${log}"
  echo "command=terraform apply -input=false ${plan_file}"
} >>"${out}"

[ -f "${meta}" ] || refuse "no plan-meta.json in the downloaded plan (${meta}); run terraform-plan first"
# Fetch exactly the plan the plan job stored next to the state, and refuse one whose hash differs.
if [ "${LOCAL_PLAN:-false}" != "true" ]; then
  if ! fetch_reason="$("$(dirname "${BASH_SOURCE[0]}")/fetch-plan.sh")"; then refuse "${fetch_reason}"; fi
fi
plan_file="$(jq -r '.plan_file // empty' "${meta}")"
case "${plan_file}" in
  "" | */*) refuse "plan-meta.json has an invalid plan file name ('${plan_file}')" ;;
esac
[ -f "${PLAN_DIR}/${plan_file}" ] || refuse "the plan file ${plan_file} is missing from the downloaded plan"

want_commit="$(jq -r '.commit' "${meta}")"
want_version="$(jq -r '.terraform_version' "${meta}")"
want_lock="$(jq -r '.lockfile_sha256' "${meta}")"
want_dir="$(jq -r '.working_directory' "${meta}")"

have_commit="${GITHUB_SHA:-local}"
have_version="$(terraform version -json | jq -r .terraform_version)"
have_lock=""
[ ! -f .terraform.lock.hcl ] || have_lock="$(sha256 .terraform.lock.hcl)"
have_dir="${PWD#"${GITHUB_WORKSPACE:-}/"}"

[ "${want_commit}" = "${have_commit}" ] || refuse "the plan was made from commit ${want_commit}, this job runs ${have_commit}"
[ "${want_version}" = "${have_version}" ] || refuse "the plan was made with Terraform ${want_version}, this job has ${have_version}"
[ "${want_lock}" = "${have_lock}" ] || refuse "the dependency lock file differs from the one the plan was made with"
[ "${want_dir}" = "${have_dir}" ] || refuse "the plan was made in '${want_dir}', this job runs in '${have_dir}'"

# The plan file does not stay on the runner after the apply.
trap 'rm -f "${plan_file}"' EXIT
cp "${PLAN_DIR}/${plan_file}" "${plan_file}"

args=(-input=false)
[ -z "${PARALLELISM:-}" ] || args+=("-parallelism=${PARALLELISM}")
command="terraform apply ${args[*]} ${plan_file}"
echo "command=${command}" >>"${out}"

echo "::group::${command}"
set +e
terraform apply "${args[@]}" "${plan_file}" 2>&1 | tee "${raw}"
code="${PIPESTATUS[0]}"
set -e
echo "::endgroup::"

awk '{ gsub(/\033\[[0-9;]*[[:alpha:]]/, ""); print }' "${raw}" >"${log}"
rm -f "${raw}"

echo "exit-code=${code}" >>"${out}"
if [ "${code}" -ne 0 ]; then
  echo "::error::terraform apply failed with exit code ${code}" >&2
  exit "${code}"
fi
