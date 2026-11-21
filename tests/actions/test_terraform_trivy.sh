#!/usr/bin/env bash
# terraform-trivy: scan.sh builds the right command line (stub trivy) and scans real Terraform (needs trivy and its
# check bundle; those tests skip themselves when trivy cannot run).
# shellcheck disable=SC2016 # backticks in the patterns are Markdown
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-trivy/scan.sh"
WORK="$(new_tmp)"

# --- arguments, with a stub trivy --------------------------------------------------------------------------------
stub="${WORK}/bin"
mkdir -p "${stub}"
cat >"${stub}/trivy" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --version) echo "Version: 0.0.0-stub" ;;
  config)
    echo "$*" >>"${STUB_LOG}"
    out=""
    prev=""
    for a in "$@"; do
      if [ "${prev}" = "--output" ]; then out="${a}"; fi
      prev="${a}"
    done
    # STUB_LOG_FILE is what trivy logs to stderr (its progress and errors); STUB_JSON_FILE replaces the canned report.
    # STUB_NO_JSON simulates a scan that produced nothing.
    if [ -n "${STUB_LOG_FILE:-}" ]; then cat "${STUB_LOG_FILE}" >&2; fi
    if [ -n "${STUB_JSON_FILE:-}" ] && [ -z "${STUB_NO_JSON:-}" ]; then
      cp "${STUB_JSON_FILE}" "${out}"
    elif [ -z "${STUB_NO_JSON:-}" ] && [ -n "${out}" ]; then
      cat >"${out}" <<'JSON'
{"Results":[{"Target":"main.tf","Misconfigurations":[{"ID":"AWS-0086","Title":"S3 Access block should block public ACL","Description":"S3 buckets should block public ACLs.\n","Message":"No public access block, 100% open | really","Resolution":"Enable blocking public ACLs","Severity":"HIGH","PrimaryURL":"https://avd.aquasec.com/misconfig/aws-0086","Status":"FAIL","CauseMetadata":{"Resource":"aws_s3_bucket.b","StartLine":4,"EndLine":9}}]}]}
JSON
    fi
    exit "${STUB_EXIT:-0}"
    ;;
esac
EOF
chmod +x "${stub}/trivy"

stub_scan() { # <name> [env...]: stub arguments in $WORK/<name>.args
  local name="$1"
  shift
  mkdir -p "${WORK}/${name}-dir"
  : >"${WORK}/${name}.args"
  : >"${WORK}/${name}.out"
  (cd "${WORK}/${name}-dir" && env PATH="${stub}:${PATH}" STUB_LOG="${WORK}/${name}.args" REPORT_DIR="${WORK}/${name}-report" \
    GITHUB_STEP_SUMMARY="${WORK}/${name}.md" GITHUB_OUTPUT="${WORK}/${name}.out" CONFIG= "$@" "${script}" >"${WORK}/${name}.console" 2>&1)
}

stub_scan plain
assert_eq "no config, no overrides: only the target" "config --format json --output ${WORK}/plain-report/terraform-trivy.json ." "$(cat "${WORK}/plain.args")"

touch "${WORK}/config-dir.yaml"
stub_scan config CONFIG="${WORK}/config-dir.yaml" TARGET=terraform
assert_eq "config file and target are passed" "config --format json --output ${WORK}/config-report/terraform-trivy.json --config ${WORK}/config-dir.yaml terraform" "$(cat "${WORK}/config.args")"

stub_scan overrides SEVERITY=HIGH,CRITICAL EXIT_CODE=3 IGNOREFILE=.trivyignore SKIP_DIRS=a,b TF_VARS="$(printf 'x.tfvars\n\ny.tfvars\n')"
assert_eq "overrides become flags" "config --format json --output ${WORK}/overrides-report/terraform-trivy.json --severity HIGH,CRITICAL --ignorefile .trivyignore --skip-dirs a,b --tf-vars x.tfvars,y.tfvars --exit-code 3 ." "$(cat "${WORK}/overrides.args")"

