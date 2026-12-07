# The files are read once by the shared config module. A repository file is the whole list of who reaches the repository: the teams
# under `access:` and the people under `users:`. Teams are identity's: they are looked up here by slug, never read from its state.
locals {
  root = "${path.module}/${var.data_dir}"

  repos     = module.config.repos
  team_slug = keys(module.config.teams)

  # The team that holds admin on every new repository: the platform team. Keep it the same as admin_team in policy/github/access/inputs.rego.
  admin_team = "platform-admins"

  # A file without `id` may be created; one with it exists and is bound to it. Creation reads the template only for the first kind.
  unbound = { for key, r in local.repos : key => r if r.id == null }
  bound   = { for key, r in local.repos : key => r if r.id != null }

  # The settings of a repository when it is created: the defaults, then the file's `settings:`. Anything else under `settings:` is a
  # mistake, not a feature.
  known_settings = toset(keys(var.defaults))
  settings       = { for key, r in local.repos : key => merge(var.defaults, r.settings) }

  # What the organisation enforces on every repository (config/org/settings.yaml). GitHub refuses a write of a repository setting
  # the organisation enforces, even of the same value, so the repository resource does not send it (main.tf). Without the file the
  # root cannot tell, and sends neither.
  org_requires_signoff     = try(module.config.org_settings.web_commit_signoff_required, true) != false
  org_allows_private_forks = try(module.config.org_settings.members_can_fork_private_repositories, false) == true
  # Whether the organisation has GitHub Secret Protection (or Advanced Security) for private and internal repositories
  # (secret_protection in org/organization.yaml). Without it GitHub refuses secret scanning and push protection on them, so a new
  # private or internal repository is created without the security_and_analysis block; a public one always gets it, free.
  org_secret_protection = try(yamldecode(file("${local.root}/org/organization.yaml")).organization.secret_protection, false) == true

  # The template every new repository is created from: config/template-repository.yaml (`repository: <name>`). Without the file a
  # new repository is created empty, with an initial commit (auto_init).
  template_repository = try(yamldecode(file("${local.root}/template-repository.yaml")).repository, "")
  from_template       = local.template_repository != ""

  # Existing environments are matched without regard to case, as GitHub does.
  live_environments = toset([for k in var.live_environments : lower(k)])
  import_environments = {
    for key, e in module.config.repo_environments : key => e if contains(local.live_environments, lower(key))
  }

  # The id the provider's importer reads: <repository>:<environment>, a ":" in the environment name written "??".
  import_ids = { for key, e in local.import_environments : key => "${e.repository}:${replace(e.environment, ":", "??")}" }

  # Existing deployment branch policies, matched the same way. The id (with GitHub's policy id) comes from the live read.
  live_deployment_policies = { for k, id in var.live_deployment_policies : lower(k) => id }
  import_policy_ids = {
    for key, b in module.config.environment_branches : key => local.live_deployment_policies[lower(key)] if contains(keys(local.live_deployment_policies), lower(key))
  }

  # The repository rulesets a merge block takes over, by the id the provider's importer reads: <repository>:<ruleset id>.
  import_ruleset_ids = { for key, m in module.config.repo_merge : key => "${m.repository}:${m.ruleset_id}" if m.ruleset_id != null }

  # The teams that review deployments, looked up once each for their id.
  reviewer_teams = toset(flatten([for _, e in module.config.repo_environments : e.reviewers]))

  # The Apps a required check may name in `merge:`, by the GitHub App id that reports it. github-actions is GitHub's own App.
  check_apps = {
    github-actions = 15368
  }

  property_defs  = module.config.property_defs
  property_types = { for name, d in local.property_defs : name => d.type }
}
