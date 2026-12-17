#!/usr/bin/env bash
# Tests scripts/hygiene-live.py (and the --json mode of scripts/stale-repos.sh it runs) against a stub `gh` and made-up files, so
# nothing talks to GitHub: each live check finds what differs, whatever the case of a name, every list is read with --paginate
# across pages, a refused read (403) makes its section "Not read" and never "None.", an empty or short repository list is not
# read and fails the report, a failure other than a 4xx is tried again, a rate limit or the end of the run's time stops the
# calls, a check that stops on its own error could not run, a section that does not apply is left out, and a name read from
# GitHub cannot inject Markdown into the rendered report (scripts/hygiene-render.py), whose verdict this also tests.
# Needs python3, jq and conftest.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config/repos" "$tmp/config/members" "$tmp/config/externals" "$tmp/config/ignored-teams" \
  "$tmp/config/org/properties" "$tmp/data"

cat >"$tmp/config/repos/app-api.yaml" <<'YAML'
name: app-api
team: web-devs
access:
  Web-Devs: push
  platform: admin
  auditors: security-auditor
users:
  vendor-a: pull
properties:
  owner_team: web-devs
environments:
  staging:
    allow_self_review: true
  prod-eu:
    allow_self_review: true
  dev: {}
YAML
printf 'name: old-tool\nteam: leads\naccess:\n  leads: push\nproperties:\n  owner_team: leads\n' >"$tmp/config/repos/old-tool.yaml"
printf 'name: gone\narchived: true\nenvironments:\n  prod:\n    allow_self_review: true\n' >"$tmp/config/repos/gone.yaml"
printf 'login: alice\nteams:\n  web-devs: member\n' >"$tmp/config/members/alice.yaml"
printf 'login: bob\n' >"$tmp/config/members/bob.yaml"
printf 'login: vendor-a\n' >"$tmp/config/externals/vendor-a.yaml"
printf 'slug: security\n' >"$tmp/config/ignored-teams/security.yaml"
printf 'organization:\n  membership: files\n' >"$tmp/config/org/organization.yaml"
printf 'type: string\n' >"$tmp/config/org/properties/owner_team.yaml"
printf 'owners:\n  logins: [Alice, carol]\n' >"$tmp/data/owners.yaml"
printf 'naming:\n  production_environments: [prod, production]\n' >"$tmp/data/naming.yaml"

# The stub organisation `ok-org`: its repositories come in two pages, and only --paginate reads the second. `deny-org` refuses the
# teams of one repository; `blind-org` refuses the repository list; `empty-org` lists none; `short-org` lists fewer than its public
# count; `odd-org` answers the outside collaborators with something that is no list of people; `rate-org` is rate limited on the
# teams; `slow-org` answers the properties too slowly. Each call is logged to $CALLS; the first call for one repository's properties
# fails with a 502 (once per $CALLS). A --jq filter is applied with jq.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env python3
import json, os, re, subprocess, sys
args = sys.argv[1:]
assert args[0] == "api", args
path, flags, jq = None, set(), None
i = 1
while i < len(args):
    if args[i] == "--jq":
        jq = args[i + 1]; i += 2; continue
    if args[i].startswith("--"):
        flags.add(args[i])
    else:
        path = args[i]
    i += 1
with open(os.environ["CALLS"], "a") as f:
    f.write(f"{path} {' '.join(sorted(flags))}\n")
org = path.split("/")[1]
def refuse():
    print("gh: Resource not accessible by integration (HTTP 403)", file=sys.stderr)
    sys.exit(1)
if org == "blind-org" and path.startswith("orgs/blind-org/repos"):
    refuse()
if org == "deny-org" and path.endswith("/Old-Tool/teams?per_page=100"):
    refuse()
if org == "rate-org" and "/teams" in path:
    print("gh: API rate limit exceeded for installation ID 1. (HTTP 403)", file=sys.stderr)
    sys.exit(1)
if org == "slow-org" and path.endswith("/properties/values"):
    import time; time.sleep(3)
