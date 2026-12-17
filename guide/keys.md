# Keys and foreign keys

A key column can carry the table it belongs to. Then a foreign key of one table cannot be mixed up with the key of another: the type checker stops it. This page teaches that from the start: how a key is declared, what its column type is and how to change it, foreign keys, composite keys, and the limits.

## The idea

A key is a column of the row type. Plain, it is an `I64` or a `Str`. Typed, it is `Sql.Key(Author)`: the key of an author, never of a post. A foreign key has the type of the key it points to. So `p.author == a.id` compiles, `p.id == a.id` is a type error at the line, and a `references` to the wrong table stops the build at `done()` with both key types named.

A key type also says who makes the key's value: the database (`identity`) or the app (`primary_key`). These types make a key:

| Type | What it is |
| --- | --- |
| `Sql.Key(Row)` | The common form: a key of the table whose row type is `Row`, which the database makes (`identity`), stored as an `I64` |
| `Sql.KeyOf(Row, k)` | A key that the app gives (`primary_key`), stored as a `k`: an `I64`, an `I32`, a `Str`, a `Sql.Uuid`, or a type of your own ([The type of the key column](#the-type-of-the-key-column)) |
| `Sql.GeneratedOf(Row, k)` | A key that the database makes, stored as a `k`: an `I32`, an `I16` or a `Sql.Uuid` ([A generated key](#a-generated-key-identity)). `Sql.Key(Row)` is `Sql.GeneratedOf(Row, I64)` |
| The row | A nominal row (`Author := { .. }`), so that it can name itself in its key. `.{ parser_for : _ }` lets a read return it. Add `encoder_for : _` to insert a whole row of it, and `is_eq : _` to compare rows in tests |

A key is a wrapper that costs nothing: its SQL is the storage type's. The same column type, the same placeholder (`$1::BIGINT`), the same text in a lambda. The three are names of one type, `Sql.Keyed(Row, k, origin)`, whose `origin` is `Sql.Generated` or `Sql.Given`, so the compiler's messages show that name. A generated and a given key of one row do not compare.

<!-- snippet: guide/snippets/keys.roc#rows -->
```roc
## A nominal row (`:=`) names itself in its key. `Sql.Key(Author)` is a key
## that the database makes, stored as an `I64`. `Sql.KeyOf(Country, Str)` is a
## key that the app gives, stored as text.
## A foreign key has the type of the key it references, also to the row's
## own table (`mentor`, which is nullable).
Country := { code : Sql.KeyOf(Country, Str), name : Str }.{
	parser_for : _
}

Author := { id : Sql.Key(Author), name : Str, country : Sql.KeyOf(Country, Str), mentor : Try(Sql.Key(Author), [Null]) }.{
	parser_for : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str, score : I32 }.{
	parser_for : _
}

countries : Sql.Table(Pg, Country)
countries = Sql.table("countries")

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

## `identity` takes a `Sql.Key`; `references` checks that both sides are
## keys of one row.
schema : List(Sql.Defined(Pg))
schema = [
	countries.define().primary_key(|c| c.code).done(),
	authors.define().identity(|a| a.id).references(|a| a.country, countries, |c| c.code, Restrict).references(|a| a.mentor, authors, |m| m.id, SetNull).done(),
	posts.define().identity(|p| p.id).references(|p| p.author, authors, |a| a.id, Cascade).done(),
]

```

`Country` has a key that is stored as text and given by the app. `Author` has a generated key, a foreign key to `Country`, and a nullable foreign key to its own table (`mentor`). `Post` has a generated key and a foreign key to `Author`.

The queries do not change. A join on a foreign key reads as it did, and it now checks that the two keys belong to one table:

<!-- snippet: guide/snippets/keys.roc#queries -->
```roc
## The queries do not change. `p.author == a.id` compiles; `p.id == a.id`
## is a type error (`Sql.Key(Post)` is not `Sql.Key(Author)`).
titles : Sql.Prepared(Pg, List({ title : Str, by : Str }))
titles = Sql.from(posts).join(authors, |p, a| p.author == a.id).select(|(p, a)| { title: p.title, by: a.name }).ready()

## A key from outside the program (an HTTP path, a form) is made with
## `Sql.Key.of`; `k.value()` gives the stored value back.
post_of_path : Str -> Try(Sql.Key(Post), [BadId])
post_of_path = |text| I64.from_str(text).map_ok(Sql.Key.of).map_err(|_| BadId)

post : Sql.Key(Post) -> Sql.Prepared(Pg, Try(Post, [NotFound]))
post = |id| Sql.from(posts).filter(|p| p.id == id).ready_one()

## A literal key in a lambda: `Sql.Key.of(1)`, never a bare `1`.
first_posts : Sql.Prepared(Pg, List(Post))
first_posts = Sql.from(posts).filter(|p| p.author == Sql.Key.of(1)).ready()

expect post_of_path("12").map_ok(|k| k.value()) == Ok(12)
expect post_of_path("x").is_err()
```

## Primary keys

A primary key is made in one of two ways, by who makes its value.

### A generated key: `identity`

`identity(|a| a.id)` marks the key that the database makes. It is the primary key. Its type is `Sql.Key(Row)`, a `Sql.GeneratedOf(Row, k)` whose `k` is an `I32`, an `I16` or a `Sql.Uuid`, or a plain `I64`, `I32` or `I16`: `done()` stops the build for a key stored as text, for a key that the app gives (`Sql.KeyOf(Row, I64)`), and for a nullable key. Each dialect makes the value in its own way:

| Dialect | An integer key (`I64`, `I32`, `I16`) | A UUID key (`Sql.GeneratedOf(Row, Sql.Uuid)`) |
| --- | --- | --- |
| PostgreSQL | `BIGINT`, `INTEGER` or `SMALLINT GENERATED BY DEFAULT AS IDENTITY` | `UUID` with `DEFAULT (gen_random_uuid())` |
| SQLite | `INTEGER PRIMARY KEY`, the row id, with a `CHECK` of the range for an `I32` or `I16`. `identity_never_reused` adds `AUTOINCREMENT` | `TEXT` with a default that makes a version 4 UUID from `randomblob` |
| DuckDB | A sequence, `children_id_seq`, made before the table, and `DEFAULT (nextval(..))` | `UUID` with `DEFAULT (gen_random_uuid())` |
| MySQL | `BIGINT`, `INT` or `SMALLINT AUTO_INCREMENT` | Refused: `LAST_INSERT_ID()` gives back only an `AUTO_INCREMENT` key. Make the key `Sql.KeyOf(Row, Sql.Uuid)` and make it in the app, or use an integer key |
| SQL Server | A sequence, `children_id_seq`, made before the table, and `DEFAULT (NEXT VALUE FOR ..)` on a `BIGINT`, `INT` or `SMALLINT` | `CHAR(36)` with `DEFAULT (LOWER(CONVERT(CHAR(36), NEWID())))` |

A UUID key is the primary key with a new UUID as its default, so `verify!` and a plan see a default, not an identity. On SQLite, the row id of a deleted last row may be given again to the next insert. `identity_never_reused(|t| t.id)` is `identity` with `AUTOINCREMENT`, so that SQLite never gives a key twice; on the other dialects it is `identity`, because they never give a key twice. Moving a table to or from `identity_never_reused` rebuilds it on SQLite. A narrower key (`I64` to `I32`) is a type change that a plan marks for a person to check ([Migrations](migrations.md)).

`Sql.insert_new` takes a row less its `id`, and `returning_key()` gives the new key back, typed, on every dialect. It takes only a table whose `id` the database makes, a `Sql.Key(Row)` or a `Sql.GeneratedOf(Row, k)`: a key that the app gives, or a plain `I64`, is a type error there. On MySQL, which has no `RETURNING`, `returning_key()` is the insert and then `SELECT LAST_INSERT_ID()` on the same session ([Writes](writes.md#the-new-key-on-every-dialect-returning_key), [MySQL](mysql.md)).

<!-- snippet: guide/snippets/keys.roc#generated -->
```roc
## A generated key (`identity`) is left out of `insert_new`, and
## `returning_key` gives it back, typed: a `Sql.Key(Post)`, not an `I64`.
add : Sql.Key(Author), Str -> Sql.Prepared(Pg, Sql.Key(Post))
add = |who, title| Sql.insert_new(posts, { author: who, title, score: 0 }).returning_key().ready()

```

### A given key: `primary_key`

A key that the app gives is a `Sql.KeyOf(Row, k)`: a text code, a UUID, a number from another system. `primary_key(|c| c.code)` makes it the primary key, and the app inserts the whole row, key included, with `Sql.insert`. `done()` stops the build for `primary_key` on the row's own `Sql.Key(Row)`, a key that the database makes: mark it `identity`, or make it a `Sql.KeyOf(Row, I64)`.

The app makes the value of such a key, as a `Sql.Uuid` from `Sql.Uuid.from_str` or from a library, and inserts it. A given key is any storage type, also an `I64`. For a UUID that the database makes, see [Values that the database makes](#values-that-the-database-makes).

<!-- snippet: guide/snippets/keys.roc#given -->
```roc
## A key that the app gives: a UUID here, a text code above. The column has
## no default, so the app makes the value and inserts the whole row, key
## included, with `Sql.insert`.
Device := { id : Sql.KeyOf(Device, Sql.Uuid), label : Str }.{
	parser_for : _
	encoder_for : _
}

devices : Sql.Table(Pg, Device)
devices = Sql.table("devices")

device_schema : List(Sql.Defined(Pg))
device_schema = [devices.define().primary_key(|d| d.id).done()]

## A captured `Sql.KeyOf(Device, Sql.Uuid)` is refused by the compiler, so
## capture the `Sql.Uuid` and make the key inside the lambda.
register : Sql.Uuid, Str -> Sql.Prepared(Pg, Sql.Written)
register = |raw, label| Sql.insert(devices, { id: Sql.KeyOf.of(raw), label }).ready()

device : Sql.Uuid -> Sql.Prepared(Pg, Try(Device, [NotFound]))
device = |raw| Sql.from(devices).filter(|d| d.id == Sql.KeyOf.of(raw)).ready_one()

```

`insert_new` is not for a given key: `Sql.insert_new(devices, { label })` is a type error, because the type of `id` says that the app gives it. Use `Sql.insert` for such a table.

A key of another row may be a primary key: a table with one row for each user has the key `id : Sql.Key(User)`, with `primary_key` and a `references` to `users`. The app gives that key here, so `insert_new` on that table stops the build at the definition: use `Sql.insert`.

### Values that the database makes

`default_uuid(|t| t.code)` gives a `Sql.Uuid` column, a key too, a new random UUID as its default: `gen_random_uuid()` on PostgreSQL and DuckDB, `UUID()` on MySQL (a version 1 UUID), `LOWER(CONVERT(CHAR(36), NEWID()))` on SQL Server, and on SQLite an expression of `randomblob` that makes a version 4 UUID as lowercase text. `done()` stops the build for `default_uuid` on a column that is not a `Sql.Uuid`. An insert that leaves the column out gets a new UUID; `verify!` reads each engine's spelling of the default as one.

<!-- snippet: guide/snippets/keys.roc#generated_values -->
```roc
## Keys and values that the database makes: a key stored as an `I32`, a UUID
## key, and a column whose default is a new UUID. `identity_never_reused`
## keeps SQLite from giving the key of a deleted last row again.
Seat := { id : Sql.GeneratedOf(Seat, I32), label : Str }.{
	parser_for : _
}

Session := { id : Sql.GeneratedOf(Session, Sql.Uuid), user : Sql.Key(Author) }.{
	parser_for : _
}

Ticket := { id : Sql.Key(Ticket), code : Sql.Uuid, seat : Sql.GeneratedOf(Seat, I32) }.{
	parser_for : _
}

seats : Sql.Table(Pg, Seat)
seats = Sql.table("seats")

sessions : Sql.Table(Pg, Session)
sessions = Sql.table("sessions")

tickets : Sql.Table(Pg, Ticket)
tickets = Sql.table("tickets")

generated_schema : List(Sql.Defined(Pg))
generated_schema = [
	seats.define().identity(|s| s.id).done(),
	sessions.define().identity(|s| s.id).references(|s| s.user, authors, |a| a.id, Cascade).done(),
	tickets.define().identity_never_reused(|t| t.id).default_uuid(|t| t.code).references(|t| t.seat, seats, |s| s.id, Restrict).done(),
]

## The database makes the session's UUID, and `returning_key` gives it back.
start : Sql.Key(Author) -> Sql.Prepared(Pg, Sql.GeneratedOf(Session, Sql.Uuid))
start = |who| Sql.insert_new(sessions, { user: who }).returning_key().ready()

## An insert that leaves out the key and the code: the database makes both.
tickets_new = tickets.without(|{ id: _, code: _, ..r }| r)

sell : Sql.GeneratedOf(Seat, I32) -> Sql.Prepared(Pg, Sql.Written)
sell = |seat| tickets_new.insert({ seat: seat }).ready()

expect
	Sql.schema_text(schema.concat(generated_schema))
		.ends_with(
			"CREATE TABLE \"seats\" (\"id\" INTEGER GENERATED BY DEFAULT AS IDENTITY NOT NULL, \"label\" TEXT NOT NULL, PRIMARY KEY (\"id\"));\nCREATE TABLE \"sessions\" (\"id\" UUID NOT NULL DEFAULT (gen_random_uuid()), \"user\" BIGINT NOT NULL, PRIMARY KEY (\"id\"), CONSTRAINT \"sessions_user_fkey\" FOREIGN KEY (\"user\") REFERENCES \"authors\" (\"id\") ON DELETE CASCADE ON UPDATE NO ACTION);\nCREATE TABLE \"tickets\" (\"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL, \"code\" UUID NOT NULL DEFAULT (gen_random_uuid()), \"seat\" INTEGER NOT NULL, PRIMARY KEY (\"id\"), CONSTRAINT \"tickets_seat_fkey\" FOREIGN KEY (\"seat\") REFERENCES \"seats\" (\"id\") ON DELETE RESTRICT ON UPDATE NO ACTION);\n",
		)

```

## The type of the key column

The column type of a key is the column type of its storage type. `Sql.Key(Row)` is a `BIGINT`. `Sql.KeyOf(Row, Str)` is the text type of the dialect:

| Key | PostgreSQL | SQLite | DuckDB | MySQL | SQL Server |
| --- | --- | --- | --- | --- | --- |
| `Sql.Key(Row)` (`I64`) | `BIGINT` | `INTEGER` | `BIGINT` | `BIGINT` | `BIGINT` |
| `Sql.KeyOf(Row, I32)` | `INTEGER` | `INTEGER` with a `CHECK` of the range | `INTEGER` | `INT` | `INT` |
| `Sql.KeyOf(Row, I16)` | `SMALLINT` | `INTEGER` with a `CHECK` of the range | `SMALLINT` | `SMALLINT` | `SMALLINT` |
| `Sql.KeyOf(Row, Str)` | `TEXT` | `TEXT` | `VARCHAR` | `VARCHAR(255)`, binary collation | `NVARCHAR(450)`, binary collation |
| `Sql.KeyOf(Row, Sql.Uuid)` | `UUID` | `TEXT` | `UUID` | `CHAR(36)`, `ascii_bin` | `CHAR(36)`, binary collation |

A text key is bounded on MySQL and SQL Server, because those engines do not index an unbounded text column: the same `Str` column is `LONGTEXT` or `NVARCHAR(MAX)` when it is not in a key, an index or a foreign key. A key longer than 255 characters (MySQL) or 450 (SQL Server) does not fit, unless the column has a `varchar` ([Long text keys](#long-text-keys)). The other dialects have no limit.

The storage type of a key is any Roc type that has a column type ([Types](types.md)). The ones that make keys in practice are `I64`, `I32`, `I16`, `Str`, `Sql.Uuid` and a type of your own.

### A column type of your own

The column type is the storage type's. The definition (`define()`) can set the length of a text column with `varchar` ([Long text keys](#long-text-keys)), and the precision of a `Sql.Numeric` with `numeric`, but it has no `.column_type(..)`. To get another SQL type, give the key a storage type of your own and say what its column is. That is a plugin with one column type ([Plugins](plugins.md)). The next code makes a product code that is a `VARCHAR(12)`, as `varchar(|p| p.code, 12)` does for a `Str`:

<!-- snippet: guide/snippets/key_types.roc#type -->
```roc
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

```

The plugin goes into the config and the database type has its capability. Then `Sql.KeyOf(Product, Sku)` is a key stored as a `Sku`, and each foreign key to it is a `VARCHAR(12)` too:

<!-- snippet: guide/snippets/key_types.roc#table -->
```roc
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
```

The same plugin works on every dialect. `Varchar(12)` is `VARCHAR(12)` on PostgreSQL, `VARCHAR(12)` with the binary collation on MySQL, `NVARCHAR(12)` with the binary collation on SQL Server, `VARCHAR` with no length on DuckDB and `TEXT` on SQLite. Any other `Ast.SqlType` goes the same way (`Integer`, `Uuid`, ..). `Named("name")` writes a type name as it is, as the Pgvector plugin does for `vector`; the name goes into the DDL and into the casts of captured values. For the database's own enum or domain type, see [Native enum and domain columns](types.md#native-enum-and-domain-columns).

### Long text keys

`varchar(|p| p.code, n)` makes a column that holds at most `n` characters (the column is `Str`, a key over `Str`, or a nominal type over `Str`; it may be nullable):

<!-- snippet: guide/snippets/long_text.roc#varchar -->
```roc
Product : { code : Str, name : Str }

products : Sql.Table(My, Product)
products = Sql.table("products")

## `code` is a `VARCHAR(12)` and the primary key. `name` stays `LONGTEXT`.
products_def : Sql.Defined(My)
products_def = products.define().primary_key(|p| p.code).varchar(|p| p.code, 12).done()

```

| Dialect | `varchar(c, 12)` | Largest `n` |
| --- | --- | --- |
| PostgreSQL | `VARCHAR(12)` | 10485760 |
| SQLite | `TEXT` with `CHECK (length("c") <= 12)` | any |
| DuckDB | `VARCHAR` with `CHECK (length("c") <= 12)`; DuckDB ignores the length of a `VARCHAR` | any |
| MySQL | `VARCHAR(12)`, binary collation | 16383 |
| SQL Server | `NVARCHAR(12)`, binary collation; it counts UTF-16 units, so a letter outside the Basic Multilingual Plane counts 2 | 4000 |

An `n` of 0, or above the largest, stops the build. On SQL Server a text above 4000 characters is `NVARCHAR(MAX)`, which is the column with no `varchar`. A foreign key column and the column it references need the same `varchar` (or none), on every dialect: `VARCHAR(12)` against `TEXT` stops the build. A `varchar` on a column that is not text, on a tag union, on a column with the type of a plugin, or twice on one column, stops the build too.

A text key has a width on MySQL and SQL Server. InnoDB holds 3072 bytes in a key and counts 4 bytes for each character, which is 768 characters. SQL Server holds 900 bytes in a primary key and 1700 in any other key or index, and counts 2 bytes for each character, which is 450 and 850 characters. The width is the sum of the text columns of one key, so two `varchar(|p| .., 400)` columns of one MySQL key (3200 bytes) are too wide. A key over the limit stops the build, and the message gives the bytes and the limit:

```
the key `pages_url_unique` of `pages` holds 4000 bytes of text on MySQL, above its limit of 3072 (768 characters a column): keep the long text in a column with no key and put a key on a hash of it (guide/keys.md, Long text keys)
```

A text column that has no `varchar` is `VARCHAR(255)` (MySQL) or `NVARCHAR(450)` (SQL Server) in a key, so `varchar` also raises that default: `varchar(|p| p.url, 768)` is a key column on MySQL that holds 768 characters. SQL Server only warns when a key other than the primary key could hold more than 1700 bytes, so the package checks a key of that kind only when it has a `varchar` column.

The package has no prefix index (`CREATE INDEX .. (url(255))`). A unique prefix index makes two addresses that start alike collide, so it is not a key. For a text too long for a key, keep the text in a column with no key and put the key on a hash of it, which the app writes with the text:

<!-- snippet: guide/snippets/long_text.roc#hash -->
```roc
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

```

A change of the length is a migration. A longer `varchar`, or none, changes the column type with no check of the values. A shorter one, or a `varchar` on a column that had none, is `-- reify: edit`: check that the old values fit. On SQLite and DuckDB the plan rebuilds the table with the new `CHECK`, and a value that does not fit stops the copy.

## Foreign keys

`references(ours, table, theirs, action)` makes a foreign key. `ours` is the column of this table, `theirs` the column of the other table, and `action` says what deleting the referenced row does. Both columns must have one type, and `theirs` must be the other table's primary key or a unique key. A foreign key of `references` is named `<table>_<columns>_fkey`, updating the referenced key is `NO ACTION`, and the engine checks the key at each statement. `references_with` sets those three ([below](#the-options-of-a-foreign-key-references_with)).

The actions, and the dialects that have them:

| Action | Deleting the parent row | Dialects |
| --- | --- | --- |
| `NoAction` | Fails at the end of the statement | All |
| `Restrict` | Fails at once. On DuckDB and SQL Server it is written `NO ACTION` | All |
| `Cascade` | Deletes the child rows | All but DuckDB |
| `SetNull` | Sets the foreign key to `NULL`: the column must be nullable | All but DuckDB |
| `SetDefault` | Sets the foreign key to its default | Not MySQL, not DuckDB |

A dialect that has no form for an action stops the build where the schema is evaluated, not when the DDL runs. Two more rules of the engines:

- SQLite checks foreign keys only when `PRAGMA foreign_keys = ON`. The package's drivers set it at the start of each session ([SQLite](sqlite.md)).
- SQL Server refuses a foreign key with `Cascade`, `SetNull` or `SetDefault` that makes a second path of actions from one table to another, or a cycle: a self-reference with an action. The engine reports error 1785 when the `CREATE TABLE` runs; the package stops the build first, where the schema list is evaluated (`Sql.schema_text`, `Sql.create`, the migration tool), and names the two keys and their paths. Delete actions and update actions are counted apart: one table may be reached by a path of each. Use `NoAction` for one of the keys there, and do that action in the app ([SQL Server](mssql.md)).

### The options of a foreign key: `references_with`

`references_with(ours, table, theirs, { on_delete, on_update, deferrable, name })` makes the foreign key of `references` with a record of options. `on_delete` is the action of `references`. The other three fields are optional:

| Field | Default | What it says |
| --- | --- | --- |
| `on_update` | `NoAction` | What updating the referenced key does: an action of the table above, with the same dialects. `SetNull` needs a nullable column |
| `deferrable` | `NotDeferrable` | When the engine checks the key. `NotDeferrable`: at each statement. `InitiallyDeferred`: at `COMMIT`, so a transaction may write a child row before its parent. `Deferrable`: at each statement, until the transaction runs `SET CONSTRAINTS ALL DEFERRED` (`Sql.Unchecked.execute`) |
| `name` | `<table>_<columns>_fkey` | The constraint's name: 1 to 63 letters, digits and `_`, unique among the constraint and index names of the schema |

<!-- snippet: guide/snippets/keys.roc#references_with -->
```roc
## `references_with` sets what updating the referenced key does, when the
## key is checked, and its name. A country's new code reaches its offices,
## and a transaction may write an office before its country: the key is
## checked at `COMMIT`.
Office := { id : Sql.Key(Office), country : Sql.KeyOf(Country, Str), city : Str }.{
	parser_for : _
}

offices : Sql.Table(Pg, Office)
offices = Sql.table("offices")

office_schema : List(Sql.Defined(Pg))
office_schema = [
	offices.define().identity(|o| o.id).references_with(|o| o.country, countries, |c| c.code, { on_delete: Restrict, on_update: Cascade, deferrable: InitiallyDeferred, name: "office_country" }).done(),
]

```

What each dialect has. An option it does not have stops the build where the schema is evaluated:

| Dialect | `on_update` | `deferrable` | `name` |
| --- | --- | --- | --- |
| PostgreSQL | All five actions | Both | `verify!` compares it |
| SQLite | All five actions | `InitiallyDeferred` only: SQLite has no `SET CONSTRAINTS`, so `Deferrable` stops the build | Written; SQLite does not report it, so `verify!` does not compare it |
| DuckDB | `NoAction`, `Restrict` (written `NO ACTION`) | Neither | Written; DuckDB does not report it |
| MySQL | All but `SetDefault` | Neither | `verify!` compares it |
| SQL Server | All five; `Restrict` is written `NO ACTION` | Neither | `verify!` compares it |

`verify!` compares the update action on every dialect, and the deferral on PostgreSQL. A plan drops a key whose action or deferral changed and adds it again (SQLite rebuilds the table, DuckDB copies it). A key whose name alone changed is renamed on PostgreSQL (`RENAME CONSTRAINT`) and SQL Server (`sp_rename`); MySQL drops it and adds it ([migrations](migrations.md#what-a-plan-writes)). The import tool writes `references_with` for a key whose options are not the defaults.

### A foreign key that may be absent

A nullable foreign key is `Try(Sql.Key(Author), [Null])` ([types](types.md)), and `SetNull` is the action that fits: deleting the parent leaves the child with no parent. `SetNull` on a column that is not nullable stops the build at `done()`. `Author.mentor` in the first code of this page is such a key, and it points to its own table: a self-reference is allowed, and its first row has no mentor.

### A key to a unique column, a table of another schema

A foreign key may point to any unique key of the other table, not only the primary key. Both columns have one type: if the unique column is a `Sql.KeyOf(Account, Str)`, the foreign key column is too (a plain `Str` on both sides works too). The key must be `unique` on the parent, not a `unique_index`: a foreign key cannot reference a unique index, because SQL Server does not allow it, and the build stops with the reason.

A table made with `Sql.table_in` is referenced as any other. Which dialects take a foreign key across schemas: PostgreSQL, SQL Server, and MySQL (a schema is a database; both tables must be `table_in`). DuckDB refuses it, and SQLite has no schemas.

<!-- snippet: guide/snippets/keys.roc#references -->
```roc
## A foreign key may reference any unique key, not only the primary key. Both
## sides have one type: here a key stored as text (`email`). A table of
## another schema (`Sql.table_in`) is referenced as any other.
Account := { id : Sql.Key(Account), email : Sql.KeyOf(Account, Str), name : Str }.{
	parser_for : _
}

Login : { email : Sql.KeyOf(Account, Str), at : Sql.Timestamp }

AuditEvent : { author : Sql.Key(Author), what : Str }

accounts : Sql.Table(Pg, Account)
accounts = Sql.table("accounts")

logins : Sql.Table(Pg, Login)
logins = Sql.table("logins")

audit_events : Sql.Table(Pg, AuditEvent)
audit_events = Sql.table_in("audit", "events")

reference_schema : List(Sql.Defined(Pg))
reference_schema = [
	accounts.define().identity(|a| a.id).unique(|a| a.email).done(),
	logins.define().references(|l| l.email, accounts, |a| a.email, Cascade).done(),
	audit_events.define().references(|e| e.author, authors, |a| a.id, NoAction).done(),
]

```

### Order, and cycles

A schema list may name the tables in any order: `Sql.schema_text` and `Sql.create` keep the list's order, except that a table moves below the tables it references. A table that is not in the list stops the build. A cycle of foreign keys (`users` to `posts` and `posts` to `users`) stops it too: no order creates each table after the tables it references. Break the cycle: make one of the keys a plain column, or add it in a later migration. A self-reference is not a cycle.

## Composite keys

A composite key has no type of its own. It is several columns, and each of them is a column of its own type: a `Sql.Key` of its parent if it points to one, or a plain `I32`, `Str` and so on if not. `primary_key(|l| (l.order, l.line))` makes the pair the primary key, the order of the tuple is the order of the key's columns. A record works too. The same holds for `unique` and `index`.

A composite `references` checks the columns pair by pair, each against the column in the same place of the other tuple. So a `Line` of the wrong `Order` table stops the build:

<!-- snippet: guide/snippets/keys.roc#composite -->
```roc
## A composite key has no key type of its own: it is several columns. Each
## column that is a key of a parent is a `Sql.Key` of that parent, and
## `references` checks the columns pair by pair, so a line of the wrong
## order table stops the build.
Order := { id : Sql.Key(Order), note : Str }.{
	parser_for : _
}

Line := { order : Sql.Key(Order), line : I32, sku : Str }.{
	parser_for : _
}

Refund := { order : Sql.Key(Order), line : I32, amount : I64 }.{
	parser_for : _
}

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

lines : Sql.Table(Pg, Line)
lines = Sql.table("lines")

refunds : Sql.Table(Pg, Refund)
refunds = Sql.table("refunds")

order_schema : List(Sql.Defined(Pg))
order_schema = [
	orders.define().identity(|o| o.id).done(),
	lines.define().primary_key(|l| (l.order, l.line)).references(|l| l.order, orders, |o| o.id, Cascade).done(),
	refunds.define().primary_key(|r| (r.order, r.line)).references(|r| (r.order, r.line), lines, |l| (l.order, l.line), Cascade).done(),
]

```

`order` of a `Line` is a key of `Order`. `line` is a plain `I32`: it is only a number in that order, and there is no parent table for it, so it stays plain.

To filter or join on a composite key, compare each column and join the tests with `and`:

<!-- snippet: guide/snippets/keys.roc#composite_queries -->
```roc
## A composite key is read pair by pair: `and` joins the tests. The pair
## `(order, line)` of a refund is the pair of the line it refunds.
refunds_of_line : Sql.Key(Order), I32 -> Sql.Prepared(Pg, List(Refund))
refunds_of_line = |order_key, n| Sql.from(refunds).filter(|r| r.order == order_key and r.line == n).ready()

refunded_lines : Sql.Prepared(Pg, List({ sku : Str, amount : I64 }))
refunded_lines = Sql.from(lines)
	.join(refunds, |l, r| l.order == r.order and l.line == r.line)
	.select(|(l, r)| { sku: l.sku, amount: r.amount })
	.ready()

```

### Many to many

A table that links two tables has a composite key of two keys, each the key of its parent. Its row is an alias: nothing points at it, so it does not need to name itself ([When an alias row is fine](#when-an-alias-row-is-fine)).

<!-- snippet: guide/snippets/keys.roc#many_to_many -->
```roc
## A join table: its primary key is the pair (post, tag), and each column is
## the key of its parent. The row is an alias, because nothing points at it.
Tag := { id : Sql.Key(Tag), label : Str }.{
	parser_for : _
}

PostTag : { post : Sql.Key(Post), tag : Sql.Key(Tag) }

tags : Sql.Table(Pg, Tag)
tags = Sql.table("tags")

post_tags : Sql.Table(Pg, PostTag)
post_tags = Sql.table("post_tags")

tag_schema : List(Sql.Defined(Pg))
tag_schema = [
	tags.define().identity(|t| t.id).unique(|t| t.label).done(),
	post_tags.define()
		.primary_key(|pt| (pt.post, pt.tag))
		.references(|pt| pt.post, posts, |p| p.id, Cascade)
		.references(|pt| pt.tag, tags, |t| t.id, Cascade)
		.done(),
]

tag_post : Sql.Key(Post), Sql.Key(Tag) -> Sql.Prepared(Pg, Sql.Written)
tag_post = |pkey, tag_key| Sql.insert(post_tags, { post: pkey, tag: tag_key }).ready()

## The tags of one post, and the titles of the posts with one tag.
tags_of : Sql.Key(Post) -> Sql.Prepared(Pg, List(Str))
tags_of = |pkey|
	Sql.from(post_tags)
		.join(tags, |pt, t| pt.tag == t.id)
		.filter(|(pt, _)| pt.post == pkey)
		.select(|(_, t)| t.label)
		.ready()

titles_tagged : Sql.Key(Tag) -> Sql.Prepared(Pg, List(Str))
titles_tagged = |tag_key|
	Sql.from(posts)
		.join(post_tags, |p, pt| p.id == pt.post)
		.filter(|(_, pt)| pt.tag == tag_key)
		.select(|(p, _)| p.title)
		.ready()

```

The two `Cascade` actions make deleting a post or a tag delete the links too. Inserting the same pair twice fails the primary key.

## Keys in Roc code

A key is not a number. A bare `1` against a key is a type error (`tests/must-not-compile/key_number_literal.roc`). A key is made with `Sql.Key.of(n)` (`Sql.KeyOf.of(v)` for another storage type), and `k.value()` gives the stored value back. In a lambda a literal key is `Sql.Key.of(1)`.

A key from outside the program (an HTTP path, a form, a message) is made with `of` after the parsing, as `post_of_path` above does, and the type says whose key it is. Keys of one row type compare (`==`, `<`, `>`), sort and hash; keys of two row types do not. In JSON a key is its stored value, both ways.

<!-- snippet: guide/snippets/keys.roc#in_roc -->
```roc
## A key in Roc code: `Sql.Key.of` makes one, `value()` takes it apart, and
## keys of one row compare, sort and hash.
post_key : I64 -> Sql.Key(Post)
post_key = |n| Sql.Key.of(n)

expect post_key(1) < post_key(2)
expect [post_key(3), post_key(1)].sort_with(|a, b| a.order_relative_to(b)).map(|k| k.value()) == [1, 3]

## In JSON a key is its stored value.
expect Json.to_str({ id: post_key(5) }) == "{\"id\":5}"
```

## What the types do not catch

- Two foreign keys of one row to one table, swapped (`p.author` for `p.editor`): they have the same type.
- A key of the right table with the wrong value.
- The length of a text. `varchar(|p| p.code, 12)` is not in the type: a `Str` of 13 characters type checks, and the database refuses it when it runs (SQLite and DuckDB by the `CHECK` that `varchar` writes, SQL Server with error 2628).
- The range of a smaller key. A `Sql.GeneratedOf(Row, I32)` is an `I64` in a lambda and in a read as far as the types say; the database refuses the key after 2147483647.
- A plain column against a key: `l.owner == a.id` with `owner : I64` is a type error, which is the point, but it also means that a table that is not yet moved to keys breaks a join with a table that is ([Moving an existing schema](#moving-an-existing-schema)).

Some rules are not types but are still checked before the program runs. They stop the build with a report that names the table and the column ([Errors](errors.md#schema-and-config-checks)), when the definition or the schema list is a top-level constant:

- The origin of a key against what the definition does with it: `primary_key` on the row's own `Sql.Key(Row)`, and `identity` on a `Sql.KeyOf(Row, I64)`. Both type check, because the definition takes any column.
- `insert_new` on a nominal row whose `id` is the key of another row (`Profile := { id : Sql.Key(User), .. }`).
- `returning_key` on MySQL after an insert that gives `id`, after an upsert, and for a key stored as text.
- A UUID key with `identity` on MySQL.
- A text key wider than MySQL or SQL Server holds, and a foreign key whose column and referenced column have different `varchar` ([Long text keys](#long-text-keys)).
- A second path of foreign key actions on SQL Server, which the engine refuses with error 1785 ([Foreign keys](#foreign-keys)).
- A `U128` column with no plugin of the dialect, and `+`, `-` or `*` of `U128` values in a lambda ([types](types.md#128-bit-unsigned-integers)).

Two limits of the compiler, both worked around:

- A captured key stored as a `Sql.Uuid` (`Sql.KeyOf(Device, Sql.Uuid)`) is refused ("a value of an opaque type inside a captured nominal value"). Capture the `Sql.Uuid` and write `Sql.KeyOf.of(raw)` in the lambda, as `register` does above, or capture the whole row.
- `to_sql()` of a statement that captures a typed key, and so `Str.inspect(q.to_sql())` and a test that calls it, crashes the compiler (an issue of the Roc fork). Running the statement is fine. Test such a statement through the schema (`statements()`), or with a literal key made inside the lambda.

## When an alias row is fine

A nominal row costs a few lines (`:=`, `parser_for : _`) and gives its key a name. A plain row (`User : { id : I64, .. }`) needs none, and its key is a plain `I64`. A plain key does not say who makes it, so a plain row has no `insert_new`: insert through a target of `without` ([writes](writes.md#keys-and-columns-that-the-database-makes)), or use a marker type. An alias row is fine for a table that no key points to and whose own key nothing compares: a log, a join table. Its foreign keys can still be typed. A marker type (`Badges := []`) names a table whose rows stay aliases but whose key is a `Sql.Key(Badges)`.

<!-- snippet: guide/snippets/keys.roc#alias -->
```roc
## An alias row is fine for a table that no key points to and whose own key
## nothing compares: a log, a join table. Its foreign keys can still be
## typed. A marker type (`Badges := []`) names a table whose rows stay aliases.
Visit : { post : Sql.Key(Post), at : Sql.Timestamp }

visits : Sql.Table(Pg, Visit)
visits = Sql.table("visits")

Badges := []

Badge : { id : Sql.Key(Badges), label : Str }

badges : Sql.Table(Pg, Badge)
badges = Sql.table("badges")

```

A function written for an open record (`{ score : I32, ..r } -> Bool`) takes a nominal row too, in Roc and in a lambda. A function annotated with the row's record type (`{ id : I64, .. } -> Bool`) does not: annotate it with the row (`Post -> Bool`).

## Moving an existing schema

Typed keys change no DDL. The columns, the constraints and the migration plans stay as they were; only the Roc types change. Move one table and the foreign keys to it at a time, starting with the tables that nothing references. A typed key against a plain column is a type error (`tests/must-not-compile/key_against_plain.roc`), and each error shows the next place to change.

The tool that reads a database (`import`, [Start from an existing database](migrations.md#start-from-an-existing-database)) writes typed keys: a table whose primary key is one column of an `I64`, `I32`, `I16`, `Str` or `Sql.Uuid` gets a nominal row whose key names it (`Sql.Key(Row)` for a `BIGINT` identity, `Sql.GeneratedOf(Row, I32)` for an `INTEGER` or `SMALLINT` one, `Sql.GeneratedOf(Row, Sql.Uuid)` with `identity` for a UUID key whose default is a new UUID, except on MySQL, and `Sql.KeyOf(Row, k)` for a key that the app gives). A column whose default is a new UUID is written with `default_uuid` (on SQLite a `TEXT` column with that default is a `Sql.Uuid`), and SQLite's `AUTOINCREMENT` with `identity_never_reused`, and each foreign key column has the type of the column it references. A table with a composite key, or with no primary key, keeps an alias row, with its foreign key columns typed. `--plain-keys` writes alias rows and plain key columns, as 0.0.4 did.

### Moving from 0.0.5

A key type of 0.0.6 says who makes the key, and three programs of 0.0.5 stop compiling:

| 0.0.5 | 0.0.6 |
| --- | --- |
| A plain row (`id : I64`) with `Sql.insert_new` | A type error. Make the key `Sql.Key(Row)`, or insert through a target: `users_new = users.without(\|{ id: _, ..r }\| r)`, then `users_new.insert(..)` |
| `Sql.Key(Row)` with `primary_key` on its own row | `done()` stops the build. Mark it `identity`, or make it `Sql.KeyOf(Row, I64)` if the app gives it |
| `Sql.KeyOf(Row, I64)` with `identity` | `done()` stops the build. Make it `Sql.Key(Row)` |

`insert_new` on a table whose key the app gives (`Sql.KeyOf`) compiled in 0.0.5 and failed when it ran. It is a type error now. The DDL and the migration plans do not change.

A snapshot changes in one case: a config with a plugin that has setup statements (`Postgres.native_types` with types, `Pgvector`, `Fts5`, `Postgres.u128`) writes each statement as a `-- setup:` line before the tables, which a snapshot of 0.0.5 does not have. `Sql.check` fails until a plan adds the statements, in a first section of the file. Write each setup statement so that it is safe to run twice, and check the plan before you apply it ([Plugin setup statements](migrations.md#plugin-setup-statements)). A config with no plugin, or with plugins that have no setup statement, has the snapshot of 0.0.5.

Three more checks can stop a schema that built in 0.0.5, because the package now finds what the engine would refuse:

- A text key wider than MySQL or SQL Server holds ([Long text keys](#long-text-keys)).
- Two foreign keys with one name, in one table or in two tables of one schema, which PostgreSQL took (two keys on the same columns, or `a_b`.`c` and `a`.`b_c`, both `a_b_c_fkey`). Give one of them a `name` ([The options of a foreign key](#the-options-of-a-foreign-key-references_with)).
- On SQL Server, a second path of foreign key actions or a cycle of them ([Foreign keys](#foreign-keys)).
