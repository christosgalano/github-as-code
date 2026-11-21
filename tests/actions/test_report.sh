#!/usr/bin/env bash
# terraform-report: render-report.sh against real Terraform logs (fixtures/logs) and a generated large one.
# shellcheck disable=SC2016 # the backticks in the expected text are Markdown, not commands
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-report/render-report.sh"
logs="${FIXTURES}/logs"
golden="${FIXTURES}/golden"

# render <name> <phase> <log> <outcome> <exit-code> [extra-env...]: runs the script, leaves the outputs in $WORK/<name>
render() {
  local name="$1" phase="$2" log="$3" outcome="$4" code="$5"
  shift 5
  local dir="${WORK}/${name}"
  mkdir -p "${dir}"
  : >"${dir}/summary.md"
  : >"${dir}/output"
  env ENVIRONMENT=fixture PHASE="${phase}" TF_COMMAND="terraform -chdir=fixture ${phase}" LOG_PATH="${log}" \
    OUTCOME="${outcome}" EXIT_CODE="${code}" REPORT_DIR="${dir}" GITHUB_STEP_SUMMARY="${dir}/summary.md" \
    GITHUB_OUTPUT="${dir}/output" "$@" "${script}"
}

WORK="$(new_tmp)"

# Cases that match the golden files.
render create plan "${logs}/plan-create.log" success 2
assert_golden "plan with changes: report" "${WORK}/create/terraform-report-fixture-plan.md" "${golden}/report-plan-create.md"

render nochange plan "${logs}/plan-nochange.log" success 0
assert_golden "plan without changes: report" "${WORK}/nochange/terraform-report-fixture-plan.md" "${golden}/report-plan-nochange.md"

render error plan "${logs}/plan-error.log" failure 1
assert_golden "failed plan: report" "${WORK}/error/terraform-report-fixture-plan.md" "${golden}/report-plan-error.md"

render update plan "${logs}/plan-update-replace.log" success 2
assert_golden "plan with update and replace: report" "${WORK}/update/terraform-report-fixture-plan.md" "${golden}/report-plan-update-replace.md"

render applyok apply "${logs}/apply-ok.log" success 0
assert_golden "successful apply: report" "${WORK}/applyok/terraform-report-fixture-apply.md" "${golden}/report-apply-ok.md"

render applyupd apply "${logs}/apply-update-replace.log" success 0
assert_golden "apply with update and replace: report" "${WORK}/applyupd/terraform-report-fixture-apply.md" "${golden}/report-apply-update-replace.md"

render applyfail apply "${logs}/apply-fail.log" failure 1
assert_golden "failed apply: report" "${WORK}/applyfail/terraform-report-fixture-apply.md" "${golden}/report-apply-fail.md"

# A failed apply as a wrapper prints it: the real Terraform apply error, indented, inside the wrapper's error block, and each
# error twice (the report lists a resource once).
{
  grep -vE '^(╷|│|╵)' "${logs}/apply-fail.log"
  echo "ERRO[0000] error occurred:"
  echo
  echo '* Failed to execute "terraform apply /WORKDIR/tfplan" in ./.cache/HASH/HASH'
  sed -nE '/^(╷|│|╵)/ s/^/  /p' "${logs}/apply-fail.log"
  echo "  "
  echo "  exit status 1"
} >"${WORK}/wrapped-apply-fail.log"
render wrappedfail apply "${WORK}/wrapped-apply-fail.log" failure 1
assert_contains "indented failed apply: the indented error still names the failed resource" "$(cat "${WORK}/wrappedfail/terraform-report-fixture-apply.md")" "-terraform_data.boom[0] FAILED: local-exec provisioner error"
assert_contains "indented failed apply: counts successes and failures" "$(cat "${WORK}/wrappedfail/terraform-report-fixture-apply.md")" "2 changes completed, 1 failed."

# A real warning (a failing check block): it is shown on its own, above the diff, not only inside the full output.
render warning plan "${logs}/plan-warning.log" success 2
assert_golden "plan with a warning: report" "${WORK}/warning/terraform-report-fixture-plan.md" "${golden}/report-plan-warning.md"
assert_contains "warning: also in the pull request comment" "$(cat "${WORK}/warning/terraform-report-fixture-plan-comment.md")" "<details open><summary>Warnings (1)</summary>"
assert_not_contains "no warnings section when there are none" "$(cat "${WORK}/create/terraform-report-fixture-plan.md")" "Warnings ("

