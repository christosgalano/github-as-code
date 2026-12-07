#!/usr/bin/env bash
# Runs the policy over the real files in config/: each file against its own rules, then the access files together (with the
# custom properties the rulesets select by, and the organisation's Actions policy, config/org/actions.yaml, when it exists). The
# shape of each file (JSON Schema) is checked by the pre-commit hooks. Needs conftest. A directory with no files yet is skipped.
# Usage: scripts/check-config.sh [data-dir]   (data-dir holds legacy.yaml and ignores.yaml; default policy/data)
# The limits and word lists (limits.yaml, naming.yaml) come from policy/data unless data-dir has its own.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
data="${1:-policy/data}"
data_args=(--data "$data")
for f in limits naming; do
  [ -f "${data}/${f}.yaml" ] || data_args+=(--data "policy/data/${f}.yaml")
done
status=0
checked=0

single() { # directory, namespace
  [ -d "config/$1" ] && ls "config/$1"/*.yaml >/dev/null 2>&1 || return 0
  checked=1
  conftest test "config/$1" --policy policy "${data_args[@]}" --namespace "$2" || status=1
}

single repos github.repository
single teams github.team
single org/rulesets github.ruleset
single org/properties github.property

dirs=()
for d in members teams repos externals apps ignored-teams org/repository-roles org/rulesets org/properties; do
  if [ -d "config/$d" ] && ls "config/$d"/*.yaml >/dev/null 2>&1; then dirs+=("config/$d"); fi
done
# The Actions policy is one optional file: the control repository cannot run Actions where the organisation enables none.
[ ! -f config/org/actions.yaml ] || dirs+=(config/org/actions.yaml)
if [ "${#dirs[@]}" -gt 0 ]; then
  checked=1
  # The membership mode (files or identity-provider) changes which access rules apply.
  [ -f config/org/organization.yaml ] && dirs+=(config/org/organization.yaml)
  conftest test --combine "${dirs[@]}" --policy policy "${data_args[@]}" --namespace github.access || status=1
fi

[ "$checked" -eq 0 ] && echo "config/ has no entries yet, nothing to check"
exit "$status"
