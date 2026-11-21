#!/usr/bin/env bash
# terraform-setup: provider-cache.sh (the directory, the lock file it keys on, the relaxed check without a lock file),
# and a real provider through Terraform to see the cache used.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-setup/provider-cache.sh"
WORK="$(new_tmp)"

cache() { # <name> <working directory> [env...]: GITHUB_ENV in $WORK/<name>.env, GITHUB_OUTPUT in $WORK/<name>.out, console in $WORK/<name>.console
  local name="$1" wd="$2"
  shift 2
  : >"${WORK}/${name}.env"
  : >"${WORK}/${name}.out"
  env -u TF_PLUGIN_CACHE_DIR GITHUB_WORKSPACE="${WORK}/ws" RUNNER_TEMP="${WORK}/tmp" GITHUB_ENV="${WORK}/${name}.env" \
    GITHUB_OUTPUT="${WORK}/${name}.out" WORKING_DIRECTORY="${wd}" "$@" "${script}" >"${WORK}/${name}.console" 2>&1
}

mkdir -p "${WORK}/ws/locked" "${WORK}/ws/unlocked" "${WORK}/ws/deep/er" "${WORK}/tmp"
touch "${WORK}/ws/locked/.terraform.lock.hcl" "${WORK}/ws/.terraform.lock.hcl" "${WORK}/ws/deep/er/.terraform.lock.hcl"

# A root with a lock file: the cache is kept between runs, keyed by that file, and the lock check stays strict.
cache locked locked
assert_contains "locked: the cache directory is exported" "$(cat "${WORK}/locked.env")" "TF_PLUGIN_CACHE_DIR=${WORK}/tmp/terraform-plugin-cache"
assert_not_contains "locked: the lock check is not relaxed" "$(cat "${WORK}/locked.env")" "MAY_BREAK"
assert_contains "locked: the lock file to key on" "$(cat "${WORK}/locked.out")" "lock-file=locked/.terraform.lock.hcl"
assert_dir "the directory exists" "${WORK}/tmp/terraform-plugin-cache"

# Without one (a root whose lock file is not committed): a cache for this job only, and the check is relaxed because the lock is made fresh.
cache unlocked unlocked
assert_contains "unlocked: the cache directory is exported" "$(cat "${WORK}/unlocked.env")" "TF_PLUGIN_CACHE_DIR="
assert_contains "unlocked: the lock check is relaxed" "$(cat "${WORK}/unlocked.env")" "TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE=true"
assert_contains "unlocked: nothing to key on, so nothing is kept between runs" "$(cat "${WORK}/unlocked.out")" "lock-file="
assert_not_contains "unlocked: no lock file named" "$(sed -n 's/^lock-file=//p' "${WORK}/unlocked.out")" "terraform.lock"

# The repository root, a nested path, and a ./ prefix.
cache rootdir .
assert_contains "root: the lock file at the root" "$(cat "${WORK}/rootdir.out")" "lock-file=.terraform.lock.hcl"
cache nested deep/er
assert_contains "nested: the lock file path from the workspace root" "$(cat "${WORK}/nested.out")" "lock-file=deep/er/.terraform.lock.hcl"
cache dotted ./locked
assert_contains "./ prefix is dropped" "$(cat "${WORK}/dotted.out")" "lock-file=locked/.terraform.lock.hcl"

# A cache directory chosen earlier in the job is kept.
cache chosen locked TF_PLUGIN_CACHE_DIR="${WORK}/mine"
assert_contains "an existing TF_PLUGIN_CACHE_DIR is kept" "$(cat "${WORK}/chosen.env")" "TF_PLUGIN_CACHE_DIR=${WORK}/mine"
assert_dir "and it exists" "${WORK}/mine"

# --- a real provider ------------------------------------------------------------------------------------------------
need_tool terraform
if ! curl -fsSI --max-time 10 https://registry.terraform.io >/dev/null 2>&1; then
  if [ "${E2E:-}" = "1" ]; then fail "the Terraform registry is reachable (required in the full run)"; else echo "  skip real provider: the registry is not reachable"; fi
  finish
  exit $?
fi

mkdir -p "${WORK}/real/a" "${WORK}/real/b" "${WORK}/real-cache"
cat >"${WORK}/real/a/main.tf" <<'TF'
terraform {
  required_providers {
    random = {
      source  = "hashicorp/random"
      version = "3.6.3"
    }
  }
}
resource "random_id" "x" {
  byte_length = 2
}
TF
cp "${WORK}/real/a/main.tf" "${WORK}/real/b/main.tf"
real_init() { # <name> <dir> [env...]: console in $WORK/init-<name>.console
  local name="$1" dir="$2"
  shift 2
  (cd "${WORK}/real/${dir}" && env TF_PLUGIN_CACHE_DIR="${WORK}/real-cache" "$@" terraform init -input=false -no-color >"${WORK}/init-${name}.console" 2>&1)
}
if real_init a a; then pass "init with the cache: the first root downloads"; else fail "init with the cache: the first root downloads" "$(tail -5 "${WORK}/init-a.console")"; fi
assert_contains "the first init installs the provider" "$(cat "${WORK}/init-a.console")" "Installing hashicorp/random"
assert_file "the cache holds the provider" "${WORK}/real-cache/registry.terraform.io/hashicorp/random/3.6.3/$(terraform version -json | jq -r .platform)/terraform-provider-random_v3.6.3_x5"

# The same lock file in a second root: Terraform takes the provider from the cache and checks it against the lock.
cp "${WORK}/real/a/.terraform.lock.hcl" "${WORK}/real/b/.terraform.lock.hcl"
if real_init b b TF_CLI_ARGS_init=-lockfile=readonly; then pass "the second root initialises with the same lock file, read only"; else fail "the second root initialises with the same lock file, read only" "$(tail -5 "${WORK}/init-b.console")"; fi
assert_contains "the second init uses the shared cache" "$(cat "${WORK}/init-b.console")" "from the shared cache directory"
assert_not_contains "the second init downloads nothing" "$(cat "${WORK}/init-b.console")" "Installing hashicorp/random"

# Without a lock file the cache is not reused unless the check is relaxed, which is what the script sets for that case.
mkdir -p "${WORK}/real/c"
cp "${WORK}/real/a/main.tf" "${WORK}/real/c/main.tf"
if real_init c c TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE=true; then pass "no lock file: init with the relaxed check works"; else fail "no lock file: init with the relaxed check works" "$(tail -5 "${WORK}/init-c.console")"; fi
assert_contains "no lock file: the cache is used with the relaxed check" "$(cat "${WORK}/init-c.console")" "from the shared cache directory"

finish
