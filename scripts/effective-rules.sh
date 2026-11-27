#!/usr/bin/env bash
# Prints, as one JSON array, the rules GitHub applies to the default branch of every active repository of the organisation,
# whichever ruleset gives them (organisation or repository): [{repo, branch, rules: [{type, parameters}]}], sorted by repository,
# each distinct rule once. It reads the effect of the rulesets, not the rulesets: an organisation ruleset needs organisation
# administration to read, the effect only metadata. So the drift report compares two days of it (scripts/rules-diff.py).
# Reads only (GET), with the token gh finds (GH_TOKEN or GITHUB_TOKEN: the read-only App's, metadata read on every repository).
# Any read error exits 2 and prints nothing: a partial list would show every unread repository's rules as removed.
#
# Usage: scripts/effective-rules.sh <org>
set -euo pipefail

org="${1:?usage: effective-rules.sh <org>}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

if ! gh api --paginate "orgs/${org}/repos?per_page=100&type=all" \
  --jq '.[] | select(.archived | not) | [.name, .default_branch] | @tsv' >"$tmp/repos" 2>"$tmp/err"; then
  echo "effective-rules: the repositories of ${org} could not be listed: $(head -c 300 "$tmp/err")" >&2
  exit 2
fi
[ -s "$tmp/repos" ] || { echo "effective-rules: ${org} lists no active repository" >&2; exit 2; }

n=0
while IFS=$'\t' read -r repo branch; do
  [ -n "$repo" ] || continue
  n=$((n + 1))
  encoded="$(jq -rn --arg b "$branch" '$b | @uri')"
  if ! gh api --paginate "repos/${org}/${repo}/rules/branches/${encoded}?per_page=100" >"$tmp/raw" 2>"$tmp/err"; then
    echo "effective-rules: the rules of ${repo} (${branch}) could not be read: $(head -c 300 "$tmp/err")" >&2
    exit 2
  fi
  # --paginate prints one array per page.
  jq -s -c --arg repo "$repo" --arg branch "$branch" \
    '{repo: $repo, branch: $branch, rules: (add // [] | map({type, parameters: (.parameters // {})}) | unique)}' \
    "$tmp/raw" >"$tmp/$n.json"
done <"$tmp/repos"

jq -s -c 'sort_by(.repo)' "$tmp"/[0-9]*.json
