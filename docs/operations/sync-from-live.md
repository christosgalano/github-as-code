# Mirror the organisation into config/

`config/` describes the organisation as it is, so an apply changes only what a pull request asks for. When something is changed in
GitHub's pages instead, the files and GitHub disagree, and the next plan shows it as drift.
[`scripts/sync-from-live.py`](../../scripts/sync-from-live.py) reads the organisation and writes the difference back into
`config/`, so it can be reviewed, kept or undone. It also fills the `id` of every file when an organisation is adopted
([adopt the organisation](adopt-the-organisation.md), which also has `scripts/export-org.sh` for the first write).

## Flow

1. Check for drift. Nothing is written; the exit code is 1 when a file would change or is stale:

   ```sh
   python3 scripts/sync-from-live.py --check
   ```

2. On a branch, write it. It needs `gh` (logged in) and `conftest`:

   ```sh
   python3 scripts/sync-from-live.py            # creates and updates
   python3 scripts/sync-from-live.py --prune    # and deletes files for what no longer exists
   ```

   The report lists what the token could not read and what the files cannot express: both are left as they are.
3. Read the diff. A new repository gets an owner team picked from its grants (the highest, leaving out teams granted across many
   repositories): the owner team confirms it. A new public repository gets a placeholder `exception` to replace with the reason.
   A new external has no reason, owner or review date yet: their owner fills them in. A file that has an `id` which GitHub now
   resolves differently is reported as an id mismatch and `--check` fails: a login was renamed or reused, so do not overwrite it
   ([roots](../design/roots.md#identity)).
4. Run `pre-commit run --all-files` and `scripts/check-config.sh`. A failure names something done by hand that the model does not
   allow, such as a direct grant to a member. Undo it in GitHub, or turn it into what the model allows (a team grant, an external
   file with a reason), and run the script again. Do not add it to `policy/data/ignores.yaml` unless the team decides it stays for
   now ([how ignores work](ignore-and-exceptions.md)).
5. Open the pull request. Its plan shows no change for what was mirrored.

## What it writes, and what it keeps

GitHub's facts are overwritten from GitHub. What only people know is kept from the existing file. A file whose content is already
right is not touched; one that changes keeps its leading comments.

| Kind | From GitHub | Kept |
| --- | --- | --- |
| Member | `id`, role, organisation roles, teams | `email`, `type`, `company`, `ends` |
| Team | name, description, notifications, organisation roles; for a file that names them, `team_sync_groups` or `idp_group` (so `--check` finds groups changed in GitHub and never recorded) | |
| Repository | `id`, description, visibility, `archived` (written only when true), team grants, `users:` (direct grants, with pending invitations), property values, `actions` | `team` (the owner), `exception`, `exception_ends`, `environments`, `dependabot`, `merge`, `settings` |
| External | `id`; a file for each outside collaborator or invitee | `company`, `reason`, `owner`, `review_due` (an old `expires` becomes `review_due`) |
| Organisation | properties, rulesets, settings, the Actions policy; Owners added to `policy/data/owners.yaml` | `repository-roles/`; `actions.yaml` until GitHub runs an allowlist |

An `id` already in a file is never overwritten. Sync also binds a repository the pipeline created: it writes its `id`.

It never edits `config/apps/`, `config/ignored-teams/`, `legacy.yaml` or `ignores.yaml`.

## What the token needs

| Read | Needs | Without it |
| --- | --- | --- |
| Organisation rulesets | `admin:org` (an Owner) | `--rulesets <file>`, the `rulesets.json` that [`owner-read.sh`](../../scripts/owner-read.sh) writes |
| Organisation settings, the Actions policy | an Owner | `config/org/settings.yaml` is not written; `actions.yaml` is kept |
| A repository's collaborators | `push` on it | that repository gets no new file; an existing file keeps the grants that could not be read |
| A repository's `actions` | admin on it | the file's value is kept |
| A team's `team_sync_groups` or `idp_group` | organisation Members write (an Owner) | the file's groups are kept, and reported as not compared |

Run it as an Owner for a complete mirror. Teams outside the organisation (enterprise teams), settings and ruleset options the
provider cannot set, and teams with no members are reported and never written.
