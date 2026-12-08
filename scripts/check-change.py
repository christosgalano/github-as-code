#!/usr/bin/env python3
"""Change checks: what a pull request does to config/, judged by comparing the base branch's files with the head's.

The policy (policy/) judges one state of config/. These checks judge a step between two states, which only a pull request has:

  archive-only          a repository file that becomes archived changes nothing else in the same pull request
  archived-is-frozen    a repository file archived on base changes only by dropping `archived` (an Owner unarchives it in GitHub first),
                        and, in that same pull request, the owner team's grant
  staged-team-removal   a team file deleted in head is not, on base, a repository's owner team or an environment reviewer
  definition-before-use a property or repository role file added in head is not yet used by a repository file in head
  reviewer-team-before-use  a team file added in head is not yet an environment reviewer in a repository file in head (the
                        repos plan looks each reviewer team up in GitHub, and identity creates the team only after the merge)
  internal-needs-an-exception  a repository file added as internal, or changed to internal, has an `exception` that says why
  group-change-alone    a team file that changes or removes the identity provider groups it had (team_sync_groups, idp_group)
                        changes nothing else, and no other file changes with it (members, externals and org/ included): the link
                        is changed in GitHub first, and the pull request only records it (the identity plan gate refuses a plan
                        that would change, replace or remove a link). A team whose groups are removed goes back to the member
                        files: member files that change only by naming it under `teams:` are part of the record
  debt-only-shrinks    policy/data/ignores.yaml and legacy.yaml lose entries and never gain one (needs the two policy data directories)

Usage: scripts/check-change.py <base-config-dir> <head-config-dir> [--base-policy-data <dir> --head-policy-data <dir>]
The first two are directories shaped like config/ (repos/, teams/, members/, externals/, org/properties/, org/repository-roles/,
org/settings.yaml, org/organization.yaml; a missing one is empty).
The two policy data directories are shaped like policy/data/ (ignores.yaml, legacy.yaml; a missing file is empty); give both or
neither, and debt-only-shrinks runs only when both are given.
Prints one line per finding on stdout. Exits 0 with none, 1 with findings, 2 when it cannot read its input.
Needs conftest, which reads the YAML as the policy sees it (as scripts/sync-from-live.py does).
"""
import argparse
import json
import os
import subprocess
import sys

KINDS = {
    "repos": "repos",
    "teams": "teams",
    "members": "members",
    "externals": "externals",
    "properties": os.path.join("org", "properties"),
    "roles": os.path.join("org", "repository-roles"),
}


def die(message):
    print(f"check-change: {message}", file=sys.stderr)
    sys.exit(2)


def parse(paths, where):
    """[{path, contents}] for YAML files, read with conftest."""
    try:
        run = subprocess.run(["conftest", "parse", "--combine"] + paths, capture_output=True, text=True)
    except FileNotFoundError:
        die("conftest is not installed")
    if run.returncode != 0:
        die(f"conftest parse failed in {where}: {run.stderr.strip() or run.stdout.strip()}")
    return json.loads(run.stdout)


def load(config):
    """{kind: {name: contents}} for the files under a config directory, read with conftest."""
    if not os.path.isdir(config):
        die(f"{config} is not a directory")
    paths, found = [], {kind: {} for kind in KINDS}
    singles = {"settings": os.path.join(config, "org", "settings.yaml"),
               "organization": os.path.join(config, "org", "organization.yaml")}
    found.update({kind: {} for kind in singles})
    for kind, sub in KINDS.items():
        d = os.path.join(config, sub)
        if os.path.isdir(d):
            paths += [os.path.join(d, f) for f in sorted(os.listdir(d)) if f.endswith(".yaml")]
    paths += [path for path in singles.values() if os.path.isfile(path)]
    if not paths:
        return found
    by_dir = {os.path.join(config, sub): kind for kind, sub in KINDS.items()}
    by_path = {os.path.normpath(path): kind for kind, path in singles.items()}
    for entry in parse(paths, config):
        if os.path.normpath(entry["path"]) in by_path:
            found[by_path[os.path.normpath(entry["path"])]] = entry["contents"] or {}
            continue
        kind = by_dir[os.path.dirname(entry["path"])]
        found[kind][os.path.basename(entry["path"])[:-5]] = entry["contents"] or {}
    return found


