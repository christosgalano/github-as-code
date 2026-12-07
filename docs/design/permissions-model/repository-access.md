# Repository access

Flows: [new repository](../../operations/new-repository.md), [team access to a repository](../../operations/team-access-to-repository.md),
[archive a repository](../../operations/archive-a-repository.md).

A repository's file, `config/repos/<name>.yaml`, is the whole list of who reaches it: the teams under `access:` and the people under
`users:` (externals, and a member only as listed debt). Anything else found live is removed on the next apply, except the teams in
`ignored-teams/` (organisation roles).

## What each permission allows

| Permission | Can | Cannot |
| --- | --- | --- |
| `pull` | read and clone, open issues and pull requests | push |
| `triage` | plus manage issues and pull requests (labels, assign, close) | push |
| `push` | plus push branches, run workflows on them, merge when rulesets allow; set the repository's Actions secrets and variables | environments and their secrets, settings |
| `maintain` | plus some settings: topics, wiki, merge options, Pages | environments and their secrets, webhooks, deploy keys, collaborators, rulesets, visibility, delete |
| `admin` | everything on the repository's settings, collaborators, webhooks, deploy keys and rulesets; archiving | deleting, transferring or changing visibility (Owners only, [organisation baseline](org-baseline.md)); the `secret_scanning` property (organisation actors only) |

A custom repository role is a file in `config/org/repository-roles/<name>.yaml` (started from `config/org/templates/org-repository-role.yaml`):
a base role plus fine-grained permissions. Custom roles need GitHub Enterprise Cloud, and none ships.

`push` is more than code: a pushed branch can run a workflow, and a workflow can read the repository's Actions secrets. Secrets
that matter are in environments with required reviewers and deployment branches, and the organisation rulesets keep the
default branch behind a review.

## The standard access of a repository

| Team | Permission |
| --- | --- |
| the platform team (`platform-admins`) | `admin`, on every repository (required on a new one); on a platform-owned repository it is the only grant needed |
| the owner team (`team:` in the file) | `push` |
| the owner domain's `-leads` team, when it exists | `maintain` |
| the team that approves deployments to `prod`, when the file lists environments | `pull` |
| other teams that work on it | `pull`, `triage` or `push`, by role ([teams](teams.md)); `push` for a team named in CODEOWNERS, which GitHub requires of a code owner |

`admin` stays with one team, so an owner team cannot switch off the secret scan, change visibility, add collaborators by hand or
delete the repository. Grant it through a line in each file rather than the `all_repo_admin` organisation role, so the grant is
visible where the repository is declared and can differ for one repository. No person holds a direct grant: a lead who needs more
holds it through the `-leads` team. The policy enforces it: the owner team is in `access:` (`repository-has-an-owner-team-it-grants`),
and `admin` for any team but the platform team needs an `exception` with a reason and an `exception_ends` date
(`team-admin-needs-an-exception`). The date only reminds ([dates](dates.md)): the team's admin is then lowered or the date moved
with a reason in a pull request.

In these pages, "the platform team" is the team that runs this repository: the code owner in `.github/CODEOWNERS` and the
reviewer on the `-plan` and `-apply` environments.

## Environments, secrets and webhooks

A repository's environments are managed in one of two ways, and its file says which. One writer owns them: `admin` can also edit
environments, so it counts as a writer.

**The platform team owns them (the standard).** A repository lists its environments, for example `dev`, `staging` and `prod`, named
like the deployment targets, under `environments:` in its file:

```yaml
access:
  platform-admins: admin
  shop-frontend-developers: push
  shop-frontend-leads: maintain
  shop-approvers: pull
environments:
  dev: {}
  staging:
    branches: [main]
  prod:
    reviewers: [shop-approvers]
    branches: [main]
```

`repos` creates them with their reviewers and deployment branches, keeps them in state, and applies a change to the file. A reviewer is a
team the repository grants; nobody approves their own deployment, and an admin does not skip the reviewers. A non-production
environment may set `allow_self_review: true`, so that the person who started a run can approve it when nobody else is online; the
reviewers still apply and an admin still does not skip them. A production environment never sets it: a second person approves a
production deployment (`environment-production-has-no-self-review` warns on a name with a production word,
[naming](../conventions/naming.md#environments)). Removing an environment from
the file deletes it, with its secrets, in the plan a person reads. The file grants no team `admin` except the platform team, no team or user a custom role that can edit environments,
and no user `admin` (`environments-are-managed-in-one-place`), and each reviewer team is granted
(`environment-reviewers-are-granted`). The owner team holds `push`, so it sets the repository's Actions secrets and variables itself.
An environment's secrets need more than `push`: the owner team asks the platform team, which sets the values in GitHub.

**The team runs its own.** A team that holds a custom role the organisation defines with the environments permission (or `admin`, as an
exception) creates environments and sets their secrets itself, and the file lists none. Terraform leaves them alone: it never reconciles,
prunes or deletes an environment the file does not list, and the team answers for their reviewers and branches. The policy refuses a file
that does both, because Terraform and the team would undo each other.

Moving a repository between the two modes does not delete anything. Handing environments to a team releases them from state, and
taking them back imports the exact live names and protections first ([release from state](../../operations/release-from-state.md)).
Renaming an environment in the file is a removal and an addition: the old one is deleted with its secrets and its OIDC subject changes
([limits](../../operations/known-limitations.md#environment-rename)).

Secret values are never code. A webhook and a deploy key are a request to the platform team.

## Who approves

- The platform team approves every change (CODEOWNERS `*`), and each root's apply waits for an approval from it that is not the
  author's ([pipeline](../pipeline.md)).
- A change to `policy/data/owners.yaml` is approved as [organisation Owners](org-owners.md#how-an-owner-is-made) says.
- A grant on a repository starts from the owner team's request: the pull request links it (a ticket, or a comment from the
  team's lead).
