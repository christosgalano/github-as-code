#!/usr/bin/env python3
"""Checks that each job's tokens hold the permissions its GitHub calls need, without a live organisation.

For every job of the workflows it finds the tokens the job holds: the workflow's own token (the job's `permissions:`) and the
installation token of `.github/actions/github-app-token`, which has the permission inputs of that step, or, without any, all
that the App holds (the App table of docs/operations/pipeline.md; which App comes from the job's environment). Then it follows
each step to the calls it makes: the scripts and composite actions it runs, the `gh` commands written in `run:`, and the
Terraform runs of a root (every type the root declares: reads on a plan or read-back, reads and writes on an apply). A `gh`
call takes GH_TOKEN, else GITHUB_TOKEN; Terraform takes GITHUB_TOKEN; actions/github-script takes its github-token input, else
the workflow's token. What each call needs, and which calls each file makes, is scripts/app-permissions.json.

It fails (exit 1) when a call's token holds none of the permission sets GitHub documents for it, when a token asks for a
permission its App does not hold, or when a file the jobs run calls GitHub and has no entry in the data. A permission a token
asks for that no call needs is printed as a warning and does not fail.

Usage: scripts/check-app-permissions.py [--root <repository root>] [--data <file>] [--verbose] [<workflow>...]
  Workflows default to .github/workflows/*.yml under the root.
"""

import argparse
import json
import re
import sys
from pathlib import Path

LEVELS = ["none", "read", "write", "admin"]


# ---------------------------------------------------------------------------------------------------------------------------
# A small YAML reader: the subset GitHub workflow and action files use (block mappings and sequences, block scalars, quoted
# and plain scalars, and one-line flow collections). Anchors, tags and multi-document files are not supported.


class YamlError(Exception):
    pass


def _strip_comment(text):
    """Drops a trailing ` # comment` outside quotes."""
    quote = None
    for i, c in enumerate(text):
        if quote:
            if c == quote:
                quote = None
        elif c in "'\"" and (i == 0 or text[i - 1] in " :[{,"):
            quote = c
        elif c == "#" and (i == 0 or text[i - 1] in " \t"):
            return text[:i].rstrip()
    return text.rstrip()


def _split_flow(text):
    parts, depth, quote, cur = [], 0, None, ""
    for c in text:
        if quote:
            cur += c
            if c == quote:
                quote = None
        elif c in "'\"":
            quote = c
            cur += c
        elif c in "[{":
            depth += 1
            cur += c
        elif c in "]}":
            depth -= 1
            cur += c
        elif c == "," and depth == 0:
            parts.append(cur.strip())
            cur = ""
        else:
            cur += c
    if cur.strip():
        parts.append(cur.strip())
    return parts


def _scalar(text):
    text = text.strip()
    if not text:
        return None
    if text[0] == "'" and text.endswith("'") and len(text) > 1:
        return text[1:-1].replace("''", "'")
    if text[0] == '"' and text.endswith('"') and len(text) > 1:
        return json.loads(text) if "\\" in text else text[1:-1]
    if text[0] == "{" and text.endswith("}"):
        out = {}
        for part in _split_flow(text[1:-1]):
            k, _, v = part.partition(":")
            out[_scalar(k)] = _scalar(v)
        return out
    if text[0] == "[" and text.endswith("]"):
        return [_scalar(p) for p in _split_flow(text[1:-1])]
    return text


_KEY = re.compile(r"^((?:[^'\"#:\s][^:#]*?)|'[^']*'|\"[^\"]*\")\s*:(?:\s+(.*))?$")


