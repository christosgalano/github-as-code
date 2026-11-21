# METADATA
# scope: package
# description: |
#  The plan gate of the identity root: rules over its saved plan, as `terraform show -json` writes it. The plan job runs them before
#  the approval is asked, and on pull requests as a preview; a denial stops the run, so nothing is applied. They refuse what would
#  cut access far beyond the change that caused it. docs/operations/checks.md says what to do for each.
# entrypoint: true
package github.plan.identity

managed contains rc if {
	some rc in object.get(input, "resource_changes", [])
	rc.mode == "managed"
}

# The logins of the organisation's active members, as the plan job read them (the `active_members` variable).
active contains lower(login) if {
	some login in object.get(object.get(object.get(input, "variables", {}), "active_members", {}), "value", [])
}

# The teams this plan imports. A team created earlier while all its members were pending has no member list in state, and its
# first member's list is a real create on a later run; an imported team's list is not, because the live team has members.
teams_imported contains rc.index if {
	some rc in managed
	rc.type == "github_team"
	object.get(rc.change, "importing", null) != null
}

replaced(rc) if {
	"delete" in rc.change.actions
	"create" in rc.change.actions
}

# METADATA
# title: No team is replaced.
# description: |
#  A replaced team gets a new id: every repository grant, environment reviewer and organisation role that names it is gone until
#  repos applies again, and a CODEOWNERS line naming it stops counting.
deny contains msg if {
	some rc in managed
	rc.type == "github_team"
	replaced(rc)
	msg := sprintf("plan: team %s would be replaced (deleted, then created with a new id); change it in place, or rename it in GitHub first", [rc.index])
}

# METADATA
# title: No Owner leaves the organisation in a plan.
# description: |
#  Removing an Owner is two reviewed steps: first the role becomes member, then the membership goes. A plan that removes an Owner's
#  membership at once is refused.
deny contains msg if {
	some rc in managed
	rc.type == "github_membership"
	"delete" in rc.change.actions
	rc.change.before.role == "admin"
	msg := sprintf("plan: Owner %s would leave the organisation; make them a member in one pull request, then remove them in the next", [rc.change.before.username])
}

# METADATA
# title: No membership that exists is created.
# description: |
#  An active member is already in the organisation. Creating their membership means it is not in state: it needs an import (the
#  adoption). Creating it would invite them again, or change their role without the plan saying so.
deny contains msg if {
	some rc in managed
	rc.type == "github_membership"
	"create" in rc.change.actions
	not "delete" in rc.change.actions
	lower(rc.index) in active
	msg := sprintf("plan: %s is already a member, but the plan creates the membership; it needs an import block (adopt-the-organisation.md)", [rc.index])
}

# METADATA
# title: An imported team has its members imported too.
# description: |
#  A team's member list is authoritative. Created over an imported team (the list's import was left out), it replaces the team's
#  members, and the plan shows only the new list, not who is removed.
deny contains msg if {
	some rc in managed
	rc.type == "github_team_members"
	"create" in rc.change.actions
	not "delete" in rc.change.actions
	rc.index in teams_imported
	msg := sprintf("plan: team %s is imported but its member list is created; import the list too, so the plan shows who changes", [rc.index])
}
