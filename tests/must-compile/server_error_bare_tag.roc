# Control of tests/must-not-compile/server_error_bare_tag.roc: the 0.0.2
# forms, a record pattern with `..` and a class with its payload.
app [] { sql: "../../src/main.roc" }

import sql.Sql

taken : Sql.Error -> Str
taken = |e| match e {
	Server(Unique({ constraint, .. })) => "taken: ${constraint}"
	_ => "other"
}

missing : Sql.Error -> Str
missing = |e| match e {
	Server(ForeignKey(_)) => "no such row"
	_ => "other"
}

expect taken(NotFound) == "other"
expect missing(NotFound) == "other"

main! = |_args| Ok({})
