#!/usr/bin/env bash
# terraform-report: artifact-name.sh (plan and apply derive the same artifact name from the report name).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-report/artifact-name.sh"
WORK="$(new_tmp)"

name_of() { # <name> [explicit name]
  : >"${WORK}/out"
  env GITHUB_OUTPUT="${WORK}/out" NAME="$1" ARTIFACT_NAME="${2:-}" "${script}"
  grep '^artifact-name=' "${WORK}/out"
}
status_of() { # <name> [explicit name]: the name of the artifact that holds the status record of the plan
  : >"${WORK}/out"
  env GITHUB_OUTPUT="${WORK}/out" NAME="$1" ARTIFACT_NAME="${2:-}" "${script}"
  grep '^status-name=' "${WORK}/out"
}

assert_eq "a plain name" "artifact-name=tfplan-fixture" "$(name_of fixture)"
assert_eq "dots, dashes and underscores stay" "artifact-name=tfplan-a.b-c_d" "$(name_of a.b-c_d)"
assert_eq "characters an artifact name refuses become underscores" "artifact-name=tfplan-Weird_name_with_chars" "$(name_of 'Weird name/with:chars')"
assert_eq "every refused character" "artifact-name=tfplan-a_b_c_d_e_f_g_h_i" "$(name_of 'a:b<c>d|e*f?g\h/i')"
assert_eq "an explicit name is used as given" "artifact-name=my-plan" "$(name_of 'Weird name/with:chars' my-plan)"
assert_eq "plan and apply get the same name for the same input" "$(name_of 'x y:z')" "$(name_of 'x y:z')"
assert_eq "the status record is named after the report name" "status-name=tfstatus-a_b" "$(status_of 'a b')"
assert_eq "an explicit plan name does not rename the status record" "status-name=tfstatus-a_b" "$(status_of 'a b' my-plan)"
if env GITHUB_OUTPUT="${WORK}/out" "${script}" 2>/dev/null; then fail "a missing name is refused"; else pass "a missing name is refused"; fi

# The name is passed on as given; a name on two lines is refused.
: >"${WORK}/out"
env GITHUB_OUTPUT="${WORK}/out" NAME="a b" "${script}"
assert_eq "the report name is passed on as given" "name=a b" "$(grep '^name=' "${WORK}/out")"
: >"${WORK}/out"
if env GITHUB_OUTPUT="${WORK}/out" NAME=$'a\nb' "${script}" 2>"${WORK}/msg"; then fail "a name on two lines is refused"; else pass "a name on two lines is refused"; fi
assert_contains "a name on two lines: says why" "$(cat "${WORK}/msg")" "name must be one line"
assert_eq "a name on two lines writes no output" "" "$(cat "${WORK}/out")"

finish
