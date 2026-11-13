#!/usr/bin/env bash
# Runs the cross-file access policy over the fixtures of terraform/access, changing nothing.
#   - base, plus-additions, ignored-team and identity-provider must pass
#   - every fixture in expected.txt must fail on its rule, and on no other rule
# The policy judges expiry against today and refuses a date more than a year ahead, so a fixed valid date would go stale. A
# fixture writes 2099-12-31 for "a valid date"; each run checks a copy with that replaced by a date 90 days from today.
# Usage: scripts/check-access-fixtures.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
fixtures="terraform/access/tests/fixtures"
status=0
valid_date="$(date -u -v+90d +%F 2>/dev/null || date -u -d '+90 days' +%F)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

run() {
  local json copy
  copy="${work}/$(basename "$1")"
  rm -rf "$copy"
  cp -R "$1" "$copy"
  find "$copy" -name '*.yaml' -exec perl -pi -e "s/2099-12-31/${valid_date}/g" {} +
  json="$(conftest test --combine "$copy" --policy policy --data policy/data --namespace github.access --output json --no-color || true)"
  if ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$json"; then
    echo "conftest did not produce a report for $1" >&2
    exit 2
  fi
  printf '%s\n' "$json"
}

for dir in base plus-additions ignored-team identity-provider; do
  failures="$(run "${fixtures}/${dir}" | jq -r '.[].failures // [] | .[].msg')"
  if [ -n "$failures" ]; then
    echo "expected ${dir} to pass, but:"; echo "  ${failures//$'\n'/$'\n'  }"; status=1
  fi
done

while read -r dir rule; do
  case "$dir" in '' | '#'*) continue ;; esac
  failures="$(run "${fixtures}/${dir}" | jq -r '.[].failures // [] | .[].msg')"
  if [ -z "$failures" ]; then
    echo "expected ${dir} to fail on ${rule}, but it passed"; status=1
  elif echo "$failures" | grep -qv "^${rule}:"; then
    echo "expected ${dir} to fail on ${rule} only, but:"; echo "  ${failures//$'\n'/$'\n'  }"; status=1
  fi
done <"${fixtures}/expected.txt"

[ "$status" -eq 0 ] && echo "access fixtures: valid sets pass, every invalid set fails on its own rule"
exit "$status"
