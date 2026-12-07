# Let something through: ignores, legacy names and exceptions

The policy blocks what the model does not allow. Five mechanisms let something through anyway. Use the narrowest one, and give a
reason in the pull request. Only the first two are lists that exist for debt; they only shrink, and the change check `debt-only-shrinks`
refuses a pull request that adds to either ([checks](checks.md#change-checks)).

| Mechanism | Lets through | Where | When to add |
| --- | --- | --- | --- |
| Known-debt ignore | a failing cross-file rule, for example `member-has-no-direct-grants` | `policy/data/ignores.yaml` | not for new files; see [rules](#rules) |
| Legacy name | a repository or team name that breaks the naming rules | `policy/data/legacy.yaml` | never for a new name |
| Exception | a public repository, a setting that overrides a default, an external's `maintain`, a team's `admin` | `exception` (and `exception_ends`) in the repository or external file | when there is a reason and, for `admin`, an end date |
| Ignored team | a team whose grants come from an organisation role, so Terraform leaves its repository grants alone | `config/ignored-teams/<slug>.yaml` with a `reason` | a team holding `security_manager` or another role that reaches every repository |
| Review date | nothing: it reminds people to look again | `review_due` (external), `ends` (contractor member), `exception_ends` | always for externals and contractors ([dates](../design/permissions-model/dates.md)) |

## How an ignore works

`ignores.yaml` lists problems of the rules that look across files (`policy/github/access`). A problem message is
`<rule>: <subject>`; an entry is that message split in two, and it must match the whole message:

```yaml
ignores:
  access:
    - rule: member-has-no-direct-grants
      subject: example-user on example-repo has admin
```

What the policy then does:

- **The problem stops blocking** and shows as a warning, `ignored (known debt): ...`, on every run.
- **A changed problem blocks again.** `example-user on example-repo has admin` does not cover `... has maintain` or another repository,
  because the whole message must match.
- **An entry that matches nothing is advisory**: `stale ignore, remove it`. The list only shrinks, so remove the entry when the
  problem is fixed.
- Per-file rules (the naming rules, for example) are not in this list. Their way out is `legacy.yaml` or an `exception`.

To see what a run reports, `scripts/check-config.sh` prints each failure as `FAIL - Combined - github.access - <rule>: <subject>`;
copy the `<rule>: <subject>` part after `github.access -` and split it at the first colon.

## How a legacy name works

`legacy.yaml` lists repository and team names from before the naming convention. A listed name skips the naming rules and shows a
warning; it still has to use letters, digits and single `-` or `_`, and stay within GitHub's length limit. When a listed name
already follows the rules, the policy asks for it to be removed. Renaming is the real fix, then remove the entry: a repository as in the
[repository lifecycle](../design/lifecycles/repository.md#rules), a team as in [teams](../design/permissions-model/teams.md#add-change-remove).

## Rules

1. **Fix the file, not the policy.** A new file or a new grant never goes into `ignores.yaml` or `legacy.yaml` to pass. Use the
   model: a team grant instead of a direct one, a name that follows the convention.
2. **The lists were filled once**, when `config/` first mirrored GitHub, and only shrink. The one way to add after that is a
   decision by the team that something already live stays for now (for example after
   [mirroring](sync-from-live.md) shows a grant made by hand): say so in the pull request, name who decided, and add a follow-up
   to fix it. Never add to hide a mistake in a pull request.
3. **Prefer an exception to an ignore** when the thing is meant to be that way: a reason in the file is read in the pull request
   and follows the repository. An ignore means "wrong, not fixed yet".
4. **Dates and reasons are required** where the schema says so: an exception is a reason, not a flag, and a team's `admin` also
   needs `exception_ends`. A date never removes access ([dates](../design/permissions-model/dates.md)); the
   [daily check](daily-check.md) lists what is due or past, and a person settles it.

## Remove an entry

1. Fix the thing in `config/` (and in GitHub, through the pipeline).
2. Run `scripts/check-config.sh`: the entry shows as `stale ignore, remove it`.
3. Delete the entry, run `pre-commit run --all-files` and `scripts/check-config.sh`, and open the pull request.

## Add an ignored team

Only for a team that holds an organisation role reaching every repository (the policy asks for it as
`org-role-team-is-ignored`). Copy [`config/templates/ignored-team.yaml`](../../config/templates/ignored-team.yaml) to
`config/ignored-teams/<slug>.yaml` and fill in `slug` and `reason`, with an owner and a review date (`ignored-team-has-owner-and-review`
warns without them). No repository file may grant it; `repos` then passes the team to the provider as `ignore_team`, so its grants are left as they are. After the first import the plan shows one change per
repository, `team` moving to `ignore_team`: it is an artefact and the apply never touches the team.
