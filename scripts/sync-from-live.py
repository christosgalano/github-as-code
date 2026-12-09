#!/usr/bin/env python3
"""Upsert config/ from the live organisation, so the files describe what GitHub has. Reads only (GET through `gh api`).

Writes one file per member, team, repository, external collaborator, organisation property and organisation ruleset, and the
organisation settings, and adds the live Owners to policy/data/owners.yaml. Running it twice changes nothing the second time.

Upsert: what GitHub knows is overwritten from GitHub; what only people know is kept from the existing file:
  members      id, role, org_roles, teams from GitHub;                    email, type, company, ends kept
  teams        name, description, notifications, org_roles from GitHub;
               team_sync_groups, idp_group from GitHub for a file that
               names them (reading them needs organisation Members write;
               without it they are kept, and reported as not compared)
  repos        id, visibility, archived, description, access, users       team (the owner), exception, exception_ends, environments,
               (direct grants), properties, actions from GitHub;          dependabot, merge, settings kept
  externals    id from GitHub (a file is created for each outside         company, reason, owner, review_due kept
               collaborator or invitee; with --prune deleted when no
               repository grants them)
Direct user grants (members', outside collaborators', pending invitations) are written in the repository file under `users`,
keyed by the login as GitHub returns it. `archived` is written only when true. An old `expires` becomes `review_due`.
An `id` already in a file is never overwritten: a different live id is reported as an id mismatch, and --check fails.
A file whose content is already right is not touched, so its comments stay. A file that changes is rewritten and keeps only
its leading comments. A repository's `users` is kept as it is when the token cannot read its collaborators.

What the token cannot read is reported and left alone: the organisation's rulesets need `admin:org` (or pass --rulesets with
the JSON of GET /orgs/<org>/rulesets/<id> for each ruleset), the billing email needs an Owner, and a repository's access needs
push on it. A file for something that no longer exists is reported; --prune deletes it (repositories only when the token sees
every repository). Teams whose access comes from an organisation role are listed in config/ignored-teams/ by hand.

Usage: scripts/sync-from-live.py --org <org> [--rulesets FILE] [--cross-cutting-teams SLUG,...] [--prune] [--check]
  --cross-cutting-teams  teams granted on many repositories for a reason of their own (a platform or audit team): a new repository
                         file never names one as its owner team while another team has access
  --check   change nothing; exit 1 if a file would change, is stale or has an id mismatch (drift)
Needs gh (logged in, or GH_TOKEN) and conftest (to read the existing YAML).
"""
import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

# The permission names of the REST API's role_name, mapped to the names the provider and the files use.
ROLE_NAME = {"read": "pull", "triage": "triage", "write": "push", "maintain": "maintain", "admin": "admin"}
RANK = {"pull": 0, "triage": 1, "push": 2, "maintain": 3, "admin": 4}

# The owner team of a new repository file when no team has access yet: a placeholder the checks refuse until a person names one.
OWNER_PLACEHOLDER = "<owner-team-slug>"

KINDS = {
    "members": ("member", ["login", "id", "role", "org_roles", "email", "type", "company", "ends", "teams"]),
    "teams": ("team", ["slug", "name", "description", "notifications", "org_roles"]),
    "repos": ("repo", ["name", "id", "description", "team", "visibility", "archived", "exception", "exception_ends", "access", "users",
                       "properties", "actions", "dependabot", "environments", "merge", "settings"]),
    "externals": ("external", ["login", "id", "company", "reason", "owner", "review_due"]),
    "org/properties": ("org-property", ["type", "required", "default", "allowed_values", "description", "editable_by"]),
    "org/rulesets": ("org-ruleset", ["name", "enforcement", "target", "branches", "branches_exclude", "repositories", "bypass",
                                     "rules"]),
}

PUBLIC_EXCEPTION = "Public on GitHub; the owner team confirms why it must be public."


class Unreadable(Exception):
    pass


# ---------------------------------------------------------------------------------------------------------------- GitHub
def gh(path, paginate=True):
    cmd = ["gh", "api", path] + (["--paginate", "--slurp"] if paginate else [])
    for attempt in (1, 2):
        run = subprocess.run(cmd, capture_output=True, text=True)
        if run.returncode == 0:
            data = json.loads(run.stdout or "null")
            if paginate and isinstance(data, list) and all(isinstance(page, list) for page in data):
                return [item for page in data for item in page]
            if paginate and isinstance(data, list) and len(data) == 1:
                return data[0]
            return data
        err = run.stderr.strip()
        if re.search(r"HTTP 40[134]|admin:org|Must have admin", err):
            raise Unreadable(f"{path}: {err.splitlines()[-1] if err else 'refused'}")
        if attempt == 2:
            sys.exit(f"gh api {path}: {err}")


def try_gh(path, paginate=True):
    try:
        return gh(path, paginate)
    except Unreadable:
        return None


def permission_of(entry):
    """A team or a collaborator from the REST API: its permission as pull, triage, push, maintain or admin, or the name of
    the custom repository role it holds."""
    role = entry.get("role_name") or ""
    if role in ROLE_NAME:
        return ROLE_NAME[role]
    if role:
        return role
    if entry.get("permission") in RANK:
        return entry["permission"]
    perms = entry.get("permissions") or {}
    if isinstance(perms, str):  # a repository invitation
        return ROLE_NAME.get(perms, perms)
    for name in ("admin", "maintain", "push", "triage", "pull"):
        if perms.get(name):
            return name
    return role or "pull"


