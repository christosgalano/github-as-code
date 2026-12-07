#!/usr/bin/env bash
# terraform-setup: init.sh builds the right terraform init command, and really initialises the fixture root.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-setup/init.sh"
WORK="$(new_tmp)"

# A stub terraform that records its arguments, so the command line can be checked without running anything.
stub="${WORK}/bin"
mkdir -p "${stub}"
cat >"${stub}/terraform" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"${STUB_LOG}"
if [ "$1" = init ] && [ -n "${STUB_INIT_ERROR:-}" ]; then
  echo "${STUB_INIT_ERROR}" >&2
  exit 1
fi
EOF
chmod +x "${stub}/terraform"

run_stub() { # <name> [env...]; the stub's log is $WORK/<name>.log, the GITHUB_ENV file $WORK/<name>.env
  local name="$1"
  shift
  : >"${WORK}/${name}.log"
  env PATH="${stub}:${PATH}" STUB_LOG="${WORK}/${name}.log" GITHUB_ENV="${WORK}/${name}.env" "$@" "${script}" >/dev/null
}

run_stub defaults LOCKFILE=readonly
assert_eq "defaults: version, then init with the read-only lock file" "version
init -input=false -lockfile=readonly" "$(cat "${WORK}/defaults.log")"
assert_eq "automation variables are exported to later steps" "TF_IN_AUTOMATION=true
TF_INPUT=false" "$(cat "${WORK}/defaults.env")"

run_stub nolock LOCKFILE=
assert_eq "empty lockfile keeps Terraform's default" "version
init -input=false" "$(cat "${WORK}/nolock.log")"

run_stub backend LOCKFILE=readonly BACKEND_KEY=accounts/x/terraform.tfstate \
  BACKEND_CONFIG="$(printf 'bucket=state-bucket\n\n# comment\nregion=eu-west-2\n')"
assert_eq "backend settings and key become -backend-config" "version
init -input=false -lockfile=readonly -backend-config=bucket=state-bucket -backend-config=region=eu-west-2 -backend-config=key=accounts/x/terraform.tfstate" "$(cat "${WORK}/backend.log")"

# The backend settings of a unit of terraform-units.yml are a JSON object.
run_stub backendjson LOCKFILE=readonly BACKEND_CONFIG='{"bucket": "state-bucket", "key": "accounts/x/terraform.tfstate", "region": "eu-west-2"}'
assert_eq "backend settings as a JSON object" "version
init -input=false -lockfile=readonly -backend-config=bucket=state-bucket -backend-config=key=accounts/x/terraform.tfstate -backend-config=region=eu-west-2" "$(cat "${WORK}/backendjson.log")"
if run_stub badjson BACKEND_CONFIG='{"bucket": ["a"]}' 2>/dev/null; then fail "a JSON backend that is not an object of strings is rejected"; else pass "a JSON backend that is not an object of strings is rejected"; fi

run_stub noinit INIT=false
assert_eq "init: false only prints the version" "version" "$(cat "${WORK}/noinit.log")"

if run_stub bad BACKEND_CONFIG="not-a-pair" 2>/dev/null; then fail "a backend line without = is rejected"; else pass "a backend line without = is rejected"; fi

# A 403 from an azurerm state store names the missing state and the fix; any other failure is passed through as it is.
init_fails() { # <name> <terraform error> [env...]; run in its own directory (backend.sh writes _backend.tf there)
  local name="$1" error="$2"
  shift 2
  mkdir -p "${WORK}/${name}"
  : >"${WORK}/${name}.log"
  if (cd "${WORK}/${name}" && env PATH="${stub}:${PATH}" STUB_LOG="${WORK}/${name}.log" GITHUB_ENV="${WORK}/${name}.env" \
    STUB_INIT_ERROR="${error}" "$@" "${script}" >"${WORK}/${name}.out" 2>&1); then
    fail "${name}: a failed init fails the step"
  else
    pass "${name}: a failed init fails the step"
  fi
}
az403='Error: Error acquiring the state lock: blobs.Client#AcquireLease: Failure responding to request: StatusCode=403 Code="AuthorizationPermissionMismatch"'
init_fails az403 "${az403}" BACKEND=azurerm BACKEND_KEY=identity.tfstate TF_STATE_PREFIX=acme TF_STATE_STORAGE_ACCOUNT=acmestate TF_STATE_CONTAINER=tfstate
assert_contains "azurerm 403: terraform's error is shown" "$(cat "${WORK}/az403.out")" "AuthorizationPermissionMismatch"
assert_contains "azurerm 403: names the missing state and the fix" "$(cat "${WORK}/az403.out")" "If acme/identity.tfstate does not exist yet, init tries to write it empty"
init_fails azother 'Error: Failed to get existing workspaces: StatusCode=404 ContainerNotFound' BACKEND=azurerm BACKEND_KEY=identity.tfstate TF_STATE_STORAGE_ACCOUNT=acmestate TF_STATE_CONTAINER=tfstate
assert_not_contains "azurerm, not a 403: no hint" "$(cat "${WORK}/azother.out")" "does not exist yet"
init_fails aznum 'Error: storage account unreachable (RequestId 4031-aa) after 403 ms' BACKEND=azurerm BACKEND_KEY=identity.tfstate TF_STATE_STORAGE_ACCOUNT=acmestate TF_STATE_CONTAINER=tfstate
assert_not_contains "azurerm, a 403 that is not a status: no hint" "$(cat "${WORK}/aznum.out")" "does not exist yet"
init_fails s3403 'Error: AccessDenied: StatusCode: 403' BACKEND=s3 BACKEND_KEY=identity.tfstate TF_STATE_BUCKET=b TF_STATE_REGION=r
assert_not_contains "s3 403: no azurerm hint (S3 writes no state on init)" "$(cat "${WORK}/s3403.out")" "does not exist yet"

# The real thing: init the fixture root (built-in resources only, local state) with a read-only lock file.
root="${WORK}/root"
cp -R "${FIXTURES}/root" "${root}"
if (cd "${root}" && env GITHUB_ENV="${WORK}/real.env" LOCKFILE=readonly "${script}" >"${WORK}/real.out" 2>&1); then
  pass "init of the fixture root succeeds"
else
  fail "init of the fixture root succeeds" "$(cat "${WORK}/real.out")"
fi
assert_contains "init reports success" "$(cat "${WORK}/real.out")" "Terraform has been successfully initialized"
assert_contains "init output names the command" "$(cat "${WORK}/real.out")" "terraform init -input=false -lockfile=readonly"

finish
