#!/usr/bin/env bash
# Tests scripts/check-providers.sh on made-up roots: the real roots and a clean one pass, and each way of bringing in a provider
# other than integrations/github is refused with an ::error:: that names it.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
status=0
n=0

GITHUB_LOCK='provider "registry.terraform.io/integrations/github" {
  version = "6.13.0"
}'
GITHUB_VERSIONS='terraform {
  required_providers {
    github = {
      source  = "integrations/github"
      version = "~> 6.13"
    }
  }
}'

# new_root <name> [versions.tf content]: a clean root, to be spoiled by the case
new_root() {
  n=$((n + 1))
  dir="$tmp/$n-$1"
  mkdir -p "$dir"
  printf '%s\n' "${2:-$GITHUB_VERSIONS}" >"$dir/versions.tf"
  printf '%s\n' "$GITHUB_LOCK" >"$dir/.terraform.lock.hcl"
  printf 'provider "github" {\n  owner = "example"\n}\nresource "github_team" "t" {\n  name = "t"\n}\nresource "terraform_data" "rule" {}\n' >"$dir/main.tf"
}

run() { "$root/scripts/check-providers.sh" "$@" 2>&1 || true; }

passes() { # name, root
  if ! "$root/scripts/check-providers.sh" "$2" >/dev/null 2>&1; then echo "check-providers test failed: $1 should pass"; status=1; fi
}
refused() { # name, root, text the ::error:: must contain
  local out
  if "$root/scripts/check-providers.sh" "$2" >/dev/null 2>&1; then echo "check-providers test failed: $1 should be refused"; status=1; return; fi
  out="$(run "$2")"
  case "$out" in *"::error"*"$3"*) ;; *) echo "check-providers test failed: $1: no ::error:: with '$3' in: $out"; status=1 ;; esac
}

(cd "$root" && scripts/check-providers.sh >/dev/null) || { echo "check-providers test failed: the real roots should pass"; status=1; }

new_root clean
printf 'module "local" {\n  source = "./modules/m"\n}\n' >>"$dir/main.tf"
mkdir -p "$dir/modules/m"
printf 'resource "github_repository" "r" {\n  name = "r"\n}\n' >"$dir/modules/m/main.tf"
mkdir -p "$dir/tests"
printf 'mock_provider "github" {}\nrun "x" {\n  command = plan\n}\n' >"$dir/tests/x.tftest.hcl"
passes "a clean root with a local module and a test" "$dir"

new_root no-lock
rm "$dir/.terraform.lock.hcl"
passes "a missing lock file is a warning only" "$dir"
case "$(run "$dir")" in *"::warning"*) ;; *) echo "check-providers test failed: a missing lock file should warn"; status=1 ;; esac

new_root other-source 'terraform {
  required_providers {
    github = {
      source  = "integrations/github"
    }
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}'
refused "another source in required_providers" "$dir" "hashicorp/aws"

new_root one-line 'terraform { required_providers { github = { source = "integrations/github" }, null = { source = "hashicorp/null" } } }'
refused "the same on one line" "$dir" "hashicorp/null"

new_root no-source 'terraform {
  required_providers {
    github = {
      version = "~> 6.13"
    }
  }
}'
refused "github with no source means hashicorp/github" "$dir" "has no source"

new_root short-form 'terraform {
  required_providers {
    github = {
      source = "integrations/github"
    }
    random = "~> 3.0"
  }
}'
refused "the short form of a provider" "$dir" "short form"

new_root renamed 'terraform {
  required_providers {
    gh = {
      source = "integrations/github"
    }
  }
}'
refused "integrations/github under another name" "$dir" 'must be named "github"'

new_root provider-block
printf 'provider "aws" {\n  region = "eu-west-2"\n}\n' >>"$dir/main.tf"
refused "a provider block" "$dir" 'provider "aws"'

new_root resource
printf 'resource "aws_s3_bucket" "b" {}\n' >>"$dir/main.tf"
refused "a resource of another provider" "$dir" "aws_s3_bucket"

new_root data-source
printf 'data "external" "e" {\n  program = ["true"]\n}\n' >>"$dir/main.tf"
refused "a data source of another provider" "$dir" '"external"'

new_root function
printf 'locals {\n  x = provider::time::rfc3339_parse("2020-01-01T00:00:00Z")\n}\n' >>"$dir/main.tf"
refused "a provider function" "$dir" 'provider "time"'

new_root remote-module
printf 'module "m" {\n  source = "terraform-aws-modules/vpc/aws"\n}\n' >>"$dir/main.tf"
refused "a remote module" "$dir" "not local"

new_root module-with-provider
printf 'module "m" {\n  source = "./m"\n}\n' >>"$dir/main.tf"
mkdir -p "$dir/m"
printf 'resource "random_id" "i" {\n  byte_length = 4\n}\n' >"$dir/m/main.tf"
refused "a local module with a resource of another provider" "$dir" "random_id"

new_root test-provider
mkdir -p "$dir/tests"
printf 'mock_provider "aws" {}\n' >"$dir/tests/x.tftest.hcl"
refused "a mocked provider in a test" "$dir" 'provider "aws"'

new_root json
printf '{}\n' >"$dir/extra.tf.json"
refused "JSON configuration" "$dir" "JSON configuration"

new_root lock-other
printf 'provider "registry.terraform.io/hashicorp/aws" {\n  version = "6.0.0"\n}\n' >>"$dir/.terraform.lock.hcl"
refused "the lock file pins another provider" "$dir" "hashicorp/aws"

new_root unbalanced
printf 'resource "github_team" "u" {\n' >>"$dir/main.tf"
refused "a file that cannot be read" "$dir" "braces do not balance"

if [ "$status" -eq 0 ]; then echo "check-providers: the real roots and a clean root pass, and every other provider is refused"; fi
exit "$status"
