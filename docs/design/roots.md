# Roots

Three Terraform roots read `config/`. Each has its own state and is the only writer of what it owns, so no object has two writers.
They apply in one order, `identity`, `repos`, then `org` ([pipeline](pipeline.md)).

| Root | Owns | Reads |
| --- | --- | --- |
| `identity` | organisation membership and the Owner role, teams and their members (or their identity provider group mappings), organisation-role assignments to people and teams | `org/organization.yaml` (the membership mode), `members/`, `teams/`, `ignored-teams/`. `externals/` holds records only: an external has no GitHub resource until a repository grants them |
| `repos` | each repository (a stateful resource), its team and user grants, property values, Dependabot alerts and security updates, environments and their deployment policies | `repos/`, `template-repository.yaml` when there is one, with the people and teams it names |
| `org` | organisation settings, rulesets, property and repository-role definitions, the Actions policy and the list of repositories that run Actions | `org/`, and `actions:` in `repos/` |

State keys, the bucket and the locks: [state and saved plans](../operations/state.md).

## Order

- A team exists before a repository grants it, and a repository exists before `org` selects it: the Actions list names
  repositories by id, so running `org` first would fail every new repository that sets `actions: true`.
- A root finds what another root made by looking it up in GitHub (a team slug, a repository id), not by reading that root's state.
- The order cannot define a property or repository role and use it in the same pull request. The change check `definition-before-use`
  refuses it: define it in its own pull request first.
- Removal runs the useful way round. `repos` removes the use, then `org` removes the definition, and the cross-file rules refuse
  removing anything still named (`repository-grants-known-teams`, `ruleset-bypass-team-is-known`, `external-owner-is-a-member`).
- Identity runs before repos, so deleting a team in the same pull request as the environment or owner it protects would leave that
  protection open until `repos` applies. The change check `staged-team-removal` refuses it: replace the team there first, merge, then
  delete it ([team changes](../operations/team-changes.md#remove-a-team)).

## Identity

- **Active members only.** `identity` gives team membership and organisation roles only to members who have accepted their
  invitation (the plan job passes the organisation's member list as `active_members`, from `scripts/active-members.sh`, which reads logins
  only and fails closed on a read error or an empty list). A pending invitee has the membership and no team; the teams arrive on the first
  approved run after acceptance. Why: a team entitlement set on a pending invitation cannot be withdrawn reliably, and an
  organisation role for a person who has not joined fails.
- **Ids.** A member or external file carries `id`, GitHub's user id. `scripts/sync-from-live.py` fills it for existing files and
  `github-change` looks it up for a new person (`gh api users/<login>`). A plan fails when a file's login now resolves to another id:
  the login was renamed or released and taken by someone else, and no access is inherited by the new holder. A genuine rename is
  a reviewed pull request that renames the file and keeps the `id`.
- **Membership mode.** `organization.membership` in `config/org/organization.yaml` is `files` or `identity-provider`. With `files`
  the member files are the membership and the team members. With `identity-provider` (Enterprise Managed Users) the identity
  provider owns who is in the organisation and in which group: `identity` manages no membership and no team members, and a team that
  names an `idp_group` is mapped to that group ([members](permissions-model/members.md), [teams](permissions-model/teams.md)).
  With `files` and `team_sync: true` (team synchronization), a team that names `team_sync_groups` is linked to those groups and
  GitHub fills it, so `identity` manages no team members for it ([members](permissions-model/members.md#team-synchronization)).
- **Spelling.** A grant key in a repository's `users:` equals an identity file's name, and the file's name is GitHub's canonical login
  (`repository-user-is-known`). GitHub compares logins case-insensitively and the provider does not, so a different case would add
  and remove the same person.

## Repositories

- **Stateful, with a narrow reach.** `repos` reconciles `name` and `archived` and nothing else on the repository itself:
  descriptions, topics and settings stay as the owning team set them. Visibility stays an Owner's step in GitHub. Dependabot is its own
  resource, so the repository does not carry `vulnerability_alerts`.
- **`prevent_destroy`.** Removing a file never deletes a repository: the plan stops. Deleting is an Owner's act in GitHub
  ([repository lifecycle](lifecycles/repository.md)); the state is released afterwards ([release from state](../operations/release-from-state.md)).
- **Bound to its id.** A file without `id` may be created. A file with an `id` whose repository is missing, or whose name now resolves to
  another id, fails the plan: a repository that disappeared is never re-created from the template. A repository the pipeline
  creates is bound by the next `sync-from-live.py` pull request, and hygiene lists unbound ones. Until then an impostor who deletes and
  re-creates the new repository is not caught ([limits](../operations/known-limitations.md#unbound-repo-window)).
- **Archived is read-only.** A change that sets `archived: true` changes nothing else, and an archived repository gets no
  Dependabot or environment change (`archived-repository-has-no-dependabot`). Unarchiving is a step in GitHub for an admin of the
  repository (the platform team or an Owner): the provider documents it as unsupported.
- **Creation.** A new file creates the repository from the template named in `config/template-repository.yaml`. The `repos` apply
  then runs a script, outside the state, for the repositories its plan created: it puts the owner team into the template's
  CODEOWNERS on a branch and opens the owner pull request, and skips a repository that already has the owner line, the branch or
  the pull request. The plan summary lists it. The App never pushes to a protected branch. Without that file (it is optional) the
  repository is created with an initial commit, the script does nothing and the plan summary says so; the owner line in CODEOWNERS
  is then the team's own step. A setting the organisation enforces is not sent: web commit sign-off while the organisation requires
  it, and forking on a private or internal repository while the organisation does not allow forking them
  (`config/org/settings.yaml`; without that file, neither is sent). GitHub refuses that write even of the same value, after it has
  created the repository, which would leave the repository tainted in state
  ([state](../operations/state.md#when-something-goes-wrong)). The repository gets the organisation's value.
- **Environments.** Who owns a repository's environments, and what each mode does to them, is in
  [repository access](permissions-model/repository-access.md#environments-secrets-and-webhooks). Two mechanics live here. A declared
  environment whose name already exists live is imported by the plan job (it finds them the way new repositories are found): the
  provider's create is a PUT, which would silently overwrite a team's reviewers and protections. Handing environments to a team, or
  stopping to manage a repository, releases them from state without deleting anything
  ([release from state](../operations/release-from-state.md)).

## Grants and names

- `access:` and `users:` in a repository's file are every explicit grant. A member's file lists the teams they join and nothing
  about repositories ([lifecycles](lifecycles/user.md)).
- Renaming a repository starts in GitHub: provider 6.13.0 replaces the environments, collaborators, property values and deployment
  policies of a repository whose name changes to one that does not yet resolve to the same id ([rename](../operations/rename-a-repository.md)).
