# Organisation baseline

What every member gets from being in the organisation, before any team or repository grant: nothing but the ability to be
granted something. Members cannot change the shape of the organisation on their own; the pipeline does that from reviewed files.

## Settings

| Setting | Value | Why |
| --- | --- | --- |
| Base repository permission | `none` | Access comes from a repository's file only |
| Members can create repositories | Off, for public, private and internal | Repositories are created by the pipeline from a file |
| Members can delete or transfer repositories | Off | Only Owners; deleting a file never deletes a repository |
| Members can change repository visibility | Off | Visibility is in the repository file |
| Repository admins can invite outside collaborators | Off | Externals come from `config/externals/` only; the pipeline App still adds them |
| Members can create teams | Off | A team is a reviewed file with a naming check ([naming](../conventions/naming.md)) |
| Forking of private repositories | Off | A fork leaves the organisation's controls |
| Two-factor authentication | Required, secure methods only | Every account is a path into the code and its history |
| SAML SSO | On, through the enterprise's identity provider | Ties a login to a company identity and ends the session when the identity ends ([members](members.md)) |
| IP allow list | On | Limits where the API and Git can be reached from. The pipeline runs on a runner with a fixed egress IP, which it admits |
| Web commit sign-off | Required | Every commit made in the browser carries its author's sign-off |

## Visibility

A new repository is `private`. `internal` (every member of the enterprise can read it) and `public` are exceptions with a
reason in the repository's file; the policy allows `private` and `internal` and refuses `public`. Broad read, when a group needs
it, is a team such as `engineering-readonly` with `pull` on a listed set of repositories, never the base permission, so
sensitive repositories and contractors stay out.

## Actions

| Setting | Value | Why |
| --- | --- | --- |
| Actions can create and approve pull requests | Off | Otherwise a job with `pull-requests: write` approves its own change |
| Default `GITHUB_TOKEN` | Read-only | A workflow asks for write per job |
| Which actions may run | GitHub's, verified creators', and a reviewed list | A third-party action runs with the job's token and secrets |
| SHA pinning | Required | A tag can be moved to new code; a commit SHA cannot |
| Organisation Actions secrets, variables and runners | Managed by the platform team | The `ci_cd_admin` role is held by no team but the platform team, if by any ([Owners](org-owners.md)) |

## Secret scanning

The `secret-scan` ruleset is where the organisation's own scan (a workflow in a repository it chooses, for example gitleaks or
trufflehog) is required, on every repository whose `secret_scanning` property is `true`; `terraform/repo-create` keeps the
property on for new repositories. The workflow is commented out in `config/org/rulesets/secret-scan.yaml` until that
repository exists. Only Owners can change the property, so a repository admin cannot switch the scan off, and keeping `admin`
to one team ([repository access](repository-access.md)) closes the rest.

## As code

The `settings` and `actions` sections of `config/org/organization.yaml` are applied by `terraform/org`
(`github_organization_settings`, the Actions permissions and the default workflow permissions). A section that is absent is not
managed. One that is present writes every field, and a field it leaves out takes the provider's default, so a section starts
from `scripts/export-org.sh` and then changes one field per pull request. The table above is a target to reach in such pull
requests, not what the commented example applies. Two-factor authentication, SAML SSO and the IP allow list are not in the
provider's settings resource and stay with an Owner.

Destroying either resource resets the organisation (a placeholder billing email; Actions open to every repository and action),
so both refuse to be destroyed. `terraform/org/settings.tf` says how to stop managing one.

If the organisation is on Enterprise Managed Users, `membership: identity-provider` hands accounts and team membership to the
identity provider ([members](members.md)).
