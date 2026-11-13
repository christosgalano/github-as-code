# Organisation Owners

An Owner can change every organisation setting, every ruleset and every repository. Each Owner account is a path to the whole
organisation, so there are few of them and they are not used for routine work.

## Who is an Owner

- **2 or 3 named Owners**, each a person with a reason recorded in the pull request that made them one. Not a team lead by
  default: the role is for organisation settings, billing, installing Apps and emergencies.
- **One break-glass account**: a dedicated account, hardware key only, its recovery codes held where two people must agree to
  open them, used only when no named Owner can act. Every use is written down and reviewed.
- **The pipeline is not an Owner.** Its App holds the permissions in [Apps, tokens and deploy keys](apps-and-tokens.md) and
  nothing more.

## Organisation roles

Routine administration uses organisation roles, not Owner:

| Role | Held by | For |
| --- | --- | --- |
| `all_repo_admin` | the people who need admin on every repository without Owner, through a team | repository administration across the organisation |
| `security_manager` | `security-reviewers` | read every repository and manage security alerts |
| `ci_cd_admin` | the platform team, if anyone | organisation Actions secrets, variables, settings and runners |

A role is granted to a team, never to a person, and the team has members. A team that holds a role is listed in
`config/ignored-teams/`, so its grants are not removed as drift and no repository file grants it.

## How an Owner is made

- `role: admin` in `config/members/<login>.yaml` makes an Owner.
- The policy rule `organisation-owner-is-listed` fails unless the login is also in `policy/data/owners.yaml`, so the change is in
  two places and a reviewer cannot miss it.
- CODEOWNERS names an Owners team for `policy/data/owners.yaml`, so an existing Owner approves a new one, in addition to the platform team.
- The pipeline App can set `role: admin` (it holds members write); the policy and that approval are the control on it.

| Change | Pull request | What the plan shows |
| --- | --- | --- |
| Make an Owner | `role: admin`, the login added to `owners.yaml`, the reason in the description | `github_membership` updated in place, role `member` to `admin` |
| Remove Owner, keep the person | `role: member`, the login removed from `owners.yaml` | updated in place, role `admin` to `member` |
| An Owner leaves | the member file deleted and the login removed from `owners.yaml` ([offboarding](offboarding.md)) | membership destroyed |

GitHub refuses to remove the last Owner, so the list stays at two or more.

## Ruleset bypass

A bypass list is in each ruleset's file in `config/org/rulesets/`.

- **Nobody but an Owner skips a review.** On a ruleset that requires a pull request, a team bypasses in `pull_request` mode: it
  can merge its own pull request when no reviewer is there, but every change still goes through a pull request.
  `OrganizationAdmin` bypasses `always`, which with 2 or 3 Owners and a break-glass account is the emergency path.
- **A ruleset that only restricts who creates or deletes a branch or tag** (release branches, release tags) is bypassed
  `always` by the team that cuts releases. It has no pull request rule, so the bypass skips no review.
- **No App and no deploy key bypasses.** The pipeline App creates a repository with GitHub's initial commit and writes no code.
- The policy warns when a team or an App bypasses a ruleset that requires a pull request in `always` mode
  (`policy/github/ruleset`), and the Terraform tests fail when an App is a bypass actor.
