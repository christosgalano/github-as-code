#!/usr/bin/env bash
# terraform-fmt-validate: fmt and validate on the fixture root, an unformatted copy, an invalid copy, a syntax error and a failed init.
# shellcheck disable=SC2016 # backticks are Markdown in the expected text
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=markup.sh
source "$(dirname "${BASH_SOURCE[0]}")/markup.sh"

need_tool terraform
script="${ACTIONS}/terraform-fmt-validate/fmt-validate.sh"
WORK="$(cd "$(new_tmp)" && pwd -P)"

check() { # <name> <dir> [env...]: summary in $WORK/<name>.md, console in $WORK/<name>.console
  local name="$1" dir="$2"
  shift 2
  : >"${WORK}/${name}.md"
  (cd "${dir}" && env GITHUB_STEP_SUMMARY="${WORK}/${name}.md" GITHUB_WORKSPACE="${WORK}" "$@" "${script}" >"${WORK}/${name}.console" 2>&1)
}
fixture() { # <name> [fixture]: a copy of the fixture root
  mkdir -p "${WORK}/$1"
  cp -R "${FIXTURES}/${2:-root}/." "${WORK}/$1/"
}

# A clean root passes both checks, and the summary says so (a clean run is rendered too).
fixture clean
if check clean "${WORK}/clean"; then pass "clean root passes"; else fail "clean root passes" "$(cat "${WORK}/clean.console")"; fi
assert_eq "clean: heading, then the verdict, nothing else" $'### terraform fmt and validate: `clean`\n\nPassed: terraform fmt and validate.' "$(cat "${WORK}/clean.md")"
assert_not_contains "clean: no init chatter in the summary" "$(cat "${WORK}/clean.md")" "Initializing"

# Unformatted: fmt fails (Terraform exits 3) with an annotation and a diff; validate still runs.
fixture ugly
printf 'variable   "extra"   {\n type=string\n default="x"\n}\n' >"${WORK}/ugly/extra.tf"
if check ugly "${WORK}/ugly"; then fail "unformatted root fails"; else pass "unformatted root fails"; fi
ugly="$(cat "${WORK}/ugly.md")"
assert_contains "unformatted: heading names the directory" "${ugly}" "### terraform fmt and validate: \`ugly\`"
assert_contains "unformatted: the verdict names the problem" "${ugly}" "Failed: 1 file is not formatted."
assert_contains "unformatted: fmt failed, validate still ran" "${ugly}" $'| fmt | Failed |\n| init | Passed |\n| validate | Passed |'
assert_contains "unformatted: the fix" "${ugly}" "Run \`terraform fmt -recursive\` in \`ugly\` and commit the result."
assert_contains "unformatted: the diff is kept, as a diff" "${ugly}" '```diff'
assert_contains "unformatted: the file in the diff" "${ugly}" "extra.tf"
assert_contains "unformatted: the changed lines" "${ugly}" '+variable "extra" {'
assert_contains "unformatted: annotation names the file" "$(cat "${WORK}/ugly.console")" "::error file=ugly/extra.tf,line=1,title=terraform fmt::Not formatted"
assert_markup_closed "unformatted: markup closed" "${WORK}/ugly.md"

# A syntax error is an error, not a formatting problem: no fake file annotations from the error text, no formatting diff.
fixture syntax
printf 'variable "x" {\n  type = \n' >"${WORK}/syntax/bad.tf"
if check syntax "${WORK}/syntax"; then fail "a syntax error fails"; else pass "a syntax error fails"; fi
syn="$(cat "${WORK}/syntax.md")"
assert_contains "syntax: the verdict says fmt could not run" "${syn}" "terraform fmt could not read the configuration"
assert_not_contains "syntax: not called a formatting problem" "${syn}" "is not formatted"
assert_not_contains "syntax: no formatting diff" "${syn}" '```diff'
assert_contains "syntax: the error is in the summary" "${syn}" "Invalid expression"
assert_contains "syntax: one annotation, at the place Terraform names" "$(cat "${WORK}/syntax.console")" "::error file=syntax/bad.tf,line=2,title=terraform fmt::"
assert_eq "syntax: only one fmt annotation" "1" "$(grep -c 'title=terraform fmt' "${WORK}/syntax.console")"
assert_not_contains "syntax: Terraform's error lines are not turned into files" "$(cat "${WORK}/syntax.console")" "::error file=syntax/Error"
assert_contains "syntax: validate is not blamed for init" "${syn}" "| validate | Skipped |"

