# Shared jq definitions for the reports of the Terraform actions (see report-lib.sh).
#   jq -L "<.github/actions/report-lib>" 'include "report-lib"; ...'
# Each escape is for one place: an annotation property, an annotation message, Markdown text, a table cell, inline code.

def ann_msg: gsub("%"; "%25") | gsub("\r"; "%0D") | gsub("\n"; "%0A");
def ann_prop: ann_msg | gsub(":"; "%3A") | gsub(","; "%2C");

# Every ASCII punctuation character that Markdown or HTML could read as markup, backslash-escaped.
def md_text: gsub("(?<c>[\\\\`*_\\[\\]<>|&~#])"; "\\\(.c)");
def one_line: gsub("[\r\n]+"; " ");
def md_cell: one_line | md_text;

def max_ticks: ([match("`+"; "g").length] | max) // 0;
# Inline code: a delimiter longer than any backtick run inside, padded when the text starts or ends with a backtick.
def md_code:
  one_line
  | if . == "" then ""
    else . as $s
      | ("`" * (($s | max_ticks) + 1)) as $f
      | $f + (if ($s | startswith("`")) or ($s | endswith("`")) then " " + $s + " " else $s end) + $f
    end;
# In a table cell a pipe splits the cell even inside code, so it is escaped there too.
def md_code_cell: md_code | gsub("\\|"; "\\|");

# At most $n UTF-8 bytes of the string, ending in an ellipsis when something was cut.
def clip_bytes($n):
  if utf8bytelength <= $n then .
  else
    . as $s
    | def go($len): if $len <= 0 then "" else ($s[:$len]) as $t | if ($t | utf8bytelength) <= ($n - 3) then $t else go(($len * 0.9) | floor) end end;
      go(($n - 3)) + "…"
  end;

# Rows (strings, one per row) that fit $budget bytes, each counted with its newline: {n, used, total}. Take the
# first n of the rows; sort them before so that what matters most comes first.
def fit_rows($budget):
  . as $rows
  | reduce range(0; length) as $i ({used: 0, n: 0, done: false};
      if .done then .
      else ($rows[$i] | utf8bytelength + 1) as $c
        | if .used + $c <= $budget then .used += $c | .n += 1 else .done = true end
      end)
  | {n, used, total: ($rows | length)};

# "Showing 3 of 40 findings. The job log has the rest."
def showing($n; $m; $noun; $where):
  "Showing \($n) of \($m) \($noun)." + (if $where != "" then " " + $where else "" end);
