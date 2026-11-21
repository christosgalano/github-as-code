# Release from state

Stop managing something without deleting it. Two uses: handing a repository's environments to the team that will run them
(a custom role the organisation defines), and cleaning the state of a repository an Owner deleted or transferred away.

Removing a resource from a `for_each` plans its deletion, so it cannot be done by deleting the line. The release moves the instance
to a `released` address, then removes the whole resource from state without destroying it.

## Flow

1. Name what is released, and why: environments of `<repo>` (a handoff), or the repository itself (after deletion or transfer).
2. A pull request, with the change record:
   - for a handoff, removes `environments:` from the file and gives the owner team such a custom role in place of `push`
     (the policy refuses both at once otherwise: `environments-are-managed-in-one-place`);
   - adds a `moved` block into the `released` address for the environment **and for each of its deployment branch policies**
     (`github_repository_environment_deployment_policy`, keyed `<repo>/<environment>/<pattern>`), in `terraform/repos/`; the
     whole-resource `removed` blocks with `destroy = false` for both are standing in `released.tf`.
3. Read the plan. Each released instance must say it will no longer be managed and **will not be destroyed**. Any `destroy` or
   `replace` of an environment or of one of its branch policies is a stop; the repos plan gate refuses a release that deletes a
   branch policy.
4. Merge, approve the apply ([the same path](README.md#the-same-path)). Check in GitHub that the environments and their secrets are
   there.
5. The next pull request removes the `moved` blocks; the `removed` blocks stay.

## Taking environments back

The reverse is an import, not a release: the plan job lists the declared environments that already exist live and imports them, so the
plan shows adoption and every update, and never a silent overwrite ([roots](../design/roots.md#repositories)). Compare the live reviewers
and branches with the file before approving.

## Rules

- Never release an environment that was not adopted: unadopted environments are left alone already.
- Release is not a delete. To delete an environment, remove it from the file of a repository whose environments are code and read the destroy in the plan.
