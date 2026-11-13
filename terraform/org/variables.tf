variable "organization" {
  description = "The GitHub organisation this unit manages."
  type        = string
}

variable "data_dir" {
  description = "Directory, relative to this unit, that holds org/properties/ and org/rulesets/. Tests point it at fixtures."
  type        = string
  default     = "../../config"
}
