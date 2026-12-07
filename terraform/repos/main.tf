module "config" {
  source = "../modules/config"

  data_dir = local.root
}

# Ids: a repository name can be renamed away, deleted and taken by another repository. A file with an id says which repository it
# means, and the plan fails when the name does not resolve to it: a repository that disappeared is never re-created from the
# template, and a reused name does not inherit grants. A file without an id is not looked up and may be created.
data "github_repository" "bound" {
  for_each = local.bound

  name = each.value.name

  lifecycle {
    postcondition {
      condition     = self.repo_id == each.value.id
      error_message = "repos/${each.value.name}.yaml says id ${each.value.id}, but the name now resolves to repository id ${self.repo_id}. The repository was renamed, or deleted and the name taken. Check which; a rename starts in GitHub (docs/operations/rename-a-repository.md), and a re-created repository needs a new id in a reviewed pull request."
    }
  }
}

# The repository, one per file. It reconciles `name` and `archived` and nothing else: every other attribute is left as the owning
# team set it (ignore_changes), so an adopted repository is never rewritten and a settings change in GitHub's pages is not undone. The
# settings below are what a NEW repository is created with. Visibility is an Owner's step in GitHub. Dependabot alerts are
# their own resource, so the repository does not carry vulnerability_alerts.
# Removing a file never deletes a repository (prevent_destroy: the plan stops); archive_on_destroy is deliberately not set, because an
# update re-sends the whole repository and a sandbox test must first show that merge settings the App cannot read survive it.
resource "github_repository" "this" {
  for_each = local.repos

  name     = each.value.name
  archived = each.value.archived

  description = each.value.description
  visibility  = each.value.visibility
  topics      = local.settings[each.key].topics

  # The first commit comes from the template (config/template-repository.yaml). Without one the repository starts with an initial
  # commit of its own, so the default branch exists. A repository that already exists (a file with an id) has neither.
  auto_init = each.value.id == null && !local.from_template ? true : null

  dynamic "template" {
    for_each = each.value.id == null && local.from_template ? [1] : []

    content {
      owner      = var.organization
      repository = local.template_repository
    }
  }

  has_issues      = local.settings[each.key].has_issues
  has_wiki        = local.settings[each.key].has_wiki
  has_projects    = local.settings[each.key].has_projects
  has_discussions = local.settings[each.key].has_discussions

  delete_branch_on_merge      = local.settings[each.key].delete_branch_on_merge
  allow_merge_commit          = local.settings[each.key].allow_merge_commit
  allow_forking               = each.value.visibility == "public" || local.org_allows_private_forks ? local.settings[each.key].allow_forking : null
  allow_squash_merge          = local.settings[each.key].allow_squash_merge
  allow_rebase_merge          = local.settings[each.key].allow_rebase_merge
  allow_auto_merge            = local.settings[each.key].allow_auto_merge
  allow_update_branch         = local.settings[each.key].allow_update_branch
  squash_merge_commit_title   = local.settings[each.key].squash_merge_commit_title
  squash_merge_commit_message = local.settings[each.key].squash_merge_commit_message

  web_commit_signoff_required = local.org_requires_signoff ? null : local.settings[each.key].web_commit_signoff_required

  # A setting the organisation enforces is not sent: GitHub refuses the write even when the value matches, and the provider writes
  # the settings in a second call after it has created the repository, so the apply fails with the repository made and tainted,
  # and every later plan stops on prevent_destroy (docs/operations/state.md#when-something-goes-wrong). Left null, the provider
  # does not send it, and the repository gets the organisation's value.
  # - web_commit_signoff_required, while the organisation requires sign-off (web_commit_signoff_required in config/org/settings.yaml):
  #   422 "Commit signoff is enforced by the organization and cannot be disabled".
  # - allow_forking on a private or internal repository, while the organisation does not allow forking them
  #   (members_can_fork_private_repositories): 422 "This organization does not allow private repository forking".
  # Neither is sent on a later update (archiving included): the provider sends them only when they change, and both are ignored.

  # Secret scanning and push protection, where GitHub offers them: on a public repository always, on a private or internal one only
  # when the organisation has Secret Protection (local.org_secret_protection). Sent once, at creation (ignore_changes below).
  dynamic "security_and_analysis" {
    for_each = each.value.visibility == "public" || local.org_secret_protection ? [1] : []

    content {
      secret_scanning {
        status = local.settings[each.key].secret_scanning ? "enabled" : "disabled"
      }
      secret_scanning_push_protection {
        status = local.settings[each.key].push_protection ? "enabled" : "disabled"
      }
    }
  }

  # Nothing is planned for a name that no longer resolves to its file's id.
  depends_on = [data.github_repository.bound]

  lifecycle {
    prevent_destroy = true

    # Every settable attribute but name and archived. Each name was checked against the provider's schema (6.13.0).
    # ignore_vulnerability_alerts_during_read is state only, but an import leaves it empty and the first plan would update the
    # repository to fill it: an update re-sends the whole repository, and GitHub refuses any update to an archived one.
    ignore_changes = [
      allow_auto_merge,
      allow_forking,
      allow_merge_commit,
      allow_rebase_merge,
      allow_squash_merge,
      allow_update_branch,
      auto_init,
      default_branch,
      delete_branch_on_merge,
      description,
      gitignore_template,
      has_discussions,
      has_downloads,
      has_issues,
      has_projects,
      has_wiki,
      homepage_url,
      ignore_vulnerability_alerts_during_read,
      is_template,
      license_template,
      merge_commit_message,
      merge_commit_title,
      pages,
      security_and_analysis,
      squash_merge_commit_message,
      squash_merge_commit_title,
      template,
      topics,
      visibility,
      vulnerability_alerts,
      web_commit_signoff_required,
    ]
  }
}

