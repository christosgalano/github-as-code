#!/usr/bin/env bash
# Renders a Terraform plan or apply log as Markdown for the job summary and a pull request comment.
#
# In:  ENVIRONMENT, PHASE (plan|apply), TF_COMMAND, LOG_PATH (ANSI-stripped output), OUTCOME, EXIT_CODE,
#      EXTRA_MARKDOWN_PATH (optional), REPORT_DIR (default RUNNER_TEMP), GITHUB_STEP_SUMMARY, GITHUB_OUTPUT.
# Out: report-path (whole report, also appended to the job summary) and comment-path (capped for a PR comment)
#      in GITHUB_OUTPUT.
#
# The log is only read. The plan file is never opened or printed.
set -euo pipefail

: "${ENVIRONMENT:?}" "${PHASE:?}" "${TF_COMMAND:?}" "${LOG_PATH:?}" "${OUTCOME:?}" "${EXIT_CODE:?}"
extra_markdown_path="${EXTRA_MARKDOWN_PATH:-}"
report_dir="${REPORT_DIR:-${RUNNER_TEMP:-/tmp}}"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
output_file="${GITHUB_OUTPUT:-/dev/null}"

tool=terraform

case "${PHASE}" in
  plan) phase_title="Plan" ;;
  apply) phase_title="Apply" ;;
  *) echo "::error::terraform-report: phase must be plan or apply, got '${PHASE}'" >&2; exit 2 ;;
esac

safe_env="$(printf '%s' "${ENVIRONMENT}" | tr -c 'A-Za-z0-9._-' '_')"
mkdir -p "${report_dir}"
report="${report_dir}/terraform-report-${safe_env}-${PHASE}.md"
comment_report="${report_dir}/terraform-report-${safe_env}-${PHASE}-comment.md"

log="${LOG_PATH}"
[ -f "${log}" ] || : >"${log}"

# The values of the variables named in TERRAFORM_REDACT_ENV (github-app-token adds GITHUB_TOKEN) are blanked out of everything published below. The
# runner masks them in logs only; a comment or job summary is built from this file, and Terraform can echo a value that is not
# marked sensitive. Values come from this step's own environment, line by line (a multi-line key is masked per line).
# The AWS session credentials a role login (cloud-login) exports are blanked out as well. Longest values first, so a short secret inside a
# longer one does not leave the tail of the long one behind.
redact_names="${TERRAFORM_REDACT_ENV:-}${AWS_SECRET_ACCESS_KEY:+ AWS_SECRET_ACCESS_KEY}${AWS_SESSION_TOKEN:+ AWS_SESSION_TOKEN}"
if [ -n "${redact_names# }" ]; then
  redacted="${report_dir}/terraform-report-${safe_env}-${PHASE}-redacted.log"
  awk -v names="${redact_names}" '
    BEGIN {
      n = split(names, list, " ")
      for (i = 1; i <= n; i++) {
        k = split(ENVIRON[list[i]], parts, "\n")
        for (j = 1; j <= k; j++) if (length(parts[j]) >= 4) secrets[++m] = parts[j]
      }
      for (i = 2; i <= m; i++) {          # insertion sort, longest first
        v = secrets[i]
        for (j = i - 1; j >= 1 && length(secrets[j]) < length(v); j--) secrets[j + 1] = secrets[j]
        secrets[j + 1] = v
      }
    }
    {
      line = $0
      for (i = 1; i <= m; i++) {
        out = ""
        while ((p = index(line, secrets[i])) > 0) { out = out substr(line, 1, p - 1) "***"; line = substr(line, p + length(secrets[i])) }
        line = out line
      }
      print line
    }' "${log}" >"${redacted}"
  log="${redacted}"
fi

# plan: exit 0 = no changes, 2 = changes. apply: 0 = success.
ok=false
if [ "${OUTCOME}" = "success" ] && { [ "${EXIT_CODE}" = "0" ] || [ "${EXIT_CODE}" = "2" ]; }; then ok=true; fi

