# Renders tflint's JSON output for the terraform-tflint action. Used by lint.sh with
#   jq -r -L <report-lib> --arg mode <mode> --arg prefix <path from the repository root> -f report.jq
# and, for the modes that need them, --argjson rules <rules.json>, --argjson budget <bytes> and --arg open <true|false>.
# Modes:
#   log               one line per finding, for the job log
#   annotations       a workflow command per finding (the first 50), and a notice when there are more
#   error-annotations a workflow command per error tflint ran into
#   errors            the text of those errors
#   error-count       how many
#   counts            "1 error, 2 warnings"
#   table             the findings grouped by rule: Severity | Rule | Count | Where
#   findings          a fold with every finding (within the budget), only when a rule has more than three
#   guidance          why each rule matters and how to fix it, once per rule
include "report-lib";

def level: if . == "error" then "error" elif . == "notice" then "notice" else "warning" end;
def order: if . == "error" then 0 elif . == "warning" then 1 else 2 end;
def where: ($prefix + .range.filename) + ":" + (.range.start.line | tostring);
def loc_cell: where | clip_bytes(300) | md_code_cell;
def msg_cell: clip_bytes(600) | md_cell;
def link_url: gsub("\\)"; "%29") | gsub(" "; "%20");
def strip_ansi: gsub("\u001b\\[[0-9;]*m"; "");
def err_text: (if .range then "\(.range.filename):\(.range.start.line): " else "" end) + (.message | strip_ansi);
def rules_in($issues): reduce $issues[] as $i ([]; if any(.[]; .name == $i.rule.name) then . else . + [$i.rule] end);

(.issues // []) as $unsorted
| ($unsorted | sort_by([(.rule.severity | order), .range.filename, .range.start.line])) as $issues
| if $mode == "log" then
    $issues[] | "\(.range.filename):\(.range.start.line):\(.range.start.column): \(.rule.severity | ascii_upcase) - \(.message) (\(.rule.name))"
  elif $mode == "annotations" then
    ($issues[:50][] | "::\(.rule.severity | level) file=\($prefix + .range.filename | ann_prop),line=\(.range.start.line),endLine=\(.range.end.line),title=\("tflint " + .rule.name | ann_prop)::\(.message | ann_msg)"),
    (if ($issues | length) > 50 then "::notice::tflint: \(($issues | length) - 50) more findings are not annotated; the job summary lists them" else empty end)
  elif $mode == "error-annotations" then
    (.errors // [])[] | "::error" + (if .range then " file=\($prefix + .range.filename | ann_prop),line=\(.range.start.line)" else "" end) + "::\(err_text | ann_msg)"
  elif $mode == "errors" then
    (.errors // [])[] | err_text
  elif $mode == "error-count" then
    (.errors // []) | length
  elif $mode == "counts" then
    [ ("error", "warning", "notice") as $s
      | ($issues | map(select((.rule.severity | level) == $s)) | length) as $n
      | select($n > 0)
      | "\($n) \(if $n == 1 then $s else $s + "s" end)" ] | join(", ")
  elif $mode == "findings" then
    if any(($issues | group_by(.rule.name))[]; length > 3) then
      ($issues | map("| \(.rule.severity | md_cell) | \(.rule.name | md_code_cell) | \(loc_cell) | \(.message | msg_cell) |")) as $rows
      | ($rows | fit_rows(($ARGS.named.budget // 100000) - 400)) as $fit
      | "<details\(if ($ARGS.named.open // "false") == "true" then " open" else "" end)><summary>Findings (\($issues | length))</summary>",
        "",
        (if $fit.n < $fit.total then showing($fit.n; $fit.total; "findings"; "The job log has every finding."), "" else empty end),
        "| Severity | Rule | Location | Message |",
        "| --- | --- | --- | --- |",
        $rows[:$fit.n][],
        "",
        "</details>"
    else empty end
  elif $mode == "table" then
    "| Severity | Rule | Count | Where |",
    "| --- | --- | --- | --- |",
    (rules_in($issues)[] as $r
      | ($issues | map(select(.rule.name == $r.name))) as $g
      | "| \($r.severity | md_cell) | \($r.name | md_code_cell) | \($g | length) | "
        + (if ($g | length) == 1 then "\($g[0] | loc_cell): \($g[0].message | msg_cell)"
           else ($g[:3] | map(loc_cell) | join(", ")) + (if ($g | length) > 3 then " and \(($g | length) - 3) more" else "" end) end)
        + " |")
  else
    "**Why it matters and how to fix**",
    "",
    (rules_in($issues)[] | . as $r
      | ($ARGS.named.rules[$r.name] // null) as $note
      | "- \($r.name | md_code) ([rule docs](\($r.link // "" | link_url)))",
        (if $note then "  - Why: \($note.why)", "  - Fix: \($note.fix)" else "  - See the rule documentation." end))
  end
