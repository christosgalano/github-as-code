# A rule that looks across files, for conftest --combine.
package fixture.combined

deny contains msg if {
	some i, j
	i < j
	input[i].contents.name == input[j].contents.name
	msg := sprintf("name %s is used twice", [input[i].contents.name])
}
