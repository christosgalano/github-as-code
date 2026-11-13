# Renders Trivy's JSON output (trivy config --format json) for the terraform-trivy action. Used by scan.sh with
#   jq -r --arg mode <log|annotations|markdown> --arg prefix <scan target path from the repository root, with a trailing />
#      --arg report_only <true|false> -f report.jq
# Modes: log (one line per finding), annotations (workflow commands), markdown (job summary section).

def esc: gsub("%"; "%25") | gsub("\r"; "%0D") | gsub("\n"; "%0A");
def prop: esc | gsub(":"; "%3A") | gsub(","; "%2C");
def cell: gsub("\\|"; "\\|") | gsub("\n"; " ");
def flat: gsub("\\s+"; " ") | sub(" $"; "");
def short: flat | ((try (match("^.{1,300}?[.!?](?=\\s|$)").string) catch null) // (if length > 300 then .[:300] + "…" else . end));
def order: if . == "CRITICAL" then 0 elif . == "HIGH" then 1 elif . == "MEDIUM" then 2 elif . == "LOW" then 3 else 4 end;
def level: if ($report_only == "true") then (if . == "LOW" or . == "UNKNOWN" then "notice" else "warning" end)
  elif . == "CRITICAL" or . == "HIGH" then "error" elif . == "MEDIUM" then "warning" else "notice" end;
def where: "\($prefix + .t):\(.s)";

[.Results[]? | .Target as $t | (.Misconfigurations // [])[] | select(.Status == "FAIL")
  | {t: $t, id: .ID, title: .Title, why: (.Description // ""), problem: (.Message // ""), fix: (.Resolution // ""),
     sev: .Severity, url: (.PrimaryURL // ""), res: (.CauseMetadata.Resource // ""),
     s: (.CauseMetadata.StartLine // 1), e: (.CauseMetadata.EndLine // .CauseMetadata.StartLine // 1)}]
| sort_by([(.sev | order), .t, .s]) as $f
| if $mode == "log" then
    $f[] | "\(.sev) \(.id) \(where) \(.res): \(.problem)"
  elif $mode == "annotations" then
    ($f[:50][] | "::\(.sev | level) file=\($prefix + .t | prop),line=\(.s),endLine=\(.e),title=\("Trivy " + .id + ": " + .title | prop)::\(((.problem | sub("\\.$"; "")) + (if .fix != "" then ". " + .fix else "" end)) | esc)"),
    (if ($f | length) > 50 then "::notice::Trivy: \(($f | length) - 50) more findings are not annotated; the job summary lists them" else empty end)
  else
    ($f | group_by(.sev) | sort_by(.[0].sev | order) | map("\(length) \(.[0].sev | ascii_downcase)") | join(", ")) as $counts
    | ($f | group_by(.id)
       | map({id: .[0].id, title: .[0].title, sev: .[0].sev, url: .[0].url, why: .[0].why, fix: .[0].fix, items: .})
       | sort_by([(.sev | order), -(.items | length), .id])) as $groups
    | "\($f | length) finding(s) in \($groups | length) check(s): \($counts).",
      "",
      "| Severity | Check | Count | Where |",
      "| --- | --- | --- | --- |",
      ($groups[] | . as $g
        | ($g.items | map(where) | unique) as $places
        | "| \($g.sev | ascii_downcase) | `\($g.id)` | \($g.items | length) | "
          + (if ($g.items | length) == 1 then "`\($g.items[0] | where)` `\($g.items[0].res | cell)`: \($g.items[0].problem | cell)"
             else "\($g.items | map(.t) | unique | length) file(s): " + ($places[:2] | map("`\(.)`") | join(", ")) + (if ($places | length) > 2 then " and \(($places | length) - 2) more" else "" end) end)
          + " |"),
      "",
      (if ($f | length) > ($groups | length) then
         "<details><summary>Every location (\($f | length) findings)</summary>", "", "```text",
         ([$groups[] | . as $g | "\($g.id) (\($g.items | length))", ($g.items | group_by(where) | map("  \(.[0] | where)" + (if length > 1 then " x\(length)" else "" end))[])] | if length > 300 then .[:300] + ["... \(length - 300) more lines; the job log has every finding"] else . end | .[]),
         "```", "</details>", ""
       else empty end),
      "**Why it matters and how to fix**",
      "",
      ($groups[] | "- `\(.id)` \(.title)" + (if .url != "" then " ([docs](\(.url)))" else "" end),
        (if .why != "" then "  - Why: \(.why | short)" else empty end),
        (if .fix != "" then "  - Fix: \(.fix | flat)" else empty end)),
      "",
      "To accept a finding, put `#trivy:ignore:<check id>:exp:<date> <reason>` above the resource."
  end
