#!/usr/bin/env bash
# terraform-lint-and-test action: lint-and-test.sh over several directories with real terraform (tflint is turned off here;
# test_lint_and_test_tflint.sh runs it), stub terraform runs for the budget cases, and summary.jq on synthetic results for
# the large ones.
# shellcheck disable=SC2016 # backticks are Markdown in the expected text
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=markup.sh
source "$(dirname "${BASH_SOURCE[0]}")/markup.sh"
# shellcheck source=../../.github/actions/report-lib/report-lib.sh
source "${ACTIONS}/report-lib/report-lib.sh"

need_tool terraform
script="${ACTIONS}/terraform-lint-and-test/lint-and-test.sh"
# The physical path: tflint --recursive prints ../../ file names when its working directory is reached through a symlink.
WORK="$(cd "$(new_tmp)" && pwd -P)"

mkdir -p "${WORK}/ws/clean" "${WORK}/ws/ugly" "${WORK}/ws/also-clean"
cp -R "${FIXTURES}/root/." "${WORK}/ws/clean/"
cp -R "${FIXTURES}/root/." "${WORK}/ws/also-clean/"
cp -R "${FIXTURES}/root/." "${WORK}/ws/ugly/"
printf 'resource "terraform_data" "x" {\ninput    =   "x"\n}\n' >"${WORK}/ws/ugly/extra.tf"
cp "${FIXTURES}/tflint.hcl" "${WORK}/ws/tflint.hcl"

lint_and_test() { # <name> <directories json> [env...]: summary in $WORK/<name>.md, console in $WORK/<name>.console
  local name="$1" dirs="$2"
  shift 2
  : >"${WORK}/${name}.md"
  env GITHUB_WORKSPACE="${WORK}/ws" GITHUB_STEP_SUMMARY="${WORK}/${name}.md" DIRECTORIES="${dirs}" TFLINT_CONFIG=tflint.hcl TESTS=false "$@" \
    "${script}" >"${WORK}/${name}.console" 2>&1
}

# --- a directory that does not exist fails, and the others are still checked ---
if lint_and_test missing '["nope","clean"]' TFLINT=false; then fail "a missing directory fails"; else pass "a missing directory fails"; fi
assert_contains "missing: named" "$(cat "${WORK}/missing.console")" "directory 'nope' does not exist"
assert_contains "missing: the next directory was still checked" "$(cat "${WORK}/missing.console")" "== clean"
assert_contains "missing: the matrix says so" "$(cat "${WORK}/missing.md")" "| \`nope\` | Error (not found) |"
assert_contains "missing: and what to check" "$(cat "${WORK}/missing.md")" "The directory does not exist in this checkout."

# --- an empty list is green and says Skipped, with the reason ---
if lint_and_test empty '[]'; then pass "an empty list passes"; else fail "an empty list passes" "$(cat "${WORK}/empty.console")"; fi
assert_contains "empty: says so in the log" "$(cat "${WORK}/empty.console")" "Skipped: no directories to check."
assert_contains "empty: the summary says Skipped and why" "$(cat "${WORK}/empty.md")" "Skipped: no directories to check (the list of directories is empty)."
assert_not_contains "empty: not a Passed" "$(cat "${WORK}/empty.md")" "Passed:"

# --- directories-glob adds every directory with a .tf file that matches, at any depth, once, after the listed ones ---
glob_ws="${WORK}/globws"
for dir in modules/a modules/b modules/b/sub modules/c/x/y envs/dev envs/prod modules/a/.terraform/modules/m odd/a.b odd/aXb; do
  mkdir -p "${glob_ws}/${dir}"
  printf 'terraform {}\n' >"${glob_ws}/${dir}/main.tf"
