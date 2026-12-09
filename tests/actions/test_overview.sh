#!/usr/bin/env bash
# terraform-overview: overview.sh over the status records that the plans of a run upload.
# shellcheck disable=SC2016 # the backticks in the expected text are Markdown, not commands
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-overview/overview.sh"
WORK="$(new_tmp)"

record() { # <case> <unit name as the artifact has it> <status> [summary] [mocks]: what plan.sh leaves and the action downloads
  mkdir -p "${WORK}/$1/status/tfstatus-$2"
  jq -n --arg status "$3" --arg summary "${4:-}" --argjson mocks "${5:-false}" '{name: "x", status: $status, summary: $summary, mocks: $mocks}' \
    >"${WORK}/$1/status/tfstatus-$2/status.json"
}
overview() { # <case> [env...]: output in $WORK/<case>/out, console in $WORK/<case>/console, job summary in $WORK/<case>/summary
  local name="$1"
  shift
  mkdir -p "${WORK}/${name}/status"
  : >"${WORK}/${name}/out"
  : >"${WORK}/${name}/summary"
  env STATUS_DIR="${WORK}/${name}/status" REPORT_DIR="${WORK}/${name}/report" GITHUB_OUTPUT="${WORK}/${name}/out" \
    GITHUB_STEP_SUMMARY="${WORK}/${name}/summary" "$@" "${script}" >"${WORK}/${name}/console" 2>&1
}
comment_of() { cat "${WORK}/$1/report/terraform-overview-comment.md"; }
# The Markdown of a report is well formed: every fold closes, and a table is not cut or run into by a plain line.
assert_wellformed() { # <name> <file>
  local opened closed bad
  opened="$(grep -c '^<details' "$2" || true)"
  closed="$(grep -c '^</details>' "$2" || true)"
  assert_eq "$1: every fold is closed" "${opened}" "${closed}"
  bad="$(awk '
    { if (substr($0, 1, 1) == "|") { if (NR > 1 && prev != "" && substr(prev, 1, 1) != "|") print NR ": row after text" }
      else if (prev != "" && substr(prev, 1, 1) == "|" && $0 != "") print NR ": text after row"
      prev = $0 }' "$2")"
  assert_eq "$1: a table is only rows" "" "${bad}"
  assert_eq "$1: no code fence is left open" "0" "$(($(grep -c '^```' "$2" || true) % 2))"
}
bytes_of() { wc -c <"$1" | tr -d ' '; }

units='[{"name":"dev-a","dir":"a","apply_environment":"apply-dev"},{"name":"dev-b","dir":"b","apply_environment":"apply-dev"},{"name":"prod/c","dir":"c","apply_environment":"apply-prod"}]'

# --- a deploy: only the units with changes are applied -------------------------------------------------------------
record some dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
record some dev-b no-changes "No changes. Your infrastructure matches the configuration."
record some prod_c changes "Plan: 0 to add, 2 to change, 1 to destroy."
record some other changes "Plan: 9 to add, 0 to change, 0 to destroy."
overview some UNITS="${units}" DEPLOY=true PLAN_RESULT=success
assert_eq "deploy: only the units with changes are kept, with their fields" 'units=[{"name":"dev-a","dir":"a","apply_environment":"apply-dev"},{"name":"prod/c","dir":"c","apply_environment":"apply-prod"}]' "$(output_value "${WORK}/some/out" units | sed 's/^/units=/')"
assert_eq "deploy: nothing deferred" "0" "$(output_value "${WORK}/some/out" deferred)"
summary="$(cat "${WORK}/some/summary")"
assert_contains "overview: the heading counts the units" "${summary}" "### plan: 3 units"
assert_contains "overview: the verdict is a plain Passed: line" "${summary}" "Passed: all 3 plans succeeded. 2 units to apply, each after the approval of its environment."
assert_not_contains "overview: no bold verdict" "${summary}" "**Passed"
assert_contains "overview: and how many need no approval" "${summary}" "The 1 unit without changes needs no approval."
assert_contains "overview: a unit with changes has its status, plan counts and environment" "${summary}" '| `dev-a` | Changes | +1 ~0 -0 | `apply-dev` |'
assert_contains "overview: the record is found by the name the plan derives" "${summary}" '| `prod/c` | Destroys | +0 ~2 **-1** | `apply-prod` |'
assert_contains "overview: the table says what the counts are" "${summary}" '| Unit | Status | Plan (+add ~change -destroy) | Approval |'
assert_contains "overview: units without changes are a collapsed list" "${summary}" "<details><summary>1 unit without changes</summary>"
assert_not_contains "overview: a unit without changes is not in the table" "${summary}" '| `dev-b`'
assert_not_contains "overview: a record of something else is ignored" "${summary}" "9 to add"
assert_contains "overview: a destructive plan has one warning, with the unit" "${summary}" $'> [!WARNING]\n> 1 unit destroys or replaces resources: `prod/c`.'
assert_contains "overview: a destructive row comes before the others" "${summary}" $'| --- | --- | --- | --- |\n| `prod/c` | Destroys'
assert_wellformed "overview" "${WORK}/some/summary"
comment="$(output_value "${WORK}/some/out" comment-path)"
assert_eq "comment: starts with the marker that finds it again" "<!-- terraform-report:overview:workflow -->" "$(head -1 "${comment}")"
assert_eq "comment: the action is given the same marker" "<!-- terraform-report:overview:workflow -->" "$(output_value "${WORK}/some/out" marker)"
assert_eq "comment and summary: the same report" "$(cat "${WORK}/some/summary")" "$(tail -n +2 "${comment}")"
assert_not_contains "comment: no footer without a run" "$(cat "${comment}")" "<sub>"
# Two workflows on one pull request must not update each other's comment: the marker names the calling workflow.
mkdir -p "${WORK}/named"
cp -R "${WORK}/some/status" "${WORK}/named/status"
overview named UNITS="${units}" PLAN_RESULT=success GITHUB_WORKFLOW="Terraform (acme) --> x"
assert_eq "comment: the marker names the calling workflow, made safe for an HTML comment" "<!-- terraform-report:overview:Terraform__acme__--__x -->" "$(output_value "${WORK}/named/out" marker)"
assert_contains "comment: the same overview" "$(comment_of named)" "2 units with changes, 1 without."
# The footer (commit and run link) is on the comment only.
mkdir -p "${WORK}/footer"
cp -R "${WORK}/some/status" "${WORK}/footer/status"
overview footer UNITS="${units}" PLAN_RESULT=success GITHUB_RUN_ID=77 GITHUB_SHA=0123456789abcdef GITHUB_REPOSITORY=o/r
assert_contains "comment: footer with the commit and the run link" "$(comment_of footer)" "<sub>Commit 01234567 · [workflow run](https://github.com/o/r/actions/runs/77)"
assert_not_contains "summary: no footer" "$(cat "${WORK}/footer/summary")" "<sub>"
assert_eq "summary and comment: the same report around the footer" "$(cat "${WORK}/footer/summary")" "$(comment_of footer | tail -n +2 | sed '/^<sub>/,$d' | sed '$d')"

