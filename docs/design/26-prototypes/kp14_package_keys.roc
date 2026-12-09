# KP14 (positive, imports the package; stage K1): `Sql.Key` and `Sql.KeyOf`
# of the package with nominal rows nested in a module (KpSchema.roc, the
# import tool's shape), for the parts of 26 §12.3 that were not run (R527):
#   into:    `Table.into()` with an annotated insert type, and `insert_type`
#   paged:   `ready_paged` over a nominal row, keyset page on a typed key
#   dynamic: a `Dynamic` statement, its clause and its sort key
#   agg:     a group keyed by a text key, aggregates over the group's rows
#   whole:   a join whose result is the whole other row
#   nested:  a nested list of keys (R514), sorted by the key
#   json:    a key in JSON, both ways (`Encoding.Json`)
#   ddl:     the schema of the module (identity on a key, a self reference,
#            a text key, a composite primary key with a typed column)
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Dialect
import KpSchema

Db : KpSchema.Db

people = KpSchema.people

q_into : Str, Sql.KeyOf(KpSchema.Countries, Str) -> Sql.Prepared(Db, Sql.Key(KpSchema.People))
q_into = |name, country| KpSchema.people_new.insert({ name, score: 0, country }).returning_one(|p| p.id).ready()

q_paged : Sql.Key(KpSchema.People) -> Sql.Prepared(Db, Sql.Page(KpSchema.People))
q_paged = |after| Sql.from(people).filter(|p| p.id > after).order_by(|p| p.id, Asc).limit(2).ready_paged()

q_dynamic : I64 -> Sql.Prepared(Db, List(KpSchema.People))
q_dynamic = |m| people.dynamic().filter(people.clause(|p| p.score >= m)).order(people.order(|p| p.id), Desc).ready()

q_agg : {} -> Sql.Prepared(Db, List({ country : Sql.KeyOf(KpSchema.Countries, Str), n : U64, best : Try(I64, [Null]) }))
q_agg = |{}| Sql.from(people).group_by(|p| p.country).aggregate(|k, rows| { country: k, n: rows.len(), best: Sql.max_of(rows.map(|r| r.score)) }).ready()

q_whole : {} -> Sql.Prepared(Db, List((Str, KpSchema.People)))
q_whole = |{}| Sql.from(KpSchema.notes).join(people, |n, p| n.person == p.id).select(|(n, p)| (n.body, p)).ready()

q_nested : {} -> Sql.Prepared(Db, List({ name : Str, mentees : List(Sql.Key(KpSchema.People)) }))
q_nested = |{}| Sql.from(people).select_with(|s, p| { name: p.name, mentees: people.rows(s).keep_if(|m| m.mentor == Ok(p.id)).sort_by(|m| m.id).map(|m| m.id) }).ready()

text : Sql.Prepared(Db, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

reply : List(Dialect.Reply)
reply = [{ rows: [[{ name: "mentees", cell: Text("[{\"value\":3},{\"value\":5}]") }, { name: "name", cell: Text("ann") }]], affected: 0, tag: "SELECT 1" }]

decoded : Str
decoded = match Sql.read_rows(reply) {
	Ok(rows) => {
		rs : List({ name : Str, mentees : List(Sql.Key(KpSchema.People)) })
		rs = rows
		Str.inspect(rs)
	}
	Err(e) => "decode error: ${Sql.error_text(e)}"
}

json : Str
json = {
	r : { id : Sql.Key(KpSchema.People), code : Sql.KeyOf(KpSchema.Countries, Str) }
	r = { id: Sql.Key.of(7), code: Sql.KeyOf.of("fr") }
	out = Encoding.Json.to_str(r)
	back : Try({ id : Sql.Key(KpSchema.People), code : Sql.KeyOf(KpSchema.Countries, Str) }, _)
	back = Encoding.Json.parse(out)
	"${out} -> ${Str.inspect(back)}"
}

main! = |_args| {
	echo!("into: ${text(q_into("ann", Sql.KeyOf.of("fr")))}\n")
	echo!("paged: ${text(q_paged(Sql.Key.of(1)))}\n")
	echo!("dynamic: ${text(q_dynamic(3))}\n")
	echo!("agg: ${text(q_agg({}))}\n")
	echo!("whole: ${text(q_whole({}))}\n")
	echo!("nested: ${text(q_nested({}))}\n")
	echo!("decode nested: ${decoded}\n")
	echo!("json: ${json}\n")
	echo!("ddl: ${Sql.schema_text(KpSchema.schema)}\n")
	Ok({})
}
