## The default and `CHECK` texts of `verify!`, read into one canonical form.
## Each engine stores these texts rewritten: PostgreSQL adds
## casts and writes `IN` as `= ANY (ARRAY[..])`, SQL Server writes `IN` as `OR`
## in another order and puts each literal in parentheses, MySQL writes
## `NOT (a = b)` as `a <> b` and puts a charset before each string, DuckDB and
## PostgreSQL drop the quotes of plain names. The reader parses the small
## language these texts use (literals, names, comparisons, `AND`, `OR`, `NOT`,
## `IN`, `BETWEEN`, `IS NULL`, arithmetic, casts, a few functions) and
## writes one form for all: casts dropped (a quoted number cast to a number
## type is the number), `BETWEEN` as two comparisons, `>` and `>=` turned
## around, `NOT` of a comparison as the opposite comparison, the items of
## `AND`, `OR`, `IN` and the sides of `=` and `<>` in one order, an `OR` of
## equalities of one name as `IN`, numbers without a trailing `.0` or `e0`.
## A text outside that language is `Err(Unread)`: `verify!` says that it did
## not compare it, and never reports it as drift.
import Sort

Canon :: [].{

	## The canonical text of an expression, or `Err(Unread)`.
	of : Str -> Try(Str, [Unread])
	of = |text| {
		toks = tokens(text)?
		parsed = or_expr(toks, 0)?
		if parsed.at != toks.len() {
			return Err(Unread)
		}
		Ok(show(norm(parsed.node)))
	}

	## The names of the columns an expression reads, or [] when it is unread.
	columns : Str -> List(Str)
	columns = |text| {
		found = match tokens(text) {
			Ok(toks) =>
				match or_expr(toks, 0) {
					Ok(p) => names_of(p.node)
					Err(_) => []
				}
			Err(_) => []
		}
		found.fold([], |acc, x| if (acc.contains(x)) acc else acc.append(x))
	}

	## The expression of each `CHECK (..)` of a column or constraint text
	## (`CHECK (a) CHECK (b)`, `CONSTRAINT "n" CHECK (a)`), in order.
	check_texts : Str -> List(Str)
	check_texts = |text| match tokens(text) {
		Ok(toks) => checks_in(text.to_utf8(), toks, 0, toks.len()).map(|c| c.text)
		Err(_) => []
	}

	## The checks of a `CREATE TABLE` text (SQLite's `sqlite_schema`): each
	## with the name of its `CONSTRAINT` ("" when it has none) and its column
	## ("" for a table constraint).
	table_checks : Str -> Try(List({ name : Str, column : Str, text : Str }), [Unread])
	table_checks = |sql| {
		bytes = sql.to_utf8()
		toks = tokens(sql)?
		open = toks.find_first_index(|t| t.kind == Open) ? |_| Unread
		close = closing(toks, open)?
		var $out = []
		var $start = open + 1
		var $depth = 0
		var $i = open + 1
		while $i <= close {
			tok = toks.get($i) ? |_| Unread
			if tok.kind == Open {
				$depth = $depth + 1
			} else if tok.kind == Close and $i < close {
				$depth = $depth - 1
			}
			if $i == close or (tok.kind == Comma and $depth == 0) {
				$out = $out.concat(part_checks(bytes, toks, $start, $i))
				$start = $i + 1
			}
			$i = $i + 1
		}
		Ok($out)
	}

	## Whether a text has this keyword (lowercase) outside its strings and
	## quoted names: `AUTOINCREMENT` in a `CREATE TABLE` text of SQLite.
	has_word : Str, Str -> Bool
	has_word = |text, w| match tokens(text) {
		Ok(toks) => toks.any(|t| word_is(t, w))
		Err(_) => Bool.False
	}

	## A text of MySQL's `information_schema` (`COLUMN_DEFAULT` of an
	## expression, `CHECK_CLAUSE`) as standard SQL: MySQL escapes the stored
	## text once with `\`, and its string literals escape `'` and `\` with
	## `\`; here each `\` escape of the first kind is removed, and in a string
	## `\'` becomes `''` and `\\` becomes `\`.
	mysql_text : Str -> Str
	mysql_text = |text| {
		once = unescape(text.to_utf8())
		var $out = []
		var $in_string = Bool.False
		var $i = 0
		while $i < once.len() {
			b = once.get($i) ?? 0
			if $in_string and b == '\\' {
				c = once.get($i + 1) ?? 0
				$out = if (c == '\'') $out.append('\'').append('\'') else $out.append(c)
				$i = $i + 2
			} else {
				if b == '\'' {
					if $in_string and once.get($i + 1) == Ok('\'') {
						$out = $out.append(b)
						$i = $i + 1
					} else {
						$in_string = !$in_string
					}
				}
				$out = $out.append(b)
				$i = $i + 1
			}
		}
		Str.from_utf8($out) ?? text
	}

	## An expression, read.
	Node := [
		Lit(Str),
		Col(Str),
		Kw(Str),
		Call(Str, List(Canon.Node)),
		Not(Canon.Node),
		Cmp(Str, Canon.Node, Canon.Node),
		Arith(Str, Canon.Node, Canon.Node),
		And(List(Canon.Node)),
		Or(List(Canon.Node)),
		In(Canon.Node, List(Canon.Node)),
		Between(Canon.Node, Canon.Node, Canon.Node),
		IsNull(Canon.Node, Bool),
		Neg(Canon.Node),
		Cast(Canon.Node, Str),
	]

	## A token: its kind, its text (a name or string without its quotes) and
	## where it is in the bytes of the text.
	Tok : { kind : [Word, Name, Text, Number, Sym, Open, Close, Comma, OpenSq, CloseSq], text : Str, start : U64, end : U64 }
}

