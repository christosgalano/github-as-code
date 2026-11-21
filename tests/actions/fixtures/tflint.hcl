# tflint config for the dogfood job: the bundled terraform ruleset only, so no plugin download.
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}
