# New repository

A team needs a repository. The repository file is the whole request: owner, visibility, access, and the properties that switch on the
organisation's rulesets.

## Flow

1. A pull request adds `config/repos/<name>.yaml`, copied from `config/templates/repo.yaml` and filled in (its comments say what each field is). If the owner team or its first person are new, the same pull request adds them.
2. The pull request shows the plan of `repos`: the repository created with the organisation's defaults, its grants, properties,
   environments and Dependabot. The file has no `id` yet.
3. Merge. `repos` plans on `main` and waits for its approval, then creates the repository. If `config/template-repository.yaml` names a
   template, the repository is created from it and the owner pull request is opened; without one it starts with GitHub's initial commit.
   `org-plan` then waits for an approval, because the file carries `actions:`; with `actions: true` its plan adds the repository to
   those that run Actions, and `org-apply` waits for its own approval ([the same path](README.md#the-same-path)).
4. With a template, the owner team merges the owner pull request, which puts the team in the template's CODEOWNERS. Nothing is pushed
   to the default branch. Without one, what goes in the repository (code, CODEOWNERS, workflows) is the owner team's first pull request.
5. A `sync-from-live.py` pull request writes the repository's `id` into its file ([roots](../design/roots.md#repositories)); hygiene
   lists the file as unbound until then.
6. The owner team sets the repository's Actions secrets; the platform team sets the environments' secrets on the team's request.

## What it gets

| | |
| --- | --- |
| Access | what the file lists under `access:`: the owner team, and what the organisation grants on every repository (a platform team as `admin`, a security team as `pull`; start from `config/templates/repo.yaml`) |
| Secrets | GitHub's secret scanning and push protection, always; the organisation's pull request scan with Actions |
| Actions | Optional (`actions: true`); the organisation's allowlist of actions applies, nothing else to set |
| Dependabot | Alerts and security updates; a `dependabot.yml` for `github-actions` from the template repository, if there is one |
| Rulesets | The organisation's, by repository selection and properties ([org baseline](../design/permissions-model/org-baseline.md)) |
| Environments | None, unless the file lists them (an approving team with `pull`) |
| Secrets in environments | None at creation; the platform team sets them on request |

## Rules

- The name follows [naming](../design/conventions/naming.md) (by default `<product>-<workload>[-<qualifier>]`, lowercase kebab-case).
- `visibility` is `private`; `internal` and `public` need an `exception` with a reason (a new file without one is refused).
- With `actions: true`, `properties` has `secret_scanning: true`; without Actions it must not (the scan could not run, and every
  pull request would wait for it).
- A default is overridden under `settings:` only with an `exception` that says why. A team other than the platform team holds `admin`
  only with an `exception` and an `exception_ends`.
- The standard `access:` and environments are in
  [repository access](../design/permissions-model/repository-access.md#the-standard-access-of-a-repository).
- A creation interrupted halfway: the next run sees that the repository exists and skips it. If it stopped before the owner pull request,
  open it by hand: branch from the default branch, replace the placeholder line in `.github/CODEOWNERS` with `* @<org>/<owner-team>`,
  and open the pull request. The template's `.github/CODEOWNERS` must hold exactly the line `# * @<org>/<owner-team>`, or the script
  stops. The creation settings (squash only, forking off, secret scanning and push protection on, sign-off required) are the
  defaults of `repos` (`terraform/repos/variables.tf`; [merging](../design/conventions/merging.md)).
