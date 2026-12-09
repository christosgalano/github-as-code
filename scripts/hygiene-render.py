#!/usr/bin/env python3
"""Renders the sections of the hygiene report as one Markdown issue body, with the verdict first. No network.

Each input file is a JSON object with a `sections` list (scripts/hygiene-live.py and scripts/drift-report.sh write one), a
bare list of sections, or one section (scripts/daily-check.sh writes those). A section:

  id, title       a short key and the `###` heading
  about           one sentence of what it compares (Markdown written by the scripts, never names read from GitHub)
  state           clean, findings, unreadable (the token could not read it) or failed (the check could not run at all)
  checked         how many things it compared
  clean           the text for nothing found ("None." or "All match."); empty with notes, to show the notes alone
  findings        [{name, note, args}]: one list item each, the name in a code span; note is plain text whose {0}, {1}, ... are
                  args, each in a code span. Names and args are escaped here, so a name read from GitHub cannot inject Markdown
  body            Markdown written by the scripts, shown instead of the findings list (tables, code blocks)
  count           the number of findings, for a section with a body
  notes           [{name, note, args}] like findings, listed for information under the findings or the clean text: never a
                  finding, never counted in the verdict (stale repositories, self-review off production)
  reason          {text, args} (or a string): why it was not read or could not run, escaped like a note
  fails           true when its findings, or its not being read, fail the report (the policy, drift on a root, the
                  repository list of the live checks)
  why             the words for the verdict line when it fails ("the policy fails")

The verdict: **Failed** when a section with `fails` has findings or was not read, or a section could not run; **Needs a look**
when there are other findings or a section was not read; **Passed** otherwise. Notes never change it. Sections come in that order (failing, then to look at, then clean),
each group in the order of the inputs. A list longer than FOLD items folds the rest into <details>; one longer than MAX_ITEMS is
cut with a count. The body stays under GitHub's limit for an issue (65536 characters): sections that do not fit are cut to their
heading and a note.

Usage: scripts/hygiene-render.py [--out <file>] [--marker <text>] [--org <org>] [--run-url <url>] [--docs-url <url>] <json>...
  With --out the body goes to the file and the status (fail, warn or pass) to stdout; without it the body goes to stdout.
  --run-url defaults to the run of GITHUB_SERVER_URL, GITHUB_REPOSITORY and GITHUB_RUN_ID, when they are set.
"""
import argparse
import json
import os
import re
import sys

FOLD = 10
MAX_ITEMS = 100
LIMIT = 65536
MARGIN = 1000  # room for the cut notes and the footer
MAX_NAME = 100

STATES = ("clean", "findings", "unreadable", "failed")


def code(value):
    """One code span. Control characters become spaces and backticks quotes, so a name cannot close it or start a block."""
    s = re.sub(r"[\x00-\x1f\x7f]", " ", str(value)).replace("`", "'")
    if len(s) > MAX_NAME:
        s = s[: MAX_NAME - 3] + "..."
    if not s.strip():
        s = "(empty)"
    return f"`{s}`"


_ESCAPE = re.compile(r"([\\`*_\[\]<>#|~])")


def text(value):
    """Plain text: Markdown and HTML characters escaped, and @ and # kept from making a mention or an issue link."""
    s = re.sub(r"[\x00-\x1f\x7f]", " ", str(value))
    s = s.replace("&", "&amp;")
    s = _ESCAPE.sub(r"\\\1", s)
    return s.replace("@", "@&#8203;").replace("\\#", "#&#8203;")


def fill(template, args=()):
    """A note or a reason: the template's words escaped, each {n} replaced by args[n] in a code span."""
    if isinstance(template, dict):
        template, args = template.get("text", ""), template.get("args", [])
    parts = re.split(r"\{(\d+)\}", str(template or ""))
    out = []
    for i, part in enumerate(parts):
        if i % 2:
            n = int(part)
            out.append(code(args[n]) if n < len(args) else "")
        else:
            out.append(text(part))
    return "".join(out)


def item(finding):
    line = "- " + code(finding.get("name", ""))
    note = fill(finding.get("note", ""), finding.get("args", []))
    return line + (f": {note}" if note else "")


def finding_list(findings):
    lines = [item(f) for f in findings[:MAX_ITEMS]]
    out = lines[:FOLD]
    if len(lines) > FOLD:
        out += ["", f"<details><summary>{len(lines) - FOLD} more</summary>", ""] + lines[FOLD:] + ["", "</details>"]
    if len(findings) > MAX_ITEMS:
        out += ["", f"And {len(findings) - MAX_ITEMS} more, not listed here."]
    return "\n".join(out)


def count_of(section):
    if section["state"] != "findings":
        return 0
    return int(section.get("count", len(section.get("findings") or [])))


def failing(section):
    return section["state"] == "failed" or (section["state"] in ("findings", "unreadable") and bool(section.get("fails")))


def group(section):
    if failing(section):
        return 0
    if section["state"] in ("findings", "unreadable"):
        return 1
    return 2


