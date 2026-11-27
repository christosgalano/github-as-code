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
# policy, the schemas, the scripts, the shared module, the Terraform version) plans identity and repos. org keeps its own
# inputs: its files, the repository files (a new repository joins the Actions selection and the rulesets), the shared module,
# the workflows, the policy and the schemas.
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
org_re='^(config/org|config/repos|config/teams|terraform/org|terraform/modules|\.github/actions|\.github/workflows|policy|schemas|scripts)/|^\.terraform-version$'

# changed <base> <regex>: true when a file matching regex differs between base and HEAD; true when base is empty or unknown.
changed() {
  local base="$1" re="$2" files
  if [ -z "${base}" ] || ! git merge-base --is-ancestor "${base}" "${head}" 2>/dev/null; then echo true; return; fi
  files="$(git diff --no-renames --name-only "${base}" "${head}")"
  if grep -qE "${re}" <<<"${files}"; then echo true; else echo false; fi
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
    org="$(changed "$("${synced}" "${repo}" org)" "${org_re}")"
    if [ "${event}" = workflow_dispatch ]; then identity=true; repos=true; fi
    ;;
  schedule) identity=true; repos=true; org=false ;;
  *) echo "changed-roots.sh: unknown event ${event}" >&2; exit 2 ;;
esac

[ "${identity}" = true ] && repos=true

echo "identity=${identity}"
echo "repos=${repos}"
echo "org=${org}"
