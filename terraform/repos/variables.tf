# No secret may go into any variable of this root: the pipeline keeps its saved plan as a run artifact for a day, readable by
# anyone with read on the repository.
variable "organization" {
  description = "The GitHub organisation this root manages."
  type        = string
}

variable "data_dir" {
  description = "Directory, relative to this root, that holds members/, teams/, repos/, externals/, ignored-teams/ and org/. Tests point it at fixtures."
  type        = string
  default     = "../../config"
}

variable "live_environments" {
  description = "Environments that already exist in GitHub, as <repository>/<environment> keys (any case). The plan job finds them with scripts/existing-envs.sh. A declared environment in this set is imported instead of created: the provider's create is a PUT, which would silently overwrite a team's reviewers and protections. Empty adopts nothing."
  type        = set(string)
  default     = []
}

variable "live_deployment_policies" {
  description = "Deployment branch policies that already exist in GitHub, as <repository>/<environment>/<pattern> keys (any case) to the provider's import id <repository>:<environment>:<policy id> (a \":\" in an environment name is written \"??\"). The plan job builds it with scripts/existing-envs.sh --policies. A declared pattern in this map is imported instead of created. Empty adopts nothing."
  type        = map(string)
  default     = {}
}

# The settings a repository gets when it is created from its file. A file overrides any of them under `settings:`. They are creation
# settings: the root never changes them on an existing repository (see main.tf). The default branch is the template's (or the
# organisation's, without a template), so a file cannot choose one, and Dependabot alerts are their own resource.
# Squash merging only, with the pull request's title and description (docs/design/conventions/merging.md), and forking off.
# Delete branch on merge, auto-merge, and update branch are on. Sign-off and forking are sent only where the organisation leaves
# them to the repository (config/org/settings.yaml); where it enforces them, the repository gets the organisation's value (main.tf). They are a starting point; change them here, in one reviewed pull
# request, rather than per repository. Ideas: allow merge commits (allow_merge_commit true) for repositories that merge release
# branches; topics every repository carries.
variable "defaults" {
  description = "Default settings of a new repository."
  type = object({
    has_issues                  = bool
    has_wiki                    = bool
    has_projects                = bool
    has_discussions             = bool
    delete_branch_on_merge      = bool
    allow_merge_commit          = bool
    allow_forking               = bool
    allow_squash_merge          = bool
    allow_rebase_merge          = bool
    allow_auto_merge            = bool
    allow_update_branch         = bool
    squash_merge_commit_title   = string
    squash_merge_commit_message = string
    web_commit_signoff_required = bool
    secret_scanning             = bool
    push_protection             = bool
    topics                      = list(string)
  })
  default = {
    has_issues                  = true
    has_wiki                    = false
    has_projects                = false
    has_discussions             = false
    delete_branch_on_merge      = true
    allow_merge_commit          = false
    allow_forking               = false
    allow_squash_merge          = true
    allow_rebase_merge          = false
    allow_auto_merge            = true
    allow_update_branch         = true
    squash_merge_commit_title   = "PR_TITLE"
    squash_merge_commit_message = "PR_BODY"
    web_commit_signoff_required = true
    secret_scanning             = true
    push_protection             = true
    topics                      = []
  }
}
