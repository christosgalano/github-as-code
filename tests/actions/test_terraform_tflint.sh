#!/usr/bin/env bash
# terraform-tflint action: lint.sh with the bundled terraform ruleset only (no plugin download), so it runs offline.
# Real tflint for what it finds, a stub tflint for synthetic reports (thousands of findings, odd text, crashes).
# shellcheck disable=SC2016 # backticks are Markdown in the expected text
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=markup.sh
source "$(dirname "${BASH_SOURCE[0]}")/markup.sh"
# shellcheck source=../../.github/actions/report-lib/report-lib.sh
source "${ACTIONS}/report-lib/report-lib.sh"

need_tool tflint

script="${ACTIONS}/terraform-tflint/lint.sh"
# The physical path: tflint --recursive prints ../../ file names when its working directory is reached through a symlink
# (macOS /var and /tmp), so the tests do not start from one.
WORK="$(cd "$(new_tmp)" && pwd -P)"

cat >"${WORK}/tflint.hcl" <<'EOF'
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

rule "terraform_unused_declarations" {
  enabled = true
}
EOF

lint() { # <name> <dir> [env...]
  local name="$1" dir="$2"
  shift 2
  : >"${WORK}/${name}.md"
  (cd "${dir}" && env GITHUB_STEP_SUMMARY="${WORK}/${name}.md" GITHUB_WORKSPACE="${WORK}" CONFIG="${WORK}/tflint.hcl" "$@" \
    "${script}" >"${WORK}/${name}.console" 2>&1)
}

mkdir -p "${WORK}/clean"
cp -R "${FIXTURES}/root/." "${WORK}/clean/"
if lint clean "${WORK}/clean"; then pass "clean root passes"; else fail "clean root passes" "$(cat "${WORK}/clean.console")"; fi
assert_eq "a clean directory renders its success: heading and verdict" $'### tflint: `clean`\n\nPassed: no findings.' "$(cat "${WORK}/clean.md")"
assert_contains "a clean directory says so in the log" "$(cat "${WORK}/clean.console")" "tflint: no findings in clean"

mkdir -p "${WORK}/dirty"
cp -R "${FIXTURES}/root/." "${WORK}/dirty/"
printf 'variable "never_used" {\n  type = string\n}\n' >"${WORK}/dirty/unused.tf"
if lint dirty "${WORK}/dirty"; then fail "an unused variable fails"; else pass "an unused variable fails"; fi
dirty="$(cat "${WORK}/dirty.md")"
assert_contains "summary: heading names the directory" "${dirty}" "### tflint: \`dirty\`"
assert_eq "summary: the verdict is the first line after the heading" "Failed: 1 finding (1 warning)." "$(sed -n 3p "${WORK}/dirty.md")"
assert_contains "summary: what to change to fail on less" "${dirty}" "To fail only on errors, set minimum-failure-severity: error."
assert_contains "summary: table row" "${dirty}" "| warning | \`terraform_unused_declarations\` | 1 | \`dirty/unused.tf:1\`: variable \"never\\_used\" is declared but not used |"
assert_not_contains "a few findings need no collapsed list" "${dirty}" "<details"
assert_not_contains "no Checks: line" "${dirty}" "Checks:"
assert_contains "summary: why the rule matters" "${dirty}" "  - Why: A variable, local value or data source that nothing uses is dead code."
assert_contains "summary: how to fix" "${dirty}" "  - Fix: Remove it, or use it."
assert_contains "summary: link to the rule" "${dirty}" "([rule docs](https://github.com/terraform-linters/tflint-ruleset-terraform/"
assert_contains "annotation: on the file and line" "$(cat "${WORK}/dirty.console")" "::warning file=dirty/unused.tf,line=1,endLine=1,title=tflint terraform_unused_declarations::variable \"never_used\" is declared but not used"
assert_contains "annotation for the failure" "$(cat "${WORK}/dirty.console")" "::error::tflint failed in dirty"

