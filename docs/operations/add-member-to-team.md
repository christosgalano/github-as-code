# Add a member to a team

An existing person joins another team. The change is in the person's file, never in the team's.

## Flow

1. A pull request appends `<team>: member` (or `maintainer`) under `teams:` in `config/members/<login>.yaml`.
2. CI checks that the team exists, then shows the plan.
3. The reviewer sees one team gaining one member. The person's organisation membership is unchanged.
4. On merge, the plan is made again, approved, and applied.
5. The person is in the team.
