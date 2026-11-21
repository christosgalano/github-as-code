#!/usr/bin/env bash
# Shared helpers for the reports of the Terraform actions. Not an action: scripts source it.
# Compatible with bash 3.2.
#
#   source "$(dirname "${BASH_SOURCE[0]}")/../report-lib/report-lib.sh"
#
# What lives here is what every report needs and each destination escapes differently:
#   - UTF-8 byte budgets: RL_SUMMARY_BUDGET for a composed job-summary report, RL_COMMENT_BUDGET for a complete pull
#     request comment. They are ceilings: a report that is smaller stays smaller.
#   - rl_clean: output made fit to show (no colour codes, control characters, invalid UTF-8 or runner grouping lines).
#   - rl_fence, rl_block, rl_output_fold: fenced output that cannot be closed early by what it holds.
#   - rl_clip: whole lines that fit a byte budget, counted.
#   - rl_ann_prop, rl_ann_msg: the annotation property and message escapes. rl_md_text, rl_md_cell, rl_md_code,
#     rl_md_code_cell: Markdown text, table cell and inline code. They are different operations on purpose.
# The same escapes for jq are in report-lib.jq (jq -L "$(rl_jq_dir)", then include "report-lib";).

# shellcheck disable=SC2034 # read by the scripts that source this file
RL_SUMMARY_BUDGET=400000
# shellcheck disable=SC2034
RL_COMMENT_BUDGET=60000
RL_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

rl_jq_dir() { printf '%s' "${RL_LIB_DIR}"; }

rl_bytes() { # <string>: its length in UTF-8 bytes
  printf '%s' "$1" | wc -c | tr -d ' '
}

rl_file_bytes() { # <file>
  wc -c <"$1" | tr -d ' '
}

# Annotation escapes (https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-commands).
rl_ann_msg() { # <text>: for the part after ::
  local s="$1"
  s="${s//\%/%25}"
  s="${s//$'\r'/%0D}"
  s="${s//$'\n'/%0A}"
  printf '%s' "${s}"
}
rl_ann_prop() { # <text>: for file=, title= and the other properties
  local s
  s="$(rl_ann_msg "$1")"
  s="${s//:/%3A}"
  s="${s//,/%2C}"
  printf '%s' "${s}"
}

# Markdown escapes. The same text needs a different one in each place, so they are not one function.
rl_md_text() { # <text>: plain text in a paragraph
  printf '%s' "$1" | jq -Rrs -L "${RL_LIB_DIR}" 'include "report-lib"; md_text'
}
rl_md_cell() { # <text>: plain text in a table cell (one line, pipes escaped)
  printf '%s' "$1" | jq -Rrs -L "${RL_LIB_DIR}" 'include "report-lib"; md_cell'
}
rl_md_code() { # <text>: inline code, with a delimiter longer than any backtick run inside
  printf '%s' "$1" | jq -Rrs -L "${RL_LIB_DIR}" 'include "report-lib"; md_code'
}
rl_md_code_cell() { # <text>: inline code in a table cell
  printf '%s' "$1" | jq -Rrs -L "${RL_LIB_DIR}" 'include "report-lib"; md_code_cell'
}

