# Organisation Owners

An Owner can change every organisation setting, every ruleset and every repository. Each Owner account is a path to the whole
organisation, so there are few of them and they are not used for routine work.

## Who is an Owner

- **2 or 3 named Owners**, each a person with a reason recorded in the pull request that made them one. Not a team lead by
  default: the role is for organisation settings, billing, installing Apps and emergencies.
- **One break-glass account**: a dedicated account held by IT support, hardware key only, its recovery codes held where two
  people must agree to open them, used only when no named Owner can act. Every use is written down and reviewed.
- **The pipeline is not an Owner.** Its App holds the permissions in [Apps, tokens and deploy keys](apps-and-tokens.md) and
  nothing more.

## Organisation roles

Routine administration uses organisation roles, not Owner:

| Role | Held by | For |
| --- | --- | --- |
| `all_repo_admin` | the people who need admin on every repository without being Owners, each by name | repository administration across the organisation |
| `security_manager` | a security team, if the organisation has one | read every repository and manage security alerts |
| `ci_cd_admin` | the platform team, if anyone | organisation Actions secrets, variables, settings and runners |

A team's file names the roles the team holds (`org_roles:`), and the team has members. `all_repo_admin` is the exception: a
person's own file names it, because through a team whoever maintains the team could hand out admin on every repository. A team
that holds a role reaching every repository is listed in `config/ignored-teams/` (the policy rule `org-role-team-is-ignored`),
so GitHub listing it on every repository is not removed as drift, and no repository file grants it. `identity` gives
each role to the holders the files name, once they are members, and looks the role up by name.

## How an Owner is made

- `role: admin` in `config/members/<login>.yaml` makes an Owner.
- The policy rule `organisation-owner-is-listed` fails unless the login is also in `policy/data/owners.yaml`, so the change is in
  two places and a reviewer cannot miss it.
- An existing Owner approves a new one. An Owners team (the Owners as members, `push` on this repository) is code owner of
  `policy/data/owners.yaml`, because the ruleset on `main` requires a code owner's review. GitHub asks **one** owner of a
  line, so a line naming the platform team and the Owners team lets either approve, and does not require an Owner. Requiring an
  Owner takes a line naming only the Owners team, or a ruleset rule for the path.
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
- **No App and no deploy key bypasses.** The policy denies any App or integration as a bypass actor (`ruleset-bypass-is-not-an-app`).
  The pipeline App creates repositories and opens a pull request instead of pushing.
- Every bypass team exists (`ruleset-bypass-team-is-known`), and the policy warns when a team bypasses a ruleset that requires a pull
  request in `always` mode (`policy/github/ruleset`).
