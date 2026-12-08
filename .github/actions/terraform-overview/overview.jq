# The overview of a run over many units, as Markdown, for overview.sh.
# In:  {rows: [{name, status, summary, mocks, environment, group}], groups: [{name, units: [{name, apply_environment}]}],
#       not_planned: [{name, reason}], deploy, destroy, plan_result, budget, where}
#      status is changes, no-changes, deferred, failed or missing (no status record). groups are the apply groups that
#      this run applies, units in the order the apply job takes them: the first unit's environment is the one the group
#      job waits on. not_planned are the units the run leaves out on purpose, each with the caller's reason (Markdown).
#      budget is the most bytes the report may take; where says where the rest of a cut table is.
# Out: one section: heading, verdict, notes, the planned apply order of each group, a table of the units that need a
#      look (failed, cancelled, no record, deferred, destructive, changes) and the units without changes as a collapsed
#      list. Whole rows only; whatever is left out is counted ("Showing N of M units").
include "report-lib";

def units($n): "\($n) unit\(if $n == 1 then "" else "s" end)";
def count($s): [.rows[] | select(.status == $s)] | length;
def name_list($names; $limit):
  ($names[:$limit] | join(", ")) + (if ($names | length) > $limit then ", and \(($names | length) - $limit) more" else "" end);
def counts:
  if (.summary | test("^Plan: ")) then
    ([.summary | scan("([0-9]+) to (add|change|destroy|import|forget)")] | map({(.[1]): (.[0] | tonumber)}) | add)
  else null end;