stub_scan reportonly REPORT_ONLY=true EXIT_CODE=3
assert_eq "report-only forces exit code 0" "config --format json --output ${WORK}/reportonly-report/terraform-trivy.json --exit-code 0 ." "$(cat "${WORK}/reportonly.args")"

if stub_scan fail STUB_EXIT=1; then fail "trivy's exit code is returned"; else pass "trivy's exit code is returned"; fi
assert_eq "exit code in the outputs" "1" "$(output_value "${WORK}/fail.out" exit-code)"
assert_contains "failure: annotation explains how to suppress" "$(cat "${WORK}/fail.console")" "#trivy:ignore:<id>:exp:<date> <reason>"
assert_contains "failure: summary says failed and where the threshold is set" "$(cat "${WORK}/fail.md")" "Failed: 1 finding in 1 check (1 high). Which severities fail is set in the repository's trivy.yaml"

stub_scan summary
assert_contains "summary: heading names the target" "$(cat "${WORK}/summary.md")" "### trivy: "
assert_eq "report-path output is the Markdown file" "report-path=${WORK}/summary-report/terraform-trivy.md
exit-code=0" "$(cat "${WORK}/summary.out")"
summary_md="$(cat "${WORK}/summary-report/terraform-trivy.md")"
assert_contains "report: counts" "${summary_md}" "1 finding in 1 check (1 high)"
assert_contains "report: table row has the check, file and line, resource and problem" "${summary_md}" "| high | \`AWS-0086\` | 1 | \`main.tf:4\` \`aws_s3_bucket.b\` | No public access block, 100% open \\| really |"
assert_contains "report: the table names its columns" "${summary_md}" "| Severity | Rule | Count | Location | Message |"
assert_contains "report: why it matters" "${summary_md}" "  - Why: S3 buckets should block public ACLs."
assert_contains "report: how to fix" "${summary_md}" "  - Fix: Enable blocking public ACLs"
assert_contains "report: link to the check" "${summary_md}" "([docs](https://avd.aquasec.com/misconfig/aws-0086))"
assert_contains "report: how to accept a finding" "${summary_md}" "#trivy:ignore:<check id>:exp:<date> <reason>"
assert_contains "annotation: on the file and line, with the fix" "$(cat "${WORK}/summary.console")" "::error file=main.tf,line=4,endLine=9,title=Trivy AWS-0086%3A S3 Access block should block public ACL::No public access block, 100%25 open | really. Enable blocking public ACLs"
assert_contains "no exit code configured: the verdict says so" "${summary_md}" "Passed: 1 finding in 1 check (1 high). The exit code is 0, so they do not fail the job"
assert_not_contains "no exit code configured: no report-only wording" "${summary_md}" "Report-only"

