#!/usr/bin/env bash
# Tests for report-lib: the shared byte budgets, escapes, fences and output clipping of the reports.
# shellcheck disable=SC2016,SC2015 # backticks are Markdown here; A && B || C reports a pass or a fail
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${here}/lib.sh"
need_tool jq
# shellcheck source=../../.github/actions/report-lib/report-lib.sh
source "${ACTIONS}/report-lib/report-lib.sh"
tmp="$(new_tmp)"
valid_utf8() { iconv -f UTF-8 -t UTF-8 "$1" >"${tmp}/utf8check" 2>/dev/null; }

echo "-- annotation escapes"
assert_eq "message: percent, CR and LF" '100%25%0D%0Aok: a,b' "$(rl_ann_msg $'100%\r\nok: a,b')"
assert_eq "property: also colon and comma" 'a%3Ab%2Cc%0A' "$(rl_ann_prop $'a:b,c\n')"
assert_eq "jq message matches bash" "$(rl_ann_msg $'x%y\nz')" "$(jq -nr -L "$(rl_jq_dir)" 'include "report-lib"; "x%y\nz" | ann_msg')"
assert_eq "jq property matches bash" "$(rl_ann_prop 'a:b,c')" "$(jq -nr -L "$(rl_jq_dir)" 'include "report-lib"; "a:b,c" | ann_prop')"

echo "-- markdown escapes"
assert_eq "text: markup is escaped" '\<details\>\|a\|\`x\`\*\_' "$(rl_md_text '<details>|a|`x`*_')"
assert_eq "cell: newline becomes a space, pipe escaped" 'a b\|c' "$(rl_md_cell $'a\nb|c')"
assert_eq "code: plain" '`a b`' "$(rl_md_code 'a b')"
assert_eq "code: delimiter longer than the backtick run" '``a`b``' "$(rl_md_code 'a`b')"
assert_eq "code: padded when it starts or ends with a backtick" '`` `a ` ``' "$(rl_md_code '`a `')"
assert_eq "code: a longer run" '```a``b```' "$(rl_md_code 'a``b')"
assert_eq "code cell: the pipe is escaped inside the code" '`a\|b`' "$(rl_md_code_cell 'a|b')"
assert_eq "code: empty stays empty" '' "$(rl_md_code '')"

echo "-- clean"
raw="${tmp}/raw"
printf '\033[31mred\033[0m text\r\n::group::terraform plan\n::endgroup::\n::stop-commands::abc123\n::abc123::\nok\007\tTab\n::error::kept\nbad \xff\xfe utf8\n' >"${raw}"
cleaned="$(rl_clean <"${raw}")"
assert_eq "clean: colour codes, CR, grouping and token lines, control characters and bad UTF-8 are gone" \
  $'red text\nok\tTab\n::error::kept\nbad  utf8' "${cleaned}"
assert_eq "clean: valid multibyte text is kept" 'héllo 日本語 🎉' "$(printf 'héllo 日本語 🎉\n' | rl_clean)"

echo "-- fence"
printf 'a ``` b\n`````\n' >"${tmp}/f1"
assert_eq "fence: longer than the longest run" '``````' "$(rl_fence "${tmp}/f1")"
printf 'plain\n' >"${tmp}/f2"
assert_eq "fence: at least three" '```' "$(rl_fence "${tmp}/f2")"
printf 'one\n```\ntwo' >"${tmp}/f3"
block="$(rl_block "${tmp}/f3" text)"
assert_eq "block: a fence inside is not closed early, a missing last newline is added" $'````text\none\n```\ntwo\n````' "${block}"

