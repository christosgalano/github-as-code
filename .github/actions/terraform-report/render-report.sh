#!/usr/bin/env bash
# Renders a Terraform plan or apply log as Markdown for the job summary and a pull request comment.
#
# In:  ENVIRONMENT, PHASE (plan|apply), TF_COMMAND, LOG_PATH (ANSI-stripped output), OUTCOME, EXIT_CODE,
#      REFUSED (apply only: true when the apply was refused or never started, so no Terraform apply ran; the log then
#      holds the reason: line 1 "The saved plan was not applied.", line 2 the reason, the rest is detail),
#      EXTRA_MARKDOWN_PATH (optional), REPORT_DIR (default RUNNER_TEMP), GITHUB_STEP_SUMMARY, GITHUB_OUTPUT.
#      For the apply group only (not inputs of the action): HEADING_LEVEL (3, or 4 for a child report) and SUMMARY_BUDGET
#      (bytes this report may take in the job summary, default RL_SUMMARY_BUDGET).
# Out: report-path (whole report, also appended to the job summary), comment-path (the same report within the
#      pull request comment budget, with the commit and run footer) and note-path (one redacted line: the reason of a
#      refusal, else the first error; empty when there is none) in GITHUB_OUTPUT.
#
# Both copies say the same facts (verdict, warnings, counts); only the detail differs, within the byte budgets of
# report-lib.sh. The log is only read. The plan file is never opened or printed.
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../report-lib/report-lib.sh"

: "${ENVIRONMENT:?}" "${PHASE:?}" "${TF_COMMAND:?}" "${LOG_PATH:?}" "${OUTCOME:?}" "${EXIT_CODE:?}"
extra_markdown_path="${EXTRA_MARKDOWN_PATH:-}"
refused="${REFUSED:-false}"
report_dir="${REPORT_DIR:-${RUNNER_TEMP:-.}}"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
output_file="${GITHUB_OUTPUT:-/dev/null}"
summary_budget="${SUMMARY_BUDGET:-${RL_SUMMARY_BUDGET}}"
comment_budget="${RL_COMMENT_BUDGET}"
level="${HEADING_LEVEL:-3}"

tool=terraform

case "${PHASE}" in
  plan | apply) ;;
  *)
    echo "::error::terraform-report: phase must be plan or apply, got '${PHASE}'" >&2
    exit 2
    ;;
esac
[ "${PHASE}" = "apply" ] || refused=false

safe_env="$(printf '%s' "${ENVIRONMENT}" | tr -c 'A-Za-z0-9._-' '_')"
mkdir -p "${report_dir}"
report="${report_dir}/terraform-report-${safe_env}-${PHASE}.md"
comment_report="${report_dir}/terraform-report-${safe_env}-${PHASE}-comment.md"
work="$(mktemp -d "${report_dir}/terraform-report-work.XXXXXX")"
trap 'rm -rf "${work}"' EXIT
# report-lib makes its scratch files with mktemp: keep them beside the report, and remove them with it.
export TMPDIR="${work}"

# The values of the variables named in TERRAFORM_REDACT_ENV (github-app-token adds GITHUB_TOKEN) are blanked out of
# everything published below: the log, the command, the name and any extra section. The runner masks them in logs only; a
# comment or job summary is built from these files, and Terraform can echo a value that is not marked sensitive. Values
# come from this step's own environment, line by line (a multi-line key is masked per line). The AWS session credentials
# a role login (cloud-login) exports are blanked out as well. Longest values first, so a short secret inside a longer one does not
# leave the tail of the long one behind.
redact_names="${TERRAFORM_REDACT_ENV:-}${AWS_SECRET_ACCESS_KEY:+ AWS_SECRET_ACCESS_KEY}${AWS_SESSION_TOKEN:+ AWS_SESSION_TOKEN}"
redact() {
  if [ -z "${redact_names# }" ]; then
    cat
    return 0
  fi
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
    }'
}

# The log, redacted and then made fit to show (no colour codes, control characters or runner grouping lines).
clog="${work}/log"
if [ -f "${LOG_PATH}" ]; then redact <"${LOG_PATH}" | rl_clean >"${clog}"; else : >"${clog}"; fi
env_name="$(printf '%s' "${ENVIRONMENT}" | redact)"
command_text="$(printf '%s' "${TF_COMMAND}" | redact | rl_clean)"
extra="${work}/extra.md"
: >"${extra}"
if [ -n "${extra_markdown_path}" ] && [ -s "${extra_markdown_path}" ]; then redact <"${extra_markdown_path}" | rl_clean >"${extra}"; fi

