# Control of the foreign key check with typed keys (26 R523): nominal rows
# whose keys name their own row, a foreign key to the row's own table, two
# rows that reference each other, a text key and a UUID key (`Sql.KeyOf`),
# `identity` on a `Sql.Key` (R515), a composite foreign key whose first
# column is a key of the parent (26 §10.1), and an insert target whose
# insert type has a key of the row's own table (`into()`, `insert_type`).
# Every definition reaches `done()` in a top-level constant, so a refusal
# would stop the build.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Country := { code : Sql.KeyOf(Country, Str), name : Str }.{
	parser_for : _
}

Author := { id : Sql.Key(Author), name : Str, country : Sql.KeyOf(Country, Str), best : Try(Sql.Key(Post), [Null]) }.{
	parser_for : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str }.{
	parser_for : _
}

Employee := { id : Sql.Key(Employee), name : Str, boss : Try(Sql.Key(Employee), [Null]) }.{
	parser_for : _
}

Device := { id : Sql.KeyOf(Device, Sql.Uuid), owner : Sql.Key(Employee) }.{
	parser_for : _
}

Order := { id : Sql.Key(Order), note : Str }.{
	parser_for : _
}

Line := { order : Sql.Key(Order), line : I64, sku : Str }.{
	parser_for : _
}

Refund := { order : Sql.Key(Order), line : I64, amount : I64 }.{
	parser_for : _
}

countries : Sql.Table(Pg, Country)
countries = Sql.table("countries")

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

NewEmployee : { name : Str, boss ?: Sql.Key(Employee) }

employees : Sql.Table(Pg, Employee)
employees = Sql.table("employees")

employees_new : Sql.Into(Pg, Employee, NewEmployee)
employees_new = employees.into()

devices : Sql.Table(Pg, Device)
devices = Sql.table("devices")

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

lines : Sql.Table(Pg, Line)
lines = Sql.table("lines")

refunds : Sql.Table(Pg, Refund)
refunds = Sql.table("refunds")

schema : List(Sql.Defined(Pg))
schema = [
	countries.define().primary_key(|c| c.code).done(),
	authors.define().identity(|a| a.id).references(|a| a.country, countries, |c| c.code, Restrict).references(|a| a.best, posts, |p| p.id, SetNull).done(),
	posts.define().identity(|p| p.id).references(|p| p.author, authors, |a| a.id, Cascade).done(),
	employees.define().identity(|e| e.id).references(|e| e.boss, employees, |b| b.id, SetNull).insert_type(employees_new).done(),
	devices.define().primary_key(|d| d.id).references(|d| d.owner, employees, |e| e.id, Cascade).done(),
	orders.define().identity(|o| o.id).done(),
	lines.define().primary_key(|l| (l.order, l.line)).references(|l| l.order, orders, |o| o.id, Cascade).done(),
	refunds.define().primary_key(|r| (r.order, r.line)).references(|r| (r.order, r.line), lines, |l| (l.order, l.line), Cascade).done(),
]

main! = |_args| Ok({})
