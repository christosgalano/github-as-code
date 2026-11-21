#!/usr/bin/env bash
# conftest action: install.sh against the real release (skipped without network), run.sh against real conftest with the fixture policies in
# fixtures/conftest, and conftest over the JSON of a real Terraform plan (terraform-plan with PLAN_JSON).
# shellcheck disable=SC2016 # the backticks in the expected text are Markdown, not commands
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need_tool conftest

install_script="${ACTIONS}/conftest/install.sh"
run_script="${ACTIONS}/conftest/run.sh"
plan_script="${ACTIONS}/terraform-plan/plan.sh"
fx="${FIXTURES}/conftest"
WORK="$(new_tmp)"

# --- install.sh ----------------------------------------------------------------------------------------------------
# A PATH without conftest, so the installer really installs.
bare_path="/usr/bin:/bin"
# The newest version recorded in checksums.txt: the local conftest may be a build with no release.
checksums="$(dirname "${install_script}")/checksums.txt"
version="$(sed -n 's#^[0-9a-f]\{64\}  v\([0-9.]*\)/.*#\1#p' "${checksums}" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
os="$(uname -s)"
arch="$(uname -m)"
[ "${arch}" != "aarch64" ] || arch=arm64
if curl -fsSL --max-time 15 -r 0-0 -o /dev/null "https://github.com/open-policy-agent/conftest/releases/download/v${version}/conftest_${version}_${os}_${arch}.tar.gz" 2>/dev/null; then
  online=true
else
  online=false
  echo "  skip install: the release cannot be downloaded (no network)"
fi

if [ "${online}" = "true" ]; then
  : >"${WORK}/gh-path"
  if env PATH="${bare_path}" VERSION="v${version}" INSTALL_DIR="${WORK}/bin" GITHUB_PATH="${WORK}/gh-path" "${install_script}" >"${WORK}/install.console" 2>&1; then
    pass "install: downloads and verifies the release"
  else
    fail "install: downloads and verifies the release" "$(tail -5 "${WORK}/install.console")"
  fi
  assert_eq "install: the binary has the requested version" "Conftest: ${version}" "$("${WORK}/bin/conftest" --version | head -1)"
  assert_eq "install: the directory is added to PATH for later steps" "${WORK}/bin" "$(cat "${WORK}/gh-path")"
  assert_not_contains "install: a version recorded in checksums.txt is checked against that record" "$(cat "${WORK}/install.console")" "is not in the checksums.txt of this action"
  # The record, not the release page, decides: with another checksum on record the same download is refused.
  mkdir -p "${WORK}/copy"
  cp "${install_script}" "${WORK}/copy/install.sh"
  sed -E "s#^[0-9a-f]{64}(  v${version}/)#0000000000000000000000000000000000000000000000000000000000000000\\1#" "$(dirname "${install_script}")/checksums.txt" >"${WORK}/copy/checksums.txt"
  if env PATH="${bare_path}" VERSION="v${version}" INSTALL_DIR="${WORK}/tampered" "${WORK}/copy/install.sh" >"${WORK}/tampered.console" 2>&1; then
    fail "install: an archive that does not match the recorded checksum is refused"
  else
    pass "install: an archive that does not match the recorded checksum is refused"
  fi
  assert_contains "install: the recorded checksum is the one compared" "$(cat "${WORK}/tampered.console")" "expected 0000000000000000000000000000000000000000000000000000000000000000"
  assert_no_file "install: nothing is installed then" "${WORK}/tampered/conftest"
  # A version that is not recorded falls back to the release page, and says so.
  grep '^#' "$(dirname "${install_script}")/checksums.txt" >"${WORK}/copy/checksums.txt"
  if env PATH="${bare_path}" VERSION="v${version}" INSTALL_DIR="${WORK}/unrecorded" "${WORK}/copy/install.sh" >"${WORK}/unrecorded.console" 2>&1; then
    pass "install: a version that is not recorded still installs"
  else
    fail "install: a version that is not recorded still installs" "$(tail -3 "${WORK}/unrecorded.console")"
  fi
  assert_contains "install: and warns that only the release page vouches for it" "$(cat "${WORK}/unrecorded.console")" "is not in the checksums.txt of this action"
  assert_eq "checksums.txt: every line is well formed" "" "$(grep -v '^#' "$(dirname "${install_script}")/checksums.txt" | grep -Ev '^[0-9a-f]{64}  v([0-9]+\.[0-9]+\.[0-9]+)/conftest_[0-9.]+_(Linux|Darwin)_(x86_64|arm64)\.tar\.gz$' || true)"

  env PATH="${WORK}/bin:${bare_path}" VERSION="${version}" INSTALL_DIR="${WORK}/other" "${install_script}" >"${WORK}/again.console" 2>&1
  assert_contains "install: an installed version is not downloaded again" "$(cat "${WORK}/again.console")" "already installed"
  assert_no_file "install: and nothing is installed a second time" "${WORK}/other"

  if env PATH="${bare_path}" VERSION="v${version}" SHA256=0000000000000000000000000000000000000000000000000000000000000000 INSTALL_DIR="${WORK}/bad" "${install_script}" >"${WORK}/bad.console" 2>&1; then
    fail "install: a wrong checksum is refused"
  else
    pass "install: a wrong checksum is refused"
  fi
  assert_contains "install: the mismatch is reported" "$(cat "${WORK}/bad.console")" "checksum of conftest_${version}_"
  assert_no_file "install: nothing is installed after a mismatch" "${WORK}/bad/conftest"