done
mkdir -p "${glob_ws}/modules/docs-only"
printf 'notes\n' >"${glob_ws}/modules/docs-only/README.md"
checked() { # <console file>: the directories checked, one line
  sed -n 's/^== //p' "$1" | tr '\n' ' ' | sed 's/ $//'
}
globbed() { # <name> <directories json> <patterns>
  lint_and_test "$1" "$2" GITHUB_WORKSPACE="${glob_ws}" DIRECTORIES_GLOB="$3" FMT_VALIDATE=false TFLINT=false TESTS=true
}
if globbed glob1 '[]' 'modules/*'; then pass "glob: one level passes"; else fail "glob: one level passes" "$(cat "${WORK}/glob1.console")"; fi
assert_eq "glob: * stays in one level and skips a directory without .tf" "modules/a modules/b" "$(checked "${WORK}/glob1.console")"
globbed glob2 '[]' 'modules/**' || true
assert_eq "glob: ** goes to any depth and skips .terraform" "modules/a modules/b modules/b/sub modules/c/x/y" "$(checked "${WORK}/glob2.console")"
globbed glob3 '["envs/dev","modules/a"]' "$(printf 'modules/*\n\n  envs/*  \nmodules/**/y')" || true
assert_eq "glob: added after the listed directories, each once" "envs/dev modules/a modules/b envs/prod modules/c/x/y" "$(checked "${WORK}/glob3.console")"
globbed glob4 '[]' 'odd/a.b' || true
assert_eq "glob: a dot is a dot" "odd/a.b" "$(checked "${WORK}/glob4.console")"
globbed glob5 '[]' 'env?/dev' || true
assert_eq "glob: ? is one character" "envs/dev" "$(checked "${WORK}/glob5.console")"
# A pattern that matches nothing (a typo) would check nothing and pass, so it is refused.
for bad in 'modules/nope/*' 'modules/docs-only' '/modules/*' '../*' 'modules/../../x'; do
  if globbed globbad '["modules/a"]' "${bad}"; then fail "glob: refuses ${bad}"; else pass "glob: refuses ${bad}"; fi
  assert_not_contains "glob: nothing ran for ${bad}" "$(cat "${WORK}/globbad.console")" "== "
  assert_contains "glob: the summary says Failed: no check ran for ${bad}" "$(cat "${WORK}/globbad.md")" "Failed: no check ran. "
done
globbed globbad '[]' 'modules/nope/*' || true
assert_contains "glob: says the pattern matched nothing" "$(cat "${WORK}/globbad.console")" "directories-glob: 'modules/nope/*' matches no directory with a .tf file"
globbed globbad '[]' '../*' || true
assert_contains "glob: says the pattern leaves the repository" "$(cat "${WORK}/globbad.console")" "directories-glob: '../*' is not a pattern inside the repository"

# --- what is not a list of directories inside the repository is refused before anything runs ---
for bad in 'nope' '"clean"' '[1]' '["/etc"]' '["../x"]' '["a/../../x"]' '[""]'; do
  if lint_and_test bad "${bad}"; then fail "refuses directories ${bad}"; else pass "refuses directories ${bad}"; fi
  assert_not_contains "nothing ran for ${bad}" "$(cat "${WORK}/bad.console")" "== "
  assert_contains "the summary says why for ${bad}" "$(cat "${WORK}/bad.md")" "Failed: no check ran. "
done

# --- budgets: one huge fragment cannot starve the others, the omitted count is accurate, failures are not lost ---
mkdir -p "${WORK}/bin"
cat >"${WORK}/bin/terraform" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  init) exit 0 ;;
  test)
    if [ "$(basename "${PWD}")" = "big" ]; then cat "${STUB_BIG}"; else cat "${STUB_SMALL}"; fi
    exit 1
    ;;