# As a wrapper prints it: indented, and the same block twice. Two different warnings that share a line are both kept.
{
  sed -nE '/^[^╷│╵]/p' "${logs}/plan-warning.log" | sed -n '1,/^Plan:/p'
  for _ in 1 2; do sed -nE '/^(╷|│|╵)/ s/^/  /p' "${logs}/plan-warning.log"; done
  sed -nE '/^(╷|│|╵)/ s/^/  /p' "${logs}/plan-warning.log" | sed -E 's/Check block assertion failed/Another warning/'
} >"${WORK}/wrapped-plan-warning.log"
render wrappedwarning plan "${WORK}/wrapped-plan-warning.log" success 2
wrappedwarning="$(cat "${WORK}/wrappedwarning/terraform-report-fixture-plan.md")"
assert_contains "indented warnings: a block printed twice is listed once, the other kept" "${wrappedwarning}" "Warnings (2)"
assert_eq "indented warnings: the shared line is in both blocks" "2" "$(sed -n '/<summary>Warnings/,/<\/details>/p' <<<"${wrappedwarning}" | grep -c 'condition     = terraform_data.a.input')"

# Behaviour the golden files do not show.
report="$(cat "${WORK}/create/terraform-report-fixture-plan.md")"
assert_contains "diff marks creates" "${report}" "+terraform_data.kept will be created"
assert_contains "summary line from Terraform" "${report}" "Passed: plan has 2 to add, 0 to change, 0 to destroy."
assert_contains "heading names the environment" "${report}" "### terraform plan: \`fixture\`"
assert_contains "comment marker on the first line" "$(head -1 "${WORK}/create/terraform-report-fixture-plan.md")" "<!-- terraform-report:fixture:plan -->"
assert_not_contains "no PR footer outside pull requests" "${report}" "workflow run"
assert_eq "job summary gets the whole report" "$(cat "${WORK}/create/terraform-report-fixture-plan.md")" "$(cat "${WORK}/create/summary.md")"
assert_eq "outputs name the report, the comment and the note" "report-path=${WORK}/create/terraform-report-fixture-plan.md
comment-path=${WORK}/create/terraform-report-fixture-plan-comment.md
note-path=${WORK}/create/terraform-report-fixture-plan-note.txt" "$(cat "${WORK}/create/output")"
assert_not_contains "no plan detail when nothing changes" "$(cat "${WORK}/nochange/terraform-report-fixture-plan.md")" "Full output"
assert_contains "failed plan opens the errors" "$(cat "${WORK}/error/terraform-report-fixture-plan.md")" "<details open><summary>Errors (1)</summary>"
assert_contains "failed plan summary" "$(cat "${WORK}/error/terraform-report-fixture-plan.md")" "Failed: plan failed (exit code 1): Value for undeclared variable."

assert_contains "update plan: in-place update marked" "$(cat "${WORK}/update/terraform-report-fixture-plan.md")" "!terraform_data.kept will be updated in-place"
assert_contains "update plan: replacement marked" "$(cat "${WORK}/update/terraform-report-fixture-plan.md")" "!terraform_data.replaced must be replaced"
assert_contains "apply: resources listed as created" "$(cat "${WORK}/applyok/terraform-report-fixture-apply.md")" "+terraform_data.kept created"
assert_not_contains "clean apply: no full output" "$(cat "${WORK}/applyok/terraform-report-fixture-apply.md")" "Full output"
assert_contains "apply with replace: destroy marked" "$(cat "${WORK}/applyupd/terraform-report-fixture-apply.md")" "-terraform_data.replaced destroyed"
assert_contains "apply with update: update marked" "$(cat "${WORK}/applyupd/terraform-report-fixture-apply.md")" "!terraform_data.kept updated in-place"
assert_contains "failed apply: the failed resource is named" "$(cat "${WORK}/applyfail/terraform-report-fixture-apply.md")" "-terraform_data.boom[0] FAILED: local-exec provisioner error"
assert_contains "failed apply: counts successes and failures" "$(cat "${WORK}/applyfail/terraform-report-fixture-apply.md")" "2 changes completed, 1 failed."
assert_contains "failed apply: the errors are open, the full output follows" "$(cat "${WORK}/applyfail/terraform-report-fixture-apply.md")" "<details open><summary>Errors (1)</summary>"

# Pull request: footer with commit and run.
render pr plan "${logs}/plan-create.log" success 2 GITHUB_EVENT_NAME=pull_request GITHUB_SHA=0123456789abcdef \
  GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=org/repo GITHUB_RUN_ID=42
assert_contains "PR footer has commit and run link" "$(cat "${WORK}/pr/terraform-report-fixture-plan-comment.md")" \
  "<sub>Commit 01234567 · [workflow run](https://github.com/org/repo/actions/runs/42)</sub>"

# An apply on a push (after the merge): the comment lands on the merged pull request, so it needs commit and run too.
render pushapply apply "${logs}/apply-ok.log" success 0 GITHUB_EVENT_NAME=push GITHUB_SHA=0123456789abcdef \
  GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=org/repo GITHUB_RUN_ID=43
assert_contains "apply on a push: footer with commit and run link" "$(cat "${WORK}/pushapply/terraform-report-fixture-apply-comment.md")" \
  "<sub>Commit 01234567 · [workflow run](https://github.com/org/repo/actions/runs/43)</sub>"
