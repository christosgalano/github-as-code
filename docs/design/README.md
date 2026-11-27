# Design: the GitHub organisation

How the organisation works: who reaches what, how people and grants come and go, and how things are named. The pages in
`permissions-model/`, `lifecycles/` and `conventions/` describe it as it works, each fact said once; [roots](roots.md) and
[pipeline](pipeline.md) say how the configuration is applied.

The files in `config/`, the schemas and the policy implement the target; [`../operations/`](../operations/README.md) says how to
make each change, and how the pipeline is set up.

## The model in one picture

```mermaid
flowchart LR
  O["Owners<br/>2 or 3, named"] -->|"everything"| ORG(("Organisation"))
  R["Organisation-role teams<br/>security managers"] -->|"by role, left alone<br/>(ignored-teams/)"| REPO
  M["Member<br/>members/&lt;login&gt;.yaml"] -->|"teams:"| T["Team<br/>teams/&lt;slug&gt;.yaml"]
  T -->|"access: in the repository file"| REPO["Repository<br/>repos/&lt;name&gt;.yaml"]
  X["External collaborator<br/>externals/&lt;login&gt;.yaml<br/>reason, owner, review date"] -->|"users: in the repository file"| REPO
  X -. "owner:" .-> M
  APP["Pipeline Apps<br/>read-only plans, elevated applies<br/>no bypass"] -->|"applies config/"| ORG
  ORG --- REPO
```

- A member reaches a repository only through a team, or through an organisation role a team holds, which reaches every repository.
  Membership alone grants nothing (base permission `none`). `all_repo_admin` is never a team's: it goes to each person in their own file.
- An external is never in a team. Their grant is direct, on named repositories, in each repository's file, and is reviewed on a date
  that removes nothing ([dates](permissions-model/dates.md)).
- A repository's file is the whole list of who reaches it. Anything else found live is removed on the next apply.
- A read-only GitHub App plans every pull request; an elevated one applies the exact plan a platform team approver read, root by
  root ([pipeline](pipeline.md)). Neither bypasses a ruleset ([Apps, tokens and deploy keys](permissions-model/apps-and-tokens.md)).

## Pages

| Folder | Page | Says |
| --- | --- | --- |
| | [Roots](roots.md) | The three Terraform roots, what each owns, and how they depend on each other |
| | [Ruleset scope](rulesets.md) | Organisation, group and repository rules, and required CI checks |
| | [Pipeline](pipeline.md) | Plan on the pull request, saved plans, the approvals and the order of the applies |
| `permissions-model/` | [Permissions model](permissions-model/README.md) | The rules: baseline, Owners, members, teams, repository access, externals, dates, offboarding, Apps and tokens |
| `lifecycles/` | [User](lifecycles/user.md) | A member from the request to the day they leave, and what Terraform and GitHub do at each step |
| | [External collaborator](lifecycles/external-collaborator.md) | The same for someone outside the organisation, including expiry |
| | [Repository](lifecycles/repository.md) | A repository from creation to archive, rename and deletion |
| `conventions/` | [Naming](conventions/naming.md) | Repository and team names, and the custom properties every repository carries |
| | [Merging](conventions/merging.md) | How a change reaches `main`: one pull request, one approval, one apply |