class _Reader:
    def __init__(self, text):
        self.raw = text.splitlines()
        self.i = 0
        # Each line as [indent, content]; a "- " item is rewritten in place to its content at a deeper indent.
        self.lines = [[len(line) - len(line.lstrip(" ")), line.strip()] for line in self.raw]

    def _significant(self, i):
        while i < len(self.lines):
            content = self.lines[i][1]
            if content and not content.startswith("#"):
                return i
            i += 1
        return i

    def parse(self):
        i = self._significant(0)
        if i >= len(self.lines):
            return None
        value, _ = self._block(i, self.lines[i][0])
        return value

    def _block(self, i, indent):
        i = self._significant(i)
        if i >= len(self.lines) or self.lines[i][0] < indent:
            return None, i
        if self.lines[i][1] == "-" or self.lines[i][1].startswith("- "):
            return self._sequence(i, self.lines[i][0])
        return self._mapping(i, self.lines[i][0])

    def _sequence(self, i, indent):
        out = []
        while True:
            i = self._significant(i)
            if i >= len(self.lines) or self.lines[i][0] != indent:
                return out, i
            content = self.lines[i][1]
            if not (content == "-" or content.startswith("- ")):
                return out, i
            rest = content[1:].lstrip()
            if not rest:
                value, i = self._block(i + 1, indent + 1)
                out.append(value)
                continue
            if rest[0] not in "'\"[{" and _KEY.match(_strip_comment(rest)):
                self.lines[i] = [indent + len(content) - len(rest), rest]
                value, i = self._mapping(i, self.lines[i][0])
                out.append(value)
                continue
            value, i = self._value(rest, i, indent)
            out.append(value)

    def _mapping(self, i, indent):
        out = {}
        while True:
            i = self._significant(i)
            if i >= len(self.lines) or self.lines[i][0] != indent or self.lines[i][1].startswith("- "):
                return out, i
            content = self.lines[i][1]
            m = _KEY.match(_strip_comment(content)) or _KEY.match(content)
            if not m:
                raise YamlError(f"line {i + 1}: expected a key: {content!r}")
            key = _scalar(m.group(1))
            rest = content[len(m.group(1)):].lstrip()[1:].strip()
            if not rest or rest.startswith("#"):
                j = self._significant(i + 1)
                if j < len(self.lines) and (self.lines[j][0] > indent or (
                        self.lines[j][0] == indent and (self.lines[j][1] == "-" or self.lines[j][1].startswith("- ")))):
                    value, i = self._block(j, self.lines[j][0])
                else:
                    value, i = None, i + 1
            else:
                value, i = self._value(rest, i, indent)
            out[key] = value

    def _value(self, rest, i, indent):
        """A scalar that starts on line i after the key or dash; returns it and the next line."""
        if rest[0] in "|>":
            header = _strip_comment(rest)
            lines, j, block_indent = [], i + 1, None
            while j < len(self.raw):
                line = self.raw[j]
                if line.strip():
                    ind = len(line) - len(line.lstrip(" "))
                    if ind <= indent:
                        break
                    block_indent = ind if block_indent is None else block_indent
                    lines.append(line[block_indent:])
                else:
                    lines.append("")
                j += 1
            while lines and not lines[-1]:
                lines.pop()
            text = "\n".join(lines) if header[0] == "|" else re.sub(r"(?<!\n)\n(?!\n)", " ", "\n".join(lines))
            return text + ("" if header.endswith("-") else "\n"), j
        text, j = rest, i + 1
        if rest[0] in "'\"" and not (len(_strip_comment(rest)) > 1 and _strip_comment(rest).endswith(rest[0])):
            while j < len(self.raw) and not text.rstrip().endswith(rest[0]):
                text += " " + self.raw[j].strip()
                j += 1
            return _scalar(text), j
        text = _strip_comment(text)
        # A plain scalar continues on deeper lines that are not keys or items.
        while True:
            k = self._significant(j)
            if k >= len(self.lines) or self.lines[k][0] <= indent:
                break
            text += " " + _strip_comment(self.lines[k][1])
            j = k + 1
        return _scalar(text), j


def load_yaml(path):
    return _Reader(Path(path).read_text()).parse()


# ---------------------------------------------------------------------------------------------------------------------------
# Permissions


def level(name):
    return LEVELS.index(name) if name in LEVELS else -1


def norm_key(key):
    return str(key).replace("-", "_")


def satisfies(held, need):
    """held: {permission: level}; need: ["perm:level", ...], all of them."""
    for item in need:
        perm, _, lvl = item.partition(":")
        if level(held.get(perm, "none")) < level(lvl):
            return False
    return True


