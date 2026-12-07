#!/usr/bin/env bash
# Tests scripts/bootstrap-owner-pr.sh against a stub `gh`: nothing talks to GitHub, and the stub records every call, so the test
# can check what would have been written.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

# The repository example-org/acme-new: default branch `main` (head abc123), a CODEOWNERS whose sha is f00d. The scenario comes from
# the environment: STUB_CODEOWNERS (a file with the content), STUB_PATH (where the file is, default .github/CODEOWNERS), STUB_BRANCH (the branch exists; STUB_BRANCH_CODEOWNERS is its file,
# default the same as on main), STUB_PRS (open pull requests from it), STUB_FAIL ("METHOD path-prefix": that call answers a 500). Every call is logged as "METHOD path"; a PUT's decoded content
# and message are kept, and so are a POST's title and body.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
path="$2"
shift 2
method=GET
fields=()
while [ $# -gt 0 ]; do
  case "$1" in
    --method) method="$2"; shift 2 ;;
    -f) fields+=("$2"); shift 2 ;;
    --jq) shift 2 ;;
    *) shift ;;
  esac
done
echo "${method} ${path}" >>"${STUB_DIR}/calls"
for f in "${fields[@]+"${fields[@]}"}"; do
  case "$f" in
    content=*) printf '%s' "${f#content=}" | base64 --decode >"${STUB_DIR}/put-content" ;;
    message=*) printf '%s' "${f#message=}" >"${STUB_DIR}/put-message" ;;
    title=*) printf '%s' "${f#title=}" >"${STUB_DIR}/pr-title" ;;
    body=*) printf '%s' "${f#body=}" >"${STUB_DIR}/pr-body" ;;
  esac
done
if [ -n "${STUB_FAIL:-}" ] && [ "${method} ${path}" != "${method} ${path#"${STUB_FAIL#* }"}" ] && [ "${STUB_FAIL%% *}" = "$method" ]; then
  echo "gh: Server Error (HTTP 500)" >&2
  exit 1
fi
case "${method} ${path}" in
  "GET repos/example-org/acme-new") echo main ;;
  "GET repos/example-org/acme-new/contents/${STUB_PATH:-.github/CODEOWNERS}?ref=main")
    if [ -z "${STUB_CODEOWNERS:-}" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
    echo "f00d $(base64 <"$STUB_CODEOWNERS" | tr -d '\n')" ;;
  "GET repos/example-org/acme-new/contents/${STUB_PATH:-.github/CODEOWNERS}?ref=set-owner-team")
    f="${STUB_BRANCH_CODEOWNERS:-${STUB_CODEOWNERS:-}}"
    if [ -z "${STUB_BRANCH:-}" ] || [ -z "$f" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
    echo "b0b0 $(base64 <"$f" | tr -d '\n')" ;;
  "GET repos/example-org/acme-new/branches/set-owner-team")
    if [ -n "${STUB_BRANCH:-}" ]; then echo set-owner-team; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi ;;
  "GET repos/example-org/acme-new/pulls?state=open&head=example-org:set-owner-team") echo "${STUB_PRS:-0}" ;;
  "GET repos/example-org/acme-new/branches/main") echo abc123 ;;
  "POST repos/example-org/acme-new/git/refs") echo '{}' ;;
  "PUT repos/example-org/acme-new/contents/${STUB_PATH:-.github/CODEOWNERS}") echo '{}' ;;
  "POST repos/example-org/acme-new/pulls") echo "https://github.com/example-org/acme-new/pull/1" ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

printf '# Owners\n# * @example-org/<owner-team>\n/docs/ @example-org/docs\n' >"$tmp/with-placeholder"
printf '# Owners\n* @example-org/acme-team\n' >"$tmp/with-owner"
printf '# Owners\n* @example-org/another-team\n' >"$tmp/with-other-owner"
printf '# Owners\n/docs/ @example-org/docs\n' >"$tmp/without"

printf 'repository: acme-repository-template\n' >"$tmp/template-repository.yaml"

status=0
export STUB_DIR="$tmp"
export TEMPLATE_FILE="$tmp/template-repository.yaml"
out="" code=0
reset() { rm -f "$tmp/calls" "$tmp/put-content" "$tmp/put-message" "$tmp/pr-title" "$tmp/pr-body"; touch "$tmp/calls"; }
run() { # args after the org and repo
  code=0
  out="$(PATH="$tmp/bin:$PATH" "$root/scripts/bootstrap-owner-pr.sh" example-org acme-new "$@" 2>&1)" || code=$?
}
check() { # name, wanted, got
  if [ "$2" != "$3" ]; then echo "bootstrap-owner-pr test failed: $1 (wanted: $2; got: $3)"; status=1; fi
}
wrote() { grep -cE '^(POST|PUT|PATCH|DELETE) ' "$tmp/calls" || true; }
has() { # name, text
  if ! grep -qF -- "$2" <<<"$out"; then echo "bootstrap-owner-pr test failed: $1 (missing: $2; got: $out)"; status=1; fi
}

