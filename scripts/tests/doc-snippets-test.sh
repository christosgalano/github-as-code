#!/usr/bin/env bash
# Every shell block in the Markdown (```sh, ```bash, ```shell) parses in bash, and in zsh when it is installed: people paste
# them into either. A placeholder is quoted ('<name>'), because a bare <name> is a redirection.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

python3 - "$root" "$tmp" <<'PY'
import pathlib, re, sys
root, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
n = 0
for md in sorted(root.rglob("*.md")):
    rel = md.relative_to(root)
    if rel.parts[0] in (".git", ".claude") or "fixtures" in rel.parts:
        continue
    text = md.read_text()
    for m in re.finditer(r"^( *)```(?:sh|bash|shell)\n(.*?)^\1```", text, re.S | re.M):
        indent = len(m.group(1))
        body = "\n".join(line[indent:] for line in m.group(2).splitlines())
        n += 1
        (out / f"{n:03d}.sh").write_text(f"# {rel}:{text[:m.start()].count(chr(10)) + 1}\n{body}\n")
PY

status=0 count=0
shells=(bash)
command -v zsh >/dev/null && shells+=(zsh)
for f in "$tmp"/*.sh; do
  [ -e "$f" ] || continue
  count=$((count + 1))
  for sh in "${shells[@]}"; do
    if ! err="$("$sh" -n "$f" 2>&1)"; then
      echo "doc-snippets test failed: $(head -1 "$f" | cut -c3-) does not parse in ${sh}: ${err##*: }"
      status=1
    fi
  done
done
[ "$count" -gt 0 ] || { echo "doc-snippets test failed: no shell block found"; exit 1; }
[ "$status" -eq 0 ] && echo "doc-snippets: the ${count} shell blocks of the docs parse in ${shells[*]}"
exit "$status"
