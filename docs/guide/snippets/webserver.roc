# A basic-webserver app with PostgreSQL: one `Conn` for each request.
#   PGPASSWORD=.. roc docs/guide/snippets/webserver.roc
app [Context, program] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
	server_sql: "../../../adapters/basic-webserver/main.roc",
	sql: "../../../src/main.roc",
}

import pf.Env
import pf.OsStr
import pf.Server
import pf.Stderr
import http.Response
import sql.Sql
import sql.Postgres
import server_sql.PgServer

Pg : Postgres.Db({})

Visit : { id : I64, owner : Str }

NewVisit : { owner : Str }

visits : Sql.Table(Pg, Visit, NewVisit)
visits = Sql.table("visits")

owners : {} -> Sql.Prepared(Pg, List(Str))
owners = |{}| Sql.from(visits).order_by(|v| v.owner, Asc).select(|v| v.owner).ready()

# snippet: context
## The context holds the config only: plain data. Never a `Conn`, and never
## a list of them: two handlers on one session mix their statements.
Context : { pg : PgServer.Config }

# snippet end: context

program = { init!, respond!, shutdown! }

# snippet: init
init! = || {
	pg : PgServer.Config
	pg = { host: "127.0.0.1", port: 5432, user: "app", database: "app", password: Env.var_str!(OsStr.from_str("PGPASSWORD")) ?? "" }
	# 80 handlers can run at once, so 64 requests that hold a `Conn` run
	# together, and the 65th gets HTTP 503 at once instead of a place in the queue.
	config =
		Server.default_config
			.with_listen({ host: "127.0.0.1", port: 8000 })
			.with_limits({ max_connections: 256, max_handlers: 80, max_queued_handlers: 64 })
	Ok({ config, context: { pg: pg } })
}

# snippet end: init

# snippet: respond
## Make the `Conn` here, once for each request, and let it go at the end.
respond! = |_request, context| {
	conn = match Sql.connect!(PgServer.driver(context.pg)) {
		Ok(c) => c
		Err(Db(e)) => return unavailable!(e)
	}
	seen = conn.run!(owners({}))
	conn.close!()
	match seen {
		Ok(names) => text(200, Str.join_with(names, "\n"))
		# An error is a value: the server goes on. A `crash` would end the process.
		# Its text is for the log: it can name tables and values.
		Err(Db(e)) => {
			_ = Stderr.line!("internal error: ${Sql.error_text(e)}")
			text(500, "internal error")
		}
	}
}

## The process has at most 64 open TCP streams. The next connect is
## `Connection(..CapacityExhausted..)`: answer HTTP 503.
unavailable! : Sql.Error => Try(Server.Outcome, _)
unavailable! = |e| {
	_ = Stderr.line!("cannot connect: ${Sql.error_text(e)}")
	match e {
		Connection(why) if why.contains("CapacityExhausted") => text(503, "busy, try again")
		_ => text(500, "internal error")
	}
}

# snippet end: respond

# snippet: health
## A health check: the database answers, and the session is not in a
## transaction. On PostgreSQL `ping!` is one Sync, with no statement.
health! : PgServer.Config => Try(Server.Outcome, _)
health! = |config| {
	conn : Sql.Conn(Pg)
	conn = match Sql.connect!(PgServer.driver(config)) {
		Ok(c) => c
		Err(Db(e)) => return unavailable!(e)
	}
	alive = conn.ping!()
	conn.close!()
	match alive {
		Ok({}) => text(200, "ok")
		Err(Db(e)) => {
			_ = Stderr.line!("health: ${Sql.error_text(e)}")
			text(503, "unavailable")
		}
	}
}

# snippet end: health

text : U16, Str -> Try(Server.Outcome, _)
text = |status, body| Ok(Server.respond(Response.from_status(status).with_body(body.to_utf8())))

shutdown! = |_reason, _context| Ok({})
