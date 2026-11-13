# tflint configuration, read by `task lint` and the checks workflow. This file decides which rules run (switch one off
# with: rule "<name>" { enabled = false }). Any finding fails.
config {
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}
