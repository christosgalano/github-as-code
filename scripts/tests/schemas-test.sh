#!/usr/bin/env bash
# Tests the JSON Schemas in schemas/: the fixtures and templates pass (config/ is checked by the pre-commit hooks), and every file in
# schemas/tests/invalid/<schema>/ must fail with the error its first line (`# expect: ...`) names. Needs check-jsonschema.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
command -v check-jsonschema >/dev/null || { echo "check-jsonschema is not installed" >&2; exit 2; }
status=0

# The files pass the schema; the label says what failed.
passes() { # schema, label, files...
  local schema="$1" label="$2"
  shift 2
  check-jsonschema --schemafile "schemas/${schema}.schema.json" "$@" >/dev/null 2>&1 || { echo "schemas test failed: ${label} should pass ${schema}"; status=1; }
}

valid() { # directory, schema
  local files=("$1"/*.yaml)
  [ -e "${files[0]}" ] || return 0
  passes "$2" "$1" "${files[@]}"
}

for fixture in base plus-additions ignored-team invalid-member-direct-grant environments org-roles dependabot identity-provider team-sync; do
  f="terraform/tests/fixtures/${fixture}"
  valid "$f/members" member
  valid "$f/teams" team
  valid "$f/repos" repo
  valid "$f/externals" external
  valid "$f/apps" app
  valid "$f/ignored-teams" ignored-team
done
valid config/org/properties org-property
valid config/org/rulesets org-ruleset
valid config/org/repository-roles org-repository-role
valid terraform/org/tests/fixtures/roles-and-actions/org/repository-roles org-repository-role
valid terraform/repos/tests/fixtures/standard template-repository
check-jsonschema --schemafile schemas/organization.schema.json config/org/organization.yaml >/dev/null 2>&1 || { echo "schemas test failed: config/org/organization.yaml should pass organization"; status=1; }
passes organization "the team-sync fixture" terraform/tests/fixtures/team-sync/org/organization.yaml
passes org-settings "the settings fixture" terraform/org/tests/fixtures/settings/org/settings.yaml
passes org-actions "the actions fixture" terraform/org/tests/fixtures/roles-and-actions/org/actions.yaml
[ ! -f config/org/actions.yaml ] || passes org-actions config/org/actions.yaml config/org/actions.yaml
[ ! -f config/org/settings.yaml ] || passes org-settings config/org/settings.yaml config/org/settings.yaml
for kind in member team repo external app ignored-team; do
  passes "$kind" "config/templates/${kind}.yaml" "config/templates/${kind}.yaml"
done
for kind in org-property org-ruleset org-repository-role; do
  passes "$kind" "config/org/templates/${kind}.yaml" "config/org/templates/${kind}.yaml"
done
passes org-settings config/org/templates/settings.yaml config/org/templates/settings.yaml
passes org-actions config/org/templates/actions.yaml config/org/templates/actions.yaml
passes template-repository config/templates/template-repository.yaml config/templates/template-repository.yaml

# Each invalid file says, in its first line, the error it must produce: failing for another reason does not count.
for dir in schemas/tests/invalid/*/; do
  schema="$(basename "$dir")"
  for file in "$dir"*.yaml; do
    expect="$(sed -n 's/^# expect: //p' "$file" | head -1)"
    if [ -z "$expect" ]; then echo "schemas test failed: ${file} has no '# expect:' line"; status=1; continue; fi
    if out="$(check-jsonschema --schemafile "schemas/${schema}.schema.json" "$file" 2>&1)"; then
      echo "schemas test failed: ${file} should fail ${schema}"; status=1
    elif ! grep -qF -- "$expect" <<<"$out"; then
      echo "schemas test failed: ${file} failed, but not with: ${expect}"; status=1
    fi
  done
done

[ "$status" -eq 0 ] && echo "schemas: the valid files pass, and every invalid one fails for its stated reason"
exit "$status"
