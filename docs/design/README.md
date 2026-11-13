# Design: the GitHub organisation

How the organisation works: who reaches what, how people and grants come and go, and how things are named. The pages in
`permissions-model/`, `lifecycles/` and `conventions/` describe it as it works, each fact said once.

The files in `config/`, the schemas and the policy implement the target; [`../operations/`](../operations/README.md) says how to
make each change, and how the pipeline is set up.

## The model in one picture

```mermaid
flowchart LR
  O["Owners<br/>2 or 3, named"] -->|"everything"| ORG(("Organisation"))
  R["Organisation-role teams<br/>security managers"] -->|"by role, left alone<br/>(ignored-teams/)"| REPO
  M["Member<br/>members/&lt;login&gt;.yaml"] -->|"teams:"| T["Team<br/>teams/&lt;slug&gt;.yaml"]
  T -->|"access: in the repository file"| REPO["Repository<br/>repos/&lt;name&gt;.yaml"]
  X["External collaborator<br/>externals/&lt;login&gt;.yaml<br/>reason, owner, expiry"] -->|"repos:, direct grant"| REPO
  X -. "owner:" .-> M
  APP["Pipeline App<br/>one, no bypass"] -->|"applies config/"| ORG
  ORG --- REPO
```

- A member reaches a repository only through a team. Membership alone grants nothing (base permission `none`).
- An external is never in a team. Their grant is direct, on named repositories, and ends on a date.
- A repository's file is the whole list of who reaches it. Anything else found live is removed on the next apply.
- One GitHub App applies every change after a reviewed pull request and a second approval. It bypasses no ruleset
  ([Apps, tokens and deploy keys](permissions-model/apps-and-tokens.md)).

## Pages

| Folder | Page | Says |
| --- | --- | --- |
| `permissions-model/` | [Permissions model](permissions-model/README.md) | The rules: baseline, Owners, members, teams, repository access, externals, offboarding, Apps and tokens |
| `lifecycles/` | [User](lifecycles/user.md) | A member from the request to the day they leave, and what Terraform and GitHub do at each step |
| | [External collaborator](lifecycles/external-collaborator.md) | The same for someone outside the organisation, including expiry |
| `conventions/` | [Naming](conventions/naming.md) | Repository and team names, and the custom properties every repository carries |
