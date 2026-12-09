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
# report says it was not planned instead of calling the check incomplete.
held() { IDENTITY=skipped IDENTITY_CHANGES="" IDENTITY_HELD=true REPOS="$1" REPOS_CHANGES="$2" "$root/scripts/drift-report.sh" "$3" "$4"; }
check "identity held back, nothing else changed" "<!-- drift: none -->" "$(held success false "$tmp/night1.json" "$tmp/same.json" | head -n 1)"
check "identity held back, repos with changes" "<!-- drift: found -->" "$(held success true "$tmp/night1.json" "$tmp/same.json" | head -n 1)"
check "identity held back, repos did not finish" "<!-- drift: incomplete -->" "$(held failure "" "$tmp/night1.json" "$tmp/same.json" | head -n 1)"
grep -q '^- `identity`: not planned: with `membership: identity-provider`' <<<"$(held success false "$tmp/night1.json" "$tmp/same.json")" ||
  { echo "drift-report test failed: the identity line when held back"; status=1; }
check "identity skipped without being held back is still incomplete" "<!-- drift: incomplete -->" \
  "$(IDENTITY=skipped IDENTITY_HELD=false REPOS=success REPOS_CHANGES=false "$root/scripts/drift-report.sh" "$tmp/night1.json" "$tmp/same.json" | head -n 1)"

out="$(IDENTITY=success IDENTITY_CHANGES=true REPOS=success REPOS_CHANGES=false RUN_URL=https://example.test/run "$root/scripts/drift-report.sh" "$tmp/night1.json" "$tmp/changed.json")"
grep -q '^### Drift (\[run\](https://example.test/run))$' <<<"$out" || { echo "drift-report test failed: the heading links the run"; status=1; }
grep -q '^- `identity`: \*\*changes pending\*\*' <<<"$out" || { echo "drift-report test failed: the identity line"; status=1; }
grep -q '^- `repos`: no drift\.$' <<<"$out" || { echo "drift-report test failed: the repos line"; status=1; }
grep -q '^| `a` | pull request' <<<"$out" && { echo "drift-report test failed: a wrong rule row"; status=1; }
grep -q '^| `a` | deletion | - |$' <<<"$out" || { echo "drift-report test failed: the rules table"; status=1; }

# DRIFT_JSON: the two sections of the hygiene report. A root with changes fails it; a plan that did not finish could not run; a
# root held back is neither; a branch rule change is a finding to look at; rules that could not be read are not read.
sections() { # identity result, identity changes, identity held, repos result, repos changes, previous, today: state and counts
  IDENTITY="$1" IDENTITY_CHANGES="$2" IDENTITY_HELD="$3" REPOS="$4" REPOS_CHANGES="$5" DRIFT_JSON="$tmp/sections.json" \
    "$root/scripts/drift-report.sh" "$6" "$7" >/dev/null
  jq -r '[.sections[] | "\(.id)=\(.state)/\(.checked)/\(.count // 0)"] | join(" ")' "$tmp/sections.json"
}
check "sections: nothing changed" "drift=clean/2/0 rules=clean/1/0" "$(sections success false false success false "$tmp/night1.json" "$tmp/same.json")"
check "sections: a root with changes" "drift=findings/2/1 rules=clean/1/0" "$(sections success false false success true "$tmp/night1.json" "$tmp/same.json")"
check "sections: it fails the report, naming the root" '{"fails":true,"why":"drift in `repos`"}' "$(jq -c '.sections[0] | {fails, why}' "$tmp/sections.json")"
check "sections: both roots are named" '"drift in `identity` and `repos`"' \
  "$(sections success true false success true "$tmp/night1.json" "$tmp/same.json" >/dev/null; jq -c '.sections[0].why' "$tmp/sections.json")"
check "sections: a plan that did not finish could not run" "drift=failed/1/0 rules=clean/1/0" \
  "$(sections failure "" false success false "$tmp/night1.json" "$tmp/same.json")"
