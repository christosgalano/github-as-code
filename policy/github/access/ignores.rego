package github.access

# Known debt: problems that are listed and so do not block. Loaded as data; empty means nothing is ignored.
default ignores := []

ignores := data.ignores.access

# A problem message is "<rule>: <subject>". An ignore matches the whole message, so a problem that changes (a higher
# permission, another repository) is a new problem and blocks.
matches(msg, ignore) if msg == sprintf("%s: %s", [ignore.rule, ignore.subject])

ignored(msg) if {
	some ignore in ignores
	matches(msg, ignore)
}

# METADATA
# title: A problem that is not ignored blocks.
# description: Problems found by the rules above block the change unless they are listed as known debt in data.ignores.access.
deny contains msg if {
	some msg in problem
	not ignored(msg)
}

# METADATA
# title: Ignored problems are still shown.
# description: Advisory. Known debt does not block, but it is not forgotten.
warn contains msg if {
	some problem_msg in problem
	ignored(problem_msg)
	msg := sprintf("ignored (known debt): %s", [problem_msg])
}

# METADATA
# title: An ignore that matches nothing comes off the list.
# description: Advisory. The list only shrinks, so an ignore whose problem is gone is removed.
warn contains msg if {
	some ignore in ignores
	not problem_matches(ignore)
	msg := sprintf("stale ignore, remove it: %s %s", [ignore.rule, ignore.subject])
}

# Whether some problem message belongs to the ignore's rule and subject.
problem_matches(ignore) if {
	some msg in problem
	matches(msg, ignore)
}
