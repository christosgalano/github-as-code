#!/usr/bin/env python3
"""The live checks of the hygiene report: what GitHub has against what config/ says, beside the Terraform plans and in a form a
person acts on. Prints one JSON object, {org, sections}, in the shape scripts/hygiene-render.py renders. Reads only (GET through
`gh api`, with the token gh finds; in the nightly drift job of terraform.yml, the read-only App's).

Sections, in this order:
  unmanaged             repositories that are not archived and have no file in config/repos
  owner_team            repositories whose owner_team property is unset on GitHub; only when config/org/properties/owner_team.yaml
                        defines the property
  direct_collaborators  people with a direct grant on a repository that has a file whom its `users:` does not name (the login
                        only: the role GitHub reports for a person is the highest of all their grants, so it cannot be compared)
  outside_collaborators the organisation's outside collaborators with no file in config/externals
  team_grants           teams on a repository that has a file, against its `access:` (both directions; teams in
                        config/ignored-teams and enterprise teams, whose slug has a colon, left out)
  secret_protection     repositories with a file where GitHub offers secret scanning and push protection (public ones, and every
                        one with secret_protection: true in config/org/organization.yaml) that have either off while the file
                        leaves it on; from the repository list, so no call of its own
  no_team               member files that name no team; only with membership: files and without team_sync (files only)
  owners                the organisation's Owners against policy/data/owners.yaml (both directions)
  self_review           environments in the files that set allow_self_review: those that look like production (the words of
                        naming.production_environments in policy/data/naming.yaml, as the policy reads them) are findings, the
                        others are listed for information (files only)
  stale                 repositories with no push in --stale-days days (scripts/stale-repos.sh --json), listed for information

A call GitHub refuses (401, 403, 404) or that fails makes its section unreadable, with the call and the answer as the reason:
a read error never reads as nothing found. An empty repository list, or one shorter than the organisation's public repositories,
is unreadable too (the token cannot see them), and the repository list unreadable fails the report: most sections rest on it.
Every list is read with --paginate. A call that fails other than with a 4xx is tried once more. A rate limit (403 or 429 that
says so) stops every later call: what is left is "rate limited". Each call has --call-timeout seconds, and the whole run
--max-seconds: a call after that is "out of time", so a slow organisation leaves sections not read instead of a job that times
out. A check that stops on an error of its own is reported as failed. Exit 0 once the object is written, whatever it found;
exit 2, with nothing on stdout, when the files cannot be read.

Cost: one call per page of the repository list, of the outside collaborators and of the Owners, then three per repository (its
properties, its direct collaborators, its teams; the last two only for a repository with a file), and the repository list again
for the stale repositories: about three calls per repository on the read-only App's installation rate limit, eight at a time.

Usage: scripts/hygiene-live.py --org <org> [--stale-days <days>] [--config <dir>] [--policy-data <dir>] [--max-seconds <s>]
         [--call-timeout <s>]
  Defaults: --stale-days 180, --config config, --policy-data policy/data (in this repository), --max-seconds 600,
  --call-timeout 60.
Needs gh, jq (scripts/stale-repos.sh) and conftest (it reads the YAML the way the policy does).
"""
import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import threading
import time

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
ROLE_NAME = {"read": "pull", "triage": "triage", "write": "push", "maintain": "maintain", "admin": "admin"}
BASE_ROLES = ("pull", "triage", "push", "maintain", "admin")
LIMITS = {"deadline": float("inf"), "call_timeout": 60, "max_seconds": 0}
RATE_LIMITED = threading.Event()


class ReadError(Exception):
    """A call that GitHub refused or that failed: the endpoint as documented and GitHub's answer, and the words for the
    section's reason ({0} the endpoint, {1} the answer, {2} more args)."""

    def __init__(self, endpoint, answer, text="GitHub answered {1} to {0}", more=()):
        super().__init__(f"{endpoint}: {answer}")
        self.endpoint, self.answer, self.text, self.more = endpoint, answer, text, list(more)

    def reason(self, suffix=""):
        return {"text": self.text + suffix, "args": [self.endpoint, self.answer] + self.more}


def rate_limited(endpoint, answer):
    RATE_LIMITED.set()
    return ReadError(endpoint, answer, "rate limited: GitHub answered {1} to {0}")


def out_of_time(endpoint):
    return ReadError(endpoint, "", "out of time: the live checks stop reading after {2} seconds, and {0} was not read",
                     [str(LIMITS["max_seconds"])])


