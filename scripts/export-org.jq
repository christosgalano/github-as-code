# Turns what scripts/export-org.sh read from GitHub (one JSON document, the input) into the files of config/ and a report.
# Output: {files: [{path, text}], report: "<markdown>"}, paths relative to the export directory. Pure: no calls, so scripts/tests/export-org-test.sh runs
# it on a fixture. Arguments: $legacy ({repositories, teams}: names that break the naming rules) and $owner_property (the
# organisation property that names a repository's owner team, if the organisation has one).

# YAML, block style. A string is written bare only when YAML would read it back as the same string.
def q:
  if type != "string" then tojson
  elif test("^[A-Za-z0-9_~./][A-Za-z0-9_ ~./@*-]*$")
    and (test("^(true|false|yes|no|on|off|null|y|n|~)$"; "i") | not)
    and (test("^[0-9.+-]+$") | not)
    and (test("^[0-9]+[-:]") | not)
    and (test(" $") | not)
  then .
  else tojson end;

def yaml_lines($i):
  if type == "object" then
    [to_entries[] | .key as $k | .value |
      if (type == "object" or type == "array") and length > 0 then ["\($i)\($k | q):"] + yaml_lines($i + "  ")
      elif type == "object" then ["\($i)\($k | q): {}"]
      elif type == "array" then ["\($i)\($k | q): []"]
      else ["\($i)\($k | q): \(q)"] end
    ] | add // []
  elif type == "array" then
    [.[] |
      if (type == "object" or type == "array") and length > 0 then
        yaml_lines($i + "  ") as $l | ["\($i)- \($l[0] | ltrimstr($i + "  "))"] + $l[1:]
      else ["\($i)- \(q)"] end
    ] | add // []
  else [q] end;

def to_yaml: yaml_lines("") | join("\n") + "\n";

def drop_nulls: with_entries(select(.value != null and .value != ""));

# A file under config/, with the schema line editors use: the path is relative to config/, so the schemas are one level more up.
def file($path; $schema; $content):
  {path: "config/\($path)", text: ("# yaml-language-server: $schema=\("../" * ($path | split("/") | length))schemas/\($schema).schema.json\n" + ($content | to_yaml))};

# GitHub's role names and the permission levels of the files.
def permission:
  {"read": "pull", "pull": "pull", "triage": "triage", "write": "push", "push": "push", "maintain": "maintain", "admin": "admin"}[.];

def rank: {"pull": 1, "triage": 2, "push": 3, "maintain": 4, "admin": 5}[.] // 0;

def slugify: ascii_downcase | gsub("[^a-z0-9]+"; "-") | ltrimstr("-") | rtrimstr("-");

def bullets($items): if ($items | length) == 0 then "- none" else $items | map("- " + .) | join("\n") end;

