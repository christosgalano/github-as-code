#!/usr/bin/env bash
# terraform-plan: plan.sh against a stub terraform (arguments) and against the real fixture root.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-plan/plan.sh"
WORK="$(new_tmp)"

# --- arguments, with a stub terraform -------------------------------------------------------------------------
stub="${WORK}/bin"
mkdir -p "${stub}"
cat >"${stub}/terraform" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  plan)
    echo "$*" >>"${STUB_LOG}"
    for a in "$@"; do case "${a}" in -out=*) : >"${a#-out=}" ;; esac; done
    # STUB_FAIL_FIRST=<n>: the first n calls fail, as a provider API out of its request budget would.
    if [ "$(wc -l <"${STUB_LOG}")" -le "${STUB_FAIL_FIRST:-0}" ]; then
      echo "Error: rate limited"
      exit 1
    fi
    [ -z "${STUB_INJECT:-}" ] || echo "${STUB_INJECT}"
    if [ "${STUB_OUTPUTS_ONLY:-}" = true ]; then
      printf 'Changes to Outputs:\n  ~ imported_environments = {} -> {}\n'
    else
      echo "Plan: 1 to add, 0 to change, 0 to destroy."
    fi
    exit "${STUB_EXIT:-2}"
    ;;
  version) echo '{"terraform_version":"9.9.9"}' ;;
  show) printf '%s\n' '{"resource_changes":[]}' ;;
esac
EOF
chmod +x "${stub}/terraform"

stub_plan() { # <name> [env...]: runs plan.sh in a scratch dir; stub arguments land in $WORK/<name>.args
  local name="$1"
  shift
  mkdir -p "${WORK}/${name}-dir"
  : >"${WORK}/${name}.args"
  (cd "${WORK}/${name}-dir" && env PATH="${stub}:${PATH}" STUB_LOG="${WORK}/${name}.args" ENVIRONMENT=stub \
    LOG_DIR="${WORK}/${name}-log" GITHUB_OUTPUT="${WORK}/${name}.out" "$@" "${script}" >/dev/null 2>&1)
}

stub_plan defaults
assert_eq "default arguments: no lock, saved plan" "plan -input=false -detailed-exitcode -out=tfplan -lock=false" "$(cat "${WORK}/defaults.args")"

mkdir -p "${WORK}/policy-checkout"
touch "${WORK}/policy-checkout/marker"
# shellcheck disable=SC2016 # the policy expands these variables in its own shell
stub_plan policy GITHUB_WORKSPACE="${WORK}/policy-checkout" SAVE=true PLAN_CHECK_CONTEXT='{"unit":"example"}' \
  PLAN_CHECK_COMMAND='test -f ./marker && jq -e ".resource_changes == []" "$PLAN_JSON" && jq -e ".unit == \"example\"" <<<"$PLAN_CHECK_CONTEXT"'
assert_eq "passing policy: plan can be saved" "true" "$(output_value "${WORK}/policy.out" has_changes)"
assert_file "passing policy: the plan is prepared for storage" "$(output_value "${WORK}/policy.out" artifact-dir)/tfplan"
if stub_plan policyfail SAVE=true PLAN_CHECK_COMMAND='exit 1'; then fail "failing policy blocks the plan"; else pass "failing policy blocks the plan"; fi
assert_eq "failing policy: unit status" "policy-failed" "$(jq -r .status "$(output_value "${WORK}/policyfail.out" status-dir)/status.json")"
assert_eq "failing policy: no artifact to upload" "" "$(output_value "${WORK}/policyfail.out" artifact-dir)"
assert_no_file "failing policy: the plan file is removed" "${WORK}/policyfail-dir/tfplan"
assert_contains "failing policy: summary includes the reason" "$(cat "$(output_value "${WORK}/policyfail.out" note-path)")" "Policy failed."
if stub_plan policychangesplan SAVE=true PLAN_CHECK_COMMAND='printf unexpected >tfplan'; then fail "policy cannot change the saved plan"; else pass "policy cannot change the saved plan"; fi
assert_contains "plan mutation explains why it is blocked" "$(cat "$(output_value "${WORK}/policychangesplan.out" note-path)")" "Policy changed the saved plan."
assert_eq "plan mutation leaves no artifact" "" "$(output_value "${WORK}/policychangesplan.out" artifact-dir)"
stub_plan outputsonly SAVE=true STUB_OUTPUTS_ONLY=true PLAN_CHECK_COMMAND='exit 1'
assert_eq "outputs only: nothing to apply" "false" "$(output_value "${WORK}/outputsonly.out" has_changes)"
assert_eq "outputs only: reported as no changes" "no-changes" "$(jq -r .status "$(output_value "${WORK}/outputsonly.out" status-dir)/status.json")"
assert_no_file "outputs only: no plan file is kept" "${WORK}/outputsonly-dir/tfplan"
assert_eq "outputs only: no artifact to store" "" "$(output_value "${WORK}/outputsonly.out" artifact-dir)"
stub_plan policynochange STUB_EXIT=0 PLAN_CHECK_COMMAND='exit 1'
assert_eq "no-change plans skip policy as before" "no-changes" "$(jq -r .status "$(output_value "${WORK}/policynochange.out" status-dir)/status.json")"