render pushplan plan "${logs}/plan-create.log" success 2 GITHUB_EVENT_NAME=push GITHUB_SHA=0123456789abcdef \
  GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=org/repo GITHUB_RUN_ID=44
assert_not_contains "plan on a push: no footer" "$(cat "${WORK}/pushplan/terraform-report-fixture-plan-comment.md")" "workflow run"

# Values the env actions set are blanked out of what is published, wherever Terraform echoed them.
awk '{ print } /^Plan:/ { print "  # leaked: input = tok-abcdef-123456 and the key line-one"; print "  line-two of the key" }' "${logs}/plan-create.log" >"${WORK}/leaky.log"
render redact plan "${WORK}/leaky.log" success 2 TERRAFORM_REDACT_ENV="API_TOKEN PRIVATE_KEY UNSET_ONE" API_TOKEN=tok-abcdef-123456 \
  PRIVATE_KEY="$(printf 'line-one\nline-two of the key')"
redacted_md="$(cat "${WORK}/redact/terraform-report-fixture-plan.md")"
assert_not_contains "a secret value is not in the report" "${redacted_md}" "tok-abcdef-123456"
assert_not_contains "a line of a multi-line secret is not in the report" "${redacted_md}" "line-one"
assert_not_contains "the second line either" "${redacted_md}" "line-two of the key"
assert_contains "the rest of the line stays readable" "${redacted_md}" "leaked: input = *** and the key ***"
assert_not_contains "the comment copy is redacted too" "$(cat "${WORK}/redact/terraform-report-fixture-plan-comment.md")" "tok-abcdef-123456"
assert_eq "nothing is redacted without the list" "$(cat "${WORK}/create/terraform-report-fixture-plan.md")" "$(render clean plan "${logs}/plan-create.log" success 2 >/dev/null; cat "${WORK}/clean/terraform-report-fixture-plan.md")"
# A short secret inside a long one: the long one goes first, so no tail of it is left behind.
awk '{ print } /^Plan:/ { print "  # both: LONGSECRET-abcdef-123456 and abcdef" }' "${logs}/plan-create.log" >"${WORK}/overlap.log"
render overlap plan "${WORK}/overlap.log" success 2 TERRAFORM_REDACT_ENV="SHORT LONG" SHORT=abcdef LONG=LONGSECRET-abcdef-123456
assert_contains "the long secret is blanked whole, not left as a tail" "$(cat "${WORK}/overlap/terraform-report-fixture-plan.md")" "both: *** and ***"
# The AWS session credentials are blanked out without being listed.
awk '{ print } /^Plan:/ { print "  # creds: sessiontoken-xyz-98765" }' "${logs}/plan-create.log" >"${WORK}/aws.log"
render awscreds plan "${WORK}/aws.log" success 2 AWS_SESSION_TOKEN=sessiontoken-xyz-98765
assert_not_contains "an AWS session token is not in the report" "$(cat "${WORK}/awscreds/terraform-report-fixture-plan.md")" "sessiontoken-xyz-98765"
render short plan "${WORK}/leaky.log" success 2 TERRAFORM_REDACT_ENV="TINY" TINY=abc
assert_contains "a value under four characters is left alone (it would blank ordinary words)" "$(cat "${WORK}/short/terraform-report-fixture-plan.md")" "abc"

# Extra Markdown (for example a trivy section) is appended.
printf '### Trivy\n\nNo findings.\n' >"${WORK}/extra.md"
render extra plan "${logs}/plan-create.log" success 2 EXTRA_MARKDOWN_PATH="${WORK}/extra.md"
assert_contains "extra Markdown appended" "$(cat "${WORK}/extra/terraform-report-fixture-plan.md")" "### Trivy"

# --- honest outcomes ----------------------------------------------------------------------------------------------------------

# A refused apply is not a failed apply: nothing was applied for the root, and no terraform apply command is shown.
printf 'The saved plan was not applied.\nthe plan was made from commit abc123, this job runs def456\nmore detail on a third line\n' >"${WORK}/refusal.log"
render refused apply "${WORK}/refusal.log" failure 1 REFUSED=true
refused_md="$(cat "${WORK}/refused/terraform-report-fixture-apply.md")"
assert_contains "refused apply: the verdict says nothing was applied for this root" "${refused_md}" "Failed: apply refused, nothing was applied for this root."
assert_contains "refused apply: the reason is the second log line" "${refused_md}" "Reason: the plan was made from commit abc123, this job runs def456"
assert_contains "refused apply: what to do" "${refused_md}" "Re-run all jobs"
assert_not_contains "refused apply: not called a failed apply" "${refused_md}" "apply failed"
assert_not_contains "refused apply: no terraform apply command shown" "${refused_md}" "Command:"
assert_contains "refused apply: the detail lines are kept" "${refused_md}" "more detail on a third line"
assert_not_contains "refused apply: the first log line is not repeated as detail" "${refused_md}" "The saved plan was not applied."
assert_eq "refused apply: the note is the reason" "the plan was made from commit abc123, this job runs def456" "$(cat "$(output_value "${WORK}/refused/output" note-path)")"
render refusednolog apply "${WORK}/does-not-exist.log" failure 1 REFUSED=true
assert_contains "refused apply without a log: still a refusal" "$(cat "${WORK}/refusednolog/terraform-report-fixture-apply.md")" "Failed: apply refused, nothing was applied for this root."

