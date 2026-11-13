#!/usr/bin/env bash
# Checks the inputs of the cloud-login action and, for azure, exports what the azurerm backend reads.
#
# In:  CLOUD (aws, azure or none) and that cloud's inputs: AWS_ROLE_ARN, AWS_REGION_IN; AZURE_CLIENT_ID, AZURE_TENANT_ID,
#      AZURE_SUBSCRIPTION_ID (optional). GITHUB_ENV.
# Out: for azure, ARM_CLIENT_ID, ARM_TENANT_ID, ARM_SUBSCRIPTION_ID (when set) and ARM_USE_OIDC=true for the rest of the
#      job. The backend requests GitHub's OIDC token itself (ACTIONS_ID_TOKEN_REQUEST_*), so the job needs id-token: write.
set -euo pipefail

need() { # <variable> <what to set>
  if [ -z "${!1:-}" ]; then
    echo "::error::cloud-login: cloud ${CLOUD} needs $2 (a variable of the job's GitHub environment)" >&2
    exit 2
  fi
}

case "${CLOUD:-}" in
  none) echo "No cloud sign-in." ;;
  aws)
    need AWS_ROLE_ARN AWS_ROLE_ARN
    need AWS_REGION_IN AWS_REGION
    ;;
  azure)
    need AZURE_CLIENT_ID AZURE_CLIENT_ID
    need AZURE_TENANT_ID AZURE_TENANT_ID
    {
      echo "ARM_CLIENT_ID=${AZURE_CLIENT_ID}"
      echo "ARM_TENANT_ID=${AZURE_TENANT_ID}"
      echo "ARM_USE_OIDC=true"
      [ -z "${AZURE_SUBSCRIPTION_ID:-}" ] || echo "ARM_SUBSCRIPTION_ID=${AZURE_SUBSCRIPTION_ID}"
    } >>"${GITHUB_ENV:-/dev/null}"
    ;;
  *)
    echo "::error::cloud-login: cloud must be aws, azure or none, got '${CLOUD:-}'. To add another cloud, add a case here and a sign-in step in action.yml." >&2
    exit 2
    ;;
esac