. as $raw
| ($raw.identity_provider == true) as $idp
| ($raw.member_logins = ($raw.members | map(.login))) as $raw
# Teams the files leave alone, with why: a team that holds an organisation role reaches repositories by the role, and an
# enterprise team (slug ent:<name>) belongs to the enterprise, not the organisation.
| (($raw.org_role_teams // [] | map({key: .slug, value: "holds the organisation role \(.role), which reaches repositories by itself"}))
    + [$raw.teams[] | select(.slug | startswith("ent:")) | {key: .slug, value: "an enterprise team: the enterprise manages it and its grants"}]
    | from_entries) as $ignored
| ($raw.teams | map(select($ignored[.slug] == null) | .slug)) as $managed_team_slugs
| ($raw.teams | map({key: (.id | tostring), value: .slug}) | from_entries) as $team_by_id
| ($raw.repos | map({key: (.id | tostring), value: .name}) | from_entries) as $repo_by_id

# Organisation properties: the types the files support. Others are reported and left out, values included.
| ($raw.properties_schema // []) as $schema_all
| ($schema_all | map(select(.value_type | IN("string", "single_select", "true_false")))) as $props
| ($props | map({key: .property_name, value: .value_type}) | from_entries) as $prop_types
| ($raw.property_values // [] | map({key: .repository_name, value: (.properties // [])}) | from_entries) as $values

| ($raw.repos | map(select((.archived or .unreadable) | not))) as $active

# Repositories.
| [$active[] |
    . as $r
    | ([.teams[] | select($ignored[.slug] == null) | {slug, permission: ((.role_name // .permission) | permission)} | select(.permission != null)]) as $grants
    | ([.teams[] | select($ignored[.slug] == null) | select(((.role_name // .permission) | permission) == null) | "\(.slug) (\(.role_name // .permission))"]) as $custom
    | ($values[$r.name] // [] | map(select($prop_types[.property_name] != null and .value != null)
        | {key: .property_name, value: (if $prop_types[.property_name] == "true_false" then (.value == "true") else .value end)})
        | from_entries) as $properties
    | ($grants | map(select(.permission == "admin"))) as $admins
    | ($grants | map(.permission | rank) | max // 0) as $top
    | ($grants | map(select((.permission | rank) == $top))) as $highest
    | (
        if ($properties[$owner_property] // null) as $p | $p != null and ($grants | any(.slug == $p)) then {team: $properties[$owner_property], how: "the \($owner_property) property"}
        elif ($admins | length) == 1 then {team: $admins[0].slug, how: "the only admin team"}
        elif ($highest | length) == 1 then {team: $highest[0].slug, how: "the only team with the highest permission"}
        else {team: null, how: null} end
      ) as $owner
    | {
        name,
        description,
        visibility,
        owner: $owner,
        custom: $custom,
        externals: [.collaborators[] | select(.login | IN($raw.member_logins[]) | not) | {login, permission: ((.role_name | permission) // .role_name)}],
        direct_members: [.collaborators[] | select(.login | IN($raw.member_logins[])) | .login],
        pending: [.collaborators[] | select(.pending == true) | .login],
        file: ({name, description, team: $owner.team, visibility, access: ($grants | map({key: .slug, value: .permission}) | from_entries), properties: $properties} | drop_nulls)
      }
  ] as $repos

# Externals: outside collaborators, with the repositories they reach.
| ([$repos[] | .name as $n | .externals[] | {login, repo: $n, permission}] | group_by(.login | ascii_downcase)
    | map({login: .[0].login, repos: (map({key: .repo, value: .permission}) | from_entries)})) as $externals

# Teams, and who is in them.
| [$raw.teams[] | select($ignored[.slug] == null) |
    {slug, name, description: (.description // ""), notifications: (if .notification_setting == "notifications_disabled" then "notifications_disabled" else null end), idp_group: (if $idp then .idp_group else null end)} | drop_nulls] as $team_files
| ([$raw.teams[] | .slug as $s | .members[]? | {login, slug: $s, role}] | group_by(.login)
    | map({key: .[0].login, value: (map(select(.slug | IN($managed_team_slugs[])) | {key: .slug, value: .role}) | from_entries)}) | from_entries) as $member_teams

# Rulesets: those every field of which the files can say. The others are reported, with what stopped them.
| [$raw.rulesets // [] | .[] |
    . as $rs
    | (.conditions // {}) as $c
    | ([
        (if .target | IN("branch", "tag") | not then "target \(.target)" else empty end),
        (if ($c.ref_name.exclude // []) | length > 0 then "excludes refs" else empty end),
        (if $c.repository_id then "targets repositories by id" else empty end),
        (if ($c.repository_property.include // []) | length > 1 then "targets more than one property" else empty end),
        (if ($c.repository_property.exclude // []) | length > 0 then "excludes by property" else empty end),
        (if $c.repository_name.protected then "protects repository names" else empty end),
        (.bypass_actors // [] | .[] | select(.bypass_mode | IN("always", "pull_request") | not) | "bypass mode \(.bypass_mode)"),
        (.bypass_actors // [] | .[] | select(.actor_type == "Team" and $team_by_id[.actor_id | tostring] == null) | "bypass by an unknown team"),
        (.rules // [] | .[] | select(.type | IN("deletion", "non_fast_forward", "creation", "update", "pull_request", "workflows") | not) | "rule \(.type)"),
        (.rules // [] | .[] | select(.type == "workflows") | .parameters.workflows[] | select($repo_by_id[.repository_id | tostring] == null) | "a required workflow in a repository it cannot see")
      ]) as $why
    | {name, why: $why,
       file: (if ($why | length) > 0 then null else
         ({
           name,
           enforcement,
           target,
           branches: ($c.ref_name.include // []),
           repositories: (
             if $c.repository_property then {property: {name: $c.repository_property.include[0].name, values: $c.repository_property.include[0].property_values}}
             elif ($c.repository_name.include // []) | index("~ALL") then ({all: true} + (if ($c.repository_name.exclude // []) | length > 0 then {exclude: $c.repository_name.exclude} else {} end))
             else ({names: $c.repository_name.include} + (if ($c.repository_name.exclude // []) | length > 0 then {exclude: $c.repository_name.exclude} else {} end)) end),
           bypass: [.bypass_actors // [] | .[] |
             if .actor_type == "Team" then {team: $team_by_id[.actor_id | tostring], bypass_mode}
             elif .actor_type == "OrganizationAdmin" then {actor_type, bypass_mode}
             else {actor_type, actor_id, bypass_mode} end],
           rules: ([.rules[] |
             if .type == "pull_request" then {key: "pull_request", value: (.parameters | {
               approvals: .required_approving_review_count,
               dismiss_stale_reviews: .dismiss_stale_reviews_on_push,
               code_owner_review: .require_code_owner_review,
               last_push_approval: .require_last_push_approval,
               thread_resolution: .required_review_thread_resolution,
               merge_methods: .allowed_merge_methods
             } | with_entries(select(.value != null)))}
             elif .type == "workflows" then {key: "required_workflows", value: [.parameters.workflows[] | {repository: $repo_by_id[.repository_id | tostring], path, ref} | drop_nulls]}
             else {key: .type, value: true} end] | from_entries)
             + (([.rules[] | select(.type == "workflows") | .parameters.do_not_enforce_on_create] | first) as $d | if $d then {required_workflows_do_not_enforce_on_create: true} else {} end)
         } | if .target == null then del(.target) else . end)
       end)}
  ] as $rulesets
| ($rulesets | map(select(.file)) | to_entries | map(.value + {key: (.value.name | slugify)})) as $ruleset_files

# The organisation file.
| ({membership: (if $idp then "identity-provider" else "files" end)}
    + (if $raw.settings.billing_email then {settings: ($raw.settings | {
        billing_email, name, description, company, blog, email, location, twitter_username,
        has_organization_projects, has_repository_projects, default_repository_permission,
        members_can_create_repositories, members_can_create_public_repositories, members_can_create_private_repositories,
        members_can_create_internal_repositories, members_can_create_pages, members_can_create_public_pages,
        members_can_create_private_pages, members_can_fork_private_repositories, web_commit_signoff_required,
        advanced_security_enabled_for_new_repositories, dependabot_alerts_enabled_for_new_repositories,
        dependabot_security_updates_enabled_for_new_repositories, dependency_graph_enabled_for_new_repositories,
        secret_scanning_enabled_for_new_repositories, secret_scanning_push_protection_enabled_for_new_repositories
      } | drop_nulls)} else {} end)
    + (if $raw.actions then {actions: ({
        enabled_repositories: $raw.actions.enabled_repositories,
        repositories: (if $raw.actions.enabled_repositories == "selected" then $raw.actions_repositories else null end),
        allowed_actions: $raw.actions.allowed_actions,
        sha_pinning_required: $raw.actions.sha_pinning_required
      } + (if $raw.actions.allowed_actions == "selected" and $raw.selected_actions then ($raw.selected_actions | {github_owned_allowed, verified_allowed, patterns_allowed}) else {} end)
        + (if $raw.workflow then {workflow: ($raw.workflow | {default_workflow_permissions, can_approve_pull_request_reviews})} else {} end)
      | with_entries(select(.value != null)))} else {} end)
  ) as $organization

| {
    files: (
      [$raw.members[] | file("members/\(.login).yaml"; "member"; ({login, role} + (if $idp then {} else {teams: ($member_teams[.login] // {})} end)))]
      + [$team_files[] | file("teams/\(.slug).yaml"; "team"; .)]
      + [$repos[] | file("repos/\(.name).yaml"; "repo"; .file)]
      + [$externals[] | file("externals/\(.login).yaml"; "external"; .)]
      + [$ignored | to_entries[] | file("ignored-teams/\(.key).yaml"; "ignored-team"; {slug: .key, reason: .value})]
      + [$props[] | file("org/properties/\(.property_name).yaml"; "org-property"; ({
          type: .value_type, required, default: (.default_value | if type == "array" then .[0] else . end),
          allowed_values, description, editable_by: .values_editable_by} | with_entries(select(.value != null))))]
      + [$ruleset_files[] | file("org/rulesets/\(.key).yaml"; "org-ruleset"; .file)]
      + [file("org/organization.yaml"; "organization"; {organization: $organization})]
      + [{path: "policy/data/legacy.yaml", text: ("# Names that predate the naming convention, from scripts/export-org.sh. Rename, then remove; never add.\n" + ({legacy: $legacy} | to_yaml))}]
      + [{path: "policy/data/owners.yaml", text: ("# The logins that may be organisation Owners, from scripts/export-org.sh.\n" + ({owners: {logins: [$raw.members[] | select(.role == "admin") | .login]}} | to_yaml))}]
    ),
    report: ([
      "# Export of \($raw.org)",
      "",
      "Read-only export by scripts/export-org.sh. Nothing in GitHub changed. The files under config/ are what the organisation looks like today, in the shapes this repository applies. Read every section below before the first plan: each item is something the apply would change, or a decision the files need from a person.",
      "",
      "## What was exported",
      "",
      "| Kind | Count |",
      "| --- | --- |",
      "| Members (\(if $idp then "records only: the identity provider owns membership" else "applied" end)) | \($raw.members | length) |",
      "| Teams | \($team_files | length) |",
      "| Repositories (archived and unreadable left out) | \($repos | length) |",
      "| External collaborators | \($externals | length) |",
      "| Ignored teams (organisation roles, enterprise teams) | \($ignored | length) |",
      "| Organisation properties | \($props | length) |",
      "| Organisation rulesets | \(if $raw.rulesets == null then "no (needs an Owner)" else "\($ruleset_files | length) of \($raw.rulesets | length)" end) |",
      "| Organisation roles | \(if $raw.org_role_teams == null then "no (needs an Owner)" else "yes" end) |",
      "| Organisation settings | \(if $organization.settings then "yes" else "no (billing email not readable: needs an Owner)" end) |",
      "| Actions permissions | \(if $organization.actions then "yes" else "no (needs an Owner)" end) |",
      "",
      "## Needs a decision before the first plan",
      "",
      "### Repositories with no owner team",
      "",
      "No \($owner_property) property, no single admin team, and no single team with the highest permission. Set `team:` (and grant it in `access:`).",
      "",
      bullets([$repos[] | select(.owner.team == null) | .name]),
      "",
      "### Owner teams that were guessed",
      "",
      "Check each: the owner team answers for the repository.",
      "",
      bullets([$repos[] | select(.owner.how != null and .owner.how != "the \($owner_property) property") | "\(.name): \(.owner.team) (\(.owner.how))"]),
      "",
      "### Public repositories",
      "",
      "Public needs `exception:` with a reason, or a change to private or internal.",
      "",
      bullets([$repos[] | select(.visibility == "public") | .name]),
      "",
      "### External collaborators",
      "",
      "Each needs `reason:`, `owner:` (a member who answers for it) and `expires:`. Admin is not allowed for an external collaborator.",
      "",
      bullets([$externals[] | "\(.login): \(.repos | to_entries | map("\(.key) \(.value)") | join(", "))"]),
      "",
      "## The first apply would change these",
      "",
      "### Members granted a repository directly",
      "",
      "Members reach repositories through teams. The apply removes these grants: give the member a team that has the access first.",
      "",
      bullets([$repos[] | select(.direct_members | length > 0) | "\(.name): \(.direct_members | join(", "))"]),
      "",
      "### Pending invitations",
      "",
      "An invitation not yet accepted is exported like a grant, so the apply keeps it. Delete the line to cancel it.",
      "",
      bullets([$repos[] | select(.pending | length > 0) | "\(.name): \(.pending | join(", "))"]),
      "",
      "### Teams with a custom repository role",
      "",
      "The files hold pull, triage, push, maintain or admin, so these grants were left out and the apply removes them.",
      "",
      bullets([$repos[] | select(.custom | length > 0) | "\(.name): \(.custom | join(", "))"]),
      "",
      "### Teams the apply would reshape",
      "",
      "Teams are applied closed (visible to members) and without a parent.",
      "",
      bullets([$raw.teams[] | select($ignored[.slug] == null) | select(.privacy == "secret" or .parent != null) | "\(.slug):\(if .privacy == "secret" then " secret" else "" end)\(if .parent then " child of \(.parent)" else "" end)"]),
      "",
      (if $idp then empty else
        "### Teams with no members\n\nThe provider cannot manage an empty team's members, so the policy refuses it. Add a member, or delete the team.\n\n" + bullets([$team_files[] | select(.slug as $s | [$member_teams[] | has($s)] | any | not) | .slug]) + "\n"
      end),
      "### Rulesets not exported",
      "",
      "They stay as they are, unmanaged. Rebuild them in config/org/rulesets/ if the files should own them.",
      "",
      bullets([$rulesets[] | select(.file == null) | "\(.name): \(.why | unique | join(", "))"]),
      "",
      "## Not exported",
      "",
      "- Archived repositories (read-only, so their access cannot be applied): \($raw.repos | map(select(.archived)) | length)",
      "- Repositories whose access the token cannot read (needs admin on them; export again with an Owner's token): \(bullets([$raw.repos[] | select(.unreadable and (.archived | not)) | .name]) | if . == "- none" then "none" else "\n" + (split("\n") | map("  " + .) | join("\n")) end)",
      "- Organisation properties of a type the files do not hold: \(bullets([$schema_all[] | select(.value_type | IN("string", "single_select", "true_false") | not) | "\(.property_name) (\(.value_type))"]) | if . == "- none" then "none" else "\n" + (split("\n") | map("  " + .) | join("\n")) end)",
      (if $raw.org_role_teams == null then "- Organisation roles could not be read (needs an Owner), so a team that holds one is exported as a normal team" else empty end),
      (if $raw.rulesets == null then "- Organisation rulesets could not be read (needs an Owner)" else empty end),
      "",
      "## Next",
      "",
      "1. Copy config/ over the repository's config/, and policy/data/legacy.yaml and owners.yaml over policy/data/.",
      "2. Settle every item above, then run `task check` until it passes.",
      "3. Merge policy/data/ first, in a pull request of its own: a pull request is checked with the policy of main.",
      "4. Generate the imports: `scripts/gen-imports.sh access <org>` and `scripts/gen-imports.sh org <org>` (terraform/access/README.md).",
      "5. Open the adoption pull request and read the plan: every change should be one this report names."
    ] | join("\n") + "\n")
  }