def before_call(endpoint):
    """Raises instead of calling once GitHub has rate limited the run or the run is out of time."""
    if RATE_LIMITED.is_set():
        raise rate_limited(endpoint, "a rate limit earlier in the run")
    if time.monotonic() > LIMITS["deadline"]:
        raise out_of_time(endpoint)


class PartlyRead(Exception):
    """Some of a section's reads failed: the first error, how many failed, of how many."""

    def __init__(self, error, failed, total):
        super().__init__(str(error))
        self.error, self.failed, self.total = error, failed, total


def gh(path, endpoint, paginate=True):
    """GET path; a list read with --paginate comes back as one list. Raises ReadError on a refusal or a failure."""
    cmd = ["gh", "api", path] + (["--paginate", "--slurp"] if paginate else [])
    for attempt in (1, 2):
        before_call(endpoint)
        try:
            run = subprocess.run(cmd, capture_output=True, text=True, timeout=LIMITS["call_timeout"])
        except subprocess.TimeoutExpired:
            if attempt == 2:
                raise ReadError(endpoint, f"no answer in {LIMITS['call_timeout']} seconds") from None
            continue
        if run.returncode == 0:
            data = json.loads(run.stdout or "null")
            if paginate and isinstance(data, list) and all(isinstance(page, list) for page in data):
                return [entry for page in data for entry in page]
            return data
        err = run.stderr.strip()
        m = re.search(r"HTTP (\d{3})", err)
        if (m and m.group(1) == "429") or (m and m.group(1) == "403" and re.search(r"rate limit", err, re.I)):
            raise rate_limited(endpoint, f"HTTP {m.group(1)}")
        if (m and m.group(1).startswith("4")) or attempt == 2:
            raise ReadError(endpoint, f"HTTP {m.group(1)}" if m else (err.splitlines() or ["failed"])[-1][:200])


def public_repos(org):
    """The organisation's count of public repositories (public data), or None when it cannot be read: a floor for the list."""
    try:
        data = gh(f"orgs/{org}", "GET /orgs/{org}", paginate=False)
    except ReadError:
        return None
    count = (data or {}).get("public_repos") if isinstance(data, dict) else None
    return count if isinstance(count, int) else None


def all_of(names, read):
    """read(name) for each name, eight at a time, as {name: result}; any failed read raises PartlyRead."""
    def one(name):
        try:
            return name, read(name), None
        except ReadError as e:
            return name, None, e

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        done = list(pool.map(one, names))
    errors = [e for _, _, e in done if e]
    if errors:  # a rate limit or the end of the run's time says more than the calls it cut short
        first = next((e for e in errors if e.text.startswith(("rate limited", "out of time"))), errors[0])
        raise PartlyRead(first, len(errors), len(names))
    return {name: result for name, result, _ in done}


def permission_of(entry):
    """A team or collaborator from the REST API: pull, triage, push, maintain, admin, or the custom role it holds."""
    role = entry.get("role_name") or ""
    if role:
        return ROLE_NAME.get(role, role)
    permission = entry.get("permission") or ""
    if permission:  # a team's grant: a base role, or the name of the custom role (GitHub sends no role_name for a team)
        return permission if permission in BASE_ROLES else ROLE_NAME.get(permission, permission)
    perms = entry.get("permissions") or {}
    for name in ("admin", "maintain", "push", "triage", "pull"):
        if perms.get(name):
            return name
    return "pull"


# ---------------------------------------------------------------------------------------------------------------- the files
def read_files(config, policy_data):
    """{kind: {lowercase file name: contents}} for the config kinds read here, and the organisation file and the policy data."""
    kinds = ["repos", "members", "externals", "ignored-teams"]
    paths = []
    for kind in kinds:
        d = os.path.join(config, kind)
        if os.path.isdir(d):
            paths += [os.path.join(d, f) for f in sorted(os.listdir(d)) if f.endswith(".yaml")]
    extra = {
        "organization": os.path.join(config, "org", "organization.yaml"),
        "owners": os.path.join(policy_data, "owners.yaml"),
        "naming": os.path.join(policy_data, "naming.yaml"),
    }
    paths += [p for p in extra.values() if os.path.exists(p)]
    found = {kind: {} for kind in list(kinds) + list(extra)}
    if not paths:
        return found
    run = subprocess.run(["conftest", "parse", "--combine"] + paths, capture_output=True, text=True)
    if run.returncode != 0:
        print(f"hygiene-live: the files could not be read: {run.stderr.strip()}", file=sys.stderr)
        sys.exit(2)
    for entry in json.loads(run.stdout):
        path, contents = entry["path"], entry["contents"] or {}
        which = next((k for k, p in extra.items() if os.path.abspath(p) == os.path.abspath(path)), None)
        if which:
            found[which] = contents
        else:
            found[os.path.basename(os.path.dirname(path))][os.path.basename(path)[:-5].lower()] = contents
    return found


