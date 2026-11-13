# scripts/

Small scripts the pipelines call.

| Script | What it does |
| --- | --- |
| `new-repos.sh <org> [config-dir]` | Read-only. Prints, as JSON, the repositories that have a file in `config/repos/` and do not exist on GitHub yet: the ones `terraform/repo-create` creates. A 404 means new; any other error stops it, so a failed check never looks like new. More than `MAX_NEW` (default 10) missing at once also stops it, because a token that cannot see a repository gets a 404 for it too.  |
| `gen-imports.sh <access\|org> <org> [config-dir]` | Read-only. Prints the `import` blocks that adopt what already exists (members, teams and their members, repository access and properties; organisation properties and rulesets), so a first apply updates in place and does not fail on a team that exists or duplicate a ruleset. Things that do not exist yet get no block and are created. For the adoption pull request only.  |
| `check-config.sh [data-dir]` | Runs the policy over the real files in `config/`: each file against its own rules, then all of them together. Skips a directory with no files. Takes `limits.yaml` from `policy/data` when `data-dir` has none. The shape (JSON Schema) is checked by pre-commit |
| `check-access-fixtures.sh` | Runs the cross-file access policy over `terraform/access/tests/fixtures`: the valid sets pass, and each invalid set fails on its own rule. A fixture's `2099-12-31` means "a valid date" and is replaced by one 90 days ahead, because the policy refuses an expiry further away than `policy/data/limits.yaml` allows. It runs with `--data policy/data`. |

`tests/` has a test for each script that calls GitHub (against a stub `gh`) and one for the JSON Schemas.
