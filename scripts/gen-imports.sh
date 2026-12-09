#!/usr/bin/env bash
# Prints a complete imports.tf for one root: the `import` blocks that adopt what already exists in the organisation, so a first
# apply updates it in place instead of failing on "already exists" (a team) or duplicating it (an organisation ruleset). Reads only
# (GET). Anything the files name that does not exist yet gets no block, so it is created.
#
# Use it for the adoption pull request only: write the output to terraform/<root>/imports.tf, read the plan (every line should say
# "will be imported" or be a real change), merge, and remove the file in the next pull request. The ids are the live ones, so the
# file is not meant to stay.
#
# Usage: scripts/gen-imports.sh identity <org> [config-dir] > terraform/identity/imports.tf
#        scripts/gen-imports.sh repos    <org> [config-dir] > terraform/repos/imports.tf
#        scripts/gen-imports.sh org      <org> [config-dir] > terraform/org/imports.tf   (needs organisation admin for rulesets)
# Needs: gh (authenticated, or GITHUB_TOKEN set), jq. The config files are read as plain text: one `key: value` per line, as the
# files in config/ are written.
#
# With `membership: identity-provider` in org/organization.yaml the identity root adopts no membership and no team members: the
# identity provider owns them. It adopts the group mapping of a team that is already linked to its group. With `team_sync: true`
# (and member files) it adopts the team synchronization groups of a team whose file names team_sync_groups and that GitHub
# already links to groups; that read needs organisation Members write (an Owner's token has it), and the team's members are
# not imported, as GitHub manages them.
#
# Output (identity and repos): one `locals { adopt = { <resource type> = { "<key>" = "<id>" } } }` map per resource type, then one
# `import` block per type that reads it, filtered to the keys the configuration defines (a file removed later does not break the
# plan). The keys are the root's for_each keys: the lowercased file name for members, teams and repositories, "repo/prop" for
# properties, "role/team" and "role/login" for roles. The filters read the root's own maps (identity: `local.members`,
# `local.teams`, `local.active_team_members`, `local.team_sync_groups`, `local.team_org_roles`, `local.user_org_roles`) or the config module's outputs (repos:
# `module.config.repos`, `.repo_properties`, `.dependabot_alerts`, `.dependabot_security_updates`); set GEN_IMPORTS_CONFIG_REF to
# read them from somewhere else. The org root gets plain blocks, keyed by file name.
#
# Environments and their deployment branch policies are not here: the repos root imports them itself, from the live lists that
# scripts/existing-envs.sh prints (`live_environments`, and `live_deployment_policies` with --policies). A second import block for
# the same address is a Terraform error, so exactly one owner adopts them.
#
# Import ids (provider integrations/github 6.13.0, docs/resources/<resource>.md at that tag, and the importer in the resource's Go
# file): github_membership <org>:<login>; github_team the team id (the slug also works); github_team_members the team id (or slug);
# github_organization_role_team and _user <role id>:<slug or login>; github_repository, github_repository_collaborators,
# github_repository_vulnerability_alerts and github_repository_dependabot_security_updates the repository name;
# github_repository_custom_property <org>:<repo>:<property>; github_organization_custom_properties the property name;
# github_emu_group_mapping <group id>:<team slug> (membership: identity-provider); github_team_sync_group_mapping the team slug
# (team_sync: true); github_organization_ruleset the ruleset id; github_organization_settings the organisation's id;
# github_organization_repository_role the role id (GET /orgs/<org>/custom-repository-roles); github_actions_organization_permissions
# and github_actions_organization_workflow_permissions the organisation's name.
#
# An object that cannot be read (anything but a 200 or a 404, after three tries) is never skipped silently: a warning on stderr, a
# `# UNREADABLE <thing>` line at the top of the output, no block for it, and exit 3 at the end, so a caller sees the inventory is
# incomplete. A repository whose file carries an `id` but answers 404 counts as unreadable too: it existed when the file was made,
# and a token that cannot see it answers the same as a repository that is gone. Exit 2 is a usage error.
set -euo pipefail

usage="usage: scripts/gen-imports.sh <identity|repos|org> <org> [config-dir]"
unit="${1:?$usage}"
org="${2:?$usage}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."
config="${3:-config}"
# Where the filters read the config maps: the identity root's locals (members, teams, active_team_members, the role maps), and the
# repos root reads the config module's outputs directly.
case "$unit" in repos) cfg="${GEN_IMPORTS_CONFIG_REF:-module.config}" ;; *) cfg="${GEN_IMPORTS_CONFIG_REF:-local}" ;; esac

