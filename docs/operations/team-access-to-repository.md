# Give a team access to a repository

A team needs to read or work in a repository. The change is in the repository's file, which lists every team it grants.

## Flow

1. A pull request adds or changes `<team>: <permission>` under `access:` in `config/repos/<name>.yaml`.
2. The plan shows one repository gaining a team at that permission. A `-` line means someone loses access: the repository's grants
   are authoritative.
3. Merge, then approve the apply ([the same path](README.md#the-same-path)).

## Rules

- Permissions are `pull`, `triage`, `push`, `maintain`, `admin`, and any custom role the organisation defines. Permissions by role:
  [teams](../design/permissions-model/teams.md#target); the standard access of a repository:
  [repository access](../design/permissions-model/repository-access.md#the-standard-access-of-a-repository).
- `admin` for a team other than the platform team needs an `exception` and an `exception_ends` date in the file.
- A custom role that can edit environments is for a team that runs the repository's environments itself; the file then lists none
  ([repository access](../design/permissions-model/repository-access.md#environments-secrets-and-webhooks)). Taking an environment out of
  the file deletes it in GitHub, secrets included, so moving a repository whose environments are code to such a team is a
  [release from state](release-from-state.md), planned with the platform team.
- The owner team (`team:`) stays in `access:`.
- A new owner team for an existing repository is three steps, because `.github/CODEOWNERS` in the repository still names the old team
  and only a team with write access counts as a code owner: (1) grant the new team and change `team:`, merge and apply; (2) a pull
  request in the repository itself puts the new team on the CODEOWNERS line, and someone from the old team merges it; (3) remove the
  old team's grant. The pipeline opens the CODEOWNERS pull request only for a repository it creates.
