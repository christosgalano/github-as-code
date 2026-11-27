#!/usr/bin/env python3
"""Compares two outputs of scripts/effective-rules.sh and writes a Markdown report of what changed, per repository.

A rule is its type and its parameters; a rule whose parameters changed shows as one removed and one added. A repository that only
one side lists is reported as new, or as no longer listed (archived, renamed or deleted). Exit 0 when nothing changed, 1 when
something did, 2 when a file cannot be read. The report goes to stdout either way.

Usage: scripts/rules-diff.py <before.json> <after.json>
"""
import json
import sys

MAX_LISTED = 50


def load(path):
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    if not isinstance(data, list):
        raise ValueError(f"{path}: not a list of repositories")
    return {
        r["repo"]: {json.dumps(rule, sort_keys=True) for rule in r.get("rules", [])}
        for r in data
    }


def describe(rule_json):
    """One short line for a rule: its type, and for required checks and pull requests the values that matter."""
    rule = json.loads(rule_json)
    kind, p = rule["type"], rule.get("parameters") or {}
    if kind == "required_status_checks":
        checks = ", ".join(c.get("context", "?") for c in p.get("required_status_checks", []))
        return f"required checks: {checks}"
    if kind == "pull_request":
        parts = [f"{p.get('required_approving_review_count', 0)} approval(s)"]
        for key, label in (
            ("require_code_owner_review", "code owner review"),
            ("require_last_push_approval", "approval after last push"),
            ("dismiss_stale_reviews_on_push", "stale approvals dismissed"),
        ):
            if p.get(key):
                parts.append(label)
        return "pull request: " + ", ".join(parts)
    if kind == "workflows":
        files = ", ".join(w.get("path", "?") for w in p.get("workflows", []))
        return f"required workflows: {files}"
    return kind


def main(argv):
    if len(argv) != 3:
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        return 2
    try:
        before, after = load(argv[1]), load(argv[2])
    except (OSError, ValueError, KeyError, TypeError) as e:
        print(f"rules-diff: {e}", file=sys.stderr)
        return 2

    rows = []
    for repo in sorted(set(before) | set(after)):
        if repo not in after:
            rows.append((repo, "no longer listed (archived, renamed or deleted)", ""))
            continue
        if repo not in before:
            rows.append((repo, "", "new repository: " + ("; ".join(sorted(describe(r) for r in after[repo])) or "no rules")))
            continue
        removed = sorted(describe(r) for r in before[repo] - after[repo])
        added = sorted(describe(r) for r in after[repo] - before[repo])
        if removed or added:
            rows.append((repo, "; ".join(removed), "; ".join(added)))

    print("#### Branch rules")
    print()
    if not rows:
        print(f"No change to the rules on any default branch ({len(after)} repositories).")
        return 0
    print(f"{len(rows)} of {len(after)} repositories changed since the last run. A change that no pull request here explains is drift:")
    print("find who made it (the organisation audit log) and restore it, or record it in a pull request.")
    print()
    print("| Repository | Removed | Added |")
    print("| --- | --- | --- |")
    for repo, removed, added in rows[:MAX_LISTED]:
        cell = lambda s: (s or "-").replace("|", "\\|")
        print(f"| `{repo}` | {cell(removed)} | {cell(added)} |")
    if len(rows) > MAX_LISTED:
        print()
        print(f"And {len(rows) - MAX_LISTED} more; the run's artifact has both lists.")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
