#!/usr/bin/env bash
# Tests .github/workflows/terraform.yml for the guards the pipeline's safety rests on (docs/design/pipeline.md#the-saved-plan):
#   - one concurrency group for main, at the workflow level, that never cancels, and no job with a group of its own
#   - every apply job refuses a replaced run (terraform-newest-run) before its cloud sign-in
#   - the roots run identity, repos, org, each plan after the apply before it
#   - the org job names that scripts/synced-commit.sh reads
#   - the cloud sign-in happens only in the six environments, and the elevated App token never reaches a pull request
#   - with membership: identity-provider or team_sync: true, identity plans on main only, with the elevated App in identity-apply
#     after its recheck; a pull request or a drift run holds it back and says so
#   - the owner pull request is opened only for repositories the applied plan created, and reopened after the org apply
#   - the repos apply token can set a property only the organisation may set; the org apply token can reopen a pull request
#   - the identity and repos plans read with the provider's new client; the applies and the org plan keep the legacy one
#   - every apply reads back its root last, after a successful apply, with the inputs its plan had
#   - the drift job keeps the drift report with its sections (knowing which applies wait for approval), and runs the live checks
#     of the hygiene report within a time budget, which only warn
#   - the workflow is off until the backend and the organisation are set
# Usage: scripts/tests/plan-apply-test.sh [workflow-file]   (default .github/workflows/terraform.yml)
# Needs conftest (it reads the YAML, as scripts/check-change.py does) and jq.
# shellcheck disable=SC2016 # the single-quoted strings are jq filters
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
wf="$(conftest parse "${1:-$root/.github/workflows/terraform.yml}" | jq -c '.')"
status=0

check() { # description, jq filter that must be true
  if ! jq -e "$2" <<<"$wf" >/dev/null; then
    echo "plan-apply test failed: $1"
    status=1
  fi
}

check "deployments on main serialize, with separate queues for previews and drift" '
  .concurrency.group | contains("github.event.pull_request.number") and contains("drift-{0}") and contains("refs/heads/main")'
check "only pull requests are cancelled" '.concurrency["cancel-in-progress"] | test("github.event_name == .pull_request.")'
check "no job has a concurrency group of its own" '[.jobs[] | has("concurrency")] | any | not'

check "the workflow needs a supported backend and an organisation" '
  .jobs.changes.if | test("vars.TF_BACKEND == .s3. [|][|] vars.TF_BACKEND == .azurerm.") and test("vars.GH_ORGANIZATION != ..")'
check "fork pull requests do not plan against the managed organisation" '
  .jobs.changes.if | contains("github.event.pull_request.head.repo.full_name == github.repository")'