# The membership mode (files, the default, or identity-provider) and team synchronization from org/organization.yaml, read as
# every script reads them (scripts/org-mode.sh, which stops on a form it cannot read). team_sync holds only with membership from
# files (the schema refuses it otherwise).
organization="${config}/org/organization.yaml"
[ -f "$organization" ] || organization=/dev/null
org_mode="$("$(dirname "${BASH_SOURCE[0]}")/org-mode.sh" "$organization")" ||
  { echo "gen-imports.sh: cannot read ${config}/org/organization.yaml" >&2; exit 2; }
mode="$(sed -n 's/^membership=//p' <<<"$org_mode")"
team_sync=false
[ "$mode" = files ] && grep -qx 'team_sync=true' <<<"$org_mode" && team_sync=true

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
: >"$work/unreadable"

# Reads a path into GOT and sets ST: ok (200), absent (404) or error (anything else, after three tries, GEN_IMPORTS_RETRY_SLEEP
# seconds apart, because the script makes hundreds of calls and one blip should not lose the run). It always returns 0 and must not
# run in a subshell, or GOT, ST and the retries would be lost. Only GET: `gh api` sends no body and no method.
GOT="" ST="" ERR=""
get() { # path [jq filter] [paginate]: with a third argument every page of a list is read
  local out args=("$1") attempt
  [ -n "${2:-}" ] && args+=(--jq "$2")
  [ -n "${3:-}" ] && args+=(--paginate)
  GOT="" ERR=""
  for attempt in 1 2 3; do
    if out="$(gh api "${args[@]}" 2>&1)"; then
      GOT="$out" ST=ok
      return 0
    elif grep -q "HTTP 404" <<<"$out"; then
      ST=absent
      return 0
    fi
    ERR="$out"
    [ "$attempt" -lt 3 ] && sleep "${GEN_IMPORTS_RETRY_SLEEP:-2}"
  done
  ST=error
}

unreadable() { # what: records the gap; the caller moves on to the next object
  echo "UNREADABLE ${1}: ${ERR:-no answer}" >&2
  printf '# UNREADABLE %s\n' "$1" >>"$work/unreadable"
}