def app_tables(root, data):
    """What each App holds, from the App table of docs/operations/pipeline.md."""
    doc = (root / "docs/operations/pipeline.md").read_text()
    names = data["app_permission_names"]
    words = {"No access": "none", "Read-only": "read", "Read and write": "write", "Admin": "admin"}
    header, apps = None, {name: {} for name in data["apps"] if not name.startswith("_")}
    for line in doc.splitlines():
        if not line.startswith("|"):
            header = None
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if any(cells[i] == spec["column"] for spec in data["apps"].values() if isinstance(spec, dict) for i in range(len(cells))):
            header = cells
            continue
        if header is None:
            continue
        key = names.get(re.sub(r"\*\*", "", cells[0]))
        if key is None:
            continue
        for app, spec in data["apps"].items():
            if app.startswith("_"):
                continue
            value = cells[header.index(spec["column"])]
            if value not in words:
                raise SystemExit(f"check-app-permissions: pipeline.md: unknown level {value!r} for {cells[0]}")
            if words[value] != "none":
                apps[app][key] = words[value]
    for app, held in apps.items():
        if not held:
            raise SystemExit(f"check-app-permissions: docs/operations/pipeline.md has no App table column for the {app} App")
        held.setdefault("metadata", "read")
    return apps


# ---------------------------------------------------------------------------------------------------------------------------
# Conditions on the repository's files


def conditions(root):
    on = set()
    for f in sorted((root / "config/teams").glob("*.yaml")):
        if re.search(r"^idp_group\s*:\s*\S", f.read_text(), re.M):
            on.add("idp_group")
    return on


# ---------------------------------------------------------------------------------------------------------------------------
# What runs


GH_CALL = re.compile(r"(?<![\w-])gh\s+(api|pr|issue|run|label|repo|release|search|workflow|secret|variable)\b")
JS_CALL = re.compile(r"\bgithub\.(rest|paginate|graphql|request)\b")
SCRIPT_REF = re.compile(r"(?:^|[\s\"'(=])((?:scripts|\.github/scripts|\.github/actions/[\w-]+)/[\w./-]+\.(?:sh|py|js))")
ACTION_PATH_REF = re.compile(r"(?:\$GITHUB_ACTION_PATH|\$\{?ACTION_PATH\}?|\$\{process\.env\.ACTION_PATH\})/([\w./-]+\.(?:sh|py|js))")


def code_lines(text):
    return "\n".join(line for line in text.splitlines() if not line.lstrip().startswith(("#", "//")))


def makes_calls(path):
    text = code_lines(path.read_text())
    return bool(GH_CALL.search(text) or JS_CALL.search(text))


def root_types(directory):
    types = set()
    for tf in sorted(Path(directory).glob("*.tf")):
        text = tf.read_text()
        types.update(re.findall(r'^\s*resource\s+"(github_\w+)"', text, re.M))
        types.update("data." + t for t in re.findall(r'^\s*data\s+"(github_\w+)"', text, re.M))
    return types


