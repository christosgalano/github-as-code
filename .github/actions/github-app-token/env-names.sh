#!/usr/bin/env bash
# Which environment variable names an action may set for the rest of a job. Sourced by export-token.sh.
#
# The name comes from an input of a workflow: it may not become a way to change how the privileged steps that follow run
# (PATH, a preloaded library, a proxy that sees the cloud credentials, which terraform or git binary or config is used,
# ...). Provider tokens and TF_VAR_* are fine.

# valid_env_name <name>: plain upper-case variable names, and TF_VAR_<name>, where the Terraform variable's own (usually
# lower-case) name follows the prefix.
valid_env_name() {
  [ "$1" != "TF_VAR_" ] && { [[ "$1" =~ ^[A-Z][A-Z0-9_]*$ ]] || [[ "$1" =~ ^TF_VAR_[A-Za-z_][A-Za-z0-9_]*$ ]]; }
}

# denied_env_name <name>: names that change how the job, Terraform or git run.
denied_env_name() {
  case "$1" in
    TF_VAR_*) return 1 ;; # a Terraform variable: the one TF_ name that is data, not behaviour
    GITHUB_TOKEN) return 1 ;; # the token the GitHub provider reads: a credential, unlike the runner's other GITHUB_* names
    TF_*) return 0 ;; # TF_LOG, TF_CLI_*, TF_PLUGIN_*, TF_WORKSPACE, TF_DATA_DIR, ...
    PATH | HOME | SHELL | USER | LOGNAME | TMPDIR | TMP | TEMP | PWD | OLDPWD | CDPATH | GLOBIGNORE | IFS | PS1 | PS4 | PROMPT_COMMAND) return 0 ;;
    BASH_* | BASHOPTS | SHELLOPTS | ENV | NODE_* | PYTHON* | PERL* | RUBY* | LD_* | DYLD_* | XDG_* | OPENSSL_* | GITHUB_* | RUNNER_* | ACTIONS_*) return 0 ;;
    GH_*) return 0 ;; # the gh CLI's own variables (GH_TOKEN, GH_HOST, GH_REPO): the guards of an apply call gh
    AWS_* | GIT_* | SSL_CERT_* | CURL_* | REQUESTS_CA_BUNDLE | HTTP_PROXY | HTTPS_PROXY | ALL_PROXY | NO_PROXY) return 0 ;;
  esac
  return 1
}

# remember_secret_names <name>...: adds the names to TERRAFORM_REDACT_ENV for the rest of the job. The report step reads the
# values of those variables from its own environment and blanks them out of the text it publishes: the runner masks secrets
# in logs, but a pull request comment or job summary is built from a file, and Terraform can echo a non-sensitive variable.
# Only names are kept here; no value is stored anywhere new.
remember_secret_names() {
  local all="${TERRAFORM_REDACT_ENV:-}"
  all="${all:+${all} }$*"
  echo "TERRAFORM_REDACT_ENV=${all}" >>"${GITHUB_ENV:-/dev/null}"
}
