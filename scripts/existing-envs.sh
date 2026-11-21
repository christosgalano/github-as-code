#!/usr/bin/env bash
# Prints, as a compact JSON list on one line, the environments the repository files declare that already exist on GitHub, as
# "<repository>/<environment>" keys: the repository lowercased (like the repos root's keys), the environment as the file spells it.
# The repos plan reads it as `live_environments` and imports those environments instead of creating them. Reads only (GET).
#
# With --policies it prints instead a compact JSON object, again on one line: "<repository>/<environment>/<pattern>" (the repos
# root's environment_branches keys) to the import id "<repository>:<environment>:<policy id>" of the deployment branch policy that
# exists live, for each branch pattern a file declares on an environment that exists live (a ":" in the environment name is written
# "??", as the provider's importer reads it). The repos plan reads it as `live_deployment_policies`. This script is the one place
# that discovers what exists: the repos root imports environments and their policies from its two outputs, and
# scripts/gen-imports.sh leaves both alone, because two import blocks for one address are an error.
#
# Usage: TF_VAR_live_environments="$(scripts/existing-envs.sh <org> [config-dir])"   (config-dir defaults to config)
#        TF_VAR_live_deployment_policies="$(scripts/existing-envs.sh --policies <org> [config-dir])"
# Needs: gh (authenticated, or GITHUB_TOKEN set), jq, conftest. Each config file is decoded by `conftest parse`, so any YAML spelling
# of a name (quoted, escaped, a flow mapping) reads as the repos root reads it.
#
# Fails closed (exit 2, nothing on stdout) on a file it cannot read or decode, and on anything but a 200: a plan that wrongly believes an environment is absent would
# try to create it. A 404 on a repository whose file has an `id` fails too (it existed when the file was made); a 404 on one
# without an id is a repository that does not exist yet, so none of its environments exist. A dropped connection or a 5xx is
# tried again (three times, EXISTING_ENVS_RETRY_SLEEP seconds apart) first. With --policies the same holds for the list of an
# existing environment's policies: a 404 there fails too.
set -euo pipefail

usage="usage: scripts/existing-envs.sh [--policies] <org> [config-dir]"
mode=envs
if [ "${1:-}" = "--policies" ]; then
  mode=policies
  shift
fi
org="${1:?$usage}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."
config="${2:-config}"

# A repository file as YAML reads it, decoded by conftest (as scripts/check-change.py reads config/), into DOC: one mapping whose
# `environments`, if set, maps each name to null or a mapping whose `branches`, if set, is a list of strings. Anything else, or a
# file conftest cannot parse, is an error, not a skipped name: a missed environment would be planned as new, and GitHub's create
# overwrites the live one.
read_file() { # file
  local out
  if ! out="$(conftest parse "$1" 2>&1)"; then
    echo "could not read ${1}: ${out}" >&2
    exit 2
  fi
  if ! out="$(jq -c '
      if type != "object" then error("the file is not one mapping")
      elif (.environments // {} | type) != "object" then error("environments is not a mapping")
      else (.environments // {} | to_entries[]
        | if (.key | test("[\\t\\n\\r]")) then error("an environment name holds a tab or a line break")
          elif (.value // {} | type) != "object" then error("environment \(.key) is not a mapping")
          elif ((.value // {}).branches // [] | type != "array" or any(.[]; type != "string" or test("[\\t\\n\\r]")))
            then error("the branches of environment \(.key) are not a list of names")
          else empty end), .
      end' <<<"$out" 2>&1)"; then
    echo "could not read ${1}: ${out}" >&2
    exit 2
  fi
  DOC="$out"
}

# The deployment branch policies of an existing environment, as "<id><TAB><pattern>" lines in PROLIVE; exit 2 on anything but a 200.
read_policies() { # repository environment
  local out="" attempt ok=""
  for attempt in 1 2 3; do
    if out="$(gh api --paginate "repos/${org}/${1}/environments/$(jq -rn --arg v "$2" '$v | @uri')/deployment-branch-policies" \
      --jq '.branch_policies[] | select((.type // "branch") == "branch") | "\(.id)\t\(.name)"' 2>&1)"; then
      ok=yes
      break
    fi
    [ "$attempt" -lt 3 ] && sleep "${EXISTING_ENVS_RETRY_SLEEP:-2}"
  done
  if [ -z "$ok" ]; then
    echo "could not read the deployment policies of ${org}/${1} environment ${2}: ${out}" >&2
    exit 2
  fi
  PROLIVE="$out"
}

keys=""
pairs=""
PROLIVE=""
if [ -d "${config}/repos" ]; then
  for file in "${config}"/repos/*.yaml; do
    [ -e "$file" ] || continue
    read_file "$file"
    declared="$(jq -r '.environments // {} | keys_unsorted[]' <<<"$DOC")"
    [ -n "$declared" ] || continue
    name="$(basename "$file" .yaml)"

    out="" ok=""
    for attempt in 1 2 3; do
      if out="$(gh api --paginate "repos/${org}/${name}/environments" --jq '.environments[].name' 2>&1)"; then
        ok=yes
        break
      elif grep -q "HTTP 404" <<<"$out"; then
        ok=absent
        break
      fi
      [ "$attempt" -lt 3 ] && sleep "${EXISTING_ENVS_RETRY_SLEEP:-2}"
    done
    case "$ok" in
      yes) ;;
      absent)
        if jq -e '.id != null' <<<"$DOC" >/dev/null; then
          echo "could not read the environments of ${org}/${name}: 404, but its file has an id (gone, renamed, or not visible to this token)" >&2
          exit 2
        fi
        continue
        ;;
      *)
        echo "could not read the environments of ${org}/${name}: ${out}" >&2
        exit 2
        ;;
    esac

    # GitHub treats environment names as case-insensitive; the key keeps the file's spelling.
    live="$(tr '[:upper:]' '[:lower:]' <<<"$out")"
    lname="$(tr '[:upper:]' '[:lower:]' <<<"$name")"
    while IFS= read -r env; do
      if grep -qxF -- "$(tr '[:upper:]' '[:lower:]' <<<"$env")" <<<"$live"; then
        keys+="${lname}/${env}"$'\n'
        if [ "$mode" = policies ]; then
          branches="$(jq -r --arg e "$env" '(.environments[$e] // {}).branches // [] | .[]' <<<"$DOC")"
          [ -n "$branches" ] || continue
          read_policies "$name" "$env"
          while IFS= read -r pattern; do
            pid="$(awk -F'\t' -v n="$pattern" '$2 == n { print $1; exit }' <<<"$PROLIVE")"
            if [ -n "$pid" ]; then pairs+="${lname}/${env}/${pattern}"$'\t'"${name}:${env//:/??}:${pid}"$'\n'; fi
          done <<<"$branches"
        fi
      fi
    done <<<"$declared"
  done
fi

if [ "$mode" = policies ]; then
  printf '%s' "$pairs" | LC_ALL=C sort -t "$(printf '\t')" -k1,1 | jq -R 'select(length > 0) | split("\t") | {(.[0]): .[1]}' | jq -sc 'add // {}'
else
  printf '%s' "$keys" | LC_ALL=C sort | jq -R . | jq -sc 'map(select(length > 0))'
fi
