#!/usr/bin/env bash
# Small helpers for the Terraform action tests. Source it from a test_*.sh file.
# Compatible with bash 3.2 (macOS) and the Linux runners.

# Hermetic tests: a CI runner exports GITHUB_*, RUNNER_* and ACTIONS_* variables (event name, commit, workspace, ...) that
# the scripts under test read. Every test passes the ones it needs explicitly.
for _v in $(compgen -e | grep -E '^(GITHUB|RUNNER|ACTIONS)_' || true); do unset "${_v}"; done
unset _v

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export ACTIONS="${ROOT}/.github/actions"
export FIXTURES="${ROOT}/tests/actions/fixtures"
# Stub aws and az CLIs (a bucket or a container is a directory), for the tests of the plan storage.
export STUBS="${ROOT}/tests/actions/stubs"

PASSES=0
FAILS=0

# $TMPDIR without a trailing slash (macOS sets one, which would put // in every path).
tmp_base() {
  local base="${TMPDIR:-/tmp}"
  echo "${base%/}"
}

# Scratch directories are listed in a registry file, not an array: new_tmp runs in a subshell ($(new_tmp)), so
# nothing it sets there would reach the exit trap.
REGISTRY="$(mktemp "$(tmp_base)/tf-test-dirs.XXXXXX")"

cleanup() {
  local d
  while IFS= read -r d; do
    [ -z "${d}" ] || rm -rf "${d}"
  done <"${REGISTRY}"
  rm -f "${REGISTRY}"
}
trap cleanup EXIT

# A fresh scratch directory under $TMPDIR (set TMPDIR first to choose where; macOS mktemp -d ignores it without a
# template), removed when the test exits.
new_tmp() {
  local d
  d="$(mktemp -d "$(tmp_base)/tf-test.XXXXXX")"
  echo "${d}" >>"${REGISTRY}"
  echo "${d}"
}

pass() { PASSES=$((PASSES + 1)); echo "  ok   $1"; }
fail() {
  FAILS=$((FAILS + 1))
  echo "  FAIL $1"
  # shellcheck disable=SC2001 # indent every line of a multi-line detail
  [ -z "${2:-}" ] || echo "$2" | sed 's/^/       /'
}

assert_eq() { # name expected actual
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "expected: $2"$'\n'"actual:   $3"; fi
}

assert_contains() { # name haystack needle
  case "$2" in *"$3"*) pass "$1" ;; *) fail "$1" "missing: $3"$'\n'"in: $2" ;; esac
}

assert_not_contains() { # name haystack needle
  case "$2" in *"$3"*) fail "$1" "unexpected: $3" ;; *) pass "$1" ;; esac
}

assert_file() { # name path
  if [ -f "$2" ]; then pass "$1"; else fail "$1" "no such file: $2"; fi
}

assert_dir() { # name path
  if [ -d "$2" ]; then pass "$1"; else fail "$1" "no such directory: $2"; fi
}

assert_no_file() { # name path
  if [ ! -e "$2" ]; then pass "$1"; else fail "$1" "unexpected file: $2"; fi
}

# Compare a generated file with a golden file.
assert_golden() { # name actual-file golden-file
  if [ ! -f "$3" ]; then
    fail "$1" "no golden file: $3"
  elif diff -u "$3" "$2" >/dev/null; then
    pass "$1"
  else
    fail "$1" "$(diff -u "$3" "$2" | head -30)"
  fi
}

# A tool the rest of the test needs. Without it the test skips, except in the full run (E2E=1, as in CI), where a
# missing tool is a failure: a test that silently skips there proves nothing.
need_tool() { # tool
  command -v "$1" >/dev/null 2>&1 && return 0
  if [ "${E2E:-}" = "1" ]; then
    fail "$1 is installed (required in the full run)"
    finish || exit 1
  fi
  echo "  skip $1 is not installed"
  finish
  exit $?
}

# Value of KEY from a GITHUB_OUTPUT-style file (single-line values).
output_value() { # file key
  sed -n "s/^$2=//p" "$1" | tail -1
}

finish() {
  echo "${PASSES} passed, ${FAILS} failed"
  [ "${FAILS}" -eq 0 ]
}