# The same exit code with REFUSED=false is an apply that started and failed.
failed_md="$(cat "${WORK}/applyfail/terraform-report-fixture-apply.md")"
assert_contains "failed apply: says it started" "${failed_md}" "Failed: apply failed after starting (exit code 1): local-exec provisioner error."
assert_not_contains "failed apply: not called a refusal" "${failed_md}" "refused"
assert_contains "failed apply: recovery says use Re-run all jobs" "${failed_md}" "Re-run all jobs, not only failed jobs"
assert_contains "failed apply: a failed resource may exist or be tainted" "${failed_md}" "may exist and may be recorded or tainted in the state"
assert_contains "failed apply: the completed changes stay" "${failed_md}" "completed changes stay applied"
assert_contains "failed apply: the old plan is not applied again" "${failed_md}" "Do not run the old saved plan again"
assert_not_contains "failed apply: no promise that the rest can be applied by rerunning the plan" "${failed_md}" "apply the rest"
render cancelled apply "${logs}/apply-fail.log" cancelled 1
assert_contains "a cancelled apply may be partly applied" "$(cat "${WORK}/cancelled/terraform-report-fixture-apply.md")" "Failed: apply was cancelled while it ran (exit code 1). It may be partly applied."
render applytwo apply "${logs}/apply-ok.log" success 2
assert_contains "an apply that exits 2 did not succeed" "$(cat "${WORK}/applytwo/terraform-report-fixture-apply.md")" "Failed: apply failed after starting (exit code 2)"
assert_contains "a plan that passed says what Passed means" "$(cat "${WORK}/create/terraform-report-fixture-plan.md")" "Passed: plan has 2 to add"
assert_contains "a plan without changes" "$(cat "${WORK}/nochange/terraform-report-fixture-plan.md")" "Passed: no changes. The infrastructure matches the configuration."
assert_contains "an apply that worked" "$(cat "${WORK}/applyok/terraform-report-fixture-apply.md")" "Passed: applied 2 added, 0 changed, 0 destroyed."

# --- what the plan does ----------------------------------------------------------------------------------------------------

# Imports, forgets, moves, reads and replacements, as Terraform words them.
cat >"${WORK}/kinds.log" <<'EOF'
Terraform will perform the following actions:

  # aws_s3_bucket.created will be created
  + resource "aws_s3_bucket" "created" {
    }

  # aws_s3_bucket.imported will be updated in-place
  # (imported from "bucket-1")
  ~ resource "aws_s3_bucket" "imported" {
    }

  # aws_s3_bucket.replaced will be replaced, as requested
-/+ resource "aws_s3_bucket" "replaced" {
    }

  # aws_s3_bucket.gone will be destroyed
  - resource "aws_s3_bucket" "gone" {
    }

  # aws_s3_bucket.forgotten will no longer be managed by Terraform, but will not be destroyed
  # (destroy = false is set in the configuration)
    . resource "aws_s3_bucket" "forgotten" {
    }

  # aws_s3_bucket.old has moved to aws_s3_bucket.new
    resource "aws_s3_bucket" "new" {
    }

  # data.aws_caller_identity.me will be read during apply
 <= data "aws_caller_identity" "me" {
    }

Plan: 1 to import, 2 to add, 1 to change, 2 to destroy, 1 to forget.
EOF
render kinds plan "${WORK}/kinds.log" success 2
kinds="$(cat "${WORK}/kinds/terraform-report-fixture-plan.md")"
assert_contains "kinds: the verdict repeats Terraform's totals" "${kinds}" "Passed: plan has 1 to import, 2 to add, 1 to change, 2 to destroy, 1 to forget."
assert_contains "kinds: the changes fold counts every resource" "${kinds}" "<summary>Changes (7)</summary>"
assert_contains "kinds: the breakdown" "${kinds}" "7 resources: 1 to create, 1 to update, 1 to replace, 1 to destroy, 1 to import, 1 to forget (not destroyed), 1 to read, 1 moved."
assert_contains "kinds: an import is shown on its resource" "${kinds}" '!aws_s3_bucket.imported will be updated in-place (imported from "bucket-1")'
assert_contains "kinds: a replacement as requested" "${kinds}" "!aws_s3_bucket.replaced will be replaced, as requested"
assert_contains "kinds: a forget" "${kinds}" "!aws_s3_bucket.forgotten will no longer be managed by Terraform, but will not be destroyed"
assert_contains "kinds: a move" "${kinds}" "!aws_s3_bucket.old has moved to aws_s3_bucket.new"
assert_contains "kinds: a data read" "${kinds}" " data.aws_caller_identity.me will be read during apply"
assert_contains "kinds: one warning for the destroys and the replacement" "${kinds}" "> This plan destroys 1 resource and replaces 1 resource."
assert_eq "kinds: the warning is not repeated per resource" "1" "$(grep -c '^> \[!WARNING\]' <<<"${kinds}")"
assert_contains "kinds: a destroy warning does not fail the plan" "${kinds}" "Passed: plan has"
assert_not_contains "kinds: extraction is complete, so no incomplete notice" "${kinds}" "may be incomplete"
assert_contains "kinds: a replacement is one resource and two operations in the totals" "${kinds}" "counts as one add and one destroy in Terraform's totals"