def read_live(org, rulesets_file):
    live = {"unreadable": [], "notes": []}
    org_info = gh(f"orgs/{org}", paginate=False)
    live["org"] = org_info

    members = gh(f"orgs/{org}/members?per_page=100")
    admins = {m["login"] for m in gh(f"orgs/{org}/members?role=admin&per_page=100")}
    live["members"] = {m["login"]: ("admin" if m["login"] in admins else "member") for m in members}
    # GitHub user ids by lowercase login: members first, then the collaborators and invitees read below.
    live["user_ids"] = {m["login"].lower(): m["id"] for m in members if m.get("id") is not None}
    live["invites_missing"] = set()
    # Someone invited and not yet joined is not in the member list. Their file stays; None when the token cannot list
    # invitations (it needs organisation admin), and then no member file is pruned.
    invites = try_gh(f"orgs/{org}/invitations?per_page=100")
    live["invited"] = None if invites is None else {(i.get("login") or "").lower() for i in invites} - {""}
    if invites is None:
        live["unreadable"].append("organisation invitations (needs organisation admin): no member file is pruned")

    teams = {}
    for t in gh(f"orgs/{org}/teams?per_page=100"):
        if ":" in t["slug"]:  # an enterprise team: the enterprise manages it, and the organisation API cannot read it
            live["notes"].append(f"team {t['slug']}: an enterprise team, managed at the enterprise, not here")
            continue
        if t.get("parent"):
            live["notes"].append(f"team {t['slug']}: has parent {t['parent']['slug']}, which the team file cannot express")
        if t.get("privacy") != "closed":
            live["notes"].append(f"team {t['slug']}: privacy {t.get('privacy')}, the unit sets closed")
        teams[t["slug"]] = t
    live["teams"] = teams

    def team_members(slug):
        out = {}
        for role in ("member", "maintainer"):
            found = try_gh(f"orgs/{org}/teams/{slug}/members?role={role}&per_page=100")
            if found is None:
                return slug, None
            out.update({m["login"]: role for m in found})
        return slug, out

    repos = {r["name"]: r for r in gh(f"orgs/{org}/repos?type=all&per_page=100")}
    live["repos"] = repos
    seen_all = len(repos) >= org_info.get("owned_private_repos", 1 << 30) + org_info.get("public_repos", 0)
    live["all_repos_seen"] = seen_all
    if not seen_all:
        live["notes"].append(f"repositories: the token sees {len(repos)}, the organisation has more; files for the rest are kept")

    def team_repos(slug):
        found = try_gh(f"orgs/{org}/teams/{slug}/repos?per_page=100")
        return slug, None if found is None else {r["name"]: permission_of(r) for r in found}

    def repo_access(name):
        teams_of = try_gh(f"repos/{org}/{name}/teams?per_page=100")
        users = try_gh(f"repos/{org}/{name}/collaborators?affiliation=direct&per_page=100")
        invites = try_gh(f"repos/{org}/{name}/invitations?per_page=100") if users is not None else None
        grants = None
        if users is not None:
            grants = {u["login"]: permission_of(u) for u in users}
            for u in users:
                if u.get("id") is not None:
                    live["user_ids"].setdefault(u["login"].lower(), u["id"])
            if invites is None:
                live["invites_missing"].add(name)
                live["notes"].append(f"repository {name}: pending invitations not readable (needs admin on it)")
            else:
                for inv in invites:
                    if inv.get("invitee"):
                        grants.setdefault(inv["invitee"]["login"], permission_of(inv))
                        if inv["invitee"].get("id") is not None:
                            live["user_ids"].setdefault(inv["invitee"]["login"].lower(), inv["invitee"]["id"])
        teams_map = None if teams_of is None else {t["slug"]: permission_of(t) for t in teams_of}
        return name, {"teams": teams_map, "users": grants}

    def repo_actions(name):
        found = try_gh(f"repos/{org}/{name}/actions/permissions", paginate=False)
        return name, None if found is None else bool(found.get("enabled"))

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        live["team_members"] = dict(pool.map(team_members, sorted(teams)))
        live["access"] = dict(pool.map(repo_access, sorted(repos)))
        by_team = dict(pool.map(team_repos, sorted(teams)))
        live["actions"] = dict(pool.map(repo_actions, sorted(repos)))
    # Listing a repository's teams needs admin on it; the teams' own lists fill the gap, for the teams the token can see.
    for name, access in live["access"].items():
        if access["teams"] is None and all(v is not None for v in by_team.values()):
            access["teams"] = {slug: grants[name] for slug, grants in by_team.items() if name in grants}
    # An outside collaborator's id comes from the grant that was read; a user without one is read by name.
    for login in sorted({lg for a in live["access"].values() for lg in (a["users"] or {})}):
        if login.lower() not in live["user_ids"]:
            found = try_gh(f"users/{login}", paginate=False)
            if found and found.get("id") is not None:
                live["user_ids"][login.lower()] = found["id"]
            else:
                live["unreadable"].append(f"user {login}: id")
    live["unreadable"] += [f"team {s}: members" for s, m in live["team_members"].items() if m is None]
    live["unreadable"] += [f"repository {n}: {', '.join(k for k in ('teams', 'users') if a[k] is None)}"
                           for n, a in live["access"].items() if None in a.values()]

    values = {}
    for entry in gh(f"orgs/{org}/properties/values?per_page=100"):
        values[entry["repository_name"]] = {p["property_name"]: p["value"] for p in entry["properties"] if p["value"] is not None}
    live["property_values"] = values
    live["properties"] = {p["property_name"]: p for p in gh(f"orgs/{org}/properties/schema", paginate=False)}

    # The Actions policy, in the API's own fields. Reading it needs organisation administration.
    policy = try_gh(f"orgs/{org}/actions/permissions", paginate=False)
    if policy is None:
        live["actions_policy"] = None
        live["unreadable"].append("organisation Actions policy (need admin:org)")
    else:
        # The policy is written as one file, so a part that cannot be read makes the whole policy unreadable: writing the parts
        # that were read would drop the allowlist or the workflow defaults from the file.
        live["actions_policy"] = {k: policy.get(k) for k in ("enabled_repositories", "allowed_actions", "sha_pinning_required")}
        sel = {}
        if policy.get("allowed_actions") == "selected":
            sel = try_gh(f"orgs/{org}/actions/permissions/selected-actions", paginate=False)
            if sel is not None:
                live["actions_policy"]["selected_actions"] = {
                    "github_owned_allowed": sel.get("github_owned_allowed"), "verified_allowed": sel.get("verified_allowed"),
                    "patterns_allowed": sorted(sel.get("patterns_allowed") or [], key=str.lower)}
        wf = try_gh(f"orgs/{org}/actions/permissions/workflow", paginate=False)
        if wf is not None:
            live["actions_policy"]["workflow"] = {k: wf.get(k) for k in ("default_workflow_permissions", "can_approve_pull_request_reviews")}
        if sel is None or wf is None:
            live["actions_policy"] = None
            live["unreadable"].append("organisation Actions policy: its allowlist or workflow defaults could not be read")

    # Who holds each organisation role. Listing the roles needs organisation administration (or the App's custom
    # organisation roles permission); without it, the files keep what they say.
    live["org_roles"] = None
    roles = try_gh(f"orgs/{org}/organization-roles", paginate=False)
    if roles is None:
        live["unreadable"].append("organisation roles (need admin:org)")
    else:
        # One holder list that cannot be read makes every holder unknown: read as empty, it would remove the role from every file.
        held = {"teams": {}, "users": {}}
        missing = []
        for role in roles.get("roles", []):
            for kind, field in (("teams", "slug"), ("users", "login")):
                holders = try_gh(f"orgs/{org}/organization-roles/{role['id']}/{kind}?per_page=100")
                if holders is None:
                    missing.append(f"{role['name']} {kind}")
                    continue
                for holder in holders:
                    held[kind].setdefault(holder[field].lower(), []).append(role["name"])
        if missing:
            live["unreadable"].append(f"organisation role holders ({', '.join(missing)}); the files keep their roles")
        else:
            live["org_roles"] = held

    if rulesets_file:
        with open(rulesets_file) as f:
            live["rulesets"] = json.load(f)
    else:
        try:
            summary = gh(f"orgs/{org}/rulesets?per_page=100")
            live["rulesets"] = [gh(f"orgs/{org}/rulesets/{r['id']}", paginate=False) for r in summary]
        except Unreadable:
            live["rulesets"] = None
            live["unreadable"].append("organisation rulesets (need admin:org; or pass --rulesets)")
    if live["rulesets"] is not None:
        live["team_ids"] = {t["id"]: t["slug"] for t in teams.values()}
        live["repo_ids"] = {r["id"]: r["name"] for r in repos.values()}
    return live