# --- a pull request: an overview, nothing to apply ---------------------------------------------------------------
record pr dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
record pr dev-b no-changes "No changes."
record pr prod_c changes "Plan: 1 to add, 0 to change, 0 to destroy." true
overview pr UNITS="${units}" PLAN_RESULT=success
assert_eq "pull request: nothing to apply" "[]" "$(output_value "${WORK}/pr/out" units)"
assert_contains "pull request: the verdict counts" "$(cat "${WORK}/pr/summary")" "Passed: all 3 plans succeeded. 2 units with changes, 1 without."
assert_contains "pull request: says that nothing is applied, so no approval" "$(cat "${WORK}/pr/summary")" "Plans only: nothing is applied and no approval is asked."
assert_not_contains "pull request: no approval column" "$(cat "${WORK}/pr/summary")" "| Approval"
assert_contains "pull request: a plan with mock outputs is marked" "$(cat "${WORK}/pr/summary")" "| Changes | +1 ~0 -0 Uses mock outputs. |"
assert_contains "pull request: and explained" "$(cat "${WORK}/pr/summary")" "1 unit plans with mock outputs"
assert_not_contains "pull request: no warning without a destructive change" "$(cat "${WORK}/pr/summary")" "[!WARNING]"

# --- one failed plan: nothing is applied, and the table shows which --------------------------------------------------
record failed dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
record failed dev-b failed "The plan failed (exit code 1)."
record failed prod_c changes "Plan: 1 to add, 0 to change, 0 to destroy."
overview failed UNITS="${units}" DEPLOY=true PLAN_RESULT=failure
assert_eq "a failed plan: nothing is applied, whatever the records say" "[]" "$(output_value "${WORK}/failed/out" units)"
assert_contains "a failed plan: the verdict" "$(cat "${WORK}/failed/summary")" "Failed: the plan of 1 unit failed, so nothing is applied."
assert_contains "a failed plan: the unit is in the table, first, and asks no approval" "$(cat "${WORK}/failed/summary")" $'| --- | --- | --- | --- |\n| `dev-b` | Failed | The plan failed (exit code 1). | Not required |'
assert_contains "a failed plan: a unit with changes is not approved either" "$(cat "${WORK}/failed/summary")" '| `dev-a` | Changes | +1 ~0 -0 | Not required |'

record policy dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
record policy dev-b policy-failed "Policy failed."
record policy prod_c failed "Could not read the plan."
mkdir -p "${WORK}/bin"
cat >"${WORK}/bin/gh" <<'GH'
#!/usr/bin/env bash
[ "$*" = "api --paginate --slurp -X GET repos/o/r/actions/runs/77/jobs -f filter=latest -F per_page=100" ] || exit 1
cat <<'JSON'
[{"jobs":[{"id":101,"name":"Units / dev-b / plan (dev-b)"},{"id":300,"name":"Units / dev-a / plan (dev-a)"}]},
 {"jobs":[{"id":301,"name":"Other / plan (dev-a)"},{"id":102,"name":"plan (prod/c)"}]}]
JSON
GH
chmod +x "${WORK}/bin/gh"
overview policy UNITS="${units}" DEPLOY=true PLAN_RESULT=failure GITHUB_RUN_ID=77 GITHUB_REPOSITORY=o/r \
  GH_TOKEN=fixture PATH="${WORK}/bin:${PATH}"
