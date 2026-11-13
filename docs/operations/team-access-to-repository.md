# Give a team access to a repository

A team needs to read or work in a repository. The change is in the repository's file, which lists every team it grants.

## Flow

1. A pull request adds `<team>: <permission>` under `access:` in `config/repos/<name>.yaml`.
2. CI checks that the team exists and the permission is known, then shows the plan.
3. The reviewer sees one repository gaining a team at that permission. A `-` line means someone loses access, because the
   repository's grants are authoritative.
4. On merge, the plan is made again, approved, and applied.
5. The team has the permission on the repository.

## Rules

- Permissions are `pull`, `triage`, `push`, `maintain`, `admin`. The usual profile by role: developers `push`, leads
  `maintain`, qa `pull`, release `pull`, readonly `pull`.
- The owner team (`team:`) stays in `access:`.
