#!/usr/bin/env bash
# Tests scripts/stale-repos.sh against a stub `gh` and made-up repository files, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/repos"
printf 'name: old-tool\nteam: example-leads\n' >"$tmp/repos/old-tool.yaml"
printf 'name: empty-one\nteam: example-developers\n' >"$tmp/repos/empty-one.yaml"

# The stub: `ok-org` has a fresh repository, an archived old one (never reported), an old one whose last committer left, an old
# one whose last committer is a member, an empty old one and an old one with no file. `deny-org` cannot list repositories,
# `nomembers-org` cannot list members, `none-org` lists no repositories. It applies the script's own --jq filter with jq.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
path="" filter=""
while [ $# -gt 0 ]; do
  case "$1" in
    api|--paginate) ;;
    --jq) filter="$2"; shift ;;
    *) path="$1" ;;
  esac
  shift
done
answer() { jq -r "$filter" <<<"$1"; }
case "$path" in
  "orgs/ok-org/repos?type=all&per_page=100") answer '[
    {"name":"fresh","archived":false,"pushed_at":"2026-12-01T00:00:00Z"},
    {"name":"archived-old","archived":true,"pushed_at":"2020-01-01T00:00:00Z"},
    {"name":"old-tool","archived":false,"pushed_at":"2024-05-01T00:00:00Z"},
    {"name":"kept-busy","archived":false,"pushed_at":"2026-01-01T00:00:00Z"},
    {"name":"empty-one","archived":false,"pushed_at":"2025-01-01T00:00:00Z"},
    {"name":"no-file","archived":false,"pushed_at":"2023-01-01T00:00:00Z"}]' ;;
  "orgs/nocontents-org/repos?type=all&per_page=100") answer '[
    {"name":"never-pushed","archived":false,"pushed_at":null,"created_at":"2024-01-01T00:00:00Z"},
    {"name":"new-empty","archived":false,"pushed_at":null,"created_at":"2026-12-01T00:00:00Z"},
    {"name":"also-old","archived":false,"pushed_at":"2024-02-01T00:00:00Z"}]' ;;
  repos/nocontents-org/*/commits*) echo "$path" >>"$CALLS"; echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1 ;;
  "orgs/ok-org/members"|"orgs/none-org/members"|"orgs/deny-org/members"|"orgs/nocontents-org/members") answer '[{"login":"Alice"}]' ;;
  "orgs/nomembers-org/repos?type=all&per_page=100") answer '[{"name":"x","archived":false,"pushed_at":"2020-01-01T00:00:00Z"}]' ;;
  "orgs/nomembers-org/members") echo "gh: Forbidden (HTTP 403)" >&2; exit 1 ;;
  "orgs/none-org/repos?type=all&per_page=100") answer '[]' ;;
  "orgs/deny-org/repos?type=all&per_page=100") echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1 ;;
  "repos/ok-org/old-tool/commits?per_page=1") answer '[{"author":{"login":"gone-person"},"commit":{"author":{"name":"G","date":"2024-04-30T10:00:00Z"}}}]' ;;
  "repos/ok-org/kept-busy/commits?per_page=1") answer '[{"author":{"login":"alice"},"commit":{"author":{"name":"A","date":"2025-12-31T10:00:00Z"}}}]' ;;
  "repos/ok-org/empty-one/commits?per_page=1") echo "gh: Git Repository is empty. (HTTP 409)" >&2; exit 1 ;;
  "repos/ok-org/no-file/commits?per_page=1") answer '[{"author":null,"commit":{"author":{"name":"Ubuntu","date":"2022-12-31T10:00:00Z"}}}]' ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

status=0
out="" code=0
run() { # org
  code=0
  out="$(CALLS="$tmp/calls" PATH="$tmp/bin:$PATH" NOW=1796601600 "$root/scripts/stale-repos.sh" "$1" 180 "$tmp/repos" 2>"$tmp/stderr")" || code=$?
}
check() { # name, wanted, got
  if [ "$2" != "$3" ]; then echo "stale-repos test failed: $1 (wanted $2, got $3)"; status=1; fi
}
has() { # name, text
  if ! grep -qF -- "$2" <<<"$out"; then echo "stale-repos test failed: $1 (missing: $2)"; status=1; fi
}
hasnt() { # name, text
  if grep -qF -- "$2" <<<"$out"; then echo "stale-repos test failed: $1 (found: $2)"; status=1; fi
}

# NOW is 2026-12-07: 180 days before is 2026-06-10.
run ok-org
check "exit 0" 0 "$code"
has "the count is of repositories not archived" "4 of 5 repositories that are not archived have had no push in 180 days"
has "the oldest comes first, with no file and a commit with no account" "| no-file | 2023-01-01 | no file | Ubuntu 2022-12-31 | unknown (no GitHub account) |"
has "a last committer who left is no member" "| old-tool | 2024-05-01 | example-leads | gone-person 2024-04-30 | no |"
has "a member is matched whatever the case" "| kept-busy | 2026-01-01 | no file | alice 2025-12-31 | yes |"
has "an empty repository is said to be empty" "| empty-one | 2025-01-01 | example-developers | empty repository | - |"
hasnt "a fresh repository is not listed" "| fresh |"
hasnt "an archived one is never listed" "archived-old"
check "the table is oldest first" "no-file old-tool empty-one kept-busy" \
  "$(grep -E '^\| [a-z-]+ \| 20' <<<"$out" | awk -F' [|] ' '{print $1}' | tr -d '| ' | tr '\n' ' ' | sed 's/ $//')"

: >"$tmp/calls"
run nocontents-org
check "a token that cannot read contents still gets the list" 0 "$code"
has "a repository never pushed counts from its creation" "| never-pushed | 2024-01-01 | no file | not readable with this token | - |"
hasnt "a new repository never pushed is not stale" "new-empty"
has "after the first refusal, the rest are not asked" "| also-old | 2024-02-01 | no file | not readable with this token | - |"
check "one commits read, not one per repository" 1 "$(grep -c . "$tmp/calls")"

run deny-org
check "a repository list that cannot be read fails closed" 2 "$code"
check "with nothing on stdout" "" "$out"

run nomembers-org
check "a member list that cannot be read fails closed" 2 "$code"

run none-org
check "an empty repository list fails closed" 2 "$code"

# --json, for the hygiene report: the same list, oldest first, with no member or commit read.
: >"$tmp/calls"
code=0
out="$(CALLS="$tmp/calls" PATH="$tmp/bin:$PATH" NOW=1796601600 "$root/scripts/stale-repos.sh" --json ok-org 180 "$tmp/repos")" || code=$?
check "--json: exit 0" 0 "$code"
check "--json: the stale ones, oldest first, with their owner team" \
  '{"days":180,"total":5,"stale":[{"name":"no-file","pushed_at":"2023-01-01T00:00:00Z","team":null},{"name":"old-tool","pushed_at":"2024-05-01T00:00:00Z","team":"example-leads"},{"name":"empty-one","pushed_at":"2025-01-01T00:00:00Z","team":"example-developers"},{"name":"kept-busy","pushed_at":"2026-01-01T00:00:00Z","team":null}]}' \
  "$(jq -c . <<<"$out")"
check "--json: no commit is read" 0 "$(grep -c . "$tmp/calls" || true)"
code=0
out="$(PATH="$tmp/bin:$PATH" "$root/scripts/stale-repos.sh" --json deny-org 180 "$tmp/repos" 2>/dev/null)" || code=$?
check "--json: a repository list that cannot be read fails closed" 2 "$code"
check "--json: with nothing on stdout" "" "$out"

code=0
PATH="$tmp/bin:$PATH" "$root/scripts/stale-repos.sh" ok-org soon "$tmp/repos" >/dev/null 2>&1 || code=$?
check "a threshold that is not a whole number of days is refused" 2 "$code"

[ "$status" -eq 0 ] && echo "stale-repos: old repositories are listed oldest first with owner and last committer; archived and fresh ones are not; a read error fails closed"
exit "$status"