fi

for bad in latest "0.71" "v0.71.1/../x" "v0.71.1; id"; do
  if env PATH="${bare_path}" VERSION="${bad}" INSTALL_DIR="${WORK}/refused" "${install_script}" >"${WORK}/refused.console" 2>&1; then fail "install: refuses version '${bad}'"; else pass "install: refuses version '${bad}'"; fi
done
assert_no_file "install: a refused version installs nothing" "${WORK}/refused"

# --- run.sh ----------------------------------------------------------------------------------------------------------
# <name> [env...]: runs in the conftest fixtures; console $WORK/<name>.console, summary $WORK/<name>.md, outputs $WORK/<name>.out
ct() {
  local name="$1"
  shift
  : >"${WORK}/${name}.md"
  : >"${WORK}/${name}.out"
  (cd "${fx}" && env REPORT_DIR="${WORK}/${name}-report" GITHUB_STEP_SUMMARY="${WORK}/${name}.md" GITHUB_OUTPUT="${WORK}/${name}.out" \
    POLICY=policy "$@" "${run_script}" >"${WORK}/${name}.console" 2>&1)
}

if ct valid TEST_PATHS=config/valid DATA=data NAMESPACE=fixture.repo; then pass "valid files pass"; else fail "valid files pass" "$(tail -8 "${WORK}/valid.console")"; fi
assert_eq "valid: no failures" "0" "$(output_value "${WORK}/valid.out" failures)"
assert_contains "valid: summary heading names the path" "$(cat "${WORK}/valid.md")" "### conftest: \`config/valid\`"
assert_contains "valid: summary says passed" "$(cat "${WORK}/valid.md")" "Passed: no findings ("

if ct invalid TEST_PATHS=config/invalid DATA=data NAMESPACE=fixture.repo; then fail "an invalid file fails"; else pass "an invalid file fails"; fi
assert_eq "invalid: one failure" "1" "$(output_value "${WORK}/invalid.out" failures)"
assert_contains "invalid: annotation with the file" "$(cat "${WORK}/invalid.console")" "::error file=config/invalid/bad.yaml::bad-one: name must start with ok-"
assert_contains "invalid: the table names severity, location and message" "$(cat "${WORK}/invalid.md")" "| Severity | Location | Message |"
assert_contains "invalid: summary table row" "$(cat "${WORK}/invalid.md")" "| failure | \`config/invalid/bad.yaml\` | bad-one: name must start with ok- |"
assert_contains "invalid: summary says failed" "$(cat "${WORK}/invalid.md")" "Failed: 1 failure (2 of 3 checks passed). Fix the finding below, or the rule in the policy."
assert_contains "invalid: one finding, open" "$(cat "${WORK}/invalid.md")" "<details open><summary>Findings (1)</summary>"

# No namespace: every package is evaluated.
if ct allns TEST_PATHS=config/valid DATA=data; then pass "all namespaces: valid files pass"; else fail "all namespaces: valid files pass" "$(tail -8 "${WORK}/allns.console")"; fi
if ct allns2 TEST_PATHS=config/invalid DATA=data; then fail "all namespaces: an invalid file fails"; else pass "all namespaces: an invalid file fails"; fi
assert_contains "all namespaces: the console shows the command" "$(cat "${WORK}/allns.console")" "--all-namespaces"