# Output made fit to show, stdin to stdout: invalid UTF-8 dropped, colour codes and other control characters removed
# (tabs and newlines stay), and the lines the runner would read as grouping commands (::group::, ::endgroup::,
# ::stop-commands::<token>, ::<token>::) dropped.
rl_clean() {
  { iconv -c -f UTF-8 -t UTF-8 2>/dev/null || true; } \
    | awk '
        { gsub(/\033\[[0-9;?]*[A-Za-z]/, "") }
        /^::(group|endgroup|stop-commands)::/ { next }
        /^::[0-9a-f]+::$/ { next }
        { print }' \
    | tr -d '\000-\010\013-\037\177'
}

# The code fence for a file: backticks, one more than the longest run in it, at least three.
rl_fence() { # <file>
  awk '
    { s = $0
      while (match(s, /`+/)) { if (RLENGTH > m) m = RLENGTH; s = substr(s, RSTART + RLENGTH) } }
    END { n = m + 1; if (n < 3) n = 3; f = ""; for (i = 0; i < n; i++) f = f "`"; print f }' "$1"
}

# A fenced block of a file, to stdout. <lang> is optional.
rl_block() { # <file> [lang]
  local fence
  fence="$(rl_fence "$1")"
  printf '%s%s\n' "${fence}" "${2:-}"
  cat "$1"
  [ -z "$(tail -c1 "$1")" ] || echo
  printf '%s\n' "${fence}"
}

# The lines of <infile> that fit <budget> bytes, whole, to <outfile>; prints "<shown> <total>" (lines). <mode> head
# keeps the first lines, tail the last ones. A line longer than the whole budget is cut at a character boundary, so
# something is always shown when there is anything.
rl_clip() { # <head|tail> <budget> <infile> <outfile>
  local counts
  counts="$(LC_ALL=C awk -v mode="$1" -v budget="$2" -v out="$4" '
    { line[NR] = $0 }
    END {
      used = 0; first = 1; last = 0
      if (mode == "tail") {
        i = NR
        while (i >= 1) { n = length(line[i]) + 1; if (used + n > budget) break; used += n; i-- }
        first = i + 1; last = NR
        if (last < first && NR > 0) { line[NR] = substr(line[NR], length(line[NR]) - budget + 2); first = NR; last = NR }
      } else {
        i = 1
        while (i <= NR) { n = length(line[i]) + 1; if (used + n > budget) break; used += n; i++ }
        last = i - 1
        if (last < 1 && NR > 0) { line[1] = substr(line[1], 1, budget - 1); last = 1 }
      }
      printf "" > out
      for (j = first; j <= last; j++) print line[j] >> out
      close(out)
      shown = (last >= first) ? last - first + 1 : 0
      print shown, NR
    }' "$3")"
  # A cut can leave half a character at the end (or the start, for tail).
  if [ -s "$4" ]; then
    iconv -c -f UTF-8 -t UTF-8 "$4" >"$4.utf8" 2>/dev/null || true
    mv "$4.utf8" "$4"
  fi
  printf '%s' "${counts}"
}

# "Showing 3 of 40 findings. The job log has the rest."
rl_showing() { # <shown> <total> <noun> [where]
  printf 'Showing %s of %s %s.%s' "$1" "$2" "$3" "${4:+ $4}"
}

# Appends a fold of captured output to <report>, within <budget> bytes counting everything the fold adds: the
# <details> markup, the fence and the omission notice. Sets RL_USED (bytes appended), so call it directly, not in
# $( ).
#   <title>  short noun for the summary line ("Full output")
#   <open>   true | false
#   <where>  what to say about the rest ("The job log has the full output."); empty for nothing
#   <mode>   head | tail: which lines to keep when the output does not fit
#   <file>   the output (cleaned here; it must already be redacted)
# When not even a few lines fit, it appends one plain line saying the output was left out.
rl_output_fold() { # <report> <title> <open> <where> <budget> <mode> <file>
  local report="$1" title="$2" open="$3" where="$4" budget="$5" mode="$6" file="$7"
  local tmp clipped counts shown total fence overhead room notice attr head tail noun
  RL_USED=0
  tmp="$(mktemp)"
  clipped="$(mktemp)"
  rl_clean <"${file}" >"${tmp}"
  if [ ! -s "${tmp}" ]; then
    rm -f "${tmp}" "${clipped}"
    return 0
  fi
  attr=""
  [ "${open}" != "true" ] || attr=" open"
  noun="lines"
  [ "${mode}" != "tail" ] || noun="lines (the last ones)"
  # The longest possible fence and notice, so the reserve is enough whatever is cut.
  fence="$(rl_fence "${tmp}")"
  notice="$(rl_showing 99999999 99999999 "${noun}" "${where}")"
  head="<details${attr}><summary>${title}</summary>"$'\n\n'
  tail=$'\n</details>\n'
  overhead=$(($(rl_bytes "${head}${tail}${notice}") + 2 * (${#fence} + 8) + 8))
  room=$((budget - overhead))
  if [ "${room}" -lt 200 ]; then
    rm -f "${tmp}" "${clipped}"
    notice="${title} left out: the size budget is used up.${where:+ ${where}}"$'\n'
    if [ "$(rl_bytes "${notice}")" -le "${budget}" ]; then
      printf '%s' "${notice}" >>"${report}"
      # shellcheck disable=SC2034 # read by the caller
      RL_USED="$(rl_bytes "${notice}")"
    fi
    return 0
  fi
  counts="$(rl_clip "${mode}" "${room}" "${tmp}" "${clipped}")"
  shown="${counts% *}"
  total="${counts#* }"
  {
    printf '%s' "${head}"
    if [ "${shown}" -lt "${total}" ]; then
      printf '%s\n\n' "$(rl_showing "${shown}" "${total}" "${noun}" "${where}")"
    fi
    rl_block "${clipped}" text
    printf '%s' "${tail}"
  } >"${tmp}.out"
  cat "${tmp}.out" >>"${report}"
  # shellcheck disable=SC2034 # read by the caller
  RL_USED="$(rl_file_bytes "${tmp}.out")"
  rm -f "${tmp}" "${tmp}.out" "${clipped}"
}