if path.endswith("/no-file/properties/values") and not os.path.exists(os.environ["CALLS"] + ".flaky"):
    open(os.environ["CALLS"] + ".flaky", "w").close()
    print("gh: Bad Gateway (HTTP 502)", file=sys.stderr)
    sys.exit(1)
evil = "evil`<b>x</b>@root\n# injected"
P = re.sub(r"^(orgs|repos)/[^/]+", r"\1/O", path)
pages = {
    "orgs/O/repos?type=all&per_page=100": [
        [{"name": "app-api", "archived": False, "pushed_at": "2026-12-01T00:00:00Z", "visibility": "public",
          "security_and_analysis": {"secret_scanning": {"status": "enabled"},
                                    "secret_scanning_push_protection": {"status": "disabled"}}},
         {"name": "Old-Tool", "archived": False, "pushed_at": "2024-05-01T00:00:00Z", "visibility": "private",
          "security_and_analysis": ({"secret_scanning": {"status": "disabled"},
                                     "secret_scanning_push_protection": {"status": "disabled"}}
                                    if org != "blank-org" else None)}],
        [{"name": "no-file", "archived": False, "pushed_at": "2026-11-01T00:00:00Z", "visibility": "public",
          "security_and_analysis": {"secret_scanning": {"status": "disabled"}}},
         {"name": "gone", "archived": True, "pushed_at": "2020-01-01T00:00:00Z", "visibility": "public"}]],
    # GitHub sends a team's grant as `permission` (and `permissions`), with no role_name: a custom role is its name there.
    "repos/O/app-api/teams?per_page=100": [[{"slug": "web-devs", "permission": "maintain", "role_name": "maintain"},
                                             {"slug": "security", "role_name": "read"}, {"slug": "extra", "role_name": "triage"},
                                             {"slug": "auditors", "permission": "security-auditor",
                                              "permissions": {"pull": True, "push": False, "admin": False}},
                                             {"slug": "acme-ent:all-devs", "permission": "pull"}]],
    "repos/O/Old-Tool/teams?per_page=100": [[{"slug": "Leads", "permission": "push"}]],
    # A collaborator's role is the highest of all their grants: Vendor-A's admin comes from elsewhere, and is not compared.
    "repos/O/app-api/collaborators?affiliation=direct&per_page=100": [[{"login": "Vendor-A", "role_name": "admin"}],
                                                                       [{"login": "dave", "role_name": "write"}]],
    "repos/O/Old-Tool/collaborators?affiliation=direct&per_page=100": [[]],
    "orgs/O/outside_collaborators?per_page=100": [[{"login": "vendor-a"}], [{"login": evil}]],
    "orgs/O/members?role=admin&per_page=100": [[{"login": "alice"}, {"login": "eve"}]],
    "orgs/O/members": [[{"login": "alice"}]],
}
if org == "empty-org":
    pages["orgs/O/repos?type=all&per_page=100"] = [[]]
if org == "odd-org":
    pages["orgs/O/outside_collaborators?per_page=100"] = [["just-a-string"]]
single = {
    "repos/O/app-api/properties/values": [{"property_name": "owner_team", "value": "web-devs"}],
    "repos/O/Old-Tool/properties/values": [{"property_name": "owner_team", "value": None}],
    "repos/O/no-file/properties/values": [],
    "orgs/O": {"login": org, "public_repos": 10 if org == "short-org" else 2},
}
if P in single:
    out = single[P]
elif P in pages:
    got = pages[P] if "--paginate" in flags else pages[P][:1]
    if jq:
        for page in got:
            sys.stdout.write(subprocess.run(["jq", "-r", jq], input=json.dumps(page), capture_output=True, text=True, check=True).stdout)
        sys.exit(0)
    out = got if "--slurp" in flags else [x for page in got for x in page]
else:
    print("gh: Not Found (HTTP 404)", file=sys.stderr)
    sys.exit(1)
print(json.dumps(out))
STUB
chmod +x "$tmp/bin/gh"