# Many findings of a few checks: one row per check with a count and the first places, the rest collapsed.
cat >"${WORK}/many.json" <<'JSON'
{"Results":[
 {"Target":"a/main.tf","Misconfigurations":[
  {"ID":"AWS-0104","Title":"Unrestricted egress","Description":"Opening ports out is generally to be avoided. Restrict it where you can. More text here.","Message":"egress to any","Resolution":"Set a cidr range","Severity":"CRITICAL","PrimaryURL":"https://x/0104","Status":"FAIL","CauseMetadata":{"Resource":"aws_security_group.a","StartLine":3,"EndLine":9}},
  {"ID":"AWS-0104","Title":"Unrestricted egress","Description":"Opening ports out is generally to be avoided. Restrict it where you can. More text here.","Message":"egress to any","Resolution":"Set a cidr range","Severity":"CRITICAL","PrimaryURL":"https://x/0104","Status":"FAIL","CauseMetadata":{"Resource":"aws_security_group.b[0]","StartLine":3,"EndLine":9}},
  {"ID":"AWS-0030","Title":"Image scan","Description":"Enable scans.","Message":"no scan","Resolution":"Enable it","Severity":"HIGH","PrimaryURL":"","Status":"FAIL","CauseMetadata":{"Resource":"aws_ecr_repository.r","StartLine":1,"EndLine":2}}]},
 {"Target":"b/main.tf","Misconfigurations":[
  {"ID":"AWS-0104","Title":"Unrestricted egress","Description":"Opening ports out is generally to be avoided. Restrict it where you can. More text here.","Message":"egress to any","Resolution":"Set a cidr range","Severity":"CRITICAL","PrimaryURL":"https://x/0104","Status":"FAIL","CauseMetadata":{"Resource":"aws_security_group.c","StartLine":7,"EndLine":9}},
  {"ID":"AWS-0104","Title":"Unrestricted egress","Description":"Opening ports out is generally to be avoided. Restrict it where you can. More text here.","Message":"egress to any","Resolution":"Set a cidr range","Severity":"CRITICAL","PrimaryURL":"https://x/0104","Status":"FAIL","CauseMetadata":{"Resource":"aws_security_group.d","StartLine":20,"EndLine":22}}]}
]}
JSON
render_many() { jq -r -L "${ACTIONS}/report-lib" --arg mode "$1" --arg prefix "mods/" --arg report_only false -f "${ACTIONS}/terraform-trivy/report.jq" "${WORK}/many.json"; }
assert_eq "grouped: counts by finding and by check" "5 findings in 2 checks (4 critical, 1 high)" "$(render_many counts)"
rows="$(render_many rows)"
assert_eq "grouped: one row per check" "2" "$(grep -c '^| \(critical\|high\) ' <<<"${rows}")"
assert_contains "grouped: critical first, with the count, the files and the first two places" "${rows}" "| critical | \`AWS-0104\` | 4 | 2 files: \`mods/a/main.tf:3\`, \`mods/b/main.tf:20\` and 1 more | Unrestricted egress |"
assert_contains "grouped: a single finding names its resource" "${rows}" "| high | \`AWS-0030\` | 1 | \`mods/a/main.tf:1\` \`aws_ecr_repository.r\` | no scan |"
why="$(render_many why | tr '\001' '\n')"
assert_eq "grouped: why and fix once per check" "1" "$(grep -c 'Why: Opening ports out' <<<"${why}")"
assert_not_contains "grouped: only the first sentence of a long description" "${why}" "More text here"
assert_contains "locations: the same place twice is one location with a count" "$(render_many locations)" "  mods/a/main.tf:3 x2"
many_ann="$(render_many annotations)"
assert_eq "annotations: one per finding" "5" "$(grep -c '^::error' <<<"${many_ann}")"
assert_eq "counts: no findings" "no findings" "$(printf '{"Results":[]}' | jq -r -L "${ACTIONS}/report-lib" --arg mode counts --arg prefix "" --arg report_only false -f "${ACTIONS}/terraform-trivy/report.jq")"

# The scan target is part of the path in annotations.
stub_scan prefixed TARGET=modules/net
assert_contains "annotation path starts at the repository root" "$(cat "${WORK}/prefixed.console")" "::error file=modules/net/main.tf,line=4"

# --- what trivy can get wrong without failing ------------------------------------------------------------------
# trivy logs a parse error and exits 0; the source around the error (cause=) can hold a secret.
printf '%s\tINFO\t[misconfig] Misconfiguration scanning is enabled\n' 2026-11-18T10:00:00+02:00 >"${WORK}/err.log"
for _ in 1 2; do
  printf '%s\tERROR\t[terraform parser] Error parsing file\tmodule="root" file_path="bad.tf" cause="password = \\"hunter2-SECRET\\" +" err="bad.tf:2,12-3,1: Invalid expression; Expected the start of an expression, but found an invalid expression token."\n' 2026-11-18T10:00:01+02:00 >>"${WORK}/err.log"
