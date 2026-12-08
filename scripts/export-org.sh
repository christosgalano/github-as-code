#!/usr/bin/env bash
# Writes an organisation as it is today into the files of this repository, so adopting it starts from what exists instead of
# from a blank config/. Reads only (GET); nothing in GitHub changes. Writes into a new directory, never over config/:
#   <out>/config/...                     members, teams, repos, externals, ignored-teams, org/{properties,rulesets,
#                                        organization.yaml,settings.yaml,actions.yaml}
#   <out>/policy/data/legacy.yaml        names that break the naming rules, so they pass as legacy until renamed
#   <out>/policy/data/owners.yaml        the organisation's Owners
#   <out>/REPORT.md                      what needs a decision, and what the first apply would change
#
# An Owner's token reads everything. With less, the organisation settings, Actions permissions, organisation roles and
# rulesets are left out and the report says so; members, teams and repositories need only read access to the organisation.
# A team's team synchronization groups need organisation Members write (an Owner's token): when the first read is refused (so
# in an organisation without team synchronization too), no other team is read and the report says so in one line; a team whose
# groups cannot be read after another's could is named in the report. Nothing is guessed for either.
#
# Usage: scripts/export-org.sh <org> <out-dir>
# Needs: gh (authenticated, or GITHUB_TOKEN set), jq, opa.
# EXPORT_OWNER_PROPERTY names the organisation property that holds a repository's owner team (default owner_team).
set -euo pipefail

org="${1:?usage: scripts/export-org.sh <org> <out-dir>}"
out="${2:?usage: scripts/export-org.sh <org> <out-dir>}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
owner_property="${EXPORT_OWNER_PROPERTY:-owner_team}"

if [ -e "$out" ] && [ -n "$(ls -A "$out" 2>/dev/null)" ]; then
  echo "${out} is not empty: export into a new directory" >&2
  exit 2
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Reads a path into GOT, as JSON. A list is read page by page and joined into one array. Returns 1 when the token may not read it
# (403, 404, or 422 for something the organisation does not have), so the caller can leave it out; any other error stops the
# script after three tries (EXPORT_RETRY_SLEEP seconds apart). Call it as `fetch ... && ...`, never in a subshell.
GOT=""
fetch() { # path [list]
  local out attempt args=("$1")
  [ "${2:-}" = list ] && args=(--paginate --slurp "$1")
  GOT=""
  for attempt in 1 2 3; do
    if out="$(gh api "${args[@]}" 2>&1)"; then
      if [ "${2:-}" = list ]; then GOT="$(jq -c 'if type == "array" and (.[0] | type) == "array" then add // [] else . end' <<<"$out")"; else GOT="$out"; fi
      return 0
    elif grep -qE "HTTP (403|404|422)" <<<"$out"; then
      return 1
    fi
    [ "$attempt" -lt 3 ] && sleep "${EXPORT_RETRY_SLEEP:-2}"
  done
  echo "could not read $1: ${out}" >&2
  exit 2
}

# Same, but the thing must be readable.
need() { fetch "$@" || { echo "cannot read $1: check the token's access to ${org}" >&2; exit 2; }; }

say() { echo "export-org: $*" >&2; }

say "members"
need "orgs/${org}/members?role=admin&per_page=100" list
jq -c '[.[] | {login, role: "admin"}]' <<<"$GOT" >"$work/admins.json"
need "orgs/${org}/members?role=member&per_page=100" list
# role=member can also list some Owners, so an Owner is taken from the admin list only.
jq -c --slurpfile a "$work/admins.json" '[.[] | select(.login | IN($a[0][].login) | not) | {login, role: "member"}]' <<<"$GOT" >"$work/plain.json"

# Enterprise Managed Users: the organisation lists the identity provider's groups, which only such an organisation has.
identity_provider=false
fetch "orgs/${org}/external-groups?per_page=100" && identity_provider=true

