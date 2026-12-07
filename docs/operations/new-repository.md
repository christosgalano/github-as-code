# New repository

A team needs a repository. The repository file is the whole request: owner, visibility, access, and the properties that switch on the
organisation's rulesets.

## Flow

1. A pull request adds `config/repos/<name>.yaml`, copied from `config/templates/repo.yaml` and filled in (its comments say what each field is). If the owner team or its first person are new, the same pull request adds them.
2. The pull request shows the plan of `repos`: the repository created with the organisation's defaults, its grants, properties,
   environments and Dependabot. The file has no `id` yet.
3. Merge. `repos` plans on `main` and waits for its approval, then creates the repository. If `config/template-repository.yaml` names a
   template, the repository is created from it and the owner pull request is opened; without one it starts with GitHub's initial commit.
   With `actions: true`, `org-plan` then waits for an approval; its plan adds the repository to those that run Actions, and
   `org-apply` waits for its own approval ([the same path](README.md#the-same-path)). The `org` apply then closes and reopens the
   owner pull request, so the organisation's required workflows start on it now that the repository may run Actions; if the `org`
   apply did not run, close and reopen the pull request by hand once it has. Without Actions, `org` does not plan. If the apply
   created the repository and then failed, see [a creation interrupted halfway](#a-creation-interrupted-halfway).
4. With a template, the owner team merges the owner pull request, which puts the team in the template's CODEOWNERS. Nothing is pushed
   to the default branch. Without one, what goes in the repository (code, CODEOWNERS, workflows) is the owner team's first pull request.
5. A `sync-from-live.py` pull request writes the repository's `id` into its file ([roots](../design/roots.md#repositories)); hygiene
   lists the file as unbound until then.
6. The owner team sets the repository's Actions secrets; the platform team sets the environments' secrets on the team's request.

## What it gets

| | |
| --- | --- |
| Access | what the file lists under `access:`: the owner team, and what the organisation grants on every repository (a platform team as `admin`, a security team as `pull`; start from `config/templates/repo.yaml`) |
| Secrets | GitHub's secret scanning and push protection, on a public repository always and on a private one with Secret Protection ([secret scanning](../design/permissions-model/org-baseline.md#secret-scanning)); the organisation's pull request scan with Actions |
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
- The creation settings (squash only, forking off, secret scanning and push protection on where GitHub offers them, sign-off required) are the defaults of
  `repos` (`terraform/repos/variables.tf`; [merging](../design/conventions/merging.md)). Sign-off and forking a private repository
  are sent only where the organisation leaves them to the repository ([roots](../design/roots.md#repositories)).

## A creation interrupted halfway

- **The apply created the repository and then failed:** Terraform keeps it as tainted, and every later `repos` plan stops on it.
  Fix the cause, then delete it or untaint it ([state](state.md#when-something-goes-wrong)).
- **The apply succeeded but the owner pull request is missing** (the script stopped, or the repository was untainted): see below.

### Recover a missing owner pull request

Run `scripts/bootstrap-owner-pr.sh <org> <name> <owner-team> "<your name> <your email>"` with a `gh` sign-in that can write to the
repository (the last argument signs off the commit, which the repository may require): it finishes what an earlier run left and
changes nothing when the owner line or the pull request is already there. Or by hand: branch from the
default branch, replace the placeholder line in its CODEOWNERS with `* @<org>/<owner-team>`, and open the pull request. The
script uses the first CODEOWNERS file it finds where GitHub looks (`.github/`, the root, then `docs/`), and that file must hold
exactly the line `# * @<org>/<owner-team>`, or the script stops.