# ---------------------------------------------------------------- tokens

tokens : Str -> Try(List(Canon.Tok), [Unread])
tokens = |text| {
	bytes = text.to_utf8()
	n = bytes.len()
	var $out = []
	var $i = 0
	while $i < n {
		b = bytes.get($i) ?? 0
		if b == ' ' or b == '\t' or b == '\n' or b == '\r' {
			$i = $i + 1
		} else if b == '"' or b == '`' {
			q = quoted(bytes, $i, b)?
			$out = $out.append({ kind: Name, text: q.text, start: $i, end: q.end })
			$i = q.end
		} else if b == '[' {
			after_array = match $out.last() {
				Ok(t) => t.kind == Word and t.text.with_ascii_lowercased() == "array"
				Err(_) => Bool.False
			}
			if after_array {
				$out = $out.append({ kind: OpenSq, text: "[", start: $i, end: $i + 1 })
				$i = $i + 1
			} else {
				q = quoted(bytes, $i, ']')?
				$out = $out.append({ kind: Name, text: q.text, start: $i, end: q.end })
				$i = q.end
			}
		} else if b == ']' {
			$out = $out.append({ kind: CloseSq, text: "]", start: $i, end: $i + 1 })
			$i = $i + 1
		} else if b == '\'' {
			q = quoted(bytes, $i, '\'')?
			# A prefix glued to the string: `N'..'`, a charset `_utf8mb4'..'`;
			# a hex string `X'..'` is not read.
			prefix = match $out.last() {
				Ok(t) if t.kind == Word and t.end == $i => t.text
				_ => ""
			}
			if prefix == "X" or prefix == "x" {
				return Err(Unread)
			}
			base = if (prefix == "N" or prefix == "n" or prefix.starts_with("_")) $out.drop_last(1) else $out
			$out = base.append({ kind: Text, text: q.text, start: $i, end: q.end })
			$i = q.end
		} else if is_digit(b) or (b == '.' and is_digit(bytes.get($i + 1) ?? 0)) {
			var $j = $i
			while is_digit(bytes.get($j) ?? 0) or bytes.get($j) == Ok('.') {
				$j = $j + 1
			}
			if bytes.get($j) == Ok('e') or bytes.get($j) == Ok('E') {
				$j = $j + 1
				if bytes.get($j) == Ok('+') or bytes.get($j) == Ok('-') {
					$j = $j + 1
				}
				while is_digit(bytes.get($j) ?? 0) {
					$j = $j + 1
				}
			}
			$out = $out.append({ kind: Number, text: sub(bytes, $i, $j), start: $i, end: $j })
			$i = $j
		} else if is_word(b) {
			var $j = $i
			while is_word(bytes.get($j) ?? 0) or is_digit(bytes.get($j) ?? 0) {
				$j = $j + 1
			}
			$out = $out.append({ kind: Word, text: sub(bytes, $i, $j), start: $i, end: $j })
			$i = $j
		} else if b == '(' {
			$out = $out.append({ kind: Open, text: "(", start: $i, end: $i + 1 })
			$i = $i + 1
		} else if b == ')' {
			$out = $out.append({ kind: Close, text: ")", start: $i, end: $i + 1 })
			$i = $i + 1
		} else if b == ',' {
			$out = $out.append({ kind: Comma, text: ",", start: $i, end: $i + 1 })
			$i = $i + 1
		} else {
			two = sub(bytes, $i, $i + 2)
			if ["<=", ">=", "<>", "!=", "::", "||"].contains(two) {
				$out = $out.append({ kind: Sym, text: two, start: $i, end: $i + 2 })
				$i = $i + 2
			} else if ['=', '<', '>', '+', '-', '*', '/', '%', '&'].contains(b) {
				$out = $out.append({ kind: Sym, text: sub(bytes, $i, $i + 1), start: $i, end: $i + 1 })
				$i = $i + 1
			} else {
				return Err(Unread)
			}
		}
	}
	Ok($out)
}

## A quoted name or string from `start`: its text with the doubled closing
## character read as one, and the index after it.
quoted : List(U8), U64, U8 -> Try({ text : Str, end : U64 }, [Unread])
quoted = |bytes, start, close| {
	var $text = []
	var $j = start + 1
	while $j < bytes.len() {
		c = bytes.get($j) ?? 0
		if c == close {
			if bytes.get($j + 1) == Ok(close) {
				$text = $text.append(c)
				$j = $j + 2
			} else {
				end = $j + 1
				return Str.from_utf8($text).map_ok(|text| { text, end }).map_err(|_| Unread)
			}
		} else {
			$text = $text.append(c)
			$j = $j + 1
		}
	}
	Err(Unread)
}