# Data decides: the legacy name passes only with the data file.
if ct nodata TEST_PATHS=config/valid/legacy.yaml NAMESPACE=fixture.repo; then fail "without the data file the legacy name fails"; else pass "without the data file the legacy name fails"; fi
if ct withdata TEST_PATHS=config/valid/legacy.yaml DATA=data NAMESPACE=fixture.repo; then pass "with the data file the legacy name passes"; else fail "with the data file the legacy name passes"; fi

# Warnings: counted, and only failures with fail-on-warn.
mkdir -p "${WORK}/warn"
printf 'name: ok-two\n' >"${WORK}/warn/ok-two.yaml"
if ct warn TEST_PATHS="${WORK}/warn" DATA="${fx}/data" NAMESPACE=fixture.repo; then pass "a warning does not fail"; else fail "a warning does not fail" "$(tail -8 "${WORK}/warn.console")"; fi
assert_eq "warning: counted" "1" "$(output_value "${WORK}/warn.out" warnings)"
assert_contains "warning: annotation" "$(cat "${WORK}/warn.console")" "ok-two: has no description"
assert_contains "warning: a passing step folds the table" "$(cat "${WORK}/warn.md")" "<details><summary>Findings (1)</summary>"
assert_contains "warning: the summary says a warning does not fail" "$(cat "${WORK}/warn.md")" "Passed: 1 warning, no failures ("
if ct warnfail TEST_PATHS="${WORK}/warn" DATA="${fx}/data" NAMESPACE=fixture.repo FAIL_ON_WARN=true; then fail "fail-on-warn fails on a warning"; else pass "fail-on-warn fails on a warning"; fi
assert_contains "fail-on-warn: the summary says why a warning failed" "$(cat "${WORK}/warnfail.md")" "Failed: 1 warning ("
assert_contains "fail-on-warn: the fold is open" "$(cat "${WORK}/warnfail.md")" "<details open><summary>Findings (1)</summary>"

# No policy in the namespace: nothing ran, and the summary says so with a warning callout instead of a clean pass. The
# step stays green: it cannot tell a wrong namespace from a policy that has no rule for these files.
if ct noop TEST_PATHS=config/valid DATA=data NAMESPACE=fixture.nothing; then pass "no check ran: the step stays green"; else fail "no check ran: the step stays green" "$(tail -8 "${WORK}/noop.console")"; fi
assert_contains "no check ran: the verdict says so" "$(cat "${WORK}/noop.md")" "Passed: no findings, but no check ran."
assert_contains "no check ran: a warning callout says what to check" "$(cat "${WORK}/noop.md")" "> [!WARNING]
> No policy rule was evaluated"
assert_contains "no check ran: an annotation says so" "$(cat "${WORK}/noop.console")" "::warning::conftest: no check ran"

# Many findings: the step passes and every row is in the table while the report fits the budget.
mkdir -p "${WORK}/many"
for i in $(seq 1 1000); do printf 'name: ok-%s\n' "${i}" >"${WORK}/many/ok-${i}.yaml"; done
if ct many TEST_PATHS="${WORK}/many" DATA="${fx}/data" NAMESPACE=fixture.repo; then pass "many warnings: the step passes"; else fail "many warnings: the step passes" "$(tail -8 "${WORK}/many.console")"; fi
assert_eq "many warnings: all counted" "1000" "$(output_value "${WORK}/many.out" warnings)"
assert_eq "many warnings: every row is in the table" "1000" "$(grep -c '^| warning |' "${WORK}/many.md")"
assert_contains "many warnings: the fold says how many findings" "$(cat "${WORK}/many.md")" "<details><summary>Findings (1000)</summary>"
assert_not_contains "many warnings: nothing is left out" "$(cat "${WORK}/many.md")" "Showing"
assert_eq "many warnings: the fold is closed" "1" "$(grep -c '^</details>$' "${WORK}/many.md")"
assert_eq "many warnings: rows are sorted by file" "sorted" "$(grep '^| warning |' "${WORK}/many.md" | LC_ALL=C sort -c 2>&1 && echo sorted)"