done
printf '{"Results":[{"Target":"main.tf","MisconfSummary":{"Successes":3,"Failures":0}}]}\n' >"${WORK}/clean.json"
printf '{"ArtifactName":"."}\n' >"${WORK}/noresults.json"

if stub_scan partial STUB_LOG_FILE="${WORK}/err.log"; then fail "a parse error with exit code 0 fails the step"; else pass "a parse error with exit code 0 fails the step"; fi
partial_md="$(cat "${WORK}/partial.md")"
assert_contains "parse error: the verdict is Failed and names the file" "${partial_md}" "Failed: trivy logged 1 error in \`bad.tf\`, so part of the code was not checked. Fix the errors below and run the scan again. The findings below come from the code it could read."
assert_contains "parse error: the errors are in an open fold" "${partial_md}" "<details open><summary>Errors (1)</summary>"
assert_contains "parse error: the error text is there" "${partial_md}" "bad.tf:2,12-3,1: Invalid expression"
assert_contains "parse error: the findings from the readable code stay" "${partial_md}" "| high | \`AWS-0086\` |"
assert_not_contains "parse error: no source snippet in the summary" "${partial_md}" "hunter2"
assert_not_contains "parse error: no source snippet in the job log" "$(cat "${WORK}/partial.console")" "hunter2"
assert_contains "parse error: annotation on the file" "$(cat "${WORK}/partial.console")" "::error file=bad.tf,title=Trivy error::bad.tf:2,12-3,1: Invalid expression"
assert_eq "parse error: the failed verdict comes first" "Failed:" "$(sed -n 3p "${WORK}/partial.md" | cut -c1-7)"
assert_eq "parse error: trivy's own exit code stays in the outputs" "0" "$(output_value "${WORK}/partial.out" exit-code)"

if stub_scan partialclean STUB_LOG_FILE="${WORK}/err.log" STUB_JSON_FILE="${WORK}/clean.json"; then fail "a parse error with no findings fails the step"; else pass "a parse error with no findings fails the step"; fi
assert_not_contains "parse error, no findings: never Passed" "$(cat "${WORK}/partialclean.md")" "Passed"
assert_contains "parse error, no findings: Failed" "$(cat "${WORK}/partialclean.md")" "Failed: trivy logged 1 error in \`bad.tf\`"

if stub_scan partialro STUB_LOG_FILE="${WORK}/err.log" REPORT_ONLY=true; then fail "report-only does not soften a parse error"; else pass "report-only does not soften a parse error"; fi
assert_contains "report-only: a parse error still says Failed and why" "$(cat "${WORK}/partialro.md")" "Failed: trivy logged 1 error in \`bad.tf\`"
assert_contains "report-only: the note says it does not soften errors" "$(cat "${WORK}/partialro.md")" "Report-only mode only softens findings, not this."

# A fatal error and an exit code, or an exit code 0 without a report: never a pass.
printf '%s\tFATAL\tFatal error\trun error: failed to load tfvars from x.tfvars\n' 2026-11-18T10:00:01+02:00 >"${WORK}/fatal.log"
if stub_scan fatal STUB_NO_JSON=1 STUB_EXIT=1 STUB_LOG_FILE="${WORK}/fatal.log"; then fail "a fatal error fails the step"; else pass "a fatal error fails the step"; fi
assert_contains "fatal: cause and next step" "$(cat "${WORK}/fatal.md")" "Failed: trivy could not scan the target (exit code 1). Read the output below, fix the cause and run the scan again."
assert_contains "fatal: the error is in the fold" "$(cat "${WORK}/fatal.md")" "<details open><summary>Errors (1)</summary>"
assert_contains "fatal: the error text" "$(cat "${WORK}/fatal.md")" "failed to load tfvars from x.tfvars"
assert_eq "fatal: exit code in the outputs" "1" "$(output_value "${WORK}/fatal.out" exit-code)"