# plan: exit 0 = no changes, 2 = changes. apply: 0 = success.
ok=false
if [ "${OUTCOME}" = "success" ]; then
  if [ "${PHASE}" = "plan" ]; then
    if [ "${EXIT_CODE}" = "0" ] || [ "${EXIT_CODE}" = "2" ]; then ok=true; fi
  elif [ "${EXIT_CODE}" = "0" ]; then
    ok=true
  fi
fi
[ "${refused}" != "true" ] || ok=false

# "1 change", "2 changes".
count() { if [ "$1" -eq 1 ]; then echo "1 $2"; else echo "$1 $2s"; fi; }

# --- what is in the log -----------------------------------------------------------------------------------------------

rows="${work}/rows" # one line per resource: a diff marker (+ - !, or a blank) and the text
stats="${work}/stats"
: >"${rows}"
: >"${stats}"
errors_dir="${work}/errors"
warnings_dir="${work}/warnings"

# Plan: one row per resource action in the actions block (after "Terraform will perform the following actions:"; the
# drift section before it says "has changed", not what will happen). A replacement is one resource with two operations;
# an import, a move or a forget carries its annotation on the same row. Reads and moves are not in Terraform's totals.
plan_rows() {
  local marker=0
  if grep -q '^Terraform will perform the following actions:' "${clog}"; then marker=1; fi
  awk -v rows="${rows}" -v stats="${stats}" -v marker="${marker}" '
    function flush(   t, m) {
      if (kind == "") { imp = ""; mv = ""; return }
      t = text
      if (imp != "") { t = t " (imported from " imp ")"; if (kind != "import") c["import"]++ }
      if (mv != "") t = t " (moved from " mv ")"
      c[kind]++
      m = "!"
      if (kind == "create" || kind == "import") m = "+"
      if (kind == "destroy") m = "-"
      if (kind == "read") m = " "
      print m addr " " t > rows
      n++
      kind = ""; imp = ""; mv = ""
    }
    BEGIN { on = (marker == 0) }
    /^Terraform will perform the following actions:/ { on = 1; next }
    on && /^  # \(imported from / { imp = $0; sub(/^  # \(imported from /, "", imp); sub(/\)$/, "", imp); next }
    on && /^  # \(moved from /    { mv = $0; sub(/^  # \(moved from /, "", mv); sub(/\)$/, "", mv); next }
    on && /^  # / {
      flush()
      line = $0
      sub(/^  # /, "", line)
      if (line ~ / will be created$/)                      { kind = "create"; text = "will be created"; sub(/ will be created$/, "", line) }
      else if (line ~ / will be destroyed$/)               { kind = "destroy"; text = "will be destroyed"; sub(/ will be destroyed$/, "", line) }
      else if (line ~ / will be updated in-place$/)        { kind = "update"; text = "will be updated in-place"; sub(/ will be updated in-place$/, "", line) }
      else if (line ~ / is tainted, so must be replaced$/) { kind = "replace"; text = "is tainted, so must be replaced"; sub(/ is tainted, so must be replaced$/, "", line) }
      else if (line ~ / must be replaced$/)                { kind = "replace"; text = "must be replaced"; sub(/ must be replaced$/, "", line) }
      else if (line ~ / will be replaced, as requested$/)  { kind = "replace"; text = "will be replaced, as requested"; sub(/ will be replaced, as requested$/, "", line) }
      else if (line ~ / will be imported$/)                { kind = "import"; text = "will be imported"; sub(/ will be imported$/, "", line) }
      else if (line ~ / will be read during apply$/)       { kind = "read"; text = "will be read during apply"; sub(/ will be read during apply$/, "", line) }
      else if (line ~ / will no longer be managed by Terraform/) {
        kind = "forget"; p = index(line, " will no longer be managed by Terraform"); text = substr(line, p + 1); line = substr(line, 1, p - 1)
      }
      else if (line ~ / has moved to /) {
        kind = "move"; p = index(line, " has moved to "); text = substr(line, p + 1); line = substr(line, 1, p - 1)
      }
      if (kind != "") addr = line
      next
    }
    END {
      flush()
      split("create update destroy replace import forget read move", kinds, " ")
      for (p = 1; p <= 8; p++) print kinds[p] "=" (c[kinds[p]] + 0) > stats
    }' "${clog}"
}