# A plan whose totals do not match what was extracted says so, in the summary and in the comment.
sed 's/^Plan: .*/Plan: 5 to add, 0 to change, 0 to destroy./' "${logs}/plan-create.log" >"${WORK}/mismatch.log"
render mismatch plan "${WORK}/mismatch.log" success 2
for copy in terraform-report-fixture-plan terraform-report-fixture-plan-comment; do
  assert_contains "incomplete extraction is disclosed (${copy##*plan})" "$(cat "${WORK}/mismatch/${copy}.md")" "The list of changes may be incomplete: Terraform counts 5 to add but 2 listed."
done
assert_not_contains "complete extraction: no incomplete notice" "${report}" "may be incomplete"

# Only the actions block lists changes: the drift section before it does not.
{
  echo "Note: Objects have changed outside of Terraform"
  echo
  echo "  # aws_s3_bucket.drifted has changed"
  echo "  ~ resource \"aws_s3_bucket\" \"drifted\" {"
  echo "    }"
  echo
  cat "${logs}/plan-create.log"
} >"${WORK}/drift.log"
render drift plan "${WORK}/drift.log" success 2
assert_not_contains "drift is not a change to make" "$(sed -n '/^```diff/,/^```$/p' "${WORK}/drift/terraform-report-fixture-plan.md")" "drifted"

# --- the size budgets ------------------------------------------------------------------------------------------------------

# check_md <name> <file> <max bytes>: within the budget, valid UTF-8, the folds and fences closed.
check_md() {
  local name="$1" file="$2" max="$3"
  local size
  size="$(wc -c <"${file}" | tr -d ' ')"
  if [ "${size}" -le "${max}" ]; then pass "${name}: ${size} bytes within ${max}"; else fail "${name}: ${size} bytes within ${max}"; fi
  if python3 -c 'import sys; open(sys.argv[1], "rb").read().decode("utf-8")' "${file}" 2>/dev/null; then pass "${name}: valid UTF-8"; else fail "${name}: valid UTF-8"; fi
  assert_eq "${name}: every <details> is closed" "$(grep -c '^<details' "${file}" || true)" "$(grep -c '^</details>' "${file}" || true)"
  assert_eq "${name}: every code fence is closed" "0" "$(($(grep -c '^```' "${file}" || true) % 2))"
}

gen_plan() { # <file> <resources> <attribute lines each>
  awk -v n="$2" -v body="$3" 'BEGIN {
    print "Terraform will perform the following actions:"
    for (i = 1; i <= n; i++) {
      printf "\n  # aws_instance.web[%d] will be created\n  + resource \"aws_instance\" \"web\" {\n", i
      for (j = 1; j <= body; j++) printf "      + attribute_%d = \"value %d of resource %d\"\n", j, j, i
      printf "    }\n"
    }
    printf "\nPlan: %d to add, 0 to change, 0 to destroy.\n", n
  }' >"$1"
}

# A large plan: hundreds of resources in one plan.
for n in 424 245 274; do
  gen_plan "${WORK}/big${n}.log" "${n}" 12
  render "big${n}" plan "${WORK}/big${n}.log" success 2 GITHUB_EVENT_NAME=pull_request GITHUB_SHA=0123456789abcdef \
    GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=org/repo GITHUB_RUN_ID=7
  check_md "${n} resources: summary" "${WORK}/big${n}/terraform-report-fixture-plan.md" 400000
  check_md "${n} resources: comment" "${WORK}/big${n}/terraform-report-fixture-plan-comment.md" 60000
  assert_contains "${n} resources: the summary counts them" "$(cat "${WORK}/big${n}/terraform-report-fixture-plan.md")" "<summary>Changes (${n})</summary>"
  assert_contains "${n} resources: the comment counts them" "$(cat "${WORK}/big${n}/terraform-report-fixture-plan-comment.md")" "<summary>Changes (${n})</summary>"
