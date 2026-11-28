#!/usr/bin/env bash
# Exercises the apply guard with a stub GitHub API. No repository settings are read or changed.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
export PATH="$tmp/bin:$PATH"
export CALLS="$tmp/calls"

cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" = api && "$2" = repos/example-org/example-repo/environments/* ]]
environment="${2##*/}"
echo "$environment" >> "$CALLS"
case "${environment}:${BROKEN:-}" in
  org-plan:unreadable) exit 1 ;;
  org-plan:missing) echo '{"protection_rules":[]}' ;;
  org-plan:empty) echo '{"protection_rules":[{"type":"required_reviewers","prevent_self_review":true,"reviewers":[]}]}' ;;
  org-plan:unknown-reviewer) echo '{"protection_rules":[{"type":"required_reviewers","prevent_self_review":true,"reviewers":[{}]}]}' ;;
  org-plan:self-review)
    echo '{"protection_rules":[{"type":"required_reviewers","prevent_self_review":false,"reviewers":[{"type":"Team","reviewer":{"id":42}}]}]}'
    ;;
  org-plan:invalid) echo 'not JSON' ;;
  *)
    echo '{"protection_rules":[{"type":"required_reviewers","prevent_self_review":true,"reviewers":[{"type":"Team","reviewer":{"id":42}}]}]}'
    ;;
esac
STUB
chmod +x "$tmp/bin/gh"

run() {
  local mode="$1" broken="$2"
  shift 2
  : > "$CALLS"
  TF_APPLY_MODE="$mode" BROKEN="$broken" "$root/scripts/check-apply-mode.sh" example-org/example-repo "$@" > "$tmp/out" 2>&1
}

run '' ''
[[ "$(cat "$CALLS")" = $'identity-apply\nrepos-apply\norg-plan\norg-apply' ]]
run reviewed '' repos-apply
[[ "$(cat "$CALLS")" = repos-apply ]]

for broken in unreadable missing empty unknown-reviewer self-review invalid; do
  if run reviewed "$broken"; then
    echo "expected reviewed mode to refuse $broken" >&2
    exit 1
  fi
  grep -q '::error::.*org-plan' "$tmp/out"
done

run on-merge unreadable
[[ ! -s "$CALLS" ]]
if run typo ''; then
  echo "expected an unknown mode to fail" >&2
  exit 1
fi
[[ ! -s "$CALLS" ]]
grep -q 'TF_APPLY_MODE' "$tmp/out"

echo "check-apply-mode: reviewer protection is required unless on-merge is explicit"