if stub_scan nojson STUB_NO_JSON=1; then fail "no report from trivy is an error"; else pass "no report from trivy is an error"; fi
assert_contains "no report: message" "$(cat "${WORK}/nojson.console")" "trivy exited with code 0 but wrote no readable report"
assert_contains "no report: summary says so" "$(cat "${WORK}/nojson.md")" "Failed: trivy exited with code 0 but wrote no readable report, so nothing was checked."
assert_not_contains "no report: never Passed" "$(cat "${WORK}/nojson.md")" "Passed"

printf 'not json\n' >"${WORK}/garbage.json"
if stub_scan garbage STUB_JSON_FILE="${WORK}/garbage.json"; then fail "an unreadable report is an error"; else pass "an unreadable report is an error"; fi
assert_contains "unreadable report: Failed" "$(cat "${WORK}/garbage.md")" "Failed: trivy exited with code 0 but wrote no readable report"

printf '%s\tWARN\tsomething odd happened\n' 2026-11-18T10:00:01+02:00 >"${WORK}/warn.log"
if stub_scan crash STUB_EXIT=2 STUB_JSON_FILE="${WORK}/clean.json" STUB_LOG_FILE="${WORK}/warn.log"; then fail "a non-zero exit without findings fails"; else pass "a non-zero exit without findings fails"; fi
assert_contains "crash: Failed with the exit code" "$(cat "${WORK}/crash.md")" "Failed: trivy exited with code 2 without reporting a finding."
assert_contains "crash: the output is shown" "$(cat "${WORK}/crash.md")" "<details open><summary>Full output</summary>"

# A target with Terraform that trivy did not read is not a clean scan; a target with none is skipped, loudly.
mkdir -p "${WORK}/emptyscan-dir"
printf 'resource "aws_s3_bucket" "b" {}\n' >"${WORK}/emptyscan-dir/main.tf"
if stub_scan emptyscan STUB_JSON_FILE="${WORK}/noresults.json"; then fail "an empty scan of a target with .tf files fails"; else pass "an empty scan of a target with .tf files fails"; fi
assert_contains "empty scan: Failed, says nothing was checked" "$(cat "${WORK}/emptyscan.md")" "Failed: trivy scanned no Terraform in \`.\` although it has .tf files (for example \`./main.tf\`), so nothing was checked."
if stub_scan noterraform STUB_JSON_FILE="${WORK}/noresults.json"; then pass "a target without Terraform does not fail"; else fail "a target without Terraform does not fail"; fi
assert_contains "no Terraform: Skipped, with a warning callout" "$(cat "${WORK}/noterraform.md")" "Skipped: trivy found no configuration files to scan in \`.\`."
assert_contains "no Terraform: the callout" "$(cat "${WORK}/noterraform.md")" "> [!WARNING]"

# --- the verdict when nothing is wrong, and the policy -----------------------------------------------------------
stub_scan cleanrun STUB_JSON_FILE="${WORK}/clean.json"
assert_contains "clean: Passed, with the number of checks" "$(cat "${WORK}/cleanrun.md")" "Passed: no findings (3 checks passed)."
assert_not_contains "clean: no warning callout" "$(cat "${WORK}/cleanrun.md")" "[!WARNING]"
stub_scan cleansev STUB_JSON_FILE="${WORK}/clean.json" SEVERITY=HIGH,CRITICAL
assert_contains "clean: the severity filter is disclosed" "$(cat "${WORK}/cleansev.md")" "Passed: no findings at HIGH,CRITICAL; other severities are not checked (3 checks passed)."
stub_scan cleanro STUB_JSON_FILE="${WORK}/clean.json" REPORT_ONLY=true
assert_contains "clean, report-only: disclosed" "$(cat "${WORK}/cleanro.md")" "Passed: no findings (3 checks passed). Report-only mode is on."

