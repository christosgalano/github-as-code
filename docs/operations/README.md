# Operating the repository

How to make each everyday change here. Every change is a pull request that adds or edits files under `config/`. Why the
organisation is set up this way, and what it should become, is in [`../design/`](../design/).

| Flow | What changes |
| --- | --- |
| [New team](new-team.md) | a team file, and a member who joins it |
| [New user](new-user.md) | a member file |
| [New external collaborator](new-external-collaborator.md) | an external file |
| [Add a member to a team](add-member-to-team.md) | one line in the person's file |
| [Give a team access to a repository](team-access-to-repository.md) | one line in the repository's file |
| [Give an external collaborator access to a repository](external-access-to-repository.md) | one line in the external's file |
| [New repository](new-repository.md) | a repository file |
| [Remove a member from a team, and offboarding](remove-from-team-and-offboarding.md) | one line removed, or a member file deleted |
| [Pipeline setup](pipeline.md) | set up once (state store, identities, Apps, environments), rotate yearly, respond to a leaked key (an Owner and the platform team) |

## The same path every time

1. A pull request adds or edits the files. A file is named after the thing it declares and says what it joins, so adding
   something is adding a file: copy the template for it from [`config/templates/`](../../config/templates/) and fill in the fields.
2. CI checks the files with the policy and shows the plan for each root the change touches.
3. A reviewer reads the files, then the plan. `+` is added, `-` removed, `~` changed. Team members and repository
   collaborators are authoritative: an apply also removes whatever the files do not list, so every `-` and `~` line matters.
4. On merge the plan is made again against the organisation as it is then, and waits for an approval.
5. The approved plan is applied. For a new repository, the repository is created first.

Updating and removing are a person's edit. Automation only adds.

## What runs it

One GitHub App with elevated privileges, `acme-github-as-code`, applies every root: it creates repositories, sets
access, and manages membership, teams, properties, rulesets and organisation settings. It bypasses no ruleset and writes no
code: a new repository starts with GitHub's initial commit. Its key is a secret of the `plan-main` and `apply` environments,
which deploy from `main` only; pull requests plan with a read-only App. Each job's token asks only for what that job needs.
Set-up, rotation and what to do on a leak: [pipeline setup](pipeline.md).

## What the policy checks

- Shape: each file matches its JSON Schema in [`schemas/`](../../schemas/), so unknown keys and wrong values fail.
- Names: the file name is the key, and names follow [`docs/design/conventions/naming.md`](../design/conventions/naming.md).
- Files agree with each other: the teams, repositories and owners a file names exist, and no team is empty.
- Outside collaborators: a reason, an owner who is a member, an expiry that has not passed and is at most 12 months ahead
  ([`policy/data/limits.yaml`](../../policy/data/limits.yaml)), never `admin`.

Failures name the rule, for example `external-has-not-expired` or `repository-grants-known-teams`.

See also [`config/README.md`](../../config/README.md) for the shape of every file, and [`../design/`](../design/README.md) for
the model.
