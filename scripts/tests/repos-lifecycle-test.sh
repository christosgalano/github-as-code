#!/usr/bin/env bash
# What a Terraform test cannot see: the lifecycle of github_repository.this in terraform/repos/main.tf. A test cannot catch
# prevent_destroy (it is an error, not a failed condition), so this reads the file. The behaviour of ignore_changes is tested in
# terraform/repos/tests/reconcile.tftest.hcl; this keeps the list whole and the guards in place.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
file="terraform/repos/main.tf"
status=0
fail() { echo "repos lifecycle test failed: $*"; status=1; }

# The text of the repository resource only.
block="$(awk '/^resource "github_repository" "this" \{/ {on = 1} on {print} on && /^}/ {exit}' "$file")"
[ -n "$block" ] || { echo "no github_repository.this in ${file}" >&2; exit 2; }

grep -qE '^[[:space:]]*prevent_destroy[[:space:]]*=[[:space:]]*true' <<<"$block" || fail "prevent_destroy = true is missing: removing a file would delete a repository"

# The repository is reconciled on name and archived only. Every other attribute the resource sets is ignored after creation.
ignored="$(awk '/ignore_changes = \[/ {on = 1; next} on && /\]/ {exit} on {gsub(/[ ,]/, ""); print}' <<<"$block")"
for attr in allow_auto_merge allow_forking allow_merge_commit allow_rebase_merge allow_squash_merge allow_update_branch auto_init \
  default_branch delete_branch_on_merge description gitignore_template has_discussions has_downloads has_issues has_projects has_wiki \
  homepage_url ignore_vulnerability_alerts_during_read is_template license_template merge_commit_message merge_commit_title pages security_and_analysis \
  squash_merge_commit_message squash_merge_commit_title template topics visibility vulnerability_alerts web_commit_signoff_required; do
  grep -qx "$attr" <<<"$ignored" || fail "ignore_changes does not list ${attr}"
done
for attr in name archived; do
  ! grep -qx "$attr" <<<"$ignored" || fail "ignore_changes lists ${attr}, which the root reconciles"
done

# Every settable argument of the resource is ignored: a new one added without an ignore would be reconciled.
set_args="$(awk '/^  [a-z_]+[[:space:]]*=/ {print $1}' <<<"$block" | sort -u)"
for attr in $set_args; do
  case "$attr" in name | archived | for_each | depends_on | ignore_changes | prevent_destroy) continue ;; esac
  grep -qx "$attr" <<<"$ignored" || fail "the resource sets ${attr}, which ignore_changes does not list"
done

# archive_on_destroy waits for a sandbox test (an update re-sends the whole repository); a default branch is the template's.
! grep -qE '^[[:space:]]*archive_on_destroy[[:space:]]*=' <<<"$block" || fail "archive_on_destroy is set: it waits for the sandbox test (gap analysis)"
! grep -q 'github_branch_default' terraform/repos/*.tf || fail "github_branch_default is declared: a repository keeps its default branch"

[ "$status" -eq 0 ] && echo "repos lifecycle: prevent_destroy is set and ignore_changes covers everything but name and archived"
exit "$status"
