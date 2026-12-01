# Control of tests/must-not-compile/default_now_not_timestamp.roc: the
# clock default is on the `Sql.Timestamp` column.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Event : { id : I64, name : Str, at : Sql.Timestamp }

NewEvent : { name : Str, at ?: Sql.Timestamp }

events : Sql.Table(Pg, Event, NewEvent)
events = Sql.table("events")

schema : List(Sql.Defined(Pg))
schema = [events.define().identity(|e| e.id).default_now(|e| e.at).done()]

main! = |_args| Ok({})
