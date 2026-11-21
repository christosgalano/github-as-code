#!/usr/bin/env bash
# What a Terraform test cannot see: prevent_destroy on the organisation-wide resources of terraform/org/main.tf. A test cannot catch
# it (it is an error, not a failed condition), so this reads the file. Each of these resources holds the whole organisation's
# setting: destroying the custom properties would drop every repository's values, and destroying the settings or the Actions
# policy would reset them to GitHub's defaults.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
file="terraform/org/main.tf"
status=0

for resource in github_organization_custom_properties github_organization_settings github_actions_organization_permissions \
  github_actions_organization_workflow_permissions; do
  block="$(awk -v r="resource \"${resource}\" \"this\" {" '$0 == r {on = 1} on {print} on && /^}/ {exit}' "$file")"
  if [ -z "$block" ]; then
    echo "org lifecycle test failed: no ${resource}.this in ${file}"
    status=1
    continue
  fi
  if ! grep -qE '^[[:space:]]*prevent_destroy[[:space:]]*=[[:space:]]*true' <<<"$block"; then
    echo "org lifecycle test failed: ${resource}.this has no prevent_destroy = true"
    status=1
  fi
done

[ "$status" -eq 0 ] && echo "org lifecycle: the organisation-wide resources cannot be destroyed by a plan"
exit "$status"