def grants_in(contents, field):
    """A repository file's access: or users:, keys lowercased, as GitHub compares them."""
    return {str(k).lower(): str(v) for k, v in ((contents or {}).get(field) or {}).items()}


# ---------------------------------------------------------------------------------------------------------------- sections
def headings(stale_days):
    """Each section's heading and the one sentence of what it compares, by id."""
    return {
        "unmanaged": ("Repositories with no file",
                      "The repositories that are not archived on GitHub against the files in `config/repos/`."),
        "owner_team": ("Repositories with no owner team",
                       "Each repository that is not archived: is its `owner_team` property set on GitHub?"),
        "direct_collaborators": ("Direct collaborators",
                                 "The people with a direct grant on each repository that has a file, against its `users:`. "
                                 "Access goes through teams; each person listed has a direct grant on GitHub that the file "
                                 "does not name. The role is not compared: GitHub reports a person's highest role from every "
                                 "grant, teams and the organisation included."),
        "outside_collaborators": ("Outside collaborators with no file",
                                  "The organisation's outside collaborators against the files in `config/externals/`."),
        "team_grants": ("Team grants that differ from the files",
                        "The teams on each repository that has a file against its `access:`, both ways; the teams in "
                        "`config/ignored-teams/` and enterprise teams are left out."),
        "secret_protection": ("Secret scanning and push protection",
                              "Each repository with a file where GitHub offers them (a public one, and every one when "
                              "`config/org/organization.yaml` says `secret_protection: true`): are they on, as the file says? "
                              "The `repos` root sends them only when it creates a repository, so one adopted, or turned off "
                              "since, shows here."),
        "no_team": ("Members in no team",
                    "Each member file: does it name a team? A member reaches repositories only through teams."),
        "owners": ("Owners", "The organisation's Owners on GitHub against `policy/data/owners.yaml`, both ways."),
        "self_review": ("Environments that allow self-review",
                        "The environments in the files that set `allow_self_review`: a required reviewer may approve a "
                        "deployment they started. Never on production: one whose name looks like production is a "
                        "finding; the others are a decision in the file, listed for information."),
        "stale": ("Stale repositories",
                  f"The repositories that are not archived and have had no push in {stale_days} days, oldest first, with "
                  "their owner team from the files. For information: a repository can stay quiet on purpose."),
    }