echo "-- clip"
printf 'aaaa\nbbbb\ncccc\ndddd\n' >"${tmp}/lines"
assert_eq "clip head: whole lines" "2 4" "$(rl_clip head 10 "${tmp}/lines" "${tmp}/o")"
assert_eq "clip head: the first lines" $'aaaa\nbbbb' "$(cat "${tmp}/o")"
assert_eq "clip tail: the last lines" "2 4" "$(rl_clip tail 10 "${tmp}/lines" "${tmp}/o")"
assert_eq "clip tail: content" $'cccc\ndddd' "$(cat "${tmp}/o")"
assert_eq "clip: all fit" "4 4" "$(rl_clip head 1000 "${tmp}/lines" "${tmp}/o")"
printf '日本語日本語日本語\nx\n' >"${tmp}/mb"
assert_eq "clip: a line over the budget is cut at a character" "1 2" "$(rl_clip head 11 "${tmp}/mb" "${tmp}/o")"
assert_eq "clip: the cut is valid UTF-8" "日本語" "$(cat "${tmp}/o")"
valid_utf8 "${tmp}/o" && pass "clip: output is valid UTF-8" || fail "clip: output is valid UTF-8"

echo "-- output fold"
: >"${tmp}/rep"
i=0
while [ "${i}" -lt 3000 ]; do printf 'line %s with ``` fence and 日本語\n' "${i}"; i=$((i + 1)); done >"${tmp}/big"
rl_output_fold "${tmp}/rep" "Full output" false "The job log has the full output." 20000 head "${tmp}/big"
size="$(rl_file_bytes "${tmp}/rep")"
[ "${size}" -le 20000 ] && pass "fold: within the budget (${size} bytes)" || fail "fold: within the budget" "${size} bytes"
assert_eq "fold: RL_USED is what was appended" "${size}" "${RL_USED}"
body="$(cat "${tmp}/rep")"
assert_contains "fold: says how much is shown" "${body}" "Showing "
assert_contains "fold: says where the rest is" "${body}" "The job log has the full output."
assert_contains "fold: the fence is longer than the one inside" "${body}" '````text'
assert_eq "fold: closed once" "1" "$(grep -c '^</details>$' "${tmp}/rep")"
assert_eq "fold: the fence is closed" "2" "$(grep -c '^````' "${tmp}/rep")"
valid_utf8 "${tmp}/rep" && pass "fold: valid UTF-8" || fail "fold: valid UTF-8"
: >"${tmp}/rep"
printf 'short\n' >"${tmp}/small"
rl_output_fold "${tmp}/rep" "Full output" true "" 20000 head "${tmp}/small"
body="$(cat "${tmp}/rep")"
assert_contains "fold: open on request" "${body}" "<details open><summary>Full output</summary>"
assert_not_contains "fold: no notice when everything fits" "${body}" "Showing"
: >"${tmp}/rep"
rl_output_fold "${tmp}/rep" "Full output" false "See the log." 150 head "${tmp}/big"
assert_contains "fold: a budget too small leaves it out and says so" "$(cat "${tmp}/rep")" "Full output left out"
: >"${tmp}/rep"
rl_output_fold "${tmp}/rep" "Full output" false "" 20000 tail "${tmp}/big"
assert_contains "fold: tail keeps the last line" "$(cat "${tmp}/rep")" "line 2999 with"
assert_contains "fold: tail says so" "$(cat "${tmp}/rep")" "(the last ones)"

echo "-- jq helpers"
assert_eq "clip_bytes: cut within the bytes, with an ellipsis" "true" "$(jq -n -L "$(rl_jq_dir)" 'include "report-lib"; ("日本語" * 100 | clip_bytes(100)) | (utf8bytelength <= 100 and endswith("…"))')"
assert_eq "clip_bytes: short text is unchanged" "abc" "$(jq -nr -L "$(rl_jq_dir)" 'include "report-lib"; "abc" | clip_bytes(100)')"
assert_eq "fit_rows: whole rows only" '{"n":2,"used":10,"total":3}' "$(jq -nc -L "$(rl_jq_dir)" 'include "report-lib"; ["aaaa","bbbb","cccc"] | fit_rows(12)')"
assert_eq "showing" "Showing 2 of 9 findings. See the log." "$(jq -nr -L "$(rl_jq_dir)" 'include "report-lib"; showing(2; 9; "findings"; "See the log.")')"

finish
