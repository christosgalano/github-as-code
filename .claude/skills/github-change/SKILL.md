---
name: github-change
description: Make a change to who can do what in the `acme` GitHub organisation through config/ - give someone access to a repository, add a member, add someone to a team, create a team, grant a team on a repository, add or review an external collaborator, create, rename or archive a repository, change a permission, remove access or offboard. Use whenever a request would add, change or remove a file in config/members, teams, repos, externals or org. Explains the effect and waits for confirmation before writing any file, and again before committing.
effort: high
---

# Change GitHub access

Every change to `config/` is explained before it is made, and made only after the person confirms. The explanation becomes the
pull request's change record (`docs/operations/README.md#every-change-explains-itself`), so the reviewer reads the same reasoning
the requester approved.

Read first: `docs/operations/README.md` (the path and the change record) and the flow page for the request (table below). The
rules are in those pages and in `docs/design/permissions-model/`; this skill does not restate them, it makes sure they are
applied and shown.

## 1. Classify the request

| Request | Flow page |
| --- | --- |
| "A needs access to X" (A a member) | `docs/operations/access-request.md`, then the page of the case it picks |
| Someone joins the organisation (an employee, a contractor with `ends`, an Owner), or a contractor's `ends` changes | `new-user.md` |
| A joins another team; a group needs a team; a team goes | `access-request.md` first (the team's whole reach), then `team-changes.md` (and `access-request.md#product-teams` for a product team) |
| A team gains or changes access to a repository | `team-access-to-repository.md` |
| Someone outside the organisation, or an external gains or loses a repository | `new-external-collaborator.md` |
| A new repository | `new-repository.md` |
| A repository is no longer used | `archive-a-repository.md` (two pull requests: the grants, then `archived: true` alone) |
| A repository is renamed | `rename-a-repository.md` (an Owner renames in GitHub first; never one pull request) |
| Environments change hands between the platform team and another team | `release-from-state.md` (and `docs/design/permissions-model/repository-access.md`) |
| Someone leaves a team or the organisation | `remove-from-team-and-offboarding.md` |
| Org settings, rulesets, Actions | `config/org/` and `actions.md`; the change record links the decision (a link to the request, or a decision in `docs/design/` when the change is a new rule) |
| Transfer or visibility of a repository; emergency removal | `docs/operations/known-limitations.md#visibility-and-transfer`; `docs/design/permissions-model/offboarding.md#emergency-path` |

If the request names no person, repository or permission, ask for it. Do not guess a permission: ask what the person needs to do.

## 2. Gather the facts

Read, do not assume:

- The person's member or external file, the repository's file (`team:` is the owner team), and the files of every team involved.
- For each candidate team, everything it reaches (its organisation roles, which reach every repository, and its repositories) and who is in it (the command in `access-request.md#before-choosing`).
- **The id of a new person.** `gh api users/<login> --jq '[.login, .id]'`: the file name and every `users:` key use GitHub's spelling of the
  login, and `id` is the number it returns. A login that returns another account's id, or no one, stops the change.
- Whether the owner team's lead (`leads:` in `config/teams/<slug>.yaml`) confirmed. A team with no lead: say so; the platform team reviewer
  decides and the change record says it. The platform team's lead (`config/teams/platform-admins.yaml`) confirms only its own membership and
  organisation-wide changes, not everyday access. The GitHub `maintainer` role defaults to Owners. A named exception for a specific team needs an Owner's approval and an entry in `policy/data/maintainers.yaml`. If not confirmed, the change can still be drafted, but say that the confirmation is missing and that
  the pull request waits for it.
- **For an offboarding, the impact of the person, listed person by person before any edit** (`docs/design/permissions-model/offboarding.md`).
  Search `config/` for the login and list: their own file; every repository whose `users:` names them (repository, permission); the
  teams they are in and lead (`leads:`); the externals they own (`owner:`); `policy/data/owners.yaml`; org roles in their file; and, outside
  this repository, CODEOWNERS lines that name them (`gh search code`). Say what each loses, and which successor each lead and owner needs;
  ask for the successors, do not guess. Preserve history (old change records). For an external, the `users:` lines and the file go
  together.
- **For a team removal**, whether `main` still has the team as a repository's owner team or an environment reviewer: if so, the
  replacement is its own earlier pull request (`team-changes.md#remove-a-team`).
- **Whether a team involved names `team_sync_groups` or `idp_group`.** Its members come from identity provider groups: joining or
  leaving it is a change in the identity provider, not a file, and a change to its groups is made in GitHub first
  (`team-changes.md#change-a-teams-groups`).

## 3. Explain, then stop

Before writing any file, give the explanation in this shape and ask for confirmation. Write nothing until the answer is yes.

```text
Request:      <who asked, for what, link if any>
Confirmed by: <person and link, per docs/design/permissions-model/README.md#who-confirms-a-request; or "missing: <who must confirm>">
Effect:       <one line per person or team that gains, loses or changes access: what, where, at which permission>
New:          <each new team, repository, invitation or role; or "none">
Rule:         <page and case, e.g. access-request.md case 4>, because <the fact that decided it>
Considered:   <the simpler change not taken, and why; e.g. "not web-frontend-developers: it also reaches 12 other repositories">
Review date:  <date and who reviews it, or "permanent"; a date only reminds, nothing ends by itself>
Files:        <each file added or edited>
```

Show losses as plainly as gains: team members and repository grants are authoritative, so an edit can remove access.
If the request does not fit the rules, say which rule and offer the change that does fit. Never make it fit by adding to
`policy/data/legacy.yaml` or `ignores.yaml`, adding an `exception`, or raising a team's permission for one person.

If the person changes the request, explain again.

## 4. Make the change

After a yes:

1. Edit only the files listed. Copy a new file from `config/templates/`.
2. Run the local checks against the pull request's base (`docs/operations/checks.md#run-checks-locally`), including both policy data
   directories. On a failure, fix the file, not the policy; if the fix changes the effect, go back to step 3. Never add to
   `policy/data/legacy.yaml` or `ignores.yaml` (`debt-only-shrinks`).
3. Show the diff and the check results. The plan to compare with the explanation is the pull request's: its plan comments and the
   `overview` in CI. A local `terraform plan` misreports: it lacks the state backend and the live inputs the plan job reads (the active
   members for `identity`, the live environments for `repos`), so it shows existing things as created. Compare the CI plan's summary
   with the explanation; a line the explanation does not cover is reported, not ignored. After an offboarding edit, search `config/`
   again for the login: nothing active may remain.

## 5. Commit and the pull request

Ask before committing, and again before pushing. The pull request description is the change record from step 3, in the
sections of the change record (`docs/operations/README.md#every-change-explains-itself`). Offer to draft the message asking the owner team to confirm when it was
missing. Never merge, approve, apply, or approve a deployment. A clean file is not a revoked access: say that the apply has to run and what
`docs/operations/known-limitations.md#effective-access` leaves unknown.