def read_groups(org, existing):
    """The identity provider groups GitHub links each team to, for the team files that name some: {slug: (field, value)}, where
    value is the file's form of the live link (team_sync_groups as [{id, name, description}], idp_group as the group's name;
    None for no link), or the field with Unreadable when the token may not read it (it needs organisation Members write)."""
    out = {}
    for key, (_, team) in existing["teams"].items():
        slug = team.get("slug") or key
        if team.get("team_sync_groups"):
            try:
                found = gh(f"orgs/{org}/teams/{slug}/team-sync/group-mappings", paginate=False) or {}
            except Unreadable:
                out[key] = ("team_sync_groups", Unreadable)
                continue
            groups = [{"id": str(g.get("group_id")), "name": g.get("group_name"), "description": g.get("group_description") or ""}
                      for g in found.get("groups") or []]
            out[key] = ("team_sync_groups", groups or None)
        elif team.get("idp_group"):
            try:
                found = gh(f"orgs/{org}/teams/{slug}/external-groups", paginate=False) or {}
            except Unreadable:
                out[key] = ("idp_group", Unreadable)
                continue
            groups = found.get("groups") or []
            out[key] = ("idp_group", groups[0].get("group_name") if groups else None)
    return out


# ------------------------------------------------------------------------------------------------------------- the files
def read_existing(config):
    """Every config file as {kind: {key: (path, contents)}}, read with conftest so YAML is parsed the way the policy sees it."""
    paths = []
    for kind in list(KINDS) + ["ignored-teams"]:
        d = os.path.join(config, kind)
        if os.path.isdir(d):
            paths += [os.path.join(d, f) for f in sorted(os.listdir(d)) if f.endswith(".yaml")]
    settings = os.path.join(config, "org", "settings.yaml")
    actions = os.path.join(config, "org", "actions.yaml")
    paths += [p for p in (settings, actions) if os.path.exists(p)]
    found = {kind: {} for kind in list(KINDS) + ["ignored-teams", "settings", "actions"]}
    if not paths:
        return found
    run = subprocess.run(["conftest", "parse", "--combine"] + paths, capture_output=True, text=True)
    if run.returncode != 0:
        sys.exit(f"conftest parse: {run.stderr.strip()}")
    for entry in json.loads(run.stdout):
        path = entry["path"]
        kind = {settings: "settings", actions: "actions"}.get(path) or os.path.relpath(os.path.dirname(path), config)
        found[kind][os.path.basename(path)[:-5]] = (path, entry["contents"] or {})
    return found


