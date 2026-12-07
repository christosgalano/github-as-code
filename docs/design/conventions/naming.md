# Naming conventions

The rules are written as policy in `policy/github/` and enforced by the pull request check, so this page and
the policy must say the same thing. The word lists (team roles, repository workloads, production environments) are data in `policy/data/naming.yaml`:
the ones here are a starting point, and an organisation edits them there. The patterns and the length limit are in the
policy itself (`policy/github/repository/repository.rego`, `policy/github/team/team.rego`).

## Repositories

`<product>-<workload>[-<qualifier>]`, for example `shop-frontend` or `shop-frontend-e2e`.

- Lowercase letters, digits, and hyphens. Start with a letter. At least two parts. At most 50 characters.
- The first part is the product, brand, or domain.
- The last part says what the workload is, one of `repository_workloads` in `policy/data/naming.yaml` (`frontend`,
  `backend`, `api`, ...). This is advisory: it warns and does not block, so an unusual workload is possible, but prefer the
  list over abbreviations (`fe`, `be`, `react`). An empty list drops the warning.
- Ideas: a prefix for the platform team's own repositories (`platform-`), so a ruleset can target them by pattern. Not
  checked by the policy.
- Visibility is `private`. `internal` and `public` need an exception with a reason: a new file without one is refused, and an
  existing `internal` repository warns until it has one or moves to `private`.
- The default branch is `main`, from the initial commit or the template. A repository file cannot choose another one.

## Teams

`<domain>-<role>`, for example `web-frontend-developers`.

- Same character rules as repositories, at least two parts; no length limit is checked.
- The last part is one of `team_roles` in `policy/data/naming.yaml` (`developers`, `leads`, `qa`, ...). An empty list
  allows any last part, for an organisation that names teams another way.
- The slug is what GitHub makes of the name (lowercase, other characters become hyphens), so the name and the slug cannot disagree.
- A team is never created empty: some member file must name it (`team-has-members`), unless an identity provider group fills it.
- A team is named for what its members do, not for a person. The domain is a group of products or one product (a product
  team, for an audience no domain team fits), never a single repository's full name.

## Environments

Named like the deployment targets, for example `dev`, `staging` and `prod`. A name with one of `production_environments` in
`policy/data/naming.yaml` (`prod`, `production`) as a part, split on anything but a letter or a digit, is production: `prod`,
`Production`, `tg-apply-prod` and `prod:eu` are, `preprod` is not. A production environment that sets `allow_self_review` warns
([repository access](../permissions-model/repository-access.md#environments-secrets-and-webhooks)). An empty list drops the warning.

## Custom properties on every repository

- `owner_team` (optional): the team that answers for the repository, shown in GitHub's repository search. The record is `team:` in
  the repository's file, read by the policy and by `repos` for the CODEOWNERS pull request.
- `secret_scanning`: whether the organisation's pull request secret check runs. The Secret Scanning ruleset requires the scan
  workflow where it is `true`, so such a repository also runs Actions (`actions: true`). New repositories start with it on.
- `branch_protection`: `standard` or `strict`; strict adds two approvals and more.

## Adopted names

Every name starts out following the rules. When a repository or team made outside this repository is
adopted and its name cannot be changed cheaply, `policy/data/legacy.yaml` lists it (repositories and
teams). The list starts empty and only ever shrinks:

- A name on the list skips the naming rules and shows up as a warning, so it is not forgotten.
- A name on the list that already follows the rules gets a warning asking to remove it.
- The list does not exempt anything else: a missing team, an empty team, or a public repository
  without an exception still fails.
- A name on the list still uses only letters, digits, and a single `-` or `_` between them (teams in
  lowercase), and a repository name stays within GitHub's 100 characters. It is loose enough for most
  adopted names and stops a name with a dot, a space or a doubled `-` from being added to the list.
- A new name never goes on the list. The policy applies to every new and every changed entry from day one.

An entry is added only in the pull request that brings an adopted repository or team under management,
and is reviewed by the code owners like any rule change.

## Where it is checked

`policy/github/repository/` and `policy/github/team/`, run with `conftest` on the pull request that adds
or changes the entry. See `policy/README.md`.
