# Must not compile: `default_now` on a column that is not a `Sql.Timestamp`.
# Control: tests/must-compile/default_now_not_timestamp.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Event : { id : I64, name : Str, at : Sql.Timestamp }

NewEvent : { name : Str, at ?: Sql.Timestamp }

events : Sql.Table(Pg, Event, NewEvent)
events = Sql.table("events")

schema : List(Sql.Defined(Pg))
schema = [events.define().identity(|e| e.id).default_now(|e| e.name).done()]

main! = |_args| Ok({})
