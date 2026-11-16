#!/usr/bin/env bash
# Prints the Terraform `import` blocks that adopt what already exists in the organisation, so a first apply updates it
# in place instead of failing on "already exists" (a team) or duplicating it (an organisation ruleset). Reads only (GET).
# Anything the files name that does not exist yet gets no block, so it is created.
#
# Use it for the adoption pull request only: write the output to terraform/<unit>/imports.tf, read the plan (every line
# should say "will be imported" or be a real change), merge, and remove the file in the next pull request. The ids are the
# live ones, so the file is not meant to stay.
#
# Usage: scripts/gen-imports.sh access <org> [config-dir] > terraform/access/imports.tf
#        scripts/gen-imports.sh org <org> [config-dir]    > terraform/org/imports.tf   (needs organisation admin to list rulesets)
# Needs: gh (authenticated, or GITHUB_TOKEN set), jq. The config files are read as plain text: one `key: value` per line, as
# the files in config/ are written.
set -euo pipefail

unit="${1:?usage: scripts/gen-imports.sh <access|org> <org> [config-dir]}"
org="${2:?usage: scripts/gen-imports.sh <access|org> <org> [config-dir]}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."
config="${3:-config}"

# Reads a path into GOT: returns 0 when the thing exists, 1 when it is a 404. Any other error stops the script, so a failed check
# never looks like "does not exist". It must not run in a subshell (call it as `get ... && ...`, never `x="$(get ...)"`), or the
# exit would be lost. A dropped connection or a 5xx is tried again (three times, GEN_IMPORTS_RETRY_SLEEP seconds apart) before it
# counts: the script makes hundreds of calls and one blip should not lose the run.
GOT=""
get() { # path [jq filter] [paginate]
  local out args=("$1") attempt
  [ -n "${2:-}" ] && args+=(--jq "$2")
  [ "${3:-}" = paginate ] && args+=(--paginate)
  GOT=""
  for attempt in 1 2 3; do
    if out="$(gh api "${args[@]}" 2>&1)"; then
      GOT="$out"
      return 0
    elif grep -q "HTTP 404" <<<"$out"; then
      return 1
    fi
    [ "$attempt" -lt 3 ] && sleep "${GEN_IMPORTS_RETRY_SLEEP:-2}"
  done
  echo "could not read $1: ${out}" >&2
  exit 2
}

# The keys of the map under a top-level section of a file: `section:` then lines indented by two spaces.
keys_under() { # file section
  awk -v s="$2" '
    $0 ~ "^" s ":" { on = 1; next }
    /^[^ #]/       { on = 0 }
    on && /^  [^ #]/ { k = $1; sub(/:$/, "", k); gsub(/"/, "", k); print k }
  ' "$1"
}

names() { # directory
  [ -d "${config}/$1" ] || return 0
  local f
  for f in "${config}/$1"/*.yaml; do
    [ -e "$f" ] || continue
    basename "$f" .yaml
  done
}

# The membership mode from org/organization.yaml: files or identity-provider.
membership() {
  local f="${config}/org/organization.yaml" m=""
  [ -f "$f" ] && m="$(awk '/^  membership:/ { sub(/^  membership:[[:space:]]*/, ""); gsub(/["#].*$|[[:space:]]+$/, ""); print; exit }' "$f")"
  echo "${m:-files}"
}

# Whether org/organization.yaml has a section (settings, actions) or a sub-section (workflow under actions) switched on.
has_section() { # name indent
  local f="${config}/org/organization.yaml"
  [ -f "$f" ] && grep -qE "^$2$1:" "$f"
}

block() { # to, id
  printf 'import {\n  to = %s\n  id = "%s"\n}\n\n' "$1" "$2"
}

access() {
  local login slug id name prop mode
  mode="$(membership)"
  # With membership from the identity provider, members and team members are not managed here: nothing to import.
  [ "$mode" = files ] && for login in $(names members); do
    if get "orgs/${org}/memberships/${login}" '.state'; then
      block "github_membership.this[\"${login}\"]" "${org}:${login}"
    fi
  done

  for slug in $(names teams); do
    if get "orgs/${org}/teams/${slug}" '.id'; then
      id="$GOT"
      block "github_team.this[\"${slug}\"]" "${id}"
      if [ "$mode" != files ]; then
        # A team already linked to its group: the mapping is imported as group_id:slug.
        if get "orgs/${org}/teams/${slug}/external-groups" '.groups[0].group_id // empty' && [ -n "$GOT" ]; then
          block "github_emu_group_mapping.this[\"${slug}\"]" "${GOT}:${slug}"
        fi
      # A team with no member in the files has no github_team_members resource, so nothing to import.
      elif grep -qlE "^[[:space:]]+\"?${slug}\"?:[[:space:]]" "${config}"/members/*.yaml 2>/dev/null; then
        block "github_team_members.this[\"${slug}\"]" "${id}"
      fi
    fi
  done

  for name in $(names repos); do
    get "repos/${org}/${name}" '.id' || continue
    block "github_repository_collaborators.this[\"${name}\"]" "${name}"
    local live=""
    get "repos/${org}/${name}/properties/values" '.[].property_name' && live="$GOT"
    for prop in $(keys_under "${config}/repos/${name}.yaml" properties); do
      if grep -qx "${prop}" <<<"$live"; then
        block "github_repository_custom_property.this[\"${name}/${prop}\"]" "${org}:${name}:${prop}"
      fi
    done
  done
}

org_unit() {
  local prop file name id
  # The organisation settings always exist, so a section in organization.yaml always adopts them.
  if has_section settings "  "; then
    get "orgs/${org}" '.id'
    block "github_organization_settings.this[0]" "${GOT}"
  fi
  if has_section actions "  "; then
    block "github_actions_organization_permissions.this[0]" "${org}"
    has_section workflow "    " && block "github_actions_organization_workflow_permissions.this[0]" "${org}"
  fi

  for prop in $(names org/properties); do
    if get "orgs/${org}/properties/schema/${prop}" '.property_name'; then
      block "github_organization_custom_properties.this[\"${prop}\"]" "${prop}"
    fi
  done

  # Listing the rulesets needs organisation admin. Without it nothing is known, and every ruleset would be planned as new.
  local live=""
  if get "orgs/${org}/rulesets" '.[] | "\(.id)\t\(.name)"' paginate; then
    live="$GOT"
  else
    echo "cannot list the organisation's rulesets (needs organisation admin)" >&2
    exit 2
  fi
  for file in $(names org/rulesets); do
    name="$(awk '/^name:/ { sub(/^name:[[:space:]]*/, ""); gsub(/"/, ""); print; exit }' "${config}/org/rulesets/${file}.yaml")"
    id="$(awk -F'\t' -v n="$name" '$2 == n { print $1; exit }' <<<"$live")"
    if [ -n "$id" ]; then
      block "github_organization_ruleset.this[\"${file}\"]" "${id}"
    else
      echo "# no live ruleset named \"${name}\": ${file} will be created" >&2
    fi
  done
}

case "$unit" in
  access) access ;;
  org) org_unit ;;
  *) echo "unknown unit: ${unit} (access or org)" >&2; exit 2 ;;
esac