is_digit : U8 -> Bool
is_digit = |b| b >= '0' and b <= '9'

is_word : U8 -> Bool
is_word = |b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or b == '_' or b == '$' or b >= 128

sub : List(U8), U64, U64 -> Str
sub = |bytes, start, end| Str.from_utf8(bytes.sublist({ start, len: end - start })) ?? ""

## One level of `\` escapes removed.
unescape : List(U8) -> List(U8)
unescape = |bytes| {
	var $out = []
	var $i = 0
	while $i < bytes.len() {
		b = bytes.get($i) ?? 0
		if b == '\\' and $i + 1 < bytes.len() {
			$out = $out.append(bytes.get($i + 1) ?? 0)
			$i = $i + 2
		} else {
			$out = $out.append(b)
			$i = $i + 1
		}
	}
	$out
}

# ---------------------------------------------------------------- CHECK texts

## The index of the `)` that closes the `(` token at `open`.
closing : List(Canon.Tok), U64 -> Try(U64, [Unread])
closing = |toks, open| {
	var $depth = 0
	var $i = open
	while $i < toks.len() {
		tok = toks.get($i) ? |_| Unread
		if tok.kind == Open {
			$depth = $depth + 1
		} else if tok.kind == Close {
			$depth = $depth - 1
			if $depth == 0 {
				return Ok($i)
			}
		}
		$i = $i + 1
	}
	Err(Unread)
}

## Each `CHECK (..)` among the tokens `from` to `to` (not included), outside
## parentheses: the name of the `CONSTRAINT` right before it, and the text.
checks_in : List(U8), List(Canon.Tok), U64, U64 -> List({ name : Str, text : Str })
checks_in = |bytes, toks, from, to| {
	var $out = []
	var $i = from
	while $i < to {
		tok = toks.get($i) ?? { kind: Comma, text: "", start: 0, end: 0 }
		next = toks.get($i + 1) ?? { kind: Comma, text: "", start: 0, end: 0 }
		if tok.kind == Open {
			$i = (closing(toks, $i) ?? to) + 1
		} else if word_is(tok, "check") and next.kind == Open {
			close = closing(toks, $i + 1) ?? to
			name =
				if $i >= from + 2 and word_is(toks.get($i - 2) ?? next, "constraint") {
					(toks.get($i - 1) ?? next).text
				} else {
					""
				}
			inner = (toks.get(close) ?? next).start
			$out = $out.append({ name, text: sub(bytes, next.end, inner).trim() })
			$i = close + 1
		} else {
			$i = $i + 1
		}
	}
	$out
}

## The checks of one part of a `CREATE TABLE` body (tokens `from` to `to`).
part_checks : List(U8), List(Canon.Tok), U64, U64 -> List({ name : Str, column : Str, text : Str })
part_checks = |bytes, toks, from, to| {
	first = toks.get(from) ?? { kind: Comma, text: "", start: 0, end: 0 }
	table_level = ["constraint", "primary", "unique", "foreign", "check"].any(|w| word_is(first, w))
	column = if (table_level) "" else first.text
	checks_in(bytes, toks, from, to).map(|c| { name: c.name, column, text: c.text })
}

word_is : Canon.Tok, Str -> Bool
word_is = |tok, w| tok.kind == Word and tok.text.with_ascii_lowercased() == w

# ---------------------------------------------------------------- parser

Parsed : { node : Canon.Node, at : U64 }

none : Canon.Tok
none = { kind: Comma, text: "", start: 0, end: 0 }

at_kw : List(Canon.Tok), U64, Str -> Bool
at_kw = |toks, at, w| word_is(toks.get(at) ?? none, w)

at_sym : List(Canon.Tok), U64, Str -> Bool
at_sym = |toks, at, s| match toks.get(at) {
	Ok(t) => t.kind == Sym and t.text == s
	Err(_) => Bool.False
}

at_kind : List(Canon.Tok), U64, [Word, Name, Text, Number, Sym, Open, Close, Comma, OpenSq, CloseSq] -> Bool
at_kind = |toks, at, kind| match toks.get(at) {
	Ok(t) => t.kind == kind
	Err(_) => Bool.False
}

or_expr : List(Canon.Tok), U64 -> Try(Parsed, [Unread])
or_expr = |toks, at| {
	first = and_expr(toks, at)?
	var $items = [first.node]
	var $at = first.at
	while at_kw(toks, $at, "or") {
		next = and_expr(toks, $at + 1)?
		$items = $items.append(next.node)
		$at = next.at
	}
	if ($items.len() == 1) Ok(first) else Ok({ node: Or($items), at: $at })
}

and_expr : List(Canon.Tok), U64 -> Try(Parsed, [Unread])
and_expr = |toks, at| {
	first = not_expr(toks, at)?
	var $items = [first.node]
	var $at = first.at
	while at_kw(toks, $at, "and") {
		next = not_expr(toks, $at + 1)?
		$items = $items.append(next.node)
		$at = next.at
	}
	if ($items.len() == 1) Ok(first) else Ok({ node: And($items), at: $at })
}