esac
STUB
chmod +x "${WORK}/bin/terraform"
{
  echo 'big.tftest.hcl... in progress'
  i=0
  while [ "${i}" -lt 3000 ]; do
    printf '  run "r%s"... fail\nError: Test assertion failed\n\n  on big.tftest.hcl line %s, in run "r%s":\n   1:   condition = false\n\nmessage 日本語 number %s | with `ticks`\n\n' "${i}" "$((i + 1))" "${i}" "${i}"
    i=$((i + 1))
  done
  printf 'big.tftest.hcl... tearing down\nFailure! 0 passed, 3000 failed.\n'
} >"${WORK}/big.out"
printf 'a.tftest.hcl... in progress\n  run "x"... fail\nError: Test assertion failed\n\n  on a.tftest.hcl line 3, in run "x":\n   3:   condition = false\n\nthe small failure\n\na.tftest.hcl... tearing down\nFailure! 0 passed, 1 failed.\n' >"${WORK}/small.out"
for d in big s1 s2 s3 s4 s5; do
  mkdir -p "${WORK}/ws/${d}"
  printf 'terraform {}\n' >"${WORK}/ws/${d}/main.tf"
  printf 'run "x" {\n}\n' >"${WORK}/ws/${d}/a.tftest.hcl"
done
dirs_json='["big","s1","s2","s3","s4","s5"]'
only_tests() { # <name> [env...]
  local name="$1"
  shift
  lint_and_test "${name}" "${dirs_json}" PATH="${WORK}/bin:${PATH}" STUB_BIG="${WORK}/big.out" STUB_SMALL="${WORK}/small.out" FMT_VALIDATE=false TFLINT=false TESTS=true "$@"
}
# A child fragment is capped: the big one does not take the room of the five small ones.
if only_tests cap CHILD_BUDGET=4000 REPORT_BUDGET=60000; then fail "failing tests fail the job"; else pass "failing tests fail the job"; fi
cap="$(cat "${WORK}/cap.md")"
assert_eq "cap: every failing directory has its details" "6" "$(grep -c '^#### terraform test: ' "${WORK}/cap.md")"
assert_contains "cap: the small failures are there" "${cap}" "the small failure"
assert_not_contains "cap: nothing is omitted" "${cap}" "Showing details for"
assert_contains "cap: the big fragment says it was cut" "${cap}" "message 日本語 number"
assert_eq "cap: within the total budget" "yes" "$([ "$(wc -c <"${WORK}/cap.md")" -le 60000 ] && echo yes || echo no)"
assert_contains "cap: the complete totals are in the verdict" "${cap}" "Failed: 6 of 6 directories failed"
assert_markup_closed "cap: markup closed" "${WORK}/cap.md"
assert_valid_text "cap: valid text" "${WORK}/cap.md"
# A small total budget: whole fragments, an accurate omitted count, complete totals.
if only_tests tight CHILD_BUDGET=4000 REPORT_BUDGET=5000; then fail "failing tests fail the job (tight)"; else pass "failing tests fail the job (tight)"; fi
tight="$(cat "${WORK}/tight.md")"
shown="$(grep -c '^#### terraform test: ' "${WORK}/tight.md")"
assert_eq "tight: within the total budget" "yes" "$([ "$(wc -c <"${WORK}/tight.md")" -le 5000 ] && echo yes || echo no)"
assert_contains "tight: the omitted count matches what is shown" "${tight}" "Showing details for ${shown} of 6 failing directories."
assert_contains "tight: the complete verdict" "${tight}" "Failed: 6 of 6 directories failed"
assert_contains "tight: every directory is still in the matrix" "${tight}" "| \`s5\` | Failed |"
assert_markup_closed "tight: markup closed" "${WORK}/tight.md"
assert_valid_text "tight: valid text" "${WORK}/tight.md"
assert_eq "tight: no details are cut in half (one failure diagnosis per shown directory)" "${shown}" "$(grep -c 'Full output' "${WORK}/tight.md")"

