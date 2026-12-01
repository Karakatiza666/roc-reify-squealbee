# `Sql.Numeric`: exact decimals of any size, with PostgreSQL's scales.
# Run: roc test docs/guide/snippets/numeric.roc
app [] { sql: "../../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

# snippet: table
Invoice : { id : I64, total : Sql.Numeric, rate : Sql.Numeric }

invoices : Sql.Table(Pg, Invoice, { total : Sql.Numeric, rate : Sql.Numeric })
invoices = Sql.table("invoices")

# `total` is NUMERIC(12, 2); `rate` is NUMERIC, of any precision.
invoices_def : Sql.Defined(Pg)
invoices_def = invoices.define().identity(|i| i.id).numeric(|i| i.total, 12, 2).done()

# The amount due, rounded to cents by the database, as plain Roc would round it.
due : Sql.Numeric -> Sql.Prepared(Pg, List({ id : I64, due : Sql.Numeric }))
due = |least| Sql.from(invoices).filter(|i| i.total >= least).select(|i| { id: i.id, due: (i.total * i.rate).round_to(2) }).ready()

# snippet end: table

# snippet: values
num : Str -> Sql.Numeric
num = |text| Sql.Numeric.from_str(text) ?? Sql.Numeric.from_i64(0)

# `*` keeps every place: the scale is the sum of the two.
expect (num("19.99") * num("0.075")).to_str() == "1.49925"
# `round_to` rounds half away from zero.
expect (num("19.99") * num("0.075")).round_to(2).to_str() == "1.50"
# `+` and `-` keep the larger scale.
expect (num("123456789012345678901234567890.5") + num("0.50")).to_str() == "123456789012345678901234567891.00"
# Equal by value; the text keeps the scale.
expect num("1.5") == num("1.50")
expect num("1.5").to_str() != num("1.50").to_str()
# No exponent, no `NaN`.
expect Sql.Numeric.from_str("1e3").is_err()
# snippet end: values

expect
	match invoices_def.statements() {
		[create, ..] => create.contains("\"total\" NUMERIC(12, 2) NOT NULL") and create.contains("\"rate\" NUMERIC NOT NULL")
		_ => Bool.False
	}

expect
	match due(num("10")).to_sql() {
		Ok([step]) => step.sql.contains("$1::NUMERIC") and step.sql.contains("round((")
		_ => Bool.False
	}

main! = |_args| {
	echo!(num("1.50").to_str())
	Ok({})
}