# Apply: the resources Terraform reports as done, then the ones that failed, with the error title and the first line of
# the API error, so a failed create or update is as visible as a success. Every pattern allows leading blanks, and a
# resource is listed once even when an error is printed twice.
apply_rows() {
  {
    sed -nE \
      -e 's/^(.+): Creation complete after .*/+\1 created/p' \
      -e 's/^(.+): Destruction complete after .*/-\1 destroyed/p' \
      -e 's/^(.+): Modifications complete after .*/!\1 updated in-place/p' \
      -e 's/^(.+): Import complete.*/+\1 imported/p' \
      "${clog}" || true
    awk '
      /^[ \t]*│ Error: /                  { title = $0; sub(/^[ \t]*│ Error: /, "", title); code = ""; next }
      /^[ \t]*│   with .*,$/              { addr = $3; sub(/,$/, "", addr); next }
      /^[ \t]*│ [A-Za-z]+\.[A-Za-z]+: /   { if (code == "") { code = $2; sub(/:$/, "", code) } }
      /^[ \t]*╵/                          { if (addr != "") print "-" addr " FAILED: " title (code != "" ? " (" code ")" : ""); addr = "" }
    ' "${clog}" | awk '!seen[$0]++' || true
  } | sed '/^$/d' >"${rows}"
}

if [ "${PHASE}" = "plan" ]; then plan_rows; else apply_rows; fi
row_count="$(grep -c . "${rows}" || true)"
failed_rows="$(grep -c ' FAILED: ' "${rows}" || true)"
st() { sed -n "s/^$1=//p" "${stats}" | tail -1; }
row_kind_count() { grep -c "$1" "${rows}" || true; }

# Terraform's framed warnings and errors (╷ ... ╵), without the frame, so they are not buried in the full output. Each is
# one file; a block printed twice is kept once.
framed() { # <Warning|Error> <dir>: block files 1..N in <dir>, the count in <dir>/count and the first title in <dir>/title
  mkdir -p "$2"
  awk -v kind="$1" -v dir="$2" '
    /^[ \t]*╷/ { inblock = 1; buf = ""; has = 0; first = ""; next }
    inblock && /^[ \t]*╵/ {
      if (has && !seen[buf]++) {
        n++
        printf "%s", buf > (dir "/" n)
        close(dir "/" n)
        if (n == 1) print first > (dir "/title")
      }
      inblock = 0; next
    }
    inblock {
      line = $0; sub(/^[ \t]*│ ?/, "", line); buf = buf line "\n"
      if (!has && index(line, kind ": ") == 1) { has = 1; first = substr(line, length(kind) + 3) }
    }
    END { print n + 0 > (dir "/count"); close(dir "/count") }' "${clog}"
  [ -f "$2/count" ] || echo 0 >"$2/count"
}
framed Warning "${warnings_dir}"
warning_count="$(cat "${warnings_dir}/count")"
framed Error "${errors_dir}"
error_count="$(cat "${errors_dir}/count")"
error_title=""
[ ! -f "${errors_dir}/title" ] || error_title="$(sed -n 1p "${errors_dir}/title")"
if [ "${error_count}" -eq 0 ] && [ "${ok}" != "true" ] && [ "${refused}" != "true" ]; then
  # Output without Terraform's frame (an old Terraform): the lines that say Error.
  { grep -E '^[ 	]*(Error: |ERRO\[|ERROR )' "${clog}" || true; } | awk '!seen[$0]++ && ++n <= 50' >"${work}/bare-errors"
  if [ -s "${work}/bare-errors" ]; then
    n=0
    while IFS= read -r line; do
      n=$((n + 1))
      printf '%s\n' "${line}" >"${errors_dir}/${n}"
    done <"${work}/bare-errors"
    error_count="${n}"
    error_title="$(sed -n 1p "${work}/bare-errors" | sed -E 's/^[ 	]*(Error: |ERRO\[[0-9]*\] |ERROR )//')"
  fi
fi

