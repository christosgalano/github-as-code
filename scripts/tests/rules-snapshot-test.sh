#!/usr/bin/env bash
# Tests scripts/rules-snapshot.sh against a stub `gh`, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/gh"

# The stub answers each path from a file under $tmp/gh named after the path with / and % as _ (missing: HTTP 404), applying
# --jq as gh does. A file ending in .error holds the error text the call prints instead. Every call's arguments are logged.
cat >"$tmp/bin/gh" <<STUB
#!/usr/bin/env bash
args=("\$@"); path=""; filter=""
for ((i = 0; i < \${#args[@]}; i++)); do
  case "\${args[i]}" in api | --paginate) ;; --jq) filter="\${args[i + 1]}"; i=\$((i + 1)) ;; *) path="\${args[i]}" ;; esac
done
echo "\$*" >>"$tmp/calls"
key="\$(printf '%s' "\${path%%\?*}" | tr '/%' '__')"
if [ -f "$tmp/gh/\$key.error" ]; then cat "$tmp/gh/\$key.error" >&2; exit 1; fi
[ -f "$tmp/gh/\$key" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
if [ -n "\$filter" ]; then jq -r "\$filter" "$tmp/gh/\$key"; else cat "$tmp/gh/\$key"; fi
STUB
chmod +x "$tmp/bin/gh"

key() { printf '%s' "$1" | tr '/%' '__'; }
put() { printf '%s\n' "$2" >"$tmp/gh/$(key "$1")"; }
puterr() { printf '%s\n' "$2" >"$tmp/gh/$(key "$1").error"; }
run() { PATH="$tmp/bin:$PATH" "$root/scripts/rules-snapshot.sh" example-org "$@"; }
status=0
check() { # name, expected, actual
  if [ "$2" != "$3" ]; then echo "rules-snapshot test failed: $1 (wanted '$2', got '$3')"; status=1; fi
}
writes() { grep -cE -- '(^| )(--method|-X|-f|-F|--input)( |$)' "$tmp/calls" || true; }

put repos/example-org/web '{"default_branch": "develop"}'
put repos/example-org/web/git/matching-refs/heads/release '[{"ref": "refs/heads/release/1.2.0"}, {"ref": "refs/heads/release/stage/1.3.0"}]'
put repos/example-org/web/git/matching-refs/heads/hotfix '[]'
put repos/example-org/web/git/matching-refs/heads/support '[{"ref": "refs/heads/support/2.x"}]'
put repos/example-org/web/rules/branches/develop '[{"type": "pull_request", "ruleset_source_type": "Organization", "ruleset_id": 1, "parameters": {"required_approving_review_count": 2}}, {"type": "pull_request", "ruleset_source_type": "Repository", "ruleset_id": 9, "parameters": {"required_approving_review_count": 2}}]'
put repos/example-org/web/rules/branches/release%2F1.2.0 '[{"type": "creation", "ruleset_source_type": "Organization", "ruleset_id": 3}]'
put repos/example-org/web/rules/branches/release%2Fstage%2F1.3.0 '[]'
put repos/example-org/web/rules/branches/support%2F2.x '[{"type": "deletion", "ruleset_source_type": "Organization", "ruleset_id": 4}]'
put repos/example-org/web/branches/develop/protection '{"required_pull_request_reviews": {"required_approving_review_count": 2}, "required_conversation_resolution": {"enabled": true}, "enforce_admins": {"enabled": false}, "restrictions": null}'
puterr repos/example-org/web/branches/release%2F1.2.0/protection 'gh: Branch not protected (HTTP 404)'
puterr repos/example-org/web/branches/release%2Fstage%2F1.3.0/protection 'gh: Resource not accessible by integration (HTTP 403)'
puterr repos/example-org/web/branches/support%2F2.x/protection 'gh: Branch not protected (HTTP 404)'

: >"$tmp/calls"
out="$(run web)"
check "the default branch first, then every release branch at any depth" "develop release/1.2.0 release/stage/1.3.0" "$(jq -r 'map(.branch) | join(" ")' <<<"$out")"
check "the default branch is marked" "true false false" "$(jq -r 'map(.default | tostring) | join(" ")' <<<"$out")"
check "each rule keeps the ruleset that gives it" "Organization:1 Repository:9" "$(jq -r '.[0].rules | map("\(.source):\(.ruleset_id)") | join(" ")' <<<"$out")"
check "classic protection is summarised" '{"approvals":2,"checks":null,"conversation_resolution":true,"enforce_admins":false,"push_restrictions":false}' "$(jq -c '.[0].classic' <<<"$out")"
check "no classic protection is null" "null" "$(jq -c '.[1].classic' <<<"$out")"
check "a classic protection the token cannot read says so" '"unreadable"' "$(jq -c '.[2].classic' <<<"$out")"
check "every call is a read" 0 "$(writes)"

# The prefixes are configurable.
out="$(BRANCH_PREFIXES="support" run web)"
check "BRANCH_PREFIXES names the branches besides the default" "develop support/2.x" "$(jq -r 'map(.branch) | join(" ")' <<<"$out")"
out="$(BRANCH_PREFIXES="" run web)"
check "an empty BRANCH_PREFIXES is the default branch only" "develop" "$(jq -r 'map(.branch) | join(" ")' <<<"$out")"
code=0; BRANCH_PREFIXES="release ../x" run web >/dev/null 2>&1 || code=$?
check "a prefix that is not a branch name is a usage error" "2" "$code"

# Several repositories, each with its default branch first.
put repos/example-org/api '{"default_branch": "main"}'
put repos/example-org/api/rules/branches/main '[]'
out="$(BRANCH_PREFIXES="" run web api)"
check "several repositories, sorted by name" "api/main web/develop" "$(jq -r 'map("\(.repo)/\(.branch)") | join(" ")' <<<"$out")"

rm "$tmp/gh/$(key repos/example-org/web/rules/branches/release%2Fstage%2F1.3.0)"
code=0; out="$(run web 2>/dev/null)" || code=$?
check "an unreadable branch fails closed" "2" "$code"
check "and prints nothing" "" "$out"

puterr repos/example-org/api/git/matching-refs/heads/release 'gh: Server Error (HTTP 500)'
code=0; out="$(run api 2>/dev/null)" || code=$?
check "a branch list that cannot be read fails closed" "2" "$code"
check "and prints nothing" "" "$out"

code=0; run missing >/dev/null 2>&1 || code=$?
check "an unreadable repository fails closed" "2" "$code"

code=0; run >/dev/null 2>&1 || code=$?
check "no repository is a usage error" "2" "$code"
code=0; run 'web site' >/dev/null 2>&1 || code=$?
check "a repository name that is not a name is a usage error" "2" "$code"

if [ "$status" -eq 0 ]; then echo "rules-snapshot: the default branch and every branch under the prefixes, with its rules' sources and classic protection, or nothing"; fi
exit "$status"