# trivy's own exit code is kept, so the severity and exit-code policy of the caller stays in force.
if stub_scan code3 STUB_EXIT=3; then fail "a finding at the failing severity fails with trivy's code"; else assert_eq "a finding at the failing severity fails with trivy's code" "3" "$?"; fi
assert_contains "policy: Failed with the counts" "$(cat "${WORK}/code3.md")" "Failed: 1 finding in 1 check (1 high)."
if stub_scan below; then pass "findings below the failing threshold pass (exit code 0)"; else fail "findings below the failing threshold pass (exit code 0)"; fi
assert_contains "policy: Passed and says why" "$(cat "${WORK}/below.md")" "Passed: 1 finding in 1 check (1 high). The exit code is 0, so they do not fail the job; set exit-code in trivy.yaml to fail on findings."

# --- report-only ------------------------------------------------------------------------------------------------------
if stub_scan only REPORT_ONLY=true; then pass "report-only passes with findings"; else fail "report-only passes with findings"; fi
only_md="$(cat "${WORK}/only.md")"
assert_contains "report-only: the verdict" "${only_md}" "Passed: 1 finding in 1 check (1 high), not blocking in report-only mode."
assert_contains "report-only: the warning callout" "${only_md}" "> [!WARNING]
> Report-only mode is on, so 1 finding of trivy do not fail the job."
assert_not_contains "report-only: no old wording" "${only_md}" "Report only:"
assert_contains "report-only: findings are warnings, not errors" "$(cat "${WORK}/only.console")" "::warning file=main.tf,line=4"

# --- size, odd text and the annotation cap ----------------------------------------------------------------------------
# 3000 checks with odd text: pipes, backticks, markup, a newline, multibyte, a long message.
jq -n '{Results: [range(0; 3000) as $i | {Target: "m\($i % 40)/main.tf", Misconfigurations: [{ID: "AWS-\(10000 + $i)", Title: "Title | \($i) `x` <b>é日本</b>", Description: "Why `it` | matters.\nSecond line.", Message: ("Message | with `ticks`, <tags>, é日本\nand a newline " + ("long " * 40)), Resolution: "Fix | it `now`", Severity: (["CRITICAL","HIGH","MEDIUM","LOW"][$i % 4]), PrimaryURL: "https://avd.aquasec.com/misconfig/x\($i)", Status: "FAIL", CauseMetadata: {Resource: "aws_x.y_\($i)[0]", StartLine: ($i + 1), EndLine: ($i + 3)}}]}]}' >"${WORK}/big.json"
stub_scan big STUB_JSON_FILE="${WORK}/big.json" EXIT_CODE=1 STUB_EXIT=1 || true
big="${WORK}/big-report/terraform-trivy.md"
big_bytes="$(wc -c <"${big}" | tr -d ' ')"
if [ "${big_bytes}" -le 400000 ]; then pass "large report: within the 400000 byte budget (${big_bytes})"; else fail "large report: within the 400000 byte budget" "${big_bytes}"; fi
assert_contains "large report: the verdict has the real counts" "$(cat "${big}")" "Failed: 3000 findings in 3000 checks (750 critical, 750 high, 750 medium, 750 low)."
shown="$(sed -n 's/^Showing \([0-9]*\) of 3000 checks\. .*/\1/p' "${big}" | sed -n 1p)"
if [ -n "${shown}" ] && [ "${shown}" -gt 0 ] && [ "${shown}" -lt 3000 ]; then pass "large report: says how many checks it shows (${shown} of 3000)"; else fail "large report: says how many checks it shows" "${shown:-none}"; fi
assert_eq "large report: the table has as many rows as it says" "${shown}" "$(grep -c '^| \(critical\|high\|medium\|low\) |' "${big}")"
assert_eq "large report: the most severe come first" "| critical |" "$(grep -m1 '^| \(critical\|high\|medium\|low\) |' "${big}" | cut -c1-12)"
assert_eq "large report: every fold is closed" "$(grep -c '<details' "${big}")" "$(grep -c '</details>' "${big}")"
assert_contains "large report: the how to accept line is last" "$(tail -2 "${big}")" "To accept a finding, put"
assert_eq "large report: rows are whole (a pipe in a row is escaped)" "0" "$(grep '^| \(critical\|high\|medium\|low\) |' "${big}" | grep -vc '^| [a-z]* | `[A-Z0-9-]*` | [0-9]* | .* | .* |$' || true)"
assert_contains "large report: pipes and backticks are escaped in a row" "$(grep -m1 '^| critical |' "${big}")" "Message \\| with"
assert_contains "large report: multibyte text survives" "$(cat "${big}")" "é日本"
if iconv -f UTF-8 -t UTF-8 "${big}" >/dev/null 2>&1; then pass "large report: valid UTF-8"; else fail "large report: valid UTF-8"; fi
assert_eq "large report: the job log has 50 annotations and the notice" "51" "$(grep -c '^::\(error\|warning\|notice\) \(file=.*\)\?\|^::notice::Trivy: ' "${WORK}/big.console")"
assert_contains "large report: the annotation notice says how many are left out" "$(cat "${WORK}/big.console")" "::notice::Trivy: 2950 of 3000 findings are not annotated (the limit is 50); the job log lists every finding"
assert_contains "large report: the locations fold says it is cut or the table says so" "$(cat "${big}")" "The job log lists every finding."

