#!/usr/bin/env bash
# Tests scripts/effective-rules.sh against a stub `gh`, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/rules"

# The stub answers the repository list from $tmp/repos.json and each branch's rules from $tmp/rules/<repo>.json (missing: an
# error), applying --jq as gh does. A file named <repo>.pages holds two pages, printed one after the other as --paginate does.
cat >"$tmp/bin/gh" <<STUB
#!/usr/bin/env bash
args=("\$@"); path=""; filter=""
for ((i = 0; i < \${#args[@]}; i++)); do
  case "\${args[i]}" in api | --paginate) ;; --jq) filter="\${args[i + 1]}"; i=\$((i + 1)) ;; *) path="\${args[i]}" ;; esac
done
case "\$path" in
  orgs/*/repos*) [ -f "$tmp/repos.json" ] || { echo "HTTP 403" >&2; exit 1; }; jq -r "\$filter" "$tmp/repos.json" ;;
  repos/*/rules/branches/*)
    repo="\${path#repos/*/}"; repo="\${repo%%/*}"
    if [ -f "$tmp/rules/\$repo.pages" ]; then cat "$tmp/rules/\$repo.pages"
    elif [ -f "$tmp/rules/\$repo.json" ]; then cat "$tmp/rules/\$repo.json"
    else echo "HTTP 404: Not Found" >&2; exit 1; fi ;;
esac
STUB
chmod +x "$tmp/bin/gh"

run() { PATH="$tmp/bin:$PATH" "$root/scripts/effective-rules.sh" example-org; }
status=0
check() { # name, expected, actual
  if [ "$2" != "$3" ]; then echo "effective-rules test failed: $1 (wanted '$2', got '$3')"; status=1; fi
}

cat >"$tmp/repos.json" <<'JSON'
[{"name": "b-api", "default_branch": "main", "archived": false},
 {"name": "a-web", "default_branch": "release/v1", "archived": false},
 {"name": "old", "default_branch": "main", "archived": true}]
JSON
# a-web: the same rule from two rulesets (organisation and repository) counts once; ruleset ids and sources are dropped.
cat >"$tmp/rules/a-web.json" <<'JSON'
[{"type": "deletion", "ruleset_id": 1, "ruleset_source_type": "Organization"},
 {"type": "deletion", "ruleset_id": 2, "ruleset_source_type": "Repository"},
 {"type": "pull_request", "ruleset_id": 1, "parameters": {"required_approving_review_count": 1}}]
JSON
# b-api: two pages.
printf '%s\n%s\n' '[{"type": "non_fast_forward"}]' '[{"type": "required_status_checks", "parameters": {"required_status_checks": [{"context": "ci"}]}}]' \
  >"$tmp/rules/b-api.pages"

out="$(run)"
check "sorted by repository, archived ones left out" "a-web b-api" "$(jq -r 'map(.repo) | join(" ")' <<<"$out")"
check "the default branch is kept" "release/v1" "$(jq -r '.[0].branch' <<<"$out")"
check "a rule from two rulesets counts once" "2" "$(jq '.[0].rules | length' <<<"$out")"
check "no ruleset id or source" "type,parameters" "$(jq -r '[.[0].rules[] | keys_unsorted] | flatten | unique | sort_by(. != "type") | join(",")' <<<"$out")"
check "every page is read" "non_fast_forward,required_status_checks" "$(jq -r '.[1].rules | map(.type) | sort | join(",")' <<<"$out")"
check "a rule without parameters gets an empty object" "{}" "$(jq -c '.[1].rules[] | select(.type == "non_fast_forward") | .parameters' <<<"$out")"

rm "$tmp/rules/b-api.pages"
code=0; out="$(run 2>/dev/null)" || code=$?
check "an unreadable repository fails closed" "2" "$code"
check "and prints nothing" "" "$out"

rm "$tmp/repos.json"
code=0; run >/dev/null 2>&1 || code=$?
check "an unreadable repository list fails closed" "2" "$code"

if [ "$status" -eq 0 ]; then echo "effective-rules: each active repository's rules, once each, or nothing"; fi
exit "$status"
