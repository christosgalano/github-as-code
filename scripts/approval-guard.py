#!/usr/bin/env python3
"""Refuses a deployment that someone who took part in the change approved. Runs in each job that waits in a privileged
environment (identity-apply, repos-apply, org-plan, org-apply), after its approval and before any credential is minted.

Prevent self-review on an environment stops only the person who started the run, and on main that is whoever merged. So the
author of a pull request could approve its deployment once someone else merged it. This reads who approved the environment in
this run and refuses when one of them took part in any change the job deploys. The job deploys every commit since the root was
last in sync (scripts/synced-commit.sh), not only the one at the tip of main: a change of Alice's still waiting goes out with
Bob's, and Alice must not approve it.

Taking part in a change: authoring or committing one of its commits, being named in a `Co-authored-by` trailer, opening its
merged pull request, or authoring or committing a commit of that pull request. For a pull request a bot opened, its assignees
count too. Accounts are compared by id, and a co-author known only by a noreply address by login. GitHub's web-flow committer
(a merge or squash made in the web UI) is nobody. A trailer whose address is not a GitHub noreply address names nobody
checkable, and the output says so.

  scripts/approval-guard.py <owner/repo> <run id> <commit> <environment> <identity|repos|org>

Reads only (GET through `gh api`), with GH_TOKEN: the workflow's token, with actions, contents and pull-requests read. In
on-merge mode (TF_APPLY_MODE=on-merge) no environment waits for a reviewer, so it does nothing. Without a commit on which the
root was in sync (a new installation, or none in the newest runs) only this run's commit is checked, with a notice. Every
approval of the environment in the run counts, from every attempt: a re-run never makes a refusal pass.

Exit 0: allowed. 1: refused. 2: bad input, or GitHub could not be read. SYNCED_COMMIT overrides the synced-commit command (tests).
"""
import json
import os
import re
import subprocess
import sys

WEB_FLOW_ID = 19864447  # GitHub's committer of a merge or squash made in the web UI
NOREPLY = re.compile(r"^(?:(\d+)\+)?([A-Za-z0-9][A-Za-z0-9-]*(?:\[bot\])?)@users\.noreply\.github\.com$", re.I)
TRAILER = re.compile(r"(?im)^co-authored-by:[^<\n]*<([^>\n]+)>")
ROOTS = ("identity", "repos", "org")


class ReadError(Exception):
    pass


def gh(path, paginate=True):
    """GET path. With paginate, a list endpoint comes back as one list, and an object whose members are lists (`commits`) as
    one object holding every page."""
    run = subprocess.run(["gh", "api", *(["--paginate", "--slurp"] if paginate else []), path], capture_output=True, text=True)
    if run.returncode != 0:
        raise ReadError(f"GET {path}: {(run.stderr or run.stdout).strip() or 'gh api failed'}")
    data = json.loads(run.stdout or "null")
    if not paginate:
        return data
    if not data:
        return []
    if all(isinstance(page, list) for page in data):
        return [x for page in data for x in page]
    merged = dict(data[0])
    for page in data[1:]:
        for k, v in page.items():
            if isinstance(v, list) and isinstance(merged.get(k), list):
                merged[k] = merged[k] + v
    return merged


def key_of(user, login=None):
    """An account's identity: its id when known, else its login, lowercased."""
    user = user or {}
    if user.get("id") is not None:
        return f"id:{user['id']}"
    name = (user.get("login") or login or "").lower()
    return f"login:{name}" if name else None


class People:
    """Who took part: identity -> what they did."""

    def __init__(self):
        self.roles = {}
        self.notes = []

    def add(self, user, role, login=None):
        user = user or {}
        if user.get("id") == WEB_FLOW_ID or (user.get("login") or login or "").lower() == "web-flow":
            return
        key = key_of(user, login)
        if key:
            self.roles.setdefault(key, set()).add(role)

    def note(self, text):
        if text not in self.notes:
            self.notes.append(text)

    def of(self, user):
        """What this account did, matched by id and by login."""
        found = set()
        for key in {key_of(user), key_of({"login": (user or {}).get("login")})} - {None}:
            found |= self.roles.get(key, set())
        return sorted(found)


def commit_people(commit, where, people):
    """The author, committer and co-authors of a commit object from the commits, compare or pull request commits API."""
    sha = commit.get("sha", "")[:7]
    for field, verb in (("author", "authored"), ("committer", "committed")):
        if commit.get(field):
            people.add(commit[field], f"{verb} commit {sha} of {where}")
        else:
            email = ((commit.get("commit") or {}).get(field) or {}).get("email", "")
            if email and email.lower() != "noreply@github.com":
                people.note(f"the {field} of commit {sha} of {where} uses an email linked to no GitHub account, so they cannot be matched")
    for address in TRAILER.findall((commit.get("commit") or {}).get("message", "")):
        m = NOREPLY.match(address.strip())
        if m:
            people.add({"id": int(m.group(1))} if m.group(1) else None, f"co-authored commit {sha} of {where}", login=m.group(2))
        else:
            people.note(f"a Co-authored-by trailer of commit {sha} of {where} uses an address that is not a GitHub noreply address, "
                        "so that person cannot be matched")


