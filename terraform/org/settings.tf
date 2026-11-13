# Organisation-wide settings from org/organization.yaml. Each section is optional: absent means not managed, so GitHub keeps
# what it has. A field a section leaves out takes the provider's default (default_repository_permission read, members can
# create repositories), so start a section from scripts/export-org.sh, which writes every field from the live organisation.
#
# Destroying these resources does not just stop managing them: the provider resets the settings (billing email
# email@example.com) and opens Actions to every repository and action. So they cannot be destroyed. To stop managing one,
# replace its section with a `removed` block (lifecycle { destroy = false }) in a pull request, then delete the section.
locals {
  organization = try(yamldecode(file("${local.root}/organization.yaml")).organization, {})
  settings     = try(local.organization.settings, null)
  actions      = try(local.organization.actions, null)
  workflow     = try(local.actions.workflow, null)

  # Repositories that may run Actions when enabled_repositories is selected: looked up once for their id.
  actions_repos = toset(try(local.actions.enabled_repositories, "") == "selected" ? try(local.actions.repositories, []) : [])
}

resource "github_organization_settings" "this" {
  count = local.settings != null ? 1 : 0

  billing_email                                                = local.settings.billing_email
  name                                                         = try(local.settings.name, null)
  description                                                  = try(local.settings.description, null)
  company                                                      = try(local.settings.company, null)
  blog                                                         = try(local.settings.blog, null)
  email                                                        = try(local.settings.email, null)
  location                                                     = try(local.settings.location, null)
  twitter_username                                             = try(local.settings.twitter_username, null)
  has_organization_projects                                    = try(local.settings.has_organization_projects, null)
  has_repository_projects                                      = try(local.settings.has_repository_projects, null)
  default_repository_permission                                = try(local.settings.default_repository_permission, null)
  members_can_create_repositories                              = try(local.settings.members_can_create_repositories, null)
  members_can_create_public_repositories                       = try(local.settings.members_can_create_public_repositories, null)
  members_can_create_private_repositories                      = try(local.settings.members_can_create_private_repositories, null)
  members_can_create_internal_repositories                     = try(local.settings.members_can_create_internal_repositories, null)
  members_can_create_pages                                     = try(local.settings.members_can_create_pages, null)
  members_can_create_public_pages                              = try(local.settings.members_can_create_public_pages, null)
  members_can_create_private_pages                             = try(local.settings.members_can_create_private_pages, null)
  members_can_fork_private_repositories                        = try(local.settings.members_can_fork_private_repositories, null)
  web_commit_signoff_required                                  = try(local.settings.web_commit_signoff_required, null)
  advanced_security_enabled_for_new_repositories               = try(local.settings.advanced_security_enabled_for_new_repositories, null)
  dependabot_alerts_enabled_for_new_repositories               = try(local.settings.dependabot_alerts_enabled_for_new_repositories, null)
  dependabot_security_updates_enabled_for_new_repositories     = try(local.settings.dependabot_security_updates_enabled_for_new_repositories, null)
  dependency_graph_enabled_for_new_repositories                = try(local.settings.dependency_graph_enabled_for_new_repositories, null)
  secret_scanning_enabled_for_new_repositories                 = try(local.settings.secret_scanning_enabled_for_new_repositories, null)
  secret_scanning_push_protection_enabled_for_new_repositories = try(local.settings.secret_scanning_push_protection_enabled_for_new_repositories, null)

  lifecycle {
    prevent_destroy = true
  }
}

data "github_repository" "actions" {
  for_each = local.actions_repos

  name = each.key
}

resource "github_actions_organization_permissions" "this" {
  count = local.actions != null ? 1 : 0

  enabled_repositories = local.actions.enabled_repositories
  allowed_actions      = try(local.actions.allowed_actions, null)
  sha_pinning_required = try(local.actions.sha_pinning_required, null)

  dynamic "allowed_actions_config" {
    for_each = try(local.actions.allowed_actions, null) == "selected" ? [1] : []

    content {
      github_owned_allowed = try(local.actions.github_owned_allowed, true)
      verified_allowed     = try(local.actions.verified_allowed, false)
      patterns_allowed     = try(local.actions.patterns_allowed, [])
    }
  }

  dynamic "enabled_repositories_config" {
    for_each = local.actions.enabled_repositories == "selected" ? [1] : []

    content {
      repository_ids = [for name in local.actions_repos : data.github_repository.actions[name].repo_id]
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

# Destroying this one resets to a read-only token and no approvals, which is safe, so it is not guarded.
resource "github_actions_organization_workflow_permissions" "this" {
  count = local.workflow != null ? 1 : 0

  organization_slug                = var.organization
  default_workflow_permissions     = try(local.workflow.default_workflow_permissions, null)
  can_approve_pull_request_reviews = try(local.workflow.can_approve_pull_request_reviews, null)
}