def find(existing, key):
    """The existing entry for a key, ignoring case (GitHub does)."""
    for name, entry in existing.items():
        if name.lower() == key.lower():
            return name, entry[1]
    return key, None


DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
NUMBER = re.compile(r"^[-+]?(\d[\d_]*(\.\d*)?|\.\d+)([eE][-+]?\d+)?$|^0[xo]")
PLAIN = re.compile(r"^[A-Za-z0-9_./~(+-][A-Za-z0-9 _./@~+:()'-]*$")
RESERVED = {"true", "false", "null", "yes", "no", "on", "off", "y", "n", "~", ""}


def scalar(value):
    if value is True or value is False:
        return "true" if value else "false"
    if value is None:
        return "null"
    if isinstance(value, (int, float)):
        return str(value)
    s = str(value)
    if DATE.match(s):
        return s
    if (PLAIN.match(s) and s.lower() not in RESERVED and not NUMBER.match(s) and ": " not in s and " #" not in s
            and not s.endswith((":", " ")) and not s.startswith("- ")):
        return s
    return json.dumps(s, ensure_ascii=False)


def quoted_lines(key, s, indent):
    """A long string with spacing a folded block would lose: double-quoted, broken with escaped line breaks (a trailing
    backslash), which add nothing to the value. A line never starts with a space, which the break would drop."""
    pad = " " * indent
    body = json.dumps(s, ensure_ascii=False)[1:-1]
    parts, cur = [], ""
    for i, ch in enumerate(body):
        cur += ch
        nxt = body[i + 1] if i + 1 < len(body) else ""
        if len(cur) >= 100 and ch == " " and nxt not in ("", " ") and not cur.endswith("\\ "):
            parts.append(cur)
            cur = ""
    parts.append(cur)
    if len(parts) == 1:
        return None
    out = [f'{pad}{scalar(key)}: "{parts[0]}\\']
    out += [f"{pad}  {x}\\" for x in parts[1:-1]]
    out.append(f'{pad}  {parts[-1]}"')
    return out


def folded(key, s, indent):
    """A long string as a folded block (>-), which reads back as the same string, so lines stay within yamllint's limit."""
    pad = " " * indent
    if len(pad) + len(str(key)) + len(scalar(s)) + 2 <= 120:
        return None
    if re.search(r"\s\s|[\t\n]|^\s|\s$", s):
        return quoted_lines(key, s, indent)
    lines, line = [], ""
    for word in s.split(" "):
        if line and len(pad) + 2 + len(line) + 1 + len(word) > 120:
            lines.append(line)
            line = word
        else:
            line = f"{line} {word}" if line else word
    lines.append(line)
    return [f"{pad}{scalar(key)}: >-"] + [f"{pad}  {x}" for x in lines]


def emit(value, indent=0):
    pad = " " * indent
    lines = []
    for key, v in value.items():
        if isinstance(v, str) and folded(key, v, indent):
            lines += folded(key, v, indent)
            continue
        if isinstance(v, dict) and v:
            lines.append(f"{pad}{scalar(key)}:")
            lines += emit(v, indent + 2)
        elif isinstance(v, list) and v:
            lines.append(f"{pad}{scalar(key)}:")
            for item in v:
                if isinstance(item, dict):
                    inner = emit(item, indent + 4)
                    lines.append(f"{pad}  - {inner[0].lstrip()}")
                    lines += inner[1:]
                else:
                    lines.append(f"{pad}  - {scalar(item)}")
        elif isinstance(v, dict):
            lines.append(f"{pad}{scalar(key)}: {{}}")
        elif isinstance(v, list):
            lines.append(f"{pad}{scalar(key)}: []")
        else:
            lines.append(f"{pad}{scalar(key)}: {scalar(v)}")
    return lines


def canon(value):
    """Equal when the YAML means the same: dates as YYYY-MM-DD, maps without empty values."""
    if isinstance(value, dict):
        return {k: canon(v) for k, v in value.items() if v not in (None, {}, [])}
    if isinstance(value, list):
        return [canon(v) for v in value]
    if isinstance(value, str) and re.match(r"^\d{4}-\d{2}-\d{2}T00:00:00Z$", value):
        return value[:10]
    return value


def ordered(kind, content):
    order = KINDS[kind][1] if kind in KINDS else list(content)
    out = {k: content[k] for k in order if content.get(k) not in (None, {}, [], "")}
    out.update({k: v for k, v in content.items() if k not in out and v not in (None, {}, [], "")})
    return out


def sorted_map(m):
    return {k: m[k] for k in sorted(m, key=str.lower)}