# Many warnings and one failure: the fold is open and the failure comes first.
cp -R "${WORK}/many" "${WORK}/manyfail"
printf 'name: zz-bad\ndescription: x\n' >"${WORK}/manyfail/zz-bad.yaml"
if ct manyfail TEST_PATHS="${WORK}/manyfail" DATA="${fx}/data" NAMESPACE=fixture.repo; then fail "many warnings and a failure: fails"; else pass "many warnings and a failure: fails"; fi
assert_contains "many warnings and a failure: the fold is open" "$(cat "${WORK}/manyfail.md")" "<details open><summary>Findings (1001)</summary>"
assert_eq "many warnings and a failure: the failure is the first row" "| failure | \`${WORK}/manyfail/zz-bad.yaml\` | zz-bad: name must start with ok- |" "$(grep -m1 '^| \(failure\|warning\) |' "${WORK}/manyfail.md")"

# Combine: one rule over several files, no file in the annotation.
mkdir -p "${WORK}/c1" "${WORK}/c2" "${WORK}/c3"
printf 'name: ok-a\n' >"${WORK}/c1/a.yaml"
printf 'name: ok-b\n' >"${WORK}/c2/b.yaml"
printf 'name: ok-a\n' >"${WORK}/c3/a.yaml"
if ct comb TEST_PATHS="$(printf '%s\n%s' "${WORK}/c1" "${WORK}/c2")" NAMESPACE=fixture.combined COMBINE=true; then pass "combine: different names pass"; else fail "combine: different names pass" "$(tail -8 "${WORK}/comb.console")"; fi
if ct comb2 TEST_PATHS="$(printf '%s\n%s' "${WORK}/c1" "${WORK}/c3")" NAMESPACE=fixture.combined COMBINE=true; then fail "combine: a name used twice fails"; else pass "combine: a name used twice fails"; fi
assert_contains "combine: annotation without a file" "$(cat "${WORK}/comb2.console")" "::error::name ok-a is used twice"
assert_contains "combine: the table has no Location column" "$(cat "${WORK}/comb2.md")" "| Severity | Message |
| --- | --- |
| failure | name ok-a is used twice |"
assert_contains "combine: the verdict counts failures and checks" "$(cat "${WORK}/comb2.md")" "Failed: 1 failure ("

# A message with %, a newline and a pipe stays one annotation and one table row.
mkdir -p "${WORK}/weird"
printf 'name: weird\ndescription: x\n' >"${WORK}/weird/weird.yaml"
ct weird TEST_PATHS="${WORK}/weird" DATA="${fx}/data" NAMESPACE=fixture.repo || true
assert_contains "escaping: % and newline are encoded in the annotation" "$(cat "${WORK}/weird.console")" "::error file=${WORK}/weird/weird.yaml::50%25 done%0Asecond line | with a pipe"
assert_eq "escaping: no line starts a second workflow command" "2" "$(grep -c '^::error' "${WORK}/weird.console")"
assert_contains "escaping: the pipe is escaped in the table" "$(cat "${WORK}/weird.md")" '50% done second line \| with a pipe'

# extra-args reach conftest.
if ct extra TEST_PATHS=config DATA=data NAMESPACE=fixture.repo EXTRA_ARGS="--ignore invalid"; then pass "extra-args: --ignore leaves the invalid directory out"; else fail "extra-args: --ignore leaves the invalid directory out" "$(tail -8 "${WORK}/extra.console")"; fi

# A heading of your own.
ct label TEST_PATHS=config/valid DATA=data NAMESPACE=fixture.repo LABEL="repository naming" || true
assert_contains "label: used as the summary heading" "$(cat "${WORK}/label.md")" "### conftest: \`repository naming\`"

