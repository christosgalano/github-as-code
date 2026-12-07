#!/usr/bin/env bash
# terraform-readback: readback.sh against a stub terraform whose plans answer, in turn, from STUB_SEQ (one word per plan:
# clean, outputs, change, settles, error). "settles" proposes a change on its first plan and none after.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

script="${ACTIONS}/terraform-readback/readback.sh"
WORK="$(new_tmp)"
stub="${WORK}/bin"
mkdir -p "${stub}"
cat >"${stub}/terraform" <<'EOF'
#!/usr/bin/env bash
n="$(cat "${STUB_COUNT}" 2>/dev/null || echo 0)"
case "$1" in
  plan)
    echo "$*" >>"${STUB_LOG}"
    n=$((n + 1)); echo "${n}" >"${STUB_COUNT}"
    read -r -a seq <<<"${STUB_SEQ}"
    kind="${seq[$((n - 1))]:-${seq[-1]}}"
    echo "${kind}" >"${STUB_KIND}"
    for a in "$@"; do case "${a}" in -out=*) echo "binary plan" >"${a#-out=}" ;; esac; done
    case "${kind}" in
      clean) echo "No changes."; exit 0 ;;
      error) echo "Error: boom"; exit 1 ;;
      *) echo "Plan: changes"; exit 2 ;;
    esac
    ;;
  show)
    case "$(cat "${STUB_KIND}")" in
      outputs) echo '{"resource_changes":[{"address":"github_team.a","change":{"actions":["no-op"]}},{"address":"data.x.y","change":{"actions":["read"]}}],"output_changes":{"o":{"actions":["update"]}}}' ;;
      change | settles) echo '{"resource_changes":[{"address":"github_organization_settings.this[0]","change":{"actions":["update"]}},{"address":"github_team.a","change":{"actions":["no-op"]}},{"address":"github_repository.r[\"x\"]","change":{"actions":["delete","create"]}}]}' ;;
    esac
    ;;
esac
EOF
chmod +x "${stub}/terraform"
run() { # <name> <seq> [env...]: runs readback.sh; console in $WORK/<name>.out, summary in $WORK/<name>.md, exit code in $code
  local name="$1" seq="$2"
  shift 2
  : >"${WORK}/${name}.md"
  rm -f "${WORK}/${name}.count"
  : >"${WORK}/${name}.log"
  code=0
  env PATH="${stub}:${PATH}" STUB_SEQ="${seq}" STUB_COUNT="${WORK}/${name}.count" STUB_KIND="${WORK}/${name}.kind" \
    STUB_LOG="${WORK}/${name}.log" GITHUB_STEP_SUMMARY="${WORK}/${name}.md" NAME=org WAIT=0 "$@" \
    "${script}" >"${WORK}/${name}.out" 2>&1 || code=$?
}
plans() { grep -c . "${WORK}/$1.log"; }

run clean clean
assert_eq "no change: passes" 0 "${code}"
assert_eq "no change: one plan" 1 "$(plans clean)"
assert_contains "no change: the summary says GitHub matches" "$(cat "${WORK}/clean.md")" "GitHub matches what was applied"
assert_contains "the plan takes no lock" "$(cat "${WORK}/clean.log")" "-lock=false"
assert_contains "the plan refreshes and reports changes by exit code" "$(cat "${WORK}/clean.log")" "-detailed-exitcode"

run outputs outputs
assert_eq "only outputs, no-ops and reads change: passes" 0 "${code}"
assert_eq "outputs: no second plan" 1 "$(plans outputs)"

run change change
assert_eq "a resource still differs: fails" 1 "${code}"
assert_eq "change: planned twice by default" 2 "$(plans change)"
assert_contains "change: names the update" "$(cat "${WORK}/change.out")" "github_organization_settings.this[0]: update"
assert_contains "change: names the replace" "$(cat "${WORK}/change.out")" 'github_repository.r["x"]: delete, create'
assert_not_contains "change: a no-op is not named" "$(cat "${WORK}/change.out")" "github_team.a"
assert_contains "change: says the apply itself succeeded" "$(cat "${WORK}/change.out")" "The apply itself succeeded"
assert_contains "change: the summary lists what remains" "$(cat "${WORK}/change.md")" '- `github_organization_settings.this[0]: update`'

run settles "settles clean"
assert_eq "a change GitHub settles a moment later: passes" 0 "${code}"
assert_eq "settles: planned again" 2 "$(plans settles)"

run three change ATTEMPTS=3
assert_eq "attempts: fails after them all" 1 "${code}"
assert_eq "attempts: three plans" 3 "$(plans three)"

run error error
assert_eq "a plan that keeps failing fails" 1 "${code}"
assert_eq "error: planned again before failing" 2 "$(plans error)"
assert_contains "error: says it failed" "$(cat "${WORK}/error.out")" "failed with exit code 1"

run flaky "error clean"
assert_eq "a plan that fails once and then reads clean passes" 0 "${code}"
assert_eq "flaky: planned twice" 2 "$(plans flaky)"

run badattempts clean ATTEMPTS=0
assert_eq "zero attempts is refused" 2 "${code}"
run badwait clean WAIT=soon
assert_eq "a wait that is not a number is refused" 2 "${code}"

finish