stub_plan lock LOCK=true
assert_eq "lock: true keeps the state lock" "plan -input=false -detailed-exitcode -out=tfplan" "$(cat "${WORK}/lock.args")"

stub_plan vars VAR_FILES="$(printf 'a.tfvars\n\nenv/b.tfvars\n')" EXTRA_ARGS="-var=region=eu-west-2 -refresh=false"
assert_eq "var files and extra arguments are passed" "plan -input=false -detailed-exitcode -out=tfplan -lock=false -var-file=a.tfvars -var-file=env/b.tfvars -var=region=eu-west-2 -refresh=false" "$(cat "${WORK}/vars.args")"

stub_plan named PLAN_FILE=my.tfplan
assert_contains "plan file name is configurable" "$(cat "${WORK}/named.args")" "-out=my.tfplan"
assert_file "artifact holds the plan under that name" "${WORK}/named-log/terraform-stub/artifact/my.tfplan"

# --- retries ---------------------------------------------------------------------------------------------------------
if stub_plan retry RETRIES=2 RETRY_WAIT_SECONDS=0 STUB_FAIL_FIRST=1; then pass "retries: a plan that fails once succeeds on the second attempt"; else fail "retries: a plan that fails once succeeds on the second attempt"; fi
assert_eq "retries: two attempts were made" "2" "$(wc -l <"${WORK}/retry.args" | tr -d ' ')"
assert_eq "retries: the plan has changes" "true" "$(output_value "${WORK}/retry.out" has_changes)"
assert_not_contains "retries: the report log is the last attempt" "$(cat "$(output_value "${WORK}/retry.out" log-path)")" "rate limited"

if stub_plan noretry STUB_FAIL_FIRST=1; then fail "retries: none by default"; else pass "retries: none by default"; fi
assert_eq "no retries: one attempt" "1" "$(wc -l <"${WORK}/noretry.args" | tr -d ' ')"

if stub_plan exhausted RETRIES=1 RETRY_WAIT_SECONDS=0 STUB_FAIL_FIRST=5; then fail "retries: a plan that keeps failing fails"; else pass "retries: a plan that keeps failing fails"; fi
assert_eq "exhausted: one retry means two attempts" "2" "$(wc -l <"${WORK}/exhausted.args" | tr -d ' ')"
assert_eq "exhausted: exit code 1 in the output" "1" "$(output_value "${WORK}/exhausted.out" exit-code)"

if stub_plan badretries RETRIES=many; then fail "retries: a value that is not a number is refused"; else pass "retries: a value that is not a number is refused"; fi
assert_eq "bad retries: terraform was not run" "" "$(cat "${WORK}/badretries.args")"

if stub_plan sub PLAN_FILE=../evil; then fail "a plan-file path is rejected"; else pass "a plan-file path is rejected"; fi
assert_eq "nothing is run for a rejected plan-file" "" "$(cat "${WORK}/sub.args")"

