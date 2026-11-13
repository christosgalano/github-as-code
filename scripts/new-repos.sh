#!/usr/bin/env bash
# Prints, as a JSON array, the repositories that have a file in config/repos/ and do not exist on GitHub yet.
# These are the ones terraform/repo-create creates. Reads only (GET), changes nothing.
#
# A repository the token cannot see answers 404 too, so it would look new. People create about two repositories a week,
# so more than MAX_NEW (default 10) missing at once is taken as a token that cannot see the organisation, and stops.
#
# Usage: scripts/new-repos.sh <org> [config-dir]   (config-dir defaults to config; MAX_NEW=<n> raises the limit)
# Needs: gh (authenticated, or GITHUB_TOKEN set), jq.
set -euo pipefail

org="${1:?usage: scripts/new-repos.sh <org> [config-dir]}"
config="${2:-config}"

cd "$(dirname "${BASH_SOURCE[0]}")/.."

names=()
if [ -d "${config}/repos" ]; then
  for file in "${config}"/repos/*.yaml; do
    [ -e "$file" ] || continue
    names+=("$(basename "$file" .yaml)")
  done
fi

missing=()
for name in "${names[@]+"${names[@]}"}"; do
  # 200 means it exists; only a 404 means it is new. Anything else (auth, rate limit, network) must not
  # look like "new", or the apply would try to create a repository that is already there.
  if out="$(gh api "repos/${org}/${name}" --silent 2>&1)"; then
    continue
  elif grep -q "HTTP 404" <<<"$out"; then
    missing+=("$name")
  else
    echo "could not check ${org}/${name}: ${out}" >&2
    exit 2
  fi
done

max_new="${MAX_NEW:-10}"
if [ "${#missing[@]}" -gt "$max_new" ]; then
  echo "${#missing[@]} repositories look new, more than ${max_new}: the token probably cannot see the organisation's repositories. Check the App installation, or set MAX_NEW if this is real." >&2
  exit 2
fi

printf '%s\n' "${missing[@]+"${missing[@]}"}" | jq -R . | jq -sc 'map(select(length > 0))'