# --- scale: summary.jq on synthetic results ---
rules="$(cat "${ACTIONS}/terraform-tflint/rules.json")"
part() { # <part> <budget> <enabled: true|false for fmt, tflint, tests> <input>: one part of the summary
  jq -r -s -L "$(rl_jq_dir)" --arg part "$1" --argjson budget "$2" --argjson rules "${rules}" --arg threshold "" \
    --arg fmt_validate "${3%%,*}" --arg tflint "$(cut -d, -f2 <<<"$3")" --arg tests "${3##*,}" \
    -f "${ACTIONS}/terraform-lint-and-test/summary.jq" "$4"
}
generate() { # <count> <failing> <findings per directory> <name prefix>: one JSON object per directory
  jq -nc --argjson n "$1" --argjson f "$2" --argjson k "$3" --arg p "$4" '
    range(0; $n) as $i
    | {dir: "\($p)/directory-\($i)", exists: true, fmt: (if $i < $f then "failed" else "passed" end), init: "passed", validate: "passed",
       tflint: (if $k > 0 and $i >= $f then "passed" else "passed" end), tflint_findings: (if $i >= $f then $k else 0 end),
       test: "-", failed: ($i < $f), prefix: "\($p)/directory-\($i)/",
       issues: [range(0; (if $i >= $f then $k else 0 end)) | {rule: {name: "terraform_typed_variables", severity: "warning", link: "https://example.test/r"}, message: "variable has no type", range: {filename: "variables.tf", start: {line: (. + 1)}}}]}'
}
for spec in "424 12 aws-units" "274 3 domains" "245 0 configuration-files" "210 40 units"; do
  read -r count failing name <<<"${spec}"
  generate "${count}" "${failing}" 0 "${name}" >"${WORK}/${name}.jsonl"
  head="$(part head 130000 true,true,false "${WORK}/${name}.jsonl")"
  printf '%s\n' "${head}" >"${WORK}/${name}-head.md"
  part inventory 60000 true,true,false "${WORK}/${name}.jsonl" >"${WORK}/${name}-inv.md"
  if [ "${failing}" -gt 0 ]; then
    assert_contains "${name}: the verdict has the complete count" "${head}" "Failed: ${failing} of ${count} directories failed"
  else
    assert_contains "${name}: the verdict has the complete count" "${head}" "Passed: ${count} directories checked, no findings."
  fi
  assert_eq "${name}: the matrix inline has only the failing directories, never hundreds of green rows" "${failing}" "$(grep -c '^| `' "${WORK}/${name}-head.md")"
  assert_contains "${name}: the head points to the fold" "${head}" "All ${count} are listed in the fold"
  assert_not_contains "${name}: no Checks: line" "${head}" "Checks:"
  assert_contains "${name}: the inventory has the enabled columns, whatever the outcome" "$(cat "${WORK}/${name}-inv.md")" "| Directory | terraform fmt | terraform validate | tflint |"
  if [ "${failing}" -gt 0 ]; then
    assert_contains "${name}: the failing rows have the same columns" "${head}" "| Directory | terraform fmt | terraform validate | tflint |"
  fi
  assert_eq "${name}: the inventory is closed" "<details><summary>All ${count} directories checked</summary>" "$(head -1 "${WORK}/${name}-inv.md")"
  assert_eq "${name}: the inventory has every directory" "${count}" "$(grep -c '^| `' "${WORK}/${name}-inv.md")"
  if [ "${failing}" -gt 0 ]; then
    assert_contains "${name}: failing directories come first in the inventory" "$(grep -m1 '^| `' "${WORK}/${name}-inv.md")" "| Failed |"
  fi
  assert_markup_closed "${name}: head markup closed" "${WORK}/${name}-head.md"
  assert_markup_closed "${name}: inventory markup closed" "${WORK}/${name}-inv.md"
