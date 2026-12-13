# A column type of your own for a key: a product code that is a `VARCHAR(12)`.
# Run: roc test guide/snippets/key_types.roc
app [] {
	roc: "nightly-reify-2026-12-08-2ceefc5",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Dialect
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql

# snippet: type
## A product code. It is a nominal type over `Str`, so a lambda reads `==` on
## it from the body of its `is_eq`, and it has the codecs of a `Str`.
Sku := Str.{
	of : Str -> Sku
	of = |text| Sku.(text)

	value : Sku -> Str
	value = |Sku.(text)| text

	is_eq : Sku, Sku -> Bool
	is_eq = |Sku.(a), Sku.(b)| a == b

	encoder_for : _
	parser_for : _
}

sku_type : Code.Proxy(Sku)
sku_type = Code.proxy()

## A plugin whose one column type says what `Sku` is in the database.
sku_plugin : Dialect.Plugin
sku_plugin = {
	..Dialect.plugin("sku", "sku"),
	types: [{ type: Code.type_id(sku_type), name: "Sku", sql_type: Varchar(12) }],
}

# snippet end: type

# snippet: table
Pg : Sql.Db(App, Postgres.Caps({ sku : {} }))

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Postgres.config([sku_plugin])
}

## `Sql.KeyOf(Product, Sku)` is a key stored as a `Sku`: a `VARCHAR(12)`.
Product := { code : Sql.KeyOf(Product, Sku), name : Str }.{
	parser_for : _
}

Stock := { product : Sql.KeyOf(Product, Sku), qty : I64 }.{
	parser_for : _
}

products : Sql.Table(Pg, Product)
products = Sql.table("products")

stock : Sql.Table(Pg, Stock)
stock = Sql.table("stock")

products_def : Sql.Defined(Pg)
products_def = products.define().primary_key(|p| p.code).done()

stock_def : Sql.Defined(Pg)
stock_def = stock.define().primary_key(|s| s.product).references(|s| s.product, products, |p| p.code, Cascade).done()

## In a lambda the key of a captured `Sku` is made with `Sql.KeyOf.of`.
product : Sku -> Sql.Prepared(Pg, Try(Product, [NotFound]))
product = |code| Sql.from(products).filter(|p| p.code == Sql.KeyOf.of(code)).ready_one()

expect products_def.statements() == ["CREATE TABLE \"products\" (\"code\" VARCHAR(12) NOT NULL, \"name\" TEXT NOT NULL, PRIMARY KEY (\"code\"))"]
expect create_of(stock_def).contains("\"product\" VARCHAR(12) NOT NULL")
# snippet end: table

create_of : Sql.Defined(db) -> Str
create_of = |d| d.statements().first() ?? ""

# The same type on the other dialects.
Lite : Sql.Db(AppLite, Sqlite.Caps({ sku : {} }))

AppLite :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Sqlite.config([sku_plugin])
}

Duck : Sql.Db(AppDuck, Duckdb.Caps({ sku : {} }))

AppDuck :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Duckdb.config([sku_plugin])
}

My : Sql.Db(AppMy, Mysql.Caps({ sku : {} }))

AppMy :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Mysql.config([sku_plugin])
}

Ms : Sql.Db(AppMs, Mssql.Caps({ sku : {} }))

AppMs :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Mssql.config([sku_plugin])
}

lite_products : Sql.Table(Lite, Product)
lite_products = Sql.table("products")

duck_products : Sql.Table(Duck, Product)
duck_products = Sql.table("products")

my_products : Sql.Table(My, Product)
my_products = Sql.table("products")

ms_products : Sql.Table(Ms, Product)
ms_products = Sql.table("products")

expect create_of(lite_products.define().primary_key(|p| p.code).done()).contains("\"code\" TEXT NOT NULL")
expect create_of(duck_products.define().primary_key(|p| p.code).done()).contains("\"code\" VARCHAR NOT NULL")
expect create_of(my_products.define().primary_key(|p| p.code).done()).contains("`code` VARCHAR(12) COLLATE utf8mb4_0900_bin NOT NULL")
expect create_of(ms_products.define().primary_key(|p| p.code).done()).contains("[code] NVARCHAR(12) COLLATE Latin1_General_100_BIN2 NOT NULL")

main! = |_args| Ok({})
