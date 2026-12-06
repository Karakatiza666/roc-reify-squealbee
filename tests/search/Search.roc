import sql.Sql
import sql.Sqlite

## The search example of Phase 6 (05 §15: "a search example with optional
## filters and a page total"), shared by `cli.roc`: a catalogue of items, a
## search form whose every field is optional, and a page of results with the
## number of all results (05 §3.8, §3.10).
##
## Each filter is a `Sql.Clause`, a value translated while the compiler runs
## and holding its own captured values; the search puts together the ones the
## form asks for when the program runs, adds a sort key whose direction the
## form chooses, and a page (`limit`, `offset`), and runs the page and its
## total as two statements in one request (`ready_paged`). Every search is
## checked against the same search done in plain Roc over the fixture rows,
## with the very same predicate functions.
Search :: [].{

	## SQLite 3.37 without JSON1: the floor (03 U1, P1).
	Lite : Sqlite.Db({})

	Item : { id : I64, name : Str, category : Str, price : I64, rating : Try(I64, [Null]) }

	NewItem : { name : Str, category : Str, price : I64, rating : Try(I64, [Null]) }

	## The search form: every filter may be absent.
	Form : {
		prefix : Try(Str, [None]),
		categories : List(Str),
		min_price : Try(I64, [None]),
		max_price : Try(I64, [None]),
		rated : Try(I64, [None]),
		sort : [Cheapest, Dearest, BestRated, WorstRated],
		page : U64,
	}

	## One check: its name, and the problem when its result is not the
	## expected value.
	Outcome : { name : Str, problem : Try({}, Str) }

	## A page of results.
	page_size : U64
	page_size = 3

	## The search, as a dynamic statement (05 §3.8): each clause is present
	## only when the form has its value.
	search : Search.Form -> Sql.Dynamic(Search.Lite, Search.Item)
	search = |form| {
		base = items.dynamic()
		with_prefix = match form.prefix {
			Ok(text) => base.filter(named(text))
			Err(_) => base
		}
		with_categories = if (form.categories.is_empty()) with_prefix else with_prefix.filter(Sql.Clause.any_of(form.categories.map(in_category)))
		with_min = match form.min_price {
			Ok(p) => with_categories.filter(costs_at_least(p))
			Err(_) => with_categories
		}
		with_max = match form.max_price {
			Ok(p) => with_min.filter(costs_at_most(p))
			Err(_) => with_min
		}
		with_rating = match form.rated {
			Ok(r) => with_max.filter(rated_at_least(r))
			Err(_) => with_max
		}
		sorted = match form.sort {
			Cheapest => with_rating.order(by_price, Asc)
			Dearest => with_rating.order(by_price, Desc)
			BestRated => with_rating.order(by_rating, Desc)
			WorstRated => with_rating.order(by_rating, Asc)
		}
		sorted.order(by_id, Asc).limit(Search.page_size).offset(form.page * Search.page_size)
	}

	## The same search in plain Roc over the fixture rows.
	expected : Search.Form -> Sql.Page(Search.Item)
	expected = |form| {
		kept = item_rows.keep_if(|i| matches(form, i))
		sorted = kept.sort_with(|a, b| item_order(form, a, b))
		{ rows: sorted.drop_first(form.page * Search.page_size).take_first(Search.page_size), total: kept.len() }
	}

	## Creates the table, writes the fixture rows, runs every search, and
	## reports each one with `report!`. The result is the number of checks
	## that failed.
	run_all! : Sql.Conn(Search.Lite), (Search.Outcome => {}) => Try(U64, [Db(Sql.Error)])
	run_all! = |conn, report!| {
		_ = conn.run!(Sql.create([items_def]))?
		_ = conn.run!(item_new.insert_many(new_items).ready())?
		var $failed = 0
		for (name, form) in forms {
			got = conn.run!(Search.search(form).ready_paged())
			want = Search.expected(form)
			outcome = {
				name,
				problem: match got {
					Ok(page) if page == want => Ok({})
					_ => Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}")
				},
			}
			match outcome.problem {
				Ok(_) => {}
				Err(_) => {
					$failed = $failed + 1
				}
			}
			report!(outcome)
		}
		# A clause's captured value is a bound parameter, never SQL text.
		quoted = conn.run!(Search.search({ ..no_form, prefix: Ok("x' OR '1'='1") }).ready_paged())
		injection = { name: "a quote in a captured value is a parameter", problem: if (quoted == Ok({ rows: [], total: 0 })) Ok({}) else Err("got ${Str.inspect(quoted)}") }
		report!(injection)
		Ok($failed + (if (injection.problem.is_ok()) 0 else 1))
	}
}

# ---------------------------------------------------------------------------
# The table and its rows.

items : Sql.Table(Search.Lite, Search.Item)
items = Sql.table("items")

item_new : Sql.Into(Search.Lite, Search.Item, Search.NewItem)
item_new = items.into()

items_def : Sql.Defined(Search.Lite)
items_def = items.define().identity(|i| i.id).insert_type(item_new).done()

new_items : List(Search.NewItem)
new_items = [
	{ name: "apple", category: "fruit", price: 3, rating: Ok(4) },
	{ name: "apricot", category: "fruit", price: 5, rating: Err(Null) },
	{ name: "banana", category: "fruit", price: 2, rating: Ok(5) },
	{ name: "basil", category: "herb", price: 4, rating: Ok(3) },
	{ name: "bay leaf", category: "herb", price: 6, rating: Err(Null) },
	{ name: "carrot", category: "vegetable", price: 1, rating: Ok(4) },
	{ name: "cabbage", category: "vegetable", price: 3, rating: Ok(2) },
	{ name: "chive", category: "herb", price: 2, rating: Ok(5) },
	{ name: "avocado", category: "fruit", price: 9, rating: Ok(5) },
	{ name: "aubergine", category: "vegetable", price: 7, rating: Err(Null) },
]

