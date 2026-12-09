#!/usr/bin/env bash
# Prints, one per line, the roots whose apply waits for approval: a run of terraform.yml on the given branch that is waiting, and
# the `<root>-apply` environments it waits on (reviewed mode, docs/operations/pipeline.md#deployment-modes). The nightly drift job
# gives them to scripts/drift-report.sh, so a merge that waits overnight for approval is "changes pending approval", not drift.
# Reads only, with GH_TOKEN (actions: read on this repository). Prints nothing when no run waits; exits non-zero when the runs
# cannot be read, and the caller then treats every root's changes as drift.
#
# Usage: scripts/pending-approval.sh <owner/repo> <branch>
set -euo pipefail

usage="usage: pending-approval.sh <owner/repo> <branch>"
repo="${1:?$usage}"
branch="${2:?$usage}"

branch_encoded="$(jq -rn --arg branch "$branch" '$branch | @uri')"
runs="$(gh api "repos/${repo}/actions/workflows/terraform.yml/runs?branch=${branch_encoded}&status=waiting&per_page=50" \
  --jq '.workflow_runs[] | select(.event == "push" or .event == "workflow_dispatch") | .id')"

envs=""
for id in $runs; do
  waiting="$(gh api "repos/${repo}/actions/runs/${id}/pending_deployments" --jq '.[].environment.name')"
  envs+="${waiting}"$'\n'
done
sed -nE 's/^(identity|repos|org)-apply$/\1/p' <<<"$envs" | sort -u
