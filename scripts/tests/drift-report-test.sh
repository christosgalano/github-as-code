#!/usr/bin/env bash
# Tests scripts/drift-report.sh: the marker the daily check reads, for each case.
# shellcheck disable=SC2016 # the backticks in the expected lines are Markdown, not commands
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

status=0
check() { # name, expected, actual
  if [ "$2" != "$3" ]; then echo "drift-report test failed: $1 (wanted '$2', got '$3')"; status=1; fi
}
# marker <identity result> <identity changes> <repos result> <repos changes> <previous> <today>
marker() {
  IDENTITY="$1" IDENTITY_CHANGES="$2" REPOS="$3" REPOS_CHANGES="$4" "$root/scripts/drift-report.sh" "$5" "$6" | head -n 1
}

echo '[{"repo": "a", "branch": "main", "rules": [{"type": "deletion", "parameters": {}}]}]' >"$tmp/night1.json"
cp "$tmp/night1.json" "$tmp/same.json"
echo '[{"repo": "a", "branch": "main", "rules": []}]' >"$tmp/changed.json"

check "nothing changed" "<!-- drift: none -->" "$(marker success false success false "$tmp/night1.json" "$tmp/same.json")"
check "a plan with changes" "<!-- drift: found -->" "$(marker success false success true "$tmp/night1.json" "$tmp/same.json")"
check "a branch rule removed" "<!-- drift: found -->" "$(marker success false success false "$tmp/night1.json" "$tmp/changed.json")"
check "the first night has nothing to compare" "<!-- drift: none -->" "$(marker success false success false "$tmp/missing.json" "$tmp/same.json")"
check "a plan that did not finish" "<!-- drift: incomplete -->" "$(marker failure "" success true "$tmp/night1.json" "$tmp/same.json")"
check "a plan that did not run" "<!-- drift: incomplete -->" "$(marker success false "" "" "$tmp/night1.json" "$tmp/same.json")"
check "today's rules unreadable" "<!-- drift: incomplete -->" "$(marker success false success false "$tmp/night1.json" "$tmp/none.json")"
echo 'not json' >"$tmp/broken.json"
check "a broken file" "<!-- drift: incomplete -->" "$(marker success false success false "$tmp/broken.json" "$tmp/same.json" 2>/dev/null)"

# With membership: identity-provider a drift run holds identity back (scripts/changed-roots.sh): its plan job is skipped, and the
# report says it was not checked instead of calling the check incomplete.
held() { IDENTITY=skipped IDENTITY_CHANGES="" IDENTITY_HELD=true REPOS="$1" REPOS_CHANGES="$2" "$root/scripts/drift-report.sh" "$3" "$4"; }
check "identity held back, nothing else changed" "<!-- drift: none -->" "$(held success false "$tmp/night1.json" "$tmp/same.json" | head -n 1)"
check "identity held back, repos with changes" "<!-- drift: found -->" "$(held success true "$tmp/night1.json" "$tmp/same.json" | head -n 1)"
check "identity held back, repos did not finish" "<!-- drift: incomplete -->" "$(held failure "" "$tmp/night1.json" "$tmp/same.json" | head -n 1)"
grep -q '^- `identity`: not checked: with `membership: identity-provider`' <<<"$(held success false "$tmp/night1.json" "$tmp/same.json")" ||
  { echo "drift-report test failed: the identity line when held back"; status=1; }
check "identity skipped without being held back is still incomplete" "<!-- drift: incomplete -->" \
  "$(IDENTITY=skipped IDENTITY_HELD=false REPOS=success REPOS_CHANGES=false "$root/scripts/drift-report.sh" "$tmp/night1.json" "$tmp/same.json" | head -n 1)"

out="$(IDENTITY=success IDENTITY_CHANGES=true REPOS=success REPOS_CHANGES=false RUN_URL=https://example.test/run "$root/scripts/drift-report.sh" "$tmp/night1.json" "$tmp/changed.json")"
grep -q '^### Drift (\[run\](https://example.test/run))$' <<<"$out" || { echo "drift-report test failed: the heading links the run"; status=1; }
grep -q '^- `identity`: \*\*the plan has changes\*\*' <<<"$out" || { echo "drift-report test failed: the identity line"; status=1; }
grep -q '^- `repos`: no change\.$' <<<"$out" || { echo "drift-report test failed: the repos line"; status=1; }
grep -q '^| `a` | pull request' <<<"$out" && { echo "drift-report test failed: a wrong rule row"; status=1; }
grep -q '^| `a` | deletion | - |$' <<<"$out" || { echo "drift-report test failed: the rules table"; status=1; }

if [ "$status" -eq 0 ]; then echo "drift-report: none, found or incomplete, with the plans and the rules; a root held back is not checked"; fi
exit "$status"