status=0
check() { # name, wanted, got
  if [ "$2" != "$3" ]; then echo "hygiene-live test failed: $1 (wanted '$2', got '$3')"; status=1; fi
}
live() { # org, more arguments: runs the checks into $tmp/<org>.json
  : >"$tmp/calls"
  rm -f "$tmp/calls.flaky"
  CALLS="$tmp/calls" PATH="$tmp/bin:$PATH" NOW=1796601600 "$root/scripts/hygiene-live.py" --org "$1" --stale-days 180 \
    --config "$tmp/config" --policy-data "$tmp/data" "${@:2}" >"$tmp/$1.json"
}
state() { jq -r --arg id "$2" '.sections[] | select(.id == $id) | .state' "$tmp/$1.json"; } # org, section id
reason() { jq -c --arg id "$2" '.sections[] | select(.id == $id) | .reason' "$tmp/$1.json"; } # org, section id
render() { "$root/scripts/hygiene-render.py" --out "$tmp/body.md" "$@"; } # json files: the status; the body in $tmp/body.md
q() { jq -c "$2" "$tmp/$1.json"; } # org, filter
notes() { # org, section id: each finding as "name: note with args"
  jq -r --arg id "$2" '.sections[] | select(.id == $id) | .findings[] |
    "\(.name)" + (if .note then ": " + (.note | gsub("\\{(?<n>[0-9])\\}"; "<\(.n)>")) + " " + ((.args // []) | join("|")) else "" end)' \
    "$tmp/$1.json" | tr '\n' ';'
}

live ok-org
check "every section that applies, in order" \
  '["unmanaged","owner_team","direct_collaborators","outside_collaborators","team_grants","secret_protection","no_team","owners","self_review","stale"]' \
  "$(q ok-org '[.sections[].id]')"
check "a repository on the second page without a file" "no-file: no file in <0> config/repos/;" "$(notes ok-org unmanaged)"
check "every repository not archived was checked, across pages" "3" "$(q ok-org '.sections[0].checked')"
check "lists are read with --paginate" "" "$(grep -E '(repos|collaborators|teams|members)[?&]' "$tmp/calls" | grep -v -- '--paginate' || true)"
check "the owner_team property unset on GitHub; the file's value is named, whatever the case of the repository's name" \
  "no-file;Old-Tool: the file says <0> leads;" "$(notes ok-org owner_team)"
check "a 502 is tried once more, and the read counts" "2" "$(grep -c '/no-file/properties/values' "$tmp/calls")"
check "a direct grant not in the file, matched whatever the case; the role is not compared" \
  "app-api: <0> has a direct grant, not in the file dave;" "$(notes ok-org direct_collaborators)"
check "an outside collaborator with no file" 'evil`<b>x</b>@root;# injected: no file in <0> config/externals/;' \
  "$(notes ok-org outside_collaborators)"
check "team grants differ both ways; ignored teams are left out" \
  "app-api: <0> holds <1>, not in the file extra|triage;app-api: the file grants <0> <1>, GitHub has no grant platform|admin;app-api: <0> holds <1>, the file says <2> web-devs|maintain|push;" \
  "$(notes ok-org team_grants)"
check "team grants that match count as checked: a custom role, a mixed-case slug; no enterprise team" "5" \
  "$(q ok-org '.sections[] | select(.id == "team_grants") | .checked')"
check "a public repository with push protection off; a private one without secret_protection, no file or archived is left out" \
  "app-api: <0> is <1>, the file leaves it on push protection|disabled;" "$(notes ok-org secret_protection)"
check "each setting the file leaves on counts" "2" "$(q ok-org '.sections[] | select(.id == "secret_protection") | .checked')"
check "a member file with no team" "bob;" "$(notes ok-org no_team)"
check "Owners both ways, whatever the case" "eve: an Owner on GitHub, not in <0> owners.yaml;carol: in <0>, not an Owner on GitHub owners.yaml;" \
  "$(notes ok-org owners)"
check "self-review on production is a finding; archived repositories left out" "app-api: <0>, which looks like production prod-eu;" \
  "$(notes ok-org self_review)"
check "self-review off production is listed for information" '[{"name":"app-api","args":["staging"],"note":"{0}"}]' \
  "$(q ok-org '.sections[] | select(.id == "self_review") | .notes')"
check "a stale repository is listed for information, with its owner team from the files whatever the case" \
  '{"state":"clean","clean":"","notes":[{"name":"Old-Tool","note":"last push {0}, owner team {1}","args":["2024-05-01","leads"]}]}' \
  "$(q ok-org '.sections[] | select(.id == "stale") | {state, clean, notes}')"
check "the stale list counts the repositories not archived" "3" "$(q ok-org '.sections[] | select(.id == "stale") | .checked')"
check "nothing fails the report" "[]" "$(q ok-org '[.sections[] | select(.fails)]')"

# A refused read: the section is not read, says which call and how many, and is never clean.
live deny-org
check "a 403 on one repository's teams makes the section unreadable" '"unreadable"' "$(q deny-org '.sections[] | select(.id == "team_grants") | .state')"
check "with the call and the count as the reason" '{"text":"GitHub answered {1} to {0} (1 of 2 reads)","args":["GET /repos/{owner}/{repo}/teams","HTTP 403"]}' \
  "$(q deny-org '.sections[] | select(.id == "team_grants") | .reason')"
check "and no finding or clean text" "null" "$(q deny-org '.sections[] | select(.id == "team_grants") | .clean')"
check "the other sections still run" '"findings"' "$(q deny-org '.sections[] | select(.id == "direct_collaborators") | .state')"
check "a 403 is not tried again" "1" "$(grep -c '/Old-Tool/teams' "$tmp/calls")"

live blind-org
check "no repository list: every section that needs it is unreadable" \
  '{"unmanaged":"unreadable","owner_team":"unreadable","direct_collaborators":"unreadable","team_grants":"unreadable","stale":"unreadable"}' \
  "$(q blind-org '[.sections[] | select(.id | IN("unmanaged","owner_team","direct_collaborators","team_grants","stale")) | {(.id): .state}] | add')"
check "the stale list says why" '["GET /orgs/{org}/repos","HTTP 403"]' "$(q blind-org '.sections[] | select(.id == "stale") | .reason.args')"
check "the Owners are still read" '"findings"' "$(q blind-org '.sections[] | select(.id == "owners") | .state')"
check "no repository list fails the report, once" '[{"id":"unmanaged","why":"the repository list could not be read"}]' \
  "$(q blind-org '[.sections[] | select(.fails) | {id, why}]')"
check "and the rendered verdict says so" "fail" "$(render "$tmp/blind-org.json")"
check "in its words" "**Failed**: the repository list could not be read. This needs action." "$(head -n 1 "$tmp/body.md")"

# An empty list is the token not seeing the repositories, never an organisation with nothing to check; stale-repos.sh says so too.
live empty-org
check "an empty repository list is not read, and fails the report" "unreadable true" "$(state empty-org unmanaged) $(q empty-org '.sections[0].fails')"
check "saying why" '{"text":"GitHub answered an empty list to {0}: the token cannot see the repositories","args":["GET /orgs/{org}/repos","[]"]}' \
  "$(reason empty-org unmanaged)"
check "every section that needs the list is not read" "unreadable unreadable unreadable" \
  "$(state empty-org owner_team) $(state empty-org direct_collaborators) $(state empty-org team_grants)"
check "the stale list is not read either: stale-repos.sh refuses an empty list" \
  'unreadable ["GET /orgs/{org}/repos","stale-repos: the repository list of empty-org is empty: the token cannot see them"]' \
  "$(state empty-org stale) $(q empty-org '.sections[] | select(.id == "stale") | .reason.args')"
live short-org
check "a list shorter than the public count is not read" \
  '{"text":"{0} listed {1} repositories, fewer than the organisation'"'"'s {2} public ones: the list is cut short","args":["GET /orgs/{org}/repos","4","10"]}' \
  "$(reason short-org unmanaged)"

# A rate limit stops every later call; what is left says so.
live rate-org
check "a rate limit makes the section not read, rate limited" '{"text":"rate limited: GitHub answered {1} to {0} (2 of 2 reads)","args":["GET /repos/{owner}/{repo}/teams","HTTP 403"]}' \
  "$(reason rate-org team_grants)"
check "the sections after it are rate limited without a call" '"rate limited: GitHub answered {1} to {0}" ["GET /orgs/{org}/members","a rate limit earlier in the run"]' \
  "$(q rate-org '.sections[] | select(.id == "owners") | .reason.text') $(q rate-org '.sections[] | select(.id == "owners") | .reason.args')"
check "no call after the rate limit" "" "$(grep -F 'members?role=admin' "$tmp/calls" || true)"
check "the stale list too" "unreadable" "$(state rate-org stale)"
render "$tmp/rate-org.json" >/dev/null
grep -qF 'Not read: rate limited: GitHub answered `HTTP 403` to `GET /repos/{owner}/{repo}/teams` (2 of 2 reads)' "$tmp/body.md" ||
  { echo "hygiene-live test failed: the rate-limited line"; grep -F 'Not read' "$tmp/body.md"; status=1; }

# A call with no answer in --call-timeout is tried once more; after --max-seconds no call is made.
live slow-org --max-seconds 2 --call-timeout 1
check "a call that does not answer is not read" '["GET /repos/{owner}/{repo}/properties/values","no answer in 1 seconds"]' \
  "$(q slow-org '.sections[] | select(.id == "owner_team") | .reason.args')"
check "the calls after the run's time are out of time" '"out of time: the live checks stop reading after {2} seconds, and {0} was not read"' \
  "$(q slow-org '.sections[] | select(.id == "owners") | .reason.text')"

# A check that stops on its own error could not run; the report fails.
live odd-org
check "an answer the check cannot use: could not run" "failed" "$(state odd-org outside_collaborators)"
check "with the error" '"the check stopped: {0}"' "$(q odd-org '.sections[] | select(.id == "outside_collaborators") | .reason.text')"
check "it fails the report" "fail" "$(render "$tmp/odd-org.json")"
grep -qF 'Could not run: the check stopped: `AttributeError' "$tmp/body.md" ||
  { echo "hygiene-live test failed: the could-not-run line"; grep -F 'Could not run' "$tmp/body.md"; status=1; }

# With Secret Protection every repository with a file is checked; a setting the file turns off is not; a token that is not sent
# security_and_analysis leaves the section not read, never clean.
printf 'organization:\n  membership: files\n  secret_protection: true\n' >"$tmp/config/org/organization.yaml"
printf 'name: old-tool\nteam: leads\naccess:\n  leads: push\nproperties:\n  owner_team: leads\nsettings:\n  push_protection: false\n' \
  >"$tmp/config/repos/old-tool.yaml"
live ok-org
check "with secret_protection a private repository is checked too, as its file says" \
  "app-api: <0> is <1>, the file leaves it on push protection|disabled;Old-Tool: <0> is <1>, the file leaves it on secret scanning|disabled;" \
  "$(notes ok-org secret_protection)"
live blank-org
check "no security_and_analysis in the answer: not read" '"unreadable"' "$(q blank-org '.sections[] | select(.id == "secret_protection") | .state')"
check "saying for which" '{"text":"{0} sent no {1} for {3} repositories, {2} first: the token cannot read it","args":["GET /orgs/{org}/repos","security_and_analysis","Old-Tool","1"]}' \
  "$(reason blank-org secret_protection)"
printf 'organization:\n  membership: files\n' >"$tmp/config/org/organization.yaml"
printf 'name: old-tool\nteam: leads\naccess:\n  leads: push\nproperties:\n  owner_team: leads\n' >"$tmp/config/repos/old-tool.yaml"

# A section that does not apply is left out: no owner_team property, membership from an identity provider.
rm "$tmp/config/org/properties/owner_team.yaml"
printf 'organization:\n  membership: identity-provider\n' >"$tmp/config/org/organization.yaml"
live ok-org
check "no owner_team property and no member files: those sections are left out" "[]" \
  "$(q ok-org '[.sections[].id | select(. == "owner_team" or . == "no_team")]')"
printf 'organization:\n  membership: files\n  team_sync: true\n' >"$tmp/config/org/organization.yaml"
live ok-org
check "with team_sync a member's teams are not all in the files: no section" "[]" "$(q ok-org '[.sections[].id | select(. == "no_team")]')"

# Files that cannot be read stop it with nothing on stdout.
printf 'name: [broken\n' >"$tmp/config/repos/broken.yaml"
code=0
CALLS="$tmp/calls" PATH="$tmp/bin:$PATH" "$root/scripts/hygiene-live.py" --org ok-org --config "$tmp/config" --policy-data "$tmp/data" \
  >"$tmp/out" 2>/dev/null || code=$?
check "files that cannot be read exit 2" "2" "$code"
check "with nothing on stdout" "" "$(cat "$tmp/out")"
rm "$tmp/config/repos/broken.yaml"

# Rendered, a name read from GitHub stays inside its code span: no HTML, heading or mention gets through.
live deny-org
"$root/scripts/hygiene-render.py" --run-url https://example.test/run "$tmp/deny-org.json" >"$tmp/body.md"
grep -qF -- "- \`evil'<b>x</b>@root # injected\`: no file in \`config/externals/\`" "$tmp/body.md" ||
  { echo "hygiene-live test failed: the injected login is not one code span"; grep -F evil "$tmp/body.md"; status=1; }
grep -q '^# injected' "$tmp/body.md" && { echo "hygiene-live test failed: a name started a heading"; status=1; }
grep -qF 'Not read: GitHub answered `HTTP 403` to `GET /repos/{owner}/{repo}/teams` (1 of 2 reads)' "$tmp/body.md" ||
  { echo "hygiene-live test failed: the unreadable section's line"; grep -F 'Not read' "$tmp/body.md"; status=1; }

# The verdict: a report whose only trouble is sections not read needs a look; notes never change it.
cat >"$tmp/unread.json" <<'JSON'
{"sections": [
 {"id": "a", "title": "Owners", "state": "unreadable", "checked": 0, "reason": {"text": "GitHub answered {1} to {0}", "args": ["x", "HTTP 403"]}},
 {"id": "b", "title": "Team grants", "state": "unreadable", "checked": 0, "reason": "the token cannot read it"},
 {"id": "c", "title": "Stale repositories", "state": "clean", "checked": 3, "clean": "None.",
  "notes": [{"name": "old", "note": "last push {0}", "args": ["2024-01-01"]}]}]}
JSON
check "a report with only sections not read needs a look" "warn" "$(render "$tmp/unread.json")"
check "naming them" "**Needs a look**: Owners and Team grants could not be read." "$(head -n 1 "$tmp/body.md")"
check "the notes are counted apart" "3 checked, 0 findings, 2 unreadable, 1 for information" "$(sed -n 2p "$tmp/body.md")"
grep -qF -- "For information, not counted as findings (1):" "$tmp/body.md" && grep -qF -- '- `old`: last push `2024-01-01`' "$tmp/body.md" ||
  { echo "hygiene-live test failed: the notes are listed"; status=1; }
jq '.sections |= map(select(.id == "c"))' "$tmp/unread.json" >"$tmp/notes-only.json"
check "notes alone pass" "pass" "$(render "$tmp/notes-only.json")"

# Plain text in a note or a reason: Markdown and HTML escaped, and @ and # make no mention or issue link.
cat >"$tmp/text.json" <<'JSON'
{"sections": [{"id": "t", "title": "Text", "state": "findings", "checked": 1,
  "findings": [{"name": "n", "note": "*b* _i_ [l](u) <b>x</b> & a|b ~s~ \\ @team #12 {0}", "args": ["@arg #1"]}]}]}
JSON
render "$tmp/text.json" >/dev/null
check "a note's words are escaped; an arg is a code span" \
  '- `n`: \*b\* \_i\_ \[l\](u) \<b\>x\</b\> &amp; a\|b \~s\~ \\ @&#8203;team #&#8203;12 `@arg #1`' "$(grep -F -- '- `n`' "$tmp/body.md")"

[ "$status" -eq 0 ] && echo "hygiene-live: each live check finds what differs across pages and cases, a refused, empty, rate-limited or late read is not read, and names cannot inject Markdown"
exit "$status"