class Writer:
    def __init__(self, config, check):
        self.config, self.check = config, check
        self.created, self.updated, self.unchanged, self.deleted = [], [], [], []

    def put(self, kind, key, content, before, compare=canon):
        rel = os.path.join("org", f"{kind}.yaml") if kind in ("settings", "actions") else os.path.join(kind, f"{key}.yaml")
        path = os.path.join(self.config, rel)
        content = ordered(kind, content)
        if before is not None and compare(before) == compare(content):
            self.unchanged.append(rel)
            return
        (self.updated if before is not None else self.created).append(rel)
        if self.check:
            return
        header = []
        if os.path.exists(path):
            with open(path) as f:
                for line in f:
                    if not line.startswith("#"):
                        break
                    header.append(line.rstrip("\n"))
        if not header:
            schema = {"settings": "org-settings", "actions": "org-actions"}.get(kind) or KINDS[kind][0]
            depth = rel.count("/")
            header = [f"# yaml-language-server: $schema={'../' * depth}../schemas/{schema}.schema.json"]
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write("\n".join(header + emit(content)) + "\n")

    def delete(self, kind, key):
        rel = os.path.join(kind, f"{key}.yaml")
        self.deleted.append(rel)
        if not self.check:
            os.remove(os.path.join(self.config, rel))


# --------------------------------------------------------------------------------------------------------------- mapping
def owner_team(access, cross_cutting=frozenset()):
    """The owner of a new repository file: the team with the highest permission, other than a cross-cutting team (one granted on
    many repositories for a reason of its own, named by --cross-cutting-teams). A person can change it afterwards and it is kept."""
    candidates = {t: p for t, p in access.items() if t not in cross_cutting}
    pool = candidates or access
    if not pool:
        return OWNER_PLACEHOLDER
    best = max(RANK[p] for p in pool.values())
    return sorted(t for t, p in pool.items() if RANK[p] == best)[0]


def property_value(live, name, value):
    if live.get(name, {}).get("value_type") == "true_false":
        return value == "true"
    return value


def map_ruleset(r, live):
    """A ruleset from the REST API in the shape of config/org/rulesets/<name>.yaml, or (None, reason)."""
    out = {"name": r["name"], "enforcement": r["enforcement"], "target": r.get("target", "branch")}
    cond = r.get("conditions") or {}
    ref = cond.get("ref_name") or {}
    if ref.get("include"):
        out["branches"] = ref["include"]
    if ref.get("exclude"):
        out["branches_exclude"] = ref["exclude"]
    names, prop = cond.get("repository_name"), cond.get("repository_property")
    if names:
        repos = {"all": True} if names.get("include") == ["~ALL"] else {"names": names["include"]}
        if names.get("exclude"):
            repos["exclude"] = names["exclude"]
        if names.get("protected"):
            repos["protected"] = True
        out["repositories"] = repos
    elif prop and len(prop.get("include", [])) == 1 and not prop.get("exclude"):
        p = prop["include"][0]
        out["repositories"] = {"property": {"name": p["name"], "values": p["property_values"]}}
    else:
        return None, "its repositories are chosen in a way the file cannot express (repository ids or several properties)"

    bypass = []
    for b in r.get("bypass_actors") or []:
        if b["actor_type"] == "Team" and b.get("actor_id") in live["team_ids"]:
            bypass.append({"team": live["team_ids"][b["actor_id"]], "bypass_mode": b["bypass_mode"]})
        elif b.get("actor_id") is None:
            bypass.append({"actor_type": b["actor_type"], "bypass_mode": b["bypass_mode"]})
        else:
            bypass.append({"actor_type": b["actor_type"], "actor_id": b["actor_id"], "bypass_mode": b["bypass_mode"]})
    if bypass:
        out["bypass"] = bypass

    rules = {}
    for rule in r.get("rules") or []:
        kind, p = rule["type"], rule.get("parameters") or {}
        if kind in ("creation", "update", "deletion", "non_fast_forward", "required_signatures", "required_linear_history"):
            rules[kind] = True
        elif kind == "pull_request":
            rules["pull_request"] = {
                "approvals": p.get("required_approving_review_count", 0),
                "dismiss_stale_reviews": p.get("dismiss_stale_reviews_on_push", False),
                "code_owner_review": p.get("require_code_owner_review", False),
                "last_push_approval": p.get("require_last_push_approval", False),
                "thread_resolution": p.get("required_review_thread_resolution", False),
            }
            if p.get("require_extra_approval_for_unattributed_changes"):
                live["notes"].append(f"ruleset {r['name']}: require_extra_approval_for_unattributed_changes is on; the provider "
                                     "cannot express it, so it is set in GitHub's pages")
            if p.get("required_reviewers"):
                return None, "pull_request has required_reviewers, which the file cannot express"
            if p.get("allowed_merge_methods") and set(p["allowed_merge_methods"]) != {"merge", "squash", "rebase"}:
                rules["pull_request"]["merge_methods"] = p["allowed_merge_methods"]
        elif kind in ("workflows", "required_workflows"):
            workflows = []
            for w in p.get("workflows", []):
                if w.get("repository_id") not in live["repo_ids"]:
                    return None, f"a required workflow is in repository id {w.get('repository_id')}, which the token cannot see"
                entry = {"repository": live["repo_ids"][w["repository_id"]], "path": w["path"]}
                if w.get("ref", "refs/heads/main") != "refs/heads/main":
                    entry["ref"] = w["ref"]
                workflows.append(entry)
            rules["required_workflows"] = workflows
            if not p.get("do_not_enforce_on_create", True):
                rules["required_workflows_do_not_enforce_on_create"] = False
        elif kind == "required_status_checks":
            checks = []
            for c in p.get("required_status_checks", []):
                check = {"context": c["context"]}
                if c.get("integration_id") is not None:
                    check["integration_id"] = c["integration_id"]
                checks.append(check)
            rules["required_status_checks"] = {
                "checks": checks,
                "strict": p.get("strict_required_status_checks_policy", False),
                "do_not_enforce_on_create": p.get("do_not_enforce_on_create", False),
            }
        elif kind == "file_path_restriction":
            if p.get("ignored_file_paths"):
                return None, "file_path_restriction has ignored_file_paths, which the provider cannot express"
            rules["file_path_restriction"] = p.get("restricted_file_paths", [])
        else:
            return None, f"rule {kind} is not in the ruleset file yet"
    out["rules"] = rules
    return out, None