done
big="${WORK}/big424/terraform-report-fixture-plan.md"
bigc="${WORK}/big424/terraform-report-fixture-plan-comment.md"
assert_not_contains "the summary lists all 424 and does not say it cut them" "$(sed -n '/<summary>Changes/,/<\/details>/p' "${big}")" "Showing"
assert_contains "the comment still says the whole verdict" "$(cat "${bigc}")" "Passed: plan has 424 to add, 0 to change, 0 to destroy."
assert_not_contains "the summary has no footer" "$(cat "${big}")" "<sub>"
assert_contains "the comment has the footer" "$(cat "${bigc}")" "<sub>Commit 01234567 · [workflow run](https://github.com/org/repo/actions/runs/7)</sub>"
assert_eq "summary and comment say the same before the details" "$(sed '/^<details/,$d' "${big}")" "$(sed '/^<details/,$d' "${bigc}")"

# Far more than a summary can hold: the verdict and the first changes stay, and the cut is counted.
gen_plan "${WORK}/huge.log" 6000 20
render huge plan "${WORK}/huge.log" success 2
check_md "6000 resources: summary" "${WORK}/huge/terraform-report-fixture-plan.md" 400000
check_md "6000 resources: comment" "${WORK}/huge/terraform-report-fixture-plan-comment.md" 60000
assert_contains "6000 resources: the summary points at the job log for the full output" "$(cat "${WORK}/huge/terraform-report-fixture-plan.md")" "The job log has the full output."
shown="$(sed -n 's/^Showing \([0-9]*\) of 6000 changes\..*/\1/p' "${WORK}/huge/terraform-report-fixture-plan-comment.md")"
assert_eq "6000 resources: the comment's count is the number of rows it holds" "${shown}" "$(sed -n '/<summary>Changes/,/<\/details>/p' "${WORK}/huge/terraform-report-fixture-plan-comment.md" | grep -c '^+aws_instance')"
assert_contains "6000 resources: the comment says where the rest is" "$(cat "${WORK}/huge/terraform-report-fixture-plan-comment.md")" "The job summary of the workflow run has the rest."
assert_contains "6000 resources: the verdict is intact" "$(cat "${WORK}/huge/terraform-report-fixture-plan-comment.md")" "Passed: plan has 6000 to add"

# A smaller budget for one report: the report fits it.
render small plan "${WORK}/big424.log" success 2 SUMMARY_BUDGET=3000 HEADING_LEVEL=4
check_md "a 3,000 byte budget" "${WORK}/small/terraform-report-fixture-plan.md" 3000
assert_contains "a child report is one heading level down" "$(cat "${WORK}/small/terraform-report-fixture-plan.md")" '#### terraform plan: `fixture`'

# A failure keeps its diagnosis however large the output is, and the failed resource is listed first.
{
  i=1
  while [ "${i}" -le 3000 ]; do
    printf 'aws_instance.web[%s]: Creation complete after 1s [id=i-%s]\n' "${i}" "${i}"
    i=$((i + 1))
  done
  echo "aws_instance.late: Creating..."
  echo "╷"
  echo "│ Error: creating EC2 Instance: InsufficientInstanceCapacity"
  echo "│ "
  echo "│   with aws_instance.late,"
  echo "│   on main.tf line 9, in resource \"aws_instance\" \"late\":"
  echo "│ "
  echo "│ api error InsufficientInstanceCapacity: no capacity"
  echo "╵"
} >"${WORK}/bigfail.log"
render bigfail apply "${WORK}/bigfail.log" failure 1 GITHUB_RUN_ID=8 GITHUB_REPOSITORY=org/repo
for copy in terraform-report-fixture-apply terraform-report-fixture-apply-comment; do
  check_md "a failed apply of 3000 resources (${copy##*apply})" "${WORK}/bigfail/${copy}.md" "$([ "${copy}" = terraform-report-fixture-apply ] && echo 400000 || echo 60000)"
  assert_contains "the error survives the cut (${copy##*apply})" "$(cat "${WORK}/bigfail/${copy}.md")" "api error InsufficientInstanceCapacity: no capacity"
  assert_contains "the failed resource is listed (${copy##*apply})" "$(cat "${WORK}/bigfail/${copy}.md")" "-aws_instance.late FAILED: creating EC2 Instance: InsufficientInstanceCapacity"
  assert_contains "the verdict counts them (${copy##*apply})" "$(cat "${WORK}/bigfail/${copy}.md")" "3000 changes completed, 1 failed."
done
assert_contains "the comment says it shows a part of the changes, failures first" "$(cat "${WORK}/bigfail/terraform-report-fixture-apply-comment.md")" "Failures and destructive changes come first."
assert_eq "a failure first: the failed row is the first row of the comment" "-aws_instance.late FAILED: creating EC2 Instance: InsufficientInstanceCapacity" \
  "$(sed -n '/<summary>Changes/,/<\/details>/p' "${WORK}/bigfail/terraform-report-fixture-apply-comment.md" | sed -n '/^```diff/{n;p;}')"

# --- text that could break the Markdown -------------------------------------------------------------------------------------------

