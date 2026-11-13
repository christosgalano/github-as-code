#!/usr/bin/env bash
# Tests the JSON Schemas in schemas/: every file in the valid fixtures, in config/ and its templates must pass, and every file under
# schemas/tests/invalid/<schema>/ must fail with the error its first line (`# expect: ...`) names. Needs check-jsonschema.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
command -v check-jsonschema >/dev/null || { echo "check-jsonschema is not installed" >&2; exit 2; }
status=0

valid() { # directory, schema
  local files=("$1"/*.yaml)
  [ -e "${files[0]}" ] || return 0
  check-jsonschema --schemafile "schemas/$2.schema.json" "${files[@]}" >/dev/null 2>&1 || { echo "schemas test failed: $1 should pass $2"; status=1; }
}

for fixture in base plus-additions ignored-team; do
  f="terraform/access/tests/fixtures/${fixture}"
  valid "$f/members" member
  valid "$f/teams" team
  valid "$f/repos" repo
  valid "$f/externals" external
  valid "$f/ignored-teams" ignored-team
done
valid config/org/properties org-property
valid config/org/rulesets org-ruleset
check-jsonschema --schemafile schemas/organization.schema.json config/org/organization.yaml >/dev/null 2>&1 || { echo "schemas test failed: config/org/organization.yaml should pass organization"; status=1; }
for kind in member team repo external ignored-team; do
  check-jsonschema --schemafile "schemas/${kind}.schema.json" "config/templates/${kind}.yaml" >/dev/null 2>&1 || { echo "schemas test failed: config/templates/${kind}.yaml should pass ${kind}"; status=1; }
done
for kind in org-property org-ruleset; do
  check-jsonschema --schemafile "schemas/${kind}.schema.json" "config/org/templates/${kind}.yaml" >/dev/null 2>&1 || { echo "schemas test failed: config/org/templates/${kind}.yaml should pass ${kind}"; status=1; }
done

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
