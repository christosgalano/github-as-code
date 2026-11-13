# Repository access

Flows: [new repository](../../operations/new-repository.md), [team access to a repository](../../operations/team-access-to-repository.md).

A repository's file, `config/repos/<name>.yaml`, is the whole list of who reaches it: the teams under `access:` and the externals
whose files name it. Anything else found live is removed on the next apply, except the teams in `ignored-teams/` (organisation
roles).

## What each permission allows

| Permission | Can | Cannot |
| --- | --- | --- |
| `pull` | read and clone, open issues and pull requests | push |
| `triage` | plus manage issues and pull requests (labels, assign, close) | push |
| `push` | plus push branches, run workflows on them, merge when rulesets allow | change settings, see secrets in the UI |
| `maintain` | plus some settings: topics, wiki, merge options, Pages | environments, secrets, webhooks, deploy keys, collaborators, rulesets, visibility, delete |
| `admin` | everything on the repository, including the `secret_scanning` property, deleting and transferring it | - |

`push` is more than code: a pushed branch can run a workflow, and a workflow can read the repository's Actions secrets. Secrets
that matter are in environments with required reviewers, and the organisation rulesets keep the default branch behind a review.

## The standard access of a repository

| Team | Permission |
| --- | --- |
| `devops` | `admin`, on every repository |
| the owner team (`team:` in the file) | `push` |
| the owner domain's `-leads` team, when it exists | `maintain` |
| other teams that work on it | `pull`, `triage` or `push`, by role ([teams](teams.md)) |

`admin` stays with one team, so an owner team cannot switch off the secret scan, change visibility, add collaborators by hand or
delete the repository. The policy enforces it: the owner team is in `access:` (`repository-has-an-owner-team-it-grants`), and
`admin` for any team but `devops` needs an `exception` with a reason and an end date in the file.

`devops` holds `admin` through a line in each repository's file, not through the `all_repo_admin` organisation role, so the grant
is visible where the repository is declared and can differ for one repository.

## Environments, secrets and webhooks

These need `admin`, which the owner team does not have. Environments, their protection rules and required reviewers are code in
this repository (`github_repository_environment` and its deployment branch policies): the owner team proposes the file, `devops`
reviews it. Secret values stay out of code: `devops` or a workflow sets them. A webhook is a request to `devops`. A team gets
`admin` on one repository only as an exception with a reason and an end date.

## Who approves

- `devops` approves every change (CODEOWNERS `*`), and each unit's apply waits for a `devops` approval that is not the author's.
- An Owner also approves a change to `policy/data/owners.yaml` ([organisation Owners](org-owners.md)).
- A grant on a repository starts from the owner team's request: the pull request links it (a ticket, or a comment from the
  team's lead).