# The totals Terraform printed, to check the list against.
plan_line="$({ grep -E '^Plan: ' "${clog}" || true; } | tail -1)"
apply_line="$({ grep -E '^Apply complete! ' "${clog}" || true; } | tail -1)"
no_changes_line="$({ grep -E '^No changes\.' "${clog}" || true; } | tail -1)"
tot_add=-1 tot_change=-1 tot_destroy=-1 tot_import=-1 tot_forget=-1
totals_of() { # <line>: sets tot_*
  local n word
  while read -r n word; do
    case "${word}" in
      add | added) tot_add="${n}" ;;
      change | changed) tot_change="${n}" ;;
      destroy | destroyed) tot_destroy="${n}" ;;
      import | imported) tot_import="${n}" ;;
      forget | forgotten) tot_forget="${n}" ;;
    esac
  done < <(printf '%s\n' "$1" | { grep -oE '[0-9]+ (to )?(add|change|destroy|import|forget|added|changed|destroyed|imported|forgotten)' || true; } | sed 's/ to / /')
}

# --- the verdict --------------------------------------------------------------------------------------------------------

verdict=""
reason_line=""
next_line=""
callout=""
incomplete=""
breakdown=""
title_text=""
# One redacted line for a caller that lists reports (the apply group's table): the reason of a refusal, else the first error.
note_text="$(printf '%s' "${error_title:0:300}" | rl_clean)"
if [ -n "${error_title}" ]; then
  title_text="${note_text}"
  title_text="${title_text%.}"
  title_text="$(rl_md_text "${title_text}")"
fi

if [ "${refused}" = "true" ]; then
  verdict="Failed: apply refused, nothing was applied for this root."
  reason="$(sed -n 2p "${clog}")"
  reason="$(printf '%s' "${reason:0:600}" | rl_clean)"
  note_text="${reason}"
  if [ -n "${reason}" ]; then
    reason_line="Reason: $(rl_md_text "${reason}")"
  else
    reason_line="Reason: the apply step stopped before Terraform ran. The job log has the cause."
  fi
  next_line="Next: fix the cause, then run the workflow again from the start (Re-run all jobs) so a new plan is made and approved."
elif [ "${PHASE}" = "plan" ]; then
  if [ "${ok}" = "true" ]; then
    if [ -n "${plan_line}" ]; then
      verdict="Passed: plan has ${plan_line#Plan: }"
    elif [ -n "${no_changes_line}" ] || [ "${EXIT_CODE}" = "0" ]; then
      verdict="Passed: no changes. The infrastructure matches the configuration."
    else
      verdict="Passed: plan has changes, but Terraform printed no resource totals."
    fi
  else
    if [ "${OUTCOME}" = "cancelled" ]; then
      verdict="Failed: plan was cancelled (exit code ${EXIT_CODE})."
    elif [ -n "${title_text}" ]; then
      verdict="Failed: plan failed (exit code ${EXIT_CODE}): ${title_text}."
    else
      verdict="Failed: plan failed (exit code ${EXIT_CODE})."
    fi
    next_line="Next: fix the cause and run the workflow again."
  fi
else
  if [ "${ok}" = "true" ]; then
    if [ -n "${apply_line}" ]; then
      verdict="Passed: applied ${apply_line#Apply complete! Resources: }"
      verdict="${verdict%.}."
    elif [ -n "${no_changes_line}" ]; then
      verdict="Passed: no changes to apply."
    else
      verdict="Passed: apply finished (exit code ${EXIT_CODE}), Terraform printed no resource totals."
    fi
  else
    done_rows=$((row_count - failed_rows))
    if [ "${OUTCOME}" = "cancelled" ]; then
      verdict="Failed: apply was cancelled while it ran (exit code ${EXIT_CODE}). It may be partly applied."
    else
      verdict="Failed: apply failed after starting (exit code ${EXIT_CODE})"
      [ -z "${title_text}" ] || verdict="${verdict}: ${title_text}"
      if [ "${row_count}" -gt 0 ]; then
        verdict="${verdict}. $(count "${done_rows}" change) completed, ${failed_rows} failed."
      else
        verdict="${verdict}. The output lists no completed or failed changes: check what was applied in the full output."
      fi
    fi
    next_line="Next: the completed changes stay applied, and a failed resource may exist and may be recorded or tainted in the state. Read the error, fix the cause, then run the workflow again from the start (Re-run all jobs, not only failed jobs) so a fresh plan is made and approved. Do not run the old saved plan again."
  fi
fi

