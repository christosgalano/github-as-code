#!/usr/bin/env bash
# Prints, as a compact JSON list on one line, the logins of the organisation's active members, lowercased and sorted. The identity
# plan reads it as `active_members`: team membership and organisation roles go only to people who have accepted their invitation.
# GET orgs/<org>/members lists active members only, never a pending invitee, and returns logins without the personal data
# (emails) that `data.github_organization` reads. Reads only (GET).
#
# Usage: TF_VAR_active_members="$(scripts/active-members.sh <org>)"
# Needs: gh (authenticated, or GITHUB_TOKEN set), jq.
#
# Fails closed (exit 2, nothing on stdout) on any read error, and on an empty list: an organisation always has members, so an
# empty list means the token cannot see them, and a plan that believed it would remove every team membership. A dropped
# connection or a 5xx is tried again (three times, ACTIVE_MEMBERS_RETRY_SLEEP seconds apart) first.
set -euo pipefail

org="${1:?usage: scripts/active-members.sh <org>}"

out="" ok=""
for attempt in 1 2 3; do
  if out="$(gh api --paginate "orgs/${org}/members" --jq '.[].login' 2>&1)"; then
    ok=yes
    break
  fi
  [ "$attempt" -lt 3 ] && sleep "${ACTIVE_MEMBERS_RETRY_SLEEP:-2}"
done
if [ -z "$ok" ]; then
  echo "could not read the members of ${org}: ${out}" >&2
  exit 2
fi

logins="$(tr '[:upper:]' '[:lower:]' <<<"$out" | LC_ALL=C sort -u | jq -R 'select(length > 0)' | jq -sc '.')"
if [ "$logins" = "[]" ]; then
  echo "the member list of ${org} is empty: the token cannot see the members" >&2
  exit 2
fi
printf '%s\n' "$logins"