RULESET_DEFAULTS = {"target": "branch", "branches": ["~DEFAULT_BRANCH"]}
PULL_REQUEST_DEFAULTS = {"approvals": 1, "dismiss_stale_reviews": True, "code_owner_review": False,
                         "last_push_approval": False, "thread_resolution": False,
                         "merge_methods": ["merge", "squash", "rebase"]}


def canon_ruleset(r):
    """Fill in what the org unit defaults, so a hand-written file that relies on a default compares equal."""
    r = json.loads(json.dumps(r))
    for k, v in RULESET_DEFAULTS.items():
        r.setdefault(k, v)
    if r.get("target") == "push":
        r.pop("branches", None)
    rules = r.get("rules", {})
    for k in [k for k, v in rules.items() if v is False]:
        del rules[k]
    if "pull_request" in rules:
        pr = {**PULL_REQUEST_DEFAULTS, **rules["pull_request"]}
        pr["merge_methods"] = sorted(pr["merge_methods"])
        rules["pull_request"] = pr
    if rules.get("required_workflows_do_not_enforce_on_create") is True:
        del rules["required_workflows_do_not_enforce_on_create"]
    for w in rules.get("required_workflows", []):
        w.setdefault("ref", "refs/heads/main")
    for b in r.get("bypass", []):
        b.setdefault("bypass_mode", "pull_request")
    for field in ("branches", "branches_exclude"):
        if field in r:
            r[field] = sorted(r[field])
    repos = r.get("repositories", {})
    for field in ("names", "exclude"):
        if field in repos:
            repos[field] = sorted(repos[field])
    return canon(r)


def slugify(name):
    return re.sub(r"-+", "-", re.sub(r"[^a-z0-9]+", "-", name.lower())).strip("-")


SETTINGS_FIELDS = [
    "billing_email", "name", "company", "email", "blog", "location", "twitter_username", "description",
    "default_repository_permission", "members_can_create_repositories", "members_can_create_public_repositories",
    "members_can_create_private_repositories", "members_can_create_internal_repositories", "members_can_create_pages",
    "members_can_create_public_pages", "members_can_create_private_pages", "members_can_fork_private_repositories",
    "web_commit_signoff_required", "has_organization_projects", "has_repository_projects",
    "advanced_security_enabled_for_new_repositories", "dependabot_alerts_enabled_for_new_repositories",
    "dependabot_security_updates_enabled_for_new_repositories", "dependency_graph_enabled_for_new_repositories",
    "secret_scanning_enabled_for_new_repositories", "secret_scanning_push_protection_enabled_for_new_repositories",
]
# Organisation settings the provider cannot set; reported so they are not mistaken for managed.
SETTINGS_NOT_EXPRESSIBLE = [
    "members_can_change_repo_visibility", "members_can_invite_outside_collaborators", "members_can_delete_repositories",
    "members_can_delete_issues", "members_can_create_teams", "deploy_keys_enabled_for_repositories",
    "two_factor_requirement_enabled",
]


