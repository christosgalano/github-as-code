# Give an external collaborator access to a repository

An outside collaborator needs another repository, or loses one. The change is in their file, next to their reason, owner and
expiry.

## Flow

1. A pull request adds or removes `<repository>: <permission>` under `repos:` in `config/externals/<login>.yaml`.
2. CI checks the file, then shows the plan.
3. The reviewer sees the repository gaining or losing the user, and checks that the reason and expiry in the file still describe
   this access. A different piece of work deserves its own reason and expiry.
4. On merge, the plan is made again, approved, and applied.
5. The person is a collaborator on the listed repositories and no others.

## Rules

- The repository has a file. The permission is never `admin`. The expiry has not passed and the owner is still a member.
