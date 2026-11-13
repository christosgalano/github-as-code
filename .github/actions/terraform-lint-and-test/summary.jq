# The one job summary of terraform-lint-and-test. Used by lint-and-test.sh with
#   jq -r -s --argjson rules <terraform-tflint/rules.json> --arg threshold <minimum failure severity or "">
#      --arg fmt_validate <true|false> --arg tflint <true|false> --arg tests <true|false> -f summary.jq
# Input: one object per directory: {dir, exists, fmt, validate, tflint, tflint_findings, tflint_error, test, prefix, issues}.
# A check that did not run has the value "-"; test is "none" for a directory without tests.
# Always printed: the verdict and which checks ran, so a run without findings says what it checked. The table has a row
# only for a directory that failed or has findings, and a column only for a check that has something to say. The list of
# findings is cut at 100 per directory and 1000 in all (the job summary has a size limit); the job log has every one.

def cell: gsub("\\|"; "\\|") | gsub("\n"; " ");
def order: if . == "error" then 0 elif . == "warning" then 1 else 2 end;
def mark: if . == "failed" then "**failed**" else . end;
def count($one; $many): "\(.) \(if . == 1 then $one else $many end)";
def failed: (.exists | not) or .fmt == "failed" or .validate == "failed" or .tflint == "failed" or .test == "failed" or .failed;
def tflint_cell:
  if .tflint == "-" then "-"
  elif .tflint_error then "**failed**, could not run"
  elif .tflint_findings == 0 then .tflint | mark
  else (if .tflint == "failed" then "**failed**, " else "" end) + (.tflint_findings | count("finding"; "findings")) end;
def test_cell: if .test == "none" then "no tests" else .test | mark end;

. as $dirs
| ($dirs | length) as $n
| ($dirs | map(select(failed))) as $bad
| ($dirs | map(select(failed or .tflint_findings > 0))) as $shown
| ($dirs | map(select(.tflint_findings > 0))) as $found
| ([$found[].issues[]] | length) as $total
| ($dirs | map(select(.test == "none")) | length) as $untested
| "### lint-and-test: \($n | count("directory"; "directories"))",
  "",
  (if ($bad | length) > 5 then "Failed: \($bad | length) of \($n) directories. The table shows which check; the details are below."
   elif ($bad | length) > 0 then "Failed: \($bad | length) of \($n): \($bad | map("`\(.dir)`") | join(", ")). The table shows which check; the details are below."
   elif $total > 0 then "Passed. \($total | count("tflint finding"; "tflint findings")) in \($found | length | count("directory"; "directories")), none at or above the failure threshold (\(if $threshold == "" then "any" else $threshold end))."
   else "Passed. No findings." end),
  "",
  # What ran, so that "passed" is not read as more than it is.
  ("Checks: " + ([ (if $fmt_validate == "true" then "terraform fmt", "terraform validate" else empty end),
                   (if $tflint == "true" then "tflint" else empty end),
                   (if $tests != "true" then empty
                    elif $untested == 0 then "terraform test"
                    elif $untested == $n then "terraform test (no directory has tests)"
                    else "terraform test (\($untested) of \($n) directories have no tests)" end) ] | join(", ")) + "."
   + ([ (if $fmt_validate != "true" then "terraform fmt and validate" else empty end),
        (if $tflint != "true" then "tflint" else empty end),
        (if $tests != "true" then "terraform test" else empty end) ]
      | if length > 0 then " Turned off by the calling workflow: " + join(", ") + "." else "" end)),
  (if any($bad[]; .tflint == "failed" and (.tflint_error | not)) then
     "", "tflint: " + (if $threshold == "" then "any finding fails. `tflint-minimum-failure-severity` sets a threshold, and `.tflint.hcl` which rules run."
                   else "findings at \($threshold) or above fail." end)
   else empty end),
  "",
  (if ($shown | length) > 0 then
    # A column only for a check that has something to say: a failure, or findings.
    ([ {key: "fmt", title: "terraform fmt", show: any($shown[]; .fmt == "failed")},
       {key: "validate", title: "terraform validate", show: any($shown[]; .validate == "failed")},
       {key: "tflint", title: "tflint", show: any($shown[]; .tflint == "failed" or .tflint_findings > 0)},
       {key: "test", title: "terraform test", show: any($shown[]; .test == "failed")} ] | map(select(.show))
      | if length == 0 then [{key: "none", title: "Result"}] else . end) as $cols
    | "| Directory | " + ($cols | map(.title) | join(" | ")) + " |",
      "| --- |" + ($cols | map(" --- |") | join("")),
      ($shown[] | . as $d | if .exists
        then "| `\(.dir)` | " + ($cols | map(.key as $k | $d
               | if $k == "tflint" then tflint_cell elif $k == "test" then test_cell
                 elif $k == "none" then "**failed**, see the job log" else .[$k] | mark end) | join(" | ")) + " |"
        else "| `\(.dir)` | **the directory does not exist** |" + ($cols[1:] | map(" |") | join("")) end),
      "",
      ($n - ($shown | length) | if . > 0 then "\(count("other directory"; "other directories")) passed with no findings.", "" else empty end)
   else empty end),
  (if $total > 0 then
    [ $found[] | . as $d | $d.issues[] | . + {dir: $d.dir} ] as $issues
    # Rules by severity, then the most frequent first.
    | ($issues | group_by(.rule.name) | sort_by([(.[0].rule.severity | order), -length, .[0].rule.name]) | map(.[0].rule)) as $seen
    | (reduce $found[] as $d ({left: 1000, out: []};
        ([($d.issues | length), 100, .left] | min) as $take
        | .left -= $take
        | .out += [{dir: $d.dir, all: ($d.issues | length), issues: ($d.issues | sort_by([.range.filename, .range.start.line]) | .[:$take])}])
       | .out) as $listed
    | ($listed | map(.issues | length) | add) as $shown_count
    | "#### tflint findings",
      "",
      "| Severity | Rule | Findings | Directories |",
      "| --- | --- | --- | --- |",
      ($seen[] as $r | ($issues | map(select(.rule.name == $r.name))) as $g
        | "| \($r.severity) | `\($r.name)` | \($g | length) | \($g | map(.dir) | unique | length) |"),
      "",
      "**Why it matters and how to fix**",
      "",
      ($seen[] | . as $r | ($rules[$r.name] // null) as $note
        | "- `\($r.name)` ([rule docs](\($r.link)))",
          (if $note then "  - Why: \($note.why)", "  - Fix: \($note.fix)" else "  - See the rule documentation." end)),
      "",
      (if $shown_count == $total then "<details><summary>All \($total | count("finding"; "findings")), by directory</summary>"
       else "<details><summary>The first \($shown_count) of \($total) findings, by directory (the job log has every finding)</summary>" end),
      "",
      ($listed[] | . as $d
        | if ($d.issues | length) == 0 then "`\($d.dir)`: \($d.all | count("finding"; "findings")), not listed here.", ""
          else
            "`\($d.dir)`",
            "",
            "```text",
            ($d.issues[] | "\(.range.filename):\(.range.start.line): \(.message | cell) (\(.rule.name))"),
            (if ($d.issues | length) < $d.all then "... and \($d.all - ($d.issues | length)) more" else empty end),
            "```",
            ""
          end),
      "</details>",
      ""
   else empty end)