not_expr : List(Canon.Tok), U64 -> Try(Parsed, [Unread])
not_expr = |toks, at|
	if at_kw(toks, at, "not") {
		inner = not_expr(toks, at + 1)?
		Ok({ node: Not(inner.node), at: inner.at })
	} else {
		pred(toks, at)
	}

pred : List(Canon.Tok), U64 -> Try(Parsed, [Unread])
pred = |toks, at| {
	left = add_expr(toks, at)?
	i = left.at
	op = (toks.get(i) ?? none).text
	if at_kind(toks, i, Sym) and ["=", "<>", "!=", "<", "<=", ">", ">="].contains(op) {
		if at_kw(toks, i + 1, "any") or at_kw(toks, i + 1, "some") {
			# PostgreSQL's `x = ANY (ARRAY[..])`.
			if op != "=" or !at_kind(toks, i + 2, Open) or !at_kw(toks, i + 3, "array") or !at_kind(toks, i + 4, OpenSq) {
				return Err(Unread)
			}
			items = list_of(toks, i + 5, CloseSq)?
			if !at_kind(toks, items.at + 1, Close) {
				return Err(Unread)
			}
			Ok({ node: In(left.node, items.nodes), at: items.at + 2 })
		} else {
			right = add_expr(toks, i + 1)?
			Ok({ node: Cmp(op, left.node, right.node), at: right.at })
		}
	} else if at_kw(toks, i, "is") {
		negated = at_kw(toks, i + 1, "not")
		j = if (negated) i + 2 else i + 1
		if !at_kw(toks, j, "null") {
			return Err(Unread)
		}
		Ok({ node: IsNull(left.node, negated), at: j + 1 })
	} else if at_kw(toks, i, "not") and (at_kw(toks, i + 1, "in") or at_kw(toks, i + 1, "between")) {
		rest = after_left(toks, left.node, i + 1)?
		Ok({ node: Not(rest.node), at: rest.at })
	} else if at_kw(toks, i, "in") or at_kw(toks, i, "between") {
		after_left(toks, left.node, i)
	} else if at_kw(toks, i, "like") or at_kw(toks, i, "not") or at_kw(toks, i, "escape") {
		Err(Unread)
	} else {
		Ok(left)
	}
}

## `IN (..)` or `BETWEEN a AND b` after its left side.
after_left : List(Canon.Tok), Canon.Node, U64 -> Try(Parsed, [Unread])
after_left = |toks, left, i|
	if at_kw(toks, i, "in") {
		if !at_kind(toks, i + 1, Open) {
			return Err(Unread)
		}
		items = list_of(toks, i + 2, Close)?
		Ok({ node: In(left, items.nodes), at: items.at + 1 })
	} else {
		low = add_expr(toks, i + 1)?
		if !at_kw(toks, low.at, "and") {
			return Err(Unread)
		}
		high = add_expr(toks, low.at + 1)?
		Ok({ node: Between(left, low.node, high.node), at: high.at })
	}

## Expressions separated by commas up to the token of kind `end` (its index
## is `at`).
list_of : List(Canon.Tok), U64, [Close, CloseSq] -> Try({ nodes : List(Canon.Node), at : U64 }, [Unread])
list_of = |toks, at, end| {
	end_kind = match end {
		Close => Close
		CloseSq => CloseSq
	}
	if at_kind(toks, at, end_kind) {
		return Ok({ nodes: [], at })
	}
	var $nodes = []
	var $at = at
	var $going = Bool.True
	while $going {
		item = or_expr(toks, $at)?
		$nodes = $nodes.append(item.node)
		if at_kind(toks, item.at, Comma) {
			$at = item.at + 1
		} else if at_kind(toks, item.at, end_kind) {
			$at = item.at
			$going = Bool.False
		} else {
			return Err(Unread)
		}
	}
	Ok({ nodes: $nodes, at: $at })
}

add_expr : List(Canon.Tok), U64 -> Try(Parsed, [Unread])
add_expr = |toks, at| {
	first = mul_expr(toks, at)?
	var $node = first.node
	var $at = first.at
	while at_sym(toks, $at, "+") or at_sym(toks, $at, "-") or at_sym(toks, $at, "||") {
		op = (toks.get($at) ?? none).text
		next = mul_expr(toks, $at + 1)?
		$node = Arith(op, $node, next.node)
		$at = next.at
	}
	Ok({ node: $node, at: $at })
}

mul_expr : List(Canon.Tok), U64 -> Try(Parsed, [Unread])
mul_expr = |toks, at| {
	first = unary(toks, at)?
	var $node = first.node
	var $at = first.at
	while at_sym(toks, $at, "*") or at_sym(toks, $at, "/") or at_sym(toks, $at, "%") {
		op = (toks.get($at) ?? none).text
		next = unary(toks, $at + 1)?
		$node = Arith(op, $node, next.node)
		$at = next.at
	}
	Ok({ node: $node, at: $at })
}

