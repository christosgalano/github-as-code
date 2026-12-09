#!/usr/bin/env bash
# The Terraform test fixtures hold their own made-up data: no link under terraform/ may point outside the test fixtures. A link to
# config/ would make an organisation's own changes to its configuration break the template's tests.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
status=0
while IFS= read -r link; do
  target="$(cd "$(dirname "$link")" && cd "$(dirname "$(readlink "$link")")" 2>/dev/null && pwd)/$(basename "$(readlink "$link")")" || target=""
  case "$target" in
    "$root"/terraform/*/tests/fixtures/* | "$root"/terraform/tests/fixtures/*) ;;
    *) echo "fixture-links test failed: ${link#"$root"/} points outside the test fixtures (${target:-unresolved})"; status=1 ;;
  esac
done < <(find "$root/terraform" -type l)
[ "$status" -eq 0 ] && echo "fixture-links: every link under terraform/ stays inside the test fixtures"
exit "$status"