# Pipes, backticks, angle brackets and newlines in addresses and messages, a fence in the output, multibyte text and very long lines.
{
  echo "Terraform will perform the following actions:"
  echo
  echo '  # aws_s3_bucket.a["x|y```z"] will be created'
  echo '  + resource "aws_s3_bucket" "a" {'
  echo '      + note = "```" '
  echo '    }'
  echo
  printf '  # aws_s3_bucket.long_%s will be created\n' "$(awk 'BEGIN { for (i = 0; i < 20000; i++) printf "é" }')"
  echo '  + resource "aws_s3_bucket" "long" {'
  echo '    }'
  echo
  echo "Plan: 2 to add, 0 to change, 0 to destroy."
} >"${WORK}/hostile.log"
render hostile plan "${WORK}/hostile.log" success 2
hostile="$(cat "${WORK}/hostile/terraform-report-fixture-plan.md")"
check_md "hostile text: summary" "${WORK}/hostile/terraform-report-fixture-plan.md" 400000
check_md "hostile text: comment" "${WORK}/hostile/terraform-report-fixture-plan-comment.md" 60000
assert_contains "hostile text: the changes fold is fenced with more backticks than the text holds" "${hostile}" '````diff'
assert_contains "hostile text: the address is shown as it is" "${hostile}" '+aws_s3_bucket.a["x|y```z"] will be created'

{
  echo "╷"
  echo '│ Error: bad `value` | <b>x</b> & more'
  echo "│ "
  echo '│ line one with a ``` fence'
  echo '│ line two | with a pipe'
  echo "╵"
} >"${WORK}/hostile-error.log"
render hostileerr plan "${WORK}/hostile-error.log" failure 1
hostile_md="$(cat "${WORK}/hostileerr/terraform-report-fixture-plan.md")"
assert_contains "hostile error: the verdict escapes the title" "${hostile_md}" 'Failed: plan failed (exit code 1): bad \`value\` \| \<b\>x\</b\> \& more.'
assert_contains "hostile error: the message is in a longer fence" "${hostile_md}" '````text'
check_md "hostile error" "${WORK}/hostileerr/terraform-report-fixture-plan.md" 400000

# One error message of 100,000 bytes (a single line) and many errors: whole errors, counted, and the first one cut when it alone is too big.
{
  echo "╷"
  printf '│ Error: %s\n' "$(awk 'BEGIN { for (i = 0; i < 100000; i++) printf "x" }')"
  echo "╵"
} >"${WORK}/longerror.log"
render longerror plan "${WORK}/longerror.log" failure 1
check_md "one very long error: comment" "${WORK}/longerror/terraform-report-fixture-plan-comment.md" 60000
check_md "one very long error: summary" "${WORK}/longerror/terraform-report-fixture-plan.md" 400000
assert_contains "one very long error: the verdict is short" "$(head -5 "${WORK}/longerror/terraform-report-fixture-plan-comment.md" | tr -d '\n' | cut -c1-400)" "Failed: plan failed (exit code 1)"
{
  i=1
  while [ "${i}" -le 300 ]; do
    printf '╷\n│ Error: error number %s\n│ \n│ %s\n╵\n' "${i}" "$(awk 'BEGIN { for (i = 0; i < 400; i++) printf "m" }')"
    i=$((i + 1))
  done
} >"${WORK}/manyerrors.log"
render manyerrors plan "${WORK}/manyerrors.log" failure 1
check_md "300 errors: comment" "${WORK}/manyerrors/terraform-report-fixture-plan-comment.md" 60000
check_md "300 errors: summary" "${WORK}/manyerrors/terraform-report-fixture-plan.md" 400000
assert_contains "300 errors: counted" "$(cat "${WORK}/manyerrors/terraform-report-fixture-plan-comment.md")" "<summary>Errors (300)</summary>"
shown_errors="$(sed -n 's/^Showing \([0-9]*\) of 300 errors\..*/\1/p' "${WORK}/manyerrors/terraform-report-fixture-plan-comment.md")"
assert_eq "300 errors: the comment's count is the number of errors it holds" "${shown_errors}" "$(grep -c '^Error: error number' "${WORK}/manyerrors/terraform-report-fixture-plan-comment.md")"
assert_not_contains "300 errors: the summary shows all of them" "$(cat "${WORK}/manyerrors/terraform-report-fixture-plan.md")" "Showing"

# Colour codes, control characters and runner grouping lines never reach the report.
printf 'Terraform will perform the following actions:\n::group::init\n\033[1mbold\033[0m \001ctl\n::endgroup::\n::stop-commands::abc\n\n  # aws_s3_bucket.a will be created\n  + resource "aws_s3_bucket" "a" {\n    }\n\nPlan: 1 to add, 0 to change, 0 to destroy.\n' >"${WORK}/dirty.log"
render dirty plan "${WORK}/dirty.log" success 2
dirty="$(cat "${WORK}/dirty/terraform-report-fixture-plan.md")"
assert_not_contains "no ::group:: line in the report" "${dirty}" "::group::"
assert_not_contains "no ::endgroup:: line in the report" "${dirty}" "::endgroup::"
assert_not_contains "no ::stop-commands:: line in the report" "${dirty}" "::stop-commands::"
assert_not_contains "no escape character in the report" "${dirty}" $'\033'
assert_contains "the text of a coloured line stays" "${dirty}" "bold"

