#!/usr/bin/env bash
# Validate deployment approval settings before a main run plans and before privileged jobs sign in.
set -euo pipefail

repo="${1:?usage: check-apply-mode.sh <owner/repository> [environment]}"
case "${TF_APPLY_MODE:-reviewed}" in
  reviewed) ;;
  on-merge)
    echo "Apply mode is on-merge. Pull request review is the approval step."
    exit 0
    ;;
  *)
    echo "::error::TF_APPLY_MODE must be reviewed or on-merge. Leave it unset to require environment reviewers."
    exit 1
    ;;
esac

environments=(identity-apply repos-apply org-plan org-apply)
if [ "$#" -eq 2 ]; then
  environments=("$2")
fi

status=0
for environment in "${environments[@]}"; do
  if ! settings="$(gh api "repos/$repo/environments/$environment")"; then
    echo "::error::Could not read the $environment environment. Check that it exists and the workflow has actions: read."
    status=1
    continue
  fi
  if ! jq -e 'any(.protection_rules[]?;
    .type == "required_reviewers" and .prevent_self_review == true and
    any(.reviewers[]?;
      (.type == "User" or .type == "Team") and (.reviewer.id | type == "number" and . > 0)
    ))' <<<"$settings" >/dev/null; then
    echo "::error::$environment needs at least one required reviewer and Prevent self-review in reviewed mode."
    status=1
  fi
done

exit "$status"
