#!/usr/bin/env bash
# Tests scripts/existing-envs.sh against a stub `gh`, so nothing talks to GitHub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config/repos"

# The stub: acme-api has the environments dev and Prod (GitHub spells names its own way), `acme-none` has none, `boom-*` is a
# server error, `flaky-*` fails once, `acme-spaced` has names with a space or a colon, everything else is a 404 (a repository that does not exist, or one the token cannot see).
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"${STUB_DIR}/calls"
# gh api --paginate <path> --jq <filter>
path="$3"
case "$path" in
  repos/example-org/acme-api/environments) printf 'dev\nProd\n' ;;
  repos/example-org/acme-api/environments/prod/deployment-branch-policies) printf '9001\tmain\n9002\trelease/*\n9003\tother\n' ;;
  repos/example-org/Acme-Mixed/environments/Staging/deployment-branch-policies) printf '9010\tmain\n' ;;
  repos/example-org/acme-colon/environments) printf 'team:a\n' ;;
  repos/example-org/acme-colon/environments/team%3Aa/deployment-branch-policies) printf '9020\tmain\n' ;;
  repos/example-org/acme-nopol/environments) printf 'prod\n' ;;
  repos/example-org/acme-nopol/environments/prod/deployment-branch-policies) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  repos/example-org/acme-none/environments) ;;
  repos/example-org/acme-spaced/environments) printf 'Production EU\nqa eu\nprod: eu\n' ;;
  repos/example-org/acme-spaced/environments/Production%20EU/deployment-branch-policies) printf '9030\tmain\n' ;;
  repos/example-org/acme-spaced/environments/QA%20EU/deployment-branch-policies) printf '9031\tmain\n' ;;
  repos/example-org/acme-spaced/environments/prod%3A%20eu/deployment-branch-policies) printf '9032\tmain\n' ;;
  repos/example-org/Acme-Mixed/environments) printf 'staging\n' ;;
  repos/example-org/boom-*/environments) echo "gh: Server Error (HTTP 500)" >&2; exit 1 ;;
  repos/example-org/flaky-*/environments)
    marker="${STUB_DIR}/flaky-seen"
    if [ -e "$marker" ]; then echo dev; else touch "$marker"; echo 'unexpected EOF' >&2; exit 1; fi ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

status=0
export STUB_DIR="$tmp" EXISTING_ENVS_RETRY_SLEEP=0
out="" code=0
run() {
  code=0
  out="$(PATH="$tmp/bin:$PATH" "$root/scripts/existing-envs.sh" example-org "${1:-$tmp/config}" 2>"$tmp/stderr")" || code=$?
}
runp() { # --policies
  code=0
  out="$(PATH="$tmp/bin:$PATH" "$root/scripts/existing-envs.sh" --policies example-org "${1:-$tmp/config}" 2>"$tmp/stderr")" || code=$?
}
check() { # name, wanted, got
  if [ "$2" != "$3" ]; then echo "existing-envs test failed: $1 (wanted $2, got $3)"; status=1; fi
}

run "$tmp/nowhere"
check "no config directory is an empty list" "[]" "$out"
check "and exit 0" 0 "$code"
run
check "no files is an empty list" "[]" "$out"

printf 'name: acme-plain\nteam: t\n' >"$tmp/config/repos/acme-plain.yaml"
run
check "a repository with no environments is not asked about" "[]" "$out"
if [ -e "$tmp/calls" ]; then echo "existing-envs test failed: a repository with no environments was read"; status=1; fi

cat >"$tmp/config/repos/acme-api.yaml" <<'YAML'
name: acme-api
id: 7
environments:
  dev: {}
  staging:
    branches: [main]
  prod:
    reviewers: [acme-approvers]
YAML
run
check "only declared environments that exist live are listed (case-insensitively, as the file spells them)" '["acme-api/dev","acme-api/prod"]' "$out"
check "exit 0" 0 "$code"

printf 'name: Acme-Mixed\nenvironments:\n  Staging: {}\n' >"$tmp/config/repos/Acme-Mixed.yaml"
run
check "the repository is lowercased, the environment keeps the file's spelling" '["acme-api/dev","acme-api/prod","acme-mixed/Staging"]' "$out"