check "deployments check live reviewer settings before any plan" '
  (.env.TF_APPLY_MODE | contains("vars.TF_APPLY_MODE")) and
  (.jobs.changes.permissions.actions == "read") and
  any(.jobs.changes.steps[]; (.run // "") | contains("scripts/check-apply-mode.sh")) and
  all(.jobs.changes.steps[] | select((.run // "") | contains("scripts/check-apply-mode.sh")); .if | contains("env.ON_MAIN")) and
  (.jobs["plan-identity"].needs == "changes") and
  (.jobs["plan-repos"].needs | index("changes") != null) and
  (.jobs["plan-org"].needs | index("changes") != null)'

check "privileged jobs recheck their environment before cloud sign-in" '
  [.jobs[] | select(.environment == "org-plan" or ((.environment // "") | endswith("-apply"))) |
    .environment as $environment |
    (.steps | map((.run // "") | contains("scripts/check-apply-mode.sh") and endswith(" " + $environment)) | index(true)) as $guard |
    (.steps | map((.uses // "") | endswith("/cloud-login")) | index(true)) as $login |
    .permissions.actions == "read" and $guard != null and $login != null and $guard < $login] |
    length == 4 and all'

# An apply job is one whose environment ends in -apply. In each, terraform-newest-run comes before the cloud sign-in.
check "every apply job checks for a newer run before its cloud sign-in" '
  [.jobs[] | select((.environment // "") | endswith("-apply")) | .steps | map(.uses // "") |
    (map(test("/terraform-newest-run$")) | index(true)) as $newest |
    (map(test("/cloud-login$")) | index(true)) as $login |
    $newest != null and $login != null and $newest < $login] | (length == 3) and all'
check "every apply job applies the saved plan" '
  [.jobs[] | select((.environment // "") | endswith("-apply")) | .steps | map(.uses // "") | any(test("/terraform-apply$"))] | all'

check "identity applies after its plan" '.jobs["apply-identity"].needs == "plan-identity"'
check "repos plans after identity applied" '.jobs["plan-repos"].needs | index("apply-identity") != null'
check "repos applies after its plan" '.jobs["apply-repos"].needs == "plan-repos"'
check "org plans after repos applied" '.jobs["plan-org"].needs | index("apply-repos") != null'
check "org cannot continue when a selected repos plan skipped" '
  .jobs["plan-org"].if | test("needs.changes.outputs.repos == .false. && needs.plan-repos.result == .skipped.")'
check "org applies the plan plan-org saved" '.jobs["apply-org"].needs == "plan-org"'
check "the org job names that synced-commit.sh reads" '.jobs["plan-org"].name == "plan (org)" and .jobs["apply-org"].name == "apply (org)"'
check "org plans only on main" '.jobs["plan-org"].if | test("inputs.drift != true") and test("github.ref == .refs/heads/main.")'

# Each job runs in the environment its identities and App are scoped to: the cloud trust and the App secret name it.
check "each job runs in its own environment" '
  (.jobs["plan-identity"].environment ==
    "${{ needs.changes.outputs.identity-app == '"'elevated'"' && '"'identity-apply'"' || '"'identity-plan'"' }}") and
  (.jobs["apply-identity"].environment == "identity-apply") and
  (.jobs["plan-repos"].environment == "repos-plan") and (.jobs["apply-repos"].environment == "repos-apply") and
  (.jobs["plan-org"].environment == "org-plan") and (.jobs["apply-org"].environment == "org-apply")'
# An environment chosen by an expression counts as each environment it names.
check "the cloud sign-in happens only in the six environments" '
  [.jobs[] | select(any(.steps[]; (.uses // "") | test("/cloud-login$"))) | .environment |
    if startswith("${{") then (scan("\u0027([a-z]+-(?:plan|apply))\u0027") | .[0]) else . end] | unique ==
    ["identity-apply", "identity-plan", "org-apply", "org-plan", "repos-apply", "repos-plan"]'
check "every job that signs in to the cloud gets its GitHub App token in the same job, after it" '
  [.jobs[] | select(any(.steps[]; (.uses // "") | test("/cloud-login$"))) | .steps | map(.uses // "") |
    (map(test("/cloud-login$")) | index(true)) as $login | (map(test("/github-app-token$")) | index(true)) as $token |
    $login != null and $token != null and $login < $token] | all'

# The plans of a pull request hold no permission input: the read-only App then gives a read-only token. The identity plan's
# elevated token, for membership: identity-provider, is checked below.
check "preview and drift jobs ask for no expanded App permission" '
  [.jobs["plan-identity", "plan-repos", "drift"].steps[] | select((.uses // "") | test("/github-app-token$")) |
    select((.if // "") != "needs.changes.outputs.identity-app == '"'elevated'"'") |
    .with | keys - ["client-id", "private-key", "owner"]] | all(length == 0)'

# membership: identity-provider or team_sync: true. GitHub requires Members write to read the identity provider's groups and a
# team's links to them, so scripts/changed-roots.sh sets identity-app=elevated, and the identity plan runs in identity-apply with
# the elevated App, on main only, after the same recheck as the applies; a pull request or a drift run holds it back
# (identity-held) and the overview and the drift report say so.
check "changes says which App identity plans with, and whether it was held back" '
  .jobs.changes.outputs["identity-app"] == "${{ steps.roots.outputs.identity-app }}" and
  .jobs.changes.outputs["identity-held"] == "${{ steps.roots.outputs.identity-held }}"'
check "the identity plan reaches the elevated App on main only" '
  .jobs["plan-identity"].if | test("needs.changes.outputs.identity == .true. &&") and
    test("needs.changes.outputs.identity-app != .elevated. [|][|]") and test("inputs.drift != true") and
    test("github.ref == .refs/heads/main.")'
check "the identity plan takes the read-only token with member files and the elevated one with identity-provider, never both" '
  [.jobs["plan-identity"].steps[] | select((.uses // "") | test("/github-app-token$"))] |
    length == 2 and
    (.[0].if == "needs.changes.outputs.identity-app != '"'elevated'"'") and
    ((.[0].with | keys) == ["client-id", "owner", "private-key"]) and
    (.[1].if == "needs.changes.outputs.identity-app == '"'elevated'"'")'
check "the elevated identity plan token asks for what the identity apply token asks for" "
  ($(printf '[.jobs["plan-identity"].steps[] | select((.uses // "") | test("/github-app-token$")) | .with][1]') | del(.[\"client-id\", \"private-key\", \"owner\"])) ==
  ($(printf '[.jobs["apply-identity"].steps[] | select((.uses // "") | test("/github-app-token$")) | .with][0]') | del(.[\"client-id\", \"private-key\", \"owner\"]))"
check "the elevated identity plan rechecks identity-apply before its cloud sign-in" '
  .jobs["plan-identity"] | .permissions.actions == "read" and
    (.steps | (map(((.run // "") | contains("scripts/check-apply-mode.sh") and endswith(" identity-apply")) and
                   .if == "needs.changes.outputs.identity-app == '"'elevated'"'") | index(true)) as $guard |
      (map((.uses // "") | endswith("/cloud-login")) | index(true)) as $login |
      $guard != null and $login != null and $guard < $login)'
check "a held-back identity is named in the overview and in the drift report" '
  (.jobs.overview.if | contains("needs.changes.outputs.identity-held == '"'true'"'")) and
  (.jobs.overview.steps[] | select(.id == "roots") | .env.IDENTITY_HELD == "${{ needs.changes.outputs.identity-held }}") and
  (.jobs.overview.steps[] | select((.uses // "") | test("/terraform-overview$")) | .with["not-planned"] == "${{ steps.roots.outputs.not-planned }}") and
  (.jobs.drift.steps[] | select(.name == "Drift report") | .env.IDENTITY_HELD == "${{ needs.changes.outputs.identity-held }}")'

# A token with a permission input is the elevated App: it is requested only by jobs that run on a push to main, or that need such a job.
check "a token with permissions never reaches a pull request" '
  .jobs as $jobs | def onpush: (.if // "") | test("inputs.drift != true") and test("refs/heads/main"); def needs_list: (.needs // []) | if type == "string" then [.] else . end;
  [$jobs[] | select(any(.steps[]; ((.uses // "") | test("/github-app-token$")) and ((.with | keys) - ["client-id", "private-key", "owner"] | length > 0))) |
    onpush or (needs_list | length > 0 and all(. as $n | $jobs[$n] | onpush))] | all'

check "drift requires a read-only plan, keeps no saved plan and cannot reach apply" '
  (.jobs.drift.needs | sort == ["changes", "plan-identity", "plan-repos"]) and
  (.env.ON_MAIN | test("inputs.drift != true") and test("refs/heads/main")) and
  (all(.jobs["plan-identity", "plan-repos"].steps[] | select((.uses // "") | test("/terraform-plan$"));
       .with.save | contains("env.ON_MAIN"))) and
  ([.jobs.drift.steps[].uses // ""] | all(test("/cloud-login$|/terraform-apply$") | not))'

check "the owner pull requests run only for created repositories, after the apply" '
  .jobs["apply-repos"].steps | (map(.uses // "" | test("/terraform-apply$")) | index(true)) as $apply |
    (map(.name == "Owner pull requests") | index(true)) as $owner |
    $apply != null and $owner != null and $apply < $owner and (.[$owner].if | test("created != .\\[\\].")) and (.[$owner].run | test("bootstrap-owner-pr.sh"))'

check "org apply reopens the owner pull requests, after its apply, for the repositories the plan created" '
  .jobs["plan-org"].outputs.created == "${{ needs.plan-repos.outputs.created }}" and
  (.jobs["apply-org"].steps | (map(.uses // "" | test("/terraform-apply$")) | index(true)) as $apply |
    (map(.name == "Reopen the owner pull requests") | index(true)) as $reopen |
    $apply != null and $reopen != null and $apply < $reopen and (.[$reopen].if | test("created != .\\[\\].")) and
    (.[$reopen].env.CREATED == "${{ needs.plan-org.outputs.created }}") and
    (.[$reopen].run | test("gh pr reopen")))'
owner_branch="$(sed -nE 's/^branch="([^"]+)"$/\1/p' "$root/scripts/bootstrap-owner-pr.sh")"
check "the org apply reopens the pull request from the branch bootstrap-owner-pr.sh opens it from" "
  \"${owner_branch}\" != \"\" and
  (.jobs[\"apply-org\"].steps[] | select(.name == \"Reopen the owner pull requests\") | .run | contains(\"--head ${owner_branch} \"))"

# The read-back is the last step of each apply job, runs only after a successful apply (even when a step between failed), never
# fails its job (the next roots still apply), can be turned off, and plans the root the job applied. The read back job turns the
# run red from the apply jobs' outputs, holds no permission, and no job waits for it.
for pair in identity:terraform/identity repos:terraform/repos org:terraform/org; do
  root_name="${pair%%:*}" dir="${pair#*:}"
  check "apply (${root_name}) reads back ${dir} as its last step, only after a successful apply, without failing the job" "
    .jobs[\"apply-${root_name}\"] | .outputs.readback == \"\${{ steps.readback.outcome }}\" and
    (.steps | (map(.id == \"apply\" and ((.uses // \"\") | test(\"/terraform-apply$\"))) | index(true)) as \$apply |
      (map(.id == \"readback\" and ((.uses // \"\") | test(\"/terraform-readback$\"))) | index(true)) as \$back |
      \$apply != null and \$back == length - 1 and \$apply < \$back and
      .[\$back].with[\"working-directory\"] == \"${dir}\" and .[\$back][\"continue-on-error\"] == true and
      (.[\$back].if | contains(\"!cancelled()\") and contains(\"steps.apply.outcome == 'success'\") and contains(\"vars.TF_READBACK != 'false'\")))"
done
check "identity reads back with the members list its plan had, not one read again" '
  .jobs["plan-identity"].outputs["active-members"] == "${{ steps.members.outputs.list }}" and
  (.jobs["apply-identity"].steps[] | select(.id == "readback") | .env.TF_VAR_active_members) == "${{ needs.plan-identity.outputs.active-members }}" and
  ([.jobs["apply-identity", "apply-repos", "apply-org"].steps[] | (.run // "") | test("active-members.sh|existing-envs.sh")] | any | not)'
check "the read back job turns the run red from the apply jobs alone, with no permission, and nothing waits for it" '
  .jobs.readback.needs == ["apply-identity", "apply-repos", "apply-org"] and .jobs.readback.permissions == {} and
  (.jobs.readback.steps[0].run | test("failure")) and
  ([.jobs[] | (.needs // []) | if type == "string" then [.] else . end | index("readback")] | map(select(. != null)) | length == 0)'

# The App token of each apply asks for what its root and its steps need.
token() { # job: the inputs of its github-app-token step
  printf '[.jobs["%s"].steps[] | select((.uses // "") | test("/github-app-token$")) | .with][0]' "$1"
}
check "the repos apply token can set a property value only the organisation may set (editable_by: org_actors)" "
  $(token apply-repos) | .[\"organization-custom-properties\"] == \"write\" and .[\"repository-custom-properties\"] == \"write\""
check "the org apply token can close and reopen the owner pull request; the org plan token cannot" "
  ($(token apply-org) | .[\"pull-requests\"] == \"write\") and ($(token plan-org) | has(\"pull-requests\") | not)"

# The new client sends requests in parallel; an apply applies exactly the saved plan, so only the plans that read take it.
check "the identity and repos plans read with the new client, on pull requests, main and at night" '
  [.jobs["plan-identity", "plan-repos"].env.GITHUB_LEGACY_CLIENT] | unique == ["false"]'
check "the applies and the org plan keep the legacy client" '
  [.jobs["apply-identity", "apply-repos", "plan-org", "apply-org"] | (.env // {}) | has("GITHUB_LEGACY_CLIENT")] | any | not'

check "the drift job keeps the drift report with its sections for the hygiene report" '
  .jobs.drift.steps | (map(.name == "Drift report") | index(true)) as $report |
    (map(.with.name == "drift-report") | index(true)) as $upload |
    $report != null and $upload != null and $report < $upload and
    (.[$report].run | contains("DRIFT_JSON=\"$RUNNER_TEMP/drift-report.json\"")) and
    (.[$upload].with.path | contains("drift-report.md") and contains("drift-report.json"))'
check "the drift job runs the live checks after the drift report, with conftest, a threshold from STALE_REPOS_DAYS, and the artifact uploaded" '
  .jobs.drift.steps | (map(.name == "Drift report") | index(true)) as $report |
    (map(.run // "" | test("conftest/install[.]sh")) | index(true)) as $install |
    (map(.name == "Organisation hygiene") | index(true)) as $live |
    (map(.with.name == "hygiene") | index(true)) as $upload |
    $report != null and $install != null and $live != null and $upload != null and $report < $install and $install < $live and
    $live < $upload and
    (.[$live].run | test("scripts/hygiene-live[.]py --org") and test("scripts/hygiene-render[.]py")) and
    (.[$live].env.STALE_DAYS | contains("vars.STALE_REPOS_DAYS") and contains("180")) and
    ([.[$install, $live, $upload].if] | all(. == "!cancelled()")) and
    (.[$upload].with.path | contains("runner.temp") and contains("/hygiene/")) and .[$upload].with["if-no-files-found"] == "ignore"'
# A failed live check only warns: the script runs inside `if`, so its failure neither fails the step nor leaves a short report.
check "a live check that cannot run only warns, and leaves no report behind" '
  .jobs.drift.steps[] | select(.name == "Organisation hygiene") |
    (.run | test("if live=\"[$][(]scripts/hygiene-live[.]py ") and test("::warning::") and (test("exit 1") | not)) and
    (has("continue-on-error") | not)'
check "the live checks have a time budget inside the step's timeout" '
  .jobs.drift.steps[] | select(.name == "Organisation hygiene") |
    (.run | test("--max-seconds [0-9]+")) and
    ((.run | capture("--max-seconds (?<s>[0-9]+)").s | tonumber) < (.["timeout-minutes"] * 60))'
check "the drift report knows which applies wait for approval, read with the workflow token, and never fails on it" '
  .jobs.drift.steps | (map(.id == "pending") | index(true)) as $pending | (map(.name == "Drift report") | index(true)) as $report |
    $pending != null and $pending < $report and .[$pending]["continue-on-error"] == true and
    (.[$pending].run | test("scripts/pending-approval[.]sh")) and .[$pending].env.GH_TOKEN == "${{ github.token }}" and
    (.[$report].env.PENDING_ROOTS | contains("steps.pending.outputs.roots"))'
check "the stale list is no artifact of its own" '[.jobs.drift.steps[] | .with.name // "" | select(. == "stale-repos")] | length == 0'

# A script that reads GitHub fails its step: its output goes through an assignment, never straight into echo "$(...)", whose
# status is echo's.
check "no step hides a failing script inside echo" '[.jobs[].steps[] | .run // "" | test("echo [^\\n]*[$][(]scripts/")] | any | not'

# Each root's plan passes the gate of that root only (policy/github/plan/<root>), inside the plan, so a refused plan is neither
# saved nor offered for approval.
for root in identity repos org; do
  job="plan-${root}"
  check "the ${root} plan runs the ${root} plan gate before it saves" "
    .jobs[\"${job}\"].steps | map(select((.uses // \"\") | test(\"/terraform-plan\$\"))) | length == 1 and
      (.[0].with[\"plan-check-command\"] | test(\"NAMESPACE=github[.]plan[.]${root} \") and test(\"conftest/run[.]sh\"))"
  check "the ${root} plan job installs conftest before its plan" "
    .jobs[\"${job}\"].steps | (map(.run // \"\" | test(\"conftest/install[.]sh\")) | index(true)) as \$install |
      (map((.uses // \"\") | test(\"/terraform-plan\$\")) | index(true)) as \$plan | \$install != null and \$plan != null and \$install < \$plan"
done

[ "$status" -eq 0 ] && echo "plan-apply tests passed"
exit "$status"
