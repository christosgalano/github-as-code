# The job summary of terraform-lint-and-test, as parts that lint-and-test.sh puts together within one byte budget.
#   jq -r -s -L <report-lib> --arg part <part> --arg fmt_validate <true|false> --arg tflint <true|false> --arg tests <true|false>
#      --arg threshold <minimum failure severity or ""> --argjson rules <terraform-tflint/rules.json> --argjson budget <bytes>
#      [--argjson inline_max 25] -f summary.jq
# Input: one object per directory: {dir, exists, fmt, init, validate, tflint, tflint_findings, test, failed, prefix, issues}.
# A check that did not run has the value "-"; the results are passed, failed, error or skipped (test is skipped for a
# directory without tests; init failed means validate was skipped for that reason).
# Parts:
#   head       the heading, the one verdict and the directory/tool matrix. One column per enabled tool, whatever the outcome.
#              Up to inline_max directories are all shown (failing first); with more, only those that failed.
#   inventory  a closed fold with every directory, for more than inline_max directories
#   findings   the tflint findings of all directories: by rule (why it matters and how to fix, once), and every finding in a fold
# Every part keeps within its budget and says how much it shows (Showing N of M); the totals are always complete.
include "report-lib";

def cap: (.[:1] | ascii_upcase) + .[1:];
def plural($n; $one; $many): "\($n) \(if $n == 1 then $one else $many end)";
def sev: if . == "error" then 0 elif . == "warning" then 1 else 2 end;
def is_bad: (.exists | not) or ([.fmt, .init, .validate, .tflint, .test] | any(. == "failed" or . == "error")) or .failed;
def rank: if is_bad then 0 elif .tflint_findings > 0 then 1 else 2 end;
def dir_cell: .dir | clip_bytes(200) | md_code_cell;
def status: if . == "-" then "Skipped" else cap end;

def tflint_cell:
  (.tflint | status) as $s
  | if .tflint_findings > 0 and .tflint != "-" then "\($s) (\(plural(.tflint_findings; "finding"; "findings")))" else $s end;
def cell($k):
  if $k == "fmt" then .fmt | status
  elif $k == "validate" then (if .init == "failed" then "Failed (init)" else .validate | status end)
  elif $k == "tflint" then tflint_cell
  else (if .test == "skipped" then "Skipped (no tests)" else .test | status end) end;
def title($k): {fmt: "terraform fmt", validate: "terraform validate", tflint: "tflint", test: "terraform test"}[$k];
def row($cols): . as $d
  | if .exists then "| \(dir_cell) | \($cols | map(. as $k | $d | cell($k)) | join(" | ")) |"
    else "| \(dir_cell) | \(["Error (not found)"] + ($cols[1:] | map("Skipped")) | join(" | ")) |" end;
def header($cols): "| Directory | \($cols | map(title(.)) | join(" | ")) |", "| --- |\($cols | map(" --- |") | join(""))";
def counts($issues):
  [ ("error", "warning", "notice") as $s
    | ($issues | map(select(.rule.severity == $s or ($s == "notice" and .rule.severity != "error" and .rule.severity != "warning"))) | length) as $n
    | select($n > 0)
    | "\($n) \(if $n == 1 then $s else $s + "s" end)" ] | join(", ");

