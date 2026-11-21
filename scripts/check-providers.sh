#!/usr/bin/env bash
# Refuses any Terraform provider but integrations/github in the roots, before `terraform init` can download one. It reads the
# configuration (required_providers, provider blocks, the prefix of every resource and data source, provider functions, module
# sources) and the committed .terraform.lock.hcl; it needs no Terraform and no network. Local modules are read too; a remote
# module is refused, because its providers cannot be read without downloading it. `terraform_data` (built in) is allowed.
# The check catches a mistake: a pull request can change the workflow that runs it, and the read-only plan App is what bounds a plan.
# Usage: scripts/check-providers.sh [root ...]   (default: terraform/identity terraform/repos terraform/org)
# Prints GitHub Actions ::error:: annotations; exits 1 when anything is refused.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
repo="$PWD"
[ "$#" -gt 0 ] || set -- terraform/identity terraform/repos terraform/org
status=0
seen=" "

refuse() { # file, line (may be empty), message
  if [ -n "$2" ]; then echo "::error file=$1,line=$2::$3"; else echo "::error file=$1::$3"; fi
  status=1
}

# Statement by statement, so that `github = { source = "x" }` on one line reads like the formatted form. Prints
# ERR<TAB>file<TAB>line<TAB>message, and MODULE<TAB>source for each local module.
read_files() {
  awk '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    function err(msg) { printf "ERR\t%s\t%d\t%s\n", FILENAME, NR, msg }
    function allowed(src) { return src == "integrations/github" || src == "registry.terraform.io/integrations/github" }
    function provider_ok(name) { return name == "github" }
    function pop(   kind) {
      kind = stack[depth]; delete stack[depth]; depth--
      if (kind == "entry") {
        if (source == "") err("provider \"" entry "\" has no source, so it is hashicorp/" entry "; only integrations/github is allowed")
        else if (!allowed(source)) err("provider \"" entry "\" comes from " source "; only integrations/github is allowed")
        else if (entry != "github") err("integrations/github must be named \"github\", not \"" entry "\"")
      } else if (kind == "module") {
        if (modsrc == "") err("module without a source")
        else if (modsrc !~ /^\.\.?\//) err("module source " modsrc " is not local: its providers cannot be read before init")
        else printf "MODULE\t%s\n", modsrc
      }
    }
    function open(hdr,   parent) {
      parent = depth > 0 ? stack[depth] : ""
      depth++
      stack[depth] = "other"
      if (hdr == "required_providers") stack[depth] = "rp"
      else if (parent == "rp" && hdr ~ /^[A-Za-z0-9_-]+[[:space:]]*=$/) { stack[depth] = "entry"; entry = hdr; sub(/[[:space:]]*=$/, "", entry); source = "" }
      else if (hdr ~ /^(mock_)?provider[[:space:]]+"[^"]*"/) {
        name = hdr; sub(/^(mock_)?provider[[:space:]]+"/, "", name); sub(/".*$/, "", name)
        if (!provider_ok(name)) err("provider \"" name "\" is not integrations/github")
      } else if (hdr ~ /^(resource|data|ephemeral|list|action)[[:space:]]+"[^"]*"/) {
        type = hdr; sub(/^[a-z]+[[:space:]]+"/, "", type); sub(/".*$/, "", type)
        if (type !~ /^github_/ && type != "terraform_data") err("\"" type "\" belongs to a provider other than integrations/github")
      } else if (hdr ~ /^module[[:space:]]+"/) { stack[depth] = "module"; modsrc = "" }
    }
    function stmt(t,   k, fn) {
      while (match(t, /provider::[A-Za-z0-9_-]+/)) {
        fn = substr(t, RSTART + 10, RLENGTH - 10)
        if (!provider_ok(fn)) err("function of provider \"" fn "\" is not integrations/github")
        t = substr(t, RSTART + RLENGTH)
      }
    }
    {
      line = $0
      sub(/^[[:space:]]*(#|\/\/).*$/, "", line)
      sub(/[[:space:]](#|\/\/)[[:space:]].*$/, "", line)
      gsub(/\{/, "{\n", line); gsub(/\}/, "\n}\n", line)
      n = split(line, parts, "\n")
      for (i = 1; i <= n; i++) {
        t = trim(parts[i]); sub(/^,[[:space:]]*/, "", t)
        if (t == "") continue
        stmt(t)
        if (t == "}") { if (depth > 0) pop() }
        else if (t ~ /\{$/) open(trim(substr(t, 1, length(t) - 1)))
        else if (depth > 0 && stack[depth] == "rp" && t ~ /^[A-Za-z0-9_-]+[[:space:]]*=/) err("write each provider as name = { source = ..., version = ... }: the short form means hashicorp/<name>")
        else if (depth > 0 && stack[depth] == "entry" && t ~ /^source[[:space:]]*=/) { source = t; sub(/^source[[:space:]]*=[[:space:]]*"/, "", source); sub(/".*$/, "", source) }
        else if (depth > 0 && stack[depth] == "module" && t ~ /^source[[:space:]]*=/) { modsrc = t; sub(/^source[[:space:]]*=[[:space:]]*"/, "", modsrc); sub(/".*$/, "", modsrc) }
      }
    }
    END { if (depth != 0) printf "ERR\t%s\t\t%s\n", FILENAME, "braces do not balance, so the file cannot be read" }
  ' "$@"
}

scan_dir() { # directory
  local dir="$1" abs f kind a b c rel
  abs="$(cd "$dir" && pwd)"
  case "$seen" in *" $abs "*) return 0 ;; esac
  seen="$seen$abs "
  rel="${abs#"$repo"/}"

  local files=()
  for f in "$abs"/*.tf "$abs"/*.tftest.hcl "$abs"/tests/*.tftest.hcl; do [ -f "$f" ] && files+=("$f"); done
  for f in "$abs"/*.tf.json "$abs"/*.tftest.json; do
    [ -f "$f" ] && refuse "${f#"$repo"/}" "" "JSON configuration cannot be read by this check; write it as .tf"
  done
  if [ -z "$(compgen -G "$abs/*.tf" || true)" ]; then refuse "$rel" "" "no .tf files: nothing to check"; fi
  [ "${#files[@]}" -gt 0 ] || return 0

  while IFS=$'\t' read -r kind a b c; do
    case "$kind" in
      ERR) refuse "${a#"$repo"/}" "$b" "$c" ;;
      MODULE) if [ -d "$abs/$a" ]; then scan_dir "$abs/$a"; else refuse "$rel" "" "local module $a does not exist"; fi ;;
    esac
  done < <(read_files "${files[@]}")
}

scan_lock() { # root
  local lock="$1/.terraform.lock.hcl" name found=0
  if [ ! -f "$lock" ]; then echo "::warning file=$1::no .terraform.lock.hcl: init may select any provider the configuration names"; return 0; fi
  while IFS= read -r name; do
    found=1
    [ "$name" = "registry.terraform.io/integrations/github" ] || refuse "$lock" "" "the lock file pins $name; only integrations/github is allowed"
  done < <(sed -nE 's/^provider[[:space:]]+"([^"]+)".*/\1/p' "$lock")
  [ "$found" -eq 1 ] || refuse "$lock" "" "the lock file pins no provider"
}

for root in "$@"; do
  if [ ! -d "$root" ]; then refuse "$root" "" "not a directory"; continue; fi
  scan_dir "$root"
  scan_lock "$root"
done

[ "$status" -eq 0 ] && echo "check-providers: $* use only integrations/github"
exit "$status"
