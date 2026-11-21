#!/usr/bin/env bash
# terraform-report: find-pr.sh with a stub gh (the pull request a report is commented on).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-report/find-pr.sh"
WORK="$(new_tmp)"
stub="${WORK}/bin"
mkdir -p "${stub}"
cat >"${stub}/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"${STUB_LOG}"
[ -z "${STUB_FAIL:-}" ] || { echo "gh: Not Found" >&2; exit 1; }
printf '%s\n' "${STUB_JSON:-[]}"
STUB
chmod +x "${stub}/gh"

find_pr() { # <name> [env...]: output in $WORK/<name>.out, gh arguments in $WORK/<name>.args
  local name="$1"
  shift
  : >"${WORK}/${name}.out"
  : >"${WORK}/${name}.args"
  env PATH="${stub}:${PATH}" STUB_LOG="${WORK}/${name}.args" GITHUB_OUTPUT="${WORK}/${name}.out" \
    GITHUB_REPOSITORY=org/repo GITHUB_SHA=abc123def456 GH_TOKEN=x "$@" "${script}" >"${WORK}/${name}.console" 2>&1
}

# A pull request event already knows its number: no lookup.
find_pr event PR_NUMBER=17
assert_eq "pull request event: the number from the event" "number=17" "$(cat "${WORK}/event.out")"
assert_eq "pull request event: no API call" "" "$(cat "${WORK}/event.args")"

# A push: the merged pull request whose merge commit this is.
json='[{"number":5,"merged_at":"2026-01-01T00:00:00Z","merge_commit_sha":"other"},{"number":9,"merged_at":"2026-01-02T00:00:00Z","merge_commit_sha":"abc123def456"}]'
find_pr merged STUB_JSON="${json}"
assert_eq "push: the pull request that was merged as this commit" "number=9" "$(cat "${WORK}/merged.out")"
assert_eq "push: asks for the pulls of the commit" "api repos/org/repo/commits/abc123def456/pulls" "$(cat "${WORK}/merged.args")"

# A rebase merge changes the SHA: fall back to the first merged pull request listed.
find_pr rebased STUB_JSON='[{"number":12,"merged_at":"2026-01-02T00:00:00Z","merge_commit_sha":"other"}]'
assert_eq "push: falls back to the first merged pull request listed" "number=12" "$(cat "${WORK}/rebased.out")"

# An open pull request that contains the commit (a push to a branch) is not where the report belongs.
find_pr open STUB_JSON='[{"number":3,"merged_at":null,"merge_commit_sha":"abc123def456"}]'
assert_eq "push: an open pull request is never used" "number=" "$(cat "${WORK}/open.out")"
find_pr mixed STUB_JSON='[{"number":3,"merged_at":null,"merge_commit_sha":"abc123def456"},{"number":4,"merged_at":"2026-01-02T00:00:00Z","merge_commit_sha":"x"}]'
assert_eq "push: the merged one is chosen over an open one" "number=4" "$(cat "${WORK}/mixed.out")"

# A run started by hand (a destroy) belongs to no pull request: the newest commit of main is somebody else's change.
find_pr dispatch GITHUB_EVENT_NAME=workflow_dispatch STUB_JSON="${json}"
assert_eq "a run started by hand: no pull request" "number=" "$(cat "${WORK}/dispatch.out")"
assert_eq "a run started by hand: no API call" "" "$(cat "${WORK}/dispatch.args")"
find_pr pushed GITHUB_EVENT_NAME=push STUB_JSON="${json}"
assert_eq "a push event looks the pull request up" "number=9" "$(cat "${WORK}/pushed.out")"

# A direct push has no pull request: empty, not an error.
if find_pr direct STUB_JSON='[]'; then pass "a direct push does not fail"; else fail "a direct push does not fail" "$(cat "${WORK}/direct.console")"; fi
assert_eq "direct push: empty number" "number=" "$(cat "${WORK}/direct.out")"
assert_contains "direct push: says why nothing is posted" "$(cat "${WORK}/direct.console")" "No merged pull request is associated"

# A lookup that fails (no permission) warns and posts nothing; the run goes on.
if find_pr denied STUB_FAIL=1; then pass "a failing lookup does not fail the run"; else fail "a failing lookup does not fail the run" "$(cat "${WORK}/denied.console")"; fi
assert_eq "failing lookup: empty number" "number=" "$(cat "${WORK}/denied.out")"
assert_contains "failing lookup: warning names the permission" "$(cat "${WORK}/denied.console")" "pull-requests: read"

# Output that is not JSON is treated as no pull request.
if find_pr garbage STUB_JSON='not json'; then pass "unreadable output does not fail the run"; else fail "unreadable output does not fail the run" "$(cat "${WORK}/garbage.console")"; fi
assert_eq "unreadable output: empty number" "number=" "$(cat "${WORK}/garbage.out")"

finish
