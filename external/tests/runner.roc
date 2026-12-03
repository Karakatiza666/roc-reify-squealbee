# The run-time hooks of the plugin API (05 §7.4) through `Sql.connect!` and
# `run!`, on the toy dialect and a scripted driver: a plugin's `on_connect`
# statements after the dialect's, the tenant bound from the connection
# (`Tenancy.scoped`), a missing tenant refused before any statement is sent,
# and `transform_row` rewriting each row before decoding.
#
# The driver prints each request it gets, so the transcript is the golden
# file tests/expected/runner.txt.
# Run: roc tests/runner.roc
app [] { ext: "../src/main.roc", sql: "../../src/main.roc" }

import sql.Dialect
import sql.Sql
import ext.Tenancy
import ext.Toy

Note : { id : I64, tenant_id : I64, body : Str }

notes : Sql.Table(App, Note, Note)
notes = Sql.table("notes")

## Upper-cases each text cell of a result: a row transform, and a session statement.
shout : Dialect.Plugin
shout = {
	..Dialect.plugin("shout", "shout"),
	on_connect: ["PRAGMA shout = ON"],
	transform_row: [
		Dialect.RowTransform.from(
			|row| row.map(
				|c| match c.cell {
					Text(s) => { ..c, cell: Text(s.with_ascii_uppercased()) }
					_ => c
				},
			),
		),
	],
}

AppT :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Sql.config_with(Toy.spec, [Tenancy.plugin("tenant_id"), shout], [Sql.shape(notes)])

App : Sql.Db(AppT, Toy.Caps({ tenancy : {}, shout : {} }))

q_bodies : Sql.Prepared(App, List({ body : Str }))
q_bodies = Sql.from(notes).select(|n| { body: n.body }).ready()

param_text : Dialect.Param -> Str
param_text = |p| match p {
	Int(n) => n.to_str()
	Text(s) => "'${s}'"
	_ => Str.inspect(p)
}

execute! : Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
execute! = |req| {
	params = if (req.params.is_empty()) "" else " [${Str.join_with(req.params.map(param_text), ", ")}]"
	echo!("  > ${req.sql}${params}\n")
	rows = if (req.returns_rows) [[{ name: "body", cell: Text("a") }], [{ name: "body", cell: Text("c") }]] else []
	Ok({ rows, affected: 0, tag: "" })
}

driver : Dialect.Driver
driver = {
	acquire!: |{}| Ok({ execute!: execute!, begin!: |_| Ok({ execute!: execute! }), release!: |{}| echo!("  > (release)\n") }),
	shutdown!: |{}| {},
}

main! = |_args| {
	echo!("connect\n")
	conn = match Sql.connect!(driver) {
		Ok(c) => c
		Err(e) => {
			echo!("FAIL connect: ${Str.inspect(e)}\n")
			return Err(Exit(1))
		}
	}
	echo!("run on tenant 7\n")
	got = Tenancy.scoped(conn, 7).run!(q_bodies)
	echo!("  = ${Str.inspect(got)}\n")
	echo!("run with no tenant\n")
	missing = conn.run!(q_bodies)
	echo!("  = ${Str.inspect(missing.map_err(|Db(e)| e))}\n")
	conn.close!()
	ok = got == Ok([{ body: "A" }, { body: "C" }])
		and match missing {
			Err(Db(Bind(_))) => Bool.True
			_ => Bool.False
		}
	if ok {
		echo!("ok\n")
		Ok({})
	} else {
		echo!("FAIL\n")
		Err(Exit(1))
	}
}