# conftest cannot run: a missing path, broken YAML. An error, not a count of failures.
if ct missing TEST_PATHS=config/nope NAMESPACE=fixture.repo; then fail "a missing path is an error"; else pass "a missing path is an error"; fi
assert_contains "missing path: annotation" "$(cat "${WORK}/missing.console")" "::error::conftest could not run"
assert_contains "missing path: summary says error and what to check" "$(cat "${WORK}/missing.md")" "Failed: conftest could not run (exit code 1). Check that the paths and the policy directory exist and that the files parse."
assert_contains "missing path: the error output is in an open fold" "$(cat "${WORK}/missing.md")" "<details open><summary>Full output</summary>"
assert_contains "missing path: the error output is shown" "$(cat "${WORK}/missing.md")" "no such file or directory"
mkdir -p "${WORK}/broken"
printf 'name: [unclosed\n' >"${WORK}/broken/b.yaml"
if ct broken TEST_PATHS="${WORK}/broken" NAMESPACE=fixture.repo; then fail "unparsable input is an error"; else pass "unparsable input is an error"; fi
assert_contains "unparsable input: summary says error" "$(cat "${WORK}/broken.md")" "Failed: conftest could not run (exit code"
if ct nopath TEST_PATHS=; then fail "an empty path is refused"; else pass "an empty path is refused"; fi

# --- run.sh with a stub conftest: reports that are large, odd or broken ----------------------------------------------
stubdir="${WORK}/stubbin"
mkdir -p "${stubdir}"
cat >"${stubdir}/conftest" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "--version" ]; then echo "Version: 0.0.0-stub"; exit 0; fi
[ -z "${STUB_JSON:-}" ] || cat "${STUB_JSON}"
[ -z "${STUB_STDERR:-}" ] || cat "${STUB_STDERR}" >&2
exit "${STUB_EXIT:-0}"
EOF
chmod +x "${stubdir}/conftest"
st() { # <name> [env...]: like ct, with the stub conftest first on PATH
  local name="$1"
  shift
  ct "${name}" PATH="${stubdir}:${PATH}" "$@"
}
valid_utf8() { iconv -f UTF-8 -t UTF-8 <"$1" >/dev/null 2>&1; }
open_count() { grep -c '^<details' "$1" || true; }
close_count() { grep -c '^</details>$' "$1" || true; }

# 247 findings of about 200 bytes, the size of the largest estate input: every row, no notice.
jq -n '[range(0; 247) as $i | {filename: "config/repo-\($i).yaml", namespace: "main", successes: 3, failures: [{msg: "repo-\($i): the name is not allowed by the naming rule; see the policy for the pattern and how to ask for an exception"}]}]' >"${WORK}/f247.json"
st f247 STUB_JSON="${WORK}/f247.json" TEST_PATHS=config STUB_EXIT=1 || true
assert_eq "247 findings: the summary reports 247 failures" "247" "$(output_value "${WORK}/f247.out" failures)"
assert_eq "247 findings: every row is shown" "247" "$(grep -c '^| failure |' "${WORK}/f247.md")"
assert_not_contains "247 findings: no omission notice" "$(cat "${WORK}/f247.md")" "Showing"
assert_contains "247 findings: the verdict counts checks" "$(cat "${WORK}/f247.md")" "Failed: 247 failures (741 of 988 checks passed)."

# More than the budget: failures first, whole rows, an accurate notice, and the markup still closes.
jq -n '[range(0; 6000) as $i | {filename: "config/w-\($i).yaml", namespace: "main", successes: 1, warnings: [{msg: ("warning \($i): " + ("long text " * 60))}]}]
  + [range(0; 3) as $i | {filename: "z-\($i).yaml", namespace: "main", successes: 1, failures: [{msg: "failure \($i)"}]}]' >"${WORK}/big.json"
st big STUB_JSON="${WORK}/big.json" TEST_PATHS=config STUB_EXIT=1 || true
big_bytes="$(wc -c <"${WORK}/big.md" | tr -d ' ')"
if [ "${big_bytes}" -le 400000 ]; then pass "large report: within the 400000 byte budget (${big_bytes})"; else fail "large report: within the 400000 byte budget (${big_bytes})"; fi
if [ "${big_bytes}" -gt 300000 ]; then pass "large report: the budget is used, not a row cap"; else fail "large report: the budget is used, not a row cap (${big_bytes})"; fi
big_shown="$(grep -c '^| \(failure\|warning\) |' "${WORK}/big.md")"
assert_contains "large report: the totals stay complete" "$(cat "${WORK}/big.md")" "<summary>Findings (6003)</summary>"
assert_contains "large report: the notice has the shown and total counts and says all failures are shown" "$(cat "${WORK}/big.md")" "Showing ${big_shown} of 6003 findings. All 3 failures are shown. The job log has every finding."
assert_eq "large report: the failures are the first rows" "3" "$(grep '^| \(failure\|warning\) |' "${WORK}/big.md" | head -3 | grep -c '^| failure |')"
assert_eq "large report: one fold, closed" "1 1" "$(open_count "${WORK}/big.md") $(close_count "${WORK}/big.md")"
assert_eq "large report: the last row is whole" "|" "$(grep '^| ' "${WORK}/big.md" | tail -1 | tail -c 2 | head -c 1)"
assert_eq "large report: the annotations are not cut" "6003" "$(grep -c '^::\(error\|warning\)' "${WORK}/big.console")"
if valid_utf8 "${WORK}/big.md"; then pass "large report: valid UTF-8"; else fail "large report: valid UTF-8"; fi

