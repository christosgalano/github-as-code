#!/usr/bin/env bash
# cloud-login: check.sh refuses missing inputs and exports the ARM_* variables for azure.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/cloud-login/check.sh"
WORK="$(new_tmp)"

login() { # <name> [env...]: stderr in $WORK/<name>.err, GITHUB_ENV in $WORK/<name>.env
  local name="$1"
  shift
  : >"${WORK}/${name}.env"
  env -i PATH="${PATH}" GITHUB_ENV="${WORK}/${name}.env" "$@" "${script}" >"${WORK}/${name}.out" 2>"${WORK}/${name}.err"
}

if login none CLOUD=none; then pass "none: succeeds"; else fail "none: succeeds"; fi
assert_eq "none: exports nothing" "" "$(cat "${WORK}/none.env")"

if login aws CLOUD=aws AWS_ROLE_ARN=arn:aws:iam::000000000000:role/acme AWS_REGION_IN=eu-west-1; then pass "aws: succeeds"; else fail "aws: succeeds"; fi
assert_eq "aws: exports nothing (the sign-in action sets the credentials)" "" "$(cat "${WORK}/aws.env")"

if login az CLOUD=azure AZURE_CLIENT_ID=cid AZURE_TENANT_ID=tid AZURE_SUBSCRIPTION_ID=sid; then pass "azure: succeeds"; else fail "azure: succeeds" "$(cat "${WORK}/az.err")"; fi
assert_eq "azure: the variables the azurerm backend reads" "ARM_CLIENT_ID=cid
ARM_TENANT_ID=tid
ARM_USE_OIDC=true
ARM_SUBSCRIPTION_ID=sid" "$(cat "${WORK}/az.env")"
login azsub CLOUD=azure AZURE_CLIENT_ID=cid AZURE_TENANT_ID=tid || true
assert_not_contains "azure: the subscription is optional" "$(cat "${WORK}/azsub.env")" "ARM_SUBSCRIPTION_ID"

refuse() { # <name> <expected text> [env...]
  local name="$1" text="$2"
  shift 2
  if login "${name}" "$@"; then fail "${name}: is refused"; else pass "${name}: is refused"; fi
  assert_contains "${name}: says why" "$(cat "${WORK}/${name}.err")" "${text}"
  assert_eq "${name}: exports nothing" "" "$(cat "${WORK}/${name}.env")"
}
refuse norole "needs AWS_ROLE_ARN" CLOUD=aws AWS_REGION_IN=r
refuse noregion "needs AWS_REGION" CLOUD=aws AWS_ROLE_ARN=a
refuse noclient "needs AZURE_CLIENT_ID" CLOUD=azure AZURE_TENANT_ID=t
refuse notenant "needs AZURE_TENANT_ID" CLOUD=azure AZURE_CLIENT_ID=c
refuse unknown "cloud must be aws, azure or none, got 'gcp'" CLOUD=gcp
refuse unset "cloud must be aws, azure or none, got ''"

finish