done
# The inventory cut by a small budget: whole rows and an accurate count.
part inventory 12000 true,true,false "${WORK}/aws-units.jsonl" >"${WORK}/inv-small.md"
rows="$(grep -c '^| `' "${WORK}/inv-small.md")"
assert_contains "inventory: says how many of how many" "$(cat "${WORK}/inv-small.md")" "Showing ${rows} of 424 directories."
assert_eq "inventory: within the budget" "yes" "$([ "$(wc -c <"${WORK}/inv-small.md")" -le 12000 ] && echo yes || echo no)"
assert_markup_closed "inventory: small budget markup closed" "${WORK}/inv-small.md"
# The enabled columns are stable between outcomes: the same header for an all-green and a failing run, and a disabled tool is not a column.
generate 30 0 0 same >"${WORK}/green.jsonl"
generate 30 5 0 same >"${WORK}/red.jsonl"
assert_eq "columns: same header green and red (in the inventory, a green run has no inline rows)" "$(grep -m1 '^| Directory' <<<"$(part inventory 130000 true,true,true "${WORK}/green.jsonl")")" "$(grep -m1 '^| Directory' <<<"$(part inventory 130000 true,true,true "${WORK}/red.jsonl")")"
assert_eq "columns: and the red head has it too" "$(grep -m1 '^| Directory' <<<"$(part inventory 130000 true,true,true "${WORK}/green.jsonl")")" "$(grep -m1 '^| Directory' <<<"$(part head 130000 true,true,true "${WORK}/red.jsonl")")"
assert_eq "columns: a disabled tool is not a column" "| Directory | terraform fmt | terraform validate | terraform test |" "$(grep -m1 '^| Directory' <<<"$(part head 130000 true,false,true "${WORK}/red.jsonl")")"
# Many tflint findings over many directories: grouped by rule with the complete count, the list cut by the budget with an honest count, why/fix once.
generate 100 0 30 many >"${WORK}/many.jsonl"
part findings 30000 true,true,false "${WORK}/many.jsonl" >"${WORK}/many-findings.md"
assert_contains "many findings: complete totals by rule" "$(cat "${WORK}/many-findings.md")" "| warning | \`terraform_typed_variables\` | 3000 | 100 |"
assert_contains "many findings: the list says how much it shows" "$(cat "${WORK}/many-findings.md")" "of 3000 findings"
assert_eq "many findings: why and fix once" "1" "$(grep -c 'Why: A variable without a type' "${WORK}/many-findings.md")"
assert_eq "many findings: within the budget" "yes" "$([ "$(wc -c <"${WORK}/many-findings.md")" -le 30000 ] && echo yes || echo no)"
assert_markup_closed "many findings: markup closed" "${WORK}/many-findings.md"
# Awkward directory names and text: pipes, backticks, markup, a newline, multibyte, a very long name.
long="$(printf 'd%.0s' $(seq 1 700))"
jq -nc --arg long "${long}" '
  ["a|b", "`tick`", "<b>x</b>", "日本語/ディレクトリ", ("new\nline"), $long] | to_entries[]
  | {dir: .value, exists: true, fmt: "failed", init: "passed", validate: "passed", tflint: "passed", tflint_findings: 0, test: "-", failed: true, prefix: "", issues: []}' >"${WORK}/odd.jsonl"
part head 130000 true,true,false "${WORK}/odd.jsonl" >"${WORK}/odd.md"
assert_contains "odd names: a pipe is escaped" "$(cat "${WORK}/odd.md")" 'a\|b'
assert_contains "odd names: markup stays inside a code span" "$(cat "${WORK}/odd.md")" '| `<b>x</b>` |'
assert_contains "odd names: multibyte survives" "$(cat "${WORK}/odd.md")" "日本語/ディレクトリ"
assert_not_contains "odd names: a long name is clipped, not left whole" "$(cat "${WORK}/odd.md")" "${long}"
assert_eq "odd names: one row per directory, a newline does not split a row" "6" "$(grep -c '^| ' "${WORK}/odd.md" | awk '{ print $1 - 2 }')"
assert_markup_closed "odd names: markup closed" "${WORK}/odd.md"
assert_valid_text "odd names: valid text" "${WORK}/odd.md"

finish