# What the list can and cannot say. Destroys and replacements are counted from the list.
if [ "${PHASE}" = "plan" ] && [ "${ok}" = "true" ] && [ "${row_count}" -gt 0 ]; then
  destroy_count="$(st destroy)"
  replace_count="$(st replace)"
  warn=""
  if [ "${destroy_count}" -gt 0 ] && [ "${replace_count}" -gt 0 ]; then
    warn="This plan destroys $(count "${destroy_count}" resource) and replaces $(count "${replace_count}" resource). A replacement destroys the resource and creates it again."
  elif [ "${destroy_count}" -gt 0 ]; then
    warn="This plan destroys $(count "${destroy_count}" resource)."
  elif [ "${replace_count}" -gt 0 ]; then
    warn="This plan replaces $(count "${replace_count}" resource): each is destroyed and created again."
  fi
  [ -z "${warn}" ] || callout="> [!WARNING]"$'\n'"> ${warn} Check them before you approve."
fi
if [ "${ok}" = "true" ] && { [ -n "${plan_line}" ] || [ -n "${apply_line}" ]; }; then
  if [ "${PHASE}" = "plan" ]; then
    totals_of "${plan_line}"
    have_add=$(($(st create) + $(st replace)))
    have_change="$(st update)"
    have_destroy=$(($(st destroy) + $(st replace)))
    c_import="$(st import)"
    c_forget="$(st forget)"
  else
    totals_of "${apply_line}"
    have_add="$(row_kind_count ' created$')"
    have_change="$(row_kind_count ' updated in-place$')"
    have_destroy="$(row_kind_count ' destroyed$')"
    c_import="$(row_kind_count ' imported$')"
    c_forget=0
  fi
  mismatch=""
  if [ "${tot_add}" -ge 0 ] && [ "${tot_add}" -ne "${have_add}" ]; then mismatch="${mismatch}, ${tot_add} to add but ${have_add} listed"; fi
  if [ "${tot_change}" -ge 0 ] && [ "${tot_change}" -ne "${have_change}" ]; then mismatch="${mismatch}, ${tot_change} to change but ${have_change} listed"; fi
  if [ "${tot_destroy}" -ge 0 ] && [ "${tot_destroy}" -ne "${have_destroy}" ]; then mismatch="${mismatch}, ${tot_destroy} to destroy but ${have_destroy} listed"; fi
  if [ "${tot_import}" -ge 0 ] && [ "${tot_import}" -ne "${c_import}" ]; then mismatch="${mismatch}, ${tot_import} to import but ${c_import} listed"; fi
  if [ "${tot_forget}" -ge 0 ] && [ "${tot_forget}" -ne "${c_forget}" ]; then mismatch="${mismatch}, ${tot_forget} to forget but ${c_forget} listed"; fi
  if [ -n "${mismatch}" ]; then
    incomplete="The list of changes may be incomplete: Terraform counts ${mismatch#, }."
    if [ "${PHASE}" = "plan" ]; then incomplete="${incomplete} Read the full output before you approve."; else incomplete="${incomplete} Read the full output."; fi
  fi
fi
if [ -n "${incomplete}" ]; then
  if [ -n "${callout}" ]; then callout="${callout}"$'\n>\n'"> ${incomplete}"; else callout="> [!WARNING]"$'\n'"> ${incomplete}"; fi
fi

# A line over the changes: how many resources, by action. Terraform's totals count a replacement as one add and one
# destroy, and leave out reads, moves and forgets, so the list counts resources, not those totals.
if [ "${PHASE}" = "plan" ] && [ "${row_count}" -gt 0 ]; then
  parts=""
  add_part() { if [ "$1" -gt 0 ]; then parts="${parts}, $1 $2"; fi; }
  add_part "$(st create)" "to create"
  add_part "$(st update)" "to update"
  add_part "$(st replace)" "to replace"
  add_part "$(st destroy)" "to destroy"
  add_part "$(st import)" "to import"
  add_part "$(st forget)" "to forget (not destroyed)"
  add_part "$(st read)" "to read"
  add_part "$(st move)" "moved"
  breakdown="$(count "${row_count}" resource): ${parts#, }."
  if [ "$(st replace)" -gt 0 ]; then breakdown="${breakdown} A replacement is one resource, and counts as one add and one destroy in Terraform's totals."; fi
elif [ "${PHASE}" = "apply" ] && [ "${row_count}" -gt 0 ] && [ "${failed_rows}" -gt 0 ]; then
  breakdown="$((row_count - failed_rows)) completed, ${failed_rows} failed."
fi

# --- the top of the report: the same in the summary and the comment ---------------------------------------------------------

marker="<!-- terraform-report:${ENVIRONMENT}:${PHASE} -->"
hashes=""
i=0
while [ "${i}" -lt "${level}" ]; do
  hashes="${hashes}#"
  i=$((i + 1))
