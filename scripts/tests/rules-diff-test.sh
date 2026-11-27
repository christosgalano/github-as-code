#!/usr/bin/env bash
# Tests scripts/rules-diff.py with small before and after files.
# shellcheck disable=SC2016 # the backticks in the expected rows are Markdown, not commands
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

status=0
check() { # name, expected, actual
  if [ "$2" != "$3" ]; then echo "rules-diff test failed: $1 (wanted '$2', got '$3')"; status=1; fi
}
diff_() { python3 "$root/scripts/rules-diff.py" "$tmp/before.json" "$tmp/after.json"; }

cat >"$tmp/before.json" <<'JSON'
[{"repo": "api", "branch": "main", "rules": [
   {"type": "deletion", "parameters": {}},
   {"type": "pull_request", "parameters": {"required_approving_review_count": 1, "require_code_owner_review": true}},
   {"type": "required_status_checks", "parameters": {"required_status_checks": [{"context": "Tests", "integration_id": 15368}]}}]},
 {"repo": "gone", "branch": "main", "rules": [{"type": "deletion", "parameters": {}}]},
 {"repo": "same", "branch": "main", "rules": [{"type": "deletion", "parameters": {}}]}]
JSON

cp "$tmp/before.json" "$tmp/after.json"
code=0; out="$(diff_)" || code=$?
check "no change exits 0" "0" "$code"
check "no change says so" "No change to the rules on any default branch (3 repositories)." "$(sed -n 3p <<<"$out")"

cat >"$tmp/after.json" <<'JSON'
[{"repo": "api", "branch": "main", "rules": [
   {"type": "pull_request", "parameters": {"require_code_owner_review": true, "required_approving_review_count": 2}},
   {"type": "deletion", "parameters": {}}]},
 {"repo": "new", "branch": "main", "rules": [{"type": "non_fast_forward", "parameters": {}}]},
 {"repo": "same", "branch": "main", "rules": [{"type": "deletion", "parameters": {}}]}]
JSON
code=0; out="$(diff_)" || code=$?
check "a change exits 1" "1" "$code"
check "the order of rules and keys does not count; the changed repositories do" "3 of 3 repositories changed since the last run." \
  "$(sed -n 3p <<<"$out" | cut -d. -f1)."
row() { grep -F "| \`$1\` |" <<<"$out"; }
check "a removed check and a changed approval count" \
  '| `api` | pull request: 1 approval(s), code owner review; required checks: Tests | pull request: 2 approval(s), code owner review |' "$(row api)"
check "a repository no longer listed" '| `gone` | no longer listed (archived, renamed or deleted) | - |' "$(row gone)"
check "a new repository" '| `new` | - | new repository: non_fast_forward |' "$(row new)"
check "an unchanged repository is not listed" "" "$(row same)"

echo '{"not": "a list"}' >"$tmp/after.json"
code=0; python3 "$root/scripts/rules-diff.py" "$tmp/before.json" "$tmp/after.json" >/dev/null 2>&1 || code=$?
check "a file that is not a list exits 2" "2" "$code"
code=0; python3 "$root/scripts/rules-diff.py" "$tmp/before.json" "$tmp/missing.json" >/dev/null 2>&1 || code=$?
check "a missing file exits 2" "2" "$code"

if [ "$status" -eq 0 ]; then echo "rules-diff: what changed, per repository"; fi
exit "$status"