def render_section(section, short=False):
    out = [f"### {section['title']}", ""]
    if section.get("about"):
        out += [section["about"], ""]
    state = section["state"]
    if short:
        out.append(f"Not shown: the report is at GitHub's size limit for an issue ({count_of(section)} findings).")
        return "\n".join(out)
    if state in ("unreadable", "failed"):
        label = "Not read" if state == "unreadable" else "Could not run"
        out.append(f"{label}: {fill(section.get('reason') or 'no reason given')}")
        if section.get("body"):
            out += ["", section["body"].rstrip()]
    elif section.get("body"):
        out.append(section["body"].rstrip())
    elif state == "findings":
        out.append(finding_list(section.get("findings") or []))
    elif section.get("clean") or not section.get("notes"):  # a section that only lists notes may leave its clean text out
        out.append(section.get("clean") or "None.")
    notes = section.get("notes") or []
    if notes and state in ("clean", "findings"):
        out += ([] if out[-1] == "" else [""]) + [f"For information, not counted as findings ({len(notes)}):", "", finding_list(notes)]
    return "\n".join(out)


def join_words(words):
    words = list(words)
    if len(words) <= 1:
        return "".join(words)
    return ", ".join(words[:-1]) + " and " + words[-1]


def verdict(sections):
    failed = [s for s in sections if failing(s)]
    if failed:
        why = [s.get("why") or s["title"] for s in failed if s["state"] == "findings"]
        why += [s.get("why") or f"{s['title']} could not be read" for s in failed if s["state"] == "unreadable"]
        why += [f"{s['title']} could not run" for s in failed if s["state"] == "failed"]
        return "fail", f"**Failed**: {join_words(why)}. This needs action."
    found = [s["title"] for s in sections if s["state"] == "findings"]
    unread = [s["title"] for s in sections if s["state"] == "unreadable"]
    if found or unread:
        parts = []
        if found:
            parts.append(f"findings in {join_words(found)}")
        if unread:
            parts.append(f"{join_words(unread)} could not be read")
        return "warn", f"**Needs a look**: {'; '.join(parts)}."
    return "pass", "**Passed**: every check ran and found nothing to act on."


def load(paths):
    sections, org = [], None
    for path in paths:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict) and "sections" in data:
            org = org or data.get("org")
            data = data["sections"]
        elif isinstance(data, dict):  # one section
            data = [data]
        if not isinstance(data, list):
            raise ValueError(f"{path}: no list of sections")
        for s in data:
            if not isinstance(s, dict) or s.get("state") not in STATES or not s.get("title"):
                raise ValueError(f"{path}: a section without a title or a known state")
            sections.append(s)
    return sections, org


def render(sections, org=None, run_url=None, docs_url=None, marker=None):
    status, line = verdict(sections)
    checked = sum(int(s.get("checked", 0)) for s in sections)
    findings = sum(count_of(s) for s in sections)
    unreadable = sum(1 for s in sections if s["state"] in ("unreadable", "failed"))
    info = sum(len(s.get("notes") or []) for s in sections if s["state"] in ("clean", "findings"))
    head = ([f"<!-- {marker} -->"] if marker else []) + [
        line,
        f"{checked} checked, {findings} findings, {unreadable} unreadable" + (f", {info} for information" if info else ""),
        "",
        "> [!NOTE]",
        f"> Read-only report of {code(org) if org else 'the organisation'}. It never changes the organisation."
        + (f" [The run]({run_url})." if run_url else ""),
    ]
    foot = ["", "", f"What each section means and what to do: [the hygiene report]({docs_url})."] if docs_url else []
    body = "\n".join(head)
    budget = LIMIT - MARGIN - len("\n".join(foot))
    ordered = sorted(sections, key=group)  # stable: each group keeps the order of the inputs
    for s in ordered:
        part = "\n\n" + render_section(s)
        if len(body) + len(part) > budget:
            part = "\n\n" + render_section(s, short=True)
            if len(body) + len(part) > budget:
                body += "\n\nThe rest is cut: the report is at GitHub's size limit for an issue."
                break
        body += part
    return status, body + "\n".join(foot) + "\n"


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("inputs", nargs="+")
    p.add_argument("--out")
    p.add_argument("--marker")
    p.add_argument("--org")
    p.add_argument("--run-url")
    p.add_argument("--docs-url")
    a = p.parse_args(argv)
    run_url = a.run_url
    if run_url is None and os.environ.get("GITHUB_REPOSITORY") and os.environ.get("GITHUB_RUN_ID"):
        server = os.environ.get("GITHUB_SERVER_URL", "https://github.com")
        run_url = f"{server}/{os.environ['GITHUB_REPOSITORY']}/actions/runs/{os.environ['GITHUB_RUN_ID']}"
    try:
        sections, org = load(a.inputs)
    except (OSError, ValueError) as e:
        print(f"hygiene-render: {e}", file=sys.stderr)
        return 2
    status, body = render(sections, a.org or org, run_url, a.docs_url, a.marker)
    if a.out:
        with open(a.out, "w", encoding="utf-8") as f:
            f.write(body)
        print(status)
    else:
        sys.stdout.write(body)
    return 0


if __name__ == "__main__":
    sys.exit(main())