check "sections: a root held back is not counted" "drift=clean/1/0 rules=clean/1/0" "$(sections skipped "" true success false "$tmp/night1.json" "$tmp/same.json")"
check "sections: a branch rule changed" "drift=clean/2/0 rules=findings/1/1" "$(sections success false false success false "$tmp/night1.json" "$tmp/changed.json")"
grep -qF '| `a` | deletion | - |' <<<"$(jq -r '.sections[1].body' "$tmp/sections.json")" || { echo "drift-report test failed: the rules body"; status=1; }
check "sections: today's rules unreadable" "drift=clean/2/0 rules=unreadable/0/0" "$(sections success false false success false "$tmp/night1.json" "$tmp/none.json")"
check "sections: the first night is clean, and says so" "drift=clean/2/0 rules=clean/1/0" "$(sections success false false success false "$tmp/missing.json" "$tmp/same.json")"
grep -qF 'No earlier run to compare with' <<<"$(jq -r '.sections[1].body' "$tmp/sections.json")" || { echo "drift-report test failed: the first night's body"; status=1; }

# Reviewed mode: a run on main waits for approval on <root>-apply (PENDING_ROOTS, from scripts/pending-approval.sh). Its root's
# changes are what that apply will make: a finding to look at, not drift that fails the report. Another root's changes still fail.
pending() { # pending roots, identity changes, repos changes
  PENDING_ROOTS="$1" IDENTITY=success IDENTITY_CHANGES="$2" REPOS=success REPOS_CHANGES="$3" DRIFT_JSON="$tmp/sections.json" \
    "$root/scripts/drift-report.sh" "$tmp/night1.json" "$tmp/same.json"
}
out="$(pending repos false true)"
check "changes waiting for approval are found" "<!-- drift: found -->" "$(head -n 1 <<<"$out")"
grep -q '^- `repos`: \*\*changes pending approval\*\*: a run on `main` waits for approval on `repos-apply`' <<<"$out" ||
  { echo "drift-report test failed: the pending-approval line"; status=1; }
check "sections: changes waiting for approval need a look, not a failure" '{"state":"findings","count":1,"fails":false,"why":""}' \
  "$(jq -c '.sections[0] | {state, count, fails, why}' "$tmp/sections.json")"
pending $'identity\nrepos' true true >/dev/null
check "sections: several roots waiting, one per line" '{"fails":false,"count":2}' "$(jq -c '.sections[0] | {fails, count}' "$tmp/sections.json")"
pending repos true true >/dev/null
check "sections: another root's changes still fail, naming only it" '{"fails":true,"count":2,"why":"drift in `identity`"}' \
  "$(jq -c '.sections[0] | {fails, count, why}' "$tmp/sections.json")"
pending repos false false >/dev/null
check "sections: a root waiting with no changes is clean" '"clean"' "$(jq -c '.sections[0].state' "$tmp/sections.json")"

# scripts/pending-approval.sh, against a stub gh: the roots whose apply waits, from the waiting push runs on the branch only.
mkdir -p "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
path="$2"; filter="$4"
case "$path" in
  */workflows/terraform.yml/runs*status=waiting*)
    [ -n "${FAIL_RUNS:-}" ] && { echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1; }
    echo '{"workflow_runs": [{"id": 7, "event": "push"}, {"id": 8, "event": "pull_request"}, {"id": 9, "event": "push"}]}' | jq -r "$filter" ;;
  */runs/7/pending_deployments) echo '[{"environment": {"name": "repos-apply"}}]' | jq -r "$filter" ;;
  */runs/8/pending_deployments) echo '[{"environment": {"name": "identity-apply"}}]' | jq -r "$filter" ;;
  */runs/9/pending_deployments) echo '[{"environment": {"name": "repos-apply"}}, {"environment": {"name": "other"}}]' | jq -r "$filter" ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"
check "pending-approval: the roots waiting, once each, not from a pull request" "repos" \
  "$(PATH="$tmp/bin:$PATH" "$root/scripts/pending-approval.sh" example-org/example-repo main)"
code=0
FAIL_RUNS=1 PATH="$tmp/bin:$PATH" "$root/scripts/pending-approval.sh" example-org/example-repo main >/dev/null 2>&1 || code=$?
check "pending-approval: runs that cannot be read fail" "1" "$code"

if [ "$status" -eq 0 ]; then echo "drift-report: none, found or incomplete, with the plans and the rules; a root held back is not planned; the sections for the hygiene report"; fi
exit "$status"