unary : List(Canon.Tok), U64 -> Try(Parsed, [Unread])
unary = |toks, at|
	if at_sym(toks, at, "-") {
		inner = unary(toks, at + 1)?
		Ok({ node: Neg(inner.node), at: inner.at })
	} else if at_sym(toks, at, "+") {
		unary(toks, at + 1)
	} else {
		postfix(toks, at)
	}

## A primary, then its casts (`::type`) and collations (`COLLATE name`).
postfix : List(Canon.Tok), U64 -> Try(Parsed, [Unread])
postfix = |toks, at| {
	first = primary(toks, at)?
	var $node = first.node
	var $at = first.at
	var $going = Bool.True
	while $going {
		if at_sym(toks, $at, "::") {
			ty = type_of(toks, $at + 1)?
			$node = Cast($node, ty.text)
			$at = ty.at
		} else if at_kw(toks, $at, "collate") and (at_kind(toks, $at + 1, Word) or at_kind(toks, $at + 1, Name)) {
			$at = $at + 2
		} else {
			$going = Bool.False
		}
	}
	Ok({ node: $node, at: $at })
}

## A type name: words, then `(n[, m])`, then `[]`.
type_of : List(Canon.Tok), U64 -> Try({ text : Str, at : U64 }, [Unread])
type_of = |toks, at| {
	stops = ["and", "or", "not", "is", "in", "between", "like", "collate", "as"]
	stops_at = |i| stops.any(|w| at_kw(toks, i, w))
	var $words = []
	var $at = at
	while at_kind(toks, $at, Word) and !stops_at($at) {
		$words = $words.append((toks.get($at) ?? none).text.with_ascii_lowercased())
		$at = $at + 1
	}
	if $words.is_empty() {
		return Err(Unread)
	}
	if at_kind(toks, $at, Open) {
		$at = closing(toks, $at)? + 1
	}
	if at_kind(toks, $at, OpenSq) and at_kind(toks, $at + 1, CloseSq) {
		$at = $at + 2
	}
	Ok({ text: Str.join_with($words, " "), at: $at })
}

## The functions the reader knows; any other is `Unread`.
known_calls : List(Str)
known_calls = ["nextval", "isjson", "json_valid", "lower", "upper", "length", "char_length", "len", "octet_length", "abs", "coalesce", "trim"]

## Niladic forms of the current time, and the calls that engines store for them.
clock_words : List(Str)
clock_words = ["current_timestamp", "current_date", "current_time", "localtimestamp", "localtime"]

clock_call : Str -> Try(Str, [NotClock])
clock_call = |name| match name {
	"now" | "getdate" | "get_current_timestamp" | "current_timestamp" => Ok("current_timestamp")
	"current_date" | "today" => Ok("current_date")
	_ => Err(NotClock)
}

primary : List(Canon.Tok), U64 -> Try(Parsed, [Unread])
primary = |toks, at| {
	tok = toks.get(at) ? |_| Unread
	match tok.kind {
		Number => Ok({ node: Lit(number(tok.text)), at: at + 1 })
		Text => Ok({ node: Lit(string(tok.text)), at: at + 1 })
		Name => Ok({ node: Col(tok.text), at: at + 1 })
		Open => {
			inner = or_expr(toks, at + 1)?
			if !at_kind(toks, inner.at, Close) {
				return Err(Unread)
			}
			Ok({ node: inner.node, at: inner.at + 1 })
		}
		Word => word(toks, at, tok.text.with_ascii_lowercased())
		_ => Err(Unread)
	}
}

## A primary that starts with a word.
word : List(Canon.Tok), U64, Str -> Try(Parsed, [Unread])
word = |toks, at, lower| {
	reserved = ["and", "or", "not", "in", "is", "between", "like", "as", "any", "some", "case", "when", "then", "else", "end", "select", "exists", "escape", "collate"]
	if lower == "true" or lower == "false" or lower == "null" {
		Ok({ node: Lit(lower), at: at + 1 })
	} else if lower == "cast" and at_kind(toks, at + 1, Open) {
		value = or_expr(toks, at + 2)?
		if !at_kw(toks, value.at, "as") {
			return Err(Unread)
		}
		ty = type_of(toks, value.at + 1)?
		if !at_kind(toks, ty.at, Close) {
			return Err(Unread)
		}
		Ok({ node: Cast(value.node, ty.text), at: ty.at + 1 })
	} else if lower == "next" and at_kw(toks, at + 1, "value") and at_kw(toks, at + 2, "for") {
		# SQL Server's `NEXT VALUE FOR [seq]`.
		seq = toks.get(at + 3) ? |_| Unread
		if seq.kind != Name and seq.kind != Word {
			return Err(Unread)
		}
		Ok({ node: Call("nextval", [Lit(string(seq.text))]), at: at + 4 })
	} else if at_kind(toks, at + 1, Open) {
		args = list_of(toks, at + 2, Close)?
		match clock_call(lower) {
			Ok(k) if args.nodes.is_empty() => Ok({ node: Kw(k), at: args.at + 1 })
			_ =>
				if known_calls.contains(lower) {
					Ok({ node: Call(lower, args.nodes), at: args.at + 1 })
				} else {
					Err(Unread)
				}
		}
	} else if at_kind(toks, at + 1, Text) and ["date", "time", "timestamp"].contains(lower) {
		# A typed literal, `DATE '2024-01-01'`: the string.
		Ok({ node: Lit(string((toks.get(at + 1) ?? none).text)), at: at + 2 })
	} else if clock_words.contains(lower) {
		Ok({ node: Kw(lower), at: at + 1 })
	} else if reserved.contains(lower) {
		Err(Unread)
	} else {
		Ok({ node: Col((toks.get(at) ?? none).text), at: at + 1 })
	}
}

