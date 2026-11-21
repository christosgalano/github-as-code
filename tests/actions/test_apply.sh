#!/usr/bin/env bash
# terraform-apply: apply.sh against the artifact that plan.sh and store-plan.sh make, with a stub terraform and a stub aws
# (the plan is stored next to the state and fetched back). The checks that refuse a plan are tested here; a real apply of
# the fixture root is in test_e2e.sh.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

plan_script="${ACTIONS}/terraform-plan/plan.sh"
store_script="${ACTIONS}/terraform-plan/store-plan.sh"
apply_script="${ACTIONS}/terraform-apply/apply.sh"
WORK="$(new_tmp)"

stub="${WORK}/bin"
mkdir -p "${stub}"
cat >"${stub}/terraform" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  plan)
    for a in "$@"; do case "${a}" in -out=*) echo "binary plan" >"${a#-out=}" ;; esac; done
    echo "Plan: 1 to add, 0 to change, 0 to destroy."
    exit 2
    ;;
  apply)
    echo "$*" >>"${STUB_LOG}"
    [ -z "${STUB_INJECT:-}" ] || echo "${STUB_INJECT}"
    echo "terraform_data.x: Creation complete after 0s [id=1]"
    if [ "${STUB_APPLY_EXIT:-0}" = "0" ]; then echo "Apply complete! Resources: 1 added, 0 changed, 0 destroyed."; fi
    exit "${STUB_APPLY_EXIT:-0}"
    ;;
  version) echo "{\"terraform_version\":\"${STUB_VERSION:-9.9.9}\"}" ;;
esac
EOF
chmod +x "${stub}/terraform"

# Makes a workspace with a root with state in S3, plans it with plan.sh, stores the plan with store-plan.sh and leaves the
# artifact (the metadata only) in $WORK/<name>/artifact. The bucket is $WORK/s3.
prepare() { # <name>
  local name="$1" dir="${WORK}/$1"
  mkdir -p "${dir}/ws/root/.terraform" "${dir}/logs"
  echo '{"backend":{"type":"s3","config":{"bucket":"state-bucket","key":"unit/terraform.tfstate","region":"eu-west-2"}}}' >"${dir}/ws/root/.terraform/terraform.tfstate"
  : >"${dir}/apply.args"
  (cd "${dir}/ws/root" && env PATH="${stub}:${STUBS}:${PATH}" ENVIRONMENT=unit LOG_DIR="${dir}/logs" GITHUB_OUTPUT="${dir}/plan.out" \
    GITHUB_SHA=abc123 GITHUB_WORKSPACE="${dir}/ws" "${plan_script}" >/dev/null 2>&1)
  (cd "${dir}/ws/root" && env PATH="${stub}:${STUBS}:${PATH}" STUB_CLI_LOG="${dir}/cli.log" STUB_S3="${WORK}/s3" \
    ARTIFACT_DIR="${dir}/logs/terraform-unit/artifact" "${store_script}" >/dev/null 2>&1)
  mkdir -p "${dir}/artifact"
  cp "${dir}/logs/terraform-unit/artifact/"* "${dir}/artifact/"
}
stored_object() { echo "${WORK}/s3/state-bucket/plans/unit/terraform.tfstate.tfplan.gz"; }

# Runs apply.sh in $WORK/<name>/ws/<subdir>; env overrides after. Output file: $WORK/<name>/apply.out
apply() { # <name> <subdir> [env...]
  local name="$1" sub="$2" dir="${WORK}/$1"
  shift 2
  : >"${dir}/apply.out"
  (cd "${dir}/ws/${sub}" && env PATH="${stub}:${STUBS}:${PATH}" STUB_LOG="${dir}/apply.args" STUB_CLI_LOG="${dir}/cli.log" STUB_S3="${WORK}/s3" ENVIRONMENT=unit PLAN_DIR="${dir}/artifact" \
    LOG_DIR="${dir}/applylogs" GITHUB_OUTPUT="${dir}/apply.out" GITHUB_SHA=abc123 GITHUB_WORKSPACE="${dir}/ws" "$@" \
    "${apply_script}" >"${dir}/apply.console" 2>&1)
}

applied_log() { cat "$(output_value "${WORK}/$1/apply.out" log-path)"; }

# --- the plan from plan.sh is applied ---------------------------------------------------------------------------
prepare ok
apply ok root
assert_eq "apply: runs terraform apply on the saved plan" "apply -input=false tfplan" "$(cat "${WORK}/ok/apply.args")"
assert_eq "apply: exit code 0" "0" "$(output_value "${WORK}/ok/apply.out" exit-code)"
assert_eq "apply: started, so not refused" "false" "$(output_value "${WORK}/ok/apply.out" refused)"
assert_contains "apply: log has the result" "$(applied_log ok)" "Apply complete! Resources: 1 added"
assert_eq "apply: command for the report" "terraform apply -input=false tfplan" "$(output_value "${WORK}/ok/apply.out" command)"
assert_no_file "apply: the plan file is removed from the working directory" "${WORK}/ok/ws/root/tfplan"

