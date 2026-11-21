variable "data_dir" {
  description = "Directory that holds members/, teams/, repos/, externals/, ignored-teams/ and org/, as a path the caller computes (its path.module plus the relative path). The roots' tests point it at fixtures."
  type        = string
}
