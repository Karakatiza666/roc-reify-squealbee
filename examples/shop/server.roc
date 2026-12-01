# A shop's JSON API: PostgreSQL on basic-webserver, through the driver
# `PgServer`. The schema and the statements are in Shop.roc; the migration
# files, which the server applies at start, are in db/ (Migrations.roc).
#
# | Request | What it does |
# | --- | --- |
# | `PUT /products` with a product | Adds it, or, for a known `sku`, sets its name and price and adds to its stock (an upsert); 409 when another product has its barcode |
# | `GET /products?page=N` | A page of products by name, and the number of all of them |
# | `GET /products/barcode?code=C` | The product with a barcode |
# | `POST /customers` with `{"email", "name"}` | Adds a customer: 201 with its id, 409 when the email is taken |
# | `POST /orders` with `{"customer", "lines": [{"sku", "qty"}]}` | Places an order in one transaction: 201 with its id and total, 409 when a product is short (nothing is taken) |
# | `GET /orders?customer=ID` | The orders of a customer, newest first |
# | `GET /orders/latest` | The latest order of each customer (`DISTINCT ON`) |
# | `GET /best-sellers` | Units sold of each product, ranked within its category (a window function) |
#
#   PGHOST=127.0.0.1 PGPORT=5432 PGPASSWORD=.. PGDATABASE=shop HTTP_PORT=8000 roc examples/shop/server.roc
#
# The login: PGHOST (default 127.0.0.1), PGPORT (5432), PGUSER (postgres),
# PGPASSWORD (empty), PGDATABASE (shop). It listens on 127.0.0.1:HTTP_PORT
# (default 8000).
app [Context, program] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
	server_sql: "../../adapters/basic-webserver/main.roc",
	sql: "../../src/main.roc",
}

import pf.Env
import pf.OsStr
import pf.Server
import pf.Stdout
import pf.UnixTime
import http.Response
import sql.Dialect
import sql.Sql
import sql.Postgres
import server_sql.PgServer
import Shop
import Migrations

## Only plain data: a `Conn` is never kept in the context. Each request makes
## its own (one login, about 5 ms on localhost).
Context : { pg : PgServer.Config }

program = { init!, respond!, shutdown! }

## At start: apply the migration files that the database does not have,
## check that the database is the schema, then listen.
init! = || {
	env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
	pg : PgServer.Config
	pg = {
		host: env!("PGHOST", "127.0.0.1"),
		port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
		user: env!("PGUSER", "postgres"),
		database: env!("PGDATABASE", "shop"),
		password: env!("PGPASSWORD", ""),
	}
	conn : Sql.Conn(Shop.Pg)
	conn = Sql.connect!(PgServer.driver(pg)) ? |e| Exit(say!("cannot connect: ${Str.inspect(e)}"))
	files = Migrations.all ? |e| Exit(say!("a migration file: ${Str.inspect(e)}"))
	applied = conn.migrate!(files) ? |e| Exit(say!("the migrations failed: ${Str.inspect(e)}"))
	# A default or check that `verify!` cannot read is not drift (`kept_drift`).
	drift = conn.verify!(Shop.schema).map_ok(|ds| Sql.kept_drift(ds, []).other) ? |e| Exit(say!("cannot read the schema: ${Str.inspect(e)}"))
	conn.close!()
	if !drift.is_empty() {
		return Err(Exit(say!("the database differs from the schema: ${Str.join_with(drift.map(Sql.drift_text), "; ")}")))
	}
	port = U16.from_str(env!("HTTP_PORT", "8000")) ?? 8000
	config =
		Server.default_config
			.with_listen({ host: "127.0.0.1", port })
			.with_limits({ max_connections: 256, max_handlers: 80, max_queued_handlers: 64 })
	_ = Stdout.line!("migrations: ran ${Str.inspect(applied.ran)}; listening on 127.0.0.1:${port.to_str()}")
	Ok({ config, context: { pg } })
}

