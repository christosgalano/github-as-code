# GitHub permissions model

These pages describe the organisation as it works. They are the reference that the schemas, the policy and the Terraform
follow.

## Principles

1. **Every grant is code.** Membership, team membership, repository access, external access, organisation settings and
   rulesets are files in `config/`, changed by a reviewed pull request and applied behind an approval ([pipeline](../pipeline.md)).
   A change made in GitHub's pages is drift: the next apply reverts it, because team members and repository collaborators are
   authoritative.
2. **Members reach repositories through teams.** A direct user grant exists only for someone outside the organisation, apart from listed debt.
3. **No implicit access.** The organisation base permission is `none`. A repository's file is the whole list of who can reach
   it, apart from Owners and organisation roles. New repositories are `private`.
4. **Least privilege, built-in roles first.** `pull`, `triage`, `push`, `maintain`, `admin`. A custom repository role is added
   one at a time, with a reason.
5. **Every grant has an owner and a date to look again.** A repository has an owner team. An external has a member who answers
   for them and a review date. A contractor member has an end date. An installed App has an owner team ([dates](dates.md)).
6. **Few Owners, all named; routine work is the pipeline's.** Two or three Owners and a break-glass account. Changes are
   planned by an App that can only read and applied by one with exactly the permissions it needs, neither with a ruleset bypass.
7. **Removal is as deliberate as addition, and on time.** It is a pull request with a plan a person reads. Offboarding happens
   the same working day. No date removes anything by itself.
8. **One owner for each fact.** A repository's file lists every explicit grant on it; a person's file says who they are and
   which teams they join ([roots](../roots.md)).

## Who confirms a request

The platform team makes every change, through this repository. It checks that a change follows the rules, but it cannot know
whether a person needs what they ask for: the owner of what is given confirms that. The requester, the person who confirms and the
platform team member who makes the change are three different people, and a fourth (a platform team approver, not the author)
approves the apply.

| Request | Confirmed by |
| --- | --- |
| Join a team | the team's lead (`leads:` in its team file) |
| A team gains or changes access to a repository | the lead of the repository's owner team (`team:` in its file) |
| A custom repository role on a repository | the owner team's lead |
| An external collaborator, or a renewal | the member named as their `owner`, and the owner team of each repository |
| Admin for a team, an organisation setting, a ruleset, the Actions allowlist | the platform team's lead (`leads:` in `config/teams/platform-admins.yaml`), with the decision linked |
| A new Owner | as [organisation Owners](org-owners.md#how-an-owner-is-made) says |
| Leaving | the person's manager or the team's lead; nobody confirms a removal before it is made in an emergency |

Every team names a lead, so every request has someone to confirm it. A lead confirms; only the platform team changes membership,
through this repository. Its lead confirms only what is the platform team's own (who joins it) and what reaches the whole
organisation (the rows above), not everyday access. While a team names no lead, the platform team member who reviews the change
decides and says so in the change record. The confirmation is linked in the change record
([every change explains itself](../../operations/README.md#every-change-explains-itself)).

## The pages

| Page | Covers |
| --- | --- |
| [Organisation baseline](org-baseline.md) | Base permission, member privileges, 2FA, SSO, Actions, IP allow list; settings as code |
| [Organisation Owners](org-owners.md) | Who is an Owner, break-glass, organisation roles, ruleset bypass |
| [Members](members.md) | Who is a member, the fields of a member, contractors, identity |
| [Teams](teams.md) | What a team is, roles and permissions, leads, creating and removing one |
| [Repository access](repository-access.md) | The standard access of a repository, what each permission allows, environments and secrets, exceptions |
| [External collaborators](externals.md) | Who counts as external, and the rules for their grants |
| [Dates](dates.md) | `review_due`, `ends`, `exception_ends`: what each is for, and that none removes access |
| [Offboarding](offboarding.md) | A member or an external leaving, the emergency path, what else to revoke |
| [Apps, tokens and deploy keys](apps-and-tokens.md) | The pipeline Apps and their permissions, third-party Apps, personal access tokens, OAuth Apps, deploy keys |

The pull request for each everyday change is in [`../../operations/`](../../operations/README.md), and what happens to a person or a
repository from joining to leaving is in the [lifecycles](../lifecycles/user.md). These pages say what the target is and why; the
flows say which file to edit.
