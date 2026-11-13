# Authentication: GITHUB_TOKEN in the environment (a GitHub App installation token in CI). Organisation rulesets and
# custom properties need organisation administration, so its token asks for that and nothing of terraform/access.
provider "github" {
  owner = var.organization
}