respond! = |request, context| {
	(path, query) =
		match request.target() {
			Resource({ raw_path, raw_query: Present(q) }) => (raw_path, q)
			Resource({ raw_path, .. }) => (raw_path, "")
			_ => ("", "")
		}
	body = request.body().with_limit(64 * 1024).read_all!() ?? []
	conn = match Sql.connect!(PgServer.driver(context.pg)) {
		Ok(c) => c
		# At most 64 streams at once: the next connect is CapacityExhausted.
		Err(e) => return reply(if (Str.inspect(e).contains("CapacityExhausted")) 503 else 500, problem(Str.inspect(e)))
	}
	(status, text) = route!(conn, request.method(), path, param(query), body)
	conn.close!()
	reply(status, text)
}

## The answer to one request: a status and a JSON body. Every error is a
## value here: a `crash` in a handler would end the whole server.
route! : Sql.Conn(Shop.Pg), _, Str, (Str -> Str), List(U8) => (U16, Str)
route! = |conn, method, path, arg, body| match (method, path) {
	(PUT, "/products") =>
		match parse(body) {
			Ok(product) =>
				match conn.run!(Shop.stock_product(product)) {
					Ok(row) => (200, Json.to_str(row))
					Err(e) => failed(e)
				}
			Err(why) => (400, problem(why))
		}
	(GET, "/products") =>
		match U64.from_str(arg("page")) {
			Ok(page) if page > 0 => answer(conn.run!(Shop.product_page(page - 1)))
			_ => (400, problem("page is a number from 1"))
		}
	(GET, "/products/barcode") =>
		match conn.run!(Shop.by_barcode(arg("code"))) {
			Ok(Ok(product)) => (200, Json.to_str(product))
			Ok(Err(NotFound)) => (404, problem("no product has that barcode"))
			Err(e) => failed(e)
		}
	(POST, "/customers") =>
		match parse(body) {
			Ok(customer) =>
				match conn.run!(Shop.add_customer(customer)) {
					# `{ id: id }`, not `{ id }`: braces around one name are a block,
					# whose value is `id`.
					Ok(id) => (201, Json.to_str({ id: id }))
					Err(e) => failed(e)
				}
			Err(why) => (400, problem(why))
		}
	(POST, "/orders") =>
		match parse(body) {
			Ok(order) =>
				match place!(conn, order) {
					Ok(placed) => (201, Json.to_str(placed))
					Err(App(Short(sku))) => (409, problem("not enough in stock: ${sku}"))
					Err(App(Empty)) => (400, problem("an order has lines"))
					Err(Db(e)) | Err(TooManyRetries(e)) => failed(e)
				}
			Err(why) => (400, problem(why))
		}
	(GET, "/orders") =>
		match I64.from_str(arg("customer")) {
			Ok(id) => answer(conn.run!(Shop.orders_of(id)).map_ok(|os| os.map(|o| { id: o.id, total: o.total, placed: o.placed.to_str(), lines: o.lines })))
			Err(_) => (400, problem("customer is a number"))
		}
	(GET, "/orders/latest") => answer(conn.run!(Shop.latest_orders({})))
	(GET, "/best-sellers") => answer(conn.run!(Shop.best_sellers({})))
	_ => (404, problem("no such path"))
}

## What `POST /orders` takes.
OrderForm : { customer : I64, lines : List({ sku : Str, qty : I64 }) }

