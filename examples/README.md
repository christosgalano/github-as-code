# Examples

Made-up entries that show the shape of one repository file and one team file, and what the policy accepts or rejects. They
contain no real names. Everything in `valid/` must pass, every file in `invalid/` must fail, and the files in `legacy/` pass only
with the made-up legacy list in `data/`.

- `valid/repos/`, `invalid/repos/`: a file per repository, checked with the `github.repository` rules.
- `valid/teams/`, `invalid/teams/`: a file per team, checked with the `github.team` rules.
- `legacy/`, `data/`: entries with old-style names, and the made-up legacy list that exempts them.
- The cross-file cases (a full set of members, teams, repositories, externals and rulesets) are the fixtures in
  `terraform/tests/fixtures/`, which `scripts/check-fixtures.sh` runs through the `github.access` rules.