# One check, thousands of places: the locations fold is cut by bytes and says how many lines it shows.
jq -n '{Results: [range(0; 20000) as $i | {Target: "mod\($i)/main.tf", Misconfigurations: [{ID: "AWS-0104", Title: "Egress", Description: "d.", Message: "m", Resolution: "r", Severity: "HIGH", PrimaryURL: "", Status: "FAIL", CauseMetadata: {Resource: "x", StartLine: 1, EndLine: 2}}]}]}' >"${WORK}/places.json"
stub_scan places STUB_JSON_FILE="${WORK}/places.json" || true
places="${WORK}/places-report/terraform-trivy.md"
if [ "$(wc -c <"${places}" | tr -d ' ')" -le 400000 ]; then pass "many places: within the budget"; else fail "many places: within the budget"; fi
assert_contains "many places: one row for the check, with the real count" "$(cat "${places}")" "| high | \`AWS-0104\` | 20000 | 20000 files:"
assert_contains "many places: the locations fold" "$(cat "${places}")" "<details><summary>Locations (20000)</summary>"
assert_contains "many places: the omission says where the rest is" "$(cat "${places}")" "of 20001 lines. The job log lists every finding."
assert_eq "many places: folds balanced" "$(grep -c '<details' "${places}")" "$(grep -c '</details>' "${places}")"

if stub_scan missing CONFIG="${WORK}/nope.yaml"; then fail "a missing config file fails"; else pass "a missing config file fails"; fi
assert_contains "missing config: message" "$(cat "${WORK}/missing.console")" "config file not found"

# --- the real thing -----------------------------------------------------------------------------------------------
need_tool trivy
mkdir -p "${WORK}/insecure" "${WORK}/secure"
printf 'resource "aws_s3_bucket" "b" {\n  bucket = "example"\n}\n' >"${WORK}/insecure/main.tf"
cp -R "${FIXTURES}/root/." "${WORK}/secure/"
cat >"${WORK}/trivy.yaml" <<'EOF'
exit-code: 1
severity:
  - HIGH
  - CRITICAL
scan:
  scanners:
    - misconfig
EOF

real_scan() { # <name> <target> [env...]
  local name="$1" target="$2"
  shift 2
  : >"${WORK}/${name}.out"
  (cd "${WORK}" && env REPORT_DIR="${WORK}/${name}-report" GITHUB_STEP_SUMMARY="${WORK}/${name}.md" GITHUB_OUTPUT="${WORK}/${name}.out" \
    CONFIG="${WORK}/trivy.yaml" TARGET="${target}" "$@" "${script}" >"${WORK}/${name}.console" 2>&1)
}

