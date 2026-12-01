# Must not compile: code written for 0.0.1 matches a server error's class
# without its payload (`Server(ForeignKey)`), or with a closed record pattern
# (`Unique({ constraint })`). Since 0.0.2 every class carries a record with
# `info` (03 R282), and a record pattern without `..` names every field, so
# both are type errors, never a silent miss.
# Control: tests/must-compile/server_error_bare_tag.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql

taken : Sql.Error -> Str
taken = |e| match e {
	Server(Unique({ constraint })) => "taken: ${constraint}"
	_ => "other"
}

missing : Sql.Error -> Str
missing = |e| match e {
	Server(ForeignKey) => "no such row"
	_ => "other"
}

expect taken(NotFound) == "other"
expect missing(NotFound) == "other"

main! = |_args| Ok({})
