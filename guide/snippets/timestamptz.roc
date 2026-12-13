# `Postgres.Timestamptz`: equal and ordered by the instant.
# Run: roc test guide/snippets/timestamptz.roc
app [] {
	roc: "nightly-reify-2026-12-08-2ceefc5",
	sql: "../../src/main.roc",
}

import sql.Postgres

# snippet: compare
a = Postgres.Timestamptz.from_str("2026-11-25T12:00:00+02:00") ?? Postgres.Timestamptz.from_micros(0)

b = Postgres.Timestamptz.from_str("2026-11-25T10:00:00Z") ?? Postgres.Timestamptz.from_micros(0)

# One instant, two offsets: `==` is true, the text differs.
expect a == b
expect a.to_str() != b.to_str()
# When the offset matters, compare it too.
expect a.offset_minutes() == 120 and b.offset_minutes() == 0
# A text with no offset names no instant: it is refused.
expect Postgres.Timestamptz.from_str("2026-11-25T10:00:00").is_err()
# snippet end: compare

main! = |_args| {
	echo!(a.to_str())
	Ok({})
}
