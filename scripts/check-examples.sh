#!/usr/bin/env bash
# Valid and legacy examples must pass the policy; every invalid example, and every legacy one without its list, must fail.
set -euo pipefail
cd "$(dirname "$0")/.."

conftest test examples/valid/repos --policy policy --data policy/data --namespace github.repository
conftest test examples/valid/teams --policy policy --data policy/data --namespace github.team
conftest test examples/legacy/repos --policy policy --data examples/data --namespace github.repository
conftest test examples/legacy/teams --policy policy --data examples/data --namespace github.team

status=0
expect_failure() {
  if conftest test "$1" --policy policy --data policy/data --namespace "$2" >/dev/null 2>&1; then
    echo "expected a failure, but it passed: $1"
    status=1
  fi
}
for f in examples/invalid/repos/*.yaml examples/legacy/repos/*.yaml; do expect_failure "$f" github.repository; done
for f in examples/invalid/teams/*.yaml examples/legacy/teams/*.yaml; do expect_failure "$f" github.team; done
[ "$status" -eq 0 ] && echo "every invalid example fails, as it should"
exit "$status"