def is_bot(user):
    user = user or {}
    return user.get("type") == "Bot" or str(user.get("login", "")).endswith("[bot]")


def merged_pulls(repo, sha):
    """The pull requests of this repository merged into main as exactly this commit."""
    out = []
    for p in gh(f"repos/{repo}/commits/{sha}/pulls?per_page=100"):
        base = p.get("base") or {}
        if (p.get("merged_at") and p.get("merge_commit_sha") == sha and base.get("ref") == "main"
                and ((base.get("repo") or {}).get("full_name") or "").lower() == repo.lower()):
            out.append(p)
    return out


def pull_people(repo, pr, people):
    """Adds who took part in the pull request; returns the shas of its commits."""
    where = f"pull request #{pr['number']}"
    people.add(pr.get("user"), f"opened {where}")
    commits = gh(f"repos/{repo}/pulls/{pr['number']}/commits?per_page=100")
    for commit in commits:
        commit_people(commit, where, people)
    if is_bot(pr.get("user")):
        for a in pr.get("assignees") or []:
            if not is_bot(a):
                people.add(a, f"is assigned {where}, which a bot opened")
    return {c.get("sha") for c in commits}


def approvers(repo, run_id, environment):
    """The accounts that approved this environment in this run, from every attempt, once each."""
    out = {}
    for a in gh(f"repos/{repo}/actions/runs/{run_id}/approvals"):
        if a.get("state") == "approved" and environment in [e.get("name") for e in a.get("environments") or []]:
            key = key_of(a.get("user"))
            if key:
                out.setdefault(key, a["user"])
    return list(out.values())


def synced(repo, root):
    """The newest commit of main on which the root was in sync, or None."""
    command = os.environ.get("SYNCED_COMMIT") or os.path.join(os.path.dirname(os.path.abspath(__file__)), "synced-commit.sh")
    run = subprocess.run([command, repo, root], capture_output=True, text=True)
    if run.returncode != 0:
        raise ReadError(f"synced-commit.sh {root}: {run.stderr.strip() or 'failed'}")
    return run.stdout.strip() or None


def check(repo, run_id, sha, environment, root):
    """(exit code, lines to print)."""
    approved = approvers(repo, run_id, environment)
    if not approved:
        return 1, [f"::error title=approval-guard::No approval of {environment} is recorded for this run, so who approved it cannot "
                   "be checked. Give the environment required reviewers, and approve the run in Review deployments."]
    notices = []
    base = synced(repo, root)
    commits = None
    if base and base != sha:
        compared = gh(f"repos/{repo}/compare/{base}...{sha}?per_page=100")
        if compared.get("status") == "ahead":
            commits = compared.get("commits") or []
            since = f"since {base[:7]}"
        else:
            notices.append(f"{root} was last in sync at {base[:7]}, which is not behind {sha[:7]}: only {sha[:7]} is checked")
    elif not base:
        notices.append(f"no earlier run of main left {root} in sync: only {sha[:7]} is checked")
    if commits is None:
        commits = [gh(f"repos/{repo}/commits/{sha}", paginate=False)]
        since = "of this run"
    people = People()
    pulls, in_pulls, alone = set(), set(), []
    for commit in commits:
        commit_people(commit, "main", people)
        found = merged_pulls(repo, commit["sha"])
        if not found:
            alone.append(commit["sha"])
        for pr in found:
            pulls.add(pr["number"])
            in_pulls |= pull_people(repo, pr, people)
    # With merge commits, a pull request's own commits reach main beside its merge commit: they came through it.
    notices += [f"commit {sha[:7]} reached main without a pull request: its author and committer are compared"
                for sha in alone if sha not in in_pulls]
    notices += people.notes
    refused = []
    for who in approved:
        did = people.of(who)
        if did:
            refused.append(f"::error title=approval-guard::{who.get('login')} approved {environment} and took part in a change it "
                           f"deploys ({'; '.join(did[:3])}). Reject this run; another reviewer approves a new run (Run workflow "
                           "on main).")
    lines = [f"notice: {n}" for n in notices]
    if refused:
        return 1, refused + lines
    listed = ", ".join(f"#{n}" for n in sorted(pulls)) or "no pull request"
    names = ", ".join(sorted(a.get("login", "?") for a in approved))
    return 0, [f"ok: {environment} was approved by {names}, who took part in none of the {len(commits)} commit(s) {since} "
               f"({listed})"] + lines


def main(argv):
    if len(argv) != 6 or argv[5] not in ROOTS:
        print("usage: approval-guard.py <owner/repo> <run id> <commit> <environment> <identity|repos|org>", file=sys.stderr)
        return 2
    repo, run_id, sha, environment, root = argv[1:]
    mode = os.environ.get("TF_APPLY_MODE") or "reviewed"
    if mode == "on-merge":
        print("Apply mode is on-merge: no environment waits for a reviewer, so there is no approval to check.")
        return 0
    if mode != "reviewed":
        print("::error::TF_APPLY_MODE must be reviewed or on-merge.")
        return 2
    try:
        code, lines = check(repo, run_id, sha, environment, root)
    except (ReadError, ValueError, KeyError, TypeError) as e:
        print(f"::error title=approval-guard::Who approved {environment} could not be checked: {e}. Re-run the job.")
        return 2
    print("\n".join(lines))
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv))