def load_debt(data):
    """The known debt in a policy data directory: {("ignore", rule, subject), ("legacy", kind, name)} as a set of tuples."""
    if not os.path.isdir(data):
        die(f"{data} is not a directory")
    paths = [os.path.join(data, f) for f in ("ignores.yaml", "legacy.yaml") if os.path.isfile(os.path.join(data, f))]
    debt = set()
    for entry in parse(paths, data) if paths else []:
        contents = entry["contents"] or {}
        if os.path.basename(entry["path"]) == "ignores.yaml":
            for item in ((contents.get("ignores") or {}).get("access") or []):
                debt.add(("ignore", str(item.get("rule")), str(item.get("subject"))))
        else:
            for kind, names in (contents.get("legacy") or {}).items():
                debt.update(("legacy", kind, str(name)) for name in names or [])
    return debt


def without_archived(repo):
    return {k: v for k, v in repo.items() if k != "archived"}


def differing(a, b):
    """The top-level keys on which two files differ, sorted."""
    return sorted(k for k in set(a) | set(b) if a.get(k) != b.get(k))


def owner_grant_only(old, new):
    """Whether two files' grants differ only in the owner team's permission."""
    owner = new.get("team")
    before, after = dict(old.get("access") or {}), dict(new.get("access") or {})
    if owner is None or owner != old.get("team"):
        return False
    before.pop(owner, None)
    after.pop(owner, None)
    return before == after


def blank(value):
    return not isinstance(value, str) or not value.strip()


