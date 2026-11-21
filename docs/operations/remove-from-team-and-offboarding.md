# Remove from a team, and offboarding

Someone leaves a team, or leaves the organisation. Removal is always a person's edit and always waits for an approval. The reasoning,
the emergency path and the checklist beyond GitHub: [offboarding](../design/permissions-model/offboarding.md).

## Remove from a team

1. A pull request deletes the team's line under `teams:` in `config/members/<login>.yaml`.
2. The plan shows one `-` line: that person, in that team. No team may be left empty.
3. Merge, then approve the apply ([the same path](README.md#the-same-path)). The person is out of the team and still in the organisation.

## Offboard a member

1. List every reference to the login first: their file, `users:` lines in repository files, `leads:` and `owner:` lines,
   `policy/data/owners.yaml`, and CODEOWNERS elsewhere. The `github-change` skill does it person by person.
2. A pull request deletes `config/members/<login>.yaml`. Its Request is the line manager's message with the last day
   ([trigger](../design/permissions-model/offboarding.md#trigger-and-time)). In the same pull request:
   - gives each external the person owns a new owner, and each team they lead a new lead, confirmed;
   - removes their `users:` lines, except on archived repositories, which take their own route first
     ([remove a grant from an archived repository](archive-a-repository.md#remove-a-grant-from-an-archived-repository));
   - drops the login from `policy/data/owners.yaml`, if the person was an Owner.
3. The plan shows each of the person's teams losing a member and the organisation membership removed. Confirm it is the right person
   and date.
4. Merge on the last day, then approve the apply. The person is no longer a member and is in no team.
5. Work through the checklist beyond GitHub (secrets, other systems) in the offboarding record. CODEOWNERS lines that name the
   person's login in other repositories change to a team, a pull request in each.

## Offboard an external

One pull request removes `<login>: <permission>` from `users:` in every repository that names them and deletes
`config/externals/<login>.yaml`. Each repository loses the user; a pending invitation is cancelled the same way. Deleting only the
file fails `repository-user-is-known`.

## When it cannot wait

Follow the [emergency path](../design/permissions-model/offboarding.md#emergency-path), then use the pull request above; its change record
says the removal was done by hand, and when.
