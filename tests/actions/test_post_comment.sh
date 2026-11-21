#!/usr/bin/env bash
# terraform-report: post-comment.js (the sticky pull request comment) against a fake GitHub client.
# shellcheck disable=SC2016 # the backticks in the expected text are Markdown, not commands
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need_tool node
WORK="$(new_tmp)"
driver="${ROOT}/tests/actions/post_comment_driver.js"
marker='<!-- terraform-report:fixture:apply -->'
printf '%s\nreport body\n' "${marker}" >"${WORK}/body.md"

run() { # <scenario json>: prints the driver's JSON
  node "${driver}" "$1"
}
scenario() { # <issue> <PR_NUMBER or empty> <comments json> [failList]
  jq -nc --arg path "${WORK}/body.md" --arg marker "${marker}" --argjson issue "$1" --arg pr "$2" --argjson comments "$3" --argjson fail "${4:-false}" \
    '{env: ({COMMENT_PATH: $path, MARKER: $marker} + (if $pr != "" then {PR_NUMBER: $pr} else {} end)), issue: $issue, comments: $comments, failList: $fail}'
}

# A pull request event, no comment yet: creates one on the pull request.
out="$(run "$(scenario 3 "" '[]')")"
assert_eq "pull request event: creates the comment" "create" "$(jq -r '.calls[-1].call' <<<"${out}")"
assert_eq "pull request event: on the event's pull request" "3" "$(jq -r '.calls[-1].issue_number' <<<"${out}")"
assert_contains "the comment is the report" "$(jq -r '.calls[-1].body' <<<"${out}")" "report body"

# The bot's earlier comment with the marker is updated, not duplicated.
out="$(run "$(scenario 3 "" '[{"id":77,"user":{"type":"Bot"},"body":"<!-- terraform-report:fixture:apply -->\nold"}]')")"
assert_eq "existing bot comment: updated" "update" "$(jq -r '.calls[-1].call' <<<"${out}")"
assert_eq "existing bot comment: the same comment" "77" "$(jq -r '.calls[-1].comment_id' <<<"${out}")"

# A person's comment that starts with the marker is not ours.
out="$(run "$(scenario 3 "" '[{"id":78,"user":{"type":"User"},"body":"<!-- terraform-report:fixture:apply -->\nmine"}]')")"
assert_eq "a person's comment is left alone" "create" "$(jq -r '.calls[-1].call' <<<"${out}")"

# Another report (the plan) on the same pull request is a different comment.
out="$(run "$(scenario 3 "" '[{"id":79,"user":{"type":"Bot"},"body":"<!-- terraform-report:fixture:plan -->\nplan"}]')")"
assert_eq "the plan comment is not overwritten by the apply report" "create" "$(jq -r '.calls[-1].call' <<<"${out}")"

# After a merge (a push) the number comes from find-pr.sh.
out="$(run "$(scenario null 9 '[]')")"
assert_eq "push: comments on PR_NUMBER" "9" "$(jq -r '.calls[-1].issue_number' <<<"${out}")"
assert_eq "push: creates the comment" "create" "$(jq -r '.calls[-1].call' <<<"${out}")"

# Nothing to comment on: no API call at all.
out="$(run "$(scenario null "" '[]')")"
assert_eq "no pull request: no API call" "0" "$(jq '.calls | length' <<<"${out}")"
assert_contains "no pull request: a notice says so" "$(jq -r '.notices[0]' <<<"${out}")" "No pull request to comment on"

# A report over the comment limit (60,000 bytes) is replaced by a notice: the marker, the heading and where the full report is.
{ echo "${marker}"; echo "### terraform apply: \`fixture\`"; echo; echo '```text'; head -c 70000 /dev/zero | tr '\0' 'x'; echo; echo '```'; } >"${WORK}/body.md"
out="$(run "$(scenario 3 "" '[]')")"
assert_eq "an oversized report is replaced by a notice under 60,000 bytes" "true" "$(jq '.calls[-1].body | length < 1000' <<<"${out}")"
assert_eq "the notice keeps the marker first, so the comment is still found and updated" "${marker}" "$(jq -r '.calls[-1].body' <<<"${out}" | head -1)"
assert_contains "the notice keeps the heading" "$(jq -r '.calls[-1].body' <<<"${out}")" '### terraform apply: `fixture`'
assert_contains "the notice says where the rest is" "$(jq -r '.calls[-1].body' <<<"${out}")" "The report is too long for a comment (70"
assert_contains "the notice links the run" "$(jq -r '.calls[-1].body' <<<"${out}")" "[workflow run](https://github.com/org/repo/actions/runs/4242)"
assert_not_contains "the notice holds no cut markup" "$(jq -r '.calls[-1].body' <<<"${out}")" '```'
# The limit is in bytes: 40,000 two-byte characters are over it although they are under 60,000 characters.
{ echo "${marker}"; echo "### terraform apply: \`fixture\`"; awk 'BEGIN { for (i = 0; i < 40000; i++) printf "é" }'; echo; } >"${WORK}/body.md"
out="$(run "$(scenario 3 "" '[]')")"
assert_contains "a multibyte report over 60,000 bytes is replaced too" "$(jq -r '.calls[-1].body' <<<"${out}")" "The report is too long for a comment"
# A report within the limit is posted whole.
{ echo "${marker}"; head -c 59000 /dev/zero | tr '\0' 'x'; echo; } >"${WORK}/body.md"
out="$(run "$(scenario 3 "" '[]')")"
assert_eq "a report within the limit is posted whole" "true" "$(jq '.calls[-1].body | length > 59000' <<<"${out}")"

# A token that cannot comment warns; the step does not fail.
printf '%s\nreport body\n' "${marker}" >"${WORK}/body.md"
if out="$(run "$(scenario 3 "" '[]' true)")"; then pass "an API error does not fail the step"; else fail "an API error does not fail the step" "${out}"; fi
assert_contains "API error: warning" "$(jq -r '.warnings[0]' <<<"${out}")" "Could not post the pull request comment"

finish