# More failures than the budget holds: the notice does not claim that all of them are shown.
jq -n '[range(0; 5000) as $i | {filename: "config/f-\($i).yaml", namespace: "main", successes: 0, failures: [{msg: ("failure \($i): " + ("long text " * 60))}]}]' >"${WORK}/bigfail.json"
st bigfail STUB_JSON="${WORK}/bigfail.json" TEST_PATHS=config STUB_EXIT=1 || true
bigfail_shown="$(grep -c '^| failure |' "${WORK}/bigfail.md")"
assert_contains "many failures: the notice counts the failures that are shown" "$(cat "${WORK}/bigfail.md")" "Showing ${bigfail_shown} of 5000 findings. Only ${bigfail_shown} of 5000 failures are shown."
assert_not_contains "many failures: it does not say all are shown" "$(cat "${WORK}/bigfail.md")" "All 5000 failures"
assert_eq "many failures: the fold is open and closed once" "1 1" "$(grep -c '^<details open>' "${WORK}/bigfail.md") $(close_count "${WORK}/bigfail.md")"

# Awkward text: multibyte, pipes, backticks, markup, newlines, a very long message and a path with : and ,.
jq -n --arg long "$(printf 'é%.0s' $(seq 1 3000))" '[
  {filename: "a:b,c.yaml", namespace: "main", successes: 1, failures: [
    {msg: "pipes | and `ticks` and ```fences``` and *stars* and _unders_ <b>tags</b> [link](x)"},
    {msg: "line one\nline two\r\n100% done: 日本語 ✓"},
    {msg: $long}]}]' >"${WORK}/odd.json"
st odd STUB_JSON="${WORK}/odd.json" TEST_PATHS=config STUB_EXIT=1 || true
assert_eq "odd text: three findings are three rows" "3" "$(grep -c '^| failure |' "${WORK}/odd.md")"
assert_contains "odd text: pipes, ticks and markup are escaped" "$(cat "${WORK}/odd.md")" 'pipes \| and \`ticks\` and \`\`\`fences\`\`\` and \*stars\* and \_unders\_ \<b\>tags\</b\> \[link\](x)'
assert_contains "odd text: a newline is a space, multibyte text stays" "$(cat "${WORK}/odd.md")" "line one line two 100% done: 日本語 ✓"
assert_contains "odd text: the location is inline code" "$(cat "${WORK}/odd.md")" '| failure | `a:b,c.yaml` |'
assert_contains "odd text: the file property and message are escaped in the annotation" "$(cat "${WORK}/odd.console")" "::error file=a%3Ab%2Cc.yaml::line one%0Aline two%0D%0A100%25 done: 日本語 ✓"
assert_eq "odd text: every annotation is one line" "3" "$(grep -c '^::error' "${WORK}/odd.console")"
long_row="$(grep -F "$(printf 'é%.0s' 1 2 3 4 5 6 7 8 9 10)" "${WORK}/odd.md" | head -1)"
long_chars="$(printf '%s' "${long_row}" | grep -o 'é' | wc -l | tr -d ' ')"
if [ "${long_chars}" -ge 900 ] && [ "${long_chars}" -le 1000 ]; then pass "odd text: the long message is cut to at most 2000 bytes"; else fail "odd text: the long message is cut to at most 2000 bytes" "${long_chars} characters"; fi
assert_contains "odd text: the cut is marked and the row is whole" "${long_row}" "é… |"
if valid_utf8 "${WORK}/odd.md"; then pass "odd text: valid UTF-8"; else fail "odd text: valid UTF-8"; fi
assert_eq "odd text: the fold closes" "1 1" "$(open_count "${WORK}/odd.md") $(close_count "${WORK}/odd.md")"