# --- secrets never reach any destination -------------------------------------------------------------------------------------------

# The log, the command, the environment name, an extra section and a refusal's reason: the summary, the comment, the note and the outputs.
printf '### Extra\n\nthe token is hunter2-secret-token here\n' >"${WORK}/secret-extra.md"
printf 'Terraform will perform the following actions:\n  # aws_s3_bucket.a will be created\n  + note = "hunter2-secret-token"\n\nPlan: 1 to add, 0 to change, 0 to destroy.\n' >"${WORK}/secret.log"
render secretplan plan "${WORK}/secret.log" success 2 TERRAFORM_REDACT_ENV="SECRET_ONE" SECRET_ONE=hunter2-secret-token \
  TF_COMMAND="terraform plan -var token=hunter2-secret-token" EXTRA_MARKDOWN_PATH="${WORK}/secret-extra.md" \
  GITHUB_EVENT_NAME=pull_request GITHUB_RUN_ID=9 GITHUB_REPOSITORY=org/repo GITHUB_SHA=abcdef012345
printf 'The saved plan was not applied.\nthe key hunter2-secret-token was rejected\n' >"${WORK}/secret-refusal.log"
render secretrefusal apply "${WORK}/secret-refusal.log" failure 1 REFUSED=true TERRAFORM_REDACT_ENV="SECRET_ONE" SECRET_ONE=hunter2-secret-token \
  TF_COMMAND="terraform apply hunter2-secret-token"
printf 'Terraform will perform the following actions:\n╷\n│ Error: failed with hunter2-secret-token\n╵\n' >"${WORK}/secret-error.log"
render secreterror plan "${WORK}/secret-error.log" failure 1 TERRAFORM_REDACT_ENV="SECRET_ONE" SECRET_ONE=hunter2-secret-token
for c in secretplan secretrefusal secreterror; do
  leaked=""
  # shellcheck disable=SC2043 # the list is the point
  if grep -rl 'hunter2-secret-token' "${WORK}/${c}" >/dev/null 2>&1; then leaked="$(grep -rl 'hunter2-secret-token' "${WORK}/${c}" | tr '\n' ' ')"; fi
  assert_eq "${c}: the secret is in no file or output" "" "${leaked}"
done
assert_contains "the redacted command is shown" "$(cat "${WORK}/secretplan/terraform-report-fixture-plan.md")" "terraform plan -var token=***"
assert_contains "the redacted extra section is kept" "$(cat "${WORK}/secretplan/terraform-report-fixture-plan.md")" "the token is *** here"

# Summary and comment tell the same facts: for a failure, a refusal and a plan with a warning.
for pair in "applyfail:apply" "refused:apply" "kinds:plan" "mismatch:plan" "hostileerr:plan"; do
  case_name="${pair%%:*}"
  phase="${pair##*:}"
  assert_eq "${case_name}: the verdict and notices are the same in the summary and the comment" \
    "$(sed '/^<details/,$d' "${WORK}/${case_name}/terraform-report-fixture-${phase}.md")" \
    "$(sed '/^<details/,$d' "${WORK}/${case_name}/terraform-report-fixture-${phase}-comment.md")"
done

# The footer is only on the comment.
render footer apply "${logs}/apply-ok.log" success 0 GITHUB_EVENT_NAME=push GITHUB_SHA=0123456789abcdef GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=org/repo GITHUB_RUN_ID=45
assert_not_contains "the job summary has no commit and run footer" "$(cat "${WORK}/footer/terraform-report-fixture-apply.md")" "<sub>"
assert_not_contains "nor does what is appended to the job summary" "$(cat "${WORK}/footer/summary.md")" "<sub>"
assert_contains "the comment has it" "$(cat "${WORK}/footer/terraform-report-fixture-apply-comment.md")" "<sub>Commit 01234567"

# Thousands of distinct bare error lines (no Terraform frame): the report is still written, with the first lines only.
for i in $(seq 1 3000); do echo "ERRO[0000] distinct failure number ${i}"; done >"${WORK}/many-bare.log"
render manybare plan "${WORK}/many-bare.log" failure 1
assert_contains "many bare error lines: the report is written" "$(cat "${WORK}/manybare/terraform-report-fixture-plan.md")" "distinct failure number 1"

# Misuse.
if render bad plan2 "${logs}/plan-create.log" success 2 2>/dev/null; then fail "unknown phase is rejected"; else pass "unknown phase is rejected"; fi

finish