# no template repository: nothing to do, and nothing is called
reset
TEMPLATE_FILE="$tmp/absent.yaml" STUB_CODEOWNERS="$tmp/with-placeholder" run acme-team
check "without a template repository it succeeds" 0 "$code"
check "and calls nothing" 0 "$(wc -l <"$tmp/calls" | tr -d ' ')"
has "and says so" "no template repository"

# fresh repository: branch, commit, pull request, in that order
reset
STUB_CODEOWNERS="$tmp/with-placeholder" run acme-team
check "a fresh repository succeeds" 0 "$code"
check "the calls that write, in order" "POST repos/example-org/acme-new/git/refs,PUT repos/example-org/acme-new/contents/.github/CODEOWNERS,POST repos/example-org/acme-new/pulls" \
  "$(grep -E '^(POST|PUT) ' "$tmp/calls" | paste -sd, -)"
check "the placeholder is replaced and nothing else changes" "$(printf '# Owners\n* @example-org/acme-team\n/docs/ @example-org/docs\n')" "$(cat "$tmp/put-content")"
check "the commit message" "chore: set the owner team to acme-team" "$(cat "$tmp/put-message")"
check "the pull request title" "chore: set the owner team to acme-team" "$(cat "$tmp/pr-title")"
check "the pull request body" "Replaces the placeholder in .github/CODEOWNERS with @example-org/acme-team, so the team reviews every change. Review and merge it." "$(cat "$tmp/pr-body")"
has "the pull request is reported" "https://github.com/example-org/acme-new/pull/1"
check "a CODEOWNERS in .github/ is the only one read" "GET repos/example-org/acme-new/contents/.github/CODEOWNERS?ref=main" \
  "$(grep -E '^GET repos/example-org/acme-new/contents/' "$tmp/calls" | paste -sd, -)"

# CODEOWNERS where else GitHub reads it: the root, then docs/, each only when the ones before it are absent
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_PATH=CODEOWNERS run acme-team
check "a CODEOWNERS at the root succeeds" 0 "$code"
check "after .github/ is found absent" "GET repos/example-org/acme-new/contents/.github/CODEOWNERS?ref=main,GET repos/example-org/acme-new/contents/CODEOWNERS?ref=main" \
  "$(grep -E '^GET repos/example-org/acme-new/contents/' "$tmp/calls" | paste -sd, -)"
check "the root file is the one committed" "POST repos/example-org/acme-new/git/refs,PUT repos/example-org/acme-new/contents/CODEOWNERS,POST repos/example-org/acme-new/pulls" \
  "$(grep -E '^(POST|PUT) ' "$tmp/calls" | paste -sd, -)"
check "with the placeholder replaced" "$(printf '# Owners\n* @example-org/acme-team\n/docs/ @example-org/docs\n')" "$(cat "$tmp/put-content")"
check "and the pull request body names it" "Replaces the placeholder in CODEOWNERS with @example-org/acme-team, so the team reviews every change. Review and merge it." "$(cat "$tmp/pr-body")"
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_PATH=docs/CODEOWNERS run acme-team
check "a CODEOWNERS in docs/ succeeds" 0 "$code"
check "after .github/ and the root are found absent" "GET repos/example-org/acme-new/contents/.github/CODEOWNERS?ref=main,GET repos/example-org/acme-new/contents/CODEOWNERS?ref=main,GET repos/example-org/acme-new/contents/docs/CODEOWNERS?ref=main" \
  "$(grep -E '^GET repos/example-org/acme-new/contents/' "$tmp/calls" | paste -sd, -)"
check "the docs/ file is the one committed" "PUT repos/example-org/acme-new/contents/docs/CODEOWNERS" "$(grep -E '^PUT ' "$tmp/calls")"
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_PATH=docs/CODEOWNERS STUB_BRANCH=1 run acme-team
check "a branch left by an earlier run is read at the same path" "PUT repos/example-org/acme-new/contents/docs/CODEOWNERS,POST repos/example-org/acme-new/pulls" \
  "$(grep -E '^(POST|PUT) ' "$tmp/calls" | paste -sd, -)"
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_PATH=CODEOWNERS STUB_FAIL="GET repos/example-org/acme-new/contents/.github/" run acme-team
check "an error that is not a 404 on .github/CODEOWNERS is a failure, not a reason to look elsewhere" 1 "$code"
check "that writes nothing" 0 "$(wrote)"