if ! (cd "${WORK}/secure" && trivy config --quiet . >"${WORK}/probe.console" 2>&1); then
  if [ "${E2E:-}" = "1" ]; then
    fail "trivy runs (required in the full run)" "$(tail -3 "${WORK}/probe.console")"
    finish || exit 1
  fi
  echo "  skip real scans: trivy cannot run here ($(tail -1 "${WORK}/probe.console"))"
  finish
  exit $?
fi

if real_scan secure secure; then pass "a root without findings passes"; else fail "a root without findings passes" "$(tail -5 "${WORK}/secure.console")"; fi
assert_contains "secure: summary says passed" "$(cat "${WORK}/secure.md")" "Passed: no findings (18 checks passed)."

if real_scan insecure insecure; then fail "an unencrypted bucket fails the scan"; else pass "an unencrypted bucket fails the scan"; fi
assert_contains "insecure: the check is named" "$(cat "${WORK}/insecure.md")" "AWS-0132"
assert_contains "insecure: the summary says why and how to fix" "$(cat "${WORK}/insecure.md")" "  - Fix: Use SSE-KMS with a customer managed key (CMK)"
assert_contains "insecure: annotation on the resource's file" "$(cat "${WORK}/insecure.console")" "::error file=insecure/main.tf,line=1,endLine=3,title=Trivy AWS-0132"
assert_eq "insecure: exit code 1 in the outputs" "1" "$(output_value "${WORK}/insecure.out" exit-code)"

if real_scan only insecure REPORT_ONLY=true; then pass "report-only passes with findings"; else fail "report-only passes with findings"; fi
assert_contains "report-only: findings still listed" "$(cat "${WORK}/only.md")" "AWS-0132"

if real_scan crit insecure SEVERITY=CRITICAL; then pass "severity override hides lower severities"; else fail "severity override hides lower severities"; fi

# A file that does not parse, next to one that does, and one that does not parse alone: both fail although trivy exits 0.
mkdir -p "${WORK}/syntax" "${WORK}/mixed"
printf 'resource "aws_s3_bucket" "b" {\n  bucket = "x"\n  password = "hunter2-SECRET" +\n}\n' >"${WORK}/syntax/main.tf"
cp "${WORK}/insecure/main.tf" "${WORK}/mixed/good.tf"
cp "${WORK}/syntax/main.tf" "${WORK}/mixed/bad.tf"
if real_scan syntax syntax; then fail "real trivy: invalid syntax fails the step"; else pass "real trivy: invalid syntax fails the step"; fi
assert_contains "real trivy: invalid syntax is Failed, not Passed" "$(cat "${WORK}/syntax.md")" "Failed: trivy logged"
assert_contains "real trivy: the errors fold is open" "$(cat "${WORK}/syntax.md")" "<details open><summary>Errors ("
assert_not_contains "real trivy: no source snippet in the summary" "$(cat "${WORK}/syntax.md")" "hunter2"
assert_not_contains "real trivy: no source snippet in the log" "$(cat "${WORK}/syntax.console")" "hunter2"
assert_contains "real trivy: annotation on the bad file" "$(cat "${WORK}/syntax.console")" "::error file=syntax/main.tf,title=Trivy error::"
if real_scan mixed mixed REPORT_ONLY=true; then fail "real trivy: a bad file next to a good one fails, even report-only"; else pass "real trivy: a bad file next to a good one fails, even report-only"; fi
assert_contains "real trivy: the findings of the good file are shown" "$(cat "${WORK}/mixed.md")" "AWS-0132"
assert_contains "real trivy: the bad file is named" "$(cat "${WORK}/mixed.md")" "bad.tf"

grep -oE 'AWS-[0-9]+' "${WORK}/insecure.md" | sort -u >"${WORK}/ignore"
if real_scan ignored insecure IGNOREFILE="${WORK}/ignore"; then pass "an ignore file suppresses the findings"; else fail "an ignore file suppresses the findings" "$(tail -5 "${WORK}/ignored.console")"; fi

finish
