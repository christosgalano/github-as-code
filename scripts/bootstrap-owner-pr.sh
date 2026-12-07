#!/usr/bin/env bash
# Sets a new repository's owner team in its CODEOWNERS, through a pull request. The file is the first of .github/CODEOWNERS,
# CODEOWNERS and docs/CODEOWNERS on the default branch, the order in which GitHub looks for it. The template's CODEOWNERS has a
# commented placeholder line; this puts the owner team on a new branch and opens a pull request into the default branch. The App never pushes
# to the protected branch, and a person from the owner team reviews and merges it. The default branch and the file are read from
# the repository, so the template stays the single source.
#
# It is the one script here that writes to GitHub (a branch, a commit, a pull request), and it runs in the repos apply job only,
# after the repository exists. It is safe to run again: it changes nothing when the owner line is already set or an open pull
# request comes from the branch `set-owner-team`, and says which. When an earlier run stopped partway and left the branch, it
# finishes what is missing: the commit, if the branch still has the placeholder, then the pull request.
#
# It needs a template repository: with no config/template-repository.yaml a new repository starts empty, has no CODEOWNERS, and the
# script does nothing (exit 0), saying so. TEMPLATE_FILE names another file to look for.
#
# Usage: scripts/bootstrap-owner-pr.sh <org> <repo> <owner-team> [signoff]
#   signoff is "Name <email>": added to the commit as a Signed-off-by trailer (the repository may require it).
# Needs: gh (authenticated with a token that can write contents and pull requests, or GITHUB_TOKEN set), jq, base64.
#
# Exit 0: done, or nothing to do. Exit 1: an API error, or the file has no placeholder and no owner line; the message says what had
# been done before it stopped. Exit 2: usage.
set -euo pipefail

usage="usage: scripts/bootstrap-owner-pr.sh <org> <repo> <owner-team> [signoff]"
org="${1:?$usage}"
repo="${2:?$usage}"
team="${3:?$usage}"
signoff="${4:-}"