# Repository access: the teams and the people (`users`) a repository file grants. A team is named by slug; identity owns the teams.
resource "github_repository_collaborators" "this" {
  for_each = local.repos

  repository = github_repository.this[each.key].name

  dynamic "team" {
    for_each = each.value.access

    content {
      team_id    = team.key
      permission = team.value
    }
  }

  dynamic "ignore_team" {
    for_each = module.config.ignored_teams

    content {
      team_id = ignore_team.value
    }
  }

  dynamic "user" {
    for_each = each.value.users

    # GitHub returns collaborators with the login's own case, unlike team members; lowering it would show as a change.
    content {
      username   = user.key
      permission = user.value
    }
  }
}

resource "github_repository_custom_property" "this" {
  for_each = module.config.repo_properties

  repository    = github_repository.this[each.value.repo_key].name
  property_name = each.value.property
  # lookup, not an index: an undefined property is reported by terraform_data.rule, not as an index error
  property_type  = lookup(local.property_types, each.value.property, "string")
  property_value = [each.value.value]
}

# Dependabot, for the repositories whose file has `dependabot:`. Both resources switch the feature off again when they are destroyed,
# so removing a line from a file turns the feature off at the next apply, and the plan shows it. Security updates need the alerts.
resource "github_repository_vulnerability_alerts" "this" {
  for_each = module.config.dependabot_alerts

  repository = github_repository.this[each.key].name
  enabled    = true
}

resource "github_repository_dependabot_security_updates" "this" {
  for_each = module.config.dependabot_security_updates

  repository = github_repository.this[each.key].name
  enabled    = true

  depends_on = [github_repository_vulnerability_alerts.this]
}

# The teams that review deployments. Identity creates them, and runs first, so they exist by the time this root plans.
data "github_team" "reviewer" {
  for_each = local.reviewer_teams

  slug         = each.key
  summary_only = true
}