assert_eq "a failed policy blocks the whole deploy" "[]" "$(output_value "${WORK}/policy/out" units)"
assert_contains "policy: the verdict gives the reason" "$(cat "${WORK}/policy/summary")" "Failed: policy rejected the plan for 1 unit."
assert_contains "policy: the affected row links to its specific plan job" "$(cat "${WORK}/policy/summary")" '| `dev-b` | Policy failed | Policy failed. · [Plan job](https://github.com/o/r/actions/runs/77/job/101) | Not required |'
assert_contains "policy: the comment links to a job from the second page" "$(comment_of policy)" '[Plan job](https://github.com/o/r/actions/runs/77/job/102)'
assert_not_contains "ambiguous names omit job links" "$(cat "${WORK}/policy/summary")" '/job/300'
if overview policy UNITS="${units}" DEPLOY=true PLAN_RESULT=success; then fail "a failed status contradicts aggregate success"; else pass "a failed status contradicts aggregate success"; fi
assert_eq "contradictory records block the deploy" "[]" "$(output_value "${WORK}/policy/out" units)"
assert_contains "without the Jobs API, the unit verdict is still shown" "$(cat "${WORK}/policy/summary")" '| `dev-b` | Policy failed | Policy failed. |'

overview cancelled UNITS="${units}" DEPLOY=true PLAN_RESULT=cancelled
assert_eq "cancelled plans: nothing is applied" "[]" "$(output_value "${WORK}/cancelled/out" units)"
assert_contains "cancelled plans: the verdict says cancelled, not failed" "$(cat "${WORK}/cancelled/summary")" "Failed: the plan jobs were cancelled, so nothing is applied."
assert_contains "cancelled plans: units without a record are cancelled, not failed" "$(cat "${WORK}/cancelled/summary")" '| `dev-a` | Cancelled | The plan job was cancelled. | Not required |'
assert_not_contains "cancelled plans: no unit is called failed" "$(cat "${WORK}/cancelled/summary")" "| Failed |"
# One unit planned, one failed, the rest were cancelled: each says what it is.
record mixed dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
record mixed dev-b failed "The plan failed (exit code 1)."
overview mixed UNITS="${units}" DEPLOY=true PLAN_RESULT=cancelled
assert_contains "cancelled and failed plans: the failed one is named" "$(cat "${WORK}/mixed/summary")" '| `dev-b` | Failed |'
assert_contains "cancelled and failed plans: the cancelled one is named" "$(cat "${WORK}/mixed/summary")" '| `prod/c` | Cancelled |'
assert_contains "cancelled and failed plans: the failed plan is counted" "$(cat "${WORK}/mixed/summary")" "1 unit reported a failed plan before that."
overview skippedplan UNITS="${units}" PLAN_RESULT=skipped
assert_contains "a skipped plan job: not called cancelled or failed for a reason it does not have" "$(cat "${WORK}/skippedplan/summary")" "Failed: the plan jobs ended as skipped."
assert_contains "a skipped plan job: the units have no record" "$(cat "${WORK}/skippedplan/summary")" '| `dev-a` | No record | The plan job did not finish. |'

# --- deferred: not applied, counted for the gate -------------------------------------------------------------------
record deferred dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
record deferred dev-b deferred "Plan: 1 to add, 0 to change, 0 to destroy." true
record deferred prod_c no-changes "No changes."
overview deferred UNITS="${units}" DEPLOY=true PLAN_RESULT=success
assert_eq "deferred: the unit is not applied" '[{"name":"dev-a","dir":"a","apply_environment":"apply-dev"}]' "$(output_value "${WORK}/deferred/out" units)"
assert_eq "deferred: counted, so the gate fails" "1" "$(output_value "${WORK}/deferred/out" deferred)"
assert_contains "deferred: the verdict says the run ends as failed" "$(cat "${WORK}/deferred/summary")" "Failed: 1 unit deferred, so this run ends as failed. 1 unit with changes is still applied"
assert_contains "deferred: the overview says what to do" "$(cat "${WORK}/deferred/summary")" 'choose "Re-run all jobs"'
assert_contains "deferred: the unit is in the table, not approved" "$(cat "${WORK}/deferred/summary")" '| `dev-b` | Deferred | +1 ~0 -0 Mock outputs, not saved. | Not required |'
assert_contains "deferred: a unit that applies still shows its environment" "$(cat "${WORK}/deferred/summary")" '| `dev-a` | Changes | +1 ~0 -0 | `apply-dev` |'

# --- a re-run replaces the record: the latest attempt decides ---------------------------------------------------------
# Attempt 1 saved a plan for dev-a; the re-run found no changes and replaced the record. The old plan artifact is still
# there, and it is not applied.
one='[{"name":"dev-a"}]'
record rerun dev-a no-changes "No changes."
overview rerun UNITS="${one}" DEPLOY=true PLAN_RESULT=success
assert_eq "re-run without changes: nothing to apply" "[]" "$(output_value "${WORK}/rerun/out" units)"
assert_contains "re-run without changes: says so" "$(cat "${WORK}/rerun/summary")" "Passed: the plan succeeded and no unit has changes. Nothing to apply."
assert_not_contains "re-run without changes: nothing is listed to approve" "$(cat "${WORK}/rerun/summary")" "| Approval"

