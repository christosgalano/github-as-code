# GitHub permissions model

These pages describe the organisation as it works. They are the reference that the schemas, the policy and the Terraform
follow.

## Principles

1. **Every grant is code.** Membership, team membership, repository access, external access, organisation settings and
   rulesets are files in `config/`, changed by a reviewed pull request and applied behind an approval. A change made
   in GitHub's pages is drift: the next apply reverts it, because team members and repository collaborators are
   authoritative.
2. **Members reach repositories through teams.** A direct user grant exists only for someone outside the organisation.
3. **No implicit access.** The organisation base permission is `none`. A repository's file is the whole list of who can reach
   it, apart from Owners and organisation roles. New repositories are `private`.
4. **Least privilege, built-in roles first.** `pull`, `triage`, `push`, `maintain`, `admin`. A custom repository role comes
   later, one at a time, with a reason.
5. **Every grant has an owner, and temporary ones end.** A repository has an owner team. An external has a member who answers
   for them and an end date. A contractor member has an end date. An installed App has an owner team.
6. **Few Owners, all named; routine work is the pipeline's.** Two or three Owners and a break-glass account. Changes are
   applied by one App with exactly the permissions it needs and no ruleset bypass.
7. **Removal is as deliberate as addition, and on time.** It is a pull request with a plan a person reads. Offboarding happens
   the same working day. An expired external grant ends on its date.
8. **Automation adds, people remove** (`config/README.md`), with the one exception of an expired external grant.

## The pages

| Page | Covers |
| --- | --- |
| [Organisation baseline](org-baseline.md) | Base permission, member privileges, 2FA, SSO, Actions, IP allow list; settings as code |
| [Organisation Owners](org-owners.md) | Who is an Owner, break-glass, organisation roles, ruleset bypass |
| [Members](members.md) | Who is a member, the fields of a member, contractors, identity |
| [Teams](teams.md) | What a team is, roles and permissions, maintainers, creating and removing one |
| [Repository access](repository-access.md) | The standard access of a repository, what each permission allows, environments and secrets, exceptions |
| [External collaborators](externals.md) | Who counts as external, limits, expiry and renewal |
| [Offboarding](offboarding.md) | A member or an external leaving, the emergency path, what else to revoke |
| [Apps, tokens and deploy keys](apps-and-tokens.md) | The pipeline App and its permissions, third-party Apps, personal access tokens, OAuth Apps, deploy keys |

The pull request for each everyday change is in [`../../operations/`](../../operations/README.md), and what happens to a person
from joining to leaving is in the [user](../lifecycles/user.md) and [external collaborator](../lifecycles/external-collaborator.md)
lifecycles. These pages say what the target is and why; the flows say which file to edit.

## Lifecycle at a glance

| Thing | Add | Update | Remove |
| --- | --- | --- | --- |
| Owner | member file `role: admin` and the login in `policy/data/owners.yaml`; an Owner approves | - | `role: admin` to `member`, drop the login from the list |
| Member | `config/members/<login>.yaml` (sends the invitation) | edit `teams:`, `type`, `company`, `ends` | delete the file (removes from the organisation) |
| Team | `config/teams/<slug>.yaml` and a member who names it | edit the team file | move its grants and members first, then delete the file |
| Repository | `config/repos/<name>.yaml` (creates it, then grants the access) | edit the file | not by a file: an Owner archives or deletes it |
| Repository access | a line under `access:` in `config/repos/<name>.yaml` | change the permission | delete the line (the repository stays) |
| External | `config/externals/<login>.yaml` | add a repository, renew `expires` | delete the file, or it ends on `expires` |
| Installed App | an Owner installs it; `config/apps/<slug>.yaml` records it | edit its repositories | an Owner uninstalls it; delete the file |
| Ruleset, property, setting | a file in `config/org/` | edit the file | delete the file |