# ---------------------------------------------------------------- canonical form

## A string literal as the canonical text writes it.
string : Str -> Str
string = |s| "'${s.replace_each("'", "''")}'"

## A number without a sign, in plain decimal: an exponent applied (SQL
## Server writes `0.5E0` as `5.0000000000000000e-001`), no leading zeros, no
## trailing zeros after the point, no point at the end. An exponent beyond
## 400 is kept as it is.
number : Str -> Str
number = |text| {
	lower = text.with_ascii_lowercased()
	(mantissa, exponent) = match lower.split_first("e") {
		Ok(parts) => (parts.before, parts.after)
		Err(_) => (lower, "0")
	}
	(int_part, frac_part) = match mantissa.split_first(".") {
		Ok(parts) => (parts.before, parts.after)
		Err(_) => (mantissa, "")
	}
	shift = I64.from_str(exponent.drop_prefix("+")) ?? 0
	if shift > 400 or shift < -400 {
		return lower
	}
	digits = "${int_part}${frac_part}".to_utf8()
	# The place of the point in `digits`, padded with zeros as needed.
	point = int_part.count_utf8_bytes().to_i64_wrap() + shift
	padded_left = if (point < 0) List.repeat('0', (0 - point).to_u64_wrap()).concat(digits) else digits
	at = if (point < 0) 0 else point.to_u64_wrap()
	padded = if (at > padded_left.len()) padded_left.concat(List.repeat('0', at - padded_left.len())) else padded_left
	whole = Str.from_utf8(padded.take_first(at)) ?? ""
	frac = Str.from_utf8(padded.drop_first(at)) ?? ""
	w = drop_leading_zeros(whole)
	f = drop_zeros(frac)
	if (f == "") w else "${w}.${f}"
}

drop_zeros : Str -> Str
drop_zeros = |s| if (s.ends_with("0")) drop_zeros(s.drop_suffix("0")) else s

drop_leading_zeros : Str -> Str
drop_leading_zeros = |s|
	if s.starts_with("0") and s.count_utf8_bytes() > 1 {
		drop_leading_zeros(s.drop_prefix("0"))
	} else if s == "" {
		"0"
	} else {
		s
	}

is_number : Str -> Bool
is_number = |s| {
	bytes = s.to_utf8()
	!bytes.is_empty() and bytes.all(|b| is_digit(b) or b == '.' or b == 'e' or b == '-' or b == '+') and is_digit(bytes.first() ?? 0)
}

numeric_type : Str -> Bool
numeric_type = |ty| ["int", "bigint", "smallint", "tinyint", "numeric", "decimal", "real", "double", "float"].any(|p| ty.starts_with(p))

## The number in a quoted literal (`'-128'`), with its sign.
quoted_number : Str -> Try(Str, [NotANumber])
quoted_number = |lit| {
	if !lit.starts_with("'") or !lit.ends_with("'") {
		return Err(NotANumber)
	}
	inner = lit.drop_prefix("'").drop_suffix("'")
	if inner.starts_with("-") and is_number(inner.drop_prefix("-")) {
		Ok(negative(number(inner.drop_prefix("-"))))
	} else if is_number(inner) {
		Ok(number(inner))
	} else {
		Err(NotANumber)
	}
}

negative : Str -> Str
negative = |n| if (n == "0") n else "-${n}"

norm : Canon.Node -> Canon.Node
norm = |node| match node {
	Cast(x, ty) => {
		inner = norm(x)
		match inner {
			Lit(s) if numeric_type(ty) =>
				match quoted_number(s) {
					Ok(n) => Lit(n)
					Err(_) => inner
				}
			_ => inner
		}
	}
	Neg(x) =>
		match norm(x) {
			Lit(s) if is_number(s) => Lit(negative(s))
			y => Neg(y)
		}
	Cmp(op, a, b) => compare(op, norm(a), norm(b))
	Not(x) =>
		match norm(x) {
			Cmp(op, a, b) => compare(opposite(op), a, b)
			Not(y) => y
			IsNull(y, negated) => IsNull(y, !negated)
			y => Not(y)
		}
	Between(e, low, high) => norm(And([Cmp("<=", low, e), Cmp("<=", e, high)]))
	And(xs) => And(sorted(xs.map(norm).join_map(|x| and_items(x))))
	Or(xs) => or_of(sorted(xs.map(norm).join_map(|x| or_items(x))))
	In(x, items) =>
		match sorted(items.map(norm)) {
			[one] => compare("=", norm(x), one)
			many => In(norm(x), many)
		}
	Call(f, args) => Call(f, args.map(norm))
	Arith(op, a, b) => Arith(op, norm(a), norm(b))
	IsNull(x, negated) => IsNull(norm(x), negated)
	other => other
}

