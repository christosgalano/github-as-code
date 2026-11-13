#!/usr/bin/env bash
# One provider cache directory for the job, for the terraform-setup action.
#
# In:  WORKING_DIRECTORY (from the workspace root), GITHUB_WORKSPACE, RUNNER_TEMP, GITHUB_ENV, GITHUB_OUTPUT.
# Out: TF_PLUGIN_CACHE_DIR for the rest of the job; outputs `dir` (the cache directory) and `lock-file` (the root's
#      .terraform.lock.hcl from the workspace root, empty when there is none).
#
# Every init in the job shares the directory, so a provider is downloaded once, not once per init. The directory is only
# a cache: Terraform copies nothing out of it that its own checks do not accept.
#
# With a committed lock file Terraform verifies every cached provider against the lock's checksums, so the directory
# can also be kept between runs (the action restores it keyed by the lock file). Without one Terraform would refuse to reuse the cache for a provider the lock does not
# already pin, so TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE is set for the job: the lock file is made fresh on the
# runner each time, so relaxing that check costs nothing, and nothing is kept between runs.
set -euo pipefail

workspace="${GITHUB_WORKSPACE:-${PWD}}"
env_file="${GITHUB_ENV:-/dev/null}"
out="${GITHUB_OUTPUT:-/dev/null}"

dir="${TF_PLUGIN_CACHE_DIR:-${RUNNER_TEMP:-/tmp}/terraform-plugin-cache}"
mkdir -p "${dir}"

lock=""
root="${WORKING_DIRECTORY:-.}"
root="${root#./}"
if [ -f "${workspace}/${root}/.terraform.lock.hcl" ]; then
  lock="${root}/.terraform.lock.hcl"
  lock="${lock#./}"
  case "${root}" in . | "") lock=".terraform.lock.hcl" ;; esac
fi

{
  echo "TF_PLUGIN_CACHE_DIR=${dir}"
  [ -n "${lock}" ] || echo "TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE=true"
} >>"${env_file}"
{
  echo "dir=${dir}"
  echo "lock-file=${lock}"
} >>"${out}"

if [ -n "${lock}" ]; then echo "Provider cache ${dir} (kept between runs, keyed by ${lock})"; else echo "Provider cache ${dir} (this job only: no lock file)"; fi
