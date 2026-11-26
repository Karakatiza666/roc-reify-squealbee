# A running basic-webserver app with PostgreSQL (05 §15 Phase 11, 03 R101):
# each handler makes its own `Conn` through `PgServer`. tests/http_pg.py sends
# the requests; scripts/e2e.sh postgres starts and stops the server.
#
# | Path | What the handler does |
# | --- | --- |
# | /close | Reads, then `close!`: 200 |
# | /early | Reads, then returns with no `close!`: 200 |
# | /login | Connects as a role that does not exist: 200 with the error |
# | /txerr | A unique violation inside `transaction!`, returned as the handler's error: 500 |
# | /crash | A Roc `crash` while the `Conn` is held |
# | /hold?ms | Connects, waits `ms`, reads, `close!`: 200 with the time it connected |
# | /pair?tag | A REPEATABLE READ transaction that writes `tag`, waits 500 ms and reads what it sees: 200 with the owners, the time after the write and the time before `COMMIT` |
# | /now | The time: 200 |
#
# A connect error is 503 when it names `CapacityExhausted` (03 R96), else 500.
#
#   PGHOST=127.0.0.1 PGPORT=55441 HTTP_PORT=55443 roc examples/e2e/serve_pg.roc
app [Context, program] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
	server_sql: "../../adapters/basic-webserver/main.roc",
	sql: "../../src/main.roc",
}

import pf.Env
import pf.OsStr
import pf.Server
import pf.Sleep
import pf.Stdout
import pf.UnixTime
import http.Response
import sql.Sql
import sql.Postgres
import server_sql.PgServer

Pg : Postgres.Db({})

Visit : { id : I64, owner : Str }

NewVisit : { owner : Str }

## Only plain data: a `Conn` is never kept in the context (03 R93).
Context : { pg : PgServer.Config }

program = { init!, respond!, shutdown! }

visits : Sql.Table(Pg, Visit, NewVisit)
visits = Sql.table("visits")

schema : List(Sql.Defined(Pg))
schema = [visits.define().identity(|v| v.id).unique(|v| v.owner).done()]

add : Str -> Sql.Prepared(Pg, Sql.Written)
add = |owner| Sql.insert(visits, { owner: owner }).ready()

owners : {} -> Sql.Prepared(Pg, List(Str))
owners = |{}| Sql.from(visits).order_by(|v| v.owner, Asc).select(|v| v.owner).ready()

init! = || {
	env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
	base : PgServer.Config
	base = {
		host: env!("PGHOST", "127.0.0.1"),
		port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
		user: env!("PGUSER", "postgres"),
		database: "postgres",
		password: env!("PGPASSWORD", ""),
	}
	admin = (PgServer.driver(base).acquire!)({}) ? |e| Exit(say!("cannot connect: ${Str.inspect(e)}", 2))
	for text in ["DROP DATABASE IF EXISTS sqlb_ws_http", "CREATE DATABASE sqlb_ws_http"] {
		_ = (admin.execute!)({ sql: text, params: [], columns: [], returns_rows: Bool.False }) ? |e| Exit(say!("${text}: ${Str.inspect(e)}", 2))
	}
	(admin.release!)({})
	pg = { ..base, database: "sqlb_ws_http" }
	conn : Sql.Conn(Pg)
	conn = Sql.connect!(PgServer.driver(pg)) ? |e| Exit(say!("cannot connect: ${Str.inspect(e)}", 2))
	_ = conn.run!(Sql.create(schema)) ? |e| Exit(say!("cannot create the table: ${Str.inspect(e)}", 2))
	conn.close!()
	port = U16.from_str(env!("HTTP_PORT", "55443")) ?? 55443
	config =
		Server.default_config
			.with_listen({ host: "127.0.0.1", port })
			.with_limits({ max_connections: 256, max_handlers: 80, max_queued_handlers: 64 })
	_ = Stdout.line!("listening on 127.0.0.1:${port.to_str()}")
	Ok({ config, context: { pg } })
}

