#!/usr/bin/env bash
# On a pull request, replace policy/ with the base branch's copy, so a change cannot loosen the rule that judges it.
# The base commit is fetched with the read-only workflow token. If the base has no policy/ yet (the first pull request),
# the pull request's own policy stays.
set -euo pipefail

: "${BASE_SHA:?BASE_SHA is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"

auth="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
echo "::add-mask::${auth#AUTHORIZATION: basic }"
git -c "http.extraheader=$auth" fetch --no-tags --depth=1 origin "$BASE_SHA"

if ! git cat-file -e "$BASE_SHA:policy" 2>/dev/null; then
  echo "::notice::The base branch has no policy/ yet; checking with the pull request's own policy."
  exit 0
fi

rm -rf policy
git archive "$BASE_SHA" policy | tar -x
echo "Checking config/ with the policy of the base branch (${BASE_SHA:0:12})."