say "teams"
need "orgs/${org}/teams?per_page=100" list
jq -c '[.[] | {id, slug, name, description, privacy, notification_setting, parent: (.parent.slug // null)}]' <<<"$GOT" >"$work/teams-list.json"
: >"$work/teams.ndjson"
team_sync_read=unknown
for slug in $(jq -r '.[].slug' "$work/teams-list.json"); do
  need "orgs/${org}/teams/${slug}/members?role=maintainer&per_page=100" list
  maintainers="$GOT"
  need "orgs/${org}/teams/${slug}/members?role=member&per_page=100" list
  plain="$GOT"
  group=null
  if [ "$identity_provider" = true ] && fetch "orgs/${org}/teams/${slug}/external-groups"; then
    group="$(jq -c '.groups[0].group_name // null' <<<"$GOT")"
  fi
  # Team synchronization (not Enterprise Managed Users): the groups GitHub fills the team from, as the files write them. An
  # organisation without team synchronization, or a token without Members write, refuses the read for every team, so a refusal
  # before any read succeeded stops the reads (team_sync_read=refused, one line in the report); a team whose read is refused
  # after another's succeeded is named. An enterprise team is not exported, so it is not read.
  sync=null
  if [ "$identity_provider" = false ] && [ "$team_sync_read" != refused ] && [[ "$slug" != ent:* ]]; then
    if fetch "orgs/${org}/teams/${slug}/team-sync/group-mappings"; then
      team_sync_read=yes
      sync="$(jq -c '[.groups[]? | {id: (.group_id | tostring), name: .group_name, description: (.group_description // "")}]' <<<"$GOT")"
    elif [ "$team_sync_read" = unknown ]; then
      team_sync_read=refused
    else
      sync='"unreadable"'
    fi
  fi
  jq -c --arg slug "$slug" --argjson m "$maintainers" --argjson p "$plain" --argjson g "$group" --argjson s "$sync" \
    '.[] | select(.slug == $slug) | . + {idp_group: $g, team_sync_groups: $s, members: ([$m[] | {login, role: "maintainer"}] + [$p[] | {login, role: "member"}])}' \
    "$work/teams-list.json" >>"$work/teams.ndjson"
done

say "repositories"
need "orgs/${org}/repos?type=all&per_page=100" list
jq -c '[.[] | {id, name, description, visibility, archived}]' <<<"$GOT" >"$work/repos-list.json"
: >"$work/repos.ndjson"
# Who may reach a repository is readable only with admin on it. A repository the token cannot read that for is left out and
# reported: a file without its grants would make the apply remove them.
for name in $(jq -r '.[] | select(.archived | not) | .name' "$work/repos-list.json"); do
  if ! fetch "repos/${org}/${name}/teams?per_page=100" list; then
    jq -c --arg name "$name" '.[] | select(.name == $name) | . + {unreadable: true, teams: [], collaborators: []}' "$work/repos-list.json" >>"$work/repos.ndjson"
    continue
  fi
  teams="$GOT"
  if ! fetch "repos/${org}/${name}/collaborators?affiliation=direct&per_page=100" list; then
    jq -c --arg name "$name" '.[] | select(.name == $name) | . + {unreadable: true, teams: [], collaborators: []}' "$work/repos-list.json" >>"$work/repos.ndjson"
    continue
  fi
  collaborators="$GOT"
  # A pending invitation is a collaborator to the provider: left out, the apply would cancel it.
  fetch "repos/${org}/${name}/invitations?per_page=100" list || GOT='[]'
  invitations="$GOT"
  jq -c --arg name "$name" --argjson t "$teams" --argjson c "$collaborators" --argjson i "$invitations" \
    '.[] | select(.name == $name) | . + {teams: [$t[] | {slug, permission, role_name}],
      collaborators: ([$c[] | {login, role_name}] + [$i[] | select(.invitee != null) | {login: .invitee.login, role_name: .permissions, pending: true}])}' \
    "$work/repos-list.json" >>"$work/repos.ndjson"
done
jq -c '.[] | select(.archived) | . + {teams: [], collaborators: []}' "$work/repos-list.json" >>"$work/repos.ndjson"

say "organisation properties, roles, rulesets, settings and Actions"
properties_schema=null property_values=null
fetch "orgs/${org}/properties/schema" && properties_schema="$GOT"
fetch "orgs/${org}/properties/values?per_page=100" list && property_values="$(jq -c '[.[] | {repository_name, properties}]' <<<"$GOT")"