# Recursive by default; --recursive off lints only the directory itself. The location is from the repository root.
mkdir -p "${WORK}/tree/sub"
cp -R "${FIXTURES}/root/." "${WORK}/tree/"
printf 'variable "never_used" {\n  type = string\n}\n' >"${WORK}/tree/sub/unused.tf"
if lint recursive "${WORK}/tree"; then fail "recursive finds the finding in a subdirectory"; else pass "recursive finds the finding in a subdirectory"; fi
assert_contains "recursive: the location names the subdirectory, from the repository root" "$(cat "${WORK}/recursive.md")" "\`tree/sub/unused.tf:1\`"
assert_not_contains "recursive: no ../ in a location" "$(cat "${WORK}/recursive.md")$(cat "${WORK}/recursive.console")" "../"
if lint flat "${WORK}/tree" RECURSIVE=false; then pass "recursive: false ignores the subdirectory"; else fail "recursive: false ignores the subdirectory" "$(cat "${WORK}/flat.console")"; fi

# The threshold: the same warning passes at error and fails at warning; a bad value is refused.
if lint sev-error "${WORK}/dirty" MIN_SEVERITY=error; then pass "minimum-failure-severity error: a warning does not fail"; else fail "minimum-failure-severity error: a warning does not fail" "$(cat "${WORK}/sev-error.console")"; fi
assert_contains "severity error: the finding is still shown" "$(cat "${WORK}/sev-error.console")" "never_used"
assert_contains "severity error: the summary says it is below the threshold" "$(cat "${WORK}/sev-error.md")" "Passed: 1 finding (1 warning), none at or above the failure threshold (error)."
assert_contains "severity error: the finding stays in the table" "$(cat "${WORK}/sev-error.md")" "| warning | \`terraform_unused_declarations\` | 1 |"
if lint sev-warning "${WORK}/dirty" MIN_SEVERITY=warning; then fail "minimum-failure-severity warning: a warning fails"; else pass "minimum-failure-severity warning: a warning fails"; fi
assert_contains "severity warning: the summary names the threshold" "$(cat "${WORK}/sev-warning.md")" "Findings at warning or above fail the run."
if lint sev-bad "${WORK}/clean" MIN_SEVERITY=loud; then fail "an unknown severity is refused"; else pass "an unknown severity is refused"; fi
assert_contains "unknown severity: message" "$(cat "${WORK}/sev-bad.console")" "must be error, warning or notice"
assert_contains "unknown severity: the summary says so" "$(cat "${WORK}/sev-bad.md")" "Failed: tflint could not run. minimum-failure-severity must be error, warning or notice, got 'loud'"

# Invalid syntax: tflint prints no report in recursive mode. That is an error with its message, not a pass.
mkdir -p "${WORK}/broken"
cp -R "${FIXTURES}/root/." "${WORK}/broken/"
printf 'variable "x" {\n  type = \n' >"${WORK}/broken/bad.tf"
if lint broken "${WORK}/broken"; then fail "invalid syntax fails"; else pass "invalid syntax fails"; fi
assert_contains "invalid syntax: annotation has the message, without colour codes" "$(cat "${WORK}/broken.console")" "::error::Failed to run in .; exit status 1%0A%0AFailed to load the root module; bad.tf:2,10-3,1: Invalid expression"
assert_contains "invalid syntax: the summary has the message" "$(cat "${WORK}/broken.md")" "bad.tf"
assert_contains "invalid syntax: the summary says tflint reported an error" "$(cat "${WORK}/broken.md")" "Failed: tflint reported 1 error."
assert_not_contains "invalid syntax: no colour codes in the summary" "$(cat "${WORK}/broken.md")" "[31m"
assert_markup_closed "invalid syntax: markup closed" "${WORK}/broken.md"

# A relative config path is from the workspace root.
cp "${WORK}/tflint.hcl" "${WORK}/.tflint.hcl"
if lint relative "${WORK}/clean" CONFIG=.tflint.hcl; then pass "relative config path"; else fail "relative config path" "$(cat "${WORK}/relative.console")"; fi

# A missing config is a clear error.
if lint missing "${WORK}/clean" CONFIG=nope.hcl; then fail "missing config fails"; else pass "missing config fails"; fi
assert_contains "missing config: message" "$(cat "${WORK}/missing.console")" "config file not found: nope.hcl"
assert_contains "missing config: the summary says why and what to do" "$(cat "${WORK}/missing.md")" "Failed: tflint could not run. config file not found: nope.hcl. Add a .tflint.hcl to the repository root."

# A config tflint cannot read: tflint --init fails, and the summary has its output.
printf 'plugin "terraform" {\n' >"${WORK}/broken.hcl"
if lint badconfig "${WORK}/clean" CONFIG="${WORK}/broken.hcl"; then fail "a config tflint cannot read fails"; else pass "a config tflint cannot read fails"; fi
assert_contains "broken config: the summary says tflint --init failed" "$(cat "${WORK}/badconfig.md")" "Failed: tflint could not run. tflint --init failed in clean"
assert_contains "broken config: with tflint's own message" "$(cat "${WORK}/badconfig.md")" "broken.hcl"

