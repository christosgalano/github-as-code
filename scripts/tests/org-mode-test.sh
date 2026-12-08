#!/usr/bin/env bash
# Tests scripts/org-mode.sh: the forms of config/org/organization.yaml it reads, and the ones it refuses (exit 2, with a message)
# rather than read as the default.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
status=0

reads() { # name, file contents (printf format), wanted output joined by a space
  local out code=0
  out="$(printf "$2" | "$root/scripts/org-mode.sh" 2>&1 | paste -sd' ' -)" || code=$?
  if [ "$code" -ne 0 ] || [ "$out" != "$3" ]; then echo "org-mode test failed: $1 (wanted '$3', got exit $code '$out')"; status=1; fi
}
refuses() { # name, file contents (printf format), text the message must contain
  local out code=0
  out="$(printf "$2" | "$root/scripts/org-mode.sh" 2>&1)" || code=$?
  if [ "$code" -ne 2 ]; then echo "org-mode test failed: $1 should exit 2, got $code: $out"; status=1; return; fi
  case "$out" in *"org-mode.sh: "*"$3"*) ;; *) echo "org-mode test failed: $1: no message with '$3' in: $out"; status=1 ;; esac
}

reads "the real file" "$(sed 's/%%/%%%%/g' "$root/config/org/organization.yaml")" "membership=files team_sync=false"
reads "an empty file is the default" "" "membership=files team_sync=false"
reads "only comments" "# membership: identity-provider\n" "membership=files team_sync=false"
reads "identity-provider" "organization:\n  membership: identity-provider\n" "membership=identity-provider team_sync=false"
reads "double quotes and a comment" "organization:\n  membership: \"identity-provider\"  # EMU\n" \
  "membership=identity-provider team_sync=false"
reads "single quotes" "organization:\n  membership: 'identity-provider'\n" "membership=identity-provider team_sync=false"
reads "team_sync, indented by four, among other keys" \
  "organization:  # how people join\n    secret_protection: true\n    membership: files\n    team_sync: true # Entra ID\n" \
  "membership=files team_sync=true"
reads "a comment that names the keys" "organization:\n  # only with membership: files, team_sync: true\n  team_sync: false\n" \
  "membership=files team_sync=false"
reads "CRLF line ends" "organization:\r\n  membership: identity-provider\r\n" "membership=identity-provider team_sync=false"

refuses "flow style" "organization: {membership: identity-provider}\n" "not a key of its own"
refuses "flow style under organization" "organization:\n  x: {team_sync: true}\n" "not a key of its own"
refuses "a key deeper than the others" "organization:\n  membership: files\n    team_sync: true\n" "not at the indentation"
refuses "a key under another top-level key" "settings:\n  membership: identity-provider\n" "not under organization"
refuses "an unknown membership" "organization:\n  membership: emu\n" "membership is emu"
refuses "team_sync that is not a boolean" "organization:\n  team_sync: yes\n" "team_sync is yes"
refuses "a key set twice" "organization:\n  team_sync: false\n  team_sync: true\n" "team_sync is set twice"

if [ "$status" -eq 0 ]; then echo "org-mode: the block forms are read, every other form is refused"; fi
exit "$status"