# the signoff trailer
reset
STUB_CODEOWNERS="$tmp/with-placeholder" run acme-team "Dev Bot <bot@example.com>"
check "with a signoff succeeds" 0 "$code"
check "the commit message has the trailer" "$(printf 'chore: set the owner team to acme-team\n\nSigned-off-by: Dev Bot <bot@example.com>')" "$(cat "$tmp/put-message")"
check "the pull request title has none" "chore: set the owner team to acme-team" "$(cat "$tmp/pr-title")"

# already set: this team's, or one a person chose
reset
STUB_CODEOWNERS="$tmp/with-owner" run acme-team
check "an owner line already set is a success" 0 "$code"
check "that writes nothing" 0 "$(wrote)"
has "and says so" "owner already set"
reset
STUB_CODEOWNERS="$tmp/with-other-owner" run acme-team
check "another team's owner line is left alone" 0 "$code"
check "and nothing is written" 0 "$(wrote)"

# the branch exists from an earlier run that stopped partway: finish it
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_BRANCH=1 STUB_BRANCH_CODEOWNERS="$tmp/with-owner" run acme-team
check "a branch with the commit and no pull request is finished" 0 "$code"
check "by opening the pull request only" "POST repos/example-org/acme-new/pulls" "$(grep -E '^(POST|PUT) ' "$tmp/calls" | paste -sd, -)"
has "and says so" "branch set-owner-team already exists"
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_BRANCH=1 run acme-team
check "a branch without the commit is finished" 0 "$code"
check "by the commit and the pull request, no new branch" "PUT repos/example-org/acme-new/contents/.github/CODEOWNERS,POST repos/example-org/acme-new/pulls" \
  "$(grep -E '^(POST|PUT) ' "$tmp/calls" | paste -sd, -)"
check "the commit replaces the placeholder" "$(printf '# Owners\n* @example-org/acme-team\n/docs/ @example-org/docs\n')" "$(cat "$tmp/put-content")"
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_BRANCH=1 STUB_BRANCH_CODEOWNERS="$tmp/with-other-owner" run acme-team
check "a branch with something else on it is a failure" 1 "$code"
check "that writes nothing" 0 "$(wrote)"
has "and names the branch" "neither the owner line nor the placeholder"
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_BRANCH=1 STUB_PRS=1 run acme-team
check "a branch with an open pull request is a success" 0 "$code"
check "that writes nothing" 0 "$(wrote)"

# an open pull request from it (the branch is gone, which GitHub does not allow for an open one, but the check is its own)
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_PRS=1 run acme-team
check "an open pull request is a success" 0 "$code"
check "that writes nothing" 0 "$(wrote)"
has "and says so" "an open pull request from set-owner-team already exists"

# the placeholder is missing
reset
STUB_CODEOWNERS="$tmp/without" run acme-team
check "no placeholder and no owner is a failure" 1 "$code"
check "that writes nothing" 0 "$(wrote)"
has "and names the line" '# * @example-org/<owner-team>'
reset
run acme-team
check "no CODEOWNERS file is a failure" 1 "$code"
check "that writes nothing" 0 "$(wrote)"
has "and names the places it looked" "has no CODEOWNERS (.github/, root or docs/) on main"

# an API error midway says what was done
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_FAIL="PUT repos/example-org/acme-new/contents" run acme-team
check "an error on the commit is a failure" 1 "$code"
has "it names the call" "commit .github/CODEOWNERS to set-owner-team"
has "and what was done before" "done before the error: created branch set-owner-team from main"
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_FAIL="POST repos/example-org/acme-new/pulls" run acme-team
check "an error on the pull request is a failure" 1 "$code"
has "it says the branch and commit are there" "committed .github/CODEOWNERS to set-owner-team"
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_FAIL="POST repos/example-org/acme-new/git/refs" run acme-team
check "an error on the first write is a failure" 1 "$code"
has "nothing was done" "done before the error: nothing"
reset
STUB_CODEOWNERS="$tmp/with-placeholder" STUB_FAIL="GET repos/example-org/acme-new/branches/set-owner-team" run acme-team
check "an error that is not a 404 on the branch check is a failure, not 'absent'" 1 "$code"
check "that writes nothing" 0 "$(wrote)"

# usage
code=0
PATH="$tmp/bin:$PATH" "$root/scripts/bootstrap-owner-pr.sh" example-org acme-new 2>/dev/null || code=$?
check "a missing argument is a usage error" 1 "$((code == 0 ? 0 : 1))"
code=0
PATH="$tmp/bin:$PATH" "$root/scripts/bootstrap-owner-pr.sh" example-org 'acme new' acme-team 2>/dev/null || code=$?
check "a repository name that is not a name is refused" 2 "$code"

[ "$status" -eq 0 ] && echo "bootstrap-owner-pr: the owner pull request is made once, a run that stopped partway is finished, and nothing is written when it is already there or on the way"
exit "$status"