# Under RESULT_DIR (terraform-lint-and-test): results lines, tflint.json, no heading or verdict of its own.
mkdir -p "${WORK}/rd-clean" "${WORK}/rd-dirty" "${WORK}/rd-sev" "${WORK}/rd-broken"
lint rdclean "${WORK}/clean" RESULT_DIR="${WORK}/rd-clean"
assert_eq "bundle: clean results" $'tflint=passed\ntflint_findings=0' "$(cat "${WORK}/rd-clean/results")"
assert_eq "bundle: clean writes nothing" "" "$(cat "${WORK}/rdclean.md")"
lint rddirty "${WORK}/dirty" RESULT_DIR="${WORK}/rd-dirty" || true
assert_eq "bundle: findings results" $'tflint=failed\ntflint_findings=1' "$(cat "${WORK}/rd-dirty/results")"
assert_eq "bundle: the findings are kept for the bundle report" "dirty/" "$(jq -r .prefix "${WORK}/rd-dirty/tflint.json")"
assert_eq "bundle: findings, one" "1" "$(jq '.issues | length' "${WORK}/rd-dirty/tflint.json")"
assert_eq "bundle: findings render in the bundle, not here" "" "$(cat "${WORK}/rddirty.md")"
lint rdsev "${WORK}/dirty" RESULT_DIR="${WORK}/rd-sev" MIN_SEVERITY=error
assert_eq "bundle: below the threshold passes with its count" $'tflint=passed\ntflint_findings=1' "$(cat "${WORK}/rd-sev/results")"
lint rdbroken "${WORK}/broken" RESULT_DIR="${WORK}/rd-broken" || true
assert_eq "bundle: a run that could not lint is an error, not a finding" $'tflint=error\ntflint_findings=0' "$(cat "${WORK}/rd-broken/results")"
assert_not_contains "bundle: no verdict of its own" "$(cat "${WORK}/rdbroken.md")" "Failed:"
assert_contains "bundle: but the message is kept" "$(cat "${WORK}/rdbroken.md")" "bad.tf"

# Stub tflint: synthetic reports for the cases real tflint cannot be made to produce on demand.
mkdir -p "${WORK}/bin" "${WORK}/stubdir"
cat >"${WORK}/bin/tflint" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do
  case "${a}" in
    --version | --init) echo "TFLint version stub"; exit 0 ;;
  esac
done
[ ! -f "${STUB_JSON}" ] || cat "${STUB_JSON}"
[ ! -f "${STUB_ERR:-}" ] || cat "${STUB_ERR}" >&2
exit "${STUB_CODE:-0}"
STUB
chmod +x "${WORK}/bin/tflint"
stub() { # <name> <exit code> [env...]: the stub prints $WORK/<name>.json
  local name="$1" code="$2"
  shift 2
  lint "${name}" "${WORK}/stubdir" PATH="${WORK}/bin:${PATH}" STUB_JSON="${WORK}/${name}.json" STUB_CODE="${code}" "$@"
}
issues() { # <count> <rule> <severity> <message prefix>: JSON issues
  jq -nc --argjson n "$1" --arg rule "$2" --arg sev "$3" --arg msg "$4" '[range(0; $n) | {rule: {name: $rule, severity: $sev, link: "https://example.test/rule"}, message: "\($msg) \(.)", range: {filename: "f\(. % 40).tf", start: {line: (. + 1), column: 1}, end: {line: (. + 1), column: 9}}}]'
}