and_items : Canon.Node -> List(Canon.Node)
and_items = |n| match n {
	And(xs) => xs
	x => [x]
}

or_items : Canon.Node -> List(Canon.Node)
or_items = |n| match n {
	Or(xs) => xs
	x => [x]
}

## An `OR` of equalities of one name with literals is its `IN`.
or_of : List(Canon.Node) -> Canon.Node
or_of = |items| {
	pairs = items.keep_oks(
		|x| match x {
			Cmp("=", Lit(l), other) => Ok((other, Lit(l)))
			Cmp("=", other, Lit(l)) => Ok((other, Lit(l)))
			_ => Err(NoPair)
		},
	)
	first = pairs.first().map_ok(|p| show(p.0)) ?? ""
	if pairs.len() == items.len() and items.len() > 1 and pairs.all(|p| show(p.0) == first) {
		In((pairs.first() ?? (Lit(""), Lit(""))).0, sorted(pairs.map(|p| p.1)))
	} else {
		Or(items)
	}
}

## A comparison in its canonical form: `>` and `>=` turned around, `!=` as
## `<>`, the sides of `=` and `<>` in order.
compare : Str, Canon.Node, Canon.Node -> Canon.Node
compare = |op, a, b| match op {
	">" => Cmp("<", b, a)
	">=" => Cmp("<=", b, a)
	"=" | "<>" | "!=" => {
		o = if (op == "=") "=" else "<>"
		if (text_order(show(a), show(b)) == After) Cmp(o, b, a) else Cmp(o, a, b)
	}
	_ => Cmp(op, a, b)
}

opposite : Str -> Str
opposite = |op| match op {
	"=" => "<>"
	"<>" | "!=" => "="
	"<" => ">="
	"<=" => ">"
	">" => "<="
	_ => "<"
}

sorted : List(Canon.Node) -> List(Canon.Node)
sorted = |nodes| Sort.by_text(nodes, nodes.map(show))

text_order : Str, Str -> [Before, Same, After]
text_order = |a, b| {
	x = a.to_utf8()
	y = b.to_utf8()
	var $i = 0
	while $i < x.len() and $i < y.len() {
		p = x.get($i) ?? 0
		q = y.get($i) ?? 0
		if p < q {
			return Before
		}
		if p > q {
			return After
		}
		$i = $i + 1
	}
	if (x.len() < y.len()) Before else if (x.len() > y.len()) After else Same
}

show : Canon.Node -> Str
show = |node| match node {
	Lit(s) => s
	Col(n) => "\"${n.replace_each("\"", "\"\"")}\""
	Kw(k) => k
	Call(f, args) => "${f}(${Str.join_with(args.map(show), ", ")})"
	Not(x) => "(not ${show(x)})"
	Cmp(op, a, b) => "(${show(a)} ${op} ${show(b)})"
	Arith(op, a, b) => "(${show(a)} ${op} ${show(b)})"
	And(xs) => "(${Str.join_with(xs.map(show), " and ")})"
	Or(xs) => "(${Str.join_with(xs.map(show), " or ")})"
	In(x, items) => "(${show(x)} in (${Str.join_with(items.map(show), ", ")}))"
	Between(e, low, high) => "(${show(e)} between ${show(low)} and ${show(high)})"
	IsNull(x, negated) => "(${show(x)} is ${if (negated) "not " else ""}null)"
	Neg(x) => "(-${show(x)})"
	Cast(x, ty) => "cast(${show(x)} as ${ty})"
}

names_of : Canon.Node -> List(Str)
names_of = |node| match node {
	Col(n) => [n]
	Call(_, args) => args.join_map(names_of)
	Not(x) | Neg(x) | Cast(x, _) | IsNull(x, _) => names_of(x)
	Cmp(_, a, b) | Arith(_, a, b) => names_of(a).concat(names_of(b))
	And(xs) | Or(xs) => xs.join_map(names_of)
	In(x, items) => names_of(x).concat(items.join_map(names_of))
	Between(e, low, high) => names_of(e).concat(names_of(low)).concat(names_of(high))
	_ => []
}

# ---------------------------------------------------------------- tests

# The forms of each engine against the text the package renders (the probes of 03 R220).
same : Str, Str -> Bool
same = |a, b| match (Canon.of(a), Canon.of(b)) {
	(Ok(x), Ok(y)) => x == y
	_ => Bool.False
}

# PostgreSQL's `pg_get_expr`.
expect same("(('-100'::integer <= score) AND (score <= 100))", "((-100 <= \"score\") AND (\"score\" <= 100))")
expect same("((i8 >= '-128'::integer) AND (i8 <= 127))", "\"i8\" BETWEEN -128 AND 127")
expect same("((u32 >= 0) AND (u32 <= '4294967295'::bigint))", "\"u32\" BETWEEN 0 AND 4294967295")
expect same("(role = ANY (ARRAY['Admin'::text, 'Author'::text, 'Reader'::text]))", "\"role\" IN ('Admin', 'Author', 'Reader')")
expect same("(NOT (name = ''::text))", "(NOT (\"name\" = ''))")
expect same("(0.0 < amount)", "(0.0 < \"amount\")")
expect same("'Reader'::text", "'Reader'")
expect same("true", "TRUE")

