#!/usr/bin/env bash
# Prints the newest commit of main on which a root is known to match its files: a run of terraform.yml on main, started
# by a push or by hand (workflow_dispatch), where `plan (<root>)` succeeded and `apply (<root>)` succeeded or was skipped (no
# changes, or the root had nothing to plan). Prints nothing when no such run is found among the last MAX_RUNS, so the caller
# plans the root. Reads only (GET), with GH_TOKEN (actions: read).
#
# Usage: scripts/synced-commit.sh <owner/repo> <identity|repos|org>
set -euo pipefail

repo="${1:?usage: synced-commit.sh <owner/repo> <identity|repos|org>}"
root="${2:?usage: synced-commit.sh <owner/repo> <identity|repos|org>}"
case "${root}" in identity | repos | org) ;; *) echo "synced-commit.sh: unknown root ${root}" >&2; exit 2 ;; esac
max_runs="${MAX_RUNS:-50}"
plan_job="plan (${root})"
apply_job="apply (${root})"

runs="$(gh api "repos/${repo}/actions/workflows/terraform.yml/runs?branch=main&status=completed&per_page=${max_runs}" \
  --jq '.workflow_runs[] | select(.event == "push" or (.event == "workflow_dispatch" and .display_title != "Terraform drift (read-only)")) | "\(.id) \(.head_sha)"')"

while read -r id sha; do
  [ -n "${id}" ] || continue
  state="$(gh api "repos/${repo}/actions/runs/${id}/jobs?per_page=100" \
    --jq "[.jobs[] | select(.name == \"${plan_job}\" or .name == \"${apply_job}\") | {(.name): .conclusion}] | add // {}")"
  plan="$(jq -r --arg j "${plan_job}" '.[$j] // empty' <<<"${state}")"
  apply="$(jq -r --arg j "${apply_job}" '.[$j] // empty' <<<"${state}")"
  if [ "${plan}" = "success" ] && { [ "${apply}" = "success" ] || [ "${apply}" = "skipped" ]; }; then
    echo "${sha}"
    exit 0
  fi
done <<<"${runs}"
