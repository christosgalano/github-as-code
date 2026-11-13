variable "organization" {
  description = "The GitHub organisation this root manages."
  type        = string
}

variable "data_dir" {
  description = "Directory, relative to this root, that holds members/, teams/, repos/ and externals/. Tests point it at fixtures."
  type        = string
  default     = "../../config"
}
