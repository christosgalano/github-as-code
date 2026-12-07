# Repository lifecycle

The rules behind each step are in [repository access](../permissions-model/repository-access.md) and
[roots](../roots.md#repositories); the steps are in [new repository](../../operations/new-repository.md),
[archive a repository](../../operations/archive-a-repository.md) and [rename a repository](../../operations/rename-a-repository.md).

A repository is one file, `config/repos/<name>.yaml`, and one stateful resource in the `repos` root. The file creates it
once, from the template when there is one, then `repos` reconciles only its `name` and `archived`, and applies who reaches it. The
file never deletes it. Settings the owning team changed after creation stay as they are.

## States

```mermaid
stateDiagram-v2
  direction LR
  [*] --> Requested: pull request adds the repository file
  Requested --> Active: merged, approved, created and applied
  Active --> Active: access, environments, Dependabot edited in the file
  Active --> Retiring: owner team confirms it is no longer used
  Retiring --> Archived: grants removed, archived in GitHub, then archived: true
  Archived --> Active: a repository admin unarchives it in GitHub
  Archived --> Deleted: an Owner deletes it in GitHub
  Deleted --> [*]: state released, file removed
```

| State | In GitHub | In `config/` | Who acts |
| --- | --- | --- | --- |
| Requested | nothing | the file, in a pull request | the owner team asks; the platform team reviews |
| Active | the repository, its rulesets, Actions if `actions: true` | the file; `id` once synced | the owner team works in it; changes to the file are pull requests |
| Retiring | as Active | the file loses its `users:` and `dependabot:` | the owner team confirms; the platform team checks it is not in use |
| Archived | read-only: no pushes, pull requests, workflow runs or Dependabot; still readable by those it grants | the file stays, with `archived: true` and its team grants | the platform team, in GitHub, then a pull request that changes nothing else records it |
| Deleted | gone, with its issues, pull requests and secrets | the file removed and the state released in a reviewed change | an Owner, only |

## Rules

- **Archive, don't delete.** Archiving keeps the history; deleting is not reversible, needs an Owner and a reason in the ticket, and is
  never the result of removing a file (`prevent_destroy`). Members cannot delete or transfer repositories
  ([organisation baseline](../permissions-model/org-baseline.md)).
- **Archive is its own change.** The pull request that sets `archived: true` changes nothing else in the file (`archive-only`), and a
  file archived on `main` changes only by dropping `archived` (`archived-is-frozen`). An archived repository takes no Dependabot or
  environment changes (`archived-repository-has-no-dependabot`). Unarchiving is a step in GitHub first, for an admin of the repository
  (the platform team or an Owner), because the provider does not support it; the pull request that drops `archived` follows.
- **Nobody archives what is still in use.** Before archiving, the platform team checks deployments, the workflows and their last runs, DNS
  records and cloud resources that point at it, and other repositories that depend on it. Anything found is either moved or
  confirmed dead by the owner team.
- **Access leaves before the repository closes.** `users:` lines and externals are removed by a pull request first, so what an
  archived repository still grants is only its team access, readable in its file.
- **What served it is removed too.** Deploy credentials (IAM users and keys, OIDC roles), DNS records, cloud resources, webhooks and
  App installations that only served the repository are removed in their own repositories.
- **A rename starts in GitHub.** An Owner renames it, then a pull request renames the file ([rename](../../operations/rename-a-repository.md)).
- **Transfer and visibility** are Owner acts in GitHub, recorded in a ticket, then a sync so the file matches. Neither is reconciled
  by `repos` ([limits](../../operations/known-limitations.md#visibility-and-transfer)).
- **A repository that vanished is not re-created.** A file bound to an `id` whose repository is missing stops the plan; restoring
  it is manual ([limits](../../operations/known-limitations.md#restore-a-deleted-repository)).