# --- fail closed --------------------------------------------------------------------------------------------------------
# Every plan passed, yet a unit has no record: nothing is applied.
record norecord dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
record norecord dev-b changes "Plan: 1 to add, 0 to change, 0 to destroy."
if overview norecord UNITS="${units}" DEPLOY=true PLAN_RESULT=success; then fail "a deploy with a unit without a record fails"; else pass "a deploy with a unit without a record fails"; fi
assert_eq "no record: nothing is applied" "[]" "$(output_value "${WORK}/norecord/out" units)"
assert_eq "no record: no group is applied" "[]" "$(output_value "${WORK}/norecord/out" groups)"
assert_contains "no record: names the unit" "$(cat "${WORK}/norecord/console")" "have no status record although the plan jobs passed: prod/c"
assert_contains "no record: the verdict" "$(cat "${WORK}/norecord/summary")" "Failed: 1 unit left no record of the plan, so nothing is applied. Start a new run."
assert_contains "no record: the unit is a missing record, not a failed plan" "$(cat "${WORK}/norecord/summary")" '| `prod/c` | No record | The plan job did not finish. | Not required |'
assert_contains "no record: the other units are not approved either" "$(cat "${WORK}/norecord/summary")" '| `dev-a` | Changes | +1 ~0 -0 | Not required |'
# On a pull request too, a missing record is a failure, not a count of zero.
record prnorecord dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
if overview prnorecord UNITS="${units}" PLAN_RESULT=success; then fail "a pull request with a unit without a record fails"; else pass "a pull request with a unit without a record fails"; fi
assert_contains "pull request without a record: the verdict" "$(cat "${WORK}/prnorecord/summary")" "Failed: 2 units left no record of the plan. Start a new run."
# A pull request without changes.
record prsame dev-a no-changes "No changes."
overview prsame UNITS="${one}" PLAN_RESULT=success
assert_contains "pull request without changes: the verdict" "$(cat "${WORK}/prsame/summary")" "Passed: the plan succeeded and no unit has changes."
# A record that is not one of ours counts as none.
record garbage dev-a applied "x"
mkdir -p "${WORK}/garbage2/status/tfstatus-dev-a"
echo "not json" >"${WORK}/garbage2/status/tfstatus-dev-a/status.json"
for c in garbage garbage2; do
  if overview "${c}" UNITS="${one}" DEPLOY=true PLAN_RESULT=success; then fail "${c}: an unknown record is not a plan to apply"; else pass "${c}: an unknown record is not a plan to apply"; fi
  assert_eq "${c}: nothing is applied" "[]" "$(output_value "${WORK}/${c}/out" units)"
done
# A name that is a prefix of another is not a match.
record prefix dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
if overview prefix UNITS='[{"name":"dev"}]' DEPLOY=true PLAN_RESULT=success; then fail "a longer record name does not match a shorter unit name"; else pass "a longer record name does not match a shorter unit name"; fi
# A unit that is to be applied but names no environment: shown as missing configuration, never blank, never none.
record noenv dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
record noenv dev-b changes "Plan: 1 to add, 0 to change, 0 to destroy."
overview noenv UNITS='[{"name":"dev-a"},{"name":"dev-b","apply_environment":"apply-dev"}]' DEPLOY=true PLAN_RESULT=success
assert_contains "no environment: Missing configuration" "$(cat "${WORK}/noenv/summary")" '| `dev-a` | Changes | +1 ~0 -0 | Missing configuration |'
assert_contains "no environment: another unit keeps its own" "$(cat "${WORK}/noenv/summary")" '| `dev-b` | Changes | +1 ~0 -0 | `apply-dev` |'
assert_contains "no environment: says that the apply is refused" "$(cat "${WORK}/noenv/summary")" "A unit with changes has no apply_environment: its apply is refused"
assert_not_contains "no environment: no blank approval cell" "$(cat "${WORK}/noenv/summary")" '| |'
assert_not_contains "no environment: never 'none'" "$(cat "${WORK}/noenv/summary")" "| none |"

# A unit the run leaves out on purpose is named with its reason, needs no record, and is never applied.
record notplanned dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
overview notplanned UNITS="${one}" PLAN_RESULT=success NOT_PLANNED='[{"name":"held","reason":"It plans on `main` after the merge."}]'
assert_contains "not planned: named with its reason" "$(cat "${WORK}/notplanned/summary")" 'Not planned in this run: `held`. It plans on `main` after the merge.'
assert_contains "not planned: in the comment too" "$(comment_of notplanned)" 'Not planned in this run: `held`.'
assert_contains "not planned: not counted" "$(cat "${WORK}/notplanned/summary")" "### plan: 1 unit"
assert_not_contains "not planned: no row of its own" "$(cat "${WORK}/notplanned/summary")" '| `held`'
assert_wellformed "not planned" "${WORK}/notplanned/summary"
record notplanneddefault dev-a no-changes "No changes."
overview notplanneddefault UNITS="${one}" PLAN_RESULT=success
assert_not_contains "not planned: nothing without the input" "$(cat "${WORK}/notplanneddefault/summary")" "Not planned in this run"
record notplannedbad dev-a no-changes "No changes."
if overview notplannedbad UNITS="${one}" PLAN_RESULT=success NOT_PLANNED='[{"name":"held"}]'; then
  fail "not planned: an entry without a reason is refused"