# Deployment environments, as the repository's file lists them. A reviewer is a team granted on the repository; nobody approves
# their own deployment unless the file allows it for that environment (allow_self_review, for a non-production one), and an admin
# does not skip the reviewers. Secret values are not code: they are set in GitHub.
resource "github_repository_environment" "this" {
  for_each = module.config.repo_environments

  repository          = github_repository.this[each.value.repo_key].name
  environment         = each.value.environment
  prevent_self_review = length(each.value.reviewers) > 0 && !each.value.allow_self_review
  can_admins_bypass   = length(each.value.reviewers) == 0

  dynamic "reviewers" {
    for_each = length(each.value.reviewers) > 0 ? [1] : []

    content {
      teams = [for slug in each.value.reviewers : tonumber(data.github_team.reviewer[slug].id)]
    }
  }

  dynamic "deployment_branch_policy" {
    for_each = each.value.branches != null ? [1] : []

    content {
      protected_branches     = false
      custom_branch_policies = true
    }
  }

  # A reviewer needs read on the repository before GitHub accepts it.
  depends_on = [github_repository_collaborators.this]
}

# An environment that already exists in GitHub is imported, so the plan shows its adoption and every change to its reviewers and
# branches, never a silent overwrite. The id is <repository>:<environment>, as the provider's importer reads it. An import block for
# an object already in state does nothing.
import {
  for_each = local.import_environments

  to = github_repository_environment.this[each.key]
  id = local.import_ids[each.key]
}

resource "github_repository_environment_deployment_policy" "this" {
  for_each = module.config.environment_branches

  repository     = github_repository_environment.this[each.value.environment].repository
  environment    = github_repository_environment.this[each.value.environment].environment
  branch_pattern = each.value.pattern
}

# A branch policy that already exists is imported too, as <repository>:<environment>:<policy id>, so the apply does not add a
# second policy for the same pattern. Only declared patterns are imported: a live policy the file does not name is left alone.
import {
  for_each = local.import_policy_ids

  to = github_repository_environment_deployment_policy.this[each.key]
  id = each.value
}

# What must pass before a change merges, beyond the organisation's rulesets: the status checks of the repository's own CI, from its
# file's `merge:`. One repository ruleset per file. It can only add: GitHub applies every org and repository ruleset to a branch and
# the strictest wins, so nothing here loosens the baseline. Owners bypass on a pull request only, to merge a fix when the CI itself
# is broken; no team is given a bypass. A check names the App that must report it, so a status of the same name from any
# other source does not pass.
resource "github_repository_ruleset" "merge" {
  for_each = module.config.repo_merge

  name        = "${each.value.repository}: required checks"
  repository  = github_repository.this[each.key].name
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = each.value.branches
      exclude = []
    }
  }

  # Set when the ruleset is created, not compared afterwards. GitHub returns the bypass list only to a caller that can edit the
  # ruleset, so the read-only plan App reads it as empty and would add it back on every plan and drift check. A ruleset taken over
  # keeps its live bypass list, which an Owner sets after the apply (docs/operations/required-checks.md).
  bypass_actors {
    actor_type  = "OrganizationAdmin"
    bypass_mode = "pull_request"
  }

  lifecycle {
    ignore_changes = [bypass_actors]
  }

  rules {
    required_status_checks {
      strict_required_status_checks_policy = each.value.up_to_date
      do_not_enforce_on_create             = true

      dynamic "required_check" {
        for_each = each.value.checks

        content {
          context        = required_check.value.context
          integration_id = lookup(local.check_apps, required_check.value.app, null)
        }
      }
    }
  }
}

# A ruleset a team already made is taken over with `merge.ruleset_id`: the plan shows its import and every change to its name and
# rules (not its bypass, above), never a second ruleset beside it. The id is <repository>:<ruleset id>, as the provider's importer reads it. An import block
# for an object already in state does nothing.
import {
  for_each = local.import_ruleset_ids

  to = github_repository_ruleset.merge[each.key]
  id = each.value
}