prepare par
apply par root PARALLELISM=2
assert_eq "apply: parallelism is passed" "apply -input=false -parallelism=2 tfplan" "$(cat "${WORK}/par/apply.args")"

# --- a failing apply ---------------------------------------------------------------------------------------------
prepare fail
if apply fail root STUB_APPLY_EXIT=1; then fail "a failing apply fails the script"; else pass "a failing apply fails the script"; fi
assert_eq "failed apply: exit code in the output" "1" "$(output_value "${WORK}/fail/apply.out" exit-code)"
assert_eq "failed apply: it started, so it is not a refusal" "false" "$(output_value "${WORK}/fail/apply.out" refused)"
assert_contains "failed apply: log kept for the report" "$(applied_log fail)" "terraform_data.x: Creation complete"
assert_no_file "failed apply: the plan file is removed too" "${WORK}/fail/ws/root/tfplan"

# --- output that looks like workflow commands ---------------------------------------------------------------------
# A value Terraform reads from a live system can hold "::add-mask::" or "::error::". The runner must not act on it, and
# the script's own ::error:: after the apply must still work.
prepare inject
if apply inject root STUB_INJECT='::error::injected' STUB_APPLY_EXIT=1; then fail "inject: a failing apply fails the script"; else pass "inject: a failing apply fails the script"; fi
console="$(cat "${WORK}/inject/apply.console")"
token="$(sed -n 's/^::stop-commands::\(.*\)$/\1/p' <<<"${console}")"
assert_eq "apply output: the stop token is 32 hex characters" "1" "$(printf '%s' "${token}" | grep -Ec '^[0-9a-f]{32}$')"
assert_eq "apply output: commands stop before terraform's output and resume after it" "::stop-commands::${token}
::error::injected
terraform_data.x: Creation complete after 0s [id=1]
::${token}::" "$(sed -n "/^::stop-commands::/,/^::${token}::\$/p" <<<"${console}")"
assert_contains "apply output: the script's own error comes after the token, so it works" "$(sed -n "/^::${token}::\$/,\$p" <<<"${console}")" "::error::terraform apply failed with exit code 1"

# --- a plan that does not match is refused, and terraform apply never runs ----------------------------------------
refused() { # <name> <reason fragment> <subdir> [env...]
  local name="$1" reason="$2"
  shift 2
  if apply "${name}" "$@"; then fail "${name}: refused"; else pass "${name}: refused"; fi
  assert_contains "${name}: reason in the log" "$(applied_log "${name}")" "${reason}"
  assert_eq "${name}: exit code 1 in the output" "1" "$(output_value "${WORK}/${name}/apply.out" exit-code)"
  assert_eq "${name}: signalled as a refusal" "true" "$(output_value "${WORK}/${name}/apply.out" refused)"
  assert_eq "${name}: the log is two lines, the notice and one line of reason" "2" "$(wc -l <"$(output_value "${WORK}/${name}/apply.out" log-path)" | tr -d ' ')"
  assert_contains "${name}: the log starts with the notice" "$(head -1 "$(output_value "${WORK}/${name}/apply.out" log-path)")" "The saved plan was not applied."
  assert_eq "${name}: terraform apply not run" "" "$(cat "${WORK}/${name}/apply.args")"
}

prepare commit
refused commit "made from commit abc123, this job runs def456" root GITHUB_SHA=def456

prepare version
refused version "made with Terraform 9.9.9, this job has 1.0.0" root STUB_VERSION=1.0.0

prepare lock
printf '# changed lock file\n' >"${WORK}/lock/ws/root/.terraform.lock.hcl"
refused lock "lock file differs" root

prepare dir
mkdir -p "${WORK}/dir/ws/other"
refused dir "made in 'root', this job runs in 'other'" other

prepare nometa
rm "${WORK}/nometa/artifact/plan-meta.json"
refused nometa "no plan-meta.json" root

# The store can be written by other runs: a plan that is not the one the plan job stored is never applied.
prepare swapped
echo "another plan" | gzip -c >"$(stored_object)"
refused swapped "is not the one this run's plan job stored" root

prepare gone
rm -f "$(stored_object)"
refused gone "could not download the plan from s3://state-bucket/plans/unit/terraform.tfstate.tfplan.gz" root

prepare nostorage
jq 'del(.storage)' "${WORK}/nostorage/artifact/plan-meta.json" >"${WORK}/nostorage/meta.new"
mv "${WORK}/nostorage/meta.new" "${WORK}/nostorage/artifact/plan-meta.json"
refused nostorage "does not say where the plan is stored" root

prepare badname
jq '.plan_file = "../tfplan"' "${WORK}/badname/artifact/plan-meta.json" >"${WORK}/badname/meta.new"
mv "${WORK}/badname/meta.new" "${WORK}/badname/artifact/plan-meta.json"
refused badname "invalid plan file name" root
assert_no_file "badname: nothing is written outside the plan directory" "${WORK}/badname/tfplan"

finish
