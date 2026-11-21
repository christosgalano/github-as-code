#!/usr/bin/env bash
# Tests scripts/active-members.sh against a stub `gh`, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

# The stub: `ok-org` has one page of logins, `paged-org` several pages (gh prints them one after the other, in GitHub's spelling),
# `empty-org` has none, `deny-org` is a 403, `boom-org` a server error, `flaky-org` fails once.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"${STUB_DIR}/calls"
# gh api --paginate <path> --jq <filter>
path="$3"
case "$path" in
  orgs/ok-org/members) printf 'Zed\nalice\nBob\n' ;;
  orgs/paged-org/members) printf 'carol\nDave\n'; printf 'erin\nAlice\n'; printf 'frank\n' ;;
  orgs/empty-org/members) ;;
  orgs/deny-org/members) echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1 ;;
  orgs/boom-org/members) echo "gh: Server Error (HTTP 500)" >&2; exit 1 ;;
  orgs/flaky-org/members)
    marker="${STUB_DIR}/flaky-seen"
    if [ -e "$marker" ]; then printf 'alice\nbob\n'; else touch "$marker"; echo 'gh: Server Error (HTTP 500)' >&2; exit 1; fi ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

status=0
export STUB_DIR="$tmp" ACTIVE_MEMBERS_RETRY_SLEEP=0
out="" code=0
run() { # org
  code=0
  out="$(PATH="$tmp/bin:$PATH" "$root/scripts/active-members.sh" "$1" 2>"$tmp/stderr")" || code=$?
}
check() { # name, wanted, got
  if [ "$2" != "$3" ]; then echo "active-members test failed: $1 (wanted $2, got $3)"; status=1; fi
}

run ok-org
check "logins are lowercased and sorted, on one line" '["alice","bob","zed"]' "$out"
check "exit 0" 0 "$code"

run paged-org
check "every page is read, and a login seen twice is listed once" '["alice","carol","dave","erin","frank"]' "$out"

run deny-org
check "a 403 fails closed" 2 "$code"
check "with nothing on stdout" "" "$out"
check "and a message naming the organisation" "yes" "$(grep -q 'members of deny-org' "$tmp/stderr" && echo yes || echo no)"

run boom-org
check "a server error fails closed" 2 "$code"
check "with nothing on stdout" "" "$out"

run flaky-org
check "one failed call is tried again" 0 "$code"
check "and the list is the second answer" '["alice","bob"]' "$out"

run empty-org
check "an empty list fails closed" 2 "$code"
check "with nothing on stdout" "" "$out"
check "and says why" "yes" "$(grep -q 'is empty' "$tmp/stderr" && echo yes || echo no)"

code=0
PATH="$tmp/bin:$PATH" "$root/scripts/active-members.sh" >/dev/null 2>&1 || code=$?
check "no organisation is an error" 1 "$code"

if grep -qE -- '(^| )(-X|--method|-f|-F|--field|--raw-field|--input)( |=)' "$tmp/calls"; then
  echo "active-members test failed: a call was not a plain GET"
  status=1
fi

[ "$status" -eq 0 ] && echo "active-members: the active members are listed lowercased, and a read error or an empty list never looks like a list"
exit "$status"
