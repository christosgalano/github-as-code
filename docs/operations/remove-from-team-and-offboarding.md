# Remove a member from a team, and offboarding

Someone leaves a team, or leaves the organisation. Removal is always a person's edit, and always waits for an approval.

## Remove from a team

1. A pull request deletes the team's line under `teams:` in `config/members/<login>.yaml`.
2. CI checks that no team is left empty, then shows the plan.
3. The reviewer sees one `-` line: that person, in that team.
4. On merge, the plan is made again, approved, and applied.
5. The person is out of the team and still in the organisation.

## Offboarding

1. A pull request deletes `config/members/<login>.yaml`. Any external collaborator the person owns gets a new owner in the same
   pull request.
2. CI checks the files, then shows the plan.
3. The reviewer sees each of the person's teams losing a member, and the organisation membership removed. That removes the person
   from the organisation, so the reviewer confirms it is the right person and date.
4. On merge, the plan is made again, approved, and applied.
5. The person is no longer a member, and is in no team.
