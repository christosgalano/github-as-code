# Policy

[Rego](https://www.openpolicyagent.org/docs/policy-language) rules that [conftest](https://www.conftest.dev)
runs on the YAML files in `config/`.
They are the contract for naming and access: the pull request check runs them.

```text
policy/github/
  repository/   naming, team, and visibility rules for config/repos/<name>.yaml (one file)
  team/         naming rules for config/teams/<slug>.yaml (one file)
  access/       rules across the files of config/: teams exist, owner granted, externals expire, ignored teams
  ruleset/      rules for config/org/rulesets/<name>.yaml (one file)
  property/     rules for config/org/properties/<name>.yaml (one file)
policy/data/    legacy.yaml (names exempt from the naming rules), ignores.yaml (known debt for the cross-file rules); both only shrink
                naming.yaml (the team roles and repository workloads the naming rules use; a starting point to edit)
                owners.yaml (the logins that may be organisation Owners)
                limits.yaml (how far ahead an external's expiry may be); the access rules fail without it
```

`deny` blocks the pull request. `warn` is advice.

## Running the rules

```sh
opa test policy --coverage
regal lint policy

# the shape of the files, against the JSON Schemas
check-jsonschema --schemafile schemas/repo.schema.json config/repos/*.yaml

# one file at a time
conftest test config/repos --policy policy --namespace github.repository
conftest test config/teams --policy policy --namespace github.team
# across files: every file at once
conftest test --combine config/members config/teams config/repos config/externals config/ignored-teams --policy policy --namespace github.access --data policy/data
# with the legacy list
conftest test config/repos --policy policy --namespace github.repository --data policy/data
```

## Writing a rule

1. Add a `deny contains msg if { ... }` (or `warn`) rule with a METADATA title and description.
2. Add a test next to it with a passing and a failing case.
3. Update `docs/design/conventions/naming.md` if the rule is a naming rule.

Rules that look across files (a team that does not exist, an outside collaborator without an expiry) are in
`github/access/` and need `conftest --combine`, so the input is every file at once. Each message starts
with its rule id, and `terraform/access/tests/fixtures/expected.txt` says which fixture must fail on which rule. Unit tests mock the clock with `with time.now_ns as ...`.
