# Renders Trivy's JSON output (trivy config --format json) for the terraform-trivy action. Used by scan.sh with
#   jq -r -L <report-lib> --arg mode <mode> --arg prefix <scan target path from the repository root, with a trailing />
#      --arg report_only <true|false> -f report.jq
# Modes:
#   log          one line per finding
#   annotations  workflow commands, at most 50, and a notice when there are more
#   counts       "5 findings in 3 checks (4 critical, 1 high)", or "no findings"
#   rows         the rows of the table, one per check, most severe first
#   why          one block per check (why it matters, how to fix); the lines of a block are joined with U+0001
#   locations    every place of every check, as plain lines for a fenced block
# Text from the scan is cut to a safe size and escaped for where it lands (report-lib.jq).
include "report-lib";

def clean: tostring | gsub("\\s+"; " ") | gsub("[[:cntrl:]]"; "");
def flat: clean | sub(" $"; "");
def short: flat | ((try (match("^.{1,300}?[.!?](?=\\s|$)").string) catch null) // (if length > 300 then .[:300] + "…" else . end));
def order: if . == "CRITICAL" then 0 elif . == "HIGH" then 1 elif . == "MEDIUM" then 2 elif . == "LOW" then 3 else 4 end;
def level: if ($report_only == "true") then (if . == "LOW" or . == "UNKNOWN" then "notice" else "warning" end)
  elif . == "CRITICAL" or . == "HIGH" then "error" elif . == "MEDIUM" then "warning" else "notice" end;
def where: "\($prefix + .t):\(.s)";
def count($one; $many): "\(.) \(if . == 1 then $one else $many end)";
def link: if test("^https?://[^\\s()<>]+$") then . else "" end;

[.Results[]? | .Target as $t | (.Misconfigurations // [])[] | select(.Status == "FAIL")
  | {t: ($t | clean), id: (.ID | clean), title: (.Title | clean), why: (.Description // ""), problem: (.Message // ""), fix: (.Resolution // ""),
     sev: (.Severity | clean), url: ((.PrimaryURL // "") | link), res: ((.CauseMetadata.Resource // "") | clean),
     s: (.CauseMetadata.StartLine // 1), e: (.CauseMetadata.EndLine // .CauseMetadata.StartLine // 1)}]
| sort_by([(.sev | order), .t, .s]) as $f
| ($f | group_by(.id)
   | map({id: .[0].id, title: .[0].title, sev: .[0].sev, url: .[0].url, why: .[0].why, fix: .[0].fix, items: .})
   | sort_by([(.sev | order), -(.items | length), .id])) as $groups
| if $mode == "log" then
    $f[] | "\(.sev) \(.id) \(where) \(.res): \(.problem | flat)"
  elif $mode == "annotations" then
    ($f[:50][] | "::\(.sev | level) file=\($prefix + .t | ann_prop),line=\(.s),endLine=\(.e),title=\("Trivy " + .id + ": " + .title | ann_prop)::\(((.problem | flat | sub("\\.$"; "")) + (if .fix != "" then ". " + (.fix | flat) else "" end)) | ann_msg)"),
    (if ($f | length) > 50 then "::notice::Trivy: \(($f | length) - 50) of \($f | length) findings are not annotated (the limit is 50); the job log lists every finding"  else empty end)
  elif $mode == "counts" then
    if ($f | length) == 0 then "no findings"
    else
      ($f | group_by(.sev) | sort_by(.[0].sev | order) | map("\(length) \(.[0].sev | ascii_downcase)") | join(", ")) as $counts
      | "\($f | length | count("finding"; "findings")) in \($groups | length | count("check"; "checks")) (\($counts))"
    end
  elif $mode == "rows" then
    $groups[] | . as $g
    | ($g.items | map(where) | unique) as $places
    | "| \($g.sev | ascii_downcase) | \($g.id | md_code_cell) | \($g.items | length) | "
      + (if ($g.items | length) == 1
         then ($g.items[0] | where | clip_bytes(500) | md_code_cell) + (if $g.items[0].res != "" then " " + ($g.items[0].res | clip_bytes(300) | md_code_cell) else "" end)
         else "\($g.items | map(.t) | unique | length | count("file"; "files")): " + ($places[:2] | map(clip_bytes(500) | md_code_cell) | join(", ")) + (if ($places | length) > 2 then " and \(($places | length) - 2) more" else "" end) end)
      + " | "
      + (if ($g.items | length) == 1 then ($g.items[0].problem | flat | clip_bytes(1000) | md_cell) else ($g.title | clip_bytes(300) | md_cell) end)
      + " |"
  elif $mode == "why" then
    $groups[]
    | ["- \(.id | md_code) \(.title | clip_bytes(300) | md_text)" + (if .url != "" then " ([docs](\(.url)))" else "" end)]
      + (if .why != "" then ["  - Why: \(.why | short | md_text)"] else [] end)
      + (if .fix != "" then ["  - Fix: \(.fix | flat | clip_bytes(600) | md_text)"] else [] end)
    | join("\u0001")
  elif $mode == "locations" then
    $groups[] | . as $g
    | "\($g.id) (\($g.items | length))", ($g.items | group_by(where) | map("  \(.[0] | where | clip_bytes(500))" + (if length > 1 then " x\(length)" else "" end))[])
  else error("unknown mode \($mode)")
  end