respond! = |request, context| {
	(path, query) =
		match request.target() {
			Resource({ raw_path, raw_query: Present(q) }) => (raw_path, q)
			Resource({ raw_path, .. }) => (raw_path, "")
			_ => ("", "")
		}
	match path {
		"/close" => {
			conn = match connect!(context.pg) {
				Ok(c) => c
				Err(e) => return refused(e)
			}
			seen = conn.run!(owners({}))
			conn.close!()
			text(200, "read ${Str.inspect(seen.map_ok(|o| o.len()))}")
		}
		"/early" => {
			conn = match connect!(context.pg) {
				Ok(c) => c
				Err(e) => return refused(e)
			}
			seen = conn.run!(owners({}))
			# No close!: the Conn goes when the handler ends.
			text(200, "read ${Str.inspect(seen.map_ok(|o| o.len()))}")
		}
		"/login" =>
			match connect!({ ..context.pg, user: "sqlb_no_such_role" }) {
				Ok(conn) => {
					conn.close!()
					text(500, "a role that does not exist logged in")
				}
				Err(e) => text(200, "refused: ${Str.inspect(e)}")
			}
		"/txerr" => {
			conn = match connect!(context.pg) {
				Ok(c) => c
				Err(e) => return refused(e)
			}
			done = conn.transaction!(
				{},
				|tx| {
					_ = tx.run!(add("dup")).map_err(|e| Db(e))?
					tx.run!(add("dup")).map_err(|e| Db(e))
				},
			)
			match done {
				Ok(_) => text(200, "no error")
				Err(e) => Err(ServerErr("the transaction failed: ${Str.inspect(e)}"))
			}
		}
		"/crash" => {
			conn = match connect!(context.pg) {
				Ok(c) => c
				Err(e) => return refused(e)
			}
			seen = conn.run!(owners({}))
			if seen.is_ok() {
				crash "a crash while the Conn is held"
			}
			text(500, "no crash: ${Str.inspect(seen.map_ok(|o| o.len()))}")
		}
		"/hold" => {
			conn = match connect!(context.pg) {
				Ok(c) => c
				Err(e) => return refused(e)
			}
			at = UnixTime.now!().nanos_since_epoch()
			Sleep.millis!(U64.from_str(query) ?? 3000)
			seen = conn.run!(owners({}))
			conn.close!()
			match seen {
				Ok(_) => text(200, at.to_str())
				Err(e) => text(500, Str.inspect(e))
			}
		}
		"/pair" => {
			conn = match connect!(context.pg) {
				Ok(c) => c
				Err(e) => return refused(e)
			}
			# REPEATABLE READ: the snapshot is taken at the insert, so a row the
			# other handler commits later is not seen.
			seen = conn.transaction!(
				{ isolation: RepeatableRead },
				|tx| {
					_ = tx.run!(add(query)).map_err(|e| Db(e))?
					inserted = UnixTime.now!().nanos_since_epoch()
					Sleep.millis!(500)
					names = tx.run!(owners({})).map_err(|e| Db(e))?
					Ok((names, inserted, UnixTime.now!().nanos_since_epoch()))
				},
			)
			conn.close!()
			match seen {
				Ok((names, inserted, read)) => text(200, "${Str.join_with(names.keep_if(|n| n.starts_with("pair-")), ",")} ${inserted.to_str()} ${read.to_str()}")
				Err(e) => text(500, Str.inspect(e))
			}
		}
		"/now" => text(200, UnixTime.now!().nanos_since_epoch().to_str())
		_ => text(404, "no such path")
	}
}

connect! : PgServer.Config => Try(Sql.Conn(Pg), Sql.Error)
connect! = |config| Sql.connect!(PgServer.driver(config))

## 503 when the platform's 64 streams are in use (03 R96), else 500.
refused : Sql.Error -> Try(Server.Outcome, _)
refused = |e| {
	why = Str.inspect(e)
	text(if (why.contains("CapacityExhausted")) 503 else 500, why)
}

text : U16, Str -> Try(Server.Outcome, _)
text = |status, body| Ok(Server.respond(Response.from_status(status).with_body(body.to_utf8())))

say! : Str, I64 => I64
say! = |line, code| {
	_ = Stdout.line!(line)
	code
}

shutdown! = |_reason, _context| Ok({})
