# New repository

A team needs a repository. The repository file is the whole request: owner, visibility, who gets what access, and the properties
that switch on the organisation's rulesets.

## Flow

1. A pull request adds `config/repos/<name>.yaml`, copied from `config/templates/repo.yaml`: the owner `team`, `visibility`, `access:`
   (including the owner team) and `properties:`. If the team or its first person are new, the same pull request adds them.
2. CI checks the files, lists the repositories that do not exist yet, and shows two plans: the creation, and the access.
3. The reviewer reads the creation plan (the repository with the organisation's defaults) and the access plan (the grants and the
   properties).
4. On merge, the creation waits for an approval. The repository is then created with GitHub's initial commit and nothing else.
5. The access is planned again, waits for its own approval, and is applied.
6. The repository exists with its defaults, the teams have their access, the properties are set, and the organisation rulesets
   apply. What goes in it (code, CODEOWNERS, workflows) is the owner team's first pull request.

## Rules

- The name follows `docs/design/conventions/naming.md` (by default `<product>-<workload>[-<qualifier>]`, lowercase kebab-case).
- `visibility` is `private` or `internal`. `public` needs an `exception` with a reason.
- `properties` has `secret_scanning: true` (required for a new repository), `branch_protection` (`standard` or `strict`) and
  `owner_team`.
- A default is overridden under `settings:` only with an `exception` that says why.

## Standard access

The template grants the owner team `push`. Anything the organisation grants on every repository (a platform team as `admin`,
a security team as `pull`) goes in `config/templates/repo.yaml`, so each new file starts with it
([repository access](../design/permissions-model/repository-access.md)).
