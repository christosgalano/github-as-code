# Authentication: GITHUB_TOKEN in the environment (a GitHub App installation token in CI).
provider "github" {
  owner = var.organization
}