# A label with backticks is escaped.
st lbl STUB_JSON="${WORK}/f247.json" TEST_PATHS=config LABEL='a `b` c' STUB_EXIT=1 || true
assert_contains "label: backticks cannot break the heading" "$(cat "${WORK}/lbl.md")" '### conftest: ``a `b` c``'

# conftest cannot run: noisy output is cleaned and fenced, the annotation is one line and says when it cuts.
{
  printf '::group::fake\n::error::injected\n'
  printf '\033[31mError: running test\033[0m: parse files\n'
  printf '```\nnot a fence\n```\n'
  for i in $(seq 1 60); do printf 'detail line %s that makes the output longer than one thousand bytes\n' "${i}"; done
} >"${WORK}/noisy.err"
st noisy STUB_STDERR="${WORK}/noisy.err" STUB_EXIT=1 TEST_PATHS=config || true
assert_contains "cannot run: the cause and the next step come first" "$(sed -n 3p "${WORK}/noisy.md")" "Failed: conftest could not run (exit code 1). Check that the paths"
assert_contains "cannot run: the output is in an open fold" "$(cat "${WORK}/noisy.md")" "<details open><summary>Full output</summary>"
assert_not_contains "cannot run: no colour codes in the report" "$(cat "${WORK}/noisy.md")" $'\033'
assert_not_contains "cannot run: no runner grouping lines in the report" "$(cat "${WORK}/noisy.md")" "::group::"
assert_contains "cannot run: backticks in the output get a longer fence" "$(cat "${WORK}/noisy.md")" '````text'
assert_eq "cannot run: the log has no injected command" "0" "$(grep -c '^::error::injected' "${WORK}/noisy.console")"
assert_eq "cannot run: one error annotation" "1" "$(grep -c '^::error::conftest could not run' "${WORK}/noisy.console")"
assert_contains "cannot run: the annotation says when it is cut" "$(grep '^::error::conftest could not run' "${WORK}/noisy.console")" "[cut; the job log has the full output]"
assert_eq "cannot run: failures and warnings are 0" "0 0" "$(output_value "${WORK}/noisy.out" failures) $(output_value "${WORK}/noisy.out" warnings)"
assert_eq "cannot run: the fold closes" "1 1" "$(open_count "${WORK}/noisy.md") $(close_count "${WORK}/noisy.md")"

# Exit 0 with no JSON is not a pass.
if st nojson STUB_EXIT=0 TEST_PATHS=config; then fail "exit 0 without a JSON report fails"; else pass "exit 0 without a JSON report fails"; fi
assert_contains "no JSON: the verdict says so" "$(cat "${WORK}/nojson.md")" "Failed: conftest could not run (it printed no JSON report)."

# --- Terraform: conftest over the JSON of a real plan ------------------------------------------------------------------
ws="${WORK}/tf/ws"
mkdir -p "${ws}"
cp -R "${FIXTURES}/root" "${ws}/root"
(cd "${ws}/root" && terraform init -input=false >/dev/null)

tf_plan() { # <name> [env...]
  local name="$1"
  shift
  : >"${WORK}/tf/${name}.out"
  (cd "${ws}/root" && env ENVIRONMENT=fixture LOG_DIR="${WORK}/tf/${name}-logs" GITHUB_OUTPUT="${WORK}/tf/${name}.out" PLAN_JSON=true "$@" "${plan_script}" >"${WORK}/tf/${name}.console" 2>&1)
}

tf_plan fine
json="$(output_value "${WORK}/tf/fine.out" plan-json)"
if ct tfok TEST_PATHS="${json}" POLICY="${fx}/policy"; then pass "conftest on the plan: an allowed plan passes"; else fail "conftest on the plan: an allowed plan passes" "$(tail -8 "${WORK}/tfok.console")"; fi

tf_plan forbidden EXTRA_ARGS="-var name=forbidden"
if ct tfbad TEST_PATHS="$(output_value "${WORK}/tf/forbidden.out" plan-json)" POLICY="${fx}/policy"; then fail "conftest on the plan: a forbidden value fails"; else pass "conftest on the plan: a forbidden value fails"; fi
assert_contains "conftest on the plan: the rule names the resource" "$(cat "${WORK}/tfbad.md")" "terraform\_data.kept: input must not be 'forbidden'"


finish
