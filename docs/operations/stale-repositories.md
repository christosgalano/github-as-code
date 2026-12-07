# Stale repositories

Every Monday at 06:17 UTC, `.github/workflows/stale-repos.yml` keeps one issue, labelled `stale-repositories`, listing the
repositories that are not archived and have had no push in `STALE_REPOS_DAYS` days (a repository variable, default 180; a
repository never pushed counts from its creation). It shows each one's last push and owner team (from `config/repos/`). It
archives nothing. The issue closes with a comment once the list is empty. The check is off until the nightly drift check
is on (`TF_DRIFT_ENABLED=true`, [live drift](daily-check.md#live-drift)).

## Where the list comes from

The nightly drift job (`terraform.yml`, job `drift`) already holds the organisation-wide read-only App, so it runs
`scripts/stale-repos.sh` and keeps the list as the artifact `stale-repos` for 35 days. The weekly workflow reads the newest one of
the last 30 hours on `main`, with only the workflow's own token (`actions: read`, `issues: write`), and writes the issue with
`scripts/daily-issue.sh`. If the drift job did not run or could not read, the issue says there is no report.

Who made the last commit, and whether that person is still a member, needs repository Contents read, which the read-only App does
not hold ([what it holds](../design/permissions-model/apps-and-tokens.md#what-it-may-do)): in the issue those columns say
`not readable with this token`. An Owner who needs them runs `scripts/stale-repos.sh <org> <days>` with their own `gh` sign-in; it
only reads.

## What to do about the issue

For each repository, ask its owner team (the lead in `config/teams/<team>.yaml`) whether to archive it. When the last committer has
left and nobody claims the repository, ask the platform team's channel with a date, and archive what nobody claims by then.

- **Archive it:** follow [archive a repository](archive-a-repository.md). Archived repositories stay readable and can be
  unarchived.
- **It stays:** say why in the issue. A repository that stays quiet on purpose, such as an exercise, keeps showing in the list.

To see the list sooner than Monday, run **Stale repositories** by hand on the Actions tab. It reads the last night's report.

## When it fails

| Symptom | Likely cause | What to do |
| --- | --- | --- |
| "No stale-repositories report in the last 30 hours" | the drift job did not run, or could not read the repository or member list | open the last scheduled `terraform` run; the drift job's warning says why |
| A repository shows "no file" | it is not in `config/repos/` | bring it into the files ([new repository](new-repository.md) or [sync](sync-from-live.md)) |
| "unknown (could not read)" in the last commit | the token cannot read that repository's commits (above), or the read failed | read it by hand, or wait for the next night's report |
| "empty repository" | the repository has no commit | archive it, or ask the owner team why it stays |
