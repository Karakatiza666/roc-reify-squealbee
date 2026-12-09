import sql.Sql
import sql.Postgres

## The schema and the statements of the shop app (PostgreSQL on
## basic-webserver): customers, products with their stock, and orders with
## their lines. `server.roc` runs the statements, one `Conn` for each
## request; `migrate.roc` plans and applies the migration files from `schema`.
##
## The row types are the columns. `?:` is a nullable column: a product may
## have no barcode. Each key names its row (`Sql.Key(Shop.Customer)`), so a
## customer's key is never an order's: `o.customer == c.id` is checked, and
## so is every insert of a key. `parser_for` and `encoder_for` let a read
## return the row and the server write it as JSON. Each table's definition adds its keys, defaults, checks,
## foreign keys and indexes as lambdas over the row.
##
## Each statement is translated to SQL while the compiler runs; the values it
## captures (`sku`, `n`, ..) are bound parameters when the app runs. Prices
## are in cents.
Shop :: [].{

	## The database type: PostgreSQL (15 and newer). Its capabilities include
	## `returning`, `on_conflict`, `distinct_on` and `row_locks`.
	Pg : Postgres.Db({})

	Customer := { id : Sql.Key(Shop.Customer), email : Str, name : Str }.{
		parser_for : _
		encoder_for : _
	}

	## The body of a request that adds a customer: the row less its key
	## `id`, which the database makes (`Sql.insert_new`).
	NewCustomer : { email : Str, name : Str }

	## Not every product has a barcode; no two products have the same one.
	Product := { id : Sql.Key(Shop.Product), sku : Str, name : Str, category : Str, price : I64, stock : I64, barcode ?: Str }.{
		parser_for : _
		encoder_for : _
	}

	NewProduct : { sku : Str, name : Str, category : Str, price : I64, stock : I64, barcode ?: Str }

	Order := { id : Sql.Key(Shop.Order), customer : Sql.Key(Shop.Customer), placed : Postgres.Timestamptz, total : I64 }.{
		parser_for : _
		encoder_for : _
	}

	NewOrder : { customer : Sql.Key(Shop.Customer), placed : Postgres.Timestamptz, total : I64 }

	## A line of an order: its key is two columns, so the row is an alias,
	## and each column is a key of the row it references.
	Line : { order : Sql.Key(Shop.Order), product : Sql.Key(Shop.Product), qty : I64, price : I64 }

	## Every table, for `Sql.plan`, `Sql.check` and `verify!`.
	schema : List(Sql.Defined(Shop.Pg))
	schema = [customers_def, products_def, orders_def, lines_def]

	# ----------------------------------------------------------- products

	## A product, or more of it: the row with the same `sku` gets the new
	## name and price, and its stock grows by the new stock. `RETURNING`
	## gives the row as it is now: one row, inserted or updated.
	stock_product : Shop.NewProduct -> Sql.Prepared(Shop.Pg, { id : Sql.Key(Shop.Product), stock : I64 })
	stock_product = |p|
		Sql.insert_new(products, p)
			.on_conflict(|r| r.sku, |old, new| { ..old, name: new.name, price: new.price, stock: old.stock + new.stock })
			.returning_one(|r| { id: r.id, stock: r.stock })
			.ready()

	## A page of products by name, and the number of all of them, as two
	## statements in one request.
	product_page : U64 -> Sql.Prepared(Shop.Pg, Sql.Page(Shop.Product))
	product_page = |page| Sql.from(products).order_by(|p| p.name, Asc).limit(Shop.page_size).offset(page * Shop.page_size).ready_paged()

	page_size : U64
	page_size = 3

	## The product with a barcode: an index lookup on the `unique_index`.
	by_barcode : Str -> Sql.Prepared(Shop.Pg, Try(Shop.Product, [NotFound]))
	by_barcode = |code| Sql.from(products).filter(|p| p.?barcode == Ok(code)).ready_one()

	## The stock of a product.
	stock_of : Str -> Sql.Prepared(Shop.Pg, Try(I64, [NotFound]))
	stock_of = |sku| Sql.from(products).filter(|p| p.sku == sku).select(|p| p.stock).ready_one()

	# ----------------------------------------------------------- customers

	add_customer : Shop.NewCustomer -> Sql.Prepared(Shop.Pg, Sql.Key(Shop.Customer))
	add_customer = |c| Sql.insert_new(customers, c).returning_one(|r| r.id).ready()

	# ----------------------------------------------------------- orders

	## Takes `qty` of a product from its stock when there is that much, and
	## gives its id and price. No row when there is not: the `WHERE` decides,
	## on the row that the `UPDATE` locks, so two orders cannot both take the
	## last one.
	take : Str, I64 -> Sql.Prepared(Shop.Pg, List({ id : Sql.Key(Shop.Product), price : I64 }))
	take = |sku, qty|
		Sql.update(products, |p| p.sku == sku and p.stock >= qty, |p| { ..p, stock: p.stock - qty })
			.returning(|p| { id: p.id, price: p.price })
			.ready()

	add_order : Shop.NewOrder -> Sql.Prepared(Shop.Pg, Sql.Key(Shop.Order))
	add_order = |o| Sql.insert_new(orders, o).returning_one(|r| r.id).ready()

	add_lines : List(Shop.Line) -> Sql.Prepared(Shop.Pg, Sql.Written)
	add_lines = |ls| Sql.insert_many(lines, ls).ready()

	## The orders of a customer, newest first, each with its lines: one
	## statement, the lines of each order a nested list (one JSON array per
	## order, `[]` for none) in product order.
	orders_of : Sql.Key(Shop.Customer) -> Sql.Prepared(Shop.Pg, List({ id : Sql.Key(Shop.Order), total : I64, placed : Postgres.Timestamptz, lines : List({ product : Sql.Key(Shop.Product), qty : I64, price : I64 }) }))
	orders_of = |customer|
		Sql.from(orders)
			.filter(|o| o.customer == customer)
			.order_by(|o| o.id, Desc)
			.select_with(
				|s, o| {
					id: o.id,
					total: o.total,
					placed: o.placed,
					lines: lines.rows(s).keep_if(|l| l.order == o.id).sort_by(|l| l.product).map(|l| { product: l.product, qty: l.qty, price: l.price }),
				},
			)
			.ready()

	## The latest order of each customer: `DISTINCT ON (customer)`, and within
	## each customer the highest id first. PostgreSQL requires the `ORDER BY`
	## to start with the key; `distinct_on` writes it there.
	latest_orders : {} -> Sql.Prepared(Shop.Pg, List({ customer : Sql.Key(Shop.Customer), name : Str, order : Sql.Key(Shop.Order), total : I64 }))
	latest_orders = |{}|
		Sql.from(orders)
			.join(customers, |o, c| o.customer == c.id)
			.select(|(o, c)| { customer: c.id, name: c.name, order: o.id, total: o.total })
			.distinct_on(|r| r.customer, Asc)
			.order_by(|r| r.order, Desc)
			.ready()

	## The units sold of each product, ranked within its category: an
	## aggregate read as a table (`from_query`), then a window function.
	best_sellers : {} -> Sql.Prepared(Shop.Pg, List({ category : Str, name : Str, units : I64, rank : I64 }))
	best_sellers = |{}|
		Sql.from_query(
			Sql.from(lines)
				.join(products, |l, p| l.product == p.id)
				.group_by(|(_, p)| (p.category, p.name))
				.aggregate(|(category, name), rows| { category, name, units: rows.map(|(l, _)| l.qty).sum() }),
		)
			.select_w(|w, _s, r| { category: r.category, name: r.name, units: r.units, rank: Sql.rank(w, Sql.over(w).partition(r.category).order_desc(r.units)) })
			.order_by(|r| r.category, Asc)
			.order_by(|r| r.rank, Asc)
			.order_by(|r| r.name, Asc)
			.ready()
}