done
heading="${hashes} ${tool} ${PHASE}: $(rl_md_code "${env_name}")"
top="${work}/top.md"
{
  printf '%s\n' "${marker}"
  printf '%s\n\n' "${heading}"
  printf '%s\n\n' "${verdict}"
  [ -z "${reason_line}" ] || printf '%s\n\n' "${reason_line}"
  [ -z "${next_line}" ] || printf '%s\n\n' "${next_line}"
  [ -z "${callout}" ] || printf '%s\n\n' "${callout}"
} >"${top}"

# --- folds, within a byte budget --------------------------------------------------------------------------------------------

# Writes one fold to <out>: <details>, an optional line, the notice when something is left out, the content fenced, the
# closing tag.
write_fold() { # <out> <title> <open> <pre> <notice> <content-file> <lang>
  local out="$1" attr=""
  [ "$3" != "true" ] || attr=" open"
  {
    printf '<details%s><summary>%s</summary>\n\n' "${attr}" "$2"
    [ -z "$4" ] || printf '%s\n\n' "$4"
    [ -z "$5" ] || printf '%s\n\n' "$5"
    rl_block "$6" "$7"
    printf '\n</details>\n\n'
  } >"${out}"
}

# What a fold costs besides its content: the tags, the line above, the longest notice and both fences.
fold_overhead() { # <title> <pre> <notice-sample> <content-file> <lang>
  local fence
  fence="$(rl_fence "$4")"
  echo $(($(rl_bytes "<details open><summary>$1</summary>") + $(rl_bytes "$2") + $(rl_bytes "$3") + 2 * (${#fence} + ${#5} + 2) + 24))
}

# A fold of the lines of <src>: the first ones, the last ones, or (prio) the failures and destroys first. <out> stays
# empty when the budget is used up; FOLD_LEFT_OUT is then a plain sentence for the report.
fold_lines() { # <out> <budget> <title> <open> <pre> <noun> <where> <mode> <src> <lang>
  local out="$1" budget="$2" title="$3" open="$4" pre="$5" noun="$6" where="$7" mode="$8" src="$9" lang="${10}"
  local overhead room size counts clipped sample note="" order="Failures and destructive changes come first."
  : >"${out}"
  FOLD_LEFT_OUT=""
  [ -s "${src}" ] || return 0
  size=$(($(rl_file_bytes "${src}") + 1))
  sample="$(rl_showing 99999999 99999999 "${noun}" "${where} ${order}")"
  overhead="$(fold_overhead "${title}" "${pre}" "${sample}" "${src}" "${lang}")"
  room=$((budget - overhead))
  if [ "${room}" -lt 200 ]; then
    FOLD_LEFT_OUT="${title} left out: the size budget is used up. ${where}"
    return 0
  fi
  clipped="${work}/clipped"
  if [ "${size}" -gt "${room}" ] && [ "${mode}" = "prio" ]; then
    # Failures first, then destroys and replacements, then the rest, each in its order.
    awk '
      { line[NR] = $0
        p = 2
        if (index($0, " FAILED: ") > 0) p = 0
        else if (substr($0, 1, 1) == "-" || $0 ~ / must be replaced$/ || $0 ~ / will be replaced, as requested$/) p = 1
        prio[NR] = p }
      END { for (p = 0; p <= 2; p++) for (i = 1; i <= NR; i++) if (prio[i] == p) print line[i] }' "${src}" >"${work}/prio.rows"
    counts="$(rl_clip head "${room}" "${work}/prio.rows" "${clipped}")"
    note="$(rl_showing "${counts% *}" "${counts#* }" "${noun}" "${where} ${order}")"
  elif [ "${size}" -gt "${room}" ]; then
    counts="$(rl_clip "${mode}" "${room}" "${src}" "${clipped}")"
    note="$(rl_showing "${counts% *}" "${counts#* }" "${noun}" "${where}")"
  else
    counts="$(rl_clip head "${room}" "${src}" "${clipped}")"
  fi
  write_fold "${out}" "${title}" "${open}" "${pre}" "${note}" "${clipped}" "${lang}"
}

# The same for blocks (Terraform's errors, several lines each): whole blocks that fit, in order. When not even the first
# fits, the first one is cut.
fold_blocks() { # <out> <budget> <title> <dir> <count> <noun> <where> <lang>
  local out="$1" budget="$2" title="$3" dir="$4" total="$5" noun="$6" where="$7" lang="$8"
  local all="${work}/blocks.all" shown_file="${work}/blocks.shown" overhead room used=0 shown=0 i size note="" sample
  : >"${out}"
  FOLD_LEFT_OUT=""
  [ "${total}" -gt 0 ] || return 0
  : >"${all}"
  i=1
  while [ "${i}" -le "${total}" ]; do
    cat "${dir}/${i}" >>"${all}"
    i=$((i + 1))
  done
  sample="$(rl_showing 99999999 99999999 "${noun}" "${where}")"
  overhead="$(fold_overhead "${title}" "" "${sample}" "${all}" "${lang}")"
  room=$((budget - overhead))
  if [ "${room}" -lt 200 ]; then
    FOLD_LEFT_OUT="${title} left out: the size budget is used up. ${where}"
    return 0
  fi
  : >"${shown_file}"
  i=1
  while [ "${i}" -le "${total}" ]; do
    size=$(($(rl_file_bytes "${dir}/${i}") + 1))
    [ $((used + size)) -le "${room}" ] || break
    {
      [ "${shown}" -eq 0 ] || echo
      cat "${dir}/${i}"
    } >>"${shown_file}"
    used=$((used + size))
    shown=$((shown + 1))
    i=$((i + 1))
  done
  if [ "${shown}" -eq 0 ]; then
    rl_clip head "${room}" "${dir}/1" "${shown_file}" >/dev/null
    note="Showing 1 of ${total} ${noun}, and the first one is cut. ${where}"
  elif [ "${shown}" -lt "${total}" ]; then
    note="$(rl_showing "${shown}" "${total}" "${noun}" "${where}")"
  fi
  write_fold "${out}" "${title}" true "" "${note}" "${shown_file}" "${lang}"
}

# --- composing one copy of the report ---------------------------------------------------------------------------------------

run_url=""
if [ -n "${GITHUB_RUN_ID:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then
  run_url="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
fi

compose() { # <summary|comment> <budget> <out>
  local kind="$1" budget="$2" out="$3" d where footer="" sha avail share used cmd full_open mode show_full w i
  d="${work}/c.${kind}"
  mkdir -p "${d}"
  if [ "${kind}" = "comment" ]; then
    where="The job summary of the workflow run has the rest."
    [ -z "${run_url}" ] || where="The job summary of the [workflow run](${run_url}) has the rest."
    # The comment is read on the pull request, where the commit and the run are not obvious. That includes the apply
    # comment, which lands on the merged pull request from a push run. The job summary has them already.
    if [ "${GITHUB_EVENT_NAME:-}" = "pull_request" ] || { [ "${PHASE}" = "apply" ] && [ -n "${GITHUB_RUN_ID:-}" ]; }; then
      sha="${GITHUB_SHA:-}"
      footer="<sub>Commit ${sha:0:8} · [workflow run](${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-})</sub>"
    fi
  else
    where="The job log has the full output."
  fi
  avail=$((budget - $(rl_file_bytes "${top}") - $(rl_bytes "${footer}") - 4))
  for w in errors changes warnings extra full; do : >"${d}/${w}"; done

  # 1. The cause of a failure, whole blocks, up to half of what is left.
  if [ "${error_count}" -gt 0 ]; then
    fold_blocks "${d}/errors" $((avail / 2)) "Errors (${error_count})" "${errors_dir}" "${error_count}" errors "${where}" text
    if [ -n "${FOLD_LEFT_OUT}" ]; then printf '%s\n\n' "${FOLD_LEFT_OUT}" >"${d}/errors"; fi
    avail=$((avail - $(rl_file_bytes "${d}/errors")))
  fi

  # 2. The changes, failures and destroys first when they do not all fit.
  if [ "${row_count}" -gt 0 ] && [ "${refused}" != "true" ]; then
    fold_lines "${d}/changes" $((avail * 65 / 100)) "Changes (${row_count})" true "${breakdown}" changes "${where}" prio "${rows}" diff
    if [ -n "${FOLD_LEFT_OUT}" ]; then printf '%s\n\n' "${FOLD_LEFT_OUT}" >"${d}/changes"; fi
    avail=$((avail - $(rl_file_bytes "${d}/changes")))
  fi

  # 3. Terraform's own warnings.
  if [ "${warning_count}" -gt 0 ]; then
    : >"${d}/warn.txt"
    i=1
    while [ "${i}" -le "${warning_count}" ]; do
      [ "${i}" -eq 1 ] || echo >>"${d}/warn.txt"
      cat "${warnings_dir}/${i}" >>"${d}/warn.txt"
      i=$((i + 1))
    done
    rl_output_fold "${d}/warnings" "Warnings (${warning_count})" true "${where}" $((avail * 30 / 100)) head "${d}/warn.txt"
    printf '\n' >>"${d}/warnings"
    avail=$((avail - $(rl_file_bytes "${d}/warnings")))
  fi

  # 4. An extra section from the caller, whole or not at all: it is Markdown of its own.
  if [ -s "${extra}" ]; then
    used=$(($(rl_file_bytes "${extra}") + 2))
    share=$((avail / 3))
    if [ "${used}" -le "${share}" ]; then
      {
        cat "${extra}"
        echo
      } >"${d}/extra"
    else
      printf 'An additional section of %s bytes is left out: it does not fit the size budget of this report. The job log of the step has what it checked.\n\n' "${used}" >"${d}/extra"
    fi
    avail=$((avail - $(rl_file_bytes "${d}/extra")))
  fi

  # 5. The full output: the whole of it for a plan under review or a failure, from the end when it failed (the error is
  # there), with what is left. A refusal shows only the detail after its reason.
  show_full=false
  if [ "${refused}" = "true" ]; then
    sed '1,2d' "${clog}" >"${d}/full.src"
    [ ! -s "${d}/full.src" ] || show_full=true
  else
    if [ "${ok}" != "true" ] || { [ "${PHASE}" = "plan" ] && { [ "${row_count}" -gt 0 ] || [ "${EXIT_CODE}" = "2" ]; }; }; then show_full=true; fi
    if [ "${show_full}" = "true" ]; then
      # The "Saved the plan to ... terraform apply" trailer is dropped: an approval report should not invite a local apply.
      { grep -vE 'Reading\.\.\.|Read complete after|Refreshing state\.\.\.|Still (creating|modifying|destroying)\.\.\.' "${clog}" || true; } \
        | sed '/^Saved the plan to:/,$d' >"${d}/full.src"
      [ -s "${d}/full.src" ] || cp "${clog}" "${d}/full.src"
    fi
  fi
  if [ "${show_full}" = "true" ]; then
    cmd=""
    if [ "${refused}" != "true" ]; then
      cmd="Command: $(rl_md_code "${command_text:0:500}")"$'\n\n'
    fi
    full_open=false
    if [ "${ok}" != "true" ] && { [ "${error_count}" -eq 0 ] || [ "${refused}" = "true" ]; }; then full_open=true; fi
    mode="head"
    if [ "${ok}" != "true" ] && [ "${refused}" != "true" ]; then mode="tail"; fi
    rl_output_fold "${d}/full" "Full output" "${full_open}" "${where}" $((avail - $(rl_bytes "${cmd}"))) "${mode}" "${d}/full.src"
    if [ -s "${d}/full" ]; then
      printf '%s' "${cmd}" | cat - "${d}/full" >"${d}/full.out"
      mv "${d}/full.out" "${d}/full"
    fi
  fi

  {
    cat "${top}"
    cat "${d}/errors" "${d}/changes" "${d}/warnings" "${d}/extra" "${d}/full"
    [ -z "${footer}" ] || printf '\n%s\n' "${footer}"
  } >"${out}"
  # Nothing above can exceed the budget by design; if a bug or an oversized top part ever does, say so plainly
  # instead of publishing something a comment would refuse.
  if [ "$(rl_file_bytes "${out}")" -gt "${budget}" ]; then
    {
      printf '%s\n' "${marker}"
      printf '%s\n\n' "${heading}"
      printf '%s\n\n' "${verdict}"
      printf 'The details are left out: this report does not fit its size budget. %s\n' "${where}"
      [ -z "${footer}" ] || printf '\n%s\n' "${footer}"
    } >"${out}"
  fi
}

compose summary "${summary_budget}" "${report}"
compose comment "${comment_budget}" "${comment_report}"

note_file="${report_dir}/terraform-report-${safe_env}-${PHASE}-note.txt"
printf '%s\n' "${note_text}" | tr '\t\n' '  ' | sed 's/ *$//' >"${note_file}"

cat "${report}" >>"${summary_file}"
{
  echo "report-path=${report}"
  echo "comment-path=${comment_report}"
  echo "note-path=${note_file}"
} >>"${output_file}"