def check(base, head, base_debt=None, head_debt=None):
    findings = []  # (check, message)

    for name in sorted(head["repos"]):
        new, old = head["repos"][name], base["repos"].get(name)
        if old is None:
            continue
        was, is_now = bool(old.get("archived")), bool(new.get("archived"))
        others = differing(without_archived(old), without_archived(new))
        if is_now and not was and others:
            findings.append((
                "archive-only",
                f"repos/{name}.yaml is archived and also changes {', '.join(others)}. Archive it in a pull request that "
                "changes nothing else, and make the other changes in their own pull request.",
            ))
        # Unarchiving may also raise the owner team's grant, which an archived repository could keep below push but an active one
        # cannot (repository-owner-team-can-write).
        if was and not is_now and others == ["access"] and owner_grant_only(old, new):
            others = []
        if was and others:
            state = "still archived" if is_now else "unarchived"
            findings.append((
                "archived-is-frozen",
                f"repos/{name}.yaml is archived on the base branch and, {state}, changes {', '.join(others)}. "
                "Have an Owner unarchive it in GitHub, remove `archived` in a pull request that changes nothing else, "
                "then make the change in a later one.",
            ))

    for team in sorted(set(base["teams"]) - set(head["teams"])):
        uses = []
        for repo in sorted(base["repos"]):
            contents = base["repos"][repo]
            if contents.get("team") == team:
                uses.append(f"the owner team of {repo}")
            for env, spec in sorted((contents.get("environments") or {}).items()):
                if team in ((spec or {}).get("reviewers") or []):
                    uses.append(f"a reviewer of {repo} environment {env}")
        if uses:
            findings.append((
                "staged-team-removal",
                f"teams/{team}.yaml is deleted but is {'; '.join(uses)} on the base branch. Replace it there in an earlier "
                "pull request, merge that, then delete the team.",
            ))

    for kind, label in (("properties", "property"), ("roles", "repository role")):
        for name in sorted(set(head[kind]) - set(base[kind])):
            names = {name, head[kind][name].get("name")}
            users = []
            for repo in sorted(head["repos"]):
                contents = head["repos"][repo]
                if kind == "properties":
                    used = bool(names & set(contents.get("properties") or {}))
                else:
                    grants = list((contents.get("access") or {}).values()) + list((contents.get("users") or {}).values())
                    used = bool(names & set(grants))
                if used:
                    users.append(repo)
            if users:
                findings.append((
                    "definition-before-use",
                    f"the {label} {name} is added and already used by {', '.join(users)}. Define {name} in its own pull request "
                    "first, merge that, then use it.",
                ))

    for team in sorted(set(head["teams"]) - set(base["teams"])):
        names = {team, head["teams"][team].get("slug")}
        uses = []
        for repo in sorted(head["repos"]):
            for env, spec in sorted((head["repos"][repo].get("environments") or {}).items()):
                if names & set((spec or {}).get("reviewers") or []):
                    uses.append(f"{repo} environment {env}")
        if uses:
            findings.append((
                "reviewer-team-before-use",
                f"teams/{team}.yaml is added and already a reviewer of {', '.join(uses)}. Add the team in its own pull "
                "request first, merge that, then name it as a reviewer.",
            ))

    # The repos root leaves out of a new repository the settings the organisation enforces (config/org/settings.yaml, read as
    # terraform/repos/locals.tf reads it: sign-off is enforced unless the file says false, private forking forbidden unless it says
    # true, and with no file both hold). But repos applies before org: relaxing one in the same pull request that creates a
    # repository sends it while GitHub still enforces it, and the creation fails halfway with a 422. Only a new repository is sent
    # them (a file with an id is adopted), and forking only a private or internal one.
    def relaxes(settings, field, relaxed):
        return (settings or {}).get(field) == relaxed

    added = [
        name for name in sorted(set(head["repos"]) - set(base["repos"]))
        if head["repos"][name].get("id") is None
    ]
    for field, relaxed, applies in (
        ("web_commit_signoff_required", False, lambda repo: True),
        ("members_can_fork_private_repositories", True, lambda repo: repo.get("visibility", "private") != "public"),
    ):
        if not relaxes(head.get("settings"), field, relaxed) or relaxes(base.get("settings"), field, relaxed):
            continue
        hit = [name for name in added if applies(head["repos"][name])]
        if hit:
            findings.append((
                "org-setting-before-new-repository",
                f"org/settings.yaml relaxes {field} and repos/{', repos/'.join(hit)}.yaml "
                f"{'is' if len(hit) == 1 else 'are'} added. The repos root applies before org, so change the setting in its own "
                "pull request first, merge it and let org apply, then add the repository.",
            ))

    for name in sorted(head["repos"]):
        new, old = head["repos"][name], base["repos"].get(name)
        if new.get("visibility") != "internal" or (old or {}).get("visibility") == "internal" or not blank(new.get("exception")):
            continue
        how = "added as internal" if old is None else f"changed from {old.get('visibility', 'no visibility')} to internal"
        findings.append((
            "internal-needs-an-exception",
            f"repos/{name}.yaml is {how} without an `exception`. Internal shows the repository to every member of the "
            "organisation: say why in `exception`, or keep it private.",
        ))

    # The groups an existing team is linked to are changed in GitHub first, and the pull request records them: the provider makes
    # some such changes by clearing the team's groups and setting the new ones, and GitHub removes the people it no longer finds
    # in the team's groups (from the team, and under Enterprise Managed Users from the organisation) before it adds them again;
    # recorded after the fact, the plan changes nothing. Only the plan can tell whether GitHub already holds the new groups, so the
    # identity plan gate refuses one that would change, replace or remove a link; this check keeps the record alone, so that a
    # refused plan holds back nothing else. A team whose groups are removed goes back to the member files, so the member files
    # that only name it under `teams:` belong to the record.
    group_fields = ("team_sync_groups", "idp_group")

    def groups_of(team):
        return {field: team.get(field) for field in group_fields if team.get(field)}

    regrouped = sorted(
        team for team in set(base["teams"]) & set(head["teams"])
        if groups_of(base["teams"][team]) and groups_of(base["teams"][team]) != groups_of(head["teams"][team])
    )
    unlinked = {team for team in regrouped if not groups_of(head["teams"][team])}

    def without_unlinked_teams(member):
        teams = {k: v for k, v in (member.get("teams") or {}).items() if k not in unlinked}
        return dict(member, teams=teams or None)

    if regrouped:
        others = []
        for team in regrouped:
            old = {k: v for k, v in base["teams"][team].items() if k not in group_fields}
            new = {k: v for k, v in head["teams"][team].items() if k not in group_fields}
            if old != new:
                others.append(f"teams/{team}.yaml ({', '.join(differing(old, new))})")
        for kind, prefix in (("repos", "repos"), ("teams", "teams"), ("members", "members"), ("externals", "externals"),
                             ("properties", "org/properties"), ("roles", "org/repository-roles")):
            for name in sorted(set(base[kind]) | set(head[kind])):
                old, new = base[kind].get(name), head[kind].get(name)
                if kind == "teams" and name in regrouped or old == new:
                    continue
                if kind == "members" and old is not None and new is not None and \
                        without_unlinked_teams(old) == without_unlinked_teams(new):
                    continue
                others.append(f"{prefix}/{name}.yaml")
        for kind in ("settings", "organization"):
            if base.get(kind) != head.get(kind):
                others.append(f"org/{kind}.yaml")
        if others:
            back = (" A team whose groups are removed is named under `teams:` in its people's member files in the same pull "
                    "request, and nothing else in them changes.") if unlinked else ""
            findings.append((
                "group-change-alone",
                f"{', '.join(f'teams/{t}.yaml' for t in regrouped)} "
                f"{'changes its' if len(regrouped) == 1 else 'change their'} identity provider groups, and the pull request "
                f"also changes {', '.join(others)}. Change the groups in GitHub first, then record them in a pull request that "
                f"changes nothing else (docs/operations/team-changes.md#change-a-teams-groups).{back}",
            ))

    if base_debt is not None and head_debt is not None:
        for entry in sorted(head_debt - base_debt):
            if entry[0] == "ignore":
                what = f"an ignore for {entry[1]}: {entry[2]}"
                where = "policy/data/ignores.yaml"
            else:
                what = f"the {'repository' if entry[1] == 'repositories' else 'team'} name {entry[2]}"
                where = "policy/data/legacy.yaml"
            findings.append((
                "debt-only-shrinks",
                f"{where} gains {what}. The known-debt lists only shrink: fix the file, or follow the naming convention, "
                "instead of listing the problem.",
            ))
    return findings


def main(argv):
    parser = argparse.ArgumentParser(
        prog="check-change",
        usage="scripts/check-change.py <base-config-dir> <head-config-dir> [--base-policy-data <dir> --head-policy-data <dir>]",
        add_help=False,
    )
    parser.add_argument("base")
    parser.add_argument("head")
    parser.add_argument("--base-policy-data")
    parser.add_argument("--head-policy-data")
    args = parser.parse_args(argv[1:])  # a usage error exits 2
    if bool(args.base_policy_data) != bool(args.head_policy_data):
        print("check-change: give --base-policy-data and --head-policy-data together", file=sys.stderr)
        return 2
    base_debt = head_debt = None
    if args.base_policy_data:
        base_debt, head_debt = load_debt(args.base_policy_data), load_debt(args.head_policy_data)
    findings = check(load(args.base), load(args.head), base_debt, head_debt)
    for name, message in findings:
        print(f"FAIL {name}: {message}")
    if findings:
        print(f"{len(findings)} change check(s) failed.")
        return 1
    print("The change checks pass.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
