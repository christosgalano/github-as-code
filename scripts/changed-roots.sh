#!/usr/bin/env bash
# Decides which roots a run plans: a root plans when a file it reads changed. Prints identity=, repos= and org= (true or
# false), one per line, for $GITHUB_OUTPUT.
#
#   pull_request       against the pull request's base commit. org is never planned on a pull request (it needs the
#                      elevated App), so org=false.
#   push               each root against the newest commit of main it is known to match (scripts/synced-commit.sh); no
#                      such commit, or one that is not an ancestor of HEAD, plans it.
#   workflow_dispatch  identity and repos always (a run by hand is how a new member's teams arrive once they accept their
#                      invitation, with no file change); org as on a push.
#   schedule           identity and repos always, org never: the nightly drift check plans read-only and saves nothing.
#
# repos also plans when identity does: a change to teams changes what repos sees. A change to the pipeline (this workflow, the
# policy, the schemas, the scripts, the shared module, the Terraform version) plans identity and repos.
#
# org plans only on what terraform/org reads or what decides its plan: config/org, terraform/org, its plan gate
# (policy/github/plan/org), the actions its jobs use (.github/actions: cloud-login, conftest, github-app-token, report-lib,
# terraform-apply, terraform-newest-run, terraform-plan, terraform-report, terraform-setup), this workflow and the Terraform
# version. From the repository files it reads one field, `actions`, so a change there plans org only when the set of files that
# say `actions: true` changes (a repository joins or leaves the Actions selection). A grant, a new repository without Actions, a
# policy, schema, script or shared-module change, or another workflow plans no org, so it asks for no org-plan approval. A new
# input of terraform/org belongs in org_re below, or org does not plan on it.
#
# Usage: scripts/changed-roots.sh <owner/repo> <event> [<base commit of the pull request>]
# Reads git (the full history must be fetched) and, on main, the workflow runs (GH_TOKEN with actions: read). SYNCED_COMMIT
# overrides the synced-commit command (tests).
set -euo pipefail

repo="${1:?usage: changed-roots.sh <owner/repo> <event> [<base commit>]}"
event="${2:?usage: changed-roots.sh <owner/repo> <event> [<base commit>]}"
pr_base="${3:-}"
head="${HEAD_SHA:-HEAD}"
synced="${SYNCED_COMMIT:-$(dirname "$0")/synced-commit.sh}"

pipeline='^(\.github/workflows/terraform\.yml|\.terraform-version)$|^([.]github/actions|policy|schemas|scripts|terraform/modules)/'
# The shared config module (terraform/modules/config) reads these for identity and repos alike.
shared='^config/(members|teams|repos|externals|ignored-teams|org/properties|org/repository-roles)/'
identity_re="${pipeline}|${shared}|^terraform/identity/"
repos_re="${pipeline}|${shared}|^config/template-repository\.yaml$|^terraform/repos/"
org_actions='cloud-login|conftest|github-app-token|report-lib|terraform-apply|terraform-newest-run|terraform-plan|terraform-report|terraform-setup'
org_re="^(config/org|terraform/org|policy/github/plan/org|[.]github/actions/(${org_actions}))/|^([.]github/workflows/terraform[.]yml|[.]terraform-version)$"
# The schema makes `actions` a boolean and yamllint allows only true and false, so the line is the field.
actions_re='^actions:[[:space:]]*true[[:space:]]*(#.*)?$'

# changed <base> <regex>: true when a file matching regex differs between base and HEAD; true when base is empty or unknown.
changed() {
  local base="$1" re="$2" files
  if [ -z "${base}" ] || ! git merge-base --is-ancestor "${base}" "${head}" 2>/dev/null; then echo true; return; fi
  files="$(git diff --no-renames --name-only "${base}" "${head}")"
  if grep -qE "${re}" <<<"${files}"; then echo true; else echo false; fi
}

# actions_repos <commit>: the repository files that say actions: true at that commit, one per line, sorted.
actions_repos() {
  { git grep -l -E "${actions_re}" "$1" -- config/repos/ 2>/dev/null || true; } | sed "s|^$1:||" | sort
}

# org_changed <base>: as changed, for org's files, or when the repository files that say actions: true differ.
org_changed() {
  local base="$1"
  if [ "$(changed "${base}" "${org_re}")" = true ]; then echo true; return; fi
  if [ "$(actions_repos "${base}")" != "$(actions_repos "${head}")" ]; then echo true; else echo false; fi
}

case "${event}" in
  pull_request)
    [ -n "${pr_base}" ] || { echo "changed-roots.sh: a pull request needs its base commit" >&2; exit 2; }
    identity="$(changed "${pr_base}" "${identity_re}")"
    repos="$(changed "${pr_base}" "${repos_re}")"
    org=false
    ;;
  push | workflow_dispatch)
    if [ "${DRIFT_ONLY:-false}" = true ]; then
      printf 'identity=true\nrepos=true\norg=false\n'
      exit 0
    fi
    identity="$(changed "$("${synced}" "${repo}" identity)" "${identity_re}")"
    repos="$(changed "$("${synced}" "${repo}" repos)" "${repos_re}")"
    org="$(org_changed "$("${synced}" "${repo}" org)")"
    if [ "${event}" = workflow_dispatch ]; then identity=true; repos=true; fi
    ;;
  schedule) identity=true; repos=true; org=false ;;
  *) echo "changed-roots.sh: unknown event ${event}" >&2; exit 2 ;;
esac

[ "${identity}" = true ] && repos=true

echo "identity=${identity}"
echo "repos=${repos}"
echo "org=${org}"