# Many findings of one rule are one table row with a count and the first places, the whole list is in a fold.
jq -nc --argjson i "$(issues 60 terraform_typed_variables warning 'variable has no type:')" '{issues: $i, errors: []}' >"${WORK}/many.json"
if stub many 2; then fail "60 findings fail"; else pass "60 findings fail"; fi
many="$(cat "${WORK}/many.md")"
assert_contains "many: the verdict counts them all" "${many}" "Failed: 60 findings (60 warnings)."
assert_eq "many: one table row for 60 findings" "1" "$(grep -c '^| warning | `terraform_typed_variables` | 60 |' "${WORK}/many.md")"
assert_contains "many: the count and the first three places" "${many}" "| warning | \`terraform_typed_variables\` | 60 | "
assert_contains "many: every finding is in the fold" "${many}" "<details open><summary>Findings (60)</summary>"
assert_contains "many: the last finding is in the fold" "${many}" "variable has no type: 59"
assert_eq "many: the why and fix appear once" "1" "$(grep -c 'Why: A variable without a type' "${WORK}/many.md")"
assert_eq "many: annotations stop at 50, then one notice" "51" "$(grep -c '^::warning file=\|^::notice::' "${WORK}/many.console")"
assert_contains "many: the notice says where the rest is" "$(cat "${WORK}/many.console")" "::notice::tflint: 10 more findings are not annotated; the job summary lists them"
assert_markup_closed "many: markup closed" "${WORK}/many.md"

# Severity order in the table: error, warning, notice; each in its own row.
jq -nc --argjson a "$(issues 2 rule_n notice 'n')" --argjson b "$(issues 2 rule_e error 'e')" --argjson c "$(issues 2 rule_w warning 'w')" '{issues: ($a + $c + $b), errors: []}' >"${WORK}/order.json"
if stub order 2; then fail "errors and warnings fail"; else pass "errors and warnings fail"; fi
assert_contains "order: the verdict counts by severity" "$(cat "${WORK}/order.md")" "Failed: 6 findings (2 errors, 2 warnings, 2 notices)."
assert_eq "order: errors, then warnings, then notices" "rule_e,rule_w,rule_n" "$(grep '^| \(error\|warning\|notice\) ' "${WORK}/order.md" | sed 's/^| [a-z]* | `\([a-z_]*\)`.*/\1/' | paste -sd, -)"
# Below the threshold: the notice-only findings pass with the table shown (the exit code is tflint's, 0).
jq -nc --argjson a "$(issues 2 rule_n notice 'n')" '{issues: $a, errors: []}' >"${WORK}/below.json"
if stub below 0 MIN_SEVERITY=error; then pass "findings below the threshold pass"; else fail "findings below the threshold pass"; fi
assert_contains "below: Passed, with the count and the threshold" "$(cat "${WORK}/below.md")" "Passed: 2 findings (2 notices), none at or above the failure threshold (error)."
assert_not_contains "below: not an error annotation" "$(cat "${WORK}/below.console")" "::error::"

# Awkward text: pipes, backticks, markup, newlines, multibyte and a very long message.
long="$(printf 'x%.0s' $(seq 1 2500))"
jq -nc --arg long "${long}" '{issues: ([
  {rule: {name: "terraform_unused_declarations", severity: "warning", link: "https://example.test/r"}, message: "has a | pipe, `ticks`, <b>tags</b>, *stars*, a 日本語 value\nand a second line", range: {filename: "a|b.tf", start: {line: 1, column: 1}, end: {line: 1, column: 5}}},
  {rule: {name: "terraform_unused_declarations", severity: "warning", link: "https://example.test/r"}, message: $long, range: {filename: "long.tf", start: {line: 2, column: 1}, end: {line: 2, column: 5}}}] | . + .), errors: []}' >"${WORK}/odd.json"
if stub odd 2 REPORT_BUDGET=30000; then fail "odd text fails"; else pass "odd text fails"; fi
assert_contains "odd: markup is escaped in the table" "$(cat "${WORK}/odd.md")" 'has a \| pipe, \`ticks\`, \<b\>tags\</b\>'
assert_contains "odd: multibyte survives" "$(cat "${WORK}/odd.md")" "日本語"
assert_not_contains "odd: a long message is clipped, not left whole" "$(cat "${WORK}/odd.md")" "${long}"
assert_markup_closed "odd: markup closed" "${WORK}/odd.md"
assert_valid_text "odd: valid text" "${WORK}/odd.md"
assert_eq "odd: a newline in a message does not split a row (one table row, four finding rows)" "5" "$(grep -c '^| warning ' "${WORK}/odd.md")"

