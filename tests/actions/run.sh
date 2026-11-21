#!/usr/bin/env bash
# Runs every local test of the actions: no cloud account, no credentials.
#
#   tests/actions/run.sh            all tests
#   tests/actions/run.sh plan       only tests whose file name contains "plan"
#
# Needs: bash, terraform, jq, shellcheck. tflint, trivy and conftest are optional: the tests that need them skip
# themselves when they are missing, unless E2E=1 (the full run), where a missing tool fails.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/../.." && pwd)"
filter="${1:-}"

for tool in terraform jq shellcheck; do
  command -v "${tool}" >/dev/null || { echo "missing tool: ${tool}" >&2; exit 2; }
done

failed=0

echo "== shellcheck"
scripts=()
while IFS= read -r f; do scripts+=("${f}"); done < <(find "${root}/.github/actions" "${here}" -type f \( -name '*.sh' -o -path '*/stubs/*' \) | sort)
shellcheck -x -S warning -P SCRIPTDIR "${scripts[@]}" && echo "  ok   ${#scripts[@]} scripts" || failed=1

echo "== static checks (action files)"
static=0
for action in "${root}"/.github/actions/*/action.yml; do
  rel="${action#"${root}"/}"
  for key in name description; do
    grep -q "^${key}:" "${action}" || { echo "  FAIL ${rel}: no top-level ${key}" >&2; static=1; }
  done
done
for script in "${root}"/.github/actions/*/*.sh; do
  # Libraries that other scripts source are not run.
  case "${script}" in */report-lib.sh | */env-names.sh) continue ;; esac
  [ -x "${script}" ] || { echo "  FAIL ${script#"${root}"/}: not executable" >&2; static=1; }
done
[ "${static}" -eq 0 ] && echo "  ok   every action has a name and a description, every script that runs is executable" || failed=1

for t in "${here}"/test_*.sh; do
  [ -e "${t}" ] || continue
  name="$(basename "${t}" .sh)"
  case "${name}" in *"${filter}"*) ;; *) continue ;; esac
  echo "== ${name}"
  bash "${t}" || failed=1
done

if [ "${failed}" -ne 0 ]; then
  echo "some tests failed" >&2
  exit 1
fi
echo "all tests passed"
