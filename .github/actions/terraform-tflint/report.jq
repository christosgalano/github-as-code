# Renders tflint's JSON output for the terraform-tflint action. Used by lint.sh with
#   jq -r --arg mode <log|annotations|markdown> --arg prefix <path from the repository root> --arg dir <label>
#      --argjson rules <rules.json> -f report.jq
# Modes: log (one line per finding), annotations (workflow commands), markdown (job summary section).

def esc: gsub("%"; "%25") | gsub("\r"; "%0D") | gsub("\n"; "%0A");
def prop: esc | gsub(":"; "%3A") | gsub(","; "%2C");
def cell: gsub("\\|"; "\\|") | gsub("\n"; " ");
def level: if . == "error" then "error" elif . == "notice" then "notice" else "warning" end;
def order: if . == "error" then 0 elif . == "warning" then 1 else 2 end;
def where: ($prefix + .range.filename) as $f | "\($f):\(.range.start.line)";

(.issues // []) | sort_by([(.rule.severity | order), .range.filename, .range.start.line]) as $issues
| if $mode == "log" then
    $issues[] | "\(.range.filename):\(.range.start.line):\(.range.start.column): \(.rule.severity | ascii_upcase) - \(.message) (\(.rule.name))"
  elif $mode == "annotations" then
    ($issues[:50][] | "::\(.rule.severity | level) file=\($prefix + .range.filename | prop),line=\(.range.start.line),endLine=\(.range.end.line),title=\("tflint " + .rule.name | prop)::\(.message | esc)"),
    (if ($issues | length) > 50 then "::notice::tflint: \(($issues | length) - 50) more findings are not annotated; the job summary lists them" else empty end)
  else
    (reduce $issues[] as $i ([]; if any(.[]; .name == $i.rule.name) then . else . + [$i.rule] end)) as $rules_seen
    | "| Severity | Rule | Count | Where |",
      "| --- | --- | --- | --- |",
      ($rules_seen[] as $r
        | ($issues | map(select(.rule.name == $r.name))) as $g
        | "| \($r.severity) | `\($r.name)` | \($g | length) | "
          + (if ($g | length) == 1 then "`\($g[0] | where)`: \($g[0].message | cell)"
             else ($g[:3] | map("`\(where)`") | join(", ")) + (if ($g | length) > 3 then " and \(($g | length) - 3) more" else "" end) end)
          + " |"),
      "",
      (if any(($issues | group_by(.rule.name))[]; length > 3) then
         (if ($issues | length) > 300 then "<details><summary>The first 300 of \($issues | length) findings (the job log has every finding)</summary>"
          else "<details><summary>All \($issues | length) findings</summary>" end), "", "```text",
         ($issues[:300][] | "\(where): \(.message) (\(.rule.name))"),
         (if ($issues | length) > 300 then "... and \(($issues | length) - 300) more" else empty end),
         "```", "</details>", ""
       else empty end),
      "**Why it matters and how to fix**",
      "",
      ($rules_seen[] | . as $r
        | ($rules[$r.name] // null) as $note
        | "- `\($r.name)` ([rule docs](\($r.link)))",
          (if $note then "  - Why: \($note.why)", "  - Fix: \($note.fix)" else "  - See the rule documentation." end))
  end