# The values go into API paths and a regular expression, so they must look like what GitHub allows.
for v in "$org" "$repo" "$team"; do
  if [[ ! "$v" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "not a valid organisation, repository or team name: ${v}" >&2
    exit 2
  fi
done

template_file="${TEMPLATE_FILE:-config/template-repository.yaml}"
if [ ! -f "$template_file" ]; then
  echo "no template repository (${template_file}): ${org}/${repo} has no CODEOWNERS from a template, so no owner pull request. Nothing to do."
  exit 0
fi

# GitHub reads the first CODEOWNERS it finds in .github/, the root, then docs/; the script uses the same order.
candidates=(".github/CODEOWNERS" "CODEOWNERS" "docs/CODEOWNERS")
file=""
branch="set-owner-team"
placeholder="# * @${org}/<owner-team>"
owner_line="* @${org}/${team}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
done_so_far=()

fail() { # message
  echo "error: $1" >&2
  if [ "${#done_so_far[@]}" -gt 0 ]; then
    echo "done before the error: ${done_so_far[*]}" >&2
  else
    echo "done before the error: nothing" >&2
  fi
  exit 1
}

# api <what> <gh api arguments>: the answer in OUT; any failure stops the script. Not for a call where a 404 is an answer.
OUT=""
api() {
  local what="$1"
  shift
  OUT="$(gh api "$@" 2>&1)" || fail "${what}: ${OUT}"
}

# probe <what> <gh api arguments>: like api, but a 404 is an answer, not a failure. ST is ok or absent.
ST=""
probe() {
  local what="$1"
  shift
  if OUT="$(gh api "$@" 2>&1)"; then
    ST=ok
  elif grep -q "HTTP 404" <<<"$OUT"; then
    ST=absent
  else
    fail "${what}: ${OUT}"
  fi
}

api "read the default branch of ${org}/${repo}" "repos/${org}/${repo}" --jq .default_branch
base="$OUT"
[ -n "$base" ] || fail "${org}/${repo} has no default branch (an empty repository?)"
enc_base="$(jq -rn --arg v "$base" '$v | @uri')"

for candidate in "${candidates[@]}"; do
  probe "read ${candidate} on ${base}" "repos/${org}/${repo}/contents/${candidate}?ref=${enc_base}" \
    --jq '.sha + " " + (.content | gsub("\n"; ""))'
  if [ "$ST" = ok ]; then
    file="$candidate"
    break
  fi
done
[ -n "$file" ] || fail "${org}/${repo} has no CODEOWNERS (.github/, root or docs/) on ${base}"
sha="${OUT%% *}"
printf '%s' "${OUT#* }" | base64 --decode >"$work/CODEOWNERS" || fail "${file} could not be decoded"

# An uncommented catch-all line is an owner already: this team's, or one a person chose. Never fight it.
if grep -qE '^\*[[:space:]]' "$work/CODEOWNERS"; then
  echo "owner already set in ${org}/${repo}: $(grep -E '^\*[[:space:]]' "$work/CODEOWNERS" | head -1). Nothing to do."
  exit 0
fi

api "look for an open pull request from ${branch}" "repos/${org}/${repo}/pulls?state=open&head=${org}:${branch}" --jq 'length'
if [ "$OUT" != "0" ]; then
  echo "an open pull request from ${branch} already exists in ${org}/${repo}. Nothing to do."
  exit 0
fi

# The branch left by an earlier run that stopped partway: read its file, and finish from where that run stopped.
create_branch=yes
commit=yes
probe "look for the branch ${branch}" "repos/${org}/${repo}/branches/${branch}" --jq .name
if [ "$ST" = ok ]; then
  create_branch=no
  enc_branch="$(jq -rn --arg v "$branch" '$v | @uri')"
  probe "read ${file} on ${branch}" "repos/${org}/${repo}/contents/${file}?ref=${enc_branch}" \
    --jq '.sha + " " + (.content | gsub("\n"; ""))'
  [ "$ST" = ok ] || fail "the branch ${branch} in ${org}/${repo} has no ${file}; look at it, or delete the branch and run again"
  sha="${OUT%% *}"
  printf '%s' "${OUT#* }" | base64 --decode >"$work/CODEOWNERS" || fail "${file} on ${branch} could not be decoded"
  if grep -qxF -- "$owner_line" "$work/CODEOWNERS"; then
    commit=no
  elif ! grep -qF -- "$placeholder" "$work/CODEOWNERS"; then
    fail "the branch ${branch} in ${org}/${repo} has neither the owner line nor the placeholder; look at it, or delete the branch and run again"
  fi
  echo "branch ${branch} already exists in ${org}/${repo} from an earlier run; finishing it."
fi

if [ "$commit" = yes ] && ! grep -qF -- "$placeholder" "$work/CODEOWNERS"; then
  fail "${file} in ${org}/${repo} has no line \"${placeholder}\" to replace and no owner line"
fi

# A fixed-string replacement (the placeholder holds characters that are special in a pattern).
P="$placeholder" R="$owner_line" awk '
  { out = ""; rest = $0
    while ((i = index(rest, ENVIRON["P"])) > 0) { out = out substr(rest, 1, i - 1) ENVIRON["R"]; rest = substr(rest, i + length(ENVIRON["P"])) }
    print out rest }
' "$work/CODEOWNERS" >"$work/new"
content="$(base64 <"$work/new" | tr -d '\n')"

message="chore: set the owner team to ${team}"
if [ -n "$signoff" ]; then message+=$'\n\n'"Signed-off-by: ${signoff}"; fi
title="chore: set the owner team to ${team}"
body="Replaces the placeholder in ${file} with @${org}/${team}, so the team reviews every change. Review and merge it."

if [ "$create_branch" = yes ]; then
  api "read the head of ${base}" "repos/${org}/${repo}/branches/${enc_base}" --jq .commit.sha
  head_sha="$OUT"
  api "create the branch ${branch}" "repos/${org}/${repo}/git/refs" --method POST -f "ref=refs/heads/${branch}" -f "sha=${head_sha}"
  done_so_far+=("created branch ${branch} from ${base}")
fi

if [ "$commit" = yes ]; then
  api "commit ${file} to ${branch}" "repos/${org}/${repo}/contents/${file}" --method PUT \
    -f "message=${message}" -f "content=${content}" -f "branch=${branch}" -f "sha=${sha}"
  done_so_far+=("committed ${file} to ${branch}")
fi

api "open the pull request" "repos/${org}/${repo}/pulls" --method POST \
  -f "title=${title}" -f "head=${branch}" -f "base=${base}" -f "body=${body}" --jq .html_url
done_so_far+=("opened pull request ${OUT}")

echo "set the owner team of ${org}/${repo} to ${team}: ${done_so_far[*]}"
