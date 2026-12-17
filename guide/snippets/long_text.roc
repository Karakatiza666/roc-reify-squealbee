# The length of a text column (`Def.varchar`), and a key on a hash of a text that is too long for a key.
# Run: roc test guide/snippets/long_text.roc
app [] {
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

# snippet: varchar
Product : { code : Str, name : Str }

products : Sql.Table(My, Product)
products = Sql.table("products")

## `code` is a `VARCHAR(12)` and the primary key. `name` stays `LONGTEXT`.
products_def : Sql.Defined(My)
products_def = products.define().primary_key(|p| p.code).varchar(|p| p.code, 12).done()

# snippet end: varchar

expect products_def.statements() == ["CREATE TABLE `products` (`code` VARCHAR(12) COLLATE utf8mb4_0900_bin NOT NULL, `name` LONGTEXT COLLATE utf8mb4_0900_bin NOT NULL, PRIMARY KEY (`code`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"]

# snippet: hash
## A page by its address. The address (`url`) is too long for a key, so it has
## no key. `url_hash` holds its SHA-256 as 64 hexadecimal characters, which the
## app writes with the address, and it is the unique key.
Page : { id : I64, url : Str, url_hash : Str }

pages : Sql.Table(My, Page)
pages = Sql.table("pages")

pages_def : Sql.Defined(My)
pages_def = pages.define().identity(|p| p.id).varchar(|p| p.url_hash, 64).unique(|p| p.url_hash).done()

## The page of an address, found by the hash of the address.
page_of : Str -> Sql.Prepared(My, Try(Page, [NotFound]))
page_of = |url_hash| Sql.from(pages).filter(|p| p.url_hash == url_hash).ready_one()

# snippet end: hash

expect pages_def.statements() == ["CREATE TABLE `pages` (`id` BIGINT AUTO_INCREMENT NOT NULL, `url` LONGTEXT COLLATE utf8mb4_0900_bin NOT NULL, `url_hash` VARCHAR(64) COLLATE utf8mb4_0900_bin NOT NULL, PRIMARY KEY (`id`), CONSTRAINT `pages_url_hash_unique` UNIQUE (`url_hash`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"]

main! = |_args| Ok({})