else
  pass "not planned: an entry without a reason is refused"
fi

# --- the rest -----------------------------------------------------------------------------------------------------------
overview empty UNITS='[]' DEPLOY=true PLAN_RESULT=skipped
assert_eq "no units: an empty list" "[]" "$(output_value "${WORK}/empty/out" units)"
assert_contains "no units: a plain Skipped: with the reason, not failed" "$(cat "${WORK}/empty/summary")" "Skipped: no units in this run, so nothing was planned."
assert_not_contains "no units: not a warning" "$(cat "${WORK}/empty/summary")" "[!WARNING]"
record destroy dev-a changes "Plan: 0 to add, 0 to change, 3 to destroy."
overview destroy UNITS="${one}" DEPLOY=true DESTROY=true PLAN_RESULT=success
assert_contains "destroy plans: the heading says destroy" "$(cat "${WORK}/destroy/summary")" "### destroy: 1 unit"
assert_contains "destroy plans: the row is marked" "$(cat "${WORK}/destroy/summary")" '| `dev-a` | Destroys | +0 ~0 **-3** | Missing configuration |'
# Imports and forgets are counted, a replacement shows as a destroy.
record counts dev-a changes "Plan: 2 to import, 1 to add, 1 to change, 1 to destroy."
record counts dev-b changes "Plan: 0 to add, 0 to change, 0 to destroy, 1 to forget."
overview counts UNITS='[{"name":"dev-a"},{"name":"dev-b"}]' PLAN_RESULT=success
assert_contains "plan counts: imports" "$(cat "${WORK}/counts/summary")" '| `dev-a` | Destroys | +1 ~1 **-1** import 2 |'
assert_contains "plan counts: forgets" "$(cat "${WORK}/counts/summary")" '| `dev-b` | Changes | +0 ~0 -0 forget 1 |'
# A plan line that is not Terraform's (changes to outputs only) is shown as written.
record other dev-a changes "The plan has changes."
overview other UNITS="${one}" PLAN_RESULT=success
assert_contains "no counts to read: the text is shown" "$(cat "${WORK}/other/summary")" '| `dev-a` | Changes | The plan has changes. |'
# Text from a record cannot break the table or the fold.
record pipe dev-a changes $'The plan | has `changes`\nand a **second** line <b>'
overview pipe UNITS="${one}" PLAN_RESULT=success
assert_contains "a | and a backtick in a summary do not break the table" "$(cat "${WORK}/pipe/summary")" 'The plan \| has \`changes\` and a \*\*second\*\* line \<b\>'
assert_wellformed "pipe" "${WORK}/pipe/summary"
record failtext dev-a failed $'The plan failed (exit code 1). | `x`\n</details>'
overview failtext UNITS="${one}" PLAN_RESULT=failure
assert_wellformed "failed text" "${WORK}/failtext/summary"
assert_not_contains "failed text: a closing tag in a summary does not close the report's fold" "$(cat "${WORK}/failtext/summary")" '</details>'

for bad in 'not json' '{"name":"x"}' '[{"dir":"a"}]' '["dev-a"]' '[{"name":""}]'; do
  if overview bad UNITS="${bad}" PLAN_RESULT=success; then fail "refuses units ${bad}"; else pass "refuses units ${bad}"; fi
  assert_contains "refuses units ${bad}: says what a list is" "$(cat "${WORK}/bad/console")" "units must be a JSON array of objects that each have a name"
done
# The result of the plans is never assumed: without it nothing can be known to have passed.
record noresult dev-a changes "Plan: 1 to add, 0 to change, 0 to destroy."
if overview noresult UNITS="${one}" DEPLOY=true; then fail "a missing plan result is refused"; else pass "a missing plan result is refused"; fi
assert_eq "missing plan result: nothing is handed to the apply" "" "$(output_value "${WORK}/noresult/out" units)"

# --- apply groups: their units leave the matrix and apply in order, one job per group -------------------------------
gunits='[{"name":"solo","apply_environment":"e"},{"name":"g-c","apply_group":"g","apply_order":3,"apply_environment":"apply-g"},{"name":"g-a","apply_group":"g","apply_order":1,"apply_environment":"apply-g"},{"name":"g-b1","apply_group":"g","apply_environment":"apply-g"},{"name":"g-b2","apply_group":"g","apply_environment":"apply-g"},{"name":"g-skip","apply_group":"g","apply_order":2,"apply_environment":"apply-g"},{"name":"h-x","apply_group":"h","apply_environment":"apply-h"}]'
for u in solo g-c g-a g-b1 g-b2 h-x; do record groups "${u}" changes "Plan: 1 to add, 0 to change, 0 to destroy."; done
record groups g-skip no-changes "No changes."
overview groups UNITS="${gunits}" DEPLOY=true PLAN_RESULT=success
assert_eq "groups: the ungrouped units stay in units" '["solo"]' "$(output_value "${WORK}/groups/out" units | jq -c '[.[].name]')"
assert_eq "groups: one entry per group, units by apply_order then list order, a unit without changes left out" \
  'g:g-b1,g-b2,g-a,g-c h:h-x' "$(output_value "${WORK}/groups/out" groups | jq -r '[.[] | "\(.name):\([.units[].name] | join(","))"] | join(" ")')"
