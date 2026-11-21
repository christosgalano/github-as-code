# The report of the gate, for gate.sh.
# In (raw lines): <job>\t<result>, one per job.
# Args: name (the heading suffix, may be empty), allow (true or false), link (the run URL, may be empty), budget (bytes).
# Out: one object {md, bad, lines, ann}: the Markdown, how many jobs do not pass, one plain line per job that does not
#      pass (for the log) and the bounded text of the error annotation.
include "report-lib";

def names_max: 5;
def rank_of: {failure: 0, cancelled: 1, none: 2, invalid: 3, skipped: 4};

def classify($allow):
  if .result == "success" then . + {kind: "success"}
  elif .result == "skipped" then
    if $allow then . + {kind: "skipped-ok"} else . + {kind: "skipped", status: "skipped, not allowed"} end
  elif .result == "failure" then . + {kind: "failure", status: "failure"}
  elif .result == "cancelled" then . + {kind: "cancelled", status: "cancelled"}
  elif .result == "" then . + {kind: "none", status: "no result"}
  else . + {kind: "invalid", status: "invalid result value '\(.result | clip_bytes(40))'"} end;

def plural($n; $one; $many): if $n == 1 then $one else $many end;
def jobs($n): "\($n) \(plural($n; "job"; "jobs"))";
def name_list($names; $limit):
  ($names[:$limit] | join(", ")) + (if ($names | length) > $limit then ", and \(($names | length) - $limit) more" else "" end);

[inputs | split("\t") | {name: .[0], result: (.[1] // "")}] as $all
| ($allow == "true") as $allowed
| [$all[] | classify($allowed)] as $rows
| ([$rows[] | select(.kind == "success")] | length) as $ok
| [$rows[] | select(.kind == "skipped-ok") | .name] as $skipped_ok
| ($rows | sort_by(.kind as $k | rank_of[$k] // 9) | map(select(.kind != "success" and .kind != "skipped-ok"))) as $bad
| ($bad | length) as $nbad
| ($rows | length) as $total
| (if $name == "" then "### gate" else "### gate: " + ($name | clip_bytes(100) | md_code) end) as $heading
| ([$bad[] | (.name | md_code) + " (" + (.status | md_text) + ")"]) as $labels
| ( if $nbad == 0 then
      if ($skipped_ok | length) == 0 then
        (if $total == 1 then "Passed: the job succeeded." else "Passed: all \($total) jobs succeeded." end)
      elif $ok == 0 then
        "Skipped: " + (if $total == 1 then "the job was skipped" else "all \($total) jobs were skipped" end) + ", which this gate allows."
      else
        "Passed: \($ok) of \($total) jobs succeeded, \($skipped_ok | length) skipped (allowed): " + (name_list($skipped_ok | map(md_code); names_max)) + "."
      end
    else
      "Failed: \($nbad) of \($total) \(plural($total; "job"; "jobs")) did not pass: " + name_list($labels; names_max) + "."
    end ) as $verdict
| ( if $nbad == 0 then []
    else
      [ ( [$ok > 0, ($skipped_ok | length) > 0] | any ) as $others
        | if $others then
            "Other jobs: " + ([ (if $ok > 0 then "\($ok) succeeded" else empty end),
                               (if ($skipped_ok | length) > 0 then "\($skipped_ok | length) skipped (allowed)" else empty end) ] | join(", ")) + "."
          else empty end,
        ( if ([$bad[] | select(.kind == "failure" or .kind == "cancelled")] | length) > 0 then
            "Open the failed jobs of this run: the summary of each says what failed and how to fix it."
          else empty end ),
        ( if ([$bad[] | select(.kind == "skipped")] | length) > 0 then
            "A skipped job does not pass this gate (allow-skipped is false). It did not run: look for an earlier job that failed or a condition that skipped it."
          else empty end ),
        ( if ([$bad[] | select(.kind == "none")] | length) > 0 then
            "A job with no result did not report one to the gate: check that it is in the needs list of the gate job and that the expression passed for it gives its result."
          else empty end ),
        ( if ([$bad[] | select(.kind == "invalid")] | length) > 0 then
            "A result is success, failure, cancelled or skipped: check the results that the caller passes to the gate."
          else empty end ),
        ( if $link != "" then "Run: " + $link else empty end )
      ]
    end ) as $notes
| ([$heading, "", $verdict] + [$notes[] | "", .]) as $head_lines
| (($head_lines | join("\n")) + "\n") as $head
| (if $nbad > names_max then
     ($bad | map("| " + (.name | md_code_cell) + " | " + (.status | md_cell) + " |")) as $rows_md
     | "<details open><summary>Not passing (\($nbad))</summary>\n\n" as $open
     | "\n</details>\n" as $close
     | (showing(99999999; $nbad; "jobs"; "The job log of this step lists every one of them.")) as $notice_max
     | ($budget - ($head | utf8bytelength) - ($open | utf8bytelength) - ($close | utf8bytelength) - ($notice_max | utf8bytelength) - 80) as $room
     | ($rows_md | fit_rows($room)) as $fit
     | "\n" + $open + "| Job | Status |\n| --- | --- |\n" + ($rows_md[:$fit.n] | map(. + "\n") | join(""))
       + (if $fit.n < $nbad then "\n" + showing($fit.n; $nbad; "jobs"; "The job log of this step lists every one of them.") + "\n" else "" end)
       + $close
   else "" end) as $detail
| { md: ($head + $detail),
    bad: $nbad,
    lines: [$bad[] | "\(.name): \(.status)"],
    ann: (name_list([$bad[] | "\(.name) (\(.status))"]; names_max) | ann_msg) }
