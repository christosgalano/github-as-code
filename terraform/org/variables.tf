variable "organization" {
  description = "The GitHub organisation this root manages."
  type        = string
}

variable "data_dir" {
  description = "Directory, relative to this root, that holds org/ and repos/. Tests point it at fixtures."
  type        = string
  default     = "../../config"
}
