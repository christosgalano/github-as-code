#!/usr/bin/env bash
# On a pull request, judge what it does to config/ and to the policy data against the base branch's files (scripts/check-change.py).
# The base commit is fetched with the read-only workflow token. A base without scripts/check-change.py predates the change checks: the
# pull request that brings them in is judged by the policy only. Run it before base-policy.sh, which replaces policy/.
set -euo pipefail

: "${BASE_SHA:?BASE_SHA is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"
: "${RUNNER_TEMP:?RUNNER_TEMP is required}"

auth="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
echo "::add-mask::${auth#AUTHORIZATION: basic }"
git -c "http.extraheader=$auth" fetch --no-tags --depth=1 origin "$BASE_SHA"

if ! git cat-file -e "$BASE_SHA:scripts/check-change.py" 2>/dev/null; then
  echo "::notice::The base branch has no change checks yet; skipped."
  exit 0
fi

base="${RUNNER_TEMP}/base"
rm -rf "$base"
mkdir -p "$base"
git archive "$BASE_SHA" config policy/data | tar -x -C "$base"
python3 scripts/check-change.py "$base/config" config \
  --base-policy-data "$base/policy/data" --head-policy-data policy/data