# The keys of the map under a top-level section of a file: `section:` then lines indented by two spaces.
keys_under() { # file section
  awk -v s="$2" '
    $0 ~ "^" s ":" { on = 1; next }
    /^[^ #]/       { on = 0 }
    on && /^  [^ #]/ { k = $1; sub(/:$/, "", k); gsub(/"/, "", k); print k }
  ' "$1"
}

# The items of a list under a top-level section of a file: `section:` then lines `  - item`.
items_under() { # file section
  awk -v s="$2" '
    $0 ~ "^" s ":" { on = 1; next }
    /^[^ #]/       { on = 0 }
    on && /^  - /  { k = $2; gsub(/"/, "", k); print k }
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

lc() { tr '[:upper:]' '[:lower:]' <<<"$1"; } # the roots key everything by the lowercased name (GitHub ignores case)
add() { printf '%s\t%s\n' "$2" "$3" >>"$work/$1"; } # type key id

# ---- identity -------------------------------------------------------------------------------------------------------------

identity() {
  local login slug id name role kind roles_live=""
  : >"$work/memstate"

  # With membership from the identity provider, the members' memberships are not managed here: nothing to import.
  [ "$mode" = files ] && for login in $(names members); do
    get "orgs/${org}/memberships/${login}" '.state'
    case "$ST" in
      ok)
        add github_membership "$(lc "$login")" "${org}:${login}"
        printf '%s\t%s\n' "$(lc "$login")" "$GOT" >>"$work/memstate"
        ;;
      error) unreadable "membership ${login}" ;;
    esac
  done

  for slug in $(names teams); do
    get "orgs/${org}/teams/${slug}" '.id'
    case "$ST" in
      ok)
        id="$GOT"
        add github_team "$(lc "$slug")" "$id"
        if [ "$mode" = files ]; then
          # The resource exists only for a team with an active member in the files: a pending invitation is no member yet.
          if team_has_active_member "$slug"; then add github_team_members "$(lc "$slug")" "$id"; fi
          # A team whose file names team synchronization groups, already linked to groups live: the mapping is imported by slug.
          if [ "$team_sync" = true ] && grep -qE '^team_sync_groups:' "${config}/teams/${slug}.yaml"; then
            get "orgs/${org}/teams/${slug}/team-sync/group-mappings" '.groups | length'
            case "$ST" in
              ok) [ "${GOT:-0}" -eq 0 ] || add github_team_sync_group_mapping "$(lc "$slug")" "$slug" ;;
              *)
                ERR="${ERR:-HTTP 404: team synchronization is off, or the token lacks organisation Members write}"
                unreadable "team synchronization groups of team ${slug}"
                ;;
            esac
          fi
        else
          # A team already linked to its group: the mapping is imported as <group id>:<slug>.
          get "orgs/${org}/teams/${slug}/external-groups" '.groups[0].group_id // empty'
          case "$ST" in
            ok) [ -z "$GOT" ] || add github_emu_group_mapping "$(lc "$slug")" "${GOT}:${slug}" ;;
            error) unreadable "group mapping of team ${slug}" ;;
          esac
        fi
        ;;
      error) unreadable "team ${slug}" ;;
    esac
  done

  # Organisation roles: listed by name once (organisation admin), then a holder the files name is imported when it already holds
  # the role live.
  if grep -qs '^org_roles:' "${config}"/teams/*.yaml "${config}"/members/*.yaml 2>/dev/null; then
    get "orgs/${org}/organization-roles?per_page=100" '.roles[] | "\(.id)\t\(.name)"'
    case "$ST" in
      ok) roles_live="$GOT" ;;
      *)
        ERR="${ERR:-HTTP 404, needs organisation admin}"
        unreadable "organisation roles (the list)"
        return 0
        ;;
    esac
    for kind in teams members; do
      for name in $(names "$kind"); do
        for role in $(items_under "${config}/${kind}/${name}.yaml" org_roles); do
          id="$(awk -F'\t' -v n="$role" '$2 == n { print $1; exit }' <<<"$roles_live")"
          if [ -z "$id" ]; then
            echo "# no organisation role named ${role}: ${kind}/${name}.yaml names it" >&2
            continue
          fi
          if [ "$kind" = teams ]; then
            get "orgs/${org}/organization-roles/${id}/teams?per_page=100" '.[].slug' all
            if holder_found "$name"; then add github_organization_role_team "${role}/$(lc "$name")" "${id}:${name}"; fi
          else
            get "orgs/${org}/organization-roles/${id}/users?per_page=100" '.[].login' all
            if holder_found "$name"; then add github_organization_role_user "${role}/$(lc "$name")" "${id}:${name}"; fi
          fi
        done
      done
    done
  fi
}

# After a `get` of a role's holders: true when NAME holds the role. A failed read is recorded, and is not "does not hold it".
holder_found() { # name
  case "$ST" in
    ok) grep -qix -- "$1" <<<"$GOT" ;;
    error) unreadable "holders of an organisation role (for ${1})"; return 1 ;;
    *) return 1 ;;
  esac
}

# True when a member file lists the team and that person's live membership is active.
team_has_active_member() { # slug
  local f login
  for f in "${config}"/members/*.yaml; do
    [ -e "$f" ] || continue
    grep -qix -- "$1" <<<"$(keys_under "$f" teams)" || continue
    login="$(lc "$(basename "$f" .yaml)")"
    if grep -q "^${login}	active$" "$work/memstate"; then return 0; fi
  done
  return 1
}

# ---- repos ----------------------------------------------------------------------------------------------------------------

repos() {
  local name key f live prop
  for name in $(names repos); do
    f="${config}/repos/${name}.yaml"
    key="$(lc "$name")"
    get "repos/${org}/${name}" '.id'
    case "$ST" in
      ok) ;;
      absent)
        if grep -qE '^id:' "$f"; then
          ERR="HTTP 404, but the file has an id: gone, renamed, or not visible to this token"
          unreadable "repository ${name}"
        fi
        continue
        ;;
      *) unreadable "repository ${name}"; continue ;;
    esac
    add github_repository "$key" "$name"
    add github_repository_collaborators "$key" "$name"

    get "repos/${org}/${name}/properties/values" '.[] | select(.value != null) | .property_name'
    case "$ST" in
      ok)
        live="$GOT"
        for prop in $(keys_under "$f" properties); do
          if grep -qx -- "$prop" <<<"$live"; then add github_repository_custom_property "${key}/${prop}" "${org}:${name}:${prop}"; fi
        done
        ;;
      absent) ;;
      error) unreadable "properties of ${name}" ;;
    esac

    # Both Dependabot resources import by the repository name, and only when the feature is on live (404 means off).
    get "repos/${org}/${name}/vulnerability-alerts"
    case "$ST" in
      ok) add github_repository_vulnerability_alerts "$key" "$name" ;;
      error) unreadable "vulnerability alerts of ${name}" ;;
    esac
    get "repos/${org}/${name}/automated-security-fixes" '.enabled'
    case "$ST" in
      ok) if [ "$GOT" = true ]; then add github_repository_dependabot_security_updates "$key" "$name"; fi ;;
      error) unreadable "automated security fixes of ${name}" ;;
    esac

  done
}

# ---- org ------------------------------------------------------------------------------------------------------------------

org_unit() {
  local prop file name id live=""
  for prop in $(names org/properties); do
    get "orgs/${org}/properties/schema/${prop}" '.property_name'
    case "$ST" in
      ok) add github_organization_custom_properties "$prop" "$prop" ;;
      error) unreadable "organisation property ${prop}" ;;
    esac
  done

  # Listing the rulesets needs organisation admin. Without it nothing is known, and every ruleset would be planned as new.
  get "orgs/${org}/rulesets" '.[] | "\(.id)\t\(.name)"' all
  if [ "$ST" = ok ]; then
    live="$GOT"
    for file in $(names org/rulesets); do
      name="$(awk '/^name:/ { sub(/^name:[[:space:]]*/, ""); gsub(/"/, ""); print; exit }' "${config}/org/rulesets/${file}.yaml")"
      id="$(awk -F'\t' -v n="$name" '$2 == n { print $1; exit }' <<<"$live")"
      if [ -n "$id" ]; then
        add github_organization_ruleset "$file" "$id"
      else
        echo "# no live ruleset named \"${name}\": ${file} will be created" >&2
      fi
    done
  else
    ERR="${ERR:-HTTP 404, needs organisation admin}"
    unreadable "organisation rulesets (the list)"
  fi

  # The organisation's settings always exist; the resource only reads and updates them. Its id is the organisation's id.
  if [ -f "${config}/org/settings.yaml" ]; then
    get "orgs/${org}" '.id'
    if [ "$ST" = ok ]; then
      add github_organization_settings 0 "$GOT"
    else
      unreadable "the organisation ${org}"
    fi
  fi

  # Custom repository roles: the root names each role after its file, and the import id is the live role's id, found by name.
  if [ -n "$(names org/repository-roles)" ]; then
    get "orgs/${org}/custom-repository-roles" '.custom_roles[] | "\(.id)\t\(.name)"'
    if [ "$ST" = ok ]; then
      live="$GOT"
      for file in $(names org/repository-roles); do
        id="$(awk -F'\t' -v n="$(lc "$file")" 'tolower($2) == n { print $1; exit }' <<<"$live")"
        if [ -n "$id" ]; then
          add github_organization_repository_role "$file" "$id"
        else
          echo "# no live repository role named \"${file}\": it will be created" >&2
        fi
      done
    else
      ERR="${ERR:-HTTP 404, needs organisation admin}"
      unreadable "custom repository roles (the list)"
    fi
  fi

  # The Actions policy, like the settings, always exists: both resources import by the organisation's name. The workflow
  # permissions are managed only when actions.yaml has a `workflow:` section.
  if [ -f "${config}/org/actions.yaml" ]; then
    get "orgs/${org}/actions/permissions" '.enabled_repositories'
    if [ "$ST" = ok ]; then
      add github_actions_organization_permissions 0 "$org"
    else
      ERR="${ERR:-HTTP 404, needs organisation admin}"
      unreadable "the Actions permissions of ${org}"
    fi
    if grep -qE '^workflow:' "${config}/org/actions.yaml"; then
      get "orgs/${org}/actions/permissions/workflow" '.default_workflow_permissions'
      if [ "$ST" = ok ]; then
        add github_actions_organization_workflow_permissions 0 "$org"
      else
        ERR="${ERR:-HTTP 404, needs organisation admin}"
        unreadable "the Actions workflow permissions of ${org}"
      fi
    fi
  fi
}