# --- output that looks like workflow commands ---------------------------------------------------------------------
# A value Terraform reads from a live system can hold "::add-mask::" or "::error::". The runner must not act on it.
mkdir -p "${WORK}/inject-dir"
(cd "${WORK}/inject-dir" && env PATH="${stub}:${PATH}" STUB_LOG="${WORK}/inject.args" STUB_INJECT='::error::injected' STUB_EXIT=0 ENVIRONMENT=stub \
  LOG_DIR="${WORK}/inject-log" GITHUB_OUTPUT="${WORK}/inject.out" "${script}" >"${WORK}/inject.console" 2>&1)
console="$(cat "${WORK}/inject.console")"
token="$(sed -n 's/^::stop-commands::\(.*\)$/\1/p' <<<"${console}")"
assert_eq "plan output: the stop token is 32 hex characters" "1" "$(printf '%s' "${token}" | grep -Ec '^[0-9a-f]{32}$')"
assert_eq "plan output: commands stop before terraform's output and resume after it" "::stop-commands::${token}
::error::injected
Plan: 1 to add, 0 to change, 0 to destroy.
::${token}::" "$(sed -n "/^::stop-commands::/,/^::${token}::\$/p" <<<"${console}")"

# --- the real thing: fixture root ------------------------------------------------------------------------------
root="${WORK}/ws/root"
mkdir -p "${WORK}/ws"
cp -R "${FIXTURES}/root" "${root}"
(cd "${root}" && terraform init -input=false >/dev/null)

real_plan() { # <name> [env...]: plan.sh in the fixture root (or $ROOT_DIR); outputs in $WORK/<name>.out
  local name="$1"
  shift
  : >"${WORK}/${name}.out"
  (cd "${ROOT_DIR:-${root}}" && env ENVIRONMENT="real env" LOG_DIR="${WORK}/${name}-log" GITHUB_OUTPUT="${WORK}/${name}.out" \
    GITHUB_SHA=abc123 GITHUB_RUN_ID=7 GITHUB_WORKSPACE="${WORK}/ws" "$@" "${script}" >"${WORK}/${name}.console" 2>&1)
}

real_plan changes
out="${WORK}/changes.out"
assert_eq "changes: has_changes" "true" "$(output_value "${out}" has_changes)"
assert_eq "changes: exit code 2" "2" "$(output_value "${out}" exit-code)"
art="$(output_value "${out}" artifact-dir)"
assert_file "changes: plan in the artifact directory" "${art}/tfplan"
assert_file "changes: metadata in the artifact directory" "${art}/plan-meta.json"
assert_eq "changes: artifact holds only the plan and its metadata" "plan-meta.json
tfplan" "$(ls "${art}")"
meta="${art}/plan-meta.json"
assert_eq "metadata: commit" "abc123" "$(jq -r .commit "${meta}")"
assert_eq "metadata: Terraform version" "$(terraform version -json | jq -r .terraform_version)" "$(jq -r .terraform_version "${meta}")"
assert_eq "metadata: working directory relative to the workspace" "root" "$(jq -r .working_directory "${meta}")"
assert_eq "metadata: plan file name" "tfplan" "$(jq -r .plan_file "${meta}")"
assert_eq "metadata: no lock file, no hash" "" "$(jq -r .lockfile_sha256 "${meta}")"
assert_eq "plan path points at the saved plan" "${root}/tfplan" "$(output_value "${out}" plan-path)"
log="$(output_value "${out}" log-path)"
assert_contains "log has the plan summary" "$(cat "${log}")" "Plan: 2 to add, 0 to change, 0 to destroy."
assert_eq "log has no colour codes" "0" "$(grep -c "$(printf '\033')" "${log}" || true)"
assert_contains "environment with spaces is made path-safe" "${log}" "terraform-real_env"
assert_contains "console shows the plan (with colour)" "$(cat "${WORK}/changes.console")" "will be created"
# The status record: how the plan ended, for the overview of all units. It holds no planned value.
status="$(output_value "${out}" status-dir)/status.json"
assert_eq "changes: status record" "changes" "$(jq -r .status "${status}")"
assert_eq "status record: Terraform's summary line" "Plan: 2 to add, 0 to change, 0 to destroy." "$(jq -r .summary "${status}")"
assert_eq "status record: the name of the report" "real env" "$(jq -r .name "${status}")"
assert_eq "status record: only these fields" "commit,mocks,name,run_attempt,run_id,status,summary" "$(jq -r 'keys | join(",")' "${status}")"
assert_eq "status record: nothing else in the directory" "status.json" "$(ls "$(output_value "${out}" status-dir)")"
assert_not_contains "console does not print plan file contents" "$(cat "${WORK}/changes.console")" "tfplan:"

