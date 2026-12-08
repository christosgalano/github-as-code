# Policy

[Rego](https://www.openpolicyagent.org/docs/policy-language) rules that [conftest](https://www.conftest.dev) runs on the YAML
files in `config/`. They judge what the JSON Schemas in `schemas/` cannot: other files, other fields, the clock. The shape of
each file is the schema's job, and a case for it goes in `schemas/tests/invalid/`. The pull request check runs both.
`scripts/check-change.py` compares a pull request with its base branch ([change checks](../docs/operations/checks.md#change-checks));
the policy judges one state.

```text
policy/github/
  repository/   naming, visibility and settings rules for config/repos/<name>.yaml (one file)
  team/         naming rules for config/teams/<slug>.yaml (one file)
  ruleset/      what goes with what in config/org/rulesets/<name>.yaml, and who may bypass (one file)
  property/     the fields of config/org/properties/<name>.yaml that depend on each other (one file)
  plan/         the plan gates, one package per root (identity/, repos/, org/): its saved plan, as `terraform show -json` writes it
                (not config/)
  access/       rules across the files of config/, one file per subject, and a test file for each rule file
                (fixtures_test.rego holds the shared test inputs):
                  inputs.rego        the files of config/ as collections, the constants and limits, the membership mode and shared helpers
                  ignores.rego       known debt: the ignore matching, `deny` and the `warn` for ignored and stale entries
                  structure.rego     unique and well-named files, and the limits being set
                  identity.rego      who a member is, who may be an Owner, and ids that belong to one file
                  teams.rego         team membership, leads and maintainers, identity provider groups and team synchronization, ignored teams, teams with an organisation role
                  grants.rego        a repository's grants to teams and to people (`users`), and the permissions they use
                  environments.rego  a repository's environments and their reviewers
                  externals.rego     reason, owner and limits for an external, and the owner who has left
                  repo_admin.rego    a team's admin on a repository, which is an exception
                  apps.rego          config/apps/
                  rulesets.rego      bypass teams, groups (rulesets that select by a custom property) and the control repository
                  security.rego      secret scanning a new private repository asks for, against the organisation's Secret Protection
                  dates.rego         end and review dates, and the warnings when they are near or past
policy/data/
  owners.yaml   the logins that may be organisation Owners
  maintainers.yaml  named and reviewed non-Owner maintainer exceptions, by team
  limits.yaml   how far ahead a review date may be, the days before an end date that warn, the control repository and the checks
                it requires; the access rules fail without it
  naming.yaml   the team roles and repository workloads the naming rules use; a starting point to edit
  ignores.yaml  known debt for the cross-file rules, each entry the whole message
  legacy.yaml   repository and team names exempt from the naming rules
```

`deny` blocks the pull request. `warn` is advice. `ignores.yaml` and `legacy.yaml` only shrink.

## Running the rules

```sh
opa test policy --coverage
regal lint policy
opa fmt --list policy

# one file at a time
conftest test config/repos --policy policy --namespace github.repository --data policy/data
conftest test config/teams --policy policy --namespace github.team --data policy/data
# across files: every file at once
conftest test --combine config/members config/teams config/repos config/externals config/ignored-teams config/apps \
  config/org/repository-roles config/org/rulesets config/org/properties config/org/actions.yaml --policy policy \
  --namespace github.access --data policy/data
# or all of it, as CI does
scripts/check-config.sh
```

## Writing a rule

1. Add a `deny contains msg if { ... }` or `warn contains msg if { ... }` rule with a METADATA title and description. In
   `github/access/` add `problem contains msg if { ... }` instead: `deny` is every problem that is not ignored.
2. Start the message with the rule id (`team-has-members: acme-web-qa`). An ignore is matched against the whole message.
3. Add a test next to it with a passing and a failing case. Unit tests mock the clock with `with time.now_ns as ...`. In a test
   that loops over cases, use `every`: `some` stops at the first case that passes.
4. Add a fixture and a line in `terraform/tests/fixtures/expected.txt` when the rule looks across files, so
   `scripts/check-fixtures.sh` shows it failing on its own rule.
5. Update `docs/design/conventions/naming.md` if the rule is a naming rule.

A missing field is undefined in Rego. Read it with `object.get(input, "x", null)` and compare. Do not name a helper `violation`
or `deny_*`: conftest treats those as failures.