assert_eq "groups: a unit keeps its fields" '1' "$(output_value "${WORK}/groups/out" groups | jq '.[0].units[2].apply_order')"
gsummary="$(cat "${WORK}/groups/summary")"
assert_contains "groups: the order is labelled as planned, not as applied" "${gsummary}" "Planned apply order, within each group."
assert_not_contains "groups: nothing says it was applied" "${gsummary}" "Applied in order"
assert_contains "groups: groups and ungrouped units run at the same time" "${gsummary}" "Groups and ungrouped units run at the same time, so there is no order between them."
assert_contains "groups: the order of a group" "${gsummary}" '- `g`: `g-b1` → `g-b2` → `g-a` → `g-c`'
assert_contains "groups: the order of the other group" "${gsummary}" '- `h`: `h-x`'
assert_contains "groups: a group has a column" "${gsummary}" '| Unit | Status | Plan (+add ~change -destroy) | Group | Approval |'
assert_contains "groups: a member shows its group and the group's environment" "${gsummary}" '| `g-a` | Changes | +1 ~0 -0 | `g` | `apply-g` |'
assert_contains "groups: a unit outside a group shows its own environment and no group" "${gsummary}" '| `solo` | Changes | +1 ~0 -0 |  | `e` |'
assert_contains "groups: the comment has the order too" "$(comment_of groups)" '- `g`: `g-b1` → `g-b2` → `g-a` → `g-c`'
assert_eq "groups: summary and comment say the same" "${gsummary}" "$(comment_of groups | tail -n +2)"
assert_wellformed "groups" "${WORK}/groups/summary"
# The group job waits on the environment of its first unit: that is the one shown for every member.
mixedenv='[{"name":"g-a","apply_group":"g","apply_order":1,"apply_environment":"first"},{"name":"g-b","apply_group":"g","apply_order":2,"apply_environment":"second"}]'
for u in g-a g-b; do record mixedenv "${u}" changes "Plan: 1 to add, 0 to change, 0 to destroy."; done
overview mixedenv UNITS="${mixedenv}" DEPLOY=true PLAN_RESULT=success
assert_contains "groups: a member shows the environment its group job waits on" "$(cat "${WORK}/mixedenv/summary")" '| `g-b` | Changes | +1 ~0 -0 | `g` | `first` |'
mkdir -p "${WORK}/mixedenvd"
cp -R "${WORK}/mixedenv/status" "${WORK}/mixedenvd/status"
overview mixedenvd UNITS="${mixedenv}" DEPLOY=true DESTROY=true PLAN_RESULT=success
assert_contains "groups: in a destroy the first unit is the one applied last" "$(cat "${WORK}/mixedenvd/summary")" '| `g-a` | Changes | +1 ~0 -0 | `g` | `second` |'
# A group that has no environment is missing configuration for every member.
noenvg='[{"name":"g-a","apply_group":"g"},{"name":"g-b","apply_group":"g"}]'
for u in g-a g-b; do record noenvg "${u}" changes "Plan: 1 to add, 0 to change, 0 to destroy."; done
overview noenvg UNITS="${noenvg}" DEPLOY=true PLAN_RESULT=success
assert_contains "groups: no environment is missing configuration" "$(cat "${WORK}/noenvg/summary")" '| `g-b` | Changes | +1 ~0 -0 | `g` | Missing configuration |'
for u in solo g-c g-a g-b1 g-b2 h-x; do record destroyg "${u}" changes "Plan: 0 to add, 0 to change, 1 to destroy."; done
record destroyg g-skip changes "Plan: 0 to add, 0 to change, 1 to destroy."
overview destroyg UNITS="${gunits}" DEPLOY=true DESTROY=true PLAN_RESULT=success
assert_eq "groups: a destroy goes the other way" 'g:g-c,g-skip,g-a,g-b2,g-b1' "$(output_value "${WORK}/destroyg/out" groups | jq -r '.[0] | "\(.name):\([.units[].name] | join(","))"')"
dsummary="$(cat "${WORK}/destroyg/summary")"
assert_contains "groups: the reversed order is shown in the summary" "${dsummary}" '- `g`: `g-c` → `g-skip` → `g-a` → `g-b2` → `g-b1`'
assert_contains "groups: and it says the order is reversed" "${dsummary}" "Planned apply order (reversed for a destroy: the unit applied last is destroyed first), within each group."
assert_contains "groups: the reversed order is in the comment too" "$(comment_of destroyg)" '- `g`: `g-c` → `g-skip` → `g-a` → `g-b2` → `g-b1`'
assert_contains "groups: one warning for all the destructive units" "${dsummary}" "> 7 units destroy or replace resources:"
assert_eq "groups: the warning is not repeated" "1" "$(grep -c '\[!WARNING\]' "${WORK}/destroyg/summary")"
for u in solo g-c g-a g-b1 g-b2 g-skip h-x; do record groupsplan "${u}" changes "x"; done
overview groupsplan UNITS="${gunits}" DEPLOY=false PLAN_RESULT=success
assert_eq "groups: plans only, no groups" '[]' "$(output_value "${WORK}/groupsplan/out" groups)"
assert_not_contains "groups: plans only, no planned order" "$(cat "${WORK}/groupsplan/summary")" "Planned apply order"
record groupsfail solo changes "x"
overview groupsfail UNITS="${gunits}" DEPLOY=true PLAN_RESULT=failure
assert_eq "groups: a failed plan, no groups" '[]' "$(output_value "${WORK}/groupsfail/out" groups)"
assert_not_contains "groups: a failed plan, no planned order" "$(cat "${WORK}/groupsfail/summary")" "Planned apply order"