# Summary line, as Terraform printed it.
if [ "${PHASE}" = "plan" ]; then
  summary=$(grep -E '^(Plan: |No changes\.)' "${log}" | tail -1 | sed -E 's/^Plan: /**Plan:** /' || true)
else
  summary=$(grep -E '^Apply complete!' "${log}" | tail -1 | sed -E 's/^Apply complete! /**Apply complete!** /' || true)
fi
if [ "${ok}" != "true" ]; then
  summary="**${phase_title} failed** (exit code ${EXIT_CODE})."
fi
[ -z "${summary}" ] && summary="**No changes.**"

# One line per resource, marked so the diff block colours it:
# + create (green), - destroy (red), ! update or replace (orange).
if [ "${PHASE}" = "plan" ]; then
  diff=$(sed -nE \
    -e 's/^  # (.+) will be created$/+\1 will be created/p' \
    -e 's/^  # (.+) will be destroyed$/-\1 will be destroyed/p' \
    -e 's/^  # (.+) will be updated in-place$/!\1 will be updated in-place/p' \
    -e 's/^  # (.+) must be replaced$/!\1 must be replaced/p' \
    -e 's/^  # (.+) will be replaced, as requested$/!\1 will be replaced, as requested/p' \
    "${log}" || true)
else
  diff=$(sed -nE \
    -e 's/^(.+): Creation complete after .*/+\1 created/p' \
    -e 's/^(.+): Destruction complete after .*/-\1 destroyed/p' \
    -e 's/^(.+): Modifications complete after .*/!\1 updated in-place/p' \
    "${log}" || true)
  # Resources that errored, with the error title and the first line of the API error, so a failed create or
  # update is as visible as a success.
  # Every pattern allows leading blanks, and a resource is listed once even when an error is printed twice.
  failed=$(awk '
    /^[ \t]*│ Error: /                  { title = $0; sub(/^[ \t]*│ Error: /, "", title); code = ""; next }
    /^[ \t]*│   with .*,$/              { addr = $3; sub(/,$/, "", addr); next }
    /^[ \t]*│ [A-Za-z]+\.[A-Za-z]+: /   { if (code == "") { code = $2; sub(/:$/, "", code) } }
    /^[ \t]*╵/                          { if (addr != "") print "-" addr " FAILED: " title (code != "" ? " (" code ")" : ""); addr = "" }
  ' "${log}" | awk '!seen[$0]++' || true)
  [ -n "${failed}" ] && diff=$(printf '%s\n%s' "${diff}" "${failed}" | sed '/^$/d')
fi
# Terraform's framed warnings (╷ ... ╵), without the frame, so they are not buried in the full output. A block is listed once.
warnings=$(awk '
  /^[ \t]*╷/ { inblock = 1; buf = ""; has = 0; next }
  inblock && /^[ \t]*╵/ { if (has && !seen[buf]++) { printf "%s%s", (printed++ ? "\n" : ""), buf }; inblock = 0; next }
  inblock { line = $0; sub(/^[ \t]*│ ?/, "", line); buf = buf line "\n"; if (line ~ /^Warning: /) has = 1 }
' "${log}" || true)
warning_count=$(printf '%s\n' "${warnings}" | grep -c '^Warning: ' || true)
changes=$(printf '%s' "${diff}" | grep -c . || true)
failures=$(printf '%s' "${diff}" | grep -c ' FAILED: ' || true)

# Full output, without the refresh noise before the actions block (plan) or the progress lines (apply).
if [ "${PHASE}" = "plan" ]; then
  # The "Saved the plan to ... terraform apply" trailer is dropped: an approval report should not invite a local apply.
  full=$(sed -nE '/^([ \t]*│ Error|Terraform used the selected|Terraform will perform|No changes\.|Error:)/,$p' "${log}" | sed '/^Saved the plan to:/,$d')
else
  full=$(grep -vE 'Reading\.\.\.|Read complete after|Refreshing state\.\.\.|Still (creating|modifying|destroying)\.\.\.' "${log}" || true)
fi
[ -z "${full}" ] && full=$(cat "${log}")
# Bash substring, not `| head -c`: with pipefail the pipe dies of SIGPIPE on a large plan and aborts the step.
full="${full:0:55000}"

# Failures open the full output, since that is where the error is.
open_full=""
[ "${ok}" != "true" ] && open_full=" open"

# Full output is for reviewing a plan or debugging a failure. A clean apply is already covered by the
# per-resource list.
show_full=false
if [ "${ok}" != "true" ] || { [ "${PHASE}" = "plan" ] && [ "${changes}" -gt 0 ]; }; then show_full=true; fi

# The report body for a given diff list and full output. Called twice: whole for the job summary, capped for the
# pull request comment (GitHub refuses a comment over 65,536 characters).
render() {
  local diff="$1" full="$2" note="$3" label warn="${warnings:0:10000}"
  echo "<!-- terraform-report:${ENVIRONMENT}:${PHASE} -->"
  echo "### ${tool} ${PHASE}: \`${ENVIRONMENT}\`"
  echo
  echo "${summary}"
  echo
  echo '```sh'
  echo "${TF_COMMAND}"
  echo '```'
  echo
  if [ "${warning_count}" -gt 0 ]; then
    echo "<details open><summary>Warnings (${warning_count})</summary>"
    echo
    echo '```text'
    printf '%s\n' "${warn}"
    echo '```'
    echo "</details>"
    echo
  fi
  if [ "${changes}" -gt 0 ]; then
    if [ "${PHASE}" = "apply" ]; then
      label="Applied $((changes - failures)) change(s), ${failures} failed."
    else
      label="Diff of ${changes} change(s)."
    fi
    echo "<details open><summary>${label}</summary>"
    echo
    echo '```diff'
    printf '%s\n' "${diff}"
    echo '```'
    [ -n "${note}" ] && echo "${note}"
    echo "</details>"
    echo
  fi
  if [ "${show_full}" = "true" ]; then
    echo "<details${open_full}><summary>Full ${PHASE} output</summary>"
    echo
    echo '```hcl'
    printf '%s\n' "${full:-no output}"
    echo '```'
    [ -n "${note}" ] && echo "${note}"
    echo "</details>"
  fi
  if [ -n "${extra_markdown_path}" ] && [ -s "${extra_markdown_path}" ]; then
    echo
    cat "${extra_markdown_path}"
  fi
  # The run page already shows commit and run; the PR comment needs them. That includes the apply comment, which
  # lands on the merged pull request from a push run.
  if [ "${GITHUB_EVENT_NAME:-}" = "pull_request" ] || { [ "${PHASE}" = "apply" ] && [ -n "${GITHUB_RUN_ID:-}" ]; }; then
    echo
    echo "<sub>Commit ${GITHUB_SHA:0:8} · [workflow run](${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID})</sub>"
  fi
  return 0
}

render "${diff}" "${full}" "" >"${report}"

# The comment: the diff list cut to 300 lines and the full output to 25,000 characters, with a pointer to the run.
# The job summary has everything.
comment_note=""
comment_diff="${diff}"
if [ "${changes}" -gt 300 ]; then
  comment_diff=$(printf '%s\n' "${diff}" | sed -n '1,300p')
  comment_note="_Cut: the first 300 of ${changes} lines. The whole list is in the job summary of the workflow run._"
fi
comment_full="${full:0:25000}"
if [ "${#full}" -gt 25000 ]; then
  comment_note="${comment_note:-_Cut: the output is longer than a comment allows. The whole output is in the job summary of the workflow run._}"
fi
render "${comment_diff}" "${comment_full}" "${comment_note}" >"${comment_report}"

cat "${report}" >>"${summary_file}"
{
  echo "report-path=${report}"
  echo "comment-path=${comment_report}"
} >>"${output_file}"