printf 'name: acme-none\nenvironments:\n  dev: {}\n' >"$tmp/config/repos/acme-none.yaml"
run
check "a repository with no live environments adds none" '["acme-api/dev","acme-api/prod","acme-mixed/Staging"]' "$out"

printf 'name: new-repo\nenvironments:\n  dev: {}\n' >"$tmp/config/repos/new-repo.yaml"
run
check "a repository that does not exist yet (404, no id) adds none" '["acme-api/dev","acme-api/prod","acme-mixed/Staging"]' "$out"
check "and is not an error" 0 "$code"

printf 'name: gone-repo\nid: 99\nenvironments:\n  dev: {}\n' >"$tmp/config/repos/gone-repo.yaml"
run
check "a 404 on a repository with an id fails closed" 2 "$code"
check "with nothing on stdout" "" "$out"
rm "$tmp/config/repos/gone-repo.yaml"

printf 'name: flaky-api\nenvironments:\n  dev: {}\n' >"$tmp/config/repos/flaky-api.yaml"
run
check "one failed call is tried again" 0 "$code"
rm "$tmp/config/repos/flaky-api.yaml"

printf 'name: boom-service\nenvironments:\n  dev: {}\n' >"$tmp/config/repos/boom-service.yaml"
run
check "a server error fails closed" 2 "$code"
check "with nothing on stdout" "" "$out"
check "and a message naming the repository" "yes" "$(grep -q 'example-org/boom-service' "$tmp/stderr" && echo yes || echo no)"

rm "$tmp/config/repos/boom-service.yaml"

# ---- --policies
runp "$tmp/nowhere"
check "policies: no config directory is an empty object" "{}" "$out"
cat >"$tmp/config/repos/acme-api.yaml" <<'YAML'
name: acme-api
id: 7
environments:
  dev: {}
  prod:
    reviewers: [acme-approvers]
    branches: [main, "release/*", gone-branch]
  qa:
    branches: [main]
YAML
printf 'name: Acme-Mixed\nenvironments:\n  Staging:\n    branches:\n      - main    # comment\n      - '"'"'hotfix/*'"'"'\n' >"$tmp/config/repos/Acme-Mixed.yaml"
runp
check "policies: declared patterns that exist live, on environments that exist live, with the import id" \
  '{"acme-api/prod/main":"acme-api:prod:9001","acme-api/prod/release/*":"acme-api:prod:9002","acme-mixed/Staging/main":"Acme-Mixed:Staging:9010"}' "$out"
check "policies: exit 0" 0 "$code"
printf 'name: acme-colon\nenvironments:\n  "team:a":\n    branches: [main]\n' >"$tmp/config/repos/acme-colon.yaml"
runp
check "policies: a colon in the environment name is written ?? in the id" "yes" "$(jq -e '."acme-colon/team:a/main" == "acme-colon:team??a:9020"' <<<"$out" >/dev/null && echo yes || echo no)"
check "policies: the environment list is unchanged by the mode" '["acme-api/dev","acme-api/prod","acme-colon/team:a","acme-mixed/Staging"]' "$(run; echo "$out")"
rm "$tmp/config/repos/acme-colon.yaml"
printf 'name: acme-nopol\nenvironments:\n  prod:\n    branches: [main]\n' >"$tmp/config/repos/acme-nopol.yaml"
runp
check "policies: a 404 on the policies of an existing environment fails closed" 2 "$code"
check "policies: with nothing on stdout" "" "$out"
check "policies: and a message naming the environment" "yes" "$(grep -q 'acme-nopol environment prod' "$tmp/stderr" && echo yes || echo no)"
rm "$tmp/config/repos/acme-nopol.yaml"
printf 'name: boom-service\nenvironments:\n  dev: {}\n' >"$tmp/config/repos/boom-service.yaml"
runp
check "policies: an error on the environments fails closed" 2 "$code"
rm "$tmp/config/repos/boom-service.yaml"