# ---- output ---------------------------------------------------------------------------------------------------------------

emit_map() { # type: the entries sorted by key, `=` aligned the way terraform fmt does
  if [ ! -s "$work/$1" ]; then
    printf '    %s = {}\n' "$1"
    return
  fi
  printf '    %s = {\n' "$1"
  LC_ALL=C sort -t "$(printf '\t')" -k1,1 "$work/$1" | awk -F'\t' '
    { gsub(/\\/, "\\\\", $1); gsub(/"/, "\\\"", $1); k[NR] = "\"" $1 "\""; v[NR] = $2; if (length(k[NR]) > m) m = length(k[NR]) }
    END { for (i = 1; i <= NR; i++) printf "      %s%*s = \"%s\"\n", k[i], m - length(k[i]), "", v[i] }'
  printf '    }\n'
}

emit_import() { # type, resource address, condition on k
  # A resource with count (the organisation's settings and Actions policy) is keyed "0" in the map and imported at index 0:
  # an import address takes no function call, so the index is written out.
  local index="each.key"
  case "$1" in
    github_organization_settings | github_actions_organization_permissions | github_actions_organization_workflow_permissions)
      index="0" ;;
  esac
  printf '\nimport {\n  for_each = { for k, id in local.adopt.%s : k => id if %s }\n  to       = %s.this[%s]\n  id       = each.value\n}\n' "$1" "$3" "$2" "$index"
}

