#!/usr/bin/env bash
# terraform fmt and validate for the terraform-fmt-validate action. Runs in the Terraform root or module directory.
# Both checks always run, so a PR shows every problem at once.
#
# In:  FMT (true|false), VALIDATE (true|false), RECURSIVE (true|false, for fmt), GITHUB_STEP_SUMMARY, RESULT_DIR
#      (optional: a directory where the results are left as fmt=... and validate=... lines, for terraform-lint-and-test).
# Out: annotations for unformatted files and, only when a check failed, a section in the job summary with the diff or
#      the validate output (a pass needs no summary). Exit 1 when a check failed.
set -euo pipefail

summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
dir_label="${PWD#"${GITHUB_WORKSPACE:-}/"}"
fmt_result="skipped"
validate_result="skipped"
details=""

if [ "${FMT:-true}" = "true" ]; then
  fmt_args=(-check -list=true)
  [ "${RECURSIVE:-true}" != "true" ] || fmt_args+=(-recursive)
  echo "::group::terraform fmt ${fmt_args[*]}"
  set +e
  unformatted="$(terraform fmt "${fmt_args[@]}" 2>&1)"
  fmt_code=$?
  set -e
  echo "${unformatted}"
  echo "::endgroup::"
  if [ "${fmt_code}" -eq 0 ]; then
    fmt_result="passed"
  else
    fmt_result="failed"
    while IFS= read -r file; do
      [ -z "${file}" ] || echo "::error file=${dir_label}/${file},line=1,title=terraform fmt::Not formatted. Run terraform fmt." >&2
    done <<<"${unformatted}"
    set +e
    diff_out="$(terraform fmt -check -diff "${fmt_args[@]:2}" 2>&1)"
    set -e
    details="${details}"$'\n'"<details open><summary>terraform fmt: files that need formatting</summary>"$'\n\n```diff\n'"${diff_out:0:20000}"$'\n```\n</details>\n'
  fi
fi

if [ "${VALIDATE:-true}" = "true" ]; then
  echo "::group::terraform init -backend=false && terraform validate"
  set +e
  validate_out="$(terraform init -backend=false -input=false -no-color 2>&1 && terraform validate -no-color 2>&1)"
  validate_code=$?
  set -e
  echo "${validate_out}"
  echo "::endgroup::"
  if [ "${validate_code}" -eq 0 ]; then
    validate_result="passed"
  else
    validate_result="failed"
    echo "::error::terraform validate failed in ${dir_label}" >&2
    details="${details}"$'\n'"<details open><summary>terraform init and validate output</summary>"$'\n\n```\n'"${validate_out:0:20000}"$'\n```\n</details>\n'
  fi
fi

if [ -n "${details}" ]; then
  {
    echo "### terraform fmt and validate: \`${dir_label}\`"
    echo
    echo "| Check | Result |"
    echo "| --- | --- |"
    echo "| fmt | ${fmt_result} |"
    echo "| validate | ${validate_result} |"
    printf '%s\n' "${details}"
    echo
  } >>"${summary_file}"
fi

[ -z "${RESULT_DIR:-}" ] || printf 'fmt=%s\nvalidate=%s\n' "${fmt_result}" "${validate_result}" >>"${RESULT_DIR}/results"

[ "${fmt_result}" != "failed" ] && [ "${validate_result}" != "failed" ]
