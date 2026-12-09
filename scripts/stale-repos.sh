#!/usr/bin/env bash
# Prints, as Markdown, the organisation's repositories that are not archived and have had no push in the given number of days:
# when they were last pushed, their owner team (from config/repos), and, when the token can read repository contents, who made the
# last commit on the default branch and whether that person is still a member. The pipeline's read-only App cannot read contents,
# so the hygiene report has the push dates and owner teams only; an Owner who runs this with their own sign-in gets all of it.
# With --json it prints one JSON object instead, {days, total, stale: [{name, pushed_at, team}]} oldest first, and reads no member
# and no commit: scripts/hygiene-live.py runs it so in the nightly drift job, for the stale repositories of the hygiene issue.
# Reads only (GET). It never archives anything.
#
# Usage: scripts/stale-repos.sh [--json] <org> <days> [<config/repos directory>]
# Needs: gh (authenticated, or GH_TOKEN or GITHUB_TOKEN set), jq. Environment: NOW (seconds since the epoch, for tests; default
# now).
#
# Fails closed (exit 2, nothing on stdout) when the repository or member list cannot be read: a short list would read as
# "nothing is stale". A repository whose last commit cannot be read is shown as unknown, not dropped; once the token is refused
# (403), the rest are not asked. A repository never pushed counts from its creation.
set -euo pipefail

usage="usage: scripts/stale-repos.sh [--json] <org> <days> [<config/repos directory>]"
json=false
if [ "${1:-}" = --json ]; then json=true; shift; fi
org="${1:?$usage}"
days="${2:?$usage}"
config="${3:-config/repos}"
[[ "$days" =~ ^[0-9]+$ ]] || { echo "stale-repos: days must be a whole number" >&2; exit 2; }
now="${NOW:-$(date -u +%s)}"
cutoff="$(( now - days * 86400 ))"

if ! repos="$(gh api --paginate "orgs/${org}/repos?type=all&per_page=100" \
  --jq ".[] | select(.archived | not) | (.pushed_at // .created_at) as \$at | [.name, \$at, ((\$at | fromdateiso8601) < ${cutoff})] | @tsv" 2>&1)"; then
  echo "stale-repos: could not read the repositories of ${org}: ${repos}" >&2
  exit 2
fi
if [ -z "$repos" ]; then
  echo "stale-repos: the repository list of ${org} is empty: the token cannot see them" >&2
  exit 2
fi
owner_of() { # repository name: its owner team from its file, or empty
  awk '/^team:/ {print $2; exit}' "${config}/${1}.yaml" 2>/dev/null || true
}
if [ "$json" = true ]; then
  awk -F'\t' '$3 == "true"' <<<"$repos" | sort -t$'\t' -k2,2 | while IFS=$'\t' read -r name pushed _; do
    jq -cn --arg name "$name" --arg pushed "$pushed" --arg team "$(owner_of "$name")" \
      '{name: $name, pushed_at: $pushed, team: (if $team == "" then null else $team end)}'
  done | jq -cs --argjson days "$days" --argjson total "$(grep -c . <<<"$repos")" '{days: $days, total: $total, stale: .}'
  exit 0
fi
if ! members="$(gh api --paginate "orgs/${org}/members" --jq '.[].login' 2>&1)"; then
  echo "stale-repos: could not read the members of ${org}: ${members}" >&2
  exit 2
fi
members=" $(tr '[:upper:]' '[:lower:]' <<<"$members" | tr '\n' ' ') "

total="$(grep -c . <<<"$repos")"
stale="$(awk -F'\t' '$3 == "true"' <<<"$repos" | sort -t$'\t' -k2,2)"
count="$(grep -c . <<<"$stale" || true)"
read_on="$(date -u -r "$now" +%Y-%m-%d 2>/dev/null || date -u -d "@$now" +%Y-%m-%d)"

echo "## Stale repositories"
echo
echo "${count} of ${total} repositories that are not archived have had no push in ${days} days (read ${read_on})."
echo "Ask the owner team to archive each one or say why it stays: docs/operations/daily-check.md#stale-repositories."
[ "$count" -gt 0 ] || exit 0
echo
echo "| Repository | Last push | Owner team | Last commit | Committer still a member |"
echo "| --- | --- | --- | --- | --- |"
contents=readable
while IFS=$'\t' read -r name pushed _; do
  team="$(owner_of "$name")"
  [ -n "$team" ] || team="no file"
  if [ "$contents" != readable ]; then
    commit="not readable with this token"; member="-"
  elif last="$(gh api "repos/${org}/${name}/commits?per_page=1" \
      --jq '.[0] | [(.author.login // .commit.author.name // "unknown"), .commit.author.date[:10], (.author.login // "")] | @tsv' 2>&1)"; then
    IFS=$'\t' read -r who when login <<<"$last"
    if [ -z "$login" ]; then member="unknown (no GitHub account)"
    elif [[ "$members" == *" $(tr '[:upper:]' '[:lower:]' <<<"$login") "* ]]; then member="yes"
    else member="no"; fi
    commit="${who} ${when}"
  elif [[ "$last" == *"(HTTP 409)"* ]]; then
    commit="empty repository"; member="-"
  elif [[ "$last" == *"(HTTP 403)"* ]]; then
    commit="not readable with this token"; member="-"; contents=refused
  else
    commit="unknown (could not read)"; member="-"
  fi
  echo "| ${name} | ${pushed:0:10} | ${team} | ${commit} | ${member} |"
done <<<"$stale"