def sync(live, existing, writer, prune, cross_cutting=frozenset()):
    report = {"stale": [], "id_mismatch": [], "not_expressible": live["notes"], "unreadable": live["unreadable"]}
    readable_teams = {s for s, m in live["team_members"].items() if m is not None}
    ignored = {k.lower() for k in existing["ignored-teams"]}
    members_lower = {m.lower() for m in live["members"]}

    # who is in which team, who has a direct grant on which repository, and each grantee's login as GitHub returns it
    # A team whose file names team_sync_groups is filled by GitHub from those groups, so no member file names it.
    synced = {k.lower() for k, (_, t) in existing["teams"].items() if t.get("team_sync_groups")}
    teams_of, direct, canonical = {}, {}, {}
    for slug, people in live["team_members"].items():
        if slug.lower() in synced:
            continue
        for login, role in (people or {}).items():
            teams_of.setdefault(login.lower(), {})[slug] = role
    for name, access in live["access"].items():
        for login, permission in (access["users"] or {}).items():
            direct.setdefault(login.lower(), {})[name] = permission
            canonical.setdefault(login.lower(), login)

    def kept(before, field, readable):
        """Entries of a map field for things this run could not read: left as they were."""
        return {k: v for k, v in ((before or {}).get(field) or {}).items() if k not in readable}

    def bind_id(content, before, live_id, rel):
        """Writes the live id. An id the file already has is never overwritten: a different one is reported."""
        old = (before or {}).get("id")
        if live_id is None:
            return
        if old is not None and old != live_id:
            report["id_mismatch"].append(f"{rel}: the file has id {old}, GitHub has {live_id}; not overwritten")
            return
        content["id"] = live_id

    # members
    for login, role in live["members"].items():
        key, before = find(existing["members"], login)
        content = dict(before or {})
        content.update({"login": key, "role": role})
        bind_id(content, before, live["user_ids"].get(login.lower()), f"members/{key}.yaml")
        content.pop("repos", None)  # direct grants live in the repository files
        content["teams"] = sorted_map({**kept(before, "teams", readable_teams), **teams_of.get(login.lower(), {})})
        if live["org_roles"] is not None:
            content["org_roles"] = sorted(live["org_roles"]["users"].get(login.lower(), [])) or None
        writer.put("members", key, content, before)
    for key in existing["members"]:
        if key.lower() not in members_lower:
            if live["invited"] is not None and key.lower() in live["invited"]:
                continue
            report["stale"].append(f"members/{key}.yaml: not a member of the organisation")
            if prune and live["invited"] is not None:
                writer.delete("members", key)

    # teams
    for slug, t in live["teams"].items():
        key, before = find(existing["teams"], slug)
        if before is None and live["team_members"].get(slug) == {}:
            report["not_expressible"].append(f"team {slug}: no members, and the provider cannot manage an empty team; no file written")
            continue
        content = dict(before or {})
        content.update({"slug": key, "name": t["name"], "description": t.get("description") or None})
        content["notifications"] = "notifications_disabled" if t.get("notification_setting") == "notifications_disabled" else None
        if live["org_roles"] is not None:
            content["org_roles"] = sorted(live["org_roles"]["teams"].get(slug.lower(), [])) or None
        # The team's link to identity provider groups, which a change in GitHub (the way groups change) can leave unrecorded.
        field, groups = live.get("groups", {}).get(key, (None, None))
        if groups is Unreadable:
            report["unreadable"].append(f"team {slug}: its {field} (needs organisation Members write), not compared with the file")
        elif field == "team_sync_groups" and groups and sorted(map(canon, groups), key=json.dumps) == \
                sorted(map(canon, content.get(field) or []), key=json.dumps):
            pass  # the same groups, in the file's order
        elif field:
            content[field] = groups
        writer.put("teams", key, content, before)
    for key in existing["teams"]:
        if key.lower() not in {s.lower() for s in live["teams"]}:
            report["stale"].append(f"teams/{key}.yaml: no such team")
            if prune:
                writer.delete("teams", key)

    # repositories
    for name, r in live["repos"].items():
        key, before = find(existing["repos"], name)
        access = live["access"][name]
        if before is None and None in access.values():
            report["unreadable"].append(f"repository {name}: no file written, because the repos root would remove what it cannot see")
            continue
        content = dict(before or {})
        content.update({"name": key, "visibility": r["visibility"], "description": r.get("description") or None})
        bind_id(content, before, r.get("id"), f"repos/{key}.yaml")
        content["archived"] = True if r.get("archived") else None
        if access["teams"] is not None:
            content["access"] = sorted_map({t: p for t, p in access["teams"].items() if t.lower() not in ignored})
        if access["users"] is not None:
            users = dict(access["users"])
            # Without the invitation list a pending invitee looks like nobody: keep the file's other users rather than drop them.
            if name in live["invites_missing"]:
                live_lower = {u.lower() for u in users}
                users.update({u: p for u, p in ((before or {}).get("users") or {}).items() if u.lower() not in live_lower})
            content["users"] = sorted_map(users)
        content["team"] = (before or {}).get("team") or owner_team(content.get("access") or {}, cross_cutting)
        if r["visibility"] == "public" and not content.get("exception"):
            content["exception"] = PUBLIC_EXCEPTION
        props = {k: v for k, v in ((before or {}).get("properties") or {}).items() if k not in live["properties"]}
        props.update({k: property_value(live["properties"], k, v) for k, v in live["property_values"].get(name, {}).items()})
        content["properties"] = sorted_map(props)
        # Reading it needs admin on the repository; without it, the file keeps what it says.
        if live["actions"].get(name) is not None:
            content["actions"] = True if live["actions"][name] else None
        writer.put("repos", key, content, before)
    for key in existing["repos"]:
        if key.lower() not in {n.lower() for n in live["repos"]}:
            if live["all_repos_seen"]:
                report["stale"].append(f"repos/{key}.yaml: no such repository")
                if prune:
                    writer.delete("repos", key)
            else:
                report["unreadable"].append(f"repository {key}: not visible to the token, file kept")

    # external collaborators: a direct grant held by someone who is not a member
    for login in direct:
        if login in members_lower:
            continue
        key, before = find(existing["externals"], canonical[login])
        content = dict(before or {})
        content["login"] = key
        bind_id(content, before, live["user_ids"].get(login), f"externals/{key}.yaml")
        content.pop("repos", None)  # grants live in the repository files
        expires = content.pop("expires", None)
        if expires and not content.get("review_due"):
            content["review_due"] = canon(expires)
        writer.put("externals", key, content, before)
    # A grant on a repository the token could not read, or an invitation it could not list, may still exist.
    grants_seen = (live["all_repos_seen"] and not live["invites_missing"]
                   and all(a["users"] is not None for a in live["access"].values()))
    for key in existing["externals"]:
        if key.lower() not in direct and grants_seen:
            report["stale"].append(f"externals/{key}.yaml: no grant left")
            if prune:
                writer.delete("externals", key)

    # organisation properties
    for name, p in live["properties"].items():
        key, before = find(existing["org/properties"], name)
        content = {
            "type": p["value_type"], "required": p.get("required", False), "default": p.get("default_value"),
            "allowed_values": p.get("allowed_values"), "description": p.get("description"),
            "editable_by": p.get("values_editable_by") or "org_actors",
        }
        if not content["required"]:
            content["required"] = None
        writer.put("org/properties", key, content, before)
    for key in existing["org/properties"]:
        if key not in live["properties"]:
            report["stale"].append(f"org/properties/{key}.yaml: no such organisation property")
            if prune:
                writer.delete("org/properties", key)

    # organisation rulesets
    if live["rulesets"] is not None:
        by_name = {c.get("name"): k for k, (_, c) in existing["org/rulesets"].items()}
        live_names = set()
        for r in live["rulesets"]:
            live_names.add(r["name"])
            content, why = map_ruleset(r, live)
            if content is None:
                report["not_expressible"].append(f"ruleset {r['name']}: {why}; no file written")
                continue
            key = by_name.get(r["name"]) or slugify(r["name"])
            before = existing["org/rulesets"].get(key, (None, None))[1]
            writer.put("org/rulesets", key, content, before, compare=canon_ruleset)
        for key, (_, c) in existing["org/rulesets"].items():
            if c.get("name") not in live_names:
                report["stale"].append(f"org/rulesets/{key}.yaml: no such ruleset")
                if prune:
                    writer.delete("org/rulesets", key)

    # the Actions policy: written only when GitHub restricts actions to a selected list; when live allows any action, writing
    # that would replace the agreed allowlist in the file.
    before = existing["actions"].get("actions", (None, None))[1]
    policy = live.get("actions_policy")
    if policy and policy.get("allowed_actions") == "selected":
        writer.put("actions", "actions", policy, before)
    elif policy and before:
        report["not_expressible"].append(f"org/actions.yaml: GitHub allows {policy.get('allowed_actions')} actions; the file holds the agreed allowlist and is kept")

    # organisation settings
    org = live["org"]
    before = existing["settings"].get("settings", (None, None))[1]
    settings = {f: org.get(f) for f in SETTINGS_FIELDS if org.get(f) not in (None, "")}
    if "billing_email" not in settings and (before or {}).get("billing_email"):
        settings["billing_email"] = before["billing_email"]
    if "billing_email" in settings:
        writer.put("settings", "settings", {f: settings[f] for f in SETTINGS_FIELDS if f in settings}, before)
    else:
        report["unreadable"].append("organisation settings: the billing email needs an Owner; org/settings.yaml not written")
    for f in SETTINGS_NOT_EXPRESSIBLE:
        if org.get(f) is not None:
            report["not_expressible"].append(f"organisation setting {f} = {json.dumps(org[f])}: the provider cannot set it")
    return report


