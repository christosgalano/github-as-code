# Turns what scripts/export-org.sh read from GitHub (one JSON document, the input) into the files of config/ and a report.
# The organisation's settings and Actions policy become org/settings.yaml and org/actions.yaml; the repositories that may run
# Actions are the ones whose file says actions: true; an outside collaborator is a file in externals/ plus a grant in the
# `users` of each repository they reach.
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
# Team synchronization: the teams GitHub fills from identity provider groups, and those whose groups could not be read.
| ([$raw.teams[] | select((.team_sync_groups | type) == "array" and (.team_sync_groups | length) > 0) | .slug]) as $synced
| ([$raw.teams[] | select(.team_sync_groups == "unreadable" and (.slug | startswith("ent:") | not)) | .slug]) as $sync_unreadable
| ($raw.member_logins = ($raw.members | map(.login))) as $raw
# Organisation roles by team, as the names a team file uses.
| (["security_manager", "all_repo_read", "all_repo_triage", "all_repo_write", "all_repo_maintain", "all_repo_admin"]) as $repo_wide
| ($raw.org_role_teams // [] | map(.role |= (ascii_downcase | gsub("[^a-z0-9]+"; "_")))) as $role_rows
# all_repo_admin goes to a named person, never a team: it is left out of the team file and reported.
| ([$role_rows[] | select(.role == "all_repo_admin") | .slug] | unique) as $admin_teams
| ($role_rows | map(select(.role != "all_repo_admin")) | group_by(.slug)
    | map({key: .[0].slug, value: (map(.role) | unique)}) | from_entries) as $roles_of
# A team that holds a role reaching every repository is ignored by the collaborators resource, with the role as the reason; the
# policy requires the team file to name that role. An enterprise team (slug ent:<name>) belongs to the enterprise: no file at all.
| ($roles_of | to_entries | map(select(.value | any(IN($repo_wide[]))) | {key: .key, value: "holds the organisation role \(.value | map(select(IN($repo_wide[]))) | first), which reaches repositories by itself"}) | from_entries) as $role_ignored
| ([$raw.teams[] | select(.slug | startswith("ent:")) | .slug]) as $enterprise
| ($role_ignored + ($enterprise | map({key: ., value: "an enterprise team"}) | from_entries)) as $ignored
| ($raw.teams | map(select(.slug | IN($enterprise[]) | not) | .slug)) as $managed_team_slugs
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
        file: ({name, description, team: $owner.team, visibility, access: ($grants | map({key: .slug, value: .permission}) | from_entries),
                users: ([.collaborators[] | select(.login | IN($raw.member_logins[]) | not) | {key: .login, value: ((.role_name | permission) // .role_name)}] | from_entries),
                properties: $properties,
                actions: (if $raw.actions.enabled_repositories == "selected" and ($raw.actions_repositories // [] | index($r.name)) != null then true else null end)} | drop_nulls)
      }
  ] as $repos

# Externals: outside collaborators, with the repositories they reach.
| ([$repos[] | .name as $n | .externals[] | {login, repo: $n, permission}] | group_by(.login | ascii_downcase)
    | map({login: .[0].login, repos: (map({key: .repo, value: .permission}) | from_entries)})) as $externals

# Teams, and who is in them.
| [$raw.teams[] | select(.slug | IN($enterprise[]) | not) |
    {slug, name, description: (.description // ""), leads: ([.members[]? | select(.role == "maintainer") | .login] | if length > 0 then . else null end), notifications: (if .notification_setting == "notifications_disabled" then "notifications_disabled" else null end), idp_group: (if $idp then .idp_group else null end), team_sync_groups: (if .slug | IN($synced[]) then .team_sync_groups else null end), org_roles: ($roles_of[.slug] // null)} | drop_nulls] as $team_files
| ([$raw.teams[] | .slug as $s | .members[]? | {login, slug: $s, role}] | group_by(.login)
    | map(.[0].login as $l | ($raw.members | any(.login == $l and .role == "admin")) as $owner
        | {key: $l, value: (map(select((.slug | IN($managed_team_slugs[])) and (.slug | IN($synced[]) | not))
            # Only an Owner stays a team maintainer; for anyone else the team file names a lead instead. GitHub stores an Owner as
            # maintainer of every team they join, whichever list shows them. No member file names a synchronized team: its
            # groups fill it.
            | {key: .slug, value: (if $owner then "maintainer" elif .role == "maintainer" then "member" else .role end)}) | from_entries)})
    | from_entries) as $member_teams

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

# The organisation files: membership (organization.yaml), settings and Actions (org/settings.yaml, org/actions.yaml).
| ({membership: (if $idp then "identity-provider" else "files" end), team_sync: (if ($synced | length) > 0 then true else null end)} | drop_nulls) as $organization
| (if $raw.settings.billing_email then ($raw.settings | {
        billing_email, name, description, company, blog, email, location, twitter_username,
        has_organization_projects, has_repository_projects, default_repository_permission,
        members_can_create_repositories, members_can_create_public_repositories, members_can_create_private_repositories,
        members_can_create_internal_repositories, members_can_create_pages, members_can_create_public_pages,
        members_can_create_private_pages, members_can_fork_private_repositories, web_commit_signoff_required,
        advanced_security_enabled_for_new_repositories, dependabot_alerts_enabled_for_new_repositories,
        dependabot_security_updates_enabled_for_new_repositories, dependency_graph_enabled_for_new_repositories,
        secret_scanning_enabled_for_new_repositories, secret_scanning_push_protection_enabled_for_new_repositories
      } | drop_nulls | .default_repository_permission = "none") else null end) as $settings
| (if $raw.actions then ({
      enabled_repositories: $raw.actions.enabled_repositories,
      allowed_actions: $raw.actions.allowed_actions,
      sha_pinning_required: $raw.actions.sha_pinning_required
    } + (if $raw.actions.allowed_actions == "selected" and $raw.selected_actions then {selected_actions: ($raw.selected_actions | {github_owned_allowed, verified_allowed, patterns_allowed})} else {} end)
      + (if $raw.workflow then {workflow: ($raw.workflow | {default_workflow_permissions, can_approve_pull_request_reviews})} else {} end)
    | with_entries(select(.value != null))) else null end) as $actions

| {
    files: (
      [$raw.members[] | file("members/\(.login).yaml"; "member"; ({login, role} + (if $idp then {} else {teams: ($member_teams[.login] // {})} end)))]
      + [$team_files[] | file("teams/\(.slug).yaml"; "team"; .)]
      + [$repos[] | file("repos/\(.name).yaml"; "repo"; .file)]
      + [$externals[] | file("externals/\(.login).yaml"; "external"; {login})]
      + [$role_ignored | to_entries[] | file("ignored-teams/\(.key).yaml"; "ignored-team"; {slug: .key, reason: .value})]
      + [$props[] | file("org/properties/\(.property_name).yaml"; "org-property"; ({
          type: .value_type, required, default: (.default_value | if type == "array" then .[0] else . end),
          allowed_values, description, editable_by: .values_editable_by} | with_entries(select(.value != null))))]
      + [$ruleset_files[] | file("org/rulesets/\(.key).yaml"; "org-ruleset"; .file)]
      + [file("org/organization.yaml"; "organization"; {organization: $organization})]
      + (if $settings then [file("org/settings.yaml"; "org-settings"; $settings)] else [] end)
      + (if $actions then [file("org/actions.yaml"; "org-actions"; $actions)] else [] end)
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
      (if $idp then empty elif $raw.team_sync_read == "refused" then "| Teams synchronized from identity provider groups | not read: see Not exported |" else "| Teams synchronized from identity provider groups | \($synced | length)\(if ($sync_unreadable | length) > 0 then " (\($sync_unreadable | length) not readable: see Not exported)" else "" end) |" end),
      "| Repositories (archived and unreadable left out) | \($repos | length) |",
      "| External collaborators | \($externals | length) |",
      "| Ignored teams (hold an organisation role that reaches every repository) | \($role_ignored | length) |",
      "| Organisation properties | \($props | length) |",
      "| Organisation rulesets | \(if $raw.rulesets == null then "no (needs an Owner)" else "\($ruleset_files | length) of \($raw.rulesets | length)" end) |",
      "| Organisation roles | \(if $raw.org_role_teams == null then "no (needs an Owner)" else "yes" end) |",
      "| Organisation settings | \(if $settings then "yes" else "no (billing email not readable: needs an Owner)" end) |",
      "| Actions permissions | \(if $actions then "yes" else "no (needs an Owner)" end) |",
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
      "### The control repository",
      "",
      "The repository that holds this configuration needs its own file in repos/, with `actions: true`: its pipeline plans and applies every change.",
      "",
      "### Members to identify",
      "",
      "Each member file needs `email`, `type` and `company`, which GitHub does not give: fill them in from the directory of people.",
      "",
      bullets([$raw.members[] | .login]),
      "",
      "### Admin on a repository",
      "",
      "Only the platform team holds admin as the standard. Another team's admin needs `exception` and `exception_ends` in the repository's file.",
      "",
      bullets([$repos[] | .name as $n | .file.access // {} | to_entries[] | select(.value == "admin") | "\($n): \(.key)"]),
      "",
      "### Public repositories",
      "",
      "Public needs `exception:` with a reason, or a change to private or internal.",
      "",
      bullets([$repos[] | select(.visibility == "public") | .name]),
      "",
      "### External collaborators",
      "",
      "Each needs `reason:`, `owner:` (a member who answers for it) and `review_due:`. Admin is not allowed for an external collaborator.",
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
      "### Base permission",
      "",
      "The schema holds the base permission at `none`: members reach a repository only through a team, a person's grant or an organisation role. The apply sets it.",
      "",
      (if $raw.settings.default_repository_permission and $raw.settings.default_repository_permission != "none" then "- now \($raw.settings.default_repository_permission)" else "- none" end),
      "",
      "### Teams holding all_repo_admin",
      "",
      "Admin on every repository goes to a named person, never a team, so the team files leave the role out. Give it to each person in their own file, or remove it from the team.",
      "",
      bullets($admin_teams),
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
      "Teams are applied closed (visible to members) and without a parent. A team maintainer who is not an Owner becomes a member, and the team file names them in `leads:`.",
      "",
      bullets([$raw.teams[] | select(.slug | IN($enterprise[]) | not) | select(.privacy == "secret" or .parent != null) | "\(.slug):\(if .privacy == "secret" then " secret" else "" end)\(if .parent then " child of \(.parent)" else "" end)"]),
      "",
      (if $idp then empty else
        "### Teams with no members\n\nThe provider cannot manage an empty team's members, so the policy refuses it. Add a member, or delete the team.\n\n" + bullets([$team_files[] | select(.team_sync_groups == null) | select(.slug as $s | [$member_teams[] | has($s)] | any | not) | .slug]) + "\n"
      end),
      "### Enterprise teams",
      "",
      "Managed by the enterprise, so they have no file here. Their grants on repositories are left out of the repository files and the apply removes them: grant the access through an organisation team first.",
      "",
      bullets($enterprise),
      "",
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
      (if $raw.team_sync_read == "refused" then "- Team synchronization groups could not be read: GitHub refused the first team's, so no other team was read. An organisation without team synchronization refuses them, and so does a token without organisation Members write (an Owner's). If the organisation uses team synchronization, export again with an Owner's token, or set `team_sync: true` in org/organization.yaml and copy each linked team's groups from `gh api orgs/\($raw.org)/teams/<slug>/team-sync/group-mappings` into `team_sync_groups`" else empty end),
      (if ($sync_unreadable | length) > 0 then "- Team synchronization groups could not be read for these teams (needs organisation Members write, so an Owner's token; an organisation without team synchronization refuses the read too). If the organisation uses team synchronization, set `team_sync: true` in org/organization.yaml and copy each linked team's groups from `gh api orgs/\($raw.org)/teams/<slug>/team-sync/group-mappings` into `team_sync_groups`: \(bullets($sync_unreadable) | "\n" + (split("\n") | map("  " + .) | join("\n")))" else empty end),
      "",
      "## Next",
      "",
      "1. Copy config/ over the repository's config/, and policy/data/legacy.yaml and owners.yaml over policy/data/.",
      "2. Settle every item above, then run `task check` until it passes.",
      "3. Merge policy/data/ first, in a pull request of its own: a pull request is checked with the policy of main.",
      "4. Generate the imports for each root: `scripts/gen-imports.sh identity <org>`, `scripts/gen-imports.sh repos <org>` and `scripts/gen-imports.sh org <org>` (docs/operations/adopt-the-organisation.md).",
      "5. Open the adoption pull request and read the plan: every change should be one this report names."
    ] | join("\n") + "\n")
  }
