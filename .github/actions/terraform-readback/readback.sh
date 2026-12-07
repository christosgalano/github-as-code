#!/usr/bin/env bash
# The read-back of the terraform-readback action: after an apply, a refreshing plan of the same root must propose no change to a
# resource. GitHub can accept a request and keep less than it was sent (a role the provider leaves out on create, a grant or a
# setting something else overrides), and only the next plan would show it. It sees what the root reconciles: what a root ignores
# on purpose (ignore_changes, such as a repository's settings after creation) is not compared. Runs in the Terraform root, with the apply's token and its plan's
# inputs. Changes to outputs alone pass. GitHub settles some writes a moment later, and a read can fail for a moment, so a plan that
# still proposes a change, or that fails, is run again after WAIT seconds, up to ATTEMPTS plans in all; then the step fails and
# names each resource and action, or the plan's exit code. It never writes: the plan takes no lock and is not saved.
#
# Environment: NAME (shown in the report), ATTEMPTS (default 2), WAIT (seconds, default 20), GITHUB_STEP_SUMMARY (optional).
set -euo pipefail

name="${NAME:?NAME is required}"
attempts="${ATTEMPTS:-2}"
wait="${WAIT:-20}"
[[ "${attempts}" =~ ^[1-9][0-9]*$ ]] || { echo "::error::terraform-readback: ATTEMPTS must be a whole number above 0" >&2; exit 2; }
[[ "${wait}" =~ ^[0-9]+$ ]] || { echo "::error::terraform-readback: WAIT must be a whole number of seconds" >&2; exit 2; }

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT
chmod 700 "${tmp}"
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"

attempt=1
while :; do
  echo "::group::terraform plan (read back ${name}, attempt ${attempt} of ${attempts})"
  code=0
  terraform plan -input=false -lock=false -detailed-exitcode -no-color "-out=${tmp}/readback.tfplan" 2>&1 | tee "${tmp}/plan.log" ||
    code=$?
  echo "::endgroup::"
  case "${code}" in
    0)
      changes=""
      ;;
    2)
      if ! terraform show -json "${tmp}/readback.tfplan" >"${tmp}/plan.json" 2>"${tmp}/show.err"; then
        echo "::error::terraform-readback: the read-back plan of ${name} could not be read: $(head -c 300 "${tmp}/show.err")" >&2
        exit 1
      fi
      # Every resource change that is not a no-op or a read, as "address: actions".
      changes="$(jq -r '[.resource_changes[]? | select(.change.actions != ["no-op"] and .change.actions != ["read"])
        | "\(.address): \(.change.actions | join(", "))"] | .[]' "${tmp}/plan.json")"
      ;;
    *)
      if [ "${attempt}" -lt "${attempts}" ]; then
        echo "terraform-readback: the read-back plan of ${name} failed (exit code ${code}); planning again in ${wait}s"
        sleep "${wait}"
        attempt=$((attempt + 1))
        continue
      fi
      echo "::error::terraform-readback: the read-back plan of ${name} failed with exit code ${code}" >&2
      printf '### Read back (%s)\n\nThe read-back plan failed (exit code %s); see the step log.\n' "${name}" "${code}" >>"${summary}"
      exit 1
      ;;
  esac

  if [ -z "${changes}" ]; then
    echo "terraform-readback: GitHub matches what ${name} applied"
    printf '### Read back (%s)\n\nGitHub matches what was applied: a refreshing plan proposes no change to a resource.\n' "${name}" >>"${summary}"
    exit 0
  fi
  if [ "${attempt}" -ge "${attempts}" ]; then break; fi
  echo "terraform-readback: ${name} still differs from GitHub; planning again in ${wait}s"
  sleep "${wait}"
  attempt=$((attempt + 1))
done

count="$(grep -c . <<<"${changes}")"
echo "::error::terraform-readback: after the apply, GitHub does not hold what ${name} applied: ${count} resource change(s) remain. The apply itself succeeded; the next plan proposes these again."
while IFS= read -r line; do echo "::error::terraform-readback: ${line}"; done <<<"${changes}"
{
  printf '### Read back (%s)\n\n' "${name}"
  printf 'The apply succeeded, but a refreshing plan after it still proposes %s resource change(s): GitHub did not keep what was sent,\n' "${count}"
  printf 'or something changed it since. Compare with the apply report, then fix the file or the provider workaround. What remains:\n\n'
  while IFS= read -r line; do printf -- '- `%s`\n' "${line}"; done <<<"${changes}"
} >>"${summary}"
exit 1
