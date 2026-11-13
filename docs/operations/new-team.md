# New team

A group of people needs a team of its own. A team is never created empty, so the first member comes with it.

## Flow

1. A pull request adds `config/teams/<slug>.yaml`, copied from `config/templates/team.yaml`, and names the team under `teams:` in at
   least one member's file.
2. CI checks the slug and that the team has a member, then shows the plan.
3. The reviewer sees a team created, its members, and an invitation for anyone new. Nothing existing changes.
4. On merge, the plan is made again, approved, and applied.
5. The team exists. Access to repositories is a separate change ([team access](team-access-to-repository.md)).

## Rules

- The slug is `<domain>-<role>`, equals the file name, and is what GitHub derives from the name. The role is one of `admins`,
  `approvers`, `developers`, `engineers`, `leads`, `maintainers`, `qa`, `readonly`, `release`, `reviewers`.
- A team file never lists members: members name their teams in their own files.
