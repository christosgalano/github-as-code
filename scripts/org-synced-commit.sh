#!/usr/bin/env bash
# Prints the newest commit of main on which the org root is known to match its files: a run of the terraform.yml workflow on main, started
# by a push or by hand (workflow_dispatch), where `plan (org)` succeeded and `apply (org)` succeeded or was skipped (no changes). Prints nothing when no such run is found
# among the last MAX_RUNS, so the caller plans org. Reads only (GET), with GH_TOKEN (actions: read).
#
# Usage: scripts/org-synced-commit.sh <owner/repo>
set -euo pipefail

repo="${1:?usage: org-synced-commit.sh <owner/repo>}"
max_runs="${MAX_RUNS:-50}"
workflow="${WORKFLOW_FILE:-terraform.yml}"

runs="$(gh api "repos/${repo}/actions/workflows/${workflow}/runs?branch=main&status=completed&per_page=${max_runs}" \
  --jq '.workflow_runs[] | select(.event == "push" or .event == "workflow_dispatch") | "\(.id) \(.head_sha)"')"

while read -r id sha; do
  [ -n "${id}" ] || continue
  state="$(gh api "repos/${repo}/actions/runs/${id}/jobs?per_page=100" \
    --jq '[.jobs[] | select(.name == "plan (org)" or .name == "apply (org)") | {(.name): .conclusion}] | add // {}')"
  plan="$(jq -r '."plan (org)" // empty' <<<"${state}")"
  apply="$(jq -r '."apply (org)" // empty' <<<"${state}")"
  if [ "${plan}" = "success" ] && { [ "${apply}" = "success" ] || [ "${apply}" = "skipped" ]; }; then
    echo "${sha}"
    exit 0
  fi
done <<<"${runs}"