item_rows : List(Search.Item)
item_rows = new_items.map_with_index(|n, i| { id: i.to_i64_wrap() + 1, name: n.name, category: n.category, price: n.price, rating: n.rating })

# ---------------------------------------------------------------------------
# The clauses and sort keys: each a value translated while the compiler runs.
# A clause that captures a name bound by a `match` pattern is written in a
# helper like these (05 §3.8).

named_like : Search.Item, Str -> Bool
named_like = |i, text| i.name.starts_with(text)

in_category_of : Search.Item, Str -> Bool
in_category_of = |i, c| i.category == c

rating_at_least : Search.Item, I64 -> Bool
rating_at_least = |i, r| match i.rating {
	Ok(x) => x >= r
	Err(_) => Bool.False
}

named : Str -> Sql.Clause(Search.Lite, Search.Item)
named = |text| items.clause(|i| named_like(i, text))

in_category : Str -> Sql.Clause(Search.Lite, Search.Item)
in_category = |c| items.clause(|i| in_category_of(i, c))

costs_at_least : I64 -> Sql.Clause(Search.Lite, Search.Item)
costs_at_least = |p| items.clause(|i| i.price >= p)

costs_at_most : I64 -> Sql.Clause(Search.Lite, Search.Item)
costs_at_most = |p| items.clause(|i| i.price <= p)

rated_at_least : I64 -> Sql.Clause(Search.Lite, Search.Item)
rated_at_least = |r| items.clause(|i| rating_at_least(i, r))

by_price : Sql.Order(Search.Lite, Search.Item)
by_price = items.order(|i| i.price)

## A nullable key: unrated items first when ascending, last when descending (03 R3).
by_rating : Sql.Order(Search.Lite, Search.Item)
by_rating = items.order(|i| i.rating)

by_id : Sql.Order(Search.Lite, Search.Item)
by_id = items.order(|i| i.id)

# ---------------------------------------------------------------------------
# Plain Roc.

matches : Search.Form, Search.Item -> Bool
matches = |form, i| {
	prefix = match form.prefix {
		Ok(text) => named_like(i, text)
		Err(_) => Bool.True
	}
	category = form.categories.is_empty() or form.categories.any(|c| in_category_of(i, c))
	min = match form.min_price {
		Ok(p) => i.price >= p
		Err(_) => Bool.True
	}
	max = match form.max_price {
		Ok(p) => i.price <= p
		Err(_) => Bool.True
	}
	rated = match form.rated {
		Ok(r) => rating_at_least(i, r)
		Err(_) => Bool.True
	}
	prefix and category and min and max and rated
}

## The form's key in its direction, then the id.
item_order : Search.Form, Search.Item, Search.Item -> [Before, Same, After]
item_order = |form, a, b| {
	first = match form.sort {
		Cheapest => cmp(a.price, b.price)
		Dearest => cmp(b.price, a.price)
		BestRated => cmp_nullable(b.rating, a.rating)
		WorstRated => cmp_nullable(a.rating, b.rating)
	}
	match first {
		Same => cmp(a.id, b.id)
		other => other
	}
}

cmp : I64, I64 -> [Before, Same, After]
cmp = |x, y| if (x < y) Before else if (x > y) After else Same

## Ascending, an absent value before every present one.
cmp_nullable : Try(I64, [Null]), Try(I64, [Null]) -> [Before, Same, After]
cmp_nullable = |x, y| match (x, y) {
	(Err(_), Ok(_)) => Before
	(Ok(_), Err(_)) => After
	(Ok(p), Ok(q)) => cmp(p, q)
	_ => Same
}

no_form : Search.Form
no_form = { prefix: Err(None), categories: [], min_price: Err(None), max_price: Err(None), rated: Err(None), sort: Cheapest, page: 0 }

## The searches the example runs: no filter, each filter alone, all of them
## together, every sort, and pages past the first and past the end.
forms : List((Str, Search.Form))
forms = [
	("no filter, cheapest first", no_form),
	("no filter, page 2", { ..no_form, page: 1 }),
	("no filter, past the last page", { ..no_form, page: 9 }),
	("names starting with a", { ..no_form, prefix: Ok("a") }),
	("herbs or vegetables", { ..no_form, categories: ["herb", "vegetable"] }),
	("price from 3", { ..no_form, min_price: Ok(3) }),
	("price up to 3", { ..no_form, max_price: Ok(3) }),
	("rated 4 or more", { ..no_form, rated: Ok(4) }),
	("every filter", { prefix: Ok("a"), categories: ["fruit", "vegetable"], min_price: Ok(2), max_price: Ok(9), rated: Ok(4), sort: Dearest, page: 0 }),
	("dearest first", { ..no_form, sort: Dearest }),
	("best rated first, unrated last", { ..no_form, sort: BestRated }),
	("worst rated first, unrated first", { ..no_form, sort: WorstRated }),
	("worst rated, page 3", { ..no_form, sort: WorstRated, page: 2 }),
	("fruit by rating, page 2", { ..no_form, categories: ["fruit"], sort: BestRated, page: 1 }),
	("no match", { ..no_form, prefix: Ok("zz") }),
]
