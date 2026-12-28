# Rename a repository

A repository gets a new name. An Owner renames it in GitHub first, then a pull request renames the file. Not the other way round,
and not in one pull request.

## Why in this order

The file is bound to the repository's `id`. Provider 6.13.0 forces a replacement of a repository's environments, collaborators, property
values and deployment policies when their `repository` changes to a name that does not yet resolve to the same id. A pull request that
renamed the file first would plan to delete the environments with their secrets and briefly remove everyone's access, then create them
again. The repos plan gate refuses such a plan ([checks](checks.md#repos)). Once GitHub has the new name, the name resolves
to the same id and the sub-resources update in place.

## Flow

1. Agree the new name with the owner team (`<product>-<workload>`, [naming](../design/conventions/naming.md)). Find what uses the old
   name: workflows and other repositories that name it, CODEOWNERS, deploy credentials, OIDC trust that names the repository. GitHub
   redirects the old name for a while, but a new repository can take it. The rename also changes the subject of the repository's
   OIDC tokens, and moves an older repository to the form with ids ([the prefix](pipeline.md#2-the-cloud-identities)): its cloud
   sign-ins fail until the trust holds the new subject.
2. An Owner renames it in the repository's Settings. Check: `gh api repos/acme/<new> --jq .id` equals the `id` in the file.
3. A pull request, with the change record naming the Owner's rename:
   - renames `config/repos/<old>.yaml` to `<new>.yaml` and sets `name:`, keeping the `id`;
   - adds `moved` blocks for the repository's resources in `terraform/repos/`, including `github_repository_ruleset.merge` when
     the file has `merge:`;
   - changes every other file that names the repository (`app` records, rulesets that list it by name).
4. Read the plan: the repository and its collaborators, environments, property values, Dependabot and CI ruleset show as moved or updated in place,
   with no replace and no destroy. Merge, then approve the apply ([the same path](README.md#the-same-path)).
5. Fix the references from step 1 in their own repositories. Remove the old name from `policy/data/legacy.yaml` if it was listed.

## If something goes wrong

- The plan shows a replace: stop. The name does not yet resolve to the file's `id`, or the `moved` block is missing. Do not approve.
- The apply ran before GitHub was renamed: environments and their secrets may be gone. Restore them from their owners and
  record it ([limits](known-limitations.md#repository-rename)).