# ---- names YAML quotes or spells with a space: the whole key, never its first word
cat >"$tmp/config/repos/acme-spaced.yaml" <<'YAML'
name: acme-spaced
environments:
  Production EU:
    branches: [main]
  "QA EU":   # a comment
    branches: [main]
  'prod: eu':
    branches:
      - main
YAML
mv "$tmp/config/repos/acme-api.yaml" "$tmp/acme-api.yaml"
mv "$tmp/config/repos/Acme-Mixed.yaml" "$tmp/Acme-Mixed.yaml"
run
check "a name with a space, a double-quoted one and a single-quoted one with a colon are listed whole" \
  '["acme-spaced/Production EU","acme-spaced/QA EU","acme-spaced/prod: eu"]' "$out"
check "exit 0" 0 "$code"
runp
check "policies: their patterns are found, the colon written ?? in the id" \
  '{"acme-spaced/Production EU/main":"acme-spaced:Production EU:9030","acme-spaced/QA EU/main":"acme-spaced:QA EU:9031","acme-spaced/prod: eu/main":"acme-spaced:prod?? eu:9032"}' "$out"
check "policies: exit 0" 0 "$code"
printf 'name: acme-spaced\nenvironments:\n  "Production EU:\n    branches: [main]\n' >"$tmp/config/repos/acme-spaced.yaml"
run
check "an environment name that cannot be read fails closed" 2 "$code"
check "with nothing on stdout" "" "$out"
check "and a message naming the file" "yes" "$(grep -q 'could not read .*acme-spaced.yaml' "$tmp/stderr" && echo yes || echo no)"
runp
check "policies: an environment name that cannot be read fails closed" 2 "$code"
rm "$tmp/config/repos/acme-spaced.yaml"

# ---- any YAML spelling of the mapping: a flow mapping, an escape in a double-quoted name, branches inline
printf 'name: acme-spaced\nenvironments: {Production EU: {reviewers: [platform-admins]}}\n' >"$tmp/config/repos/acme-spaced.yaml"
run
check "a flow mapping of environments, with a spaced name, is read" '["acme-spaced/Production EU"]' "$out"
check "exit 0" 0 "$code"
printf 'name: acme-spaced\nenvironments:\n  "Production\\x20EU": {}\n' >"$tmp/config/repos/acme-spaced.yaml"
run
check "an escape in a double-quoted name is decoded before it is matched" '["acme-spaced/Production EU"]' "$out"
printf 'name: acme-spaced\nenvironments:\n  "QA EU": {reviewers: [platform-admins], branches: [main]}\n' >"$tmp/config/repos/acme-spaced.yaml"
runp
check "policies: an inline environment definition has its branches read" '{"acme-spaced/QA EU/main":"acme-spaced:QA EU:9031"}' "$out"
check "policies: exit 0" 0 "$code"
printf 'name: acme-spaced\nenvironments:\n  prod: {branches: [main\n' >"$tmp/config/repos/acme-spaced.yaml"
run
check "a file that is not valid YAML fails closed" 2 "$code"
check "with nothing on stdout" "" "$out"
check "and a message naming the file" "yes" "$(grep -q 'could not read .*acme-spaced.yaml' "$tmp/stderr" && echo yes || echo no)"
runp
check "policies: a file that is not valid YAML fails closed" 2 "$code"
check "policies: with nothing on stdout" "" "$out"
printf 'name: acme-spaced\nenvironments: [prod]\n' >"$tmp/config/repos/acme-spaced.yaml"
run
check "environments that are not a mapping fail closed" 2 "$code"
rm "$tmp/config/repos/acme-spaced.yaml"
mv "$tmp/acme-api.yaml" "$tmp/Acme-Mixed.yaml" "$tmp/config/repos/"

if grep -qE -- '(^| )(-X|--method|-f|-F|--field|--raw-field|--input)( |=)' "$tmp/calls"; then
  echo "existing-envs test failed: a call was not a plain GET"
  status=1
fi

[ "$status" -eq 0 ] && echo "existing-envs: declared environments and their branch policies that exist live are listed, and a read error never looks like absent"
exit "$status"
