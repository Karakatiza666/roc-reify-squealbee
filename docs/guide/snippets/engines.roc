app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../../src/main.roc",
}

# snippet: body
# DuckDB, MySQL and SQL Server have no driver in this package: write a
# `Dialect.Driver` for your platform, or take the SQL and the parameters
# with `to_sql()` and `params()` and send them with a client of your own.
# scripts/bundle_test.sh builds this file against the release bundle too.
import pf.OsStr
import pf.Stdout
import sql.Sql
import sql.Duckdb
import sql.Mysql
import sql.Mssql

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

User : { id : I64, name : Str, score : I64 }

NewUser : { name : Str, score : I64 }

## A table for any database type: each use names its own.
users : {} -> Sql.Table(db, User, NewUser)
users = |{}| Sql.table("users")

top_duck : I64 -> Sql.Prepared(Duck, List(Str))
top_duck = |min| Sql.from(users({})).filter(|u| u.score >= min).order_by(|u| u.score, Desc).limit(10).select(|u| u.name).ready()

top_my : I64 -> Sql.Prepared(My, List(Str))
top_my = |min| Sql.from(users({})).filter(|u| u.score >= min).order_by(|u| u.score, Desc).limit(10).select(|u| u.name).ready()

top_ms : I64 -> Sql.Prepared(Ms, List(Str))
top_ms = |min| Sql.from(users({})).filter(|u| u.score >= min).order_by(|u| u.score, Desc).limit(10).select(|u| u.name).ready()

## The text of each statement, one to a line.
text : Try(List(Sql.Step), [Db(Sql.Error)]) -> Str
text = |steps| match steps {
	Ok(xs) => Str.join_with(xs.map(|x| x.sql), "\n")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

expect text(top_duck(5).to_sql()) == "SELECT \"t1\".\"name\" AS \"value\" FROM \"users\" AS \"t1\" WHERE ($1::BIGINT <= \"t1\".\"score\") ORDER BY \"t1\".\"score\" DESC LIMIT 10"
expect text(top_my(5).to_sql()) == "SELECT `t1`.`name` AS `value` FROM `users` AS `t1` WHERE (? <= `t1`.`score`) ORDER BY `t1`.`score` DESC LIMIT 10"
expect text(top_ms(5).to_sql()) == "SELECT [t1].[name] AS [value] FROM [users] AS [t1] WHERE (@p1 <= [t1].[score]) ORDER BY [t1].[score] DESC OFFSET 0 ROWS FETCH NEXT 10 ROWS ONLY"

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	Stdout.line!(text(top_duck(5).to_sql()))?
	Stdout.line!(text(top_my(5).to_sql()))?
	Stdout.line!(text(top_ms(5).to_sql()))?
	# The values to bind, one list for each statement.
	Stdout.line!(Str.inspect(top_ms(5).params()))
}
# snippet end: body