# A large report with a small budget: whole rows, an accurate count of what is left out, the markup still closed.
issues 3000 terraform_typed_variables warning 'variable has no type, a rather long message with 日本語 so the rows are big:' | jq -c '{issues: ., errors: []}' >"${WORK}/huge.json"
if stub huge 2 REPORT_BUDGET=20000; then fail "3000 findings fail"; else pass "3000 findings fail"; fi
assert_eq "huge: within the budget" "yes" "$([ "$(wc -c <"${WORK}/huge.md")" -le 20000 ] && echo yes || echo no)"
assert_contains "huge: the verdict has the complete count" "$(cat "${WORK}/huge.md")" "Failed: 3000 findings (3000 warnings)."
assert_contains "huge: the fold says how many it shows and how many there are" "$(cat "${WORK}/huge.md")" "of 3000 findings"
assert_markup_closed "huge: markup closed" "${WORK}/huge.md"
assert_valid_text "huge: valid text" "${WORK}/huge.md"
assert_eq "huge: annotations stop at 50, then one notice" "51" "$(grep -c '^::warning file=\|^::notice::' "${WORK}/huge.console")"

# tflint ran into errors (a rule failed, a file did not parse) and printed a report: errors, not findings, and the fix first.
printf '%s' '{"issues":[],"errors":[{"severity":"error","message":"Failed to parse bad.tf; Invalid expression","range":{"filename":"bad.tf","start":{"line":2,"column":10},"end":{"line":3,"column":1}}}]}' >"${WORK}/errs.json"
if stub errs 1; then fail "tflint errors fail"; else pass "tflint errors fail"; fi
assert_contains "errors: the verdict" "$(cat "${WORK}/errs.md")" "Failed: tflint reported 1 error."
assert_contains "errors: the fix first, then the fold" "$(cat "${WORK}/errs.md")" "<details open><summary>Errors (1)</summary>"
assert_contains "errors: the message" "$(cat "${WORK}/errs.md")" "Invalid expression"
assert_contains "errors: an annotation at the place" "$(cat "${WORK}/errs.console")" "::error file=stubdir/bad.tf,line=2"
assert_markup_closed "errors: markup closed" "${WORK}/errs.md"

# Could not run: a crash with no JSON. The output is kept (up to the budget, the end first), not cut at 1000 bytes.
printf 'panic: runtime error\n' >"${WORK}/err-crash.txt"
{
  i=0
  while [ "${i}" -lt 3000 ]; do
    printf 'goroutine %s [running]: some stack line 日本語\n' "${i}"
    i=$((i + 1))
  done
  printf 'the real cause is here at the end\n'
} >>"${WORK}/err-crash.txt"
if stub crash 3 STUB_ERR="${WORK}/err-crash.txt" REPORT_BUDGET=20000; then fail "a crash fails"; else pass "a crash fails"; fi
assert_contains "crash: the verdict says tflint could not run" "$(cat "${WORK}/crash.md")" "Failed: tflint could not run. It stopped in stubdir before it could lint (exit code 3)."
assert_contains "crash: the end of the output, with the cause, is kept" "$(cat "${WORK}/crash.md")" "the real cause is here at the end"
assert_contains "crash: more than the old 1000 bytes are kept" "$(cat "${WORK}/crash.md")" "goroutine 2999"
assert_eq "crash: within the budget" "yes" "$([ "$(wc -c <"${WORK}/crash.md")" -le 20000 ] && echo yes || echo no)"
assert_markup_closed "crash: markup closed" "${WORK}/crash.md"
assert_valid_text "crash: valid text" "${WORK}/crash.md"

# A rule without a note still gets its message and the link to its documentation (report.jq, directly).
rules="$(cat "${ACTIONS}/terraform-tflint/rules.json")"
cat >"${WORK}/other.json" <<'JSON'
{"issues":[{"rule":{"name":"aws_instance_invalid_type","severity":"error","link":"https://example.test/rule"},"message":"\"t1.nano\" is an invalid value","range":{"filename":"a.tf","start":{"line":3,"column":1},"end":{"line":3,"column":9}}}],"errors":[]}
JSON
render() { jq -r -L "$(rl_jq_dir)" --arg mode "$1" --arg prefix "mod/" --argjson rules "${rules}" "${@:3}" -f "${ACTIONS}/terraform-tflint/report.jq" "$2"; }
assert_contains "unknown rule: table row" "$(render table "${WORK}/other.json")" "| error | \`aws_instance_invalid_type\` | 1 | \`mod/a.tf:3\`: "
assert_contains "unknown rule: points to the docs" "$(render guidance "${WORK}/other.json")" "- \`aws_instance_invalid_type\` ([rule docs](https://example.test/rule))
  - See the rule documentation."
assert_contains "terraform_required_version fix does not insist on one version" "$(jq -r '.terraform_required_version.fix' "${ACTIONS}/terraform-tflint/rules.json")" "set to the lowest version you test with"

finish
