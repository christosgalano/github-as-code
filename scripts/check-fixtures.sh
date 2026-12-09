#!/usr/bin/env bash
# Runs the cross-file access policy over the fixtures the Terraform tests share (terraform/tests/fixtures), changing nothing.
#   - base, plus-additions, ignored-team, environments, org-roles, dependabot, merge, team-sync and external-review-overdue (it only warns) must pass
#   - every fixture in expected.txt must fail on its rule, and on no other rule
# The policy judges review dates against today and refuses a date more than a year ahead, so a fixed valid date would go stale. A
# fixture writes 2099-12-31 for "a valid date"; each run checks a copy with that replaced by a date 90 days from today.
# The policy also needs the control repository (limits.control_repository in policy/data/limits.yaml) to exist and run Actions.
# A fixture that has no file for it gets a copy with one, with its own owner team and member; a fixture that has one (the
# control repository's own case) keeps that file. Fixtures also receive a ruleset with the configured control checks.
# A fixture with a policy-data/ directory (its own owners.yaml, for example) runs with those files in place of policy/data's.
# Usage: scripts/check-fixtures.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
fixtures="terraform/tests/fixtures"
status=0
valid_date="$(date -u -v+90d +%F 2>/dev/null || date -u -d '+90 days' +%F)"
limits="$(conftest parse policy/data/limits.yaml)"
control="$(jq -r '.limits.control_repository // empty' <<<"$limits")"
[ -n "$control" ] || { echo "limits.control_repository is not set in policy/data/limits.yaml" >&2; exit 2; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

add_control_repository() { # fixture copy
  local ruleset="$1/org/rulesets/zz-control-required-checks.yaml"
  mkdir -p "$1/org/rulesets"
  jq --arg repository "$control" '.limits | {
    name: "Fixture control checks", enforcement: "active", target: "branch",
    repositories: {names: [$repository]},
    rules: {required_status_checks: {checks: [(.control_checks // [])[] | {context: ., integration_id: 15368}]}}
  }' <<<"$limits" > "$ruleset"
  [ ! -f "$1/repos/${control}.yaml" ] || return 0
  mkdir -p "$1/repos" "$1/teams" "$1/members"
  printf 'name: %s\nteam: zz-control\nvisibility: private\nactions: true\naccess:\n  zz-control: push\n' "$control" >"$1/repos/${control}.yaml"
  printf 'slug: zz-control\nname: ZZ Control\n' >"$1/teams/zz-control.yaml"
  printf 'login: zz-control-member\nid: 9999\nrole: member\nemail: zz@example.com\ntype: employee\ncompany: Example Co\nteams:\n  zz-control: member\n' \
    >"$1/members/zz-control-member.yaml"
}

run() {
  local json copy data="policy/data"
  copy="${work}/$(basename "$1")"
  rm -rf "$copy" "${copy}.data"
  cp -R "$1" "$copy"
  if [ -d "${copy}/policy-data" ]; then
    data="${copy}.data"
    cp -R policy/data "$data"
    cp "${copy}/policy-data/"*.yaml "$data/"
    rm -rf "${copy}/policy-data"
  fi
  find "$copy" -name '*.yaml' -exec perl -pi -e "s/2099-12-31/${valid_date}/g" {} +
  add_control_repository "$copy"
  json="$(conftest test --combine "$copy" --policy policy --data "$data" --namespace github.access --output json --no-color || true)"
  if ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$json"; then
    echo "conftest did not produce a report for $1" >&2
    exit 2
  fi
  printf '%s\n' "$json"
}

for dir in base plus-additions ignored-team environments org-roles dependabot merge team-sync external-review-overdue; do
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
  elif grep -qv "^${rule}:" <<<"$failures"; then
    echo "expected ${dir} to fail on ${rule} only, but:"; echo "  ${failures//$'\n'/$'\n'  }"; status=1
  fi
done <"${fixtures}/expected.txt"

[ "$status" -eq 0 ] && echo "fixtures: valid sets pass, every invalid set fails on its own rule"
exit "$status"