# --- size: a comment is cut at whole rows, within its budget, and says what is left ---------------------------------
bulk() { # <case> <count> <prefix> <every Nth destroys> <name suffix>: units with changes; the list is in $WORK/<case>/units
  local case="$1" n="$2" prefix="$3" every="$4" suffix="$5" i name list="" line
  mkdir -p "${WORK}/${case}/status"
  for i in $(seq 1 "${n}"); do
    name="${prefix}-${i}${suffix}"
    mkdir -p "${WORK}/${case}/status/tfstatus-${name}"
    if [ $((i % every)) -eq 0 ]; then line="Plan: 2 to add, 1 to change, 1 to destroy."; else line="Plan: 3 to add, 0 to change, 0 to destroy."; fi
    printf '{"name":"x","status":"changes","summary":"%s","mocks":false}\n' "${line}" >"${WORK}/${case}/status/tfstatus-${name}/status.json"
    list="${list}{\"name\":\"${name}\",\"apply_environment\":\"apply-prod\"},"
  done
  printf '[%s]' "${list%,}" >"${WORK}/${case}/units"
}
for size in 424 210 274; do
  prefix="accounts-brand-prod-eu-west-1-service"
  [ "${size}" -ne 424 ] || prefix="${prefix}-with-a-long-descriptive-name-padding-padding-padding-padding"
  bulk "big${size}" "${size}" "${prefix}" 7 -x
  overview "big${size}" UNITS="$(cat "${WORK}/big${size}/units")" DEPLOY=true PLAN_RESULT=success GITHUB_RUN_ID=1 GITHUB_SHA=abcdef012345 GITHUB_REPOSITORY=o/r
  c="${WORK}/big${size}/report/terraform-overview-comment.md"
  if [ "$(bytes_of "${c}")" -le 60000 ]; then pass "${size} units: the comment is within 60,000 bytes ($(bytes_of "${c}"))"; else fail "${size} units: the comment is within 60,000 bytes ($(bytes_of "${c}"))"; fi
  if [ "$(bytes_of "${WORK}/big${size}/summary")" -le 400000 ]; then pass "${size} units: the summary is within 400,000 bytes"; else fail "${size} units: the summary is within 400,000 bytes"; fi
  assert_wellformed "${size} units: comment" "${c}"
  assert_wellformed "${size} units: summary" "${WORK}/big${size}/summary"
  assert_contains "${size} units: the verdict has the complete count" "$(cat "${c}")" "Passed: all ${size} plans succeeded. ${size} units to apply"
  assert_contains "${size} units: the footer is kept" "$(tail -n 2 "${c}")" "<sub>Commit abcdef01"
  assert_eq "${size} units: the apply is not limited by the report" "${size}" "$(output_value "${WORK}/big${size}/out" units | jq length)"
done
c="${WORK}/big424/report/terraform-overview-comment.md"
shown="$(grep -c '^| `accounts-' "${c}" || true)"
assert_contains "424 units: the comment says how many rows it shows of how many" "$(cat "${c}")" "Showing ${shown} of 424 units that need a look. The job summary of this workflow run lists more of them"
assert_eq "424 units: the summary has every row" "424" "$(grep -c '^| `accounts-' "${WORK}/big424/summary")"
assert_not_contains "424 units: the summary is not cut" "$(cat "${WORK}/big424/summary")" "Showing "
assert_contains "424 units: the destructive units come first" "$(grep -A3 '^| --- ' "${c}" | sed -n 2p)" "| Destroys |"
assert_contains "424 units: the warning counts them all" "$(cat "${c}")" "> 60 units destroy or replace resources:"
assert_contains "424 units: the warning names a few and says how many more" "$(cat "${c}")" ", and 55 more."
assert_not_contains "210 units: a comment that fits is not cut" "$(cat "${WORK}/big210/report/terraform-overview-comment.md")" "Showing "
# Many units without changes: a list that is cut says so, and the fold is closed.
mkdir -p "${WORK}/nochange/status"
nclist=""
for i in $(seq 1 2000); do
  mkdir -p "${WORK}/nochange/status/tfstatus-unit-with-a-longer-name-${i}"
  printf '{"name":"x","status":"no-changes","summary":"No changes.","mocks":false}\n' >"${WORK}/nochange/status/tfstatus-unit-with-a-longer-name-${i}/status.json"
  nclist="${nclist}{\"name\":\"unit-with-a-longer-name-${i}\"},"
