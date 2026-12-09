#!/usr/bin/env bash
# Prints how people join the organisation and whether it uses team synchronization, from config/org/organization.yaml (the file
# given, or standard input), as two lines:
#
#   membership=files|identity-provider
#   team_sync=true|false
#
# Every script that decides something from these two fields reads them here: scripts/changed-roots.sh (which App plans identity),
# scripts/gen-imports.sh and scripts/check-app-permissions.py. The routing job reads them before any tool is installed, so this
# reads lines, not YAML, and accepts one form: block style, `organization:` at the start of a line and each key on its own line
# under it, at the indentation of its other keys, the value plain or quoted, and an optional comment. A file that names either
# key in any other form (flow style such as `organization: {membership: identity-provider}`, another depth, a value the schema
# does not allow) is refused with exit 2, rather than read as the default: a mode read wrongly plans identity with an App that
# cannot read the identity provider's groups, or adopts the wrong resources. An empty or absent file is the default: files, false.
#
# Usage: scripts/org-mode.sh [config/org/organization.yaml]   (standard input when no file is given)
set -euo pipefail

awk -v source="${1:-standard input}" '
  function refuse(why) {
    printf "org-mode.sh: %s line %d: %s; write `organization:` with `membership:` and `team_sync:` each on its own line under it\n", source, NR, why > "/dev/stderr"
    failed = 1
    exit 2
  }
  function value(text) {
    sub(/^[[:space:]]*/, "", text)
    sub(/[[:space:]]+#.*$/, "", text)
    sub(/[[:space:]]+$/, "", text)
    first = substr(text, 1, 1)
    if (length(text) > 1 && (first == "\"" || first == quote) && substr(text, length(text)) == first) text = substr(text, 2, length(text) - 2)
    return text
  }
  BEGIN { membership = "files"; team_sync = "false"; top = ""; indent = ""; quote = sprintf("%c", 39) }
  { sub(/\r$/, "") }
  /^[[:space:]]*(#|$)/ { next }
  {
    line = $0
    sub(/[[:space:]]+#.*$/, "", line)
    named = line ~ /(^|[^[:alnum:]_-])(membership|team_sync)([^[:alnum:]_-]|$)/
  }
  /^[^[:space:]]/ {
    top = line
    sub(/[[:space:]]*:.*$/, "", top)
    if (named) refuse("membership or team_sync is not a key of its own under organization")
    if (top == "organization" && line !~ /^organization:[[:space:]]*$/) refuse("organization is not followed by its keys on their own lines")
    next
  }
  top == "organization" {
    match(line, /^[[:space:]]+/)
    here = substr(line, 1, RLENGTH)
    if (indent == "") indent = here
    if (!named) next
    if (here != indent) refuse("membership or team_sync is not at the indentation of the other keys under organization")
    key = substr(line, RLENGTH + 1)
    if (key !~ /^(membership|team_sync):/) refuse("membership or team_sync is not a key of its own under organization")
    name = key
    sub(/:.*$/, "", name)
    if (seen[name]++) refuse(name " is set twice")
    got = value(substr(key, length(name) + 2))
    if (name == "membership") {
      if (got != "files" && got != "identity-provider") refuse("membership is " got ", not files or identity-provider")
      membership = got
    } else {
      if (got != "true" && got != "false") refuse("team_sync is " got ", not true or false")
      team_sync = got
    }
    next
  }
  named { refuse("membership or team_sync is not under organization") }
  END {
    if (failed) exit 2
    print "membership=" membership
    print "team_sync=" team_sync
  }
' "${1:-/dev/stdin}"
