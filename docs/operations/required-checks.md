# Require CI checks before merging

Use a repository's `merge:` block for checks unique to that repository. The [ruleset design](../design/rulesets.md) describes where shared
checks belong.

## Add a check

1. Find the exact check context on a successful pull request. Confirm the job reports for every pull request to the protected branch,
   including when its expensive steps have nothing to run. Account for workflow path filters, skipped workflows and renamed jobs.
2. Set `actions: true` and add the block below to the repository file. List extra branches only when the same checks report there.
3. Review the `repos` plan. Confirm the context, App, target branches and Owner bypass. Merge, approve the saved plan and confirm the check
   is required on the next pull request.

```yaml
merge:
  required_checks:
    - context: Build
      app: github-actions
    - context: Unit tests
      app: github-actions
  branches: [~DEFAULT_BRANCH]
  up_to_date: false
```

Rename or replace a check in two steps. Publish the new context while the old check still reports, then update the ruleset. Retire
the old check once the new context is required. To retire the entire managed ruleset, remove `merge:` and verify the planned deletion.
Remove it in a separate applied change before [archiving the repository](archive-a-repository.md).

## Take over an existing ruleset

Record its GitHub ruleset ID in `merge.ruleset_id`. Confirm the plan imports the existing ruleset into
`github_repository_ruleset.merge` with ID `<repository>:<ruleset-id>`. Compare the live rules, branches, reporting Apps and bypass
actors. Confirm another active ruleset already applies any rule the import would drop. An Owner reads the live bypass actors because
the preview App cannot see them. Keep the ID in the file so the import remains reproducible after a state recovery.

## Protect the control repository

Copy the following example to `config/org/rulesets/control-required-checks.yaml` and replace the repository name with the value in
`policy/data/limits.yaml`. Keep the context `checks` for the shipped workflow. If you change the workflow, use the contexts it actually
reports and update `limits.control_checks`.

```yaml
name: Control repository required checks
enforcement: active
target: branch
branches: [~DEFAULT_BRANCH]
repositories:
  names: [github-as-code]
bypass:
  - actor_type: OrganizationAdmin
    bypass_mode: pull_request
rules:
  required_status_checks:
    checks:
      - context: checks
        integration_id: 15368
    do_not_enforce_on_create: true
```

Review and apply the organisation rule, then set `limits.enforce_control_checks: true` to make gaps fail policy. During initial setup,
follow the [pipeline setup](pipeline.md) to protect the repository before the first managed apply.