done
overview nochange UNITS="[${nclist%,}]" PLAN_RESULT=success GITHUB_RUN_ID=1 GITHUB_SHA=abcdef012345 GITHUB_REPOSITORY=o/r
c="${WORK}/nochange/report/terraform-overview-comment.md"
if [ "$(bytes_of "${c}")" -le 60000 ]; then pass "2000 units without changes: the comment is within budget ($(bytes_of "${c}"))"; else fail "2000 units without changes: the comment is within budget ($(bytes_of "${c}"))"; fi
assert_contains "2000 units without changes: the verdict counts them" "$(cat "${c}")" "Passed: all 2000 plans succeeded and no unit has changes."
assert_contains "2000 units without changes: the list says what it shows" "$(cat "${c}")" "of 2000 units. The job summary of this workflow run lists more of them"
assert_wellformed "2000 units without changes" "${c}"
assert_not_contains "2000 units without changes: the summary shows them all" "$(cat "${WORK}/nochange/summary")" "Showing "
# Failures come before changes, and survive a cut.
bulk cutfail 400 "svc-with-a-fairly-long-service-name-for-the-table-row" 5 -z
mkdir -p "${WORK}/cutfail/status/tfstatus-broken-last"
printf '{"name":"x","status":"failed","summary":"The plan failed (exit code 1).","mocks":false}\n' >"${WORK}/cutfail/status/tfstatus-broken-last/status.json"
overview cutfail UNITS="$(jq -c '. + [{"name":"broken-last","apply_environment":"apply-prod"}]' "${WORK}/cutfail/units")" PLAN_RESULT=failure DEPLOY=true
assert_contains "a cut comment keeps the failed unit, though it is last in the list" "$(comment_of cutfail)" '| `broken-last` | Failed | The plan failed (exit code 1). | Not required |'
assert_contains "a cut comment keeps the failure verdict" "$(comment_of cutfail)" "Failed: the plan of 1 unit failed, so nothing is applied."
# Long names, multibyte text, and a pipe in a name: the rows stay whole and the text is intact.
long="$(printf 'x%.0s' $(seq 1 200))"
mb='ünïcode-日本語-名前'
mkdir -p "${WORK}/odd/status"
safe_long="$(printf '%s' "${long}" | tr -c 'A-Za-z0-9._-' '_')"
safe_mb="$(printf '%s' "${mb}" | tr -c 'A-Za-z0-9._-' '_')"
safe_pipe="$(printf '%s' 'a|b`c' | tr -c 'A-Za-z0-9._-' '_')"
record odd "${safe_long}" changes "Plan: 1 to add, 0 to change, 0 to destroy."
record odd "${safe_mb}" changes "Plan: 1 to add, 0 to change, 1 to destroy."
record odd "${safe_pipe}" failed "The plan failed | with \`ticks\`"
overview odd UNITS="$(jq -nc --arg l "${long}" --arg m "${mb}" '[{name: $l, apply_environment: "e"}, {name: $m, apply_environment: "e"}, {name: "a|b`c", apply_environment: "e"}]')" DEPLOY=true PLAN_RESULT=failure
osummary="$(cat "${WORK}/odd/summary")"
assert_contains "a long name is cut" "${osummary}" "$(printf 'x%.0s' $(seq 1 100))"
assert_not_contains "a long name is not shown whole" "${osummary}" "${long}"
assert_contains "multibyte names are intact" "${osummary}" "${mb}"
assert_contains "a pipe and a backtick in a name stay in their cell" "${osummary}" '| ``a\|b`c`` | Failed |'
assert_wellformed "odd names" "${WORK}/odd/summary"
if iconv -f UTF-8 -t UTF-8 "${WORK}/odd/summary" >/dev/null 2>&1; then pass "odd names: valid UTF-8"; else fail "odd names: valid UTF-8"; fi
# A group with very many units keeps its order line within the budget and says what is left.
mkdir -p "${WORK}/biggroup/status"
glist=""
for i in $(seq 1 256); do
  mkdir -p "${WORK}/biggroup/status/tfstatus-member-number-${i}"
  printf '{"name":"x","status":"changes","summary":"Plan: 1 to add, 0 to change, 0 to destroy.","mocks":false}\n' >"${WORK}/biggroup/status/tfstatus-member-number-${i}/status.json"
  glist="${glist}{\"name\":\"member-number-${i}\",\"apply_group\":\"big\",\"apply_order\":${i},\"apply_environment\":\"e\"},"
done
overview biggroup UNITS="[${glist%,}]" DEPLOY=true PLAN_RESULT=success GITHUB_RUN_ID=1 GITHUB_SHA=abcdef012345 GITHUB_REPOSITORY=o/r
assert_contains "a large group: the order starts at the first unit" "$(cat "${WORK}/biggroup/summary")" '- `big`: `member-number-1` → `member-number-2`'
assert_contains "a large group: the rest is counted" "$(cat "${WORK}/biggroup/summary")" " → and "
assert_wellformed "a large group" "${WORK}/biggroup/summary"
if [ "$(bytes_of "${WORK}/biggroup/report/terraform-overview-comment.md")" -le 60000 ]; then pass "a large group: the comment is within budget"; else fail "a large group: the comment is within budget"; fi

finish