emit_root() { # type, condition on k ... (pairs)
  local types=("$@") i
  cat <<'HEAD'
# Adoption (docs/operations/adopt-the-organisation.md): what already exists in the organisation, imported instead of created.
# Made by scripts/gen-imports.sh from the live organisation. Remove this file in the pull request after the first apply. Each
# block imports only keys the configuration defines.
HEAD
  if [ -s "$work/unreadable" ]; then
    printf '#\n# The inventory is incomplete: these could not be read, so they have no block.\n'
    cat "$work/unreadable"
  fi
  printf '\nlocals {\n  adopt = {\n'
  for ((i = 0; i < ${#types[@]}; i += 2)); do emit_map "${types[i]}"; done
  printf '  }\n}\n'
  for ((i = 0; i < ${#types[@]}; i += 2)); do emit_import "${types[i]}" "${types[i]}" "${types[i + 1]}"; done
}

case "$unit" in
  identity)
    identity
    if [ "$mode" = files ]; then
      people=(github_membership "contains(keys(${cfg}.members), k)" github_team_members "length(try(${cfg}.active_team_members[k], {})) > 0")
      [ "$team_sync" = false ] ||
        people+=(github_team_sync_group_mapping "${cfg}.team_sync && contains(keys(${cfg}.team_sync_groups), k)")
    else
      people=(github_emu_group_mapping "contains(keys(${cfg}.team_idp_groups), k)")
    fi
    emit_root \
      "${people[@]}" \
      github_team "contains(keys(${cfg}.teams), k)" \
      github_organization_role_team "contains(keys(${cfg}.team_org_roles), k)" \
      github_organization_role_user "contains(keys(${cfg}.user_org_roles), k)"
    ;;
  repos)
    repos
    emit_root \
      github_repository "contains(keys(${cfg}.repos), k)" \
      github_repository_collaborators "contains(keys(${cfg}.repos), k)" \
      github_repository_custom_property "contains(keys(${cfg}.repo_properties), k)" \
      github_repository_vulnerability_alerts "contains(${cfg}.dependabot_alerts, k)" \
      github_repository_dependabot_security_updates "contains(${cfg}.dependabot_security_updates, k)"
    ;;
  org)
    org_unit
    emit_root \
      github_organization_custom_properties "contains(keys(${cfg}.properties), k)" \
      github_organization_ruleset "contains(keys(${cfg}.rulesets), k)" \
      github_organization_repository_role "contains(keys(${cfg}.roles), k)" \
      github_organization_settings "${cfg}.settings != null" \
      github_actions_organization_permissions "${cfg}.actions != null" \
      github_actions_organization_workflow_permissions "try(${cfg}.actions.workflow, null) != null"
    ;;
  *)
    echo "unknown root: ${unit} (identity, repos or org)" >&2
    exit 2
    ;;
esac

# Exit 3: the output is a partial inventory, and whoever runs this must see that.
if [ -s "$work/unreadable" ]; then exit 3; fi
