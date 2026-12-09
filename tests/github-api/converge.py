#!/usr/bin/env python3
"""Apply each Terraform root against a stateful loopback GitHub API, then check that a refreshing plan proposes no change.

This is what the pipeline's read-back step (.github/actions/terraform-readback/readback.sh) checks after a real apply. Here the
root is planned and applied with the real pinned provider (integrations/github) and a local state in a temporary copy of the root,
against a fake GitHub on 127.0.0.1 (GITHUB_BASE_URL, a GitHub Enterprise Server style URL: REST under /api/v3/, GraphQL at
/api/graphql). Then readback.sh itself runs on the result, and every resource change it would report is printed with the
attributes that still differ. Nothing leaves the machine: the token is made up and the CLI config is empty.

Per root: org (org/tests/fixtures/baseline plus the repository role, push, required-workflow and team-bypass rulesets of the other
org fixtures; the settings and Actions policies imported, as the org plan gate requires, the rest created), identity (tests/fixtures/org-roles, one member still pending) and repos (repos/tests/fixtures/converge: two new
repositories from the template, team and user grants, a custom role, properties, Dependabot, environments with reviewers and
branch policies, a merge ruleset). identity-provider is the identity root once more, with membership: identity-provider
(identity/tests/fixtures/identity-provider: two teams that each name an identity provider group, among other groups of the
enterprise): no membership and no team members, each team linked to its group, found by name; then an Owner links a team to
another group in GitHub, every plan fails on the stale link until it is removed from the state, and the record imports it with no
change. team-sync is the identity root with team synchronization (tests/fixtures/team-sync: membership from the member files,
team_sync: true, one team linked to two identity provider groups and the others filled from the member files): memberships and
the other teams' members as usual, the synchronized team linked to its groups, and no membership of it written. team-sync-move
starts that team from the member files, moves it to its groups (its members removed before the link is made, which GitHub
requires; the fake answers the removals slowly so the order is tested), records groups an Owner changed in GitHub (no change),
and goes back to the member files once an Owner cleared its groups in GitHub. The later stages of a run pass the identity plan gate (conftest), as the pipeline's plan must.

The fake is a store-and-echo of the REST and GraphQL endpoints these roots use, with the response shapes of go-github v88 (what
provider 6.13.0 decodes). It keeps what the provider writes and returns it on reads, with the fields GitHub adds (ids, node ids,
slugs, default branch). Where the provider or this repository depends on a GitHub behaviour that is documented, it models it:
- names: logins, repository names and team slugs match without regard to case; a team's slug is derived from its name; GitHub
  answers with the canonical spelling (a login's own case, which the provider lowercases for team members).
- the caller is a GitHub App: a team it creates has no default maintainer, and the organisation never returns billing_email.
- membership: a login that is not an active member gets a pending invitation (no team membership until it is accepted); a user
  who is not a member is invited as an outside collaborator, so a grant to them shows as a repository invitation.
- permissions read back in GitHub's words: a collaborator's role_name and an invitation's permissions say read/write, a team's
  repository permission says pull/push; an unknown permission is a 422, an unknown team or login a 404.
- the 422s the repos root works around (docs/design/roots.md): web_commit_signoff_required on a repository while the organisation
  requires sign-off, and allow_forking on a private or internal repository while the organisation forbids forking them, are refused
  on the update that follows the create; an archived repository refuses any update.
- an environment reviewer team must have access to the repository; a property value must be defined and allowed.
- identity provider groups (Enterprise Managed Users, GitHub's REST docs for teams/external-groups): the organisation lists the
  enterprise's groups ({"groups": [{group_id, group_name, updated_at}]}, display_name keeps those whose name contains it); a team
  is linked to at most one group, and linking another replaces it; the link answers with the group, its teams and its members, and
  the group's members become the team's members; a team's groups read {"groups": []} without a link; an unknown team is a 404 and
  an unknown group is refused (422).
- team synchronization (GitHub's REST docs for teams/team-sync): a team's group mappings read {"groups": [{group_id, group_name,
  group_description}]}, {"groups": []} without any; a PATCH replaces the whole list with the one sent (each group needs the three
  fields, else 422) and answers with it, keeping the description as sent; the groups' members who are members of the
  organisation become the team's members (team synchronization invites nobody), and an empty list unlinks the team and removes
  them (sent to a team with no link, it changes nothing); a synchronized team's members cannot be changed through the API (403).
  An unknown team is a 404.
What it does not model (store-and-echo): how GitHub rewrites a ruleset, a custom property or an environment beyond what was sent
(defaults it adds to a rule's parameters, the actor_id it reports for OrganizationAdmin), what a team's `permission` says for a
custom repository role (it echoes the role's name), ETags (no 304 reads), pagination (one page), rate limits, and who may set a
property value (org_actors versus the token's permissions). A green run means our Terraform converges against GitHub as modelled
here; the read-back after a real apply is still the check against GitHub itself.

Run by `task github-api` and in CI next to plan.py; needs terraform and conftest. Exit 1 when a root fails to converge.
"""

import copy
import itertools
import json
import os
import re
import shutil
import subprocess
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Lock, Thread
from urllib.parse import parse_qs, unquote, urlsplit

REPO = Path(__file__).resolve().parents[2]
TERRAFORM = REPO / "terraform"
READBACK = REPO / ".github" / "actions" / "terraform-readback" / "readback.sh"
ORG = "example-org"
ORG_ID = 93420
TOKEN = "fixture-token"
TIMEOUT = 300

# GitHub names a grant read/write in a collaborator's role_name and an invitation, and pull/push in a team's permission.
ROLE_NAME = {"pull": "read", "push": "write"}
TEAM_PERMISSION = {"read": "pull", "write": "push"}
BASE_ROLES = ("pull", "triage", "push", "maintain", "admin")


