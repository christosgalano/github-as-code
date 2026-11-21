# Authentication: GITHUB_TOKEN in the environment (a GitHub App installation token in CI). Organisation rulesets and
# custom properties need organisation administration: this root's token asks for it, and no other root's does.
provider "github" {
  owner = var.organization
}