# DuckDB's `duckdb_constraints()` and `duckdb_columns()`.
expect same("(\"role\" IN ('Lead', 'Member'))", "\"role\" IN ('Lead', 'Member')")
expect same("(NOT (person = ''))", "(NOT (\"person\" = ''))")
expect same("(i8 BETWEEN -128 AND 127)", "\"i8\" BETWEEN -128 AND 127")

# MySQL's `information_schema`, after `mysql_text`.
expect Canon.mysql_text("_utf8mb4\\'it\\\\\\'s\\'") == "_utf8mb4'it''s'"
expect same(Canon.mysql_text("_utf8mb4\\'Member\\'"), "'Member'")
expect same(Canon.mysql_text("(`role` in (_utf8mb4\\'Lead\\',_utf8mb4\\'Member\\'))"), "`role` IN ('Lead', 'Member')")
expect same("(`person` <> _utf8mb4'')", "(NOT (`person` = ''))")
expect same("(`i8` between -(128) and 127)", "`i8` BETWEEN -128 AND 127")
expect same("1.5e0", "1.5")
expect same("(5.0000000000000000e-001)", "0.5E0")
expect same("4294967295.", "4294967295")
expect same("1.5000000000000000e+002", "150")
expect same("0.0", "0")
expect !same("1.5e1", "1.5")

# SQL Server's `sys.check_constraints` and `sys.default_constraints`.
expect same("([rank]=(N'Silver') collate Latin1_General_100_BIN2 OR [rank]=(N'Gold') collate Latin1_General_100_BIN2)", "[rank] IN (N'Gold' COLLATE Latin1_General_100_BIN2, N'Silver' COLLATE Latin1_General_100_BIN2)")
expect same("(NOT [person]=(N'') collate Latin1_General_100_BIN2)", "(NOT ([person] = N'' COLLATE Latin1_General_100_BIN2))")
expect same("([u32]>=(0) AND [u32]<=(4294967295.))", "[u32] BETWEEN 0 AND 4294967295")
expect same("(isjson([body])=(1))", "ISJSON([body]) = 1")
expect same("((N'Member') collate Latin1_General_100_BIN2)", "N'Member' COLLATE Latin1_General_100_BIN2")
expect same("((1))", "1")
expect same("(getdate())", "CURRENT_TIMESTAMP")

# What differs stays different.
expect !same("(0 <= price)", "(0 < \"price\")")
expect !same("'Reader'::text", "'Admin'")
expect !same("\"role\" IN ('A', 'B')", "\"role\" IN ('A', 'B', 'C')")
expect !same("(1)", "'1'")
expect !same("((-100 <= \"score\") AND (\"score\" <= 100))", "((-100 <= \"score\") OR (\"score\" <= 100))")

# Unread texts.
expect Canon.of("(name ~~ 'a%'::text)") == Err(Unread)
expect Canon.of("x LIKE 'a%'") == Err(Unread)
expect Canon.of("my_function(x)") == Err(Unread)
expect Canon.of("CASE WHEN a THEN 1 END") == Err(Unread)
expect Canon.of("X'00'") == Err(Unread)

# The checks of a CREATE TABLE text, and of a column's text.
expect
	Canon.table_checks("CREATE TABLE \"t\" (\"a\" INTEGER NOT NULL DEFAULT (1) CHECK (\"a\" IN (0, 1)), \"b\" TEXT CONSTRAINT \"b_ok\" CHECK (\"b\" <> ''), CONSTRAINT \"t_n\" CHECK ((0 <= \"a\")), PRIMARY KEY (\"a\")) STRICT")
		== Ok([{ name: "", column: "a", text: "\"a\" IN (0, 1)" }, { name: "b_ok", column: "b", text: "\"b\" <> ''" }, { name: "t_n", column: "", text: "(0 <= \"a\")" }])
expect Canon.check_texts("CHECK (\"a\" > 0) CHECK (\"a\" < 9)") == ["\"a\" > 0", "\"a\" < 9"]
expect Canon.columns("((0 <= \"qty\") AND (qty <= \"max\"))") == ["qty", "max"]

# SQLite's text of a table with `AUTOINCREMENT` and a new UUID as a default
# (`random() & 3`): its check is read, and the word is found outside strings.
lite_uuid_table = "CREATE TABLE \"t\" (\"id\" INTEGER PRIMARY KEY AUTOINCREMENT CHECK (\"id\" > 0), \"u\" TEXT NOT NULL DEFAULT ((lower(hex(randomblob(4))) || '-' || substr('89ab', 1 + (random() & 3), 1)))) STRICT"
expect Canon.table_checks(lite_uuid_table) == Ok([{ name: "", column: "id", text: "\"id\" > 0" }])
expect Canon.has_word(lite_uuid_table, "autoincrement") and !Canon.has_word("CREATE TABLE \"autoincrement\" (\"a\" TEXT DEFAULT ('autoincrement'))", "autoincrement")