customers : Sql.Table(Shop.Pg, Shop.Customer)
customers = Sql.table("customers")

products : Sql.Table(Shop.Pg, Shop.Product)
products = Sql.table("products")

orders : Sql.Table(Shop.Pg, Shop.Order)
orders = Sql.table("orders")

lines : Sql.Table(Shop.Pg, Shop.Line)
lines = Sql.table("order_lines")

customers_def = customers.define().identity(|c| c.id).unique(|c| c.email).done()

products_def =
	products.define()
		.identity(|p| p.id)
		.unique(|p| p.sku)
		.check("products_price_positive", |p| p.price >= 0)
		.default(|p| p.stock, 0)
		.check("products_stock_positive", |p| p.stock >= 0)
		# Unique among the products that have a barcode; many have none.
		.unique_index(|p| p.?barcode)
		.done()

orders_def =
	orders.define()
		.identity(|o| o.id)
		.references(|o| o.customer, customers, |c| c.id, Cascade)
		.index(|o| (o.customer, o.id))
		.done()

lines_def =
	lines.define()
		.primary_key(|l| (l.order, l.product))
		.references(|l| l.order, orders, |o| o.id, Cascade)
		.references(|l| l.product, products, |p| p.id, Restrict)
		.check("order_lines_qty_positive", |l| l.qty > 0)
		.done()

# The SQL that the compiler wrote, checked by `roc test`: the `ORDER BY`
# starts with the `DISTINCT ON` key.
expect match Shop.latest_orders({}).to_sql() {
	Ok([step]) => step.sql.starts_with("SELECT DISTINCT ON (\"t2\".\"id\")") and step.sql.ends_with(" ORDER BY \"t2\".\"id\" ASC, \"t1\".\"id\" DESC")
	_ => Bool.False
}