def destructive: .status == "changes" and ((counts // {}) | (.destroy // 0) > 0);
def plan_cell:
  (counts) as $c
  | if $c == null then (.summary | clip_bytes(300) | md_cell)
    else
      "+\($c.add // 0) ~\($c.change // 0) " + (if ($c.destroy // 0) > 0 then "**-\($c.destroy)**" else "-0" end)
      + (if ($c.import // 0) > 0 then " import \($c.import)" else "" end)
      + (if ($c.forget // 0) > 0 then " forget \($c.forget)" else "" end)
    end;

. as $in
| ($in.rows | length) as $total
| ($in | count("changes")) as $changes
| ($in | count("no-changes")) as $same
| ($in | count("deferred")) as $deferred
| ($in | count("failed")) as $failed
| ($in | count("policy-failed")) as $policy_failed
| ($in | count("missing")) as $missing
| ([$in.rows[] | select(destructive)]) as $destructive
| ([$in.rows[] | select(.mocks and .status == "changes")] | length) as $mocks
| ($in.deploy and $in.plan_result == "success" and $missing == 0 and $failed == 0 and $policy_failed == 0) as $applies
| (if $in.destroy then "destroy" else "plan" end) as $what
| ([$in.rows[] | select(.group != "")] | length > 0) as $has_groups
| ([($in.groups // [])[] | {key: .name, value: (.units[0].apply_environment // "")}] | from_entries) as $group_env
# The environment that the apply job of a unit waits on: a group member's job is its group's, so the group's first unit.
| def env_of: if .group != "" then ($group_env[.group] // .environment) else .environment end;
  ( $in.rows
    | map(select(.status != "no-changes")
          | . + {label: (if .status == "policy-failed" then "Policy failed"
                         elif .status == "failed" then "Failed"
                         elif .status == "missing" then (if $in.plan_result == "cancelled" then "Cancelled" else "No record" end)
                         elif .status == "deferred" then "Deferred"
                         elif destructive then "Destroys"
                         else "Changes" end)})
    | sort_by(.label | {Failed: 0, "Policy failed": 0, Cancelled: 1, "No record": 2, Deferred: 3, Destroys: 4, Changes: 5}[.]) ) as $shown
| (if $total == 1 then "the plan succeeded" else "all \($total) plans succeeded" end) as $plans_ok
| "### \($what): \(units($total))" as $heading
| ( if $total == 0 then
      "Skipped: no units in this run, so nothing was planned."
    elif $in.plan_result == "cancelled" then
      "Failed: the plan jobs were cancelled\(if $in.deploy then ", so nothing is applied" else "" end). \(if $failed > 0 then "\(units($failed)) reported a failed plan before that. " else "" end)Start a new run."
    elif $policy_failed > 0 then
      "Failed: policy rejected the plan for \(units($policy_failed)).\(if $failed > 0 then " Planning failed for \(units($failed))." else "" end)\(if $in.deploy then " Nothing is applied." else "" end) See the affected plan jobs."
    elif $in.plan_result != "success" or $failed > 0 then
      "Failed: \(if $failed > 0 then "the plan of \(units($failed)) failed" elif $in.plan_result == "failure" then "a plan job failed" else "the plan jobs ended as \($in.plan_result | md_text)" end)\(if $in.deploy then ", so nothing is applied" else "" end). The summary of each failed plan job of this run says why."
    elif $missing > 0 then
      "Failed: \(units($missing)) left no record of the plan\(if $in.deploy then ", so nothing is applied" else "" end). Start a new run."
    elif $in.deploy and $deferred > 0 then
      "Failed: \(units($deferred)) deferred, so this run ends as failed. \(if $changes > 0 then "\(units($changes)) with changes \(if $changes == 1 then "is" else "are" end) still applied, each after the approval of its environment." else "No other unit has changes to apply." end)"
    elif $in.deploy then
      ( if $changes == 0 then "Passed: \($plans_ok) and no unit has changes. Nothing to apply."
        else "Passed: \($plans_ok). \(units($changes)) to apply, each after the approval of its environment."
          + (if $same > 0 then " The \(units($same)) without changes need\(if $same == 1 then "s" else "" end) no approval." else "" end) end )
    elif $changes == 0 then
      "Passed: \($plans_ok) and no unit has changes."
    else
      "Passed: \($plans_ok). \(units($changes)) with changes\(if $same > 0 then ", \($same) without" else "" end)."
    end ) as $verdict
| ( [ ( if $in.deploy and $in.plan_result == "success" and $deferred > 0 then
          "A deferred plan used mock outputs. Once the real dependency outputs are available, choose \"Re-run all jobs\" to make a fresh plan."
        elif ($in.deploy | not) and $mocks > 0 then
          "\(units($mocks)) plan\(if $mocks == 1 then "s" else "" end) with mock outputs: the unit it reads from has never been applied. After the merge such a unit is deferred until that unit is applied, then planned again."
        else empty end ),
        ( if $applies and $changes > 0 then "Read the plan of each unit in its plan job before approving: a passed plan is not an approved one." else empty end ),
        ( if $in.deploy | not then "Plans only: nothing is applied and no approval is asked." else empty end ),
        ( ($in.not_planned // [])[] | "Not planned in this run: " + (.name | clip_bytes(100) | md_code) + ". " + (.reason | clip_bytes(500)) ),
        ( if $applies and ([$in.rows[] | select(.status == "changes" and env_of == "")] | length) > 0 then
            "A unit with changes has no apply_environment: its apply is refused, because an apply without an environment would run without an approval."
          else empty end ) ]
  ) as $notes
| ( if ($destructive | length) > 0 then
      ($destructive | length) as $n
      | "> [!WARNING]\n> \(units($n)) \(if $n == 1 then "destroys or replaces" else "destroy or replace" end) resources: "
        + name_list([$destructive[] | .name | clip_bytes(100) | md_code]; 5)
        + ". The destroy count of a unit includes replacements."
    else null end ) as $callout
| ([$heading, "", $verdict] + [$notes[] | "", .] + (if $callout != null then ["", $callout] else [] end)) as $head_lines
| (($head_lines | join("\n")) + "\n") as $head
| ($in.budget - ($head | utf8bytelength)) as $rest
# The planned apply order of each group. It is small and it is what a reader cannot rebuild from the table, so it is
# reserved first, within a third of what is left.
| ( if (($in.groups // []) | length) == 0 then {text: "", used: 0}
    else
      ( "\nPlanned apply order" + (if $in.destroy then " (reversed for a destroy: the unit applied last is destroyed first)" else "" end)
        + ", within each group. Groups and ungrouped units run at the same time, so there is no order between them. A group stops at its first failure. Units without changes are left out.\n\n" ) as $lead
      | ($in.groups | map(
          .units as $us
          | (reduce range(0; $us | length) as $i ({used: 0, n: 0, done: false};
              if .done then .
              else ($us[$i].name | clip_bytes(100) | md_code | utf8bytelength + 5) as $c
                | if .used + $c <= 3000 or .n == 0 then .used += $c | .n += 1 else .done = true end
              end)) as $fit
          | "- " + (.name | clip_bytes(100) | md_code) + ": " + ([$us[:$fit.n][] | .name | clip_bytes(100) | md_code] | join(" → "))
            + (if $fit.n < ($us | length) then " → and \(($us | length) - $fit.n) more" else "" end))) as $lines
      | (showing(99999999; ($lines | length); "groups"; "Each group has its own apply job in this run.")) as $notice_max
      | ((($rest * 0.3) | floor) - ($lead | utf8bytelength) - ($notice_max | utf8bytelength) - 4) as $room
      | ($lines | fit_rows($room)) as $fit
      | ($lead + ($lines[:$fit.n] | map(. + "\n") | join(""))
          + (if $fit.n < ($lines | length) then "\n" + showing($fit.n; ($lines | length); "groups"; "Each group has its own apply job in this run.") + "\n" else "" end)) as $text
      | {text: $text, used: ($text | utf8bytelength)}
    end ) as $order
| ($rest - $order.used) as $rest2
# The units without changes: the names are the least useful part, so they get what the table leaves, and at least a
# sixth of the room.
| ( if $same == 0 then {names: [], reserve: 0}
    else
      ([$in.rows[] | select(.status == "no-changes") | (.name | clip_bytes(100) | md_code) + ", "]) as $names
      | {names: $names, reserve: ((($names | map(utf8bytelength) | add) + 220) as $need | [$need, (($rest2 / 6) | floor)] | min)}
    end ) as $same_part
| ( if ($shown | length) == 0 then {text: "", used: 0}
    else
      ( "| Unit | Status | Plan (+add ~change -destroy) |" + (if $has_groups then " Group |" else "" end) + (if $in.deploy then " Approval |" else "" end) + "\n"
        + "| --- | --- | --- |" + (if $has_groups then " --- |" else "" end) + (if $in.deploy then " --- |" else "" end) + "\n" ) as $header
      | ($shown | map(
          . as $r
          | ($r | env_of) as $env
          | "| " + ($r.name | clip_bytes(150) | md_code_cell) + " | " + $r.label + " | "
            + ( if $r.status == "changes" then ($r | plan_cell) + (if $r.mocks then " Uses mock outputs." else "" end)
                elif $r.status == "deferred" then ($r | plan_cell) + " Mock outputs, not saved."
                elif $r.status == "failed" or $r.status == "policy-failed" then ($r.summary | clip_bytes(300) | md_cell)
                elif $r.label == "Cancelled" then "The plan job was cancelled."
                else "The plan job did not finish." end )
            + (if $r.job_url then " · [Plan job](\($r.job_url))" else "" end) + " |"
            + ( if $has_groups then " " + (if $r.group != "" then ($r.group | clip_bytes(100) | md_code_cell) else "" end) + " |" else "" end )
            + ( if $in.deploy then
                  " " + ( if $r.status != "changes" or ($applies | not) then "Not required"
                          elif $env == "" then "Missing configuration"
                          else ($env | clip_bytes(100) | md_code_cell) end ) + " |"
                else "" end ))) as $rows
      | (showing(99999999; ($rows | length); "units that need a look"; $in.where)) as $notice_max
      | ($rest2 - $same_part.reserve - ($header | utf8bytelength) - ($notice_max | utf8bytelength) - 4) as $room
      | ($rows | fit_rows($room)) as $fit
      | ("\n" + $header + ($rows[:$fit.n] | map(. + "\n") | join(""))
          + (if $fit.n < ($rows | length) then "\n" + showing($fit.n; ($rows | length); "units that need a look"; $in.where) + "\n" else "" end)) as $text
      | {text: $text, used: ($text | utf8bytelength)}
    end ) as $table
| ($rest2 - $table.used) as $rest3
| ( if $same == 0 then ""
    else
      "<details><summary>\(units($same)) without changes</summary>\n\n" as $open
      | "\n</details>\n" as $close
      | ($same_part.names) as $names
      | (showing(99999999; $same; "units"; $in.where)) as $notice_max
      | ($rest3 - ($open | utf8bytelength) - ($close | utf8bytelength) - ($notice_max | utf8bytelength) - 8) as $room
      | ($names | map(. + " ") | fit_rows($room)) as $fit
      | if $fit.n == 0 then
          "\n\(units($same)) without changes. The names do not fit here: \($in.where)\n"
        else
          "\n" + $open + ($names[:$fit.n] | join("") | sub(", $"; ""))
          + (if $fit.n < $same then "\n\n" + showing($fit.n; $same; "units"; $in.where) else "" end)
          + $close
        end
    end ) as $fold
| $head + $order.text + $table.text + $fold
