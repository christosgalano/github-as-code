#!/usr/bin/env bash
# Tests scripts/new-repos.sh against a stub `gh`, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config/repos"

# The stub: `existing-*` exist, `boom-*` is a server error, everything else is a 404.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
repo="${2##*/}"
case "$repo" in
  existing-*) exit 0 ;;
  boom-*) echo "gh: Server Error (HTTP 500)" >&2; exit 1 ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

status=0
run() { PATH="$tmp/bin:$PATH" "$root/scripts/new-repos.sh" example-org "$tmp/config"; }
check() { # name, expected, actual
  if [ "$2" != "$3" ]; then echo "new-repos test failed: $1 (wanted $2, got $3)"; status=1; fi
}

check "no config directory" "[]" "$(PATH="$tmp/bin:$PATH" "$root/scripts/new-repos.sh" example-org "$tmp/nowhere")"
check "no files" "[]" "$(run)"

touch "$tmp/config/repos/existing-api.yaml"
check "an existing repository is not new" "[]" "$(run)"

touch "$tmp/config/repos/brand-new-frontend.yaml" "$tmp/config/repos/another-new-app.yaml"
check "only the missing ones are new" '["another-new-app","brand-new-frontend"]' "$(run)"

touch "$tmp/config/repos/boom-service.yaml"
code=0
run >/dev/null 2>&1 || code=$?
check "a server error is a failure, not 'new'" "2" "$code"

rm "$tmp/config/repos/boom-service.yaml"
code=0
MAX_NEW=1 run >/dev/null 2>&1 || code=$?
check "more missing than MAX_NEW is a failure, not a list" "2" "$code"
check "up to MAX_NEW is listed" '["another-new-app","brand-new-frontend"]' "$(MAX_NEW=2 run)"

[ "$status" -eq 0 ] && echo "new-repos: only repositories that are missing are listed, and an error never looks like new"
exit "$status"
