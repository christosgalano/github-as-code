# Groups: a rule shared by a set of repositories

Use this when several repositories must follow the same rule (the same CI checks, a stricter review) and the rule is not the same
for every repository. Why rules sit where they do, and what every group needs: [ruleset scope](../design/rulesets.md#groups).

A group has three parts:

| Part | File | Written by | Example |
| --- | --- | --- | --- |
| A property, one value per group | `config/org/properties/<property>.yaml` | `org` | `branch_protection.yaml`, values `standard` and `strict` |
| An organisation ruleset that selects one value | `config/org/rulesets/<name>.yaml` | `org` | `branch-protection-strict.yaml`, selects `branch_protection: strict` |
| The value in each member's file | `config/repos/<repository>.yaml`, under `properties:` | `repos` | `branch_protection: strict` |

## Pick the change

| You want to | Do | Pull requests |
| --- | --- | --- |
| Put a repository in a group that exists | [join a group](#join-a-group) | 1 |
| Take a repository out of a group | [leave a group](#leave-a-group) | 1 |
| A new kind of group (a shared CI, a code scanning rule) | [add a property](#add-a-property) | 2: the property and its ruleset, then the members |
| A new group of a kind that exists | [add a value](#add-a-value-to-a-property) | 2: the value and its ruleset, then the members |
| Change what a group requires | [change a group's rule](#change-a-groups-rule) | 1, for every member at once |
| Move a check from a repository's `merge:` to a group | [move a check to a group](required-checks.md#move-a-check-to-a-group) | 2 |
| Remove a group | [retire a group](#retire-a-group) | 2: the members leave, then the value and its ruleset go |

Every change follows the [moving rules](../design/rulesets.md#moving-a-rule-between-levels): `repos` applies before `org`, so a
definition comes before its use and a new rule before the removal of the old. A group that makes a team's rules stricter needs its
lead's agreement, linked in the change record, and the team told before the members join. A property or ruleset change waits for
`org`'s approval after the merge, a value in a repository's file for `repos`' ([review and approve](review-and-approve.md)).

## Join a group

Example: `acme-api` joins the strict branch protection.

1. **Check the repository can meet the rule.** For a group whose ruleset requires a check, the repository has `actions: true` (turn
   it on in an earlier pull request, [Actions](actions.md#let-a-repository-run-actions)) and its workflow reports the check on every
   pull request to the branches in scope: read the workflow, and open a recent pull request to each kind of branch.
2. **Read the rules GitHub applies now** on the default branch and every release and hotfix branch, to compare after
   ([`scripts/rules-snapshot.sh`](../../scripts/README.md); other prefixes with `BRANCH_PREFIXES`):

   ```sh
   scripts/rules-snapshot.sh acme acme-api > before.json
   ```

3. **Set the value** in the repository's file:

   ```yaml
   # config/repos/acme-api.yaml
   properties:
     branch_protection: strict
   ```

4. **Open the pull request.** The `repos` plan shows the property value changed or created, and nothing else.
5. **After the `repos` apply** the organisation ruleset applies at once. Take the snapshot again into `after.json` and compare:
   `diff <(jq -S . before.json) <(jq -S . after.json)`. Each branch in scope lists the group's rules, from the organisation ruleset
   (`ruleset_source_type: Organization`), and nothing else changed. For a check, open a pull request and see it report.
6. **Remove what the group replaces.** A repository ruleset or classic protection a team made in GitHub for the same rule is not in a
   file: a repository admin or an Owner deletes it in GitHub once step 5 holds, and the change record says so.

## Leave a group

Remove the value from the repository's file, or set another one. At the `repos` apply the organisation ruleset stops applying to it.
A property with a `default` keeps the repository in the group that default selects. If the repository must keep part of the rule, add
that first (a `merge:` block, [required checks](required-checks.md)), in an earlier pull request.

## Add a property

For a kind of rule no property covers yet. Name the property for the kind of rule, a lowercase noun (`ci`, `review`), and each value
for what it selects (`backend-shared`, `two-approvals`), and list it in
[naming](../design/conventions/naming.md#custom-properties-on-every-repository).

1. **Pull request 1, the definition.** The property and a ruleset that selects one of its values:

   ```yaml
   # config/org/properties/ci.yaml
   # yaml-language-server: $schema=../../../schemas/org-property.schema.json
   # The shared CI a repository's pull requests must pass (config/org/rulesets/<value>-ci.yaml). Only the organisation sets it.
   type: single_select
   required: false
   allowed_values:
     - backend-shared
   description: The shared CI this repository must pass before merge
   editable_by: org_actors
   ```

   ```yaml
   # config/org/rulesets/backend-ci.yaml
   # yaml-language-server: $schema=../../../schemas/org-ruleset.schema.json
   # The shared backend CI must pass before a change merges into the default branch of every repository with
   # ci: backend-shared. Owners bypass on a pull request only. The owner team's lead agreed (<link>).
   name: backend-ci
   enforcement: active
   target: branch
   branches:
     - ~DEFAULT_BRANCH
   repositories:
     property:
       name: ci
       values:
         - backend-shared
   bypass:
     - actor_type: OrganizationAdmin
       bypass_mode: pull_request
   rules:
     required_status_checks:
       checks:
         - context: Backend CI / Test
           integration_id: 15368   # GitHub Actions
       strict: false
       do_not_enforce_on_create: true
   ```

   Leave `required: false` and no `default`: a default puts every repository that does not set the property into the group. The
   ruleset selects no repository yet, so nothing changes. After the merge, `org` plans the property and the ruleset created.
2. **Pull request 2 onwards, the members:** [join a group](#join-a-group), one repository first, then the rest.

## Add a value to a property

Example: the frontends share a CI too.

1. **Pull request 1, the definition.** Add the value to `allowed_values` (`frontend-shared` in `config/org/properties/ci.yaml`) and a
   ruleset that selects it, shaped as in [add a property](#add-a-property). After the merge, `org` plans the property updated in place
   and one ruleset created.
2. **Pull request 2 onwards, the members:** [join a group](#join-a-group).

## Change a group's rule

A change to a group's ruleset reaches every member at the `org` apply, and the `org` plan shows one ruleset updated in place.

- **Adding a check, a branch or an approval** makes every member stricter: check that each member reports the check on every branch
  in scope (or can meet the rule), read its rules before, and tell the owner teams before the merge.
- **Removing one** loosens every member: the change record says why, and who agreed.

## Retire a group

1. **Pull request 1:** remove the value from every member's file (each [leaves](#leave-a-group)). Add first what a member must keep.
2. **Pull request 2:** delete the ruleset file, and the value from `allowed_values`. `org` plans the ruleset destroyed and the
   property updated in place. When it was the property's last value, leave that value in `allowed_values`, unused: `org` never
   destroys a property (it keeps `prevent_destroy`, and the plan gate refuses it), and taking one out of management is a `removed`
   block of its own ([org root](../../terraform/org/README.md#what-prevent_destroy-guards)).

## When it fails

| Symptom | Cause | Fix |
| --- | --- | --- |
| `422 Actor doesn't have permissions to edit properties` (`repos` apply) | the `repos` apply token cannot set a value of a property only the organisation may set (`editable_by: org_actors`) | its token needs `organization_custom_properties: write` ([apps and tokens](../design/permissions-model/apps-and-tokens.md)) |
| Every pull request in a member waits on a check ("Expected") | the check does not report on that branch or pull request | fix the workflow's trigger, or take the repository out of the group |
| A branch is not covered | its name does not match a pattern (a deeper `release/...`) | add the pattern ([branch patterns](../design/rulesets.md#groups)) |

A policy rule or plan gate that refuses a group change, with its fix: [checks](checks.md).
