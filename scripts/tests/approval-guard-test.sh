#!/usr/bin/env bash
# Tests scripts/approval-guard.py against a stub `gh` and a stub synced-commit.sh, so nothing talks to GitHub: an approver who
# took part in any commit since the root was last in sync is refused (author, committer, co-author, the pull request's author, an
# assignee of a bot's pull request), whatever attempt approved; anyone else passes; a missing approval or a failed read refuses.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

# main: aaa (in sync) <- bbb (bob's pull request #1) <- ccc (carol's #2, co-authored by dave) <- ddd (dependabot's #3, assigned to
# frank). Each squash is committed by web-flow. The run approves what $tmp/approvals holds.
cat >"$tmp/data.json" <<'JSON'
{
 "repos/o/r/compare/aaa...ddd?per_page=100": {"status": "ahead", "commits": [
   {"sha": "b1", "author": {"login": "bob", "id": 2}, "committer": {"login": "gina", "id": 7}, "commit": {"message": "wip"}},
   {"sha": "bbb", "author": {"login": "bob", "id": 2}, "committer": {"login": "web-flow", "id": 19864447}, "commit": {"message": "one"}},
   {"sha": "ccc", "author": {"login": "carol", "id": 3}, "committer": {"login": "web-flow", "id": 19864447},
    "commit": {"message": "two\n\nCo-authored-by: Dave <4+dave@users.noreply.github.com>\nCo-authored-by: Pat <pat@example.com>"}},
   {"sha": "ddd", "author": {"login": "dependabot[bot]", "id": 9, "type": "Bot"}, "committer": {"login": "web-flow", "id": 19864447},
    "commit": {"message": "three"}}]},
 "repos/o/r/compare/zzz...ddd?per_page=100": {"status": "diverged", "commits": []},
 "repos/o/r/commits/ddd": {"sha": "ddd", "author": {"login": "dependabot[bot]", "id": 9, "type": "Bot"},
   "committer": {"login": "web-flow", "id": 19864447}, "commit": {"message": "three"}},
 "repos/o/r/commits/b1/pulls?per_page=100": [],
 "repos/o/r/commits/bbb/pulls?per_page=100": [{"number": 1, "merged_at": "x", "merge_commit_sha": "bbb", "user": {"login": "bob", "id": 2},
   "base": {"ref": "main", "repo": {"full_name": "O/R"}}}],
 "repos/o/r/commits/ccc/pulls?per_page=100": [{"number": 2, "merged_at": "x", "merge_commit_sha": "ccc", "user": {"login": "carol", "id": 3},
   "base": {"ref": "main", "repo": {"full_name": "o/r"}}},
   {"number": 7, "merged_at": "x", "merge_commit_sha": "other", "user": {"login": "zed", "id": 26}, "base": {"ref": "main", "repo": {"full_name": "o/r"}}}],
 "repos/o/r/commits/ddd/pulls?per_page=100": [{"number": 3, "merged_at": "x", "merge_commit_sha": "ddd",
   "user": {"login": "dependabot[bot]", "id": 9, "type": "Bot"}, "assignees": [{"login": "frank", "id": 6}],
   "base": {"ref": "main", "repo": {"full_name": "o/r"}}}],
 "repos/o/r/pulls/1/commits?per_page=100": [{"sha": "b1", "author": {"login": "bob", "id": 2}, "committer": {"login": "gina", "id": 7},
   "commit": {"message": "wip"}}],
 "repos/o/r/pulls/2/commits?per_page=100": [{"sha": "c1", "author": null, "committer": null,
   "commit": {"message": "c", "author": {"email": "carol@laptop.local"}, "committer": {"email": "carol@laptop.local"}}}],
 "repos/o/r/pulls/3/commits?per_page=100": [{"sha": "d1", "author": {"login": "dependabot[bot]", "id": 9, "type": "Bot"},
   "committer": {"login": "web-flow", "id": 19864447}, "commit": {"message": "bump"}}]
}
JSON

cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
path = args[-1]
with open(os.environ["CALLS"], "a") as f:
    f.write(path + "\n")
if os.environ.get("FAIL") and os.environ["FAIL"] in path:
    print("gh: Resource not accessible by integration (HTTP 403)", file=sys.stderr); sys.exit(1)
data = json.load(open(os.environ["DATA"]))
if path == "repos/o/r/actions/runs/42/approvals":
    out = json.load(open(os.environ["APPROVALS"]))
elif path in data:
    out = data[path]
else:
    print(f"gh: Not Found (HTTP 404) {path}", file=sys.stderr); sys.exit(1)
print(json.dumps([out] if "--slurp" in args else out))
STUB
printf '#!/usr/bin/env bash\ncat "%s/synced"\n' "$tmp" >"$tmp/bin/synced"
chmod +x "$tmp/bin/gh" "$tmp/bin/synced"

