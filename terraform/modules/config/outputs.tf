output "members" {
  description = "Member files by lowercased login: login as the file spells it, id (or null), role, and the teams they join (slug to role)."
  value       = local.members
}

output "externals" {
  description = "External files by lowercased login: login and id (or null). An external has no GitHub resource until a repository grants them."
  value       = local.externals
}

output "teams" {
  description = "Team files by slug: name, description, notification setting, identity provider group (or null) and team synchronization groups (group_id, group_name, group_description; empty without), with defaults filled in."
  value       = local.teams
}

output "team_members" {
  description = "Team slug to the logins whose files name the team, with their team role, whether or not they are active yet."
  value       = local.team_members
}

output "ignored_teams" {
  description = "Slugs of the teams in ignored-teams/: they reach repositories by another route, so repository grants leave them alone."
  value       = local.ignored_teams
}

output "repos" {
  description = "Repository files by lowercased name: name as the file spells it, id (or null), archived, description, visibility, owner team, actions, settings overrides, team grants (access), user grants (users), properties, environments, dependabot and merge."
  value       = local.repos
}

output "dependabot_alerts" {
  description = "Keys of the repositories whose file opts in to Dependabot alerts."
  value       = local.dependabot_alerts
}

output "dependabot_security_updates" {
  description = "Keys of the repositories whose file opts in to Dependabot security updates."
  value       = local.dependabot_security_updates
}

output "repo_merge" {
  description = "The `merge:` blocks keyed by the repository's lowercased key: repository, checks (context and app), up_to_date, branches (default [~DEFAULT_BRANCH]) and ruleset_id (or null)."
  value       = local.repo_merge
}

output "property_defs" {
  description = "Custom property definitions by name: type and the allowed values joined with commas (empty when any value will do). From org/properties/, or a small table when a data set has none."
  value       = local.property_defs
}

output "org_settings" {
  description = "The organisation's settings as org/settings.yaml writes them, or null without the file."
  value       = local.org_settings
}

output "repo_roles" {
  description = "Names of the custom repository roles defined in org/repository-roles/."
  value       = keys(local.raw_repo_roles)
}

output "repo_permissions" {
  description = "The permissions a repository can grant: GitHub's own and the custom repository roles."
  value       = local.repo_permissions
}

output "repo_environments" {
  description = "Declared environments keyed <repository>/<environment>: repo_key (the repository's lowercased key), repository, environment, reviewer team slugs, deployment branch patterns (or null) and allow_self_review."
  value       = local.repo_environments
}

output "environment_branches" {
  description = "Deployment branch patterns keyed <repository>/<environment>/<pattern>."
  value       = local.environment_branches
}

output "repo_properties" {
  description = "Custom property values keyed <repository>/<property>: repo_key (the repository's lowercased key), repository, property and the value as a string."
  value       = local.repo_properties
}

output "team_org_roles" {
  description = "Organisation roles held by a team, keyed <role>/<team slug>."
  value       = local.team_org_roles
}

output "user_org_roles" {
  description = "Organisation roles held by a person, keyed <role>/<lowercased login>."
  value       = local.user_org_roles
}

output "raw" {
  description = "The files as written, by lowercased key, with _name (the file name) added to members, repos and externals. For the backstop rules that check the files themselves."
  value = {
    members   = local.raw_members
    teams     = local.raw_teams
    repos     = local.raw_repos
    externals = local.raw_externals
    ignored   = local.raw_ignored
  }
}
