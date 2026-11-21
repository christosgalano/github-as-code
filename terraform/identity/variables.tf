variable "organization" {
  description = "The GitHub organisation this root manages."
  type        = string
}

variable "data_dir" {
  description = "Directory, relative to this root, that holds members/, teams/, repos/, externals/, ignored-teams/ and org/. Tests point it at fixtures."
  type        = string
  default     = "../../config"
}

variable "active_members" {
  description = "Logins of the organisation's active members (pending invitees are not in the list). The plan job sets it from scripts/active-members.sh; there is no default, so a plan that is not given it fails. Read this way, the plan holds no member email."
  type        = list(string)

  validation {
    condition     = length(var.active_members) > 0
    error_message = "active_members is empty. An organisation always has members, so an empty list means they could not be read, and a plan that believed it would remove every team membership and organisation role. Set it from scripts/active-members.sh."
  }
}