status=0
check() { # name, wanted, got
  if [ "$2" != "$3" ]; then echo "approval-guard test failed: $1 (wanted '$2', got '$3')"; status=1; fi
}
approve() { # login:id[:state[:environment]]... -> $tmp/approvals
  local list="[]" a login id state env
  for a in "$@"; do
    IFS=: read -r login id state env <<<"$a"
    list="$(jq -c --arg l "$login" --argjson i "$id" --arg s "${state:-approved}" --arg e "${env:-repos-apply}" \
      '. + [{state: $s, user: {login: $l, id: $i}, environments: [{name: $e}]}]' <<<"$list")"
  done
  echo "$list" >"$tmp/approvals"
}
guard() { # runs the guard for repos-apply at ddd; prints the exit code, the output in $tmp/out
  local code=0
  : >"$tmp/calls"
  CALLS="$tmp/calls" DATA="$tmp/data.json" APPROVALS="$tmp/approvals" SYNCED_COMMIT="$tmp/bin/synced" PATH="$tmp/bin:$PATH" \
    "$root/scripts/approval-guard.py" o/r 42 ddd repos-apply repos >"$tmp/out" 2>&1 || code=$?
  echo "$code"
}
said() { grep -c -F -- "$1" "$tmp/out" || true; }

echo aaa >"$tmp/synced"

approve erin:5
check "an approver who took part in nothing passes" "0" "$(guard)"
check "naming the commits and pull requests checked" "1" \
  "$(said 'ok: repos-apply was approved by erin, who took part in none of the 4 commit(s) since aaa (#1, #2, #3)')"
check "a pull request merged as another commit is not counted" "0" "$(said '#7')"
check "a pull request's own commit on main (a merge commit) came through it" "0" "$(said 'commit b1 reached main without a pull request')"
check "an email linked to no account is a notice" "1" "$(said 'the author of commit c1 of pull request #2 uses an email linked to no GitHub account')"
check "so is a trailer that is not a noreply address" "1" "$(said 'a Co-authored-by trailer of commit ccc of main uses an address that is not a GitHub noreply address')"

approve bob:2
check "the author of a change still waiting since the last sync is refused" "1" "$(guard)"
check "saying what they did" "1" "$(said 'bob approved repos-apply and took part in a change it deploys (authored commit b1 of main; authored commit b1 of pull request #1; authored commit bbb of main)')"

approve gina:7
check "a committer of the pull request's commits is refused" "1" "$(guard)"
approve dave:4
check "a co-author is refused, by the id in the noreply address" "1" "$(guard)"
approve frank:6
check "an assignee of a pull request a bot opened is refused" "1" "$(guard)"
approve carol:99
check "accounts are compared by id, not login: a different account named carol passes" "0" "$(guard)"

approve erin:5 bob:2
check "every approval of the run counts, so a later attempt cannot clear an earlier one" "1" "$(guard)"
approve bob:2:rejected erin:5
check "a rejection is not an approval" "0" "$(guard)"
approve bob:2::org-apply erin:5
check "an approval of another environment does not count" "0" "$(guard)"

approve
check "no approval recorded: refused" "1" "$(guard)"
check "saying so" "1" "$(said 'No approval of repos-apply is recorded for this run')"
approve bob:2:rejected
check "only rejections: refused" "1" "$(guard)"

: >"$tmp/synced"
approve bob:2
check "with no commit in sync, only this run's commit is checked" "0" "$(guard)"
check "with a notice" "1" "$(said 'notice: no earlier run of main left repos in sync: only ddd is checked')"
approve frank:6
check "and its pull request still counts" "1" "$(guard)"

echo zzz >"$tmp/synced"
approve bob:2
check "a sync commit that is not behind this one checks only this run's commit" "0" "$(guard)"
check "with a notice" "1" "$(said 'zzz, which is not behind ddd')"

echo aaa >"$tmp/synced"
approve erin:5
code=0
FAIL=pulls/2/commits
export FAIL
check "a read GitHub refuses fails closed" "2" "$(guard)"
check "saying which" "1" "$(said 'Who approved repos-apply could not be checked: GET repos/o/r/pulls/2/commits')"
unset FAIL

code=0
TF_APPLY_MODE=on-merge CALLS="$tmp/calls" "$root/scripts/approval-guard.py" o/r 42 ddd repos-apply repos >"$tmp/out" || code=$?
check "on-merge mode checks nothing" "0 1" "$code $(said 'Apply mode is on-merge')"
code=0
TF_APPLY_MODE=sometimes "$root/scripts/approval-guard.py" o/r 42 ddd repos-apply repos >"$tmp/out" || code=$?
check "an unknown mode is bad input" "2" "$code"
code=0
"$root/scripts/approval-guard.py" o/r 42 ddd repos-apply nope >/dev/null 2>&1 || code=$?
check "an unknown root is bad input" "2" "$code"

[ "$status" -eq 0 ] && echo "approval-guard: whoever took part in a change since the last sync cannot approve its deployment"
exit "$status"
