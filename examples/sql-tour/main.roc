# A tour of the query API, with no server: one small schema (products, the
# customers who order them, and their orders), and the SQL that each
# statement becomes on each of the five dialects. Read the Roc code, then the
# script that it prints.
#
#   roc examples/sql-tour/main.roc
#
# Each table handle and statement below is generic over the database: the
# `show_*` function that takes a statement names its database type, and the
# compiler translates the statement's lambdas for that dialect. In an app,
# the table's type names one database, as in examples/shop/Shop.roc and
# examples/tasks/Tasks.roc.
#
# A statement that needs a capability that a dialect lacks is a type error
# there, so the capability sections show only the dialects that have it.
app [] {
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql

# ------------------------------------------------------------- the schema

## The five database types. A table's type names one of them.
Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

## Row types are the columns; `?:` is a nullable column. Each key names its
## row (`Sql.Key(Product)`), so `o.product == p.id` is checked: a customer's
## key in its place is a type error. The SQL is that of plain columns.
Product := { id : Sql.Key(Product), sku : Str, name : Str, category : Str, price : I64, barcode ?: Str }.{
	parser_for : _
}

## A product before the database makes its key `id`: what `Sql.insert_new`
## takes (the row less `id`).
NewProduct : { sku : Str, name : Str, category : Str, price : I64, barcode ?: Str }

Customer := { id : Sql.Key(Customer), name : Str, city ?: Str }.{
	parser_for : _
}

Order := { id : Sql.Key(Order), customer : Sql.Key(Customer), product : Sql.Key(Product), qty : I64 }.{
	parser_for : _
}

## Stock on hand, by sku: the table of the upserts.
Stock : { sku : Str, qty : I64 }

products : {} -> Sql.Table(db, Product)
products = |{}| Sql.table("products")

## An insert target for many rows with no `id`: the remover lambda takes
## the key out of the row type.
product_new = |{}| products({}).without(|{ id: _, ..r }| r)

customers : {} -> Sql.Table(db, Customer)
customers = |{}| Sql.table("customers")

orders : {} -> Sql.Table(db, Order)
orders = |{}| Sql.table("orders")

stock : {} -> Sql.Table(db, Stock)
stock = |{}| Sql.table("stock")

## Keys, checks, foreign keys and indexes, as lambdas over the row. The
## foreign keys take `NoAction`, the one action that DuckDB 2.0.1 has.
schema = |{}| [
	customers({}).define().identity(|c| c.id).done(),
	products({})
		.define()
		.identity(|p| p.id)
		.unique(|p| p.sku)
		.check("products_price_positive", |p| p.price >= 0)
		# Unique among the rows that have a barcode; many rows have none.
		.unique_index(|p| p.?barcode)
		.done(),
	orders({})
		.define()
		.identity(|o| o.id)
		.references(|o| o.customer, customers({}), |c| c.id, NoAction)
		.references(|o| o.product, products({}), |p| p.id, NoAction)
		.index(|o| (o.customer, o.id))
		.done(),
	stock({}).define().primary_key(|s| s.sku).check("stock_positive", |s| s.qty >= 0).done(),
]

# ------------------------------------------------------------- reads

## A filter, an order and a limit. `max` is a capture: a bound parameter.
cheapest = |max|
	Sql.from(products({}))
		.filter(|p| p.price <= max)
		.order_by(|p| p.price, Asc)
		.limit(3)
		.select(|p| { name: p.name, price: p.price })
		.ready()

## A join, a group and its totals.
spent = |{}|
	Sql.from(orders({}))
		.join(products({}), |o, p| o.product == p.id)
		.group_by(|(o, _)| o.customer)
		.aggregate(|customer, rows| { customer, items: rows.map(|(o, _)| o.qty).sum(), spent: rows.map(|(o, p)| o.qty * p.price).sum() })
		.order_by(|r| r.spent, Desc)
		.ready()

## A left join: a customer with no city, or with no orders, is kept.
## `Try(.., [Null])` is the absent side.
with_orders = |{}|
	Sql.from(customers({}))
		.left_join(orders({}), |c, o| o.customer == c.id)
		.select(|(c, o)| { name: c.name, city: c.?city ?? "", order: o.map_ok(|x| x.id) })
		.order_by(|r| r.name, Asc)
		.ready()

## A subquery: the customers who ordered something of a category.
bought_from = |category|
	Sql.from(customers({}))
		.filter_with(|s, c| orders({}).rows(s).any(|o| o.customer == c.id and products({}).rows(s).any(|p| p.id == o.product and p.category == category)))
		.select(|c| c.name)
		.ready()

## A page and the number of all rows: two statements.
page = |n|
	Sql.from(products({}))
		.order_by(|p| p.name, Asc)
		.limit(10)
		.offset(n * 10)
		.ready_paged()

## A window function: each product's rank by price within its category.
ranked = |{}|
	Sql.from(products({}))
		.select_w(|w, _s, p| { name: p.name, category: p.category, rank: Sql.rank(w, Sql.over(w).partition(p.category).order_desc(p.price)) })
		.order_by(|r| r.category, Asc)
		.ready()

# ------------------------------------------------------------- writes

## Rows known when the program runs: one statement, or more in one
## transaction above the dialect's parameter limit.
add = |rows| product_new({}).insert_many(rows).ready()

## Only the changed fields are written.
discount = |category, cents| Sql.update(products({}), |p| p.category == category and p.price > cents, |p| { ..p, price: p.price - cents }).ready()

remove = |sku| Sql.delete(products({}), |p| p.sku == sku).ready()

# ------------------------------------------------------------- capabilities

## `returning` (PostgreSQL, SQLite, DuckDB; SQL Server writes `OUTPUT`).
add_returning = |row| Sql.insert_new(products({}), row).returning(|p| p.id).ready()

## `on_conflict` (PostgreSQL, SQLite, DuckDB; SQL Server writes `MERGE`):
## a new sku is a row, a known one gets more stock.
restock = |rows| Sql.insert_many(stock({}), rows).on_conflict(|s| s.sku, |old, new| { ..old, qty: old.qty + new.qty }).ready()

## `on_duplicate_key` (MySQL): on any unique key of the table.
restock_my = |rows| Sql.insert_many(stock({}), rows).on_duplicate_key(|old, new| { ..old, qty: old.qty + new.qty }).ready()

## `distinct_on` (PostgreSQL, DuckDB): the latest order of each customer.
## The `ORDER BY` starts with the key, as PostgreSQL requires.
latest = |{}|
	Sql.from(orders({}))
		.select(|o| o)
		.distinct_on(|o| o.customer, Asc)
		.order_by(|o| o.id, Desc)
		.ready()

## The same rows where there is no `DISTINCT ON`: number the rows of each
## key with a window function, read that as a table, keep number 1.
latest_by_window = |{}|
	Sql.from_query(
		Sql.from(orders({})).select_w(|w, _s, o| { id: o.id, customer: o.customer, n: Sql.row_number(w, Sql.over(w).partition(o.customer).order_desc(o.id)) }),
	)
		.filter(|r| r.n == 1)
		.select(|r| { id: r.id, customer: r.customer })
		.order_by(|r| r.customer, Asc)
		.ready()

# ------------------------------------------------------------- printing

## The statements of one example, one to a line, under the dialect's name.
show : Str, Try(List(Sql.Step), [Db(Sql.Error)]) -> Str
show = |dialect, steps| {
	text = match steps {
		Ok(xs) => Str.join_with(xs.map(|x| if (x.sql.ends_with(";")) x.sql else "${x.sql};"), "\n")
		Err(Db(e)) => "error: ${Sql.error_text(e)}"
	}
	"-- ${dialect}\n${text}\n"
}

## Each takes a statement of its database type, so it names the dialect
## that the generic statement is translated for.
pg : Sql.Prepared(Pg, a) -> Str
pg = |p| show("postgres", p.to_sql())

lite : Sql.Prepared(Lite, a) -> Str
lite = |p| show("sqlite", p.to_sql())

duck : Sql.Prepared(Duck, a) -> Str
duck = |p| show("duckdb", p.to_sql())

my : Sql.Prepared(My, a) -> Str
my = |p| show("mysql", p.to_sql())

ms : Sql.Prepared(Ms, a) -> Str
ms = |p| show("mssql", p.to_sql())

section : Str, List(Str) -> Str
section = |title, parts| "\n# ${title}\n\n${Str.join_with(parts, "\n")}"

new_rows : List(NewProduct)
new_rows = [
	{ sku: "MUG-1", name: "Mug", category: "kitchen", price: 900, barcode: "4006381333931" },
	{ sku: "PAN-1", name: "Pan", category: "kitchen", price: 2500 },
]

arrived : List(Stock)
arrived = [{ sku: "MUG-1", qty: 12 }, { sku: "TEA-1", qty: 40 }]

one_row : NewProduct
one_row = { sku: "TEA-1", name: "Green tea", category: "pantry", price: 450 }

main! = |_args| {
	parts = [
		section("The schema (`Sql.create`, for tests and throwaway databases; an app's migration files make the same tables)", [pg(Sql.create(schema({}))), lite(Sql.create(schema({}))), duck(Sql.create(schema({}))), my(Sql.create(schema({}))), ms(Sql.create(schema({})))]),
		section("A filter, an order and a limit", [pg(cheapest(1000)), lite(cheapest(1000)), duck(cheapest(1000)), my(cheapest(1000)), ms(cheapest(1000))]),
		section("A join and a group", [pg(spent({})), lite(spent({})), duck(spent({})), my(spent({})), ms(spent({}))]),
		section("A left join", [pg(with_orders({})), lite(with_orders({})), duck(with_orders({})), my(with_orders({})), ms(with_orders({}))]),
		section("A subquery", [pg(bought_from("kitchen")), lite(bought_from("kitchen")), duck(bought_from("kitchen")), my(bought_from("kitchen")), ms(bought_from("kitchen"))]),
		section("A page and its total", [pg(page(2)), lite(page(2)), duck(page(2)), my(page(2)), ms(page(2))]),
		section("A window function", [pg(ranked({})), lite(ranked({})), duck(ranked({})), my(ranked({})), ms(ranked({}))]),
		section("Insert rows", [pg(add(new_rows)), lite(add(new_rows)), duck(add(new_rows)), my(add(new_rows)), ms(add(new_rows))]),
		section("Update", [pg(discount("kitchen", 100)), lite(discount("kitchen", 100)), duck(discount("kitchen", 100)), my(discount("kitchen", 100)), ms(discount("kitchen", 100))]),
		section("Delete", [pg(remove("PAN-1")), lite(remove("PAN-1")), duck(remove("PAN-1")), my(remove("PAN-1")), ms(remove("PAN-1"))]),
		section("Insert, returning the id (capability `returning`)", [pg(add_returning(one_row)), lite(add_returning(one_row)), duck(add_returning(one_row)), ms(add_returning(one_row))]),
		section("Upsert on a key (capability `on_conflict`; MySQL: `on_duplicate_key`)", [pg(restock(arrived)), lite(restock(arrived)), duck(restock(arrived)), my(restock_my(arrived)), ms(restock(arrived))]),
		section("One row for each key (capability `distinct_on`)", [pg(latest({})), duck(latest({}))]),
		section("One row for each key, with a window function (every dialect)", [pg(latest_by_window({})), lite(latest_by_window({})), duck(latest_by_window({})), my(latest_by_window({})), ms(latest_by_window({}))]),
	]
	echo!(Str.join_with(parts, "\n"))
	Ok({})
}

pg_schema : List(Sql.Defined(Pg)) -> List(Sql.Defined(Pg))
pg_schema = |s| s

# The statements need no server to be checked: `to_sql()` is the text. The
# snapshot of a schema (what `Sql.plan` compares) is the schema.
expect Sql.check(Sql.schema_text(schema({}) |> pg_schema), schema({}) |> pg_schema).is_ok()
expect pg(latest({})).ends_with(" ORDER BY \"t1\".\"customer\" ASC, \"t1\".\"id\" DESC;\n")