def sync_owners(path, admins, writer, prune):
    """Adds the live Owners to policy/data/owners.yaml (and with --prune removes the others), keeping its comments."""
    with open(path) as f:
        text = f.read()
    header = [line for line in text.splitlines() if line.startswith("#")]
    current = re.findall(r"^\s+-\s+\"?([^\"\s]+)\"?\s*$", text, re.M)
    keep = [c for c in current if not prune or c.lower() in {a.lower() for a in admins}]
    logins = sorted(set(keep) | {a for a in admins if a.lower() not in {c.lower() for c in current}}, key=str.lower)
    rel = os.path.relpath(path, ROOT)
    if sorted(current, key=str.lower) == logins:
        writer.unchanged.append(rel)
        return
    writer.updated.append(rel)
    if not writer.check:
        body = "\n".join(header + ["owners:", "  logins:" + ("" if logins else " []")] + [f"    - {scalar(x)}" for x in logins])
        with open(path, "w") as f:
            f.write(body + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--org", required=True, help="the GitHub organisation to read")
    parser.add_argument("--config", default=os.path.join(ROOT, "config"))
    parser.add_argument("--owners", default=os.path.join(ROOT, "policy", "data", "owners.yaml"))
    parser.add_argument("--rulesets", help="JSON list of rulesets (GET /orgs/<org>/rulesets/<id> each), when the token lacks admin:org")
    parser.add_argument("--cross-cutting-teams", default="", help="comma-separated team slugs never picked as the owner of a new repository file")
    parser.add_argument("--prune", action="store_true", help="delete files for things that no longer exist")
    parser.add_argument("--check", action="store_true", help="change nothing; exit 1 if a file would change or is stale")
    args = parser.parse_args()

    live = read_live(args.org, args.rulesets)
    existing = read_existing(args.config)
    live["groups"] = read_groups(args.org, existing)
    writer = Writer(args.config, args.check)
    cross_cutting = frozenset(t for t in args.cross_cutting_teams.split(",") if t)
    report = sync(live, existing, writer, args.prune, cross_cutting)
    sync_owners(args.owners, [m for m, role in live["members"].items() if role == "admin"], writer, args.prune)

    verb = "would " if args.check else ""
    for label, items in (("created", writer.created), ("updated", writer.updated), ("deleted", writer.deleted)):
        for item in items:
            print(f"{verb}{label[:-1] if args.check else label}: {item}")
    for label in ("stale", "id_mismatch", "unreadable", "not_expressible"):
        for item in report[label]:
            print(f"{label.replace('_', ' ')}: {item}", file=sys.stderr)
    counts = [(len(writer.created), "create"), (len(writer.updated), "update"), (len(writer.deleted), "delete")]
    done = ", ".join(f"would {v} {n}" if args.check else f"{n} {v}d" for n, v in counts)
    print(f"{done}, {len(writer.unchanged)} unchanged", file=sys.stderr)
    if args.check and (writer.created or writer.updated or writer.deleted or report["stale"] or report["id_mismatch"]):
        sys.exit(1)


if __name__ == "__main__":
    main()