def check(org, files, stale_days, config):
    """The sections, in order. One that does not apply (no owner_team property; membership not from the files) is left out."""
    repo_files = files["repos"]
    repos_endpoint = "GET /orgs/{org}/repos"
    try:
        live_repos, repos_error = gh(f"orgs/{org}/repos?type=all&per_page=100", repos_endpoint), None
        if not live_repos:
            raise ReadError(repos_endpoint, "[]", "GitHub answered an empty list to {0}: the token cannot see the repositories")
        public = public_repos(org)
        if public is not None and len(live_repos) < public:
            raise ReadError(repos_endpoint, str(len(live_repos)),
                            "{0} listed {1} repositories, fewer than the organisation's {2} public ones: the list is cut short",
                            [str(public)])
    except ReadError as e:
        live_repos, repos_error = [], e
    active = sorted((r["name"] for r in live_repos if not r.get("archived")), key=str.lower)
    managed = [n for n in active if n.lower() in repo_files]

    def unmanaged():
        return len(active), [{"name": n, "note": "no file in {0}", "args": ["config/repos/"]}
                             for n in active if n.lower() not in repo_files]

    def owner_team():
        values = all_of(active, lambda n: gh(f"repos/{org}/{n}/properties/values",
                                             "GET /repos/{owner}/{repo}/properties/values", paginate=False))
        out = []
        for n in active:
            if not {p.get("property_name"): p.get("value") for p in values[n] or []}.get("owner_team"):
                said = ((repo_files.get(n.lower()) or {}).get("properties") or {}).get("owner_team")
                out.append({"name": n, "note": "the file says {0}", "args": [said]} if said else {"name": n})
        return len(active), out

    def direct_collaborators():
        # affiliation=direct lists the people with a grant of their own on the repository; the role it reports is their
        # highest from every grant (teams, the organisation's base role), so only the login is compared.
        grants = all_of(managed, lambda n: gh(f"repos/{org}/{n}/collaborators?affiliation=direct&per_page=100",
                                              "GET /repos/{owner}/{repo}/collaborators"))
        out, checked = [], 0
        for n in managed:
            declared = grants_in(repo_files[n.lower()], "users")
            for user in grants[n]:
                checked += 1
                login = user.get("login", "")
                if login.lower() not in declared:
                    out.append({"name": n, "note": "{0} has a direct grant, not in the file", "args": [login]})
        return checked, out

    def outside_collaborators():
        people = gh(f"orgs/{org}/outside_collaborators?per_page=100", "GET /orgs/{org}/outside_collaborators")
        logins = sorted((p.get("login", "") for p in people), key=str.lower)
        return len(logins), [{"name": lg, "note": "no file in {0}", "args": ["config/externals/"]}
                             for lg in logins if lg.lower() not in files["externals"]]

    def team_grants():
        live = all_of(managed, lambda n: gh(f"repos/{org}/{n}/teams?per_page=100", "GET /repos/{owner}/{repo}/teams"))
        ignored = set(files["ignored-teams"])
        out, checked = [], 0
        for n in managed:
            # An enterprise team (its slug has a colon) is managed at the enterprise, not in the files.
            has = {t.get("slug", "").lower(): permission_of(t) for t in live[n] if ":" not in t.get("slug", "")}
            said = grants_in(repo_files[n.lower()], "access")
            for slug in sorted((set(has) | set(said)) - ignored):
                checked += 1
                if slug not in said:
                    out.append({"name": n, "note": "{0} holds {1}, not in the file", "args": [slug, has[slug]]})
                elif slug not in has:
                    out.append({"name": n, "note": "the file grants {0} {1}, GitHub has no grant", "args": [slug, said[slug]]})
                elif has[slug] != said[slug]:
                    out.append({"name": n, "note": "{0} holds {1}, the file says {2}", "args": [slug, has[slug], said[slug]]})
        return checked, out

    def secret_protection():
        # The repository list carries security_and_analysis, for a token that may read it. The defaults are the repos root's.
        out, unread, checked = [], [], 0
        for r in live_repos:
            name = r.get("name", "")
            repo = repo_files.get(name.lower())
            if r.get("archived") or repo is None or not (r.get("visibility") == "public" or secret_protection_offered):
                continue
            settings = repo.get("settings") or {}
            live = r.get("security_and_analysis") or {}
            for field, key, words in (("secret_scanning", "secret_scanning", "secret scanning"),
                                      ("push_protection", "secret_scanning_push_protection", "push protection")):
                if settings.get(field, True) is not True:
                    continue
                status = (live.get(key) or {}).get("status")
                if status is None:
                    unread.append(name)
                    break
                checked += 1
                if status != "enabled":
                    out.append({"name": name, "note": "{0} is {1}, the file leaves it on", "args": [words, status]})
        if unread:
            unread = sorted(set(unread), key=str.lower)
            raise ReadError(repos_endpoint, "security_and_analysis",
                            "{0} sent no {1} for {3} repositories, {2} first: the token cannot read it",
                            [unread[0], str(len(unread))])
        return checked, sorted(out, key=lambda f: f["name"].lower())

    def no_team():
        members = files["members"]
        return len(members), [{"name": (m or {}).get("login") or key} for key, m in sorted(members.items())
                              if not (m or {}).get("teams")]

    def owners():
        live = [m.get("login", "") for m in gh(f"orgs/{org}/members?role=admin&per_page=100", "GET /orgs/{org}/members")]
        listed = [str(x) for x in (((files["owners"] or {}).get("owners") or {}).get("logins") or [])]
        live_lower, listed_lower = {x.lower() for x in live}, {x.lower() for x in listed}
        out = [{"name": x, "note": "an Owner on GitHub, not in {0}", "args": ["owners.yaml"]}
               for x in sorted(live, key=str.lower) if x.lower() not in listed_lower]
        out += [{"name": x, "note": "in {0}, not an Owner on GitHub", "args": ["owners.yaml"]}
                for x in sorted(listed, key=str.lower) if x.lower() not in live_lower]
        return len(live_lower | listed_lower), out

    def self_review():
        words = {str(w).lower() for w in ((files["naming"] or {}).get("naming") or {}).get("production_environments") or []}
        out, info, checked = [], [], 0
        for key in sorted(repo_files):
            repo = repo_files[key] or {}
            if repo.get("archived") is True:
                continue
            envs = repo.get("environments") or {}
            checked += len(envs)
            for env in sorted(envs, key=str.lower):
                if (envs[env] or {}).get("allow_self_review") is True:
                    production = bool(words & {p.lower() for p in re.split(r"[^A-Za-z0-9]+", str(env)) if p})
                    if production:
                        out.append({"name": repo.get("name") or key, "args": [env], "note": "{0}, which looks like production"})
                    else:
                        info.append({"name": repo.get("name") or key, "args": [env], "note": "{0}"})
        return checked, out, info

    def stale():
        before_call(repos_endpoint)
        try:
            run = subprocess.run([os.path.join(ROOT, "scripts", "stale-repos.sh"), "--json", org, str(stale_days),
                                  os.path.join(config, "repos")], capture_output=True, text=True,
                                 timeout=max(1, min(LIMITS["deadline"] - time.monotonic(), 10 * LIMITS["call_timeout"])))
        except subprocess.TimeoutExpired:
            raise out_of_time(repos_endpoint) from None
        if run.returncode != 0:  # it reads the repository list, and says why it could not
            m = re.search(r"HTTP (\d{3})", run.stderr)
            if m and (m.group(1) == "429" or re.search(r"rate limit", run.stderr, re.I)):
                raise rate_limited(repos_endpoint, f"HTTP {m.group(1)}")
            raise ReadError(repos_endpoint, f"HTTP {m.group(1)}" if m else
                            (run.stderr.strip().splitlines() or ["failed"])[-1][:200])
        data = json.loads(run.stdout)
        info = []
        for r in data["stale"]:
            # The owner team from the files, matched whatever the case of the repository's name.
            team = ((repo_files.get(str(r["name"]).lower()) or {}).get("team")) or None
            info.append({"name": r["name"], "note": "last push {0}, owner team {1}" if team else "last push {0}, no file",
                         "args": [str(r.get("pushed_at") or "")[:10]] + ([team] if team else [])})
        return int(data.get("total", 0)), [], info

    org_file = (files["organization"] or {}).get("organization") or {}
    secret_protection_offered = org_file.get("secret_protection") is True
    builders = {
        "unmanaged": unmanaged,
        "owner_team": owner_team if os.path.exists(os.path.join(config, "org", "properties", "owner_team.yaml")) else None,
        "direct_collaborators": direct_collaborators,
        "outside_collaborators": outside_collaborators,
        "team_grants": team_grants,
        "secret_protection": secret_protection,
        "no_team": no_team if org_file.get("membership", "files") == "files" and org_file.get("team_sync") is not True else None,
        "owners": owners,
        "self_review": self_review,
        "stale": stale,
    }
    needs_repos = {"unmanaged", "owner_team", "direct_collaborators", "team_grants", "secret_protection"}
    all_match = {"team_grants", "owners", "secret_protection"}
    clean_text = {"self_review": "None on production.", "stale": "None."}

    sections = []
    for sid, build in builders.items():
        if build is None:
            continue
        title, about = headings(stale_days)[sid]
        out = {"id": sid, "title": title, "about": about, "checked": 0}
        try:
            if sid in needs_repos and repos_error is not None:
                raise repos_error
            checked, findings, *info = build()
            out.update(state="findings" if findings else "clean", checked=checked, findings=findings,
                       clean=clean_text.get(sid, "All match." if sid in all_match else "None."))
            if info and info[0]:
                out["notes"] = info[0]
                if sid == "stale":  # every stale repository is a note: no "None." above them
                    out["clean"] = ""
        except PartlyRead as e:
            out.update(state="unreadable", reason=e.error.reason(f" ({e.failed} of {e.total} reads)"))
        except ReadError as e:
            out.update(state="unreadable", reason=e.reason())
            if sid == "unmanaged" and e is repos_error:  # the base of most sections: the report fails
                out.update(fails=True, why="the repository list could not be read")
        except Exception as e:  # noqa: BLE001 - the report says the check stopped; it never drops the section
            out.update(state="failed", reason={"text": "the check stopped: {0}", "args": [f"{type(e).__name__}: {e}"]})
        sections.append(out)
    return sections


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--org", required=True)
    p.add_argument("--stale-days", type=int, default=180)
    p.add_argument("--config", default=os.path.join(ROOT, "config"))
    p.add_argument("--policy-data", default=os.path.join(ROOT, "policy", "data"))
    p.add_argument("--max-seconds", type=int, default=600)
    p.add_argument("--call-timeout", type=int, default=60)
    a = p.parse_args(argv)
    if a.stale_days < 0:
        p.error("--stale-days must be a whole number of days")
    if a.max_seconds < 1 or a.call_timeout < 1:
        p.error("--max-seconds and --call-timeout must be whole numbers of seconds")
    LIMITS.update(deadline=time.monotonic() + a.max_seconds, call_timeout=a.call_timeout, max_seconds=a.max_seconds)
    files = read_files(a.config, a.policy_data)
    print(json.dumps({"org": a.org, "sections": check(a.org, files, a.stale_days, a.config)}, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
