variable "organization" {
  description = "The GitHub organisation the repositories are created in."
  type        = string
}

variable "data_dir" {
  description = "Directory, relative to this unit, that holds repos/. Tests point it at fixtures."
  type        = string
  default     = "../../config"
}

variable "new_repos" {
  description = "Names (the file name without .yaml) of repositories in repos/ that do not exist on GitHub yet. scripts/new-repos.sh works them out; nothing else decides what is created."
  type        = list(string)
  default     = []
}

# The defaults every new repository gets. A repository file can override any of them under `settings:`, except the default
# branch, which is the one the initial commit creates.
# Defaults: all three merge methods allowed, GitHub's own squash title and message, forking off. Delete
# branch on merge, auto-merge, and update branch are on. They are a starting point; change them here, in one reviewed pull
# request, rather than per repository. Ideas: squash only (allow_merge_commit and allow_rebase_merge false) for a linear
# history; actions_patterns for the organisation's own actions (for example "acme/*"); topics every repository carries.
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
    vulnerability_alerts        = bool
    web_commit_signoff_required = bool
    secret_scanning             = bool
    push_protection             = bool
    default_branch              = string
    actions_enabled             = bool
    actions_allowed             = string
    actions_github_owned        = bool
    actions_verified            = bool
    actions_patterns            = list(string)
    topics                      = list(string)
  })
  default = {
    has_issues                  = true
    has_wiki                    = false
    has_projects                = false
    has_discussions             = false
    delete_branch_on_merge      = true
    allow_merge_commit          = true
    allow_forking               = false
    allow_squash_merge          = true
    allow_rebase_merge          = true
    allow_auto_merge            = true
    allow_update_branch         = true
    squash_merge_commit_title   = "COMMIT_OR_PR_TITLE"
    squash_merge_commit_message = "COMMIT_MESSAGES"
    vulnerability_alerts        = true
    web_commit_signoff_required = true
    secret_scanning             = true
    push_protection             = true
    default_branch              = "main" # must match the organisation's "Repository default branch": GitHub creates a repository on that
    actions_enabled             = true
    actions_allowed             = "selected"
    actions_github_owned        = true
    actions_verified            = true
    actions_patterns            = []
    topics                      = []
  }
}
