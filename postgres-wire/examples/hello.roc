# One query on basic-cli: open a TCP stream, log in, run a statement with a
# parameter, print the rows, end the session.
#   PGPASSWORD=.. roc examples/hello.roc
app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	pg: "../src/main.roc",
	roc: "nightly-reify-2026-12-16-874f20a",
}

import pf.Duration
import pf.Env
import pf.OsStr
import pf.Random
import pf.Stdout
import pf.Tcp
import pg.Md5
import pg.PgWire

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	tcp = Tcp.connect!("127.0.0.1", 5432, { connect_timeout: Duration.seconds(10), io_timeout: Duration.seconds(60) })?
	stream : PgWire.Transport
	stream = {
		read!: |n| tcp.read_exactly!(n).map_err(|e| Str.inspect(e)),
		write!: |bytes| tcp.write_bytes!(bytes).map_err(|e| Str.inspect(e)),
	}
	# The SCRAM nonce: random bytes from the operating system, as hex.
	seed = Random.seed_u64!()?
	nonce = Md5.to_hex(List.repeat(0, 8).map_with_index(|_, k| seed.shr_zf_wrap((8 * k).to_u8_wrap()).to_u8_wrap()))
	password = Env.var_str!(OsStr.from_str("PGPASSWORD")) ?? ""
	_ = PgWire.startup!(stream, { user: "app", database: "app", password, nonce })?
	reply = PgWire.execute!(stream, "SELECT $1::int8 * 2 AS doubled", [Text("21")])?
	Stdout.line!(Str.inspect(reply.rows))?
	PgWire.terminate!(stream)
	Ok({})
}