$ARGS.named as $a
| ($a.part // "head") as $part
| ($a.fmt_validate // "true") as $fmt_validate
| ($a.tflint // "true") as $tflint_on
| ($a.tests // "true") as $tests_on
| ($a.threshold // "") as $threshold
| ($a.budget // 100000) as $budget
| ($a.inline_max // 25) as $inline_max
| ([(if $fmt_validate == "true" then "fmt", "validate" else empty end), (if $tflint_on == "true" then "tflint" else empty end), (if $tests_on == "true" then "test" else empty end)]) as $cols
| length as $n
| (map(select(is_bad)) | length) as $bad_n
| (sort_by(rank)) as $sorted
| ([.[].issues[]] | length) as $total
| if $part == "head" then
    (map(select(is_bad))) as $bad
    | ([.[].issues[]]) as $issues
    | ($sorted | if $n > $inline_max then map(select(rank < 1)) else . end) as $shown
    | ($shown | map(row($cols))) as $rows
    | ($rows | fit_rows($budget - 600)) as $fit
    | "### lint-and-test",
      "",
      (if $bad_n == 1 then "Failed: 1 \(if $n == 1 then "directory" else "of \($n) directories" end) failed (\($bad[0].dir | clip_bytes(100) | md_code))."
       elif $bad_n > 1 then "Failed: \($bad_n) of \($n) directories failed\(if $bad_n <= 5 then " (\($bad | map(.dir | clip_bytes(100) | md_code) | join(", ")))" else "" end)."
       elif $total > 0 then "Passed: \(plural($n; "directory"; "directories")) checked; \(plural($total; "tflint finding"; "tflint findings")) (\(counts($issues))), none at or above the failure threshold\(if $threshold != "" then " (\($threshold))" else "" end)."
       else "Passed: \(plural($n; "directory"; "directories")) checked, no findings." end),
      (if any(.[]; .tflint == "failed") then
         "",
         (if $threshold == "" then "To fail only on errors, set tflint-minimum-failure-severity: error. Which rules run is set in .tflint.hcl."
          else "tflint fails on findings at \($threshold) or above. Which rules run is set in .tflint.hcl." end)
       else empty end),
      (if ($rows | length) > 0 then
         "", header($cols), $rows[:$fit.n][],
         (if $fit.n < $fit.total then "", showing($fit.n; $fit.total; "directories"; "The job log has every directory.") else empty end)
       else empty end),
      (if $n > $inline_max then
         "",
         (if ($rows | length) == 0 then "Every directory passed every check that ran. " else "The other directories passed every check that ran. " end)
         + "All \($n) are listed in the fold All \($n) directories checked, below."
       else empty end),
      ([ (if $fmt_validate != "true" then "terraform fmt and terraform validate" else empty end),
         (if $tflint_on != "true" then "tflint" else empty end),
         (if $tests_on != "true" then "terraform test" else empty end) ]
       | if length > 0 then "", "Not run: \(join(", ")) (turned off by the workflow)." else empty end)
  elif $part == "inventory" then
    if $n <= $inline_max then empty
    elif $budget < 700 then "The inventory of all \($n) directories is left out: the size budget is used up. The job log has every directory."
    else
      ($sorted | map(row($cols))) as $rows
      | ($rows | fit_rows($budget - 500)) as $fit
      | "<details><summary>All \($n) directories checked</summary>",
        "",
        (if $fit.n < $fit.total then showing($fit.n; $fit.total; "directories"; "The job log has every directory."), "" else empty end),
        header($cols),
        $rows[:$fit.n][],
        "",
        "</details>"
    end
  else
    if $total == 0 then empty
    else
      ([ .[] | . as $d | .issues[] | . + {dir: $d.dir, prefix: $d.prefix} ]) as $issues
      # Rules by severity, then the most frequent first.
      | ($issues | group_by(.rule.name) | sort_by([(.[0].rule.severity | sev), -length, .[0].rule.name])) as $groups
      | ($issues | sort_by([(.rule.severity | sev), .dir, .range.filename, .range.start.line])) as $ordered
      | ($ordered | map("| \(.rule.severity | md_cell) | \(.rule.name | md_code_cell) | \(.prefix + .range.filename + ":" + (.range.start.line | tostring) | clip_bytes(300) | md_code_cell) | \(.message | clip_bytes(600) | md_cell) |")) as $rows
      | ($groups | map("| \(.[0].rule.severity | md_cell) | \(.[0].rule.name | md_code_cell) | \(length) | \(map(.dir) | unique | length) |")) as $table
      | ($groups | map(.[0].rule) | map(. as $r | ($a.rules[$r.name] // null) as $note
          | "- \($r.name | md_code) ([rule docs](\($r.link // "" | gsub("\\)"; "%29") | gsub(" "; "%20"))))",
            (if $note then "  - Why: \($note.why)", "  - Fix: \($note.fix)" else "  - See the rule documentation." end)) | flatten) as $why
      | (($table | map(utf8bytelength + 1) | add) + ($why | map(utf8bytelength + 1) | add) + 400) as $fixed
      | ($rows | fit_rows($budget - $fixed - 500)) as $fit
      | (any(.[]; .tflint == "failed")) as $failing
      | "#### tflint: findings",
        "",
        "| Severity | Rule | Findings | Directories |",
        "| --- | --- | --- | --- |",
        $table[],
        "",
        "<details\(if $failing then " open" else "" end)><summary>Findings (\($total))</summary>",
        "",
        (if $fit.n < $fit.total then showing($fit.n; $fit.total; "findings"; "The job log has every finding."), "" else empty end),
        "| Severity | Rule | Location | Message |",
        "| --- | --- | --- | --- |",
        $rows[:$fit.n][],
        "",
        "</details>",
        "",
        "**Why it matters and how to fix**",
        "",
        $why[]
    end
  end