# plan-json: the plan as JSON for a policy check; off unless asked for.
assert_eq "plan-json: off by default" "" "$(output_value "${WORK}/changes.out" plan-json)"
real_plan json PLAN_JSON=true
json="$(output_value "${WORK}/json.out" plan-json)"
assert_file "plan-json: the plan is written as JSON" "${json}"
assert_eq "plan-json: it holds the two planned resources" "2" "$(jq '.resource_changes | length' "${json}")"
assert_eq "plan-json: owner-only file" "0o600" "$(python3 -I -c 'import os,stat,sys; print(oct(stat.S_IMODE(os.stat(sys.argv[1]).st_mode)))' "${json}")"
assert_not_contains "plan-json: the JSON is not printed" "$(cat "${WORK}/json.console")" '"resource_changes"'
assert_eq "plan-json: not in the uploaded artifact" "plan-meta.json
tfplan" "$(ls "$(output_value "${WORK}/json.out" artifact-dir)")"

# The hash of the lock file goes into the metadata.
printf '# lock\n' >"${root}/.terraform.lock.hcl"
real_plan locked
expected="$( (shasum -a 256 "${root}/.terraform.lock.hcl" 2>/dev/null || sha256sum "${root}/.terraform.lock.hcl") | cut -d' ' -f1)"
assert_eq "metadata: lock file hash" "${expected}" "$(jq -r .lockfile_sha256 "$(output_value "${WORK}/locked.out" artifact-dir)/plan-meta.json")"
rm -f "${root}/.terraform.lock.hcl"

# No changes: nothing to apply, nothing saved.
empty="${WORK}/ws/empty"
mkdir -p "${empty}"
printf 'terraform {\n  required_version = ">= 1.6"\n}\n' >"${empty}/main.tf"
(cd "${empty}" && terraform init -input=false >/dev/null)
ROOT_DIR="${empty}" real_plan nochange
assert_eq "no changes: has_changes" "false" "$(output_value "${WORK}/nochange.out" has_changes)"
assert_eq "no changes: exit code 0" "0" "$(output_value "${WORK}/nochange.out" exit-code)"
assert_no_file "no changes: no artifact directory" "${WORK}/nochange-log/terraform-real_env/artifact"
assert_eq "no changes: the status record says so" "no-changes" "$(jq -r .status "$(output_value "${WORK}/nochange.out" status-dir)/status.json")"

# A failing plan: non-zero exit, the error is in the log, no artifact.
if real_plan broken EXTRA_ARGS="-var nope=1"; then fail "a failing plan fails the script"; else pass "a failing plan fails the script"; fi
assert_eq "failure: exit code 1" "1" "$(output_value "${WORK}/broken.out" exit-code)"
assert_eq "failure: no changes reported" "false" "$(output_value "${WORK}/broken.out" has_changes)"
assert_contains "failure: error in the log" "$(cat "$(output_value "${WORK}/broken.out" log-path)")" "Value for undeclared variable"
assert_no_file "failure: no artifact directory" "${WORK}/broken-log/terraform-real_env/artifact"
assert_eq "failure: the status record says failed" "failed" "$(jq -r .status "$(output_value "${WORK}/broken.out" status-dir)/status.json")"
assert_eq "failure: with the exit code" "The plan failed (exit code 1)." "$(jq -r .summary "$(output_value "${WORK}/broken.out" status-dir)/status.json")"

finish
