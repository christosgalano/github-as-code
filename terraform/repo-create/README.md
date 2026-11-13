# terraform/repo-create/

Creates a repository once, without state, when a repository file is added to `config/repos/` and the repository does not
exist on GitHub yet. `scripts/new-repos.sh` lists those names and the pipeline passes them as `new_repos`. After the run the
state is thrown away and the repository is only referenced by name: `terraform/access` manages its access and properties. A
name that already exists fails, which is why only the missing ones are passed.

## What a new repository gets

- **An initial commit and nothing else.** It is created with `auto_init`, so the default branch exists. No files are copied in:
  what goes in the repository (code, workflows) is the owner team's first pull request.
- **The settings** in `variables.tf`, which a repository file overrides under `settings:` with an `exception`. They follow the
  organisation's usual settings: all three merge methods allowed, GitHub's own squash title and message, forking off, default branch
  `main`, issues on and wiki, projects and discussions off, delete branch on merge, auto-merge and update branch allowed,
  vulnerability alerts, secret scanning and push protection on, web commit sign-off required, and Actions on with selected actions
  (GitHub-owned and verified creators), so the organisation's required workflows can run.

Team access and the custom properties come from `terraform/access`, applied right after the creation. Branch protection and the
secret scan come from the organisation rulesets (`terraform/org`), which key on those properties.

## Checks

The policy checks the file. These Terraform rules stop a plan that got past it: a file exists for every new repository, the owner
team is set, `secret_scanning` is `true`, and every key under `settings:` is known.

## If an apply stops halfway

The next run sees that the repository exists and skips it; its settings can then be corrected in GitHub or by a new file change.
`terraform/access` applies the access either way.