## Places an order in one transaction: takes each line's quantity from the
## product's stock, then writes the order and its lines. A line that is short
## rolls back all of it, the stock already taken for the other lines too.
place! : Sql.Conn(Shop.Pg), OrderForm => Try({ id : I64, total : I64 }, [Db(Sql.Error), App([Short(Str), Empty]), TooManyRetries(Sql.Error)])
place! = |conn, form| {
	if form.lines.is_empty() {
		return Err(App(Empty))
	}
	placed = Postgres.Timestamptz.from_micros((UnixTime.now!().nanos_since_epoch() // 1000).to_i64_wrap())
	conn.transaction!(
		{},
		|tx| {
			var $taken = []
			for l in form.lines {
				match tx.run!(Shop.take(l.sku, l.qty))? {
					[p] => {
						$taken = $taken.append({ product: p.id, qty: l.qty, price: p.price })
					}
					_ => return Err(App(Short(l.sku)))
				}
			}
			total = $taken.map(|t| t.qty * t.price).sum()
			id = tx.run!(Shop.add_order({ customer: form.customer, placed, total }))?
			_ = tx.run!(Shop.add_lines($taken.map(|t| { order: id, product: t.product, qty: t.qty, price: t.price })))?
			Ok({ id, total })
		},
	)
}

## A JSON body as a Roc record: the type of the use decides the fields.
parse : List(U8) -> Try(a, Str) where [a.Encoding.Json.Parseable([InvalidJson(Str)])]
parse = |bytes| match Str.from_utf8(bytes) {
	Ok(text) => Json.parse(text).map_err(|e| "the body is not JSON of the form: ${Str.inspect(e)}")
	Err(_) => Err("the body is not UTF-8")
}

## A list of rows, or the error.
answer : Try(a, Sql.Error) -> (U16, Str) where [a.Encoding.Json.Encodable([])]
answer = |result| match result {
	Ok(rows) => (200, Json.to_str(rows))
	Err(e) => failed(e)
}

# snippet: unique
## A unique key, a check or a foreign key is the client's fault: 409.
failed : Sql.Error -> (U16, Str)
failed = |e| match (Sql.unique_columns(Shop.schema, e), e) {
	# Which key of the schema the value repeats (Shop.roc: `unique` and `unique_index`).
	(Ok({ table: "customers", columns: ["email"] }), _) => (409, problem("the email is taken"))
	(Ok({ table: "products", columns: ["barcode"] }), _) => (409, problem("the barcode is taken"))
	(_, Server(Unique(_))) => (409, problem("a value that must be unique is taken"))
	(_, Server(ForeignKey(_))) => (409, problem("no such row"))
	(_, Server(Check(_))) => (409, problem("a value is out of range"))
	_ => (500, problem(e.to_str()))
}

# snippet end: unique

problem : Str -> Str
problem = |text| Json.to_str({ error: text })

## The value of a query parameter, or "" (`a=1&b=2`).
param : Str -> (Str -> Str)
param = |query| |name| {
	found = query.split_on("&").keep_oks(
		|pair| match pair.split_first("=") {
			Ok(kv) if kv.before == name => Ok(kv.after)
			_ => Err(NotIt)
		},
	)
	found.first() ?? ""
}

reply : U16, Str -> Try(Server.Outcome, _)
reply = |status, text| Ok(Server.respond(Response.from_status(status).with_body(text.to_utf8())))

say! : Str => I64
say! = |line| {
	_ = Stdout.line!(line)
	1
}

shutdown! = |_reason, _context| Ok({})

## A unique violation as the PostgreSQL driver gives it.
unique : Str -> Sql.Error
unique = |name| Server(Unique({ constraint: name, info: Dialect.info_of({ code: "23505", message: "duplicate key value violates unique constraint \"${name}\"", constraint: name }) }))

expect param("page=2&x=1")("page") == "2"
expect param("page=2&x=1")("y") == ""
expect failed(unique("")) == (409, "{\"error\":\"a value that must be unique is taken\"}")
expect failed(unique("customers_email_unique")) == (409, "{\"error\":\"the email is taken\"}")
expect failed(unique("products_barcode_unique")) == (409, "{\"error\":\"the barcode is taken\"}")
expect failed(unique("products_sku_unique")) == (409, "{\"error\":\"a value that must be unique is taken\"}")
# The key by the schema, whatever the engine calls it (SQLite names the columns).
expect failed(unique("customers.email")) == (409, "{\"error\":\"the email is taken\"}")
expect failed(Server(Check({ constraint: "products_stock_check", info: Dialect.info_of({ code: "23514", message: "m" }) }))) == (409, "{\"error\":\"a value is out of range\"}")
expect failed(Server(Other(Dialect.info_of({ code: "42601", message: "syntax error", position: 8 })))) == (500, "{\"error\":\"server error 42601: syntax error\\nposition: 8\"}")