# Teams that hold an organisation role (a security manager, for one) reach repositories by the role: they become ignored teams.
org_role_teams=null
if fetch "orgs/${org}/organization-roles"; then
  roles="$GOT"
  org_role_teams="[]"
  while IFS=$'\t' read -r id role; do
    [ -n "$id" ] || continue
    fetch "orgs/${org}/organization-roles/${id}/teams?per_page=100" list || continue
    org_role_teams="$(jq -c --argjson t "$GOT" --arg role "$role" '. + [$t[] | {slug, role: $role}] | unique' <<<"$org_role_teams")"
  done < <(jq -r '.roles[]? | "\(.id)\t\(.name)"' <<<"$roles")
fi

rulesets=null
if fetch "orgs/${org}/rulesets?per_page=100" list; then
  rulesets="[]"
  for id in $(jq -r '.[].id' <<<"$GOT"); do
    need "orgs/${org}/rulesets/${id}"
    rulesets="$(jq -c --argjson r "$GOT" '. + [$r]' <<<"$rulesets")"
  done
fi

need "orgs/${org}"
settings="$GOT"
actions=null selected_actions=null actions_repositories=null workflow=null
if fetch "orgs/${org}/actions/permissions"; then
  actions="$GOT"
  if [ "$(jq -r .allowed_actions <<<"$actions")" = selected ]; then
    fetch "orgs/${org}/actions/permissions/selected-actions" && selected_actions="$GOT"
  fi
  if [ "$(jq -r .enabled_repositories <<<"$actions")" = selected ]; then
    need "orgs/${org}/actions/permissions/repositories?per_page=100" list
    actions_repositories="$(jq -c '[.[].repositories[].name]' <<<"$GOT")"
  fi
  fetch "orgs/${org}/actions/permissions/workflow" && workflow="$GOT"
fi

jq -n \
  --arg org "$org" \
  --argjson identity_provider "$identity_provider" --arg team_sync_read "$team_sync_read" \
  --slurpfile admins "$work/admins.json" --slurpfile plain "$work/plain.json" \
  --slurpfile teams "$work/teams.ndjson" --slurpfile repos "$work/repos.ndjson" \
  --argjson properties_schema "$properties_schema" --argjson property_values "$property_values" \
  --argjson org_role_teams "$org_role_teams" --argjson rulesets "$rulesets" \
  --argjson settings "$settings" --argjson actions "$actions" --argjson selected_actions "$selected_actions" \
  --argjson actions_repositories "$actions_repositories" --argjson workflow "$workflow" \
  '{org: $org, identity_provider: $identity_provider, team_sync_read: $team_sync_read, members: ($admins[0] + $plain[0]), teams: $teams, repos: $repos,
    properties_schema: $properties_schema, property_values: $property_values, org_role_teams: $org_role_teams,
    rulesets: $rulesets, settings: $settings, actions: $actions, selected_actions: $selected_actions,
    actions_repositories: $actions_repositories, workflow: $workflow}' >"$work/raw.json"

# The names that break the naming rules, judged by the policy itself, become the legacy list.
say "naming rules"
legacy="$(jq -c '{repos: [.repos[] | select((.archived or .unreadable) | not) | {name}],
     teams: [.teams[] | select(.slug | startswith("ent:") | not) | {slug, name}]}' "$work/raw.json" \
  | opa eval --format raw --stdin-input --data "${root}/policy/github" --data "${root}/policy/data/naming.yaml" --data "${root}/policy/data/limits.yaml" \
    '{"repositories": [r.name | some r in input.repos; count(data.github.repository.naming_violation) > 0 with input as r],
      "teams": [t.slug | some t in input.teams; count(data.github.team.naming_violation) > 0 with input as t]}')"

result="$(jq -c --argjson legacy "$legacy" --arg owner_property "$owner_property" -f "${root}/scripts/export-org.jq" "$work/raw.json")"

mkdir -p "$out"/config/{members,teams,repos,externals,ignored-teams,org/properties,org/rulesets} "$out/policy/data"
while IFS= read -r -d '' path && IFS= read -r -d '' text; do
  printf '%s' "$text" >"$out/${path}"
done < <(jq -j '.files[] | .path, "\u0000", .text, "\u0000"' <<<"$result")
jq -r .report <<<"$result" >"$out/REPORT.md"

say "done: $(jq '[.files[] | select(.path | startswith("config/"))] | length' <<<"$result") files in ${out}/config; read ${out}/REPORT.md"
