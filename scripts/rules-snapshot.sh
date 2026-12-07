#!/usr/bin/env bash
# Prints, as one JSON array, what protects every branch a branch rule change reaches in the named repositories: the default
# branch and every branch whose name starts with one of the prefixes (release and hotfix unless BRANCH_PREFIXES says
# otherwise), at any depth (release/1.2.0 and release/stage/1.3.0 alike). For each branch: the rules GitHub applies, with the
# ruleset that gives each (so a move from a repository ruleset to an organisation one shows), and its classic protection. Take it
# before a branch rule change and again after the apply, and compare the two:
#
#   scripts/rules-snapshot.sh <org> <repository> > before.json
#   ... the change is applied ...
#   scripts/rules-snapshot.sh <org> <repository> > after.json
#   diff <(jq -S . before.json) <(jq -S . after.json)
#
# The drift report (effective-rules.sh) reads default branches only and compares with the day before, so it is not this evidence.
#
# Each entry is {repo, branch, default, classic, rules: [{type, source, ruleset_id, parameters}]}, the default branch of each
# repository first. classic is null when the branch has no classic protection, "unreadable" when the token cannot read it (it
# needs repository administration read), or the parts of it that a ruleset could replace. Reads only (GET), with the token gh
# finds. Any read of a repository, its branches or their rules that fails exits 2 and prints nothing: a partial snapshot would
# hide a branch.
#
# Usage: scripts/rules-snapshot.sh <org> <repository>...
#   BRANCH_PREFIXES: the branch name prefixes to include besides the default branch, separated by spaces
#                    (default "release hotfix"; empty for the default branch only).
# Needs: gh, jq.
set -euo pipefail

usage="usage: scripts/rules-snapshot.sh <org> <repository>... (BRANCH_PREFIXES=\"release hotfix\")"
[ "$#" -ge 2 ] || { echo "$usage" >&2; exit 2; }
org="$1"
shift
read -r -a prefixes <<<"${BRANCH_PREFIXES-release hotfix}"

# The values go into API paths, so they must look like what GitHub allows.
for v in "$org" "$@"; do
  [[ "$v" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "rules-snapshot: not a valid organisation or repository name: ${v}" >&2; exit 2; }
done
for p in "${prefixes[@]+"${prefixes[@]}"}"; do
  [[ "$p" =~ ^[A-Za-z0-9._-][A-Za-z0-9._/-]*$ && "$p" != *..* ]] || { echo "rules-snapshot: not a valid branch prefix: ${p}" >&2; exit 2; }
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "rules-snapshot: $1" >&2; exit 2; }

n=0
for repo in "$@"; do
  default="$(gh api "repos/${org}/${repo}" --jq .default_branch 2>"$tmp/err")" ||
    fail "${repo} could not be read: $(head -c 300 "$tmp/err")"
  printf '%s\n' "$default" >"$tmp/branches"
  for prefix in "${prefixes[@]+"${prefixes[@]}"}"; do
    # Every branch whose name starts with the prefix. A prefix with no branch answers an empty list; an error is a failure.
    gh api --paginate "repos/${org}/${repo}/git/matching-refs/heads/${prefix}" --jq '.[].ref | sub("^refs/heads/"; "")' \
      >>"$tmp/branches" 2>"$tmp/err" || fail "the ${prefix} branches of ${repo} could not be listed: $(head -c 300 "$tmp/err")"
  done
  sort -u "$tmp/branches" -o "$tmp/branches"

  while IFS= read -r branch; do
    [ -n "$branch" ] || continue
    n=$((n + 1))
    encoded="$(jq -rn --arg b "$branch" '$b | @uri')"
    gh api --paginate "repos/${org}/${repo}/rules/branches/${encoded}?per_page=100" >"$tmp/raw" 2>"$tmp/err" ||
      fail "the rules of ${repo} (${branch}) could not be read: $(head -c 300 "$tmp/err")"
    if gh api "repos/${org}/${repo}/branches/${encoded}/protection" >"$tmp/classic" 2>"$tmp/err"; then
      classic="$(jq -c '{approvals: (.required_pull_request_reviews.required_approving_review_count // null),
        checks: (.required_status_checks.contexts // null), conversation_resolution: (.required_conversation_resolution.enabled // false),
        enforce_admins: (.enforce_admins.enabled // false), push_restrictions: (.restrictions != null)}' "$tmp/classic")" ||
        fail "the classic protection of ${repo} (${branch}) is not the JSON expected"
    elif grep -q 'Branch not protected' "$tmp/err"; then
      classic=null
    else
      classic='"unreadable"'
    fi
    # --paginate prints one array per page.
    jq -s -c --arg repo "$repo" --arg branch "$branch" --argjson default "$([ "$branch" = "$default" ] && echo true || echo false)" \
      --argjson classic "$classic" \
      '{repo: $repo, branch: $branch, default: $default, classic: $classic,
        rules: (add // [] | map({type, source: .ruleset_source_type, ruleset_id, parameters: (.parameters // {})}) | unique)}' \
      "$tmp/raw" >"$tmp/$n.json" || fail "the rules of ${repo} (${branch}) are not the JSON expected"
  done <"$tmp/branches"
done

if [ "$n" -eq 0 ]; then echo '[]'; else
  out="$(jq -s -c 'sort_by(.repo, (.default | not), .branch)' "$tmp"/[0-9]*.json)" || fail "the snapshot could not be put together"
  printf '%s\n' "$out"
fi
