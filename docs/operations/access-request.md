# Someone asks for access to a repository

A person asks for access to a repository ("A needs push on X"). This page picks the change; the pull request itself is one of
[team changes](team-changes.md), [team access](team-access-to-repository.md) or
[new external collaborator](new-external-collaborator.md).

The rule: a person gets the access they asked for and nothing more. A team carries all of its grants, so joining a team gives
every repository the team reaches, at the team's permission. Adding A to a team because the team happens to reach X is the
mistake this page prevents. Access read from one place can be reviewed and removed in one pull request; the Rust project
([RFC 2872](https://rust-lang.github.io/rfcs/2872-github-access-policy.html)) and the UK Ministry of Justice
([guidance](https://user-guidance.analytical-platform.service.justice.gov.uk/github/manage-access.html)) follow the same rule.

## Before choosing

1. **Who is A?** A member (`config/members/<login>.yaml` exists), a new employee or contractor ([new user](new-user.md)), or
   someone outside the organisation ([new external collaborator](new-external-collaborator.md); stop here, externals get a direct
   grant with an owner and a review date).
2. **Who owns X?** `team:` in `config/repos/<name>.yaml`. The owner team's lead confirms the request ([who confirms](../design/permissions-model/README.md#who-confirms-a-request)); the pull request links
   the confirmation (a link to the request, or a comment from the lead). A request from A alone is not enough.
3. **What does A need?** The lowest permission that does the work: read `pull`, review and label `triage`, write code `push`,
   settings `maintain` ([what each allows](../design/permissions-model/repository-access.md#what-each-permission-allows)).
   `admin` is not granted on a person's request: it stays with the platform team. A team's `admin` is an exception with a reason and an end
   date ([repository access](../design/permissions-model/repository-access.md#the-standard-access-of-a-repository)), decided by the platform team.
4. **What does each candidate team reach?** For every team that grants X at that permission or less, list its organisation roles,
   all of its repositories and its members. A role such as `security_manager` or `all_repo_read` reaches every repository:

   ```sh
   t='<team-slug>'   # the team's slug
   conftest parse --combine config/repos/*.yaml config/members/*.yaml config/teams/*.yaml | jq -r --arg t "$t" '
     (map(select(.path|startswith("config/teams/"))|.contents|select(.slug==$t)|(.org_roles // [])[]|"role   \(.)")),
     (map(select(.path|startswith("config/repos/"))|.contents|select(.access[$t])|"repo   \(.name)\t\(.access[$t])")),
     (map(select(.path|startswith("config/members/"))|.contents|select(.teams[$t])|"member \(.login)\t\(.teams[$t])"))|.[]'
   ```

## Choose

Take the first that fits.

| # | When | Change | Example |
| --- | --- | --- | --- |
| 1 | A does the work of a team that already grants X, and should reach **every** repository that team reaches, at its permission | A joins the team ([team changes](team-changes.md#add-a-member-to-a-team)) | A new frontend developer joins `web-frontend-developers` |
| 2 | A needs more than A's team gives on X, as a lead does | A joins the domain's `-leads` team, if its reach fits as in 1 | A frontend lead joins `web-frontend-leads` |
| 3 | A's team does the work on X but does not grant X yet, and the whole team should | Grant the team on X ([team access](team-access-to-repository.md)), confirmed by X's owner team | `data-analytics` starts working on a new reporting repository |
| 4 | No team fits: every team that grants X reaches more than A should, or none grants it | A product team: `<product>-<role>` for X's product, created if missing ([team changes](team-changes.md#new-team)), granted on X and the product's other repositories | `shop-developers` (push on `shop-checkout`) for one person on the shop product |
| 5 | A needs X for a fixed time (an audit, a handover, an incident) | Case 1 to 4, with the review date in the pull request and a follow-up pull request that removes it; nothing removes it by itself | A security reviewer for a two-week review |

Never:

- A direct grant (`users:` in a repository file) for a member. The policy blocks it; only externals have them.
- Joining a broad team for one repository. If the reach list in step 4 shows repositories A has no reason to see, it is case 4.
- Raising a team's permission for one person's need. Everyone in the team gets it; use the `-leads` team or case 4.
- A team named for a person (`a-team`), or a second team for a product that already has one at that role.
- A custom repository role to narrow one person's reach: a role narrows what a grant allows, not which repositories a team reaches.

A request that asks for one of these gets the case above that fits, not an exception or an ignore
([the rules that do not bend](README.md#every-change-explains-itself)).

## Product teams

A product team is how a narrow audience gets access without a direct grant. It follows the usual team rules
([teams](../design/permissions-model/teams.md)) and these:

- Named for the product, never the person: `<product>-developers` (push), `<product>-leads` (maintain), `<product>-readonly` (pull).
  The product is the first part of X's name (`shop-checkout` → `shop`).
- It covers the product, not only X: when the product gains a repository, the team is granted on it too.
- One member is fine. When a domain team later fits all its members, move them and delete the product team.
- Before creating one, check that no team for the product exists (`ls config/teams/ | grep '^<product>-'`).

## The pull request

- The description is the [change record](README.md#every-change-explains-itself): who asked, which case (1 to 5) and why, and the
  owner team's confirmation.
- Case 4 is one pull request: the team file, the `teams:` line in A's file, and the `access:` lines in the repository files.
- In the plan, the change gives exactly what was asked: one team gaining A, or one repository gaining one team. A team that
  appears on other repositories, or a permission higher than asked, means the wrong case.
- A reviewer from the platform team checks the case against the reach list, not only the diff.

## What to include when requesting access

Provide your GitHub login, each repository's link, the work you need to do and when you expect to finish. If you already know the
team that owns the repository, include the team's confirmation. Include the deadline and reason for urgency when applicable.

For someone outside the organisation, include their company, GitHub login, the internal person who will review their access and the
review date. The platform team uses those details to choose the lowest grant that covers the work.
