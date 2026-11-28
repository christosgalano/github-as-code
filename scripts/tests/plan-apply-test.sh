#!/usr/bin/env bash
# Tests .github/workflows/terraform.yml for the guards the pipeline's safety rests on (docs/design/pipeline.md#the-saved-plan):
#   - one concurrency group for main, at the workflow level, that never cancels, and no job with a group of its own
#   - every apply job refuses a replaced run (terraform-newest-run) before its cloud sign-in
#   - the roots run identity, repos, org, each plan after the apply before it
#   - the org job names that scripts/synced-commit.sh reads
#   - the cloud sign-in happens only in the six environments, and the elevated App token never reaches a pull request
#   - the owner pull request is opened only for repositories the applied plan created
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
  (.jobs["plan-identity"].environment == "identity-plan") and (.jobs["apply-identity"].environment == "identity-apply") and
  (.jobs["plan-repos"].environment == "repos-plan") and (.jobs["apply-repos"].environment == "repos-apply") and
  (.jobs["plan-org"].environment == "org-plan") and (.jobs["apply-org"].environment == "org-apply")'
check "the cloud sign-in happens only in the six environments" '
  [.jobs[] | select(any(.steps[]; (.uses // "") | test("/cloud-login$"))) | .environment] | sort ==
    ["identity-apply", "identity-plan", "org-apply", "org-plan", "repos-apply", "repos-plan"]'
check "every job that signs in to the cloud gets its GitHub App token in the same job, after it" '
  [.jobs[] | select(any(.steps[]; (.uses // "") | test("/cloud-login$"))) | .steps | map(.uses // "") |
    (map(test("/cloud-login$")) | index(true)) as $login | (map(test("/github-app-token$")) | index(true)) as $token |
    $login != null and $token != null and $login < $token] | all'

# The plans of a pull request hold no permission input: the read-only App then gives a read-only token.
check "preview and drift jobs ask for no expanded App permission" '
  [.jobs["plan-identity", "plan-repos", "drift"].steps[] | select((.uses // "") | test("/github-app-token$")) | .with | keys - ["client-id", "private-key", "owner"]] | all(length == 0)'

# A token with a permission input is the elevated App: it is requested only by jobs that run on a push to main, or that need such a job.
check "a token with permissions never reaches a pull request" '
  .jobs as $jobs | def onpush: (.if // "") | test("inputs.drift != true") and test("refs/heads/main"); def needs_list: (.needs // []) | if type == "string" then [.] else . end;
  [$jobs[] | select(any(.steps[]; ((.uses // "") | test("/github-app-token$")) and ((.with | keys) - ["client-id", "private-key", "owner"] | length > 0))) |
    onpush or (needs_list | length > 0 and all(. as $n | $jobs[$n] | onpush))] | all'

check "drift requires a read-only plan, keeps no saved plan and cannot reach apply" '
  (.jobs.drift.needs | sort == ["plan-identity", "plan-repos"]) and
  (.env.ON_MAIN | test("inputs.drift != true") and test("refs/heads/main")) and
  (all(.jobs["plan-identity", "plan-repos"].steps[] | select((.uses // "") | test("/terraform-plan$"));
       .with.save | contains("env.ON_MAIN"))) and
  ([.jobs.drift.steps[].uses // ""] | all(test("/cloud-login$|/terraform-apply$") | not))'

check "the owner pull requests run only for created repositories, after the apply" '
  .jobs["apply-repos"].steps | (map(.uses // "" | test("/terraform-apply$")) | index(true)) as $apply |
    (map(.name == "Owner pull requests") | index(true)) as $owner |
    $apply != null and $owner != null and $apply < $owner and (.[$owner].if | test("created != .\\[\\].")) and (.[$owner].run | test("bootstrap-owner-pr.sh"))'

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
