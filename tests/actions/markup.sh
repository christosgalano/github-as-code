#!/usr/bin/env bash
# Assertions on the markup of a report, for the tests of the Terraform actions. Source it after lib.sh.

# Every <details> a report opens is closed, and so is every code fence (a fence closes with a line of at least as many
# backticks).
assert_markup_closed() { # name file
  if awk '
    BEGIN { fence = ""; depth = 0 }
    {
      if (fence == "") {
        if (match($0, /^`+/) && RLENGTH >= 3) { fence = substr($0, 1, RLENGTH); next }
        if ($0 ~ /^<details/) depth++
        if ($0 ~ /^<\/details>/) depth--
      } else if ($0 ~ /^`+[ \t]*$/ && length($0) >= length(fence)) {
        fence = ""
      }
      if (depth < 0) exit 1
    }
    END { exit (fence == "" && depth == 0) ? 0 : 1 }' "$2"; then
    pass "$1"
  else
    fail "$1" "a <details> or a code fence is not closed in $2"
  fi
}

# The report has no replacement character, which a cut through a multibyte character would leave.
assert_valid_text() { # name file
  if grep -q $'\xef\xbf\xbd' "$2"; then fail "$1" "a replacement character is in $2"; else pass "$1"; fi
}