# Invalid: validate fails, fmt passed, init passed.
fixture broken
printf 'output "bad" {\n  value = terraform_data.does_not_exist.id\n}\n' >"${WORK}/broken/bad.tf"
if check broken "${WORK}/broken"; then fail "invalid root fails"; else pass "invalid root fails"; fi
brk="$(cat "${WORK}/broken.md")"
assert_contains "invalid: the verdict" "${brk}" "Failed: terraform validate found 1 error."
assert_contains "invalid: fmt and init passed, validate failed" "${brk}" $'| fmt | Passed |\n| init | Passed |\n| validate | Failed |'
assert_contains "invalid: validate output in the summary" "${brk}" "does_not_exist"
assert_contains "invalid: annotation at the line" "$(cat "${WORK}/broken.console")" "::error file=broken/bad.tf,line=2,title=terraform validate::"
assert_markup_closed "invalid: markup closed" "${WORK}/broken.md"

# init failing is an init failure: validate is skipped, not failed, and gets no annotation of its own.
mkdir -p "${WORK}/noinit"
printf 'module "x" {\n  source = "./does-not-exist"\n}\n' >"${WORK}/noinit/main.tf"
if check noinit "${WORK}/noinit"; then fail "a failed init fails"; else pass "a failed init fails"; fi
ni="$(cat "${WORK}/noinit.md")"
assert_contains "init: the verdict says init failed and validate was skipped" "${ni}" "Failed: terraform init failed, so validate was skipped."
assert_contains "init: statuses" "${ni}" $'| fmt | Passed |\n| init | Failed |\n| validate | Skipped |'
assert_contains "init: the init output" "${ni}" "does-not-exist"
assert_contains "init: one annotation, for init" "$(cat "${WORK}/noinit.console")" "::error title=terraform init::terraform init failed in noinit"
assert_not_contains "init: none for validate" "$(cat "${WORK}/noinit.console")" "title=terraform validate"
assert_not_contains "init: validate is not reported as failed" "${ni}" "| validate | Failed |"

# The checks can be switched off, and that is said (Skipped / Passed, never silence).
if check onlyfmt "${WORK}/broken" VALIDATE=false; then pass "validate: false skips validate"; else fail "validate: false skips validate"; fi
assert_contains "validate off: the verdict says so" "$(cat "${WORK}/onlyfmt.md")" "Passed: terraform fmt (validate is turned off)."
if check onlyval "${WORK}/ugly" FMT=false; then pass "fmt: false skips fmt"; else fail "fmt: false skips fmt"; fi
assert_contains "fmt off: the verdict says so" "$(cat "${WORK}/onlyval.md")" "Passed: terraform validate (fmt is turned off)."
if check noneon "${WORK}/ugly" FMT=false VALIDATE=false; then pass "both off: nothing fails"; else fail "both off: nothing fails"; fi
assert_contains "both off: Skipped, with the reason" "$(cat "${WORK}/noneon.md")" "Skipped: terraform fmt and validate are both turned off."

# Non-recursive fmt ignores subdirectories.
fixture nested
mkdir -p "${WORK}/nested/sub"
printf 'variable   "x"   {}\n' >"${WORK}/nested/sub/x.tf"
if check nonrec "${WORK}/nested" RECURSIVE=false VALIDATE=false; then pass "recursive: false ignores subdirectories"; else fail "recursive: false ignores subdirectories"; fi
if check rec "${WORK}/nested" RECURSIVE=true VALIDATE=false; then fail "recursive: true finds them"; else pass "recursive: true finds them"; fi
assert_contains "recursive: the annotation path is from the repository root" "$(cat "${WORK}/rec.console")" "::error file=nested/sub/x.tf,line=1"