class Checker:
    def __init__(self, root, data):
        self.root = root
        self.data = data
        self.endpoints = {k: v for k, v in data["endpoints"].items() if not k.startswith("_")}
        self.apps = app_tables(root, data)
        self.on = conditions(root)
        self.errors = []
        self.warnings = []
        self.verbose = False

    # --- tokens

    def workflow_token(self, workflow, job):
        perms = job.get("permissions", workflow.get("permissions"))
        held = {"metadata": "read"}
        if perms is None:
            self.warnings.append("no permissions: block; the repository's default token permissions apply (assumed contents read)")
            held["contents"] = "read"
        elif perms == "read-all":
            held = {k: "read" for k in ("actions", "contents", "issues", "pull_requests", "metadata", "deployments", "checks", "statuses", "packages", "pages")}
        elif perms == "write-all":
            held = {k: "write" for k in ("actions", "contents", "issues", "pull_requests", "deployments", "checks", "statuses", "packages", "pages")}
            held["metadata"] = "read"
        elif isinstance(perms, dict):
            for k, v in perms.items():
                if v in ("read", "write"):
                    held[norm_key(k)] = v
        return held

    def app_token(self, where, job, step):
        env = job.get("environment")
        env = env.get("name") if isinstance(env, dict) else env
        app = next((a for a, spec in self.data["apps"].items() if isinstance(spec, dict) and env in spec["environments"]), None)
        if app is None:
            self.errors.append(f"{where}: an App token in environment {env!r}, which no App in the data is for")
            return {"metadata": "read"}, None, set()
        holds = self.apps[app]
        inputs = step.get("with") or {}
        asked = {}
        if inputs.get("permissions"):
            try:
                asked = {norm_key(k): v for k, v in json.loads(inputs["permissions"]).items()}
            except ValueError:
                self.errors.append(f"{where}: the permissions input is not JSON")
        for k, v in inputs.items():
            if k in ("client-id", "private-key", "owner", "permissions", "export-as"):
                continue
            if v:
                asked[norm_key(k)] = v
        for perm, lvl in sorted(asked.items()):
            if level(lvl) < 0:
                self.errors.append(f"{where}: unknown level {lvl!r} for {perm}")
            elif level(holds.get(perm, "none")) < level(lvl):
                self.errors.append(f"{where}: asks for {perm}: {lvl}, but the {app} App holds {holds.get(perm, 'none')} "
                                   "(docs/operations/pipeline.md); the token cannot be made")
        token = dict(asked) if asked else dict(holds)
        token["metadata"] = "read"
        return token, app, set(asked)

    # --- calls

    def needs_of(self, call):
        entry = self.endpoints.get(call)
        if entry is None:
            self.errors.append(f"scripts/app-permissions.json: no endpoint entry for {call!r}")
            return None
        return entry["needs"]

    def check_call(self, where, token, call, use, optional=None):
        """token: (name, held, use-bucket) or None. Records the permissions the first set it satisfies uses."""
        needs = self.needs_of(call)
        if self.verbose:
            print(f"{where}: {call} with {token[0] if token else 'no token'}")
        if not needs:
            return
        if token is None:
            self.errors.append(f"{where}: {call} runs with no token (set GH_TOKEN or mint one before it)")
            return
        name, held, used = token
        for need in needs:
            if satisfies(held, need):
                for item in need:
                    perm, _, lvl = item.partition(":")
                    if level(lvl) > level(used.get(perm, "none")):
                        used[perm] = lvl
                return
        sets = " or ".join("{" + ", ".join(n) + "}" for n in needs)
        message = f"{where}: {call} needs {sets}; the {name} holds " + ", ".join(f"{k}: {v}" for k, v in sorted(held.items()))
        if optional:
            self.warnings.append(message + f" (optional: {optional})")
        else:
            self.errors.append(message)

    def terraform(self, where, token, directory, phase):
        directory = self.root / directory
        if not directory.is_dir():
            self.errors.append(f"{where}: Terraform root {directory} not found")
            return
        types = self.data["provider"]["types"]
        for call in self.data["provider"]["configure"]:
            self.check_call(f"{where} (provider)", token, call, None)
        for t in sorted(root_types(directory)):
            spec = types.get(t)
            if spec is None:
                self.errors.append(f"{where}: {t} has no entry under provider.types in scripts/app-permissions.json")
                continue
            if spec.get("when") and spec["when"] not in self.on:
                continue
            calls = list(spec.get("read", []))
            if phase == "write" and not t.startswith("data."):
                calls += spec.get("write", [])
            for call in calls:
                self.check_call(f"{where} ({t}, {'apply' if phase == 'write' else 'refresh'})", token, call, None)

    def run_file(self, where, rel, tokens, inputs, seen):
        if rel in seen:
            return
        seen.add(rel)
        path = self.root / rel
        if not path.is_file():
            self.errors.append(f"{where}: {rel} not found")
            return
        entry = self.data["callers"].get(rel)
        if entry is None:
            if makes_calls(path):
                self.errors.append(f"{where}: {rel} calls GitHub but has no entry under callers in scripts/app-permissions.json")
            return
        token = tokens["js"] if rel.endswith(".js") else tokens["GH_TOKEN"] if entry.get("token") == "GH_TOKEN" else tokens["gh"]
        for item in entry.get("calls", []):
            call, optional = (item["call"], item.get("optional")) if isinstance(item, dict) else (item, None)
            self.check_call(f"{where} -> {rel}", token, call, None, optional)
        if entry.get("terraform"):
            directory = inputs.get("working-directory")
            if not directory:
                self.errors.append(f"{where}: {rel} runs Terraform, but the step names no working-directory")
            else:
                self.terraform(f"{where} -> terraform {directory}", tokens["GITHUB_TOKEN"], directory, entry["terraform"])
        for other in entry.get("runs", []):
            self.run_file(where, other, tokens, inputs, seen)

    # --- jobs and steps

    def resolve(self, value, state):
        """The token an environment value names: ('workflow'|'app'|None)."""
        if value is None:
            return None
        v = re.sub(r"\s+", "", str(value))
        if v in ("${{github.token}}", "${{secrets.GITHUB_TOKEN}}"):
            return state["workflow"]
        m = re.fullmatch(r"\$\{\{steps\.([\w-]+)\.outputs\.token\}\}", v)
        if m and m.group(1) in state["app_steps"]:
            return state["app_steps"][m.group(1)]
        m = re.fullmatch(r"\$\{\{env\.(\w+)\}\}", v)
        if m:
            return state["env"].get(m.group(1))
        return ("an unknown token", {}, {})

    def tokens_for(self, state, env, script_with=None):
        step_env = {k: self.resolve(v, state) for k, v in (env or {}).items() if k in ("GH_TOKEN", "GITHUB_TOKEN")}
        gh_token = step_env.get("GH_TOKEN", state["env"].get("GH_TOKEN"))
        github_token = step_env.get("GITHUB_TOKEN", state["env"].get("GITHUB_TOKEN"))
        js = self.resolve((script_with or {}).get("github-token"), state) if (script_with or {}).get("github-token") else state["workflow"]
        return {"gh": gh_token or github_token, "GH_TOKEN": gh_token, "GITHUB_TOKEN": github_token, "js": js}

    def run_text(self, where, text, tokens, inputs, action_dir=None):
        code = code_lines(text or "")
        seen = set()
        refs = [m.group(1) for m in SCRIPT_REF.finditer(code)]
        if action_dir is not None:
            refs += [str((action_dir / m.group(1)).resolve().relative_to(self.root)) for m in ACTION_PATH_REF.finditer(code)]
        for rel in refs:
            self.run_file(where, rel, tokens, inputs, seen)
        inline = {k: v for k, v in self.data["inline"].items() if not k.startswith("_")}
        for m in GH_CALL.finditer(code):
            start = code[m.start():]
            match = next((k for k in inline if start.startswith(k)), None)
            if match is None:
                self.errors.append(f"{where}: `{start.splitlines()[0][:60]}` is not listed under inline in scripts/app-permissions.json")
                continue
            for call in inline[match]:
                self.check_call(where, tokens["gh"], call, None)

    def steps(self, where, steps, state, inputs, outer_env, action_dir=None):
        for n, step in enumerate(steps or [], 1):
            name = step.get("name") or step.get("id") or step.get("uses") or f"step {n}"
            here = f"{where} / {name}"
            env = dict(outer_env or {})
            env.update(step.get("env") or {})
            uses = str(step.get("uses") or "")
            if uses.rstrip("/").endswith(".github/actions/github-app-token"):
                token, app, asked = self.app_token(here, state["job"], step)
                label = f"{app} App token of {state['job_id']}"
                tok = (label, token, {})
                state["minted"].append((label, token, tok[2], asked, app))
                if step.get("id"):
                    state["app_steps"][step["id"]] = tok
                export = (step.get("with") or {}).get("export-as") or "GITHUB_TOKEN"
                state["env"][export] = tok
                continue
            if uses.startswith("./"):
                action_path = self.root / uses[2:]
                action = load_yaml(action_path / "action.yml")
                runs = (action or {}).get("runs") or {}
                if runs.get("using") != "composite":
                    continue
                self.steps(f"{where} / {uses[2:]}", runs.get("steps"), state, step.get("with") or {}, env, action_path)
                continue
            if uses.startswith("actions/checkout"):
                token = (step.get("with") or {}).get("token")
                self.check_call(here, self.resolve(token, state) if token else state["workflow"], "GIT fetch", None)
                continue
            if uses.startswith("actions/github-script"):
                tokens = self.tokens_for(state, env, step.get("with"))
                self.run_text(here, (step.get("with") or {}).get("script"), tokens, inputs, action_dir)
                continue
            if "run" in step:
                self.run_text(here, step["run"], self.tokens_for(state, env), inputs, action_dir)

    def job(self, wf_path, workflow, job_id, job):
        where = f"{wf_path.name}: {job_id}"
        held = self.workflow_token(workflow, job)
        wtok = (f"workflow token of {job_id}", held, {})
        state = {"job": job, "job_id": job_id, "workflow": wtok, "env": {}, "app_steps": {}, "minted": []}
        outer = dict(workflow.get("env") or {})
        outer.update(job.get("env") or {})
        for k in ("GH_TOKEN", "GITHUB_TOKEN"):
            if k in outer:
                state["env"][k] = self.resolve(outer.pop(k), state)
        self.steps(where, job.get("steps"), state, {}, outer)
        # More than the calls need.
        for label, token, used, asked, app in state["minted"]:
            for perm in sorted(asked):
                if perm == "metadata":
                    continue
                if perm not in used:
                    self.warnings.append(f"{where}: the {label} asks for {perm}: {token[perm]}, which no call of the job needs")
                elif level(used[perm]) < level(token[perm]):
                    self.warnings.append(f"{where}: the {label} asks for {perm}: {token[perm]}, the calls need {used[perm]}")
            if not asked:
                self.app_use.setdefault(app, {})
                for perm, lvl in used.items():
                    if level(lvl) > level(self.app_use[app].get(perm, "none")):
                        self.app_use[app][perm] = lvl
        for perm, lvl in sorted(held.items()):
            if perm in ("metadata", "id_token"):
                continue
            if perm not in wtok[2]:
                self.warnings.append(f"{where}: the workflow token has {perm}: {lvl}, which no call of the job needs")

    def workflows(self, paths):
        self.app_use = {}
        for path in paths:
            workflow = load_yaml(path) or {}
            for job_id, job in (workflow.get("jobs") or {}).items():
                if job.get("uses"):
                    continue
                self.job(path, workflow, job_id, job)
        for app, used in sorted(self.app_use.items()):
            for perm, lvl in sorted(self.apps[app].items()):
                if perm != "metadata" and perm not in used:
                    self.warnings.append(f"the {app} App holds {perm}: {lvl}, which no job that takes all it holds needs")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--root", default=str(Path(__file__).resolve().parents[1]))
    parser.add_argument("--data")
    parser.add_argument("--verbose", action="store_true", help="print every call with the token it runs with")
    parser.add_argument("workflows", nargs="*")
    args = parser.parse_args(argv)
    root = Path(args.root).resolve()
    data = json.loads(Path(args.data or root / "scripts/app-permissions.json").read_text())
    paths = [Path(p) for p in args.workflows] or sorted((root / ".github/workflows").glob("*.yml"))
    checker = Checker(root, data)
    checker.verbose = args.verbose
    try:
        checker.workflows(paths)
    except YamlError as e:
        print(f"::error::check-app-permissions: {e}", file=sys.stderr)
        return 2
    for w in dict.fromkeys(checker.warnings):
        print(f"::warning::check-app-permissions: {w}")
    for e in dict.fromkeys(checker.errors):
        print(f"::error::check-app-permissions: {e}", file=sys.stderr)
    if checker.errors:
        return 1
    print(f"check-app-permissions: every call of {len(paths)} workflow(s) has the permission it needs")
    return 0


if __name__ == "__main__":
    sys.exit(main())