class Reply(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status, self.message = status, message


def slugify(name):
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")


class FakeGitHub:
    """The organisation's state, and the endpoints that read and write it."""

    def __init__(self, seed):
        self.lock = Lock()
        self.ids = itertools.count(70001)
        self.requests = []
        self.unexpected = []
        org = {
            "login": ORG, "id": ORG_ID, "node_id": "O_fake", "type": "Organization", "plan": {"name": "team"},
            "name": None, "company": None, "blog": None, "location": None, "email": None, "twitter_username": None,
            "description": None, "default_repository_permission": "read", "has_organization_projects": True,
            "has_repository_projects": True, "members_can_create_repositories": True,
            "members_can_create_public_repositories": True, "members_can_create_private_repositories": True,
            "members_can_create_internal_repositories": False, "members_can_fork_private_repositories": False,
            "members_can_create_pages": True, "members_can_create_public_pages": True,
            "members_can_create_private_pages": True, "web_commit_signoff_required": False,
            "advanced_security_enabled_for_new_repositories": False, "dependabot_alerts_enabled_for_new_repositories": False,
            "dependabot_security_updates_enabled_for_new_repositories": False,
            "dependency_graph_enabled_for_new_repositories": False, "secret_scanning_enabled_for_new_repositories": False,
            "secret_scanning_push_protection_enabled_for_new_repositories": False,
        }
        org.update(seed.get("org_settings") or {})
        self.org = org
        self.users = {}       # lower login -> {"login", "id"}
        self.members = {}     # lower login -> {"state", "role"}
        for user in seed.get("users", []):
            self.users[user["login"].lower()] = {"login": user["login"], "id": user["id"]}
        for login in seed.get("active_members", []):
            self.members[login.lower()] = {"state": "active", "role": "member"}
        self.teams = {}       # slug -> team
        self.team_members = {}  # slug -> {lower login: role}
        for team in seed.get("teams", []):
            self._new_team(team["name"], team.get("description", ""), "closed", "notifications_enabled", team.get("slug"))
        self.properties = {name: dict(p, property_name=name) for name, p in seed.get("properties", {}).items()}
        self.repos = {}       # lower name -> repository state
        for repo in seed.get("repos", []):
            self._new_repo(repo["name"], repo.get("visibility", "private"), repo.get("id"), repo.get("is_template", False))
        self.repo_roles = {}
        for role in seed.get("repo_roles", []):
            rid = next(self.ids)
            self.repo_roles[rid] = dict(role, id=rid)
        self.org_roles = {r["id"]: r for r in seed.get("org_roles", [])}
        # Identity provider groups (Enterprise Managed Users): id -> group with its members' logins; the team each links to.
        self.groups = {g["group_id"]: dict(g) for g in seed.get("external_groups", [])}
        self.team_groups = {}  # team slug -> group id
        # Team synchronization: the identity provider's groups (id -> members' logins), and each team's mappings as sent.
        self.sync_groups = {g["group_id"]: g.get("members", []) for g in seed.get("sync_groups", [])}
        self.team_sync = {}  # team slug -> [{group_id, group_name, group_description}]
        self.org_role_teams, self.org_role_users = {}, {}
        self.rulesets = {}
        self.actions = {"enabled_repositories": "all", "allowed_actions": "all", "sha_pinning_required": False}
        self.selected_actions = {"github_owned_allowed": True, "verified_allowed": False, "patterns_allowed": []}
        self.enabled_repo_ids = []
        self.workflow = {"default_workflow_permissions": "read", "can_approve_pull_request_reviews": False}
        # (method, path fragment, seconds): a request that is slow to answer, as a busy API can be. It waits before it is
        # handled, without holding the lock, so a request sent meanwhile is handled first.
        self.delays = []

    # Helpers ---------------------------------------------------------------------------------------------------------------

    def _new_team(self, name, description, privacy, notification, slug=None):
        slug = slug or slugify(name)
        if slug in self.teams:
            raise Reply(422, f"Name must be unique for this org: {name}")
        tid = next(self.ids)
        self.teams[slug] = {
            "id": tid, "node_id": f"T_{tid}", "name": name, "slug": slug, "description": description, "privacy": privacy,
            "notification_setting": notification, "permission": "pull", "parent": None, "members_count": 0,
            "repos_count": 0, "organization": {"login": ORG, "id": ORG_ID},
        }
        self.team_members[slug] = {}
        return self.teams[slug]

    def _team(self, slug):
        team = self.teams.get(slug.lower())
        if team is None:
            raise Reply(404, "Not Found")
        return team

    def _team_json(self, team):
        return dict(team, members_count=len(self.team_members[team["slug"]]))

    def _new_repo(self, name, visibility, rid=None, is_template=False, template=None):
        if name.lower() in self.repos:
            raise Reply(422, "Repository creation failed: name already exists on this account")
        rid = rid or next(self.ids)
        private = visibility != "public"
        repo = {
            "id": rid, "node_id": f"R_{rid}", "name": name, "full_name": f"{ORG}/{name}",
            "owner": {"login": ORG, "id": ORG_ID, "type": "Organization"}, "private": private, "visibility": visibility,
            "description": None, "homepage": None, "default_branch": "main", "archived": False, "fork": False,
            "is_template": is_template, "topics": [], "has_issues": True, "has_projects": True, "has_wiki": True,
            "has_downloads": True, "has_discussions": False, "has_pages": False, "allow_merge_commit": True,
            "allow_squash_merge": True, "allow_rebase_merge": True, "allow_auto_merge": False, "allow_update_branch": False,
            "delete_branch_on_merge": False, "allow_forking": not private or self.org["members_can_fork_private_repositories"],
            "web_commit_signoff_required": self.org["web_commit_signoff_required"],
            "squash_merge_commit_title": "COMMIT_OR_PR_TITLE", "squash_merge_commit_message": "COMMIT_MESSAGES",
            "merge_commit_title": "MERGE_MESSAGE", "merge_commit_message": "PR_TITLE",
            "html_url": f"https://github.example/{ORG}/{name}", "clone_url": f"https://github.example/{ORG}/{name}.git",
            "git_url": f"git://github.example/{ORG}/{name}.git", "ssh_url": f"git@github.example:{ORG}/{name}.git",
            "svn_url": f"https://github.example/{ORG}/{name}",
        }
        if not private or self.org.get("_secret_protection"):
            repo["security_and_analysis"] = {
                "secret_scanning": {"status": "enabled" if self.org["secret_scanning_enabled_for_new_repositories"] else "disabled"},
                "secret_scanning_push_protection": {
                    "status": "enabled" if self.org["secret_scanning_push_protection_enabled_for_new_repositories"] else "disabled"},
            }
        if template is not None:
            repo["template_repository"] = {"id": template["id"], "name": template["name"], "full_name": template["full_name"],
                                           "owner": {"login": ORG}}
        self.repos[name.lower()] = {
            "repo": repo, "collaborators": {}, "invitations": {}, "teams": {},
            "properties": {n: p.get("default_value") for n, p in self.properties.items() if p.get("required")},
            "vulnerability_alerts": self.org["dependabot_alerts_enabled_for_new_repositories"],
            "automated_security_fixes": self.org["dependabot_security_updates_enabled_for_new_repositories"],
            "environments": {}, "rulesets": {},
        }
        return self.repos[name.lower()]

    def _repo(self, name):
        repo = self.repos.get(name.lower())
        if repo is None:
            raise Reply(404, "Not Found")
        return repo

    def _user(self, login):
        user = self.users.get(login.lower())
        if user is None:
            raise Reply(404, "Not Found")
        return user

    def _active(self, login):
        return self.members.get(login.lower(), {}).get("state") == "active"

    def _known_permission(self, permission):
        return permission in BASE_ROLES or any(r["name"] == permission for r in self.repo_roles.values())

    @staticmethod
    def _ruleset_out(ruleset):
        return copy.deepcopy(ruleset)

    def _new_ruleset(self, body, source, source_type):
        rid = next(self.ids)
        ruleset = {
            "id": rid, "node_id": f"RRS_{rid}", "name": body["name"], "target": body.get("target", "branch"),
            "source_type": source_type, "source": source, "enforcement": body["enforcement"],
            "bypass_actors": body.get("bypass_actors") or [], "conditions": body.get("conditions"),
            "rules": body.get("rules") or [], "current_user_can_bypass": "never",
        }
        return ruleset

    # Routes ----------------------------------------------------------------------------------------------------------------

    def routes(self):
        o = r"(?P<org>[^/]+)"
        r = r"repos/(?P<owner>[^/]+)/(?P<repo>[^/]+)"
        return [
            ("GET", rf"orgs/{o}", self.get_org),
            ("PATCH", rf"orgs/{o}", self.edit_org),
            ("GET", rf"orgs/{o}/properties/schema/(?P<name>[^/]+)", self.get_property),
            ("PUT", rf"orgs/{o}/properties/schema/(?P<name>[^/]+)", self.put_property),
            ("POST", rf"orgs/{o}/rulesets", self.create_org_ruleset),
            ("GET", rf"orgs/{o}/rulesets/(?P<id>\d+)", self.get_org_ruleset),
            ("PUT", rf"orgs/{o}/rulesets/(?P<id>\d+)", self.update_org_ruleset),
            ("POST", rf"orgs/{o}/custom-repository-roles", self.create_repo_role),
            ("GET", rf"orgs/{o}/custom-repository-roles/(?P<id>\d+)", self.get_repo_role),
            ("PATCH", rf"orgs/{o}/custom-repository-roles/(?P<id>\d+)", self.update_repo_role),
            ("GET", rf"orgs/{o}/actions/permissions", lambda m, q, b: (200, self.actions)),
            ("PUT", rf"orgs/{o}/actions/permissions", self.put_actions),
            ("GET", rf"orgs/{o}/actions/permissions/selected-actions", lambda m, q, b: (200, self.selected_actions)),
            ("PUT", rf"orgs/{o}/actions/permissions/selected-actions", self.put_selected_actions),
            ("GET", rf"orgs/{o}/actions/permissions/repositories", self.list_enabled_repos),
            ("PUT", rf"orgs/{o}/actions/permissions/repositories", self.put_enabled_repos),
            ("GET", rf"orgs/{o}/actions/permissions/workflow", lambda m, q, b: (200, self.workflow)),
            ("PUT", rf"orgs/{o}/actions/permissions/workflow", self.put_workflow),
            ("GET", r"users/(?P<login>[^/]+)", self.get_user),
            ("GET", r"users/(?P<login>[^/]+)/(?:gpg_keys|keys)", lambda m, q, b: (200, [])),
            ("GET", rf"orgs/{o}/memberships/(?P<login>[^/]+)", self.get_membership),
            ("PUT", rf"orgs/{o}/memberships/(?P<login>[^/]+)", self.put_membership),
            ("POST", rf"orgs/{o}/teams", self.create_team),
            ("GET", rf"orgs/{o}/teams/(?P<slug>[^/]+)", lambda m, q, b: (200, self._team_json(self._team(m["slug"])))),
            ("GET", r"organizations/\d+/team/(?P<id>\d+)", self.get_team_by_id),
            ("PATCH", r"organizations/\d+/team/(?P<id>\d+)", self.edit_team),
            ("GET", rf"orgs/{o}/teams/(?P<slug>[^/]+)/members", self.list_team_members),
            ("GET", rf"orgs/{o}/teams/(?P<slug>[^/]+)/repos", self.list_team_repos),
            ("PUT", rf"orgs/{o}/teams/(?P<slug>[^/]+)/memberships/(?P<login>[^/]+)", self.put_team_membership),
            ("DELETE", rf"orgs/{o}/teams/(?P<slug>[^/]+)/memberships/(?P<login>[^/]+)", self.delete_team_membership),
            ("PUT", rf"orgs/{o}/teams/(?P<slug>[^/]+)/repos/(?P<owner>[^/]+)/(?P<repo>[^/]+)", self.put_team_repo),
            ("GET", rf"orgs/{o}/external-groups", self.list_groups),
            ("GET", rf"orgs/{o}/teams/(?P<slug>[^/]+)/external-groups", self.list_team_groups),
            ("PATCH", rf"orgs/{o}/teams/(?P<slug>[^/]+)/external-groups", self.link_team_group),
            ("DELETE", rf"orgs/{o}/teams/(?P<slug>[^/]+)/external-groups", self.unlink_team_group),
            ("GET", rf"orgs/{o}/teams/(?P<slug>[^/]+)/team-sync/group-mappings", self.list_sync_groups),
            ("PATCH", rf"orgs/{o}/teams/(?P<slug>[^/]+)/team-sync/group-mappings", self.set_sync_groups),
            ("GET", rf"orgs/{o}/organization-roles", self.list_org_roles),
            ("PUT", rf"orgs/{o}/organization-roles/teams/(?P<slug>[^/]+)/(?P<id>\d+)", self.assign_role_team),
            ("PUT", rf"orgs/{o}/organization-roles/users/(?P<login>[^/]+)/(?P<id>\d+)", self.assign_role_user),
            ("GET", rf"orgs/{o}/organization-roles/(?P<id>\d+)/teams", self.list_role_teams),
            ("GET", rf"orgs/{o}/organization-roles/(?P<id>\d+)/users", self.list_role_users),
            ("POST", rf"orgs/{o}/repos", self.create_repo),
            ("POST", rf"{r}/generate", self.generate_repo),
            ("GET", rf"{r}", lambda m, q, b: (200, self._repo(m["repo"])["repo"])),
            ("PATCH", rf"{r}", self.edit_repo),
            ("PUT", rf"{r}/topics", self.put_topics),
            ("GET", rf"{r}/vulnerability-alerts", self.get_alerts),
            ("PUT", rf"{r}/vulnerability-alerts", lambda m, q, b: self.set_flag(m, "vulnerability_alerts", True)),
            ("DELETE", rf"{r}/vulnerability-alerts", lambda m, q, b: self.set_flag(m, "vulnerability_alerts", False)),
            ("GET", rf"{r}/automated-security-fixes", self.get_fixes),
            ("PUT", rf"{r}/automated-security-fixes", self.enable_fixes),
            ("DELETE", rf"{r}/automated-security-fixes", lambda m, q, b: self.set_flag(m, "automated_security_fixes", False)),
            ("GET", rf"{r}/collaborators", self.list_collaborators),
            ("PUT", rf"{r}/collaborators/(?P<login>[^/]+)", self.add_collaborator),
            ("GET", rf"{r}/invitations", self.list_invitations),
            ("GET", rf"{r}/teams", self.list_repo_teams),
            ("GET", rf"{r}/properties/values", self.get_property_values),
            ("PATCH", rf"{r}/properties/values", self.patch_property_values),
            ("GET", rf"{r}/environments/(?P<env>[^/]+)", self.get_environment),
            ("PUT", rf"{r}/environments/(?P<env>[^/]+)", self.put_environment),
            ("POST", rf"{r}/environments/(?P<env>[^/]+)/deployment-branch-policies", self.create_policy),
            ("GET", rf"{r}/environments/(?P<env>[^/]+)/deployment-branch-policies/(?P<id>\d+)", self.get_policy),
            ("POST", rf"{r}/rulesets", self.create_repo_ruleset),
            ("GET", rf"{r}/rulesets/(?P<id>\d+)", self.get_repo_ruleset),
            ("PUT", rf"{r}/rulesets/(?P<id>\d+)", self.update_repo_ruleset),
        ]

    def handle(self, method, path, query, body):
        for verb, fragment, seconds in list(self.delays):
            if verb == method and fragment in path:
                time.sleep(seconds)
        with self.lock:
            self.requests.append((method, path))
            if path == "/api/graphql" and method == "POST":
                return self.graphql(body)
            if not path.startswith("/api/v3/"):
                raise Reply(404, "Not Found")
            rel = path[len("/api/v3/"):].rstrip("/")
            for verb, pattern, handler in self.routes():
                match = re.fullmatch(pattern, rel)
                if verb == method and match:
                    groups = {k: unquote(v) for k, v in match.groupdict().items() if v is not None}
                    if "org" in groups and groups["org"].lower() != ORG:
                        raise Reply(404, "Not Found")
                    if "owner" in groups and groups["owner"].lower() != ORG:
                        raise Reply(404, "Not Found")
                    return handler(groups, query, body)
            self.unexpected.append(f"{method} {path}")
            raise Reply(501, f"converge.py does not model {method} {path}")

    # Organisation --------------------------------------------------------------------------------------------------------

    def get_org(self, m, q, b):
        # A GitHub App never gets the billing email (known-limitations.md#billing-email).
        return 200, {k: v for k, v in self.org.items() if not k.startswith("_") and k != "billing_email"}

    def edit_org(self, m, q, b):
        for key, value in b.items():
            if key in self.org and key not in ("login", "id", "node_id", "plan", "type"):
                self.org[key] = value
        return self.get_org(m, q, b)

    def get_property(self, m, q, b):
        prop = self.properties.get(m["name"])
        if prop is None:
            raise Reply(404, "Not Found")
        return 200, prop

    def put_property(self, m, q, b):
        prop = {"property_name": m["name"], "url": f"https://github.example/orgs/{ORG}/properties/{m['name']}",
                "source_type": "organization"}
        prop.update({k: v for k, v in b.items() if k != "property_name"})
        self.properties[m["name"]] = prop
        return 200, prop

    def create_org_ruleset(self, m, q, b):
        if any(r["name"] == b["name"] for r in self.rulesets.values()):
            raise Reply(422, "Name must be unique")
        for include in ((b.get("conditions") or {}).get("repository_property") or {}).get("include", []):
            if include["name"] not in self.properties:
                raise Reply(422, f"Invalid property name: {include['name']}")
        ruleset = self._new_ruleset(b, ORG, "Organization")
        self.rulesets[ruleset["id"]] = ruleset
        return 201, self._ruleset_out(ruleset)

    def get_org_ruleset(self, m, q, b):
        ruleset = self.rulesets.get(int(m["id"]))
        if ruleset is None:
            raise Reply(404, "Not Found")
        return 200, self._ruleset_out(ruleset)

    def update_org_ruleset(self, m, q, b):
        ruleset = self.rulesets.get(int(m["id"]))
        if ruleset is None:
            raise Reply(404, "Not Found")
        for key in ("name", "target", "enforcement", "bypass_actors", "conditions", "rules"):
            if key in b:
                ruleset[key] = b[key]
        return 200, self._ruleset_out(ruleset)

    def create_repo_role(self, m, q, b):
        if b.get("base_role") not in ("read", "triage", "write", "maintain"):
            raise Reply(422, "base_role is not valid")
        if any(r["name"] == b["name"] for r in self.repo_roles.values()):
            raise Reply(422, "Name has already been taken")
        rid = next(self.ids)
        self.repo_roles[rid] = {"id": rid, "name": b["name"], "description": b.get("description"),
                                "base_role": b["base_role"], "permissions": b.get("permissions") or []}
        return 201, self.repo_roles[rid]

    def get_repo_role(self, m, q, b):
        role = self.repo_roles.get(int(m["id"]))
        if role is None:
            raise Reply(404, "Not Found")
        return 200, role

    def update_repo_role(self, m, q, b):
        role = self.get_repo_role(m, q, b)[1]
        role.update({k: v for k, v in b.items() if k in ("name", "description", "base_role", "permissions")})
        return 200, role

    def put_actions(self, m, q, b):
        self.actions.update({k: v for k, v in b.items() if k in self.actions})
        return 204, None

    def put_selected_actions(self, m, q, b):
        self.selected_actions = {"github_owned_allowed": b.get("github_owned_allowed", False),
                                 "verified_allowed": b.get("verified_allowed", False),
                                 "patterns_allowed": b.get("patterns_allowed") or []}
        return 204, None

    def list_enabled_repos(self, m, q, b):
        repos = [s["repo"] for s in self.repos.values() if s["repo"]["id"] in self.enabled_repo_ids]
        return 200, {"total_count": len(repos), "repositories": repos}

    def put_enabled_repos(self, m, q, b):
        ids = b.get("selected_repository_ids") or []
        known = {s["repo"]["id"] for s in self.repos.values()}
        if not set(ids) <= known:
            raise Reply(422, "Invalid repository id")
        self.enabled_repo_ids = list(ids)
        return 204, None

    def put_workflow(self, m, q, b):
        self.workflow.update({k: v for k, v in b.items() if k in self.workflow})
        return 204, None

    # People and teams ----------------------------------------------------------------------------------------------------

    def get_user(self, m, q, b):
        user = self._user(m["login"])
        return 200, {"login": user["login"], "id": user["id"], "node_id": f"U_{user['id']}", "type": "User"}

    def get_membership(self, m, q, b):
        membership = self.members.get(m["login"].lower())
        if membership is None:
            raise Reply(404, "Not Found")
        user = self._user(m["login"])
        return 200, dict(membership, user={"login": user["login"], "id": user["id"]}, organization={"login": ORG})

    def put_membership(self, m, q, b):
        self._user(m["login"])
        role = b.get("role", "member")
        if role not in ("admin", "member"):
            raise Reply(422, "role is not valid")
        current = self.members.get(m["login"].lower())
        self.members[m["login"].lower()] = {"state": current["state"] if current else "pending", "role": role}
        return 200, self.get_membership(m, q, b)[1]

    def create_team(self, m, q, b):
        team = self._new_team(b["name"], b.get("description") or "", b.get("privacy") or "secret",
                              b.get("notification_setting") or "notifications_enabled")
        return 201, self._team_json(team)

    def _team_by_id(self, tid):
        for team in self.teams.values():
            if team["id"] == int(tid):
                return team
        raise Reply(404, "Not Found")

    def get_team_by_id(self, m, q, b):
        return 200, self._team_json(self._team_by_id(m["id"]))

    def edit_team(self, m, q, b):
        team = self._team_by_id(m["id"])
        for key in ("name", "description", "privacy", "notification_setting"):
            if key in b and b[key] is not None:
                team[key] = b[key]
        return 200, self._team_json(team)

    def list_team_members(self, m, q, b):
        team = self._team(m["slug"])
        return 200, [{"login": self.users[login]["login"], "id": self.users[login]["id"]}
                     for login in self.team_members[team["slug"]]]

    def list_team_repos(self, m, q, b):
        team = self._team(m["slug"])
        out = []
        for state in self.repos.values():
            if team["slug"] in state["teams"]:
                out.append(dict(state["repo"], role_name=state["teams"][team["slug"]]))
        return 200, out

    def _not_synced(self, team):
        if self.team_sync.get(team["slug"]):
            raise Reply(403, "This team is synchronized with an identity provider: its membership is managed there")

    def put_team_membership(self, m, q, b):
        team = self._team(m["slug"])
        self._not_synced(team)
        user = self._user(m["login"])
        role = b.get("role", "member")
        if role not in ("member", "maintainer"):
            raise Reply(422, "role is not valid")
        if not self._active(user["login"]):
            # GitHub invites someone who is not a member yet; they join the team when they accept.
            self.members.setdefault(user["login"].lower(), {"state": "pending", "role": "member"})
            return 200, {"state": "pending", "role": role}
        self.team_members[team["slug"]][user["login"].lower()] = role
        return 200, {"state": "active", "role": role}

    def delete_team_membership(self, m, q, b):
        team = self._team(m["slug"])
        self._not_synced(team)
        self.team_members[team["slug"]].pop(m["login"].lower(), None)
        return 204, None

    # Identity provider groups --------------------------------------------------------------------------------------------

    @staticmethod
    def _group_summary(group):
        return {"group_id": group["group_id"], "group_name": group["group_name"], "updated_at": group["updated_at"]}

    def list_groups(self, m, q, b):
        name = (q.get("display_name") or [""])[0]
        groups = [self._group_summary(g) for g in self.groups.values() if name in g["group_name"]]
        return 200, {"groups": groups}

    def list_team_groups(self, m, q, b):
        team = self._team(m["slug"])
        gid = self.team_groups.get(team["slug"])
        return 200, {"groups": [] if gid is None else [self._group_summary(self.groups[gid])]}

    def link_team_group(self, m, q, b):
        team = self._team(m["slug"])
        group = self.groups.get(b.get("group_id"))
        if group is None:
            raise Reply(422, "Validation Failed: group_id is not a group of this enterprise")
        self.team_groups[team["slug"]] = group["group_id"]
        # The identity provider owns the team's membership from now on.
        self.team_members[team["slug"]] = {login.lower(): "member" for login in group.get("members", [])}
        teams = [{"team_id": self.teams[slug]["id"], "team_name": self.teams[slug]["name"]}
                 for slug, gid in sorted(self.team_groups.items()) if gid == group["group_id"]]
        members = [{"member_id": self.users[login.lower()]["id"], "member_login": self.users[login.lower()]["login"],
                    "member_name": self.users[login.lower()]["login"], "member_email": f"{login.lower()}@example.com"}
                   for login in group.get("members", [])]
        return 200, dict(self._group_summary(group), teams=teams, members=members)

    def unlink_team_group(self, m, q, b):
        team = self._team(m["slug"])
        self.team_groups.pop(team["slug"], None)
        return 204, None

    # Team synchronization ------------------------------------------------------------------------------------------------

    def list_sync_groups(self, m, q, b):
        team = self._team(m["slug"])
        return 200, {"groups": copy.deepcopy(self.team_sync.get(team["slug"], []))}

    def set_sync_groups(self, m, q, b):
        team = self._team(m["slug"])
        groups = b.get("groups")
        if not isinstance(groups, list):
            raise Reply(422, "Validation Failed: groups is required")
        for group in groups:
            if not all(isinstance(group.get(k), str) for k in ("group_id", "group_name", "group_description")):
                raise Reply(422, "Validation Failed: each group needs group_id, group_name and group_description")
        mapped = [{k: g[k] for k in ("group_id", "group_name", "group_description")} for g in groups]
        if not mapped and team["slug"] not in self.team_sync:
            return 200, {"groups": []}  # nothing linked: the team's members stay as they are
        if mapped:
            self.team_sync[team["slug"]] = mapped
        else:
            self.team_sync.pop(team["slug"], None)
        # GitHub fills the team from the groups, with the people who are already members of the organisation.
        self.team_members[team["slug"]] = {
            login.lower(): "member" for g in mapped for login in self.sync_groups.get(g["group_id"], []) if self._active(login)
        }
        return 200, {"groups": copy.deepcopy(mapped)}

    def list_org_roles(self, m, q, b):
        roles = list(self.org_roles.values())
        return 200, {"total_count": len(roles), "roles": roles}

    def assign_role_team(self, m, q, b):
        team = self._team(m["slug"])
        if int(m["id"]) not in self.org_roles:
            raise Reply(404, "Not Found")
        self.org_role_teams.setdefault(int(m["id"]), set()).add(team["slug"])
        return 204, None

    def assign_role_user(self, m, q, b):
        user = self._user(m["login"])
        if int(m["id"]) not in self.org_roles:
            raise Reply(404, "Not Found")
        if not self._active(user["login"]):
            raise Reply(422, "User is not a member of the organization")
        self.org_role_users.setdefault(int(m["id"]), set()).add(user["login"].lower())
        return 204, None

    def list_role_teams(self, m, q, b):
        return 200, [self._team_json(self.teams[s]) for s in sorted(self.org_role_teams.get(int(m["id"]), ()))]

    def list_role_users(self, m, q, b):
        return 200, [{"login": self.users[u]["login"], "id": self.users[u]["id"]}
                     for u in sorted(self.org_role_users.get(int(m["id"]), ()))]

    def graphql(self, body):
        query, variables = body.get("query", ""), body.get("variables") or {}
        # The provider reads a team's direct members (membership: IMMEDIATE) as edges with a role, or as nodes (data github_team).
        if "team(slug:" not in query.replace(" ", ""):
            self.unexpected.append(f"GraphQL {query[:120]}")
            raise Reply(501, "converge.py does not model this GraphQL query")
        slug = variables.get("slug", "")
        team = self.teams.get(slug.lower())
        if team is None:
            return 200, {"data": {"organization": {"team": None}}}
        members = [(self.users[login]["login"], role) for login, role in sorted(self.team_members[team["slug"]].items())]
        page = {"endCursor": None, "hasNextPage": False}
        if "edges" in query:
            payload = {"edges": [{"node": {"login": login}, "role": role.upper()} for login, role in members], "pageInfo": page}
        else:
            payload = {"nodes": [{"login": login} for login, _ in members], "pageInfo": page}
        return 200, {"data": {"organization": {"team": {"members": payload}}}}

    # Repositories --------------------------------------------------------------------------------------------------------

    REPO_FIELDS = ("description", "homepage", "has_issues", "has_projects", "has_wiki", "has_downloads", "has_discussions",
                   "is_template", "allow_merge_commit", "allow_squash_merge", "allow_rebase_merge", "allow_auto_merge",
                   "allow_update_branch", "delete_branch_on_merge", "allow_forking", "web_commit_signoff_required",
                   "squash_merge_commit_title", "squash_merge_commit_message", "merge_commit_title", "merge_commit_message")

    def _apply_repo_settings(self, repo, body):
        for key in self.REPO_FIELDS:
            if key in body:
                repo[key] = body[key]
        for key, value in (body.get("security_and_analysis") or {}).items():
            repo.setdefault("security_and_analysis", {})[key] = {"status": value.get("status")}

    def create_repo(self, m, q, b):
        state = self._new_repo(b["name"], b.get("visibility") or ("private" if b.get("private") else "public"))
        self._apply_repo_settings(state["repo"], b)
        return 201, state["repo"]

    def generate_repo(self, m, q, b):
        template = self._repo(m["repo"])["repo"]
        if not template["is_template"]:
            raise Reply(422, "Repository is not a template")
        state = self._new_repo(b["name"], "private" if b.get("private") else "public", template=template)
        if b.get("description") is not None:
            state["repo"]["description"] = b["description"]
        return 201, state["repo"]

    def edit_repo(self, m, q, b):
        state = self._repo(m["repo"])
        repo = state["repo"]
        if repo["archived"]:
            raise Reply(403, "Repository was archived so is read-only.")
        if "web_commit_signoff_required" in b and self.org["web_commit_signoff_required"]:
            raise Reply(422, "Commit signoff is enforced by the organization and cannot be disabled")
        visibility = b.get("visibility") or repo["visibility"]
        if "allow_forking" in b and visibility != "public" and not self.org["members_can_fork_private_repositories"]:
            raise Reply(422, "This organization does not allow private repository forking")
        self._apply_repo_settings(repo, b)
        if b.get("visibility"):
            repo["visibility"], repo["private"] = b["visibility"], b["visibility"] != "public"
        if b.get("archived"):
            repo["archived"] = True
        if b.get("name") and b["name"] != repo["name"]:
            self.repos.pop(repo["name"].lower())
            repo["name"], repo["full_name"] = b["name"], f"{ORG}/{b['name']}"
            self.repos[b["name"].lower()] = state
        return 200, repo

    def put_topics(self, m, q, b):
        repo = self._repo(m["repo"])["repo"]
        repo["topics"] = sorted({t.lower() for t in b.get("names") or []})
        return 200, {"names": repo["topics"]}

    def get_alerts(self, m, q, b):
        if not self._repo(m["repo"])["vulnerability_alerts"]:
            raise Reply(404, "Not Found")
        return 204, None

    def set_flag(self, m, flag, value):
        self._repo(m["repo"])[flag] = value
        return 204, None

    def get_fixes(self, m, q, b):
        state = self._repo(m["repo"])
        return 200, {"enabled": state["automated_security_fixes"], "paused": False}

    def enable_fixes(self, m, q, b):
        state = self._repo(m["repo"])
        if not state["vulnerability_alerts"]:
            raise Reply(422, "Vulnerability alerts must be enabled first")
        state["automated_security_fixes"] = True
        return 204, None

    def list_collaborators(self, m, q, b):
        state = self._repo(m["repo"])
        affiliation = (q.get("affiliation") or ["all"])[0]
        out = []
        for login, permission in sorted(state["collaborators"].items()):
            if affiliation == "outside" and self._active(login):
                continue
            user = self.users[login]
            out.append({"login": user["login"], "id": user["id"], "type": "User",
                        "role_name": ROLE_NAME.get(permission, permission)})
        return 200, out

    def add_collaborator(self, m, q, b):
        state = self._repo(m["repo"])
        user = self._user(m["login"])
        permission = b.get("permission", "push")
        if not self._known_permission(permission):
            raise Reply(422, f"Invalid permission: {permission}")
        if self._active(user["login"]):
            state["collaborators"][user["login"].lower()] = permission
            return 204, None
        for invitation in state["invitations"].values():
            if invitation["invitee"]["login"].lower() == user["login"].lower():
                invitation["permissions"] = ROLE_NAME.get(permission, permission)
                return 201, invitation
        iid = next(self.ids)
        state["invitations"][iid] = {"id": iid, "invitee": {"login": user["login"], "id": user["id"]},
                                     "repository": {"name": state["repo"]["name"]}, "permissions": ROLE_NAME.get(permission, permission)}
        return 201, state["invitations"][iid]

    def list_invitations(self, m, q, b):
        return 200, list(self._repo(m["repo"])["invitations"].values())

    def list_repo_teams(self, m, q, b):
        state = self._repo(m["repo"])
        return 200, [dict(self._team_json(self.teams[slug]), permission=TEAM_PERMISSION.get(p, p)) for slug, p in sorted(state["teams"].items())]

    def put_team_repo(self, m, q, b):
        team = self._team(m["slug"])
        state = self._repo(m["repo"])
        permission = b.get("permission") or "push"
        if not self._known_permission(permission):
            raise Reply(422, f"Invalid permission: {permission}")
        state["teams"][team["slug"]] = permission
        return 204, None

    def get_property_values(self, m, q, b):
        state = self._repo(m["repo"])
        return 200, [{"property_name": n, "value": v} for n, v in sorted(state["properties"].items()) if v is not None]

    def patch_property_values(self, m, q, b):
        state = self._repo(m["repo"])
        for item in b.get("properties") or []:
            prop = self.properties.get(item["property_name"])
            if prop is None:
                raise Reply(422, f"Property {item['property_name']} is not defined")
            value = item.get("value")
            allowed = prop.get("allowed_values") or (["true", "false"] if prop.get("value_type") == "true_false" else None)
            if value is not None and allowed and value not in allowed:
                raise Reply(422, f"Value {value} is not allowed for {item['property_name']}")
            state["properties"][item["property_name"]] = value
        return 204, None

    def get_environment(self, m, q, b):
        env = self._repo(m["repo"])["environments"].get(m["env"].lower())
        if env is None:
            raise Reply(404, "Not Found")
        return 200, self._environment_out(env)

    def _environment_out(self, env):
        rules = []
        if env["wait_timer"]:
            rules.append({"id": env["id"] + 1, "type": "wait_timer", "wait_timer": env["wait_timer"]})
        if env["reviewers"]:
            reviewers = []
            for reviewer in env["reviewers"]:
                if reviewer["type"] == "Team":
                    reviewers.append({"type": "Team", "reviewer": self._team_json(self._team_by_id(reviewer["id"]))})
                else:
                    user = next(u for u in self.users.values() if u["id"] == reviewer["id"])
                    reviewers.append({"type": "User", "reviewer": {"login": user["login"], "id": user["id"]}})
            rules.append({"id": env["id"] + 2, "type": "required_reviewers", "prevent_self_review": env["prevent_self_review"],
                          "reviewers": reviewers})
        if env["deployment_branch_policy"]:
            rules.append({"id": env["id"] + 3, "type": "branch_policy"})
        return {"id": env["id"], "node_id": f"EN_{env['id']}", "name": env["name"], "can_admins_bypass": env["can_admins_bypass"],
                "protection_rules": rules, "deployment_branch_policy": env["deployment_branch_policy"]}

    def put_environment(self, m, q, b):
        state = self._repo(m["repo"])
        for reviewer in b.get("reviewers") or []:
            if reviewer["type"] == "Team":
                team = self._team_by_id(reviewer["id"])
                if team["slug"] not in state["teams"]:
                    raise Reply(422, f"Reviewer {team['slug']} does not have access to this repository")
        key = m["env"].lower()
        env = state["environments"].get(key)
        if env is None:
            eid = next(self.ids) * 10
            env = state["environments"][key] = {"id": eid, "name": m["env"], "policies": {}}
        env.update({
            "wait_timer": b.get("wait_timer") or 0,
            "reviewers": b.get("reviewers") or [],
            "can_admins_bypass": True if b.get("can_admins_bypass") is None else b["can_admins_bypass"],
            "prevent_self_review": bool(b.get("prevent_self_review")),
            "deployment_branch_policy": b.get("deployment_branch_policy"),
        })
        return 200, self._environment_out(env)

    def create_policy(self, m, q, b):
        env = self._repo(m["repo"])["environments"].get(m["env"].lower())
        if env is None or not (env["deployment_branch_policy"] or {}).get("custom_branch_policies"):
            raise Reply(404, "Not Found")
        pid = next(self.ids)
        env["policies"][pid] = {"id": pid, "node_id": f"DBP_{pid}", "name": b["name"], "type": b.get("type", "branch")}
        return 200, env["policies"][pid]

    def get_policy(self, m, q, b):
        env = self._repo(m["repo"])["environments"].get(m["env"].lower())
        policy = (env or {}).get("policies", {}).get(int(m["id"]))
        if policy is None:
            raise Reply(404, "Not Found")
        return 200, policy

    def create_repo_ruleset(self, m, q, b):
        state = self._repo(m["repo"])
        ruleset = self._new_ruleset(b, state["repo"]["full_name"], "Repository")
        state["rulesets"][ruleset["id"]] = ruleset
        return 201, self._ruleset_out(ruleset)

    def get_repo_ruleset(self, m, q, b):
        ruleset = self._repo(m["repo"])["rulesets"].get(int(m["id"]))
        if ruleset is None:
            raise Reply(404, "Not Found")
        return 200, self._ruleset_out(ruleset)

    def update_repo_ruleset(self, m, q, b):
        ruleset = self.get_repo_ruleset(m, q, b)[1]
        stored = self._repo(m["repo"])["rulesets"][ruleset["id"]]
        for key in ("name", "target", "enforcement", "bypass_actors", "conditions", "rules"):
            if key in b:
                stored[key] = b[key]
        return 200, self._ruleset_out(stored)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def _serve(self):
        fake = self.server.fake
        url = urlsplit(self.path)
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b""
        try:
            if self.headers.get("Authorization") != f"Bearer {TOKEN}":
                raise Reply(401, "Bad credentials")
            body = json.loads(raw) if raw else {}
            status, reply = fake.handle(self.command, url.path, parse_qs(url.query), body)
        except Reply as error:
            status, reply = error.status, {"message": error.message}
        except Exception as error:  # a bug in the fake: fail loudly, never silently succeed
            fake.unexpected.append(f"{self.command} {url.path}: {error!r}")
            status, reply = 500, {"message": f"converge.py failed: {error!r}"}
        data = b"" if reply is None else json.dumps(reply).encode()
        self.send_response(status)
        if data:
            self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = _serve


# Terraform -------------------------------------------------------------------------------------------------------------------


def run(args, cwd, env, check=True):
    result = subprocess.run(args, cwd=cwd, env=env, capture_output=True, text=True, timeout=TIMEOUT)
    if check and result.returncode != 0:
        raise SystemExit(f"{' '.join(args)} failed in {cwd}:\n{result.stdout}{result.stderr}")
    return result


def copy_root(name, work):
    """The root's tracked .tf files, its lock file and the shared module, at the same relative paths."""
    for source in (TERRAFORM / name, TERRAFORM / "modules" / "config"):
        target = work / "terraform" / source.relative_to(TERRAFORM)
        target.mkdir(parents=True)
        tracked = run(["git", "ls-files", "-z", "--", "*.tf", ".terraform.lock.hcl"], source, os.environ).stdout
        for file in tracked.split("\0"):
            if file and Path(file).parent == Path("."):
                shutil.copy2(source / file, target)
    root = work / "terraform" / name
    # Writes are paced at one a second by default; against a loopback fake that only makes the test slow.
    (root / "converge_override.tf").write_text('provider "github" {\n  write_delay_ms = 0\n}\n')
    return root


def read_fixture(directory, env):
    """Every YAML file under a fixture, decoded by Terraform (the standard library has no YAML parser)."""
    with TemporaryDirectory(prefix="converge-yaml-") as temp:
        Path(temp, "main.tf").write_text(
            'variable "d" {}\noutput "files" {\n'
            '  value = { for f in fileset(var.d, "**/*.yaml") : f => yamldecode(file("${var.d}/${f}")) }\n}\n')
        run(["terraform", "init", "-input=false", "-no-color"], temp, env)
        run(["terraform", "apply", "-input=false", "-no-color", "-auto-approve", f"-var=d={directory}"], temp, env)
        return json.loads(run(["terraform", "output", "-json", "files"], temp, env).stdout)


def seed_from(files, active=None):
    """What the organisation holds before the root applies: what the other roots and the people already made."""
    members = {Path(f).stem: d for f, d in files.items() if f.startswith("members/")}
    externals = {Path(f).stem: d for f, d in files.items() if f.startswith("externals/")}
    teams = [d for f, d in files.items() if f.startswith("teams/")]
    org = files.get("org/settings.yaml") or {}
    organization = (files.get("org/organization.yaml") or {}).get("organization", {})
    properties = {
        Path(f).stem: {"value_type": p.get("type", "string"), "required": p.get("required", False),
                       "default_value": p.get("default"), "allowed_values": p.get("allowed_values"),
                       "values_editable_by": p.get("editable_by", "org_actors")}
        for f, p in files.items() if f.startswith("org/properties/")
    }
    base = {"pull": "read", "triage": "triage", "push": "write", "maintain": "maintain"}
    roles = [{"name": r["name"], "description": r.get("description"), "base_role": base[r["base"]],
              "permissions": r.get("permissions", [])} for f, r in files.items() if f.startswith("org/repository-roles/")]
    org_settings = {k: v for k, v in org.items() if k != "billing_email"}
    org_settings["_secret_protection"] = organization.get("secret_protection", False)
    return {
        "org_settings": org_settings,
        "users": [{"login": d["login"], "id": d["id"]} for d in list(members.values()) + list(externals.values())],
        "active_members": [d["login"] for d in members.values()] if active is None else active,
        "teams": [{"slug": t["slug"], "name": t.get("name") or t["slug"], "description": t.get("description", "")} for t in teams],
        "properties": properties,
        "repo_roles": roles,
    }


def walk_diff(before, after, path=""):
    if isinstance(before, dict) and isinstance(after, dict):
        for key in sorted(set(before) | set(after)):
            yield from walk_diff(before.get(key), after.get(key), f"{path}.{key}" if path else key)
    elif isinstance(before, list) and isinstance(after, list) and len(before) == len(after):
        for i, (b, a) in enumerate(zip(before, after)):
            yield from walk_diff(b, a, f"{path}[{i}]")
    elif before != after:
        yield path, before, after


def changes(plan):
    out = []
    for change in plan.get("resource_changes", []):
        actions = change["change"]["actions"]
        if actions in (["no-op"], ["read"]):
            continue
        diffs = list(walk_diff(change["change"].get("before"), change["change"].get("after")))
        unknown = change["change"].get("after_unknown") or {}
        out.append((change["address"], actions, diffs, unknown))
    return out


def gate(root, env, plan_file):
    """The identity plan gate (policy/github/plan/identity) on a saved plan, as the plan job runs it: its denials, as lines."""
    shown = run(["terraform", "show", "-json", plan_file], root, env).stdout
    (root / "gate.json").write_text(shown)
    result = run(["conftest", "test", "--no-color", "--policy", str(REPO / "policy"), "--namespace", "github.plan.identity",
                  "--output", "json", str(root / "gate.json")], root, env, check=False)
    try:
        report = json.loads(result.stdout)
    except json.JSONDecodeError:
        raise SystemExit(f"conftest failed on the identity plan:\n{result.stdout}{result.stderr}")
    return [f["msg"] for r in report for f in (r.get("failures") or [])]


def converge(name, fixture, variables, seed, base_env, imports="", expect=None, root_name=None, stages=None):
    """root_name is the root under terraform/ (default: name). expect, when given, reads the fake after the apply and returns
    what is wrong with it, as lines.

    stages, when given, replaces fixture, imports and expect: the root is applied once per stage, in order, against the same
    fake GitHub and the same state, as merged pull requests are. Each stage is a dict:
      label     what the stage is
      fixture   the files of that commit
      imports   import blocks the commit carries (absent: none)
      github    a change an Owner makes in GitHub before the plan: called with the fake
      stale     text a plan made now must fail with (the state still holds what GitHub no longer has)
      forget    addresses a store administrator removes from the state before the plan (terraform state rm)
      slow      [(method, path fragment, seconds)]: requests the fake answers slowly during the apply
      planned   called with the first plan's JSON; returns what is wrong with it, as lines
      gate      true: the identity plan gate (policy/github/plan/identity, with conftest) must pass the plan, as the
                pipeline's would (a first stage creates what the seed says already exists, which the gate refuses)
      expect    as above, after the apply"""
    stages = stages or [{"label": None, "fixture": fixture, "imports": imports, "expect": expect}]
    root_name = root_name or name
    ok = True
    with TemporaryDirectory(prefix=f"converge-{name}-") as temp:
        work = Path(temp)
        root = copy_root(root_name, work)
        variables = dict(variables, organization=ORG, data_dir="fixture")
        env = dict(base_env)
        env.update({f"TF_VAR_{k}": v if isinstance(v, str) else json.dumps(v) for k, v in variables.items()})
        run(["terraform", "init", "-input=false", "-no-color", "-lockfile=readonly"], root, env)

        fake = FakeGitHub(seed)
        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        server.fake = fake
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        env.update({"GITHUB_BASE_URL": f"http://127.0.0.1:{server.server_port}/api/v3/", "GITHUB_TOKEN": TOKEN,
                    "TF_CLI_CONFIG_FILE": str(work / "terraform.rc")})
        (work / "terraform.rc").touch()
        try:
            for stage in stages:
                ok &= converge_stage(name, stage, root, env, fake)
        finally:
            server.shutdown()
            server.server_close()
    return ok


def converge_stage(name, stage, root, env, fake):
    started = time.monotonic()
    label = f"{name} ({stage['label']})" if stage.get("label") else name
    requests_before = len(fake.requests)
    shutil.rmtree(root / "fixture", ignore_errors=True)
    shutil.copytree(stage["fixture"], root / "fixture")
    imports = root / "converge_imports.tf"
    if stage.get("imports"):
        imports.write_text(stage["imports"])
    elif imports.exists():
        imports.unlink()
    failures = []
    if stage.get("github"):
        with fake.lock:
            stage["github"](fake)
    if stage.get("stale"):
        stale = run(["terraform", "plan", "-input=false", "-no-color"], root, env, check=False)
        if stale.returncode == 0 or stage["stale"] not in stale.stdout + stale.stderr:
            failures.append(f"a plan before the state is fixed should fail with '{stage['stale']}', got exit "
                            f"{stale.returncode}:\n{stale.stdout[-1500:]}{stale.stderr[-1500:]}")
    for address in stage.get("forget", []):
        run(["terraform", "state", "rm", "-no-color", address], root, env)

    first = run(["terraform", "plan", "-input=false", "-no-color", "-out=first.tfplan"], root, env, check=False)
    if first.returncode != 0:
        raise SystemExit(f"{label}: first plan failed\n{first.stdout}{first.stderr}\n{fake.unexpected}")
    planned = json.loads(run(["terraform", "show", "-json", "first.tfplan"], root, env).stdout)
    created = [c["address"] for c in planned.get("resource_changes", []) if c["change"]["actions"] == ["create"]]
    if stage.get("gate"):
        failures += [f"the identity plan gate refuses the plan: {msg}" for msg in gate(root, env, "first.tfplan")]
    if stage.get("planned"):
        failures += stage["planned"](planned)
    writes_before = sum(1 for m, _ in fake.requests if m != "GET")
    fake.delays = stage.get("slow", [])
    try:
        applied = run(["terraform", "apply", "-input=false", "-no-color", "first.tfplan"], root, env, check=False)
    finally:
        fake.delays = []
    if applied.returncode != 0:
        raise SystemExit(f"{label}: apply failed\n{applied.stdout}{applied.stderr}\nunmodelled: {fake.unexpected}")
    writes = sum(1 for m, _ in fake.requests if m != "GET") - writes_before
    if stage.get("expect") is not None:
        failures.extend(stage["expect"](fake))

    # The pipeline's own read-back step, as the workflow runs it after an apply.
    readback = run(["bash", str(READBACK)], root, dict(env, NAME=name, ATTEMPTS="1", WAIT="0"), check=False)
    second = run(["terraform", "plan", "-input=false", "-no-color", "-detailed-exitcode", "-out=second.tfplan"],
                 root, env, check=False)
    if second.returncode not in (0, 2):
        raise SystemExit(f"{label}: read-back plan failed\n{second.stdout}{second.stderr}")
    replan = json.loads(run(["terraform", "show", "-json", "second.tfplan"], root, env).stdout)
    remaining = changes(replan)
    drift = [(d["address"], list(walk_diff(d["change"].get("before"), d["change"].get("after"))))
             for d in replan.get("resource_drift", [])]

    print(f"== {label}: {len(created)} resources created with {writes} writes, "
          f"{len(fake.requests) - requests_before} requests in {time.monotonic() - started:.0f}s")
    if os.environ.get("CONVERGE_SHOW_WRITES"):
        for method, path in fake.requests[requests_before:]:
            if method != "GET":
                print(f"   {method} {path}")
    for address, diffs in drift:
        # GitHub returned something other than what the apply stored, on an attribute the configuration does not
        # compare (computed, or ignore_changes). Not a failure; shown so a normalisation is visible.
        for path, before, after in diffs:
            print(f"   drift (not compared): {address} {path}: {json.dumps(before)} -> {json.dumps(after)}")
    if fake.unexpected:
        failures.append(f"requests converge.py does not model: {fake.unexpected}")
        fake.unexpected = []
    for address, actions, diffs, unknown in remaining:
        failures.append(f"{address}: {', '.join(actions)}")
        for path, before, after in diffs:
            failures.append(f"   {path}: {json.dumps(before)} -> {json.dumps(after)}")
        if unknown:
            failures.append(f"   known after apply: {json.dumps(unknown)}")
    if readback.returncode != 0:
        failures.append(f"readback.sh exit {readback.returncode}:\n{readback.stdout}{readback.stderr}")
    if failures:
        print(f"   {label} does not converge:")
        for line in failures:
            print(f"   {line}")
    else:
        print(f"   {label} converges: the read-back plan proposes no resource change and readback.sh passes")
    return not failures


def main():
    base_env = {k: v for k, v in os.environ.items() if not k.startswith(("GITHUB_", "TF_", "GH_"))}
    base_env["CHECKPOINT_DISABLE"] = "1"
    for key in ("TF_CLI_CONFIG_FILE", "TF_PLUGIN_CACHE_DIR"):
        if key in os.environ:
            base_env[key] = os.environ[key]
    selected = sys.argv[1:] or ["org", "identity", "identity-provider", "team-sync", "team-sync-move", "repos"]
    ok = True
    with TemporaryDirectory(prefix="converge-") as temp:
        base_env.setdefault("TF_PLUGIN_CACHE_DIR", str(Path(temp, "plugins")))
        Path(base_env["TF_PLUGIN_CACHE_DIR"]).mkdir(parents=True, exist_ok=True)
        yaml_env = {k: v for k, v in base_env.items() if k != "TF_CLI_CONFIG_FILE"}

        if "org" in selected:
            fixtures = TERRAFORM / "org" / "tests" / "fixtures"
            fixture = Path(temp, "org-fixture")
            shutil.copytree(fixtures / "baseline", fixture)
            shutil.copytree(fixtures / "roles-and-actions" / "org" / "repository-roles", fixture / "org" / "repository-roles")
            for extra in ("push-ruleset", "required-workflow", "bypass-team"):
                for ruleset in (fixtures / extra / "org" / "rulesets").glob("*.yaml"):
                    shutil.copy2(ruleset, fixture / "org" / "rulesets" / ruleset.name)
            files = read_fixture(fixture, yaml_env)
            seed = {"org_settings": {}, "teams": [{"slug": "platform-admins", "name": "platform-admins"}],
                    "repos": [{"name": Path(f).stem} for f in files if f.startswith("repos/")] + [{"name": "example-workflows"}]}
            # The settings and the Actions policies always exist: the org plan gate refuses their create, so they are imported
            # (scripts/gen-imports.sh), and the first apply is an update. The rest is created.
            imports = "".join(
                f'import {{\n  to = {address}\n  id = "{import_id}"\n}}\n' for address, import_id in (
                    ("github_organization_settings.this[0]", ORG_ID),
                    ("github_actions_organization_permissions.this[0]", ORG),
                    ("github_actions_organization_workflow_permissions.this[0]", ORG)))
            ok &= converge("org", fixture, {}, seed, base_env, imports)

        if "identity" in selected:
            fixture = TERRAFORM / "tests" / "fixtures" / "org-roles"
            files = read_fixture(fixture, yaml_env)
            logins = [d["login"] for f, d in files.items() if f.startswith("members/")]
            # One member has not accepted the invitation yet: membership only, no team and no role.
            active = [login for login in logins if login != "example-dev-1"]
            seed = seed_from(files, active=active)
            seed["teams"] = []  # identity creates them
            seed["org_roles"] = [{"id": 138, "name": "security_manager", "description": "", "permissions": [], "source": "Predefined",
                                  "base_role": "read"},
                                 {"id": 8136, "name": "all_repo_admin", "description": "", "permissions": [], "source": "Predefined",
                                  "base_role": "admin"}]
            ok &= converge("identity", fixture, {"active_members": active}, seed, base_env)

        if "identity-provider" in selected:
            # Enterprise Managed Users: the identity provider owns the accounts and fills the teams from its groups.
            fixture = TERRAFORM / "identity" / "tests" / "fixtures" / "identity-provider"
            files = read_fixture(fixture, yaml_env)
            seed = seed_from(files, active=[])
            seed["teams"] = []  # identity creates them
            seed["users"] = [{"login": login, "id": uid} for login, uid in
                             (("example-dev-1_acme", 1101), ("example-dev-2_acme", 1102), ("example-lead_acme", 1103))]
            seed["active_members"] = [u["login"] for u in seed["users"]]
            seed["external_groups"] = [
                {"group_id": 101, "group_name": "Acme Web Developers", "updated_at": "2026-01-24T11:31:04Z",
                 "members": ["example-dev-1_acme", "example-dev-2_acme"]},
                {"group_id": 102, "group_name": "Acme Web Leads", "updated_at": "2026-01-24T11:31:04Z",
                 "members": ["example-lead_acme"]},
                {"group_id": 103, "group_name": "Acme Web Developers (contractors)", "updated_at": "2026-03-24T11:31:04Z",
                 "members": []},
            ]
            wanted = {slugify(t["slug"]): t["idp_group"] for f, t in files.items() if f.startswith("teams/")}

            def linked(fake):
                by_name = {g["group_name"]: gid for gid, g in fake.groups.items()}
                problems = [f"team {slug} is not linked to {group}" for slug, group in sorted(wanted.items())
                            if fake.team_groups.get(slug) != by_name.get(group)]
                problems += [f"{method} {path}: identity-provider writes memberships" for method, path in fake.requests
                             if method != "GET" and ("/memberships/" in path)]
                return problems

            # Then the group of a team changes the way team-changes.md#change-a-teams-groups says: an Owner links the team to
            # another group in GitHub (one call), every identity plan fails on the stale link in the state until a store
            # administrator removes it from the state, and the pull request that records the new group imports the link: its
            # plan imports and changes nothing, and the gate passes it. The next pull request drops the import block.
            regrouped = Path(temp, "identity-provider-regrouped")
            shutil.copytree(fixture, regrouped)
            team_file = regrouped / "teams" / "acme-web-developers.yaml"
            team_file.write_text(team_file.read_text().replace(
                "idp_group: Acme Web Developers\n", "idp_group: Acme Web Developers (contractors)\n"))
            mapping = 'github_emu_group_mapping.this["acme-web-developers"]'

            def relink(fake):
                fake.link_team_group({"slug": "acme-web-developers"}, {}, {"group_id": 103})

            def writes_nothing(plan):
                return [f"{c['address']}: {', '.join(c['change']['actions'])} (the record should change nothing)"
                        for c in plan.get("resource_changes", []) if c["change"]["actions"] not in (["no-op"], ["read"])]

            def imported(plan):
                found = [c for c in plan.get("resource_changes", []) if c["address"] == mapping and c["change"].get("importing")]
                return writes_nothing(plan) + ([] if found else [f"{mapping} is not imported"])

            def relinked(fake):
                gid = fake.team_groups.get("acme-web-developers")
                return [] if gid == 103 else [f"team acme-web-developers is linked to group {gid}, not 103"]

            ok &= converge("identity-provider", None, {"active_members": seed["active_members"]}, seed, base_env,
                           root_name="identity", stages=[
                               {"label": "linked", "fixture": fixture, "expect": linked},
                               {"label": "group changed in GitHub, recorded with an import", "fixture": regrouped,
                                "github": relink, "stale": "group id mismatch: 103 != 101", "forget": [mapping],
                                "imports": f'import {{\n  to = {mapping}\n  id = "103:acme-web-developers"\n}}\n',
                                "planned": imported, "gate": True, "expect": relinked},
                               {"label": "import block removed", "fixture": regrouped, "planned": writes_nothing, "gate": True,
                                "expect": relinked},
                           ])

        if "team-sync" in selected:
            # Team synchronization: the member files make the members, and GitHub fills one team from two groups.
            fixture = TERRAFORM / "tests" / "fixtures" / "team-sync"
            files = read_fixture(fixture, yaml_env)
            seed = seed_from(files)
            seed["teams"] = []  # identity creates them
            seed["users"].append({"login": "example-outsider", "id": 1201})  # in a group, not in the organisation
            synced = {t["slug"]: t["team_sync_groups"] for f, t in files.items() if f.startswith("teams/") and t.get("team_sync_groups")}
            group_ids = sorted(g["id"] for groups in synced.values() for g in groups)
            members_of = [["example-qa-1"], ["Example-Mixed-Case", "example-outsider"]]
            seed["sync_groups"] = [{"group_id": gid, "members": members} for gid, members in zip(group_ids, members_of)]

            def mapped(fake):
                problems = []
                for slug, wanted in sorted(synced.items()):
                    want = sorted((g["id"], g["name"], g["description"]) for g in wanted)
                    got = sorted((g["group_id"], g["group_name"], g["group_description"]) for g in fake.team_sync.get(slug, []))
                    if got != want:
                        problems.append(f"team {slug} is linked to {got}, not {want}")
                    if sorted(fake.team_members[slug]) != ["example-mixed-case", "example-qa-1"]:
                        problems.append(f"team {slug} has {sorted(fake.team_members[slug])}, not its groups' organisation members")
                problems += [f"{method} {path}: a synchronized team's membership is written" for method, path in fake.requests
                             if method != "GET" and any(f"/teams/{slug}/memberships/" in path for slug in synced)]
                if not any(method == "PUT" and "/memberships/" in path and "/teams/" not in path for method, path in fake.requests):
                    problems.append("no organisation membership was written: the member files are the membership")
                if not [s for s in fake.team_members if s not in synced and fake.team_members[s]]:
                    problems.append("no other team has members from the member files")
                return problems

            ok &= converge("team-sync", fixture, {"active_members": seed["active_members"]}, seed, base_env,
                           expect=mapped, root_name="identity")

        if "team-sync-move" in selected:
            # A team moves from the member files to its groups, and back. Moving to the groups, the apply removes the team's
            # members (github_team_members) before it links the groups: GitHub refuses a change to a synchronized team's
            # members. The fake answers each member removal slowly, so without that order (depends_on in
            # terraform/identity/main.tf) the link is made first and the removals are refused. Back to the member files, an
            # Owner clears the groups in GitHub first (team-changes.md#change-a-teams-groups); the plan then removes a link
            # that holds no group, which the gate passes, and fills the team from the member files again.
            fixture = TERRAFORM / "tests" / "fixtures" / "team-sync"
            files = read_fixture(fixture, yaml_env)
            seed = seed_from(files)
            seed["teams"] = []
            qa = next(t for f, t in files.items() if f == "teams/acme-web-qa.yaml")
            group_ids = sorted(g["id"] for g in qa["team_sync_groups"])
            seed["sync_groups"] = [{"group_id": gid, "members": members}
                                   for gid, members in zip(group_ids, [["example-qa-1"], ["Example-Mixed-Case"]])]
            testers = {"group_id": "0c5e8b7a-1d2f-4e3a-9b8c-7d6e5f4a3b2c", "group_name": "Acme Web QA (testers)",
                       "group_description": "Testers"}
            seed["sync_groups"].append({"group_id": testers["group_id"], "members": ["example-qa-1"]})
            from_files = Path(temp, "team-sync-from-files")
            shutil.copytree(fixture, from_files)
            team_file = from_files / "teams" / "acme-web-qa.yaml"
            team_file.write_text(team_file.read_text().split("team_sync_groups:")[0])
            for login in ("example-qa-1", "Example-Mixed-Case"):
                member_file = from_files / "members" / f"{login}.yaml"
                text = member_file.read_text()
                member_file.write_text(text + "  acme-web-qa: member\n" if "teams:" in text else text + "teams:\n  acme-web-qa: member\n")
            # The groups changed in GitHub (one group swapped for another), and the file that records them.
            regrouped = Path(temp, "team-sync-regrouped")
            shutil.copytree(fixture, regrouped)
            team_file = regrouped / "teams" / "acme-web-qa.yaml"
            kept = next(g for g in qa["team_sync_groups"] if g["description"])
            team_file.write_text(team_file.read_text().split("team_sync_groups:")[0] + "team_sync_groups:\n" + "".join(
                f'  - id: {g["id"]}\n    name: {g["name"]}\n    description: {g["description"]}\n'
                for g in (kept, {"id": testers["group_id"], "name": testers["group_name"], "description": testers["group_description"]})))
            member_path = "/teams/acme-web-qa/memberships/"
            mapping = 'github_team_sync_group_mapping.this["acme-web-qa"]'

            def members_from_files(fake):
                got = sorted(fake.team_members["acme-web-qa"])
                problems = [] if got == ["example-mixed-case", "example-qa-1"] else [f"team acme-web-qa has {got}"]
                return problems + ([f"team acme-web-qa is still linked to {fake.team_sync['acme-web-qa']}"]
                                   if fake.team_sync.get("acme-web-qa") else [])

            def moves(plan):
                actions = {c["address"]: c["change"]["actions"] for c in plan.get("resource_changes", [])}
                want = {'github_team_members.this["acme-web-qa"]': ["delete"], mapping: ["create"]}
                return [f"{a}: planned {actions.get(a)}, not {w}" for a, w in want.items() if actions.get(a) != w]

            def linked_after_removals(fake):
                problems = []
                if sorted(g["group_id"] for g in fake.team_sync.get("acme-web-qa", [])) != group_ids:
                    problems.append(f"team acme-web-qa is linked to {fake.team_sync.get('acme-web-qa')}")
                if sorted(fake.team_members["acme-web-qa"]) != ["example-mixed-case", "example-qa-1"]:
                    problems.append(f"team acme-web-qa has {sorted(fake.team_members['acme-web-qa'])}, not its groups' members")
                writes = [(m, p) for m, p in fake.requests if m != "GET" and ("/teams/acme-web-qa/" in p)]
                link = [i for i, (m, p) in enumerate(writes) if p.endswith("/team-sync/group-mappings")]
                removals = [i for i, (m, p) in enumerate(writes) if m == "DELETE" and member_path in p]
                if link and removals and max(removals) > link[-1]:
                    problems.append("a member was removed after the groups were linked")
                return problems

            def swap(fake):
                fake.set_sync_groups({"slug": "acme-web-qa"}, {}, {"groups": [
                    {"group_id": kept["id"], "group_name": kept["name"], "group_description": kept["description"]}, testers]})

            def writes_nothing(plan):
                return [f"{c['address']}: {', '.join(c['change']['actions'])} (the record should change nothing)"
                        for c in plan.get("resource_changes", []) if c["change"]["actions"] not in (["no-op"], ["read"])]

            def swapped(fake):
                got = sorted(g["group_id"] for g in fake.team_sync.get("acme-web-qa", []))
                return [] if got == sorted([kept["id"], testers["group_id"]]) else [f"team acme-web-qa is linked to {got}"]

            def clear(fake):
                fake.set_sync_groups({"slug": "acme-web-qa"}, {}, {"groups": []})

            def back(plan):
                actions = {c["address"]: (c["change"]["actions"], c["change"].get("before")) for c in plan.get("resource_changes", [])}
                got = actions.get(mapping)
                problems = [] if got and got[0] == ["delete"] and not got[1].get("group") else \
                    [f"{mapping}: planned {got}, not the removal of a link that holds no group"]
                if (actions.get('github_team_members.this["acme-web-qa"]') or [None])[0] != ["create"]:
                    problems.append("the team's members are not created from the member files")
                return problems

            ok &= converge("team-sync-move", None, {"active_members": seed["active_members"]}, seed, base_env,
                           root_name="identity", stages=[
                               {"label": "from member files", "fixture": from_files, "expect": members_from_files},
                               {"label": "moved to its groups", "fixture": fixture, "planned": moves, "gate": True,
                                "slow": [("DELETE", member_path, 1.5)], "expect": linked_after_removals},
                               {"label": "groups changed in GitHub, recorded", "fixture": regrouped, "github": swap,
                                "planned": writes_nothing, "gate": True, "expect": swapped},
                               {"label": "groups cleared in GitHub, back to member files", "fixture": from_files,
                                "github": clear, "planned": back, "gate": True, "expect": members_from_files},
                           ])

        if "repos" in selected:
            fixture = TERRAFORM / "repos" / "tests" / "fixtures" / "converge"
            files = read_fixture(fixture, yaml_env)
            seed = seed_from(files)
            seed["repos"] = [{"name": files["template-repository.yaml"]["repository"], "is_template": True}]
            ok &= converge("repos", fixture, {"live_environments": [], "live_deployment_policies": {}}, seed, base_env)

    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