# The directory is the repository root: label ".", annotation paths without a prefix.
fixture rootws
printf 'variable   "extra"   {\n type=string\n}\n' >"${WORK}/rootws/extra.tf"
if check rootdir "${WORK}/rootws" GITHUB_WORKSPACE="${WORK}/rootws"; then fail "root: unformatted fails"; else pass "root: unformatted fails"; fi
assert_contains "root: the heading is ." "$(cat "${WORK}/rootdir.md")" "### terraform fmt and validate: \`.\`"
assert_contains "root: the fix names ." "$(cat "${WORK}/rootdir.md")" "in \`.\` and commit"
assert_contains "root: annotation path is relative" "$(cat "${WORK}/rootdir.console")" "::error file=extra.tf,line=1,title=terraform fmt::"
assert_not_contains "root: no absolute path anywhere" "$(cat "${WORK}/rootdir.md")$(cat "${WORK}/rootdir.console")" "file=${WORK}"

# Many unformatted files: annotations stop at 50 with a notice, and the diff is cut by the budget with the end kept valid.
fixture manyfmt
i=0
while [ "${i}" -lt 120 ]; do
  printf 'variable   "v%s"   {\n type=string\n default="日本語 | `x`"\n}\n' "${i}" >"${WORK}/manyfmt/f${i}.tf"
  i=$((i + 1))
done
if check manyfmt "${WORK}/manyfmt" REPORT_BUDGET=8000 VALIDATE=false; then fail "many unformatted files fail"; else pass "many unformatted files fail"; fi
assert_contains "many: the verdict counts every file" "$(cat "${WORK}/manyfmt.md")" "Failed: 120 files are not formatted."
assert_eq "many: annotations stop at 50" "50" "$(grep -c '^::error file=' "${WORK}/manyfmt.console")"
assert_contains "many: a notice says how many are left" "$(cat "${WORK}/manyfmt.console")" "::notice::terraform fmt: 70 more"
assert_eq "many: within the budget" "yes" "$([ "$(wc -c <"${WORK}/manyfmt.md")" -le 8000 ] && echo yes || echo no)"
assert_markup_closed "many: markup closed" "${WORK}/manyfmt.md"
assert_valid_text "many: no cut through a multibyte character" "${WORK}/manyfmt.md"

# Under RESULT_DIR (terraform-lint-and-test): result lines, no heading or verdict, and a pass writes nothing.
mkdir -p "${WORK}/rd-clean" "${WORK}/rd-ugly" "${WORK}/rd-init"
check rdclean "${WORK}/clean" RESULT_DIR="${WORK}/rd-clean"
assert_eq "bundle: clean results" $'fmt=passed\ninit=passed\nvalidate=passed' "$(cat "${WORK}/rd-clean/results")"
assert_eq "bundle: clean writes nothing" "" "$(cat "${WORK}/rdclean.md")"
check rdugly "${WORK}/ugly" RESULT_DIR="${WORK}/rd-ugly" || true
assert_eq "bundle: unformatted results" $'fmt=failed\ninit=passed\nvalidate=passed' "$(cat "${WORK}/rd-ugly/results")"
assert_not_contains "bundle: no heading of its own" "$(cat "${WORK}/rdugly.md")" "###"
assert_not_contains "bundle: no verdict of its own" "$(cat "${WORK}/rdugly.md")" "Failed:"
assert_contains "bundle: the diff follows" "$(cat "${WORK}/rdugly.md")" '```diff'
check rdinit "${WORK}/noinit" RESULT_DIR="${WORK}/rd-init" || true
assert_eq "bundle: init results" $'fmt=passed\ninit=failed\nvalidate=skipped' "$(cat "${WORK}/rd-init/results")"

finish
