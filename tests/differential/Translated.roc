## The differential cases of Phase 2: statements the translator builds from
## lambdas, run on PostgreSQL 15, SQLite 3.37.2 without JSON1 and a current
## SQLite, against the rows the same lambdas give as plain Roc (05 §13.1).
##
## Each query is written once, generic over the dialect, and rendered at each
## target by the typed helpers `pg`, `lite`, `lite_json` and `lite_new`, which
## fix the dialect at the call. Each lambda that plain Roc can run is a named
## function, used both in the query and in the expected rows, so the SQL is
## compared with the Roc meaning of the very same code. Where a clause reads
## what plain Roc cannot (a table's `rows(s)`, a window function), the expected
## rows are computed by plain Roc over the fixture lists instead.
##
## Fixture `roc` (tests/differential.py): the tables `people` and `teams`
## below, with absent values, an empty string, Unicode, a large number, a
## negative number, duplicate names, a team with no people and people whose
## team has no row.
import sql.Sql
import sql.Sqlite
import sql.Postgres
import sql.Duckdb
import sql.Mysql
import sql.Mssql
import Case
import Polarity

Translated :: {}.{
	cases : List(Case.Tr)
	cases = Translated.builtins
		.concat(Translated.nulls)
		.concat(Translated.lists)
		.concat(Translated.ordering)
		.concat(Translated.joins)
		.concat(Translated.aggregates)
		.concat(Translated.windows)
		.concat(Translated.subqueries)
		.concat(Translated.ctes)
		.concat(Translated.set_ops)
		.concat(Translated.polarity)
		.concat(Translated.column_types)
		.concat(Translated.dynamic)
		.concat(Translated.paged)
		.concat(Translated.one_row)
		.concat(Translated.text_and_clock)
		.concat(Translated.nested)
		.concat(Translated.numerics)
		.concat(Translated.typed_keys)

	# -------------------------------------------------------------------
	# Dynamic statements (05 §3.8, §4.7; Phase 6): a search whose clauses are
	# present or absent when the program runs, ordered by a key whose
	# direction is chosen then (a nullable key with the 03 R3 placement), and
	# paged with a run-time `LIMIT` and `OFFSET`; compared with plain Roc
	# filtering, sorting and paging of the fixture, with the very same
	# predicate functions. Every combination of the three optional clauses.

	dynamic : List(Case.Tr)
	dynamic = combinations.map(
		|f| ordered("search_${form_name(f)}", "dynamic", [pg(search(f).ready()), duck(search(f).ready()), my(search(f).ready()), ms(search(f).ready()), lite(search(f).ready())], searched(f)),
	)
		.concat([
			ordered("search_score_asc", "dynamic", [pg(search(sorted(ByScore, Bool.False)).ready()), duck(search(sorted(ByScore, Bool.False)).ready()), my(search(sorted(ByScore, Bool.False)).ready()), ms(search(sorted(ByScore, Bool.False)).ready()), lite(search(sorted(ByScore, Bool.False)).ready())], searched(sorted(ByScore, Bool.False))),
			ordered("search_score_desc", "dynamic", [pg(search(sorted(ByScore, Bool.True)).ready()), duck(search(sorted(ByScore, Bool.True)).ready()), my(search(sorted(ByScore, Bool.True)).ready()), ms(search(sorted(ByScore, Bool.True)).ready()), lite(search(sorted(ByScore, Bool.True)).ready())], searched(sorted(ByScore, Bool.True))),
			ordered("search_team_asc", "dynamic", [pg(search(sorted(ByTeam, Bool.False)).ready()), duck(search(sorted(ByTeam, Bool.False)).ready()), my(search(sorted(ByTeam, Bool.False)).ready()), ms(search(sorted(ByTeam, Bool.False)).ready()), lite(search(sorted(ByTeam, Bool.False)).ready())], searched(sorted(ByTeam, Bool.False))),
			ordered("search_team_desc", "dynamic", [pg(search(sorted(ByTeam, Bool.True)).ready()), duck(search(sorted(ByTeam, Bool.True)).ready()), my(search(sorted(ByTeam, Bool.True)).ready()), ms(search(sorted(ByTeam, Bool.True)).ready()), lite(search(sorted(ByTeam, Bool.True)).ready())], searched(sorted(ByTeam, Bool.True))),
			ordered("search_page_0", "dynamic", [pg(search(paging(0)).ready()), duck(search(paging(0)).ready()), my(search(paging(0)).ready()), ms(search(paging(0)).ready()), lite(search(paging(0)).ready())], searched(paging(0))),
			ordered("search_page_2", "dynamic", [pg(search(paging(2)).ready()), duck(search(paging(2)).ready()), my(search(paging(2)).ready()), ms(search(paging(2)).ready()), lite(search(paging(2)).ready())], searched(paging(2))),
			ordered("search_page_past_end", "dynamic", [pg(search(paging(9)).ready()), duck(search(paging(9)).ready()), my(search(paging(9)).ready()), ms(search(paging(9)).ready()), lite(search(paging(9)).ready())], searched(paging(9))),
			# `any_of([])` holds for no row, as `List.any` of nothing.
			both("any_of_empty", "dynamic", [pg(no_clause({}).ready()), duck(no_clause({}).ready()), my(no_clause({}).ready()), ms(no_clause({}).ready()), lite(no_clause({}).ready())], empty_cards),
			# A projection as the base, with its clauses and sort key over the result.
			ordered("selected_base", "dynamic", [pg(selected_search(3, Bool.True).ready()), duck(selected_search(3, Bool.True).ready()), my(selected_search(3, Bool.True).ready()), ms(selected_search(3, Bool.True).ready()), lite(selected_search(3, Bool.True).ready())], selected_rows(3, Bool.True)),
			# A join written again in each clause (03 Q3): a clause over the outer-joined side.
			both("joined_base", "dynamic", [pg(joined_search("red").ready()), duck(joined_search("red").ready()), my(joined_search("red").ready()), ms(joined_search("red").ready()), lite(joined_search("red").ready())], joined_rows("red")),
			both("joined_base_none", "dynamic", [pg(joined_search_all({}).ready()), duck(joined_search_all({}).ready()), my(joined_search_all({}).ready()), ms(joined_search_all({}).ready()), lite(joined_search_all({}).ready())], joined_rows_all),
		])

	# -------------------------------------------------------------------
	# One row and one value (03 R230, R232): `ready_one` adds `LIMIT 1` unless
	# the chain has a limit, and the engine's first row is the result;
	# `ready_value` reads the one row of `totals`, also over no rows.

	one_row : List(Case.Tr)
	one_row = [
		both("one_by_key", "one_row", [pg(q_one_by_id(3)), duck(q_one_by_id(3)), my(q_one_by_id(3)), ms(q_one_by_id(3)), lite(q_one_by_id(3))], card_rows.keep_if(|c| c.id == 3)),
		both("one_none", "one_row", [pg(q_one_by_id(99)), duck(q_one_by_id(99)), my(q_one_by_id(99)), ms(q_one_by_id(99)), lite(q_one_by_id(99))], empty_cards),
		both("one_top", "one_row", [pg(q_one_top({})), duck(q_one_top({})), my(q_one_top({})), ms(q_one_top({})), lite(q_one_top({}))], card_rows.sort_with(score_then_id).take_first(1)),
		both("one_own_limit", "one_row", [pg(q_one_offset(2)), duck(q_one_offset(2)), my(q_one_offset(2)), ms(q_one_offset(2)), lite(q_one_offset(2))], card_rows.sort_with(score_then_id).drop_first(2).take_first(1)),
		both("one_dynamic", "one_row", [pg(search(sorted(ByScore, Bool.True)).ready_one()), duck(search(sorted(ByScore, Bool.True)).ready_one()), my(search(sorted(ByScore, Bool.True)).ready_one()), ms(search(sorted(ByScore, Bool.True)).ready_one()), lite(search(sorted(ByScore, Bool.True)).ready_one())], searched(sorted(ByScore, Bool.True)).take_first(1)),
		# A statement with a limit of its own keeps it: the engine gives the
		# page, and the decoder takes its first row (tests/runner: `ready_one`).
		ordered("one_dynamic_page", "one_row", [pg(search(paging(1)).ready_one()), duck(search(paging(1)).ready_one()), my(search(paging(1)).ready_one()), ms(search(paging(1)).ready_one()), lite(search(paging(1)).ready_one())], searched(paging(1))),
		# At most one row (03 R297): `ready_single` adds `LIMIT 2` unless the
		# chain has a limit, so the engine gives 0, 1 or 2 rows, and the
		# decoder reads them as `NotFound`, the row or `MoreThanOne`.
		both("single_none", "one_row", [pg(q_single_name("zed")), duck(q_single_name("zed")), my(q_single_name("zed")), ms(q_single_name("zed")), lite(q_single_name("zed"))], empty_cards),
		both("single_one", "one_row", [pg(q_single_name("bob")), duck(q_single_name("bob")), my(q_single_name("bob")), ms(q_single_name("bob")), lite(q_single_name("bob"))], card_rows.keep_if(|c| c.name == "bob")),
		both("single_two", "one_row", [pg(q_single_name("ann")), duck(q_single_name("ann")), my(q_single_name("ann")), ms(q_single_name("ann")), lite(q_single_name("ann"))], card_rows.keep_if(|c| c.name == "ann")),
		ordered("single_stops_at_two", "one_row", [pg(q_single_above(2)), duck(q_single_above(2)), my(q_single_above(2)), ms(q_single_above(2)), lite(q_single_above(2))], card_rows.keep_if(|c| c.score > 2).sort_by(|c| c.id).take_first(2).map(|c| { id: c.id, name: c.name })),
		both("single_union", "one_row", [pg(q_single_union("red")), duck(q_single_union("red")), my(q_single_union("red")), ms(q_single_union("red")), lite(q_single_union("red"))], [{ label: "red" }]),
		ordered("single_dynamic", "one_row", [pg(search(sorted(ByScore, Bool.True)).ready_single()), duck(search(sorted(ByScore, Bool.True)).ready_single()), my(search(sorted(ByScore, Bool.True)).ready_single()), ms(search(sorted(ByScore, Bool.True)).ready_single()), lite(search(sorted(ByScore, Bool.True)).ready_single())], searched(sorted(ByScore, Bool.True)).take_first(2)),
		both("value_totals", "one_row", [pg(q_value_totals({})), duck(q_value_totals({})), my(q_value_totals({})), ms(q_value_totals({})), lite(q_value_totals({}))], [totals_out(people_rows)]),
		both("value_totals_empty", "one_row", [pg(q_value_totals_empty(99)), duck(q_value_totals_empty(99)), my(q_value_totals_empty(99)), ms(q_value_totals_empty(99)), lite(q_value_totals_empty(99))], [totals_out(people_rows.keep_if(|p| p.id > 99))]),
	]

	# -------------------------------------------------------------------
	# Phase 14: the ASCII case mappings and the caseless
	# compare (only `A` to `Z` change, as in Roc: never the engine's `lower`
	# or `upper`, so `ë`, `Å` and `Ë` stay); the database clock (`Sql.now`,
	# `Postgres.now_tz`) against fixed times on both sides of now; `ilike`;
	# and the clause combinators `all_of` and `negated`.

	text_and_clock : List(Case.Tr)
	text_and_clock = [
		both("ascii_case_out", "builtin", [pg(q_cased({})), duck(q_cased({})), my(q_cased({})), ms(q_cased({})), lite(q_cased({}))], people_rows.map(cased_out)),
		both("ascii_case_twice", "builtin", [pg(q_cased_twice({})), duck(q_cased_twice({})), my(q_cased_twice({})), ms(q_cased_twice({}))], people_rows.map(cased_twice)),
		both("ascii_lower_captured", "builtin", [pg(q_lower_eq("ANN")), duck(q_lower_eq("ANN")), my(q_lower_eq("ANN")), ms(q_lower_eq("ANN")), lite(q_lower_eq("ANN"))], people_rows.keep_if(|p| keep_lower_eq(p, "ANN")).map(id_name)),
		both("ascii_lower_non_ascii", "builtin", [pg(q_lower_eq("ÅLFA")), duck(q_lower_eq("ÅLFA")), my(q_lower_eq("ÅLFA")), ms(q_lower_eq("ÅLFA")), lite(q_lower_eq("ÅLFA"))], people_rows.keep_if(|p| keep_lower_eq(p, "ÅLFA")).map(id_name)),
		both("caseless_equals", "builtin", [pg(q_caseless("ZOë ✓")), duck(q_caseless("ZOë ✓")), my(q_caseless("ZOë ✓")), ms(q_caseless("ZOë ✓")), lite(q_caseless("ZOë ✓"))], people_rows.keep_if(|p| p.name.caseless_ascii_equals("ZOë ✓")).map(id_name)),
		both("caseless_equals_non_ascii", "builtin", [pg(q_caseless("ZOË ✓")), duck(q_caseless("ZOË ✓")), my(q_caseless("ZOË ✓")), ms(q_caseless("ZOË ✓")), lite(q_caseless("ZOË ✓"))], people_rows.keep_if(|p| p.name.caseless_ascii_equals("ZOË ✓")).map(id_name)),
		both("caseless_search", "builtin", [pg(q_search("AN")), duck(q_search("AN")), my(q_search("AN")), ms(q_search("AN")), lite(q_search("AN"))], people_rows.keep_if(|p| keep_search(p, "AN")).map(id_name)),
		both("caseless_search_non_ascii", "builtin", [pg(q_search("ÅL")), duck(q_search("ÅL")), my(q_search("ÅL")), ms(q_search("ÅL")), lite(q_search("ÅL"))], people_rows.keep_if(|p| keep_search(p, "ÅL")).map(id_name)),
		# The clock: the fixture's times are before now but one, in 2038.
		both("now_filter", "clock", [pg(q_now_past({})), duck(q_now_past({})), my(q_now_past({})), ms(q_now_past({})), lite(q_now_past({}))], dated_rows.keep_if(|r| r.id != 2).map(|r| { id: r.id })),
		both("now_in_output", "clock", [pg(q_now_out({})), duck(q_now_out({})), my(q_now_out({})), ms(q_now_out({})), lite(q_now_out({}))], dated_rows.map(|r| { id: r.id, past: r.id != 2 })),
		both("now_tz_filter", "clock", [pg(q_now_tz({})), duck(q_now_tz({}))], zoned_rows.keep_if(|r| r.id != 4).map(|r| { id: r.id })),
		# `Postgres.ilike`: case by the database; `%` and `_` of the escaped text are literal.
		both("ilike_any_case", "dialect_fn", [pg(q_ilike("%A%"))], people_rows.keep_if(|p| p.name.with_ascii_lowercased().contains("a")).map(id_name)),
		both("ilike_escaped", "dialect_fn", [pg(q_ilike("%${Postgres.like_escaped("n_")}%"))], empty_names),
		both("ilike_unescaped", "dialect_fn", [pg(q_ilike("%n_%"))], people_rows.keep_if(|p| p.name.starts_with("ann")).map(id_name)),
		# `all_of` and `negated` (05 §3.13): `negated` keeps Roc's `!`, so a
		# row with no team is in "not team 1".
		both("negated_nullable", "dynamic", [pg(q_negated(1).ready()), duck(q_negated(1).ready()), my(q_negated(1).ready()), ms(q_negated(1).ready()), lite(q_negated(1).ready())], card_rows.keep_if(|c| !keep_team(c, 1))),
		both("all_of_two", "dynamic", [pg(q_all_of(3).ready()), duck(q_all_of(3).ready()), my(q_all_of(3).ready()), ms(q_all_of(3).ready()), lite(q_all_of(3).ready())], card_rows.keep_if(|c| keep_min(c, 3) and !keep_prefix(c, "a"))),
		both("all_of_empty", "dynamic", [pg(q_all_of_empty({}).ready()), duck(q_all_of_empty({}).ready()), my(q_all_of_empty({}).ready()), ms(q_all_of_empty({}).ready()), lite(q_all_of_empty({}).ready())], card_rows),
		both("negated_any_of", "dynamic", [pg(q_none_of([1, 3]).ready()), duck(q_none_of([1, 3]).ready()), my(q_none_of([1, 3]).ready()), ms(q_none_of([1, 3]).ready()), lite(q_none_of([1, 3]).ready())], card_rows.keep_if(|c| !(keep_team(c, 1) or keep_team(c, 3)))),
	]

	# -------------------------------------------------------------------
	# Typed keys (26 R521): nominal rows over the tables `people` and
	# `teams` whose keys name their rows, the foreign keys typed both ways
	# (a person's team, a team's lead). A join on a nullable foreign key, a
	# filter on a captured key, a key made from a literal, keys in a nested
	# list (R514) and a group keyed by a key; the SQL is that of plain
	# columns, so the rows are those of the plain cases.

	typed_keys : List(Case.Tr)
	typed_keys = [
		both("key_join", "typed_key", [pg(q_key_join({})), duck(q_key_join({})), my(q_key_join({})), ms(q_key_join({})), lite(q_key_join({}))], inner_rows),
		both("key_filter_captured", "typed_key", [pg(q_key_team(Sql.Key.of(1))), duck(q_key_team(Sql.Key.of(1))), my(q_key_team(Sql.Key.of(1))), ms(q_key_team(Sql.Key.of(1))), lite(q_key_team(Sql.Key.of(1)))], people_rows.keep_if(|p| p.?team == Ok(1)).map(id_name)),
		ordered("key_after_literal", "typed_key", [pg(q_key_after({})), duck(q_key_after({})), my(q_key_after({})), ms(q_key_after({})), lite(q_key_after({}))], people_rows.keep_if(|p| p.id > 3).sort_by(|p| p.id).map(id_name)),
		ordered("key_nested", "typed_key", [pg(q_key_nested({})), duck(q_key_nested({})), my(q_key_nested({})), ms(q_key_nested({})), lite_json(q_key_nested({}))], team_rows.map(key_members_out)),
		both("key_group", "typed_key", [pg(q_key_group({})), duck(q_key_group({})), my(q_key_group({})), ms(q_key_group({})), lite(q_key_group({}))], groups_of(people_rows, |p| p.?team).map(|(k, rows)| { team: Sql.null(k), n: rows.len() })),
	]

	# -------------------------------------------------------------------
	# Nested lists (03 R250): another table's rows read into a list field of
	# each row, as one JSON array per row, in the order of `sort_by`;
	# compared with plain Roc over the fixture lists. A team with no people
	# and people with no notes have `[]`. SQLite needs JSON1 (03 R253): on
	# 3.37.2 the `sqlite+json1` target fails for want of it.

	nested : List(Case.Tr)
	nested = [
		ordered("nested_members", "nested", [pg(q_members({})), duck(q_members({})), my(q_members({})), ms(q_members({})), lite_json(q_members({}))], team_rows.map(members_out)),
		ordered("nested_bodies_desc", "nested", [pg(q_bodies({})), duck(q_bodies({})), my(q_bodies({})), ms(q_bodies({})), lite_json(q_bodies({}))], people_rows.map(bodies_out)),
		ordered("nested_types_two_keys", "nested", [pg(q_typed(4)), duck(q_typed(4)), my(q_typed(4)), ms(q_typed(4)), lite_json(q_typed(4))], people_rows.keep_if(|p| p.id < 4).map(typed_out)),
		both("nested_after_join", "nested", [pg(q_joined(3)), duck(q_joined(3)), my(q_joined(3)), ms(q_joined(3)), lite_json(q_joined(3))], joined_nested(3)),
		{ ..ordered("nested_paged", "nested", [pg(q_nested_paged({})), duck(q_nested_paged({})), my(q_nested_paged({})), ms(q_nested_paged({})), lite_json(q_nested_paged({}))], nested_page), want: nested_page.map(json).append(json({ total: team_rows.len() })), all_steps: Bool.True },
		ordered("nested_dynamic", "nested", [pg(q_nested_dynamic({}).ready()), duck(q_nested_dynamic({}).ready()), my(q_nested_dynamic({}).ready()), ms(q_nested_dynamic({}).ready()), lite_json(q_nested_dynamic({}).ready())], nested_dynamic_rows),
	]

	# -------------------------------------------------------------------
	# A page and its total (05 §3.10, 03 Q7): the page, then `COUNT(*)` over
	# the query without its order and limits. The rows of both steps are the
	# result: the page's rows, then one row with the total.

	paged : List(Case.Tr)
	paged = [
		paged_case("paged_static_query", [pg(q_paged_query(1)), duck(q_paged_query(1)), my(q_paged_query(1)), ms(q_paged_query(1)), lite(q_paged_query(1))], page_of(card_rows.keep_if(|c| keep_min(c, 0)).sort_with(score_then_id), 1, 3)),
		paged_case("paged_static_selected", [pg(q_paged_selected(3)), duck(q_paged_selected(3)), my(q_paged_selected(3)), ms(q_paged_selected(3)), lite(q_paged_selected(3))], page_of(card_rows.keep_if(|c| keep_min(c, 3)).sort_with(team_then_id_card), 0, 2)),
		paged_case("paged_dynamic_page_0", [pg(search(paging(0)).ready_paged()), duck(search(paging(0)).ready_paged()), my(search(paging(0)).ready_paged()), ms(search(paging(0)).ready_paged()), lite(search(paging(0)).ready_paged())], page_of(searched(all_of_form(paging(0))), 0, 2)),
		paged_case("paged_dynamic_page_1", [pg(search(paging(1)).ready_paged()), duck(search(paging(1)).ready_paged()), my(search(paging(1)).ready_paged()), ms(search(paging(1)).ready_paged()), lite(search(paging(1)).ready_paged())], page_of(searched(all_of_form(paging(1))), 1, 2)),
		paged_case("paged_dynamic_filtered", [pg(search({ ..paging(0), min: Ok(3) }).ready_paged()), duck(search({ ..paging(0), min: Ok(3) }).ready_paged()), my(search({ ..paging(0), min: Ok(3) }).ready_paged()), ms(search({ ..paging(0), min: Ok(3) }).ready_paged()), lite(search({ ..paging(0), min: Ok(3) }).ready_paged())], page_of(searched(all_of_form({ ..paging(0), min: Ok(3) })), 0, 2)),
	]

	# -------------------------------------------------------------------
	# Captured values of the package's column types (12 F-5.9): bound through
	# `Code.Binds` as their text, with the column's SQL type on PostgreSQL;
	# compared as Roc compares them (`==`, and the order of dates, times and
	# timestamps).

	column_types : List(Case.Tr)
	column_types = [
		both("date_after_captured", "column_types", [pg(q_since(leap)), duck(q_since(leap)), my(q_since(leap)), ms(q_since(leap)), lite(q_since(leap))], dated_rows.keep_if(|r| r.day > leap).map(|r| { id: r.id })),
		both("date_range_captured", "column_types", [pg(q_between(day(1999, 12, 31), leap)), duck(q_between(day(1999, 12, 31), leap)), my(q_between(day(1999, 12, 31), leap)), ms(q_between(day(1999, 12, 31), leap)), lite(q_between(day(1999, 12, 31), leap))], dated_rows.keep_if(|r| keep_between(r, day(1999, 12, 31), leap)).map(|r| { id: r.id })),
		both("time_before_captured", "column_types", [pg(q_clock(noon)), duck(q_clock(noon)), my(q_clock(noon)), ms(q_clock(noon)), lite(q_clock(noon))], dated_rows.keep_if(|r| r.clock < noon).map(|r| { id: r.id })),
		both("timestamp_after_captured", "column_types", [pg(q_at(leap_start)), duck(q_at(leap_start)), my(q_at(leap_start)), ms(q_at(leap_start)), lite(q_at(leap_start))], dated_rows.keep_if(|r| r.at > leap_start).map(|r| { id: r.id })),
		both("uuid_eq_captured", "column_types", [pg(q_key(key2)), duck(q_key(key2)), my(q_key(key2)), ms(q_key(key2)), lite(q_key(key2))], dated_rows.keep_if(|r| r.key == key2).map(|r| { id: r.id })),
		both("nullable_date_captured", "column_types", [pg(q_seen(leap)), duck(q_seen(leap)), my(q_seen(leap)), ms(q_seen(leap)), lite(q_seen(leap))], dated_rows.keep_if(|r| r.seen == Ok(leap)).map(|r| { id: r.id })),
		both("compare_in_output", "column_types", [pg(q_later(leap)), duck(q_later(leap)), my(q_later(leap)), ms(q_later(leap)), lite(q_later(leap))], dated_rows.map(|r| later_out(r, leap))),
		# `Postgres.Timestamptz` (03 R24): PostgreSQL only. The probe has the
		# offset +05:30; rows compare by their instant, as Roc's `is_eq` does.
		both("timestamptz_after_captured", "column_types", [pg(q_tz_after(tz_probe)), duck(q_tz_after(tz_probe))], zoned_rows.keep_if(|r| r.at > tz_probe).map(|r| { id: r.id })),
		both("timestamptz_eq_other_offset", "column_types", [pg(q_tz_eq(tz_probe)), duck(q_tz_eq(tz_probe))], zoned_rows.keep_if(|r| r.at == tz_probe).map(|r| { id: r.id })),
		both("timestamptz_lte_captured", "column_types", [pg(q_tz_lte(tz_probe)), duck(q_tz_lte(tz_probe))], zoned_rows.keep_if(|r| r.at <= tz_probe).map(|r| { id: r.id })),
		both("timestamptz_nullable_eq", "column_types", [pg(q_tz_seen(tz_epoch)), duck(q_tz_seen(tz_epoch))], zoned_rows.keep_if(|r| r.seen == Ok(tz_epoch)).map(|r| { id: r.id })),
		both("timestamptz_in_output", "column_types", [pg(q_tz_out(tz_probe)), duck(q_tz_out(tz_probe))], zoned_rows.map(|r| tz_out(r, tz_probe))),
	]

	# -------------------------------------------------------------------
	# `Sql.Numeric` (03 R298, R299; Phase 15): PostgreSQL only, on the fixture
	# `numeric`. The arithmetic of a lambda as the database runs it equals the
	# same lambda as plain Roc (`Decimal`), compared as exact text, so the
	# scale of each result is checked too: `max(s1, s2)` for `+` and `-`,
	# `s1 + s2` for `*`, and ties of `round_to` away from zero.

	numerics : List(Case.Tr)
	numerics = [
		num_case("numeric_read", [pg(q_num_read({}))], amount_rows.map(|r| num_out(r, |x| x.a))),
		num_case("numeric_plus", [pg(q_num_plus({}))], amount_rows.map(|r| num_out(r, num_plus))),
		num_case("numeric_minus", [pg(q_num_minus({}))], amount_rows.map(|r| num_out(r, num_minus))),
		num_case("numeric_times", [pg(q_num_times({}))], amount_rows.map(|r| num_out(r, num_times))),
		num_case("numeric_negate", [pg(q_num_negate({}))], amount_rows.map(|r| num_out(r, num_negate))),
		num_case("numeric_round_2", [pg(q_num_round_2({}))], amount_rows.map(|r| num_out(r, num_round_2))),
		num_case("numeric_round_0", [pg(q_num_round_0({}))], amount_rows.map(|r| num_out(r, num_round_0))),
		num_case("numeric_mixed", [pg(q_num_mixed({}))], amount_rows.map(|r| num_out(r, num_mixed))),
		num_case("numeric_round_captured", [pg(q_num_round(1))], amount_rows.map(|r| num_out(r, |x| x.b.round_to(1)))),
		num_case("numeric_times_captured", [pg(q_num_scaled(dn("1.10")))], amount_rows.map(|r| num_out(r, |x| num_scaled(x, dn("1.10"))))),
		num_case("numeric_eq_captured", [pg(q_num_eq(dn("1.5")))], amount_rows.keep_if(|r| r.a == dn("1.5")).map(|r| { id: r.id })),
		num_case("numeric_lt_captured", [pg(q_num_lt(dn("-0.004")))], amount_rows.keep_if(|r| r.a < dn("-0.004")).map(|r| { id: r.id })),
		num_case("numeric_gte_captured", [pg(q_num_gte(dn("2.50")))], amount_rows.keep_if(|r| r.a >= dn("2.50")).map(|r| { id: r.id })),
		num_case("numeric_nullable_eq", [pg(q_num_c(dn("1.5")))], amount_rows.keep_if(|r| r.c == Ok(dn("1.5"))).map(|r| { id: r.id })),
	]

	# -------------------------------------------------------------------
	# Builtins (05 §8.5): every mapped builtin has a case here.

	builtins : List(Case.Tr)
	builtins = [
		both("cmp_int_float", "builtin", [pg(q_cmp(1)), duck(q_cmp(1)), my(q_cmp(1)), ms(q_cmp(1)), lite(q_cmp(1))], people_rows.keep_if(|p| keep_cmp(p, 1)).map(id_name)),
		both("eq_str_int_bool", "builtin", [pg(q_eq("ann")), duck(q_eq("ann")), my(q_eq("ann")), ms(q_eq("ann")), lite(q_eq("ann"))], people_rows.keep_if(|p| keep_eq(p, "ann")).map(id_name)),
		both("not_ne", "builtin", [pg(q_not({})), duck(q_not({})), my(q_not({})), ms(q_not({})), lite(q_not({}))], people_rows.keep_if(keep_not).map(id_name)),
		both("arith", "builtin", [pg(q_arith(4)), duck(q_arith(4)), my(q_arith(4)), ms(q_arith(4)), lite(q_arith(4))], people_rows.map(|p| arith_out(p, 4))),
		both("concat", "builtin", [pg(q_concat({})), duck(q_concat({})), my(q_concat({})), ms(q_concat({})), lite(q_concat({}))], people_rows.map(concat_out)),
		both("starts_with_a", "builtin", [pg(q_starts("a")), duck(q_starts("a")), my(q_starts("a")), ms(q_starts("a")), lite(q_starts("a"))], people_rows.keep_if(|p| p.name.starts_with("a")).map(id_name)),
		both("starts_with_empty", "builtin", [pg(q_starts("")), duck(q_starts("")), my(q_starts("")), ms(q_starts("")), lite(q_starts(""))], people_rows.keep_if(|p| p.name.starts_with("")).map(id_name)),
		both("starts_with_unicode", "builtin", [pg(q_starts("å")), duck(q_starts("å")), my(q_starts("å")), ms(q_starts("å")), lite(q_starts("å"))], people_rows.keep_if(|p| p.name.starts_with("å")).map(id_name)),
		both("ends_with_n", "builtin", [pg(q_ends("n")), duck(q_ends("n")), my(q_ends("n")), ms(q_ends("n")), lite(q_ends("n"))], people_rows.keep_if(|p| p.name.ends_with("n")).map(id_name)),
		both("ends_with_empty", "builtin", [pg(q_ends("")), duck(q_ends("")), my(q_ends("")), ms(q_ends("")), lite(q_ends(""))], people_rows.keep_if(|p| p.name.ends_with("")).map(id_name)),
		both("ends_with_unicode", "builtin", [pg(q_ends("ë ✓")), duck(q_ends("ë ✓")), my(q_ends("ë ✓")), ms(q_ends("ë ✓")), lite(q_ends("ë ✓"))], people_rows.keep_if(|p| p.name.ends_with("ë ✓")).map(id_name)),
		both("ends_with_longer", "builtin", [pg(q_ends("xxann")), duck(q_ends("xxann")), my(q_ends("xxann")), ms(q_ends("xxann")), lite(q_ends("xxann"))], people_rows.keep_if(|p| p.name.ends_with("xxann")).map(id_name)),
		both("contains_a", "builtin", [pg(q_contains("a")), duck(q_contains("a")), my(q_contains("a")), ms(q_contains("a")), lite(q_contains("a"))], people_rows.keep_if(|p| p.name.contains("a")).map(id_name)),
		both("contains_empty", "builtin", [pg(q_contains("")), duck(q_contains("")), my(q_contains("")), ms(q_contains("")), lite(q_contains(""))], people_rows.keep_if(|p| p.name.contains("")).map(id_name)),
		both("contains_percent", "builtin", [pg(q_contains("%")), duck(q_contains("%")), my(q_contains("%")), ms(q_contains("%")), lite(q_contains("%"))], people_rows.keep_if(|p| p.name.contains("%")).map(id_name)),
		both("contains_underscore", "builtin", [pg(q_contains("_")), duck(q_contains("_")), my(q_contains("_")), ms(q_contains("_")), lite(q_contains("_"))], people_rows.keep_if(|p| p.name.contains("_")).map(id_name)),
		both("contains_like_pattern", "builtin", [pg(q_contains("a%a")), duck(q_contains("a%a")), my(q_contains("a%a")), ms(q_contains("a%a")), lite(q_contains("a%a"))], people_rows.keep_if(|p| p.name.contains("a%a")).map(id_name)),
		both("contains_lower_z", "builtin", [pg(q_contains("z")), duck(q_contains("z")), my(q_contains("z")), ms(q_contains("z")), lite(q_contains("z"))], people_rows.keep_if(|p| p.name.contains("z")).map(id_name)),
		both("contains_upper_z", "builtin", [pg(q_contains("Z")), duck(q_contains("Z")), my(q_contains("Z")), ms(q_contains("Z")), lite(q_contains("Z"))], people_rows.keep_if(|p| p.name.contains("Z")).map(id_name)),
		both("contains_upper_ann", "builtin", [pg(q_contains("ANN")), duck(q_contains("ANN")), my(q_contains("ANN")), ms(q_contains("ANN")), lite(q_contains("ANN"))], people_rows.keep_if(|p| p.name.contains("ANN")).map(id_name)),
		both("contains_unicode", "builtin", [pg(q_contains("ë ✓")), duck(q_contains("ë ✓")), my(q_contains("ë ✓")), ms(q_contains("ë ✓")), lite(q_contains("ë ✓"))], people_rows.keep_if(|p| p.name.contains("ë ✓")).map(id_name)),
		both("contains_accent_e", "builtin", [pg(q_contains("e")), duck(q_contains("e")), my(q_contains("e")), ms(q_contains("e")), lite(q_contains("e"))], people_rows.keep_if(|p| p.name.contains("e")).map(id_name)),
		both("contains_trailing_space", "builtin", [pg(q_contains("n ")), duck(q_contains("n ")), my(q_contains("n ")), ms(q_contains("n ")), lite(q_contains("n "))], people_rows.keep_if(|p| p.name.contains("n ")).map(id_name)),
		both("contains_inner_space", "builtin", [pg(q_contains("ë ")), duck(q_contains("ë ")), my(q_contains("ë ")), ms(q_contains("ë ")), lite(q_contains("ë "))], people_rows.keep_if(|p| p.name.contains("ë ")).map(id_name)),
		both("contains_longer", "builtin", [pg(q_contains("annn")), duck(q_contains("annn")), my(q_contains("annn")), ms(q_contains("annn")), lite(q_contains("annn"))], people_rows.keep_if(|p| p.name.contains("annn")).map(id_name)),
		both("contains_marked_percent", "builtin", [pg(q_contains_marked("a%_")), duck(q_contains_marked("a%_")), my(q_contains_marked("a%_")), ms(q_contains_marked("a%_")), lite(q_contains_marked("a%_"))], people_rows.keep_if(|p| keep_marked(p, "a%_")).map(id_name)),
		both("contains_marked_underscore", "builtin", [pg(q_contains_marked("n_")), duck(q_contains_marked("n_")), my(q_contains_marked("n_")), ms(q_contains_marked("n_")), lite(q_contains_marked("n_"))], people_rows.keep_if(|p| keep_marked(p, "n_")).map(id_name)),
		both("contains_column", "builtin", [pg(q_contains_nick({})), duck(q_contains_nick({})), my(q_contains_nick({})), ms(q_contains_nick({})), lite(q_contains_nick({}))], people_rows.keep_if(keep_contains_nick).map(id_name)),
		both("contains_in_output", "builtin", [pg(q_contains_out("n")), duck(q_contains_out("n")), my(q_contains_out("n")), ms(q_contains_out("n")), lite(q_contains_out("n"))], people_rows.map(|p| contains_out(p, "n"))),
		both("not_contains", "builtin", [pg(q_not_contains("_")), duck(q_not_contains("_")), my(q_not_contains("_")), ms(q_not_contains("_")), lite(q_not_contains("_"))], people_rows.keep_if(|p| !p.name.contains("_")).map(id_name)),
		both("count_utf8_bytes", "builtin", [pg(q_bytes({})), duck(q_bytes({})), my(q_bytes({})), ms(q_bytes({})), lite(q_bytes({}))], people_rows.map(bytes_out)),
		both("str_is_empty", "builtin", [pg(q_is_empty({})), duck(q_is_empty({})), my(q_is_empty({})), ms(q_is_empty({})), lite(q_is_empty({}))], people_rows.keep_if(keep_nick_empty).map(id_name)),
		both("narrow_ints", "builtin", [pg(q_narrow(5)), duck(q_narrow(5)), my(q_narrow(5)), ms(q_narrow(5)), lite(q_narrow(5))], wide_rows.keep_if(|r| keep_narrow(r, 5)).map(narrow_out)),
		both("f32_compare", "builtin", [pg(q_f32({})), duck(q_f32({})), my(q_f32({})), ms(q_f32({})), lite(q_f32({}))], wide_rows.keep_if(keep_f32).map(|r| { id: r.id })),
		both("dec_pg", "builtin", [pg(q_dec(0.15)), duck(q_dec(0.15)), my(q_dec(0.15)), ms(q_dec(0.15))], wide_rows.keep_if(|r| r.d > 0.15).map(dec_out)),
	]

	# -------------------------------------------------------------------
	# Nullable values (05 §4.4, §5.4): `?:` columns, captured `Try`, `??`,
	# `is_ok`, `map_ok`, `match`, `if`.

	nulls : List(Case.Tr)
	nulls = [
		both("opt_eq", "nulls", [pg(q_opt_eq(1)), duck(q_opt_eq(1)), my(q_opt_eq(1)), ms(q_opt_eq(1)), lite(q_opt_eq(1))], people_rows.keep_if(|p| p.?team == Ok(1)).map(id_name)),
		both("opt_ne", "nulls", [pg(q_opt_ne(1)), duck(q_opt_ne(1)), my(q_opt_ne(1)), ms(q_opt_ne(1)), lite(q_opt_ne(1))], people_rows.keep_if(|p| p.?team != Ok(1)).map(id_name)),
		both("captured_null", "nulls", [pg(q_cap_opt(Err(Null))), duck(q_cap_opt(Err(Null))), my(q_cap_opt(Err(Null))), ms(q_cap_opt(Err(Null))), lite(q_cap_opt(Err(Null)))], people_rows.keep_if(|p| keep_cap_opt(p, Err(Null))).map(id_name)),
		both("captured_ok", "nulls", [pg(q_cap_opt(Ok(2))), duck(q_cap_opt(Ok(2))), my(q_cap_opt(Ok(2))), ms(q_cap_opt(Ok(2))), lite(q_cap_opt(Ok(2)))], people_rows.keep_if(|p| keep_cap_opt(p, Ok(2))).map(id_name)),
		both("is_ok_is_err", "nulls", [pg(q_is_ok({})), duck(q_is_ok({})), my(q_is_ok({})), ms(q_is_ok({})), lite(q_is_ok({}))], people_rows.keep_if(keep_is_ok).map(id_name)),
		both("default_and_null", "nulls", [pg(q_default({})), duck(q_default({})), my(q_default({})), ms(q_default({})), lite(q_default({}))], people_rows.map(default_out)),
		both("map_ok", "nulls", [pg(q_map_ok({})), duck(q_map_ok({})), my(q_map_ok({})), ms(q_map_ok({})), lite(q_map_ok({}))], people_rows.map(map_ok_out)),
		both("map_ok_constant", "nulls", [pg(q_map_ok_constant({})), duck(q_map_ok_constant({})), my(q_map_ok_constant({})), ms(q_map_ok_constant({})), lite(q_map_ok_constant({}))], people_rows.map(map_ok_constant_out)),
		both("match_try", "nulls", [pg(q_match({})), duck(q_match({})), my(q_match({})), ms(q_match({})), lite(q_match({}))], people_rows.map(match_out)),
		both("if_value", "nulls", [pg(q_if({})), duck(q_if({})), my(q_if({})), ms(q_if({})), lite(q_if({}))], people_rows.map(if_out)),
		both("if_negation", "nulls", [pg(q_if_neg({})), duck(q_if_neg({})), my(q_if_neg({})), ms(q_if_neg({})), lite(q_if_neg({}))], people_rows.keep_if(keep_if_neg).map(id_name)),
	]

	# -------------------------------------------------------------------
	# Lists (05 §5.3): a captured list is one parameter, `= ANY` on PostgreSQL
	# and `json_each` with `json1` on SQLite; a literal list is `IN (..)`.

	lists : List(Case.Tr)
	lists = [
		both("captured_ints", "list_param", [pg(q_in_slot([2, 3, 99])), duck(q_in_slot([2, 3, 99])), my(q_in_slot([2, 3, 99])), ms(q_in_slot([2, 3, 99])), lite_json(q_in_slot([2, 3, 99]))], people_rows.keep_if(|p| [2, 3, 99].contains(p.score)).map(id_name)),
		both("captured_strs", "list_param", [pg(q_in_names(["ann", "cy", "Zoë ✓"])), duck(q_in_names(["ann", "cy", "Zoë ✓"])), my(q_in_names(["ann", "cy", "Zoë ✓"])), ms(q_in_names(["ann", "cy", "Zoë ✓"])), lite_json(q_in_names(["ann", "cy", "Zoë ✓"]))], people_rows.keep_if(|p| ["ann", "cy", "Zoë ✓"].contains(p.name)).map(id_name)),
		both("captured_not_in", "list_param", [pg(q_not_in_slot([2, 3])), duck(q_not_in_slot([2, 3])), my(q_not_in_slot([2, 3])), ms(q_not_in_slot([2, 3])), lite_json(q_not_in_slot([2, 3]))], people_rows.keep_if(|p| !([2, 3].contains(p.score))).map(id_name)),
		both("captured_empty", "list_param", [pg(q_in_slot([])), duck(q_in_slot([])), my(q_in_slot([])), ms(q_in_slot([])), lite_json(q_in_slot([]))], people_rows.keep_if(|_| Bool.False).map(id_name)),
		both("captured_empty_not", "list_param", [pg(q_not_in_slot([])), duck(q_not_in_slot([])), my(q_not_in_slot([])), ms(q_not_in_slot([])), lite_json(q_not_in_slot([]))], people_rows.map(id_name)),
		both("literal_list", "list_param", [pg(q_in_literal({})), duck(q_in_literal({})), my(q_in_literal({})), ms(q_in_literal({})), lite(q_in_literal({}))], people_rows.keep_if(keep_in_literal).map(id_name)),
	]

	# -------------------------------------------------------------------
	# Order, limit, offset, distinct.

	ordering : List(Case.Tr)
	ordering = [
		ordered("limit_offset", "order_limit", [pg(q_limit(3)), duck(q_limit(3)), my(q_limit(3)), ms(q_limit(3)), lite(q_limit(3))], people_rows.sort_with(|a, b| if (a.score == b.score) (if (a.id < b.id) Before else After) else by_desc(a.score, b.score)).drop_first(1).take_first(3).map(id_name)),
		ordered("nullable_key_asc", "order_limit", [pg(q_nulls_asc({})), duck(q_nulls_asc({})), my(q_nulls_asc({})), ms(q_nulls_asc({})), lite(q_nulls_asc({}))], people_rows.sort_with(team_asc_then_id).map(id_name)),
		ordered("nullable_key_desc", "order_limit", [pg(q_nulls_desc({})), duck(q_nulls_desc({})), my(q_nulls_desc({})), ms(q_nulls_desc({})), lite(q_nulls_desc({}))], people_rows.sort_with(team_desc_then_id).map(id_name)),
		ordered("offset_only", "order_limit", [pg(q_offset_only(5)), duck(q_offset_only(5)), my(q_offset_only(5)), ms(q_offset_only(5)), lite(q_offset_only(5))], people_rows.drop_first(5).map(id_name)),
		# Explicit placement of absent values (03 R3): the opposite of the default each way.
		ordered("nulls_last_asc", "order_nulls", [pg(q_nulls_last_asc({})), duck(q_nulls_last_asc({})), my(q_nulls_last_asc({})), ms(q_nulls_last_asc({})), lite(q_nulls_last_asc({}))], people_rows.sort_with(|a, b| team_then_id(a, b, Asc, Last)).map(id_name)),
		ordered("nulls_first_desc", "order_nulls", [pg(q_nulls_first_desc({})), duck(q_nulls_first_desc({})), my(q_nulls_first_desc({})), ms(q_nulls_first_desc({})), lite(q_nulls_first_desc({}))], people_rows.sort_with(|a, b| team_then_id(a, b, Desc, First)).map(id_name)),
		ordered("nulls_record_key", "order_nulls", [pg(q_nulls_record({})), duck(q_nulls_record({})), my(q_nulls_record({})), ms(q_nulls_record({})), lite(q_nulls_record({}))], people_rows.sort_with(|a, b| team_then_id(a, b, Asc, Last)).map(id_name)),
		ordered("nulls_after_select", "order_nulls", [pg(q_nulls_selected({})), duck(q_nulls_selected({})), my(q_nulls_selected({})), ms(q_nulls_selected({})), lite(q_nulls_selected({}))], people_rows.sort_with(|a, b| team_then_id(a, b, Asc, Last)).map(team_id)),
		ordered("nulls_compound", "order_nulls", [pg(q_nulls_compound({})), duck(q_nulls_compound({})), my(q_nulls_compound({})), ms(q_nulls_compound({})), lite(q_nulls_compound({}))], compound_nulls_rows),
		both("nulls_window", "order_nulls", [pg(q_nulls_window({})), duck(q_nulls_window({})), my(q_nulls_window({})), ms(q_nulls_window({})), lite(q_nulls_window({}))], nulls_window_rows),
		both("distinct", "order_limit", [pg(q_distinct({})), duck(q_distinct({})), my(q_distinct({})), ms(q_distinct({})), lite(q_distinct({}))], distinct_names),
		# `DISTINCT ON` (03 R191): PostgreSQL and DuckDB only (`distinct_on`).
		ordered("distinct_on_best", "distinct_on", [pg(q_distinct_on_best({})), duck(q_distinct_on_best({}))], distinct_on_best_rows),
		ordered("distinct_on_after_order", "distinct_on", [pg(q_distinct_on_after_order(2)), duck(q_distinct_on_after_order(2))], distinct_on_after_order_rows(2)),
		paged_case("distinct_on_paged", [pg(q_distinct_on_paged({})), duck(q_distinct_on_paged({}))], page_of(distinct_on_lowest_id(Asc), 0, 2)),
	]

	# -------------------------------------------------------------------
	# Joins (05 §3.2): nested pairs; an outer-joined side is `Try(b, [Null])`.

	joins : List(Case.Tr)
	joins = [
		both("inner", "join", [pg(q_inner({})), duck(q_inner({})), my(q_inner({})), ms(q_inner({})), lite(q_inner({}))], inner_rows),
		both("left", "join", [pg(q_left({})), duck(q_left({})), my(q_left({})), ms(q_left({})), lite(q_left({}))], left_rows),
		both("left_absent", "join", [pg(q_left_absent({})), duck(q_left_absent({})), my(q_left_absent({})), ms(q_left_absent({})), lite(q_left_absent({}))], left_absent_rows),
		both("right", "join", [pg(q_right({})), duck(q_right({})), lite_new(q_right({}))], right_rows),
		# 03 R165: the way round that the MySQL docs give for `right_join`, a
		# `LEFT JOIN` from the other table, gives the rows of `right`.
		both("right_as_left", "join", [pg(q_right_as_left({})), duck(q_right_as_left({})), my(q_right_as_left({})), ms(q_right_as_left({})), lite(q_right_as_left({}))], right_rows),
		both("full", "join", [pg(q_full({})), duck(q_full({})), lite_new(q_full({}))], full_rows),
		both("cross", "join", [pg(q_cross({})), duck(q_cross({})), my(q_cross({})), ms(q_cross({})), lite(q_cross({}))], cross_rows),
		both("self", "join", [pg(q_self({})), duck(q_self({})), my(q_self({})), ms(q_self({})), lite(q_self({}))], self_rows),
		both("three_tables", "join", [pg(q_three({})), duck(q_three({})), my(q_three({})), ms(q_three({})), lite(q_three({}))], three_rows),
	]

	# -------------------------------------------------------------------
	# Aggregates (05 §3.3): `len`, `sum`, `keep_if` as FILTER, `max_of`,
	# `min_of`, `avg_of`, `count_distinct`, `any`; `HAVING`; `totals`.

	aggregates : List(Case.Tr)
	aggregates = [
		both("group_all", "aggregate", [pg(q_group({})), duck(q_group({})), my(q_group({})), ms(q_group({})), lite(q_group({}))], groups_of(people_rows, |p| p.?team).map(|(k, rows)| group_out(k, rows))),
		both("having", "aggregate", [pg(q_having(1)), duck(q_having(1)), my(q_having(1)), ms(q_having(1)), lite(q_having(1))], groups_of(people_rows, team0).map(|(k, rows)| having_out(k, rows)).keep_if(|r| r.n > 1)),
		both("totals", "aggregate", [pg(q_totals({})), duck(q_totals({})), my(q_totals({})), ms(q_totals({})), lite(q_totals({}))], [totals_out(people_rows)]),
		both("totals_empty", "aggregate", [pg(q_totals_empty(99)), duck(q_totals_empty(99)), my(q_totals_empty(99)), ms(q_totals_empty(99)), lite(q_totals_empty(99))], [totals_out(people_rows.keep_if(|p| p.id > 99))]),
		both("filtered_sum", "aggregate", [pg(q_filtered_sum(2)), duck(q_filtered_sum(2)), my(q_filtered_sum(2)), ms(q_filtered_sum(2)), lite(q_filtered_sum(2))], groups_of(people_rows, team0).map(|(k, rows)| filtered_sum_out(k, rows, 2))),
		ordered("aggregate_order", "aggregate", [pg(q_agg_order({})), duck(q_agg_order({})), my(q_agg_order({})), ms(q_agg_order({})), lite(q_agg_order({}))], groups_of(people_rows, team0).map(|(k, rows)| having_out(k, rows)).sort_with(|a, b| by_desc_then(a.n, b.n, a.team, b.team))),
		both("record_key", "aggregate", [pg(q_record_key({})), duck(q_record_key({})), my(q_record_key({})), ms(q_record_key({})), lite(q_record_key({}))], groups_of(people_rows, record_key).map(|(k, rows)| record_key_out(k, rows))),
	]

	# -------------------------------------------------------------------
	# Window functions (05 §3.4). Plain Roc cannot run `Sql.rank`, so the
	# expected values are computed over the fixture by `window_rows`.

	windows : List(Case.Tr)
	windows = [
		both("rank_lag_lead", "window", [pg(q_window({})), duck(q_window({})), my(q_window({})), ms(q_window({})), lite(q_window({}))], window_rows),
		both("frames", "window", [pg(q_frames({})), duck(q_frames({})), lite(q_frames({}))], frame_rows),
		# 03 R165: the frames with `ROWS` for the `GROUPS .. EXCLUDE TIES` frame
		# (no form on MySQL and SQL Server) give the rows of `frames`.
		both("frames_rows", "window", [pg(q_frames_rows({})), duck(q_frames_rows({})), my(q_frames_rows({})), ms(q_frames_rows({})), lite(q_frames_rows({}))], frame_rows),
		both("window_subquery", "window", [pg(q_window_sub({})), duck(q_window_sub({})), my(q_window_sub({})), ms(q_window_sub({})), lite(q_window_sub({}))], window_sub_rows),
	]

	# -------------------------------------------------------------------
	# Subqueries (05 §3.5): `table.rows(s)` in a lambda, `where_in`, a derived table.

	subqueries : List(Case.Tr)
	subqueries = [
		both("exists", "subquery", [pg(q_exists(5)), duck(q_exists(5)), my(q_exists(5)), ms(q_exists(5)), lite(q_exists(5))], team_rows.keep_if(|t| people_rows.any(|p| p.?team == Ok(t.id) and p.score > 5)).map(title_out)),
		both("not_exists", "subquery", [pg(q_not_exists({})), duck(q_not_exists({})), my(q_not_exists({})), ms(q_not_exists({})), lite(q_not_exists({}))], team_rows.keep_if(|t| people_rows.keep_if(|p| p.?team == Ok(t.id)).is_empty()).map(title_out)),
		both("scalar_count_sum_max", "subquery", [pg(q_scalars({})), duck(q_scalars({})), my(q_scalars({})), ms(q_scalars({})), lite(q_scalars({}))], team_rows.map(scalars_out)),
		both("contains_query", "subquery", [pg(q_contains_query({})), duck(q_contains_query({})), my(q_contains_query({})), ms(q_contains_query({})), lite(q_contains_query({}))], team_rows.keep_if(|t| people_rows.map(team0).contains(t.id)).map(title_out)),
		both("contains_nullable", "subquery", [pg(q_contains_nullable({})), duck(q_contains_nullable({})), my(q_contains_nullable({})), ms(q_contains_nullable({})), lite(q_contains_nullable({}))], people_rows.keep_if(|p| team_rows.map(|t| Sql.null(t.?lead)).contains(Sql.null(p.?team))).map(id_name)),
		both("where_in", "subquery", [pg(q_where_in(1)), duck(q_where_in(1)), my(q_where_in(1)), ms(q_where_in(1)), lite(q_where_in(1))], people_rows.keep_if(|p| team_rows.keep_if(|t| t.id > 1).map(|t| t.id).contains(team0(p))).map(id_name)),
		both("where_in_nullable", "subquery", [pg(q_where_in_nullable({})), duck(q_where_in_nullable({})), my(q_where_in_nullable({})), ms(q_where_in_nullable({})), lite(q_where_in_nullable({}))], people_rows.keep_if(|p| team_rows.map(|t| Sql.null(t.?lead)).contains(Sql.null(p.?team))).map(id_name)),
		both("nested_correlated", "subquery", [pg(q_nested({})), duck(q_nested({})), my(q_nested({})), ms(q_nested({})), lite(q_nested({}))], team_rows.keep_if(|t| people_rows.any(|p| p.?team == Ok(t.id) and people_rows.any(|q| q.score > p.score + 5))).map(title_out)),
		both("renumbered_where_in", "alias", [pg(q_renumbered(5)), duck(q_renumbered(5)), my(q_renumbered(5)), ms(q_renumbered(5)), lite(q_renumbered(5))], renumbered_rows(5)),
		both("derived_table", "subquery", [pg(q_derived(2)), duck(q_derived(2)), my(q_derived(2)), ms(q_derived(2)), lite(q_derived(2))], people_rows.map(|p| { name: p.name, score: p.score }).keep_if(|r| r.score > 2).map(|r| { name: r.name })),
	]

	# -------------------------------------------------------------------
	# Common table expressions (05 §3.5).

	ctes : List(Case.Tr)
	ctes = [
		both("cte_join", "cte", [pg(q_cte(5)), duck(q_cte(5)), my(q_cte(5)), ms(q_cte(5)), lite(q_cte(5))], cte_rows(5)),
		both("two_ctes", "cte", [pg(q_two_ctes({})), duck(q_two_ctes({})), my(q_two_ctes({})), ms(q_two_ctes({})), lite(q_two_ctes({}))], two_cte_rows),
		both("recursive", "cte", [pg(q_recursive(5)), duck(q_recursive(5)), my(q_recursive(5)), ms(q_recursive(5)), lite(q_recursive(5))], [1, 2, 3, 4, 5].map(|k| { n: k })),
	]

	# -------------------------------------------------------------------
	# Set operations (05 §3.6, §5.5).

	set_ops : List(Case.Tr)
	set_ops = [
		both("union_all", "set_op", [pg(q_union_all({})), duck(q_union_all({})), my(q_union_all({})), ms(q_union_all({})), lite(q_union_all({}))], high_names.concat(team_rows.map(|t| { label: t.title }))),
		both("union_dedup", "set_op", [pg(q_union({})), duck(q_union({})), my(q_union({})), ms(q_union({})), lite(q_union({}))], dedup(people_rows.map(|p| { label: p.name }))),
		both("intersect", "set_op", [pg(q_intersect({})), duck(q_intersect({})), my(q_intersect({})), ms(q_intersect({})), lite(q_intersect({}))], dedup(people_rows.keep_if(|p| p.score > 2).map(|p| { label: p.name })).keep_if(|r| people_rows.any(|p| p.score < 5 and p.name == r.label))),
		both("except", "set_op", [pg(q_except({})), duck(q_except({})), my(q_except({})), ms(q_except({})), lite(q_except({}))], dedup(people_rows.map(|p| { label: p.name })).keep_if(|r| !(people_rows.any(|p| p.score > 2 and p.name == r.label)))),
		both("nested_compound", "set_op", [pg(q_nested_compound({})), duck(q_nested_compound({})), my(q_nested_compound({})), ms(q_nested_compound({})), lite(q_nested_compound({}))], nested_compound_rows),
		ordered("compound_order_limit", "set_op", [pg(q_compound_order({})), duck(q_compound_order({})), my(q_compound_order({})), ms(q_compound_order({})), lite(q_compound_order({}))], compound_order_rows),
		both("arm_with_limit", "set_op", [pg(q_arm_limit({})), duck(q_arm_limit({})), my(q_arm_limit({})), ms(q_arm_limit({})), lite(q_arm_limit({}))], arm_limit_rows),
	]

	# -------------------------------------------------------------------
	# The polarity cases of 05 §5.4, now from the translator: each Roc
	# function of `Polarity` is the filter or output of a query on `t`.

	polarity : List(Case.Tr)
	polarity = [
		on_nulls("c01", [pg(pc01({})), duck(pc01({})), my(pc01({})), ms(pc01({})), lite(pc01({}))], p_c01),
		on_nulls("c02", [pg(pc02({})), duck(pc02({})), my(pc02({})), ms(pc02({})), lite(pc02({}))], p_c02),
		on_nulls("c03", [pg(pc03({})), duck(pc03({})), my(pc03({})), ms(pc03({})), lite(pc03({}))], p_c03),
		on_nulls("c04", [pg(pc04({})), duck(pc04({})), my(pc04({})), ms(pc04({})), lite(pc04({}))], p_c04),
		on_nulls("c05", [pg(pc05({})), duck(pc05({})), my(pc05({})), ms(pc05({})), lite(pc05({}))], p_c05),
		on_nulls("c06", [pg(pc06({})), duck(pc06({})), my(pc06({})), ms(pc06({})), lite(pc06({}))], p_c06),
		on_nulls("c07", [pg(pc07({})), duck(pc07({})), my(pc07({})), ms(pc07({})), lite(pc07({}))], p_c07),
		on_nulls("c08", [pg(pc08({})), duck(pc08({})), my(pc08({})), ms(pc08({})), lite(pc08({}))], p_c08),
		on_nulls("c09", [pg(pc09({})), duck(pc09({})), my(pc09({})), ms(pc09({})), lite(pc09({}))], p_c09),
		on_nulls("c10", [pg(pc10({})), duck(pc10({})), my(pc10({})), ms(pc10({})), lite(pc10({}))], p_c10),
		on_nulls("c11", [pg(pc11({})), duck(pc11({})), my(pc11({})), ms(pc11({})), lite(pc11({}))], p_c11),
		on_nulls("c12", [pg(pc12({})), duck(pc12({})), my(pc12({})), ms(pc12({})), lite(pc12({}))], p_c12),
		on_nulls("c13", [pg(pc13({})), duck(pc13({})), my(pc13({})), ms(pc13({})), lite(pc13({}))], p_c13),
		on_nulls("c14", [pg(pc14({})), duck(pc14({})), my(pc14({})), ms(pc14({})), lite(pc14({}))], p_c14),
		on_nulls("cap_eq", [pg(pcap_eq(1)), duck(pcap_eq(1)), my(pcap_eq(1)), ms(pcap_eq(1)), lite(pcap_eq(1))], |r| p_cap_eq(r, 1)),
		on_nulls("cap_ne", [pg(pcap_ne(1)), duck(pcap_ne(1)), my(pcap_ne(1)), ms(pcap_ne(1)), lite(pcap_ne(1))], |r| p_cap_ne(r, 1)),
		on_nulls("cap_opt_eq_null", [pg(pcap_opt_eq(Err(Null))), duck(pcap_opt_eq(Err(Null))), my(pcap_opt_eq(Err(Null))), ms(pcap_opt_eq(Err(Null))), lite(pcap_opt_eq(Err(Null)))], |r| p_cap_opt_eq(r, Err(Null))),
		on_nulls("cap_opt_eq_one", [pg(pcap_opt_eq(Ok(1))), duck(pcap_opt_eq(Ok(1))), my(pcap_opt_eq(Ok(1))), ms(pcap_opt_eq(Ok(1))), lite(pcap_opt_eq(Ok(1)))], |r| p_cap_opt_eq(r, Ok(1))),
		on_nulls("cap_opt_ne_null", [pg(pcap_opt_ne(Err(Null))), duck(pcap_opt_ne(Err(Null))), my(pcap_opt_ne(Err(Null))), ms(pcap_opt_ne(Err(Null))), lite(pcap_opt_ne(Err(Null)))], |r| p_cap_opt_ne(r, Err(Null))),
		on_nulls("cap_opt_ne_one", [pg(pcap_opt_ne(Ok(1))), duck(pcap_opt_ne(Ok(1))), my(pcap_opt_ne(Ok(1))), ms(pcap_opt_ne(Ok(1))), lite(pcap_opt_ne(Ok(1)))], |r| p_cap_opt_ne(r, Ok(1))),
		valued("v1", [pg(pv1({})), duck(pv1({})), my(pv1({})), ms(pv1({})), lite(pv1({}))], p_v1),
		valued("v2", [pg(pv2({})), duck(pv2({})), my(pv2({})), ms(pv2({})), lite(pv2({}))], p_v2),
		valued("v3", [pg(pv3({})), duck(pv3({})), my(pv3({})), ms(pv3({})), lite(pv3({}))], p_v3),
		on_nulls("k1", [pg(pk1({})), duck(pk1({})), my(pk1({})), ms(pk1({})), lite(pk1({}))], p_k1),
		on_nulls("k2", [pg(pk2({})), duck(pk2({})), my(pk2({})), ms(pk2({})), lite(pk2({}))], p_k2),
		valued("k3", [pg(pk3({})), duck(pk3({})), my(pk3({})), ms(pk3({})), lite(pk3({}))], p_k3),
	]
}

# ---------------------------------------------------------------------------
# Targets: each helper fixes the dialect of a generic query at the call.

Pg : Postgres.Db({})

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

Lite : Sqlite.Db({})

## SQLite with JSON1 (always from 3.38).
LiteJson : Sql.Db(Sqlite.Json1, Sqlite.Caps({ json1 : {} }))

## SQLite 3.39 and newer: JSON1 and `RIGHT`/`FULL JOIN`.
LiteNewApp :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| lite_new_config
}

lite_new_config : Sql.Config
lite_new_config = Sqlite.config([Sqlite.json1, Sqlite.right_join])

LiteNew : Sql.Db(LiteNewApp, Sqlite.Caps({ json1 : {}, right_join : {} }))

rendered : Str, Sql.Prepared(Sql.Db(d, c), out) -> Case.R where [d.Sql.Dialect]
rendered = |target, p| { target, steps: p.to_sql(), inputs: p.inputs(), params: p.params() ?? [] }

pg : Sql.Prepared(Pg, out) -> Case.R
pg = |p| rendered("postgres", p)

duck : Sql.Prepared(Duck, out) -> Case.R
duck = |p| rendered("duckdb", p)

my : Sql.Prepared(My, out) -> Case.R
my = |p| rendered("mysql", p)

ms : Sql.Prepared(Ms, out) -> Case.R
ms = |p| rendered("mssql", p)

lite : Sql.Prepared(Lite, out) -> Case.R
lite = |p| rendered("sqlite", p)

lite_json : Sql.Prepared(LiteJson, out) -> Case.R
lite_json = |p| rendered("sqlite+json1", p)

lite_new : Sql.Prepared(LiteNew, out) -> Case.R
lite_new = |p| rendered("sqlite+new", p)

json : a -> Str where [a.Encoding.Json.Encodable(err)]
json = |v| Encoding.Json.to_str_try(v) ?? "\"ENCODE-ERROR\""

both : Str, Str, List(Case.R), List(a) -> Case.Tr where [a.Encoding.Json.Encodable(err)]
both = |name, rule, renders, rows| { name, rule, fixture: "roc", renders, want: rows.map(json), ordered: Bool.False, all_steps: Bool.False }

ordered : Str, Str, List(Case.R), List(a) -> Case.Tr where [a.Encoding.Json.Encodable(err)]
ordered = |name, rule, renders, rows| { ..both(name, rule, renders, rows), ordered: Bool.True }

## A page and its total: the page's rows in order, then the total's one row.
paged_case : Str, List(Case.R), { rows : List(Card), total : U64 } -> Case.Tr
paged_case = |name, renders, page| { ..both(name, "paged", renders, page.rows), want: page.rows.map(json).append(json({ total: page.total })), ordered: Bool.True, all_steps: Bool.True }

# ---------------------------------------------------------------------------
# The dynamic search (Phase 6) over `people`, read through a narrower row type
# (`Card`), so that a whole row is a result plain Roc can encode.

Card : { id : I64, name : Str, score : I64, team : Try(I64, [Null]) }

## The table `people` read as cards. Unannotated uses only: an annotated
## function whose chain reads a table from a call like this, with a
## `Try(_, [Null])` field in the row, is refused by the fork (13 F-6.1).
cards : {} -> Sql.Table(db, Card)
cards = |{}| Sql.table("people")

card : Person -> Card
card = |p| { id: p.id, name: p.name, score: p.score, team: Sql.null(p.?team) }

card_rows : List(Card)
card_rows = people_rows.map(card)

empty_cards : List(Card)
empty_cards = []

keep_prefix : Card, Str -> Bool
keep_prefix = |c, s| c.name.starts_with(s)

keep_min : Card, I64 -> Bool
keep_min = |c, m| c.score >= m

keep_team : Card, I64 -> Bool
keep_team = |c, t| c.team == Ok(t)

prefixed = |s| cards({}).clause(|c| keep_prefix(c, s))

at_least = |m| cards({}).clause(|c| keep_min(c, m))

in_team = |t| cards({}).clause(|c| keep_team(c, t))

card_by_score = |{}| cards({}).order(|c| c.score)

card_by_team = |{}| cards({}).order(|c| c.team)

card_by_id = |{}| cards({}).order(|c| c.id)

Form : { prefix : Try(Str, [None]), min : Try(I64, [None]), teams : List(I64), sort : [ByScore, ByTeam], desc : Bool, page : Try(U64, [None]) }

## The search: each clause present when the form has its value.
search = |f| {
	base = cards({}).dynamic()
	with_prefix = match f.prefix {
		Ok(s) => base.filter(prefixed(s))
		Err(_) => base
	}
	with_min = match f.min {
		Ok(m) => with_prefix.filter(at_least(m))
		Err(_) => with_prefix
	}
	with_teams = if (f.teams.is_empty()) with_min else with_min.filter(Sql.Clause.any_of(f.teams.map(in_team)))
	key = match f.sort {
		ByScore => card_by_score({})
		ByTeam => card_by_team({})
	}
	ordered_by = with_teams.order(key, if (f.desc) Desc else Asc).order(card_by_id({}), Asc)
	match f.page {
		Ok(p) => ordered_by.limit(2).offset(p * 2)
		Err(_) => ordered_by
	}
}

## The same search as plain Roc over the fixture.
searched : Form -> List(Card)
searched = |f| {
	kept = card_rows.keep_if(
		|c| {
			a = match f.prefix {
				Ok(s) => keep_prefix(c, s)
				Err(_) => Bool.True
			}
			b = match f.min {
				Ok(m) => keep_min(c, m)
				Err(_) => Bool.True
			}
			t = f.teams.is_empty() or f.teams.any(|x| keep_team(c, x))
			a and b and t
		},
	)
	sorted_rows = kept.sort_with(|a, b| form_order(f, a, b))
	match f.page {
		Ok(p) => sorted_rows.drop_first(p * 2).take_first(2)
		Err(_) => sorted_rows
	}
}

## The order of the search: the key in its direction, absent teams first
## ascending and last descending (03 R3), then the id.
form_order : Form, Card, Card -> [Before, Same, After]
form_order = |f, a, b| {
	first = match (f.sort, f.desc) {
		(ByScore, Bool.False) => cmp_i64(a.score, b.score)
		(ByScore, Bool.True) => cmp_i64(b.score, a.score)
		(ByTeam, desc) =>
			match (a.team, b.team) {
				(Err(_), Ok(_)) => if (desc) After else Before
				(Ok(_), Err(_)) => if (desc) Before else After
				(Ok(x), Ok(y)) => if (desc) cmp_i64(y, x) else cmp_i64(x, y)
				_ => Same
			}
	}
	match first {
		Same => cmp_i64(a.id, b.id)
		other => other
	}
}

cmp_i64 : I64, I64 -> [Before, Same, After]
cmp_i64 = |x, y| if (x < y) Before else if (x > y) After else Same

score_then_id : Card, Card -> [Before, Same, After]
score_then_id = |a, b| form_order(sorted(ByScore, Bool.False), a, b)

team_then_id_card : Card, Card -> [Before, Same, After]
team_then_id_card = |a, b| form_order(sorted(ByTeam, Bool.False), a, b)

no_form : Form
no_form = { prefix: Err(None), min: Err(None), teams: [], sort: ByTeam, desc: Bool.False, page: Err(None) }

## Every combination of the three optional clauses, ordered by team.
combinations : List(Form)
combinations = [Err(None), Ok("a")].join_map(|prefix| [Err(None), Ok(3)].join_map(|min| [[], [1, 3]].map(|tms| { ..no_form, prefix, min, teams: tms })))

form_name : Form -> Str
form_name = |f| {
	p = match f.prefix {
		Ok(_) => "prefix"
		Err(_) => "-"
	}
	m = match f.min {
		Ok(_) => "min"
		Err(_) => "-"
	}
	t = if (f.teams.is_empty()) "-" else "teams"
	"${p}_${m}_${t}"
}

sorted : [ByScore, ByTeam], Bool -> Form
sorted = |sort, desc| { ..no_form, sort, desc }

paging : U64 -> Form
paging = |p| { ..no_form, sort: ByScore, desc: Bool.True, page: Ok(p) }

## The form without its page: the rows a page is cut from.
all_of_form : Form -> Form
all_of_form = |f| { ..f, page: Err(None) }

page_of : List(Card), U64, U64 -> { rows : List(Card), total : U64 }
page_of = |rows, page, size| { rows: rows.drop_first(page * size).take_first(size), total: rows.len() }

no_clause = |{}| cards({}).dynamic().filter(Sql.Clause.any_of([]))

## A projection as the base: the clause and the key over its result.
team_min = |m| Sql.from(people({})).select(card).clause(|c| keep_min(c, m))

team_key = |{}| Sql.from(people({})).select(card).order(|c| c.team)

selected_search = |m, desc| Sql.from(people({})).select(card).dynamic().filter(team_min(m)).order(team_key({}), if (desc) Desc else Asc).order(Sql.from(people({})).select(card).order(|c| c.id), Asc)

selected_rows : I64, Bool -> List(Card)
selected_rows = |m, desc| card_rows.keep_if(|c| keep_min(c, m)).sort_with(|a, b| form_order({ ..no_form, sort: ByTeam, desc }, a, b))

## A left join written again in each clause, filtered on its outer-joined side.
joined_out : (Person, Try(Team, [Null])) -> { id : I64, title : Try(Str, [Null]) }
joined_out = |(p, t)| { id: p.id, title: t.map_ok(|x| x.title) }

joined_search = |title| Sql.from(people({})).left_join(teams({}), |p, t| p.?team == Ok(t.id)).select(joined_out).dynamic().filter(Sql.from(people({})).left_join(teams({}), |p, t| p.?team == Ok(t.id)).select(joined_out).clause(|o| o.title == Ok(title)))

joined_search_all = |{}| Sql.from(people({})).left_join(teams({}), |p, t| p.?team == Ok(t.id)).select(joined_out).dynamic()

joined_rows : Str -> List({ id : I64, title : Try(Str, [Null]) })
joined_rows = |title| joined_rows_all.keep_if(|r| r.title == Ok(title))

joined_rows_all : List({ id : I64, title : Try(Str, [Null]) })
joined_rows_all = people_rows.map(|p| joined_out((p, team_rows.find_first(|t| p.?team == Ok(t.id)).map_err(|_| Null))))

q_paged_query = |page| Sql.from(cards({})).filter(|c| keep_min(c, 0)).order_by(|c| c.score, Asc).order_by(|c| c.id, Asc).limit(3).offset(page * 3).ready_paged()

q_one_by_id = |id| Sql.from(cards({})).filter(|c| c.id == id).ready_one()

q_one_top = |{}| Sql.from(cards({})).order_by(|c| c.score, Asc).order_by(|c| c.id, Asc).ready_one()

q_one_offset = |n| Sql.from(cards({})).order_by(|c| c.score, Asc).order_by(|c| c.id, Asc).offset(n).ready_one()

q_single_name = |name| Sql.from(cards({})).filter(|c| c.name == name).ready_single()

q_single_above = |min| Sql.from(cards({})).filter(|c| c.score > min).order_by(|c| c.id, Asc).select(|c| { id: c.id, name: c.name }).ready_single()

q_single_union = |n| Sql.from(people({})).filter(|p| p.name == n).select(|p| { label: p.name }).union(Sql.from(teams({})).filter(|t| t.title == n).select(|t| { label: t.title })).ready_single()

q_value_totals = |{}| Sql.from(people({})).totals(totals_out).ready_value()

q_value_totals_empty = |m| Sql.from(people({})).filter(|p| p.id > m).totals(totals_out).ready_value()

q_paged_selected = |m| Sql.from(people({})).select(card).filter(|c| keep_min(c, m)).order_by(|c| c.team, Asc).order_by(|c| c.id, Asc).limit(2).ready_paged()

# ---------------------------------------------------------------------------
# Typed keys (26 R521): the tables `people` and `teams` read as nominal rows.

KeyPerson := { id : Sql.Key(KeyPerson), name : Str, team ?: Sql.Key(KeyTeam), score : I64, ratio : F64, nick ?: Str }.{
	parser_for : _
}

KeyTeam := { id : Sql.Key(KeyTeam), title : Str, lead ?: Sql.Key(KeyPerson) }.{
	parser_for : _
}

key_people : {} -> Sql.Table(db, KeyPerson)
key_people = |{}| Sql.table("people")

key_teams : {} -> Sql.Table(db, KeyTeam)
key_teams = |{}| Sql.table("teams")

q_key_join = |{}| Sql.from(key_people({})).join(key_teams({}), |p, t| p.?team == Ok(t.id)).select(|(p, t)| { name: p.name, title: t.title }).ready()

q_key_team = |who| Sql.from(key_people({})).filter(|p| p.?team == Ok(who)).select(|p| { id: p.id, name: p.name }).ready()

q_key_after = |{}| Sql.from(key_people({})).filter(|p| p.id > Sql.Key.of(3)).order_by(|p| p.id, Asc).select(|p| { id: p.id, name: p.name }).ready()

q_key_nested = |{}| Sql.from(key_teams({})).select_with(|s, t| { title: t.title, members: key_people({}).rows(s).keep_if(|p| p.?team == Ok(t.id)).sort_by(|p| p.id).map(|p| p.id) }).order_by(|r| r.title.count_utf8_bytes(), Asc).ready()

key_members_out : Team -> { title : Str, members : List(I64) }
key_members_out = |t| { title: t.title, members: people_rows.keep_if(|p| p.?team == Ok(t.id)).sort_by(|p| p.id).map(|p| p.id) }

q_key_group = |{}| Sql.from(key_people({})).group_by(|p| p.?team).aggregate(|k, rows| { team: Sql.null(k), n: rows.len() }).ready()

# ---------------------------------------------------------------------------
# Nested lists (03 R250).

## A member of a team, as the nested list reads it and as plain Roc gives it.
Member : { id : I64, name : Str, nick : Try(Str, [Null]) }

member : Person -> Member
member = |p| { id: p.id, name: p.name, nick: Sql.null(p.?nick) }

q_members = |{}| Sql.from(teams({})).select_with(|s, t| { title: t.title, members: people({}).rows(s).keep_if(|p| p.?team == Ok(t.id)).sort_by(|p| p.id).map(|p| member(p)) }).order_by(|r| r.title.count_utf8_bytes(), Asc).ready()

members_out : Team -> { title : Str, members : List(Member) }
members_out = |t| { title: t.title, members: people_rows.keep_if(|p| p.?team == Ok(t.id)).sort_by(|p| p.id).map(member) }

q_bodies = |{}| Sql.from(people({})).order_by(|p| p.id, Asc).select_with(|s, p| { id: p.id, bodies: notes({}).rows(s).keep_if(|n| n.person == p.id).sort_by_reversed(|n| n.id).map(|n| n.body) }).ready()

bodies_out : Person -> { id : I64, bodies : List(Str) }
bodies_out = |p| { id: p.id, bodies: note_rows.keep_if(|n| n.person == p.id).sort_by_reversed(|n| n.id).map(|n| n.body) }

## A note with a column of each kind a nested list holds: a Bool column, a
## float, a nullable integer, a computed Bool and computed text.
NoteOut : { id : I64, done : Bool, weight : F64, prio : Try(I64, [Null]), heavy : Bool, label : Str }

note_out : Note -> NoteOut
note_out = |n| { id: n.id, done: n.done, weight: n.weight, prio: Sql.null(n.?prio), heavy: n.weight > 1.0, label: "${n.body}!" }

## Two sort keys: the last `sort_by` is the first key, as Roc's stable sort gives.
q_typed = |below| Sql.from(people({})).filter(|p| p.id < below).order_by(|p| p.id, Asc).select_with(|s, p| { id: p.id, notes: notes({}).rows(s).keep_if(|n| n.person == p.id).sort_by(|n| n.id).sort_by(|n| n.?prio ?? 9).map(|n| note_out(n)) }).ready()

typed_out : Person -> { id : I64, notes : List(NoteOut) }
typed_out = |p| { id: p.id, notes: note_rows.keep_if(|n| n.person == p.id).sort_by(|n| n.id).sort_by(|n| n.?prio ?? 9).map(note_out) }

## A row, a joined row and the notes of the first: "a post with its author
## and its comments".
q_joined = |min| Sql.from(people({})).join(teams({}), |p, t| p.?team == Ok(t.id)).filter(|(p, _)| p.score >= min).select_with(|s, (p, t)| { name: p.name, team: t.title, notes: notes({}).rows(s).keep_if(|n| n.person == p.id).sort_by(|n| n.id).map(|n| { id: n.id, body: n.body }) }).ready()

joined_nested : I64 -> List({ name : Str, team : Str, notes : List({ id : I64, body : Str }) })
joined_nested = |min| people_rows.keep_if(|p| p.score >= min).join_map(
	|p| team_rows.keep_if(|t| p.?team == Ok(t.id)).map(
		|t| { name: p.name, team: t.title, notes: note_rows.keep_if(|n| n.person == p.id).sort_by(|n| n.id).map(|n| { id: n.id, body: n.body }) },
	),
)

TeamMembers : { id : I64, members : List(Member) }

team_members : Team -> TeamMembers
team_members = |t| { id: t.id, members: people_rows.keep_if(|p| p.?team == Ok(t.id)).sort_by(|p| p.id).map(member) }

q_nested_paged = |{}| Sql.from(teams({})).select_with(|s, t| { id: t.id, members: people({}).rows(s).keep_if(|p| p.?team == Ok(t.id)).sort_by(|p| p.id).map(|p| member(p)) }).order_by(|r| r.id, Desc).limit(2).ready_paged()

nested_page : List(TeamMembers)
nested_page = team_rows.sort_by_reversed(|t| t.id).take_first(2).map(team_members)

q_nested_dynamic = |{}| Sql.from(teams({})).select_with(|s, t| { id: t.id, members: people({}).rows(s).keep_if(|p| p.?team == Ok(t.id)).sort_by(|p| p.id).map(|p| member(p)) }).dynamic().filter(Sql.from(teams({})).select_with(|s, t| { id: t.id, members: people({}).rows(s).keep_if(|p| p.?team == Ok(t.id)).sort_by(|p| p.id).map(|p| member(p)) }).clause(|r| r.id > 1)).order(Sql.from(teams({})).select_with(|s, t| { id: t.id, members: people({}).rows(s).keep_if(|p| p.?team == Ok(t.id)).sort_by(|p| p.id).map(|p| member(p)) }).order(|r| r.id), Asc)

nested_dynamic_rows : List(TeamMembers)
nested_dynamic_rows = team_rows.keep_if(|t| t.id > 1).map(team_members)

Note : { id : I64, person : I64, body : Str, prio ?: I64, done : Bool, weight : F64 }

notes : {} -> Sql.Table(db, Note)
notes = |{}| Sql.table("notes")

## The same rows as the table `notes` of the fixture `roc`: quotes, a tab,
## non-ASCII text (a character outside the BMP too), an empty string, an
## absent priority, a large float.
note_rows : List(Note)
note_rows = [
	{ id: 1, person: 1, body: "first", prio: 2, done: Bool.True, weight: 0.5 },
	{ id: 2, person: 1, body: "say \"hi\"\tthere", done: Bool.False, weight: -1.25 },
	{ id: 3, person: 3, body: "Zoë 日本 🐦", prio: 1, done: Bool.True, weight: 1.0e20 },
	{ id: 4, person: 1, body: "", prio: 1, done: Bool.False, weight: 0.0 },
	{ id: 5, person: 6, body: "x", done: Bool.True, weight: 3.75 },
]

# ---------------------------------------------------------------------------
# The fixture `roc`, as Roc values (the same rows as tests/differential.py).

## The fixture table `dated`: the package's column types, stored as the text
## the package binds (on SQLite) or as the engine's own type (PostgreSQL).
Dated : { id : I64, day : Sql.Date, clock : Sql.Time, at : Sql.Timestamp, key : Sql.Uuid, seen : Try(Sql.Date, [Null]) }

dated : {} -> Sql.Table(db, Dated)
dated = |{}| Sql.table("dated")

day : I64, I64, I64 -> Sql.Date
day = |y, m, d| Sql.Date.from_ymd(y, m, d) ?? crash "a date"

hms : I64, I64, I64, I64 -> Sql.Time
hms = |h, m, sec, micro| Sql.Time.from_hms(h, m, sec, micro) ?? crash "a time"

uuid : Str -> Sql.Uuid
uuid = |text| Sql.Uuid.from_str(text) ?? crash "a UUID"

stamp : Str -> Sql.Timestamp
stamp = |text| Sql.Timestamp.from_str(text) ?? crash "a timestamp"

leap = day(2024, 2, 29)

noon = hms(12, 0, 0, 0)

leap_start = stamp("2024-02-29T00:00:00Z")

key2 = uuid("ffffffff-ffff-4fff-bfff-ffffffffffff")

dated_rows : List(Dated)
dated_rows = [
	{ id: 1, day: leap, clock: hms(12, 34, 56, 500_000), at: stamp("1970-01-01T00:00:01.000001Z"), key: uuid("0e1a2b3c-4d5e-4f70-8192-a3b4c5d6e7f8"), seen: Err(Null) },
	{ id: 2, day: day(1999, 12, 31), clock: hms(0, 0, 0, 0), at: stamp("2038-01-19T03:14:08.000000Z"), key: key2, seen: Ok(leap) },
	{ id: 3, day: day(1, 1, 1), clock: hms(23, 59, 59, 999_999), at: stamp("1969-12-31T23:59:59.000000Z"), key: uuid("00000000-0000-4000-8000-000000000003"), seen: Ok(day(1, 1, 1)) },
	{ id: 4, day: day(2024, 3, 1), clock: noon, at: stamp("2024-02-29T23:59:59.999999Z"), key: uuid("12345678-9abc-4def-8123-456789abcdef"), seen: Ok(day(2024, 3, 1)) },
]

q_since = |since| Sql.from(dated({})).filter(|r| r.day > since).select(|r| { id: r.id }).ready()

keep_between : Dated, Sql.Date, Sql.Date -> Bool
keep_between = |r, from, to| r.day >= from and r.day <= to and !(r.day == from)

q_between = |from, to| Sql.from(dated({})).filter(|r| keep_between(r, from, to)).select(|r| { id: r.id }).ready()

q_clock = |c| Sql.from(dated({})).filter(|r| r.clock < c).select(|r| { id: r.id }).ready()

q_at = |t| Sql.from(dated({})).filter(|r| r.at > t).select(|r| { id: r.id }).ready()

q_key = |k| Sql.from(dated({})).filter(|r| r.key == k).select(|r| { id: r.id }).ready()

q_seen = |d| Sql.from(dated({})).filter(|r| r.seen == Ok(d)).select(|r| { id: r.id }).ready()

later_out : Dated, Sql.Date -> { id : I64, later : Bool, same_seen : Bool }
later_out = |r, d| { id: r.id, later: r.day > d, same_seen: r.seen == Ok(d) }

q_later = |d| Sql.from(dated({})).select(|r| later_out(r, d)).ready()

## The fixture table `amounts` (`numeric`, PostgreSQL only): `NUMERIC`
## values with several scales, a 60-digit value, 30 places, a negative zero,
## and ties of rounding with both signs.
Amount : { id : I64, a : Sql.Numeric, b : Sql.Numeric, c : Try(Sql.Numeric, [Null]) }

amounts : {} -> Sql.Table(db, Amount)
amounts = |{}| Sql.table("amounts")

dn : Str -> Sql.Numeric
dn = |text| Sql.Numeric.from_str(text) ?? crash "a numeric"

amount_rows : List(Amount)
amount_rows = [
	{ id: 1, a: dn("1.50"), b: dn("2.25"), c: Ok(dn("1.5")) },
	{ id: 2, a: dn("-0.005"), b: dn("3"), c: Err(Null) },
	{ id: 3, a: dn("123456789012345678901234567890123456789012345678901234567890"), b: dn("0.000000000000000000000000000001"), c: Ok(dn("-7")) },
	{ id: 4, a: dn("-0.00"), b: dn("0"), c: Ok(dn("0.000")) },
	{ id: 5, a: dn("2.5"), b: dn("-2.5"), c: Err(Null) },
	{ id: 6, a: dn("-1.005"), b: dn("1.005"), c: Ok(dn("-1.005")) },
	{ id: 7, a: dn("999999999999999999999.999999999999999999"), b: dn("-0.15"), c: Ok(dn("1.50")) },
]

## A case on the fixture `numeric`, compared as exact text (tests/differential.py).
num_case : Str, List(Case.R), List(a) -> Case.Tr where [a.Encoding.Json.Encodable(err)]
num_case = |name, renders, rows| { ..both(name, "numeric", renders, rows), fixture: "numeric" }

## A row's id and one number of it, as text.
num_out : Amount, (Amount -> Sql.Numeric) -> { id : I64, v : Str }
num_out = |r, f| { id: r.id, v: f(r).to_str() }

num_plus = |r| r.a + r.b

num_minus = |r| r.a - r.b

num_times = |r| r.a * r.b

num_negate = |r| -r.a

num_round_2 = |r| r.a.round_to(2)

num_round_0 = |r| r.a.round_to(0)

num_mixed = |r| (r.a * r.b).round_to(3) - -r.b

num_scaled = |r, k| r.a * k

q_num_read = |{}| Sql.from(amounts({})).select(|r| { id: r.id, v: r.a }).ready()

q_num_plus = |{}| Sql.from(amounts({})).select(|r| { id: r.id, v: num_plus(r) }).ready()

q_num_minus = |{}| Sql.from(amounts({})).select(|r| { id: r.id, v: num_minus(r) }).ready()

q_num_times = |{}| Sql.from(amounts({})).select(|r| { id: r.id, v: num_times(r) }).ready()

q_num_negate = |{}| Sql.from(amounts({})).select(|r| { id: r.id, v: num_negate(r) }).ready()

q_num_round_2 = |{}| Sql.from(amounts({})).select(|r| { id: r.id, v: num_round_2(r) }).ready()

q_num_round_0 = |{}| Sql.from(amounts({})).select(|r| { id: r.id, v: num_round_0(r) }).ready()

q_num_mixed = |{}| Sql.from(amounts({})).select(|r| { id: r.id, v: num_mixed(r) }).ready()

q_num_round = |places| Sql.from(amounts({})).select(|r| { id: r.id, v: r.b.round_to(places) }).ready()

q_num_scaled = |k| Sql.from(amounts({})).select(|r| { id: r.id, v: num_scaled(r, k) }).ready()

q_num_eq = |k| Sql.from(amounts({})).filter(|r| r.a == k).select(|r| { id: r.id }).ready()

q_num_lt = |k| Sql.from(amounts({})).filter(|r| r.a < k).select(|r| { id: r.id }).ready()

q_num_gte = |k| Sql.from(amounts({})).filter(|r| r.a >= k).select(|r| { id: r.id }).ready()

q_num_c = |k| Sql.from(amounts({})).filter(|r| r.c == Ok(k)).select(|r| { id: r.id }).ready()

## The fixture table `zoned` (PostgreSQL only): `TIMESTAMPTZ` columns, written
## with several offsets; rows 1 and 2 are one instant.
Zoned : { id : I64, at : Postgres.Timestamptz, seen : Try(Postgres.Timestamptz, [Null]) }

zoned : {} -> Sql.Table(db, Zoned)
zoned = |{}| Sql.table("zoned")

tz : Str -> Postgres.Timestamptz
tz = |text| Postgres.Timestamptz.from_str(text) ?? crash "a timestamptz"

tz_probe = tz("2024-02-29T05:30:00+05:30")

tz_epoch = tz("1970-01-01T00:00:00Z")

zoned_rows : List(Zoned)
zoned_rows = [
	{ id: 1, at: tz("2024-02-29 00:00:00+00"), seen: Err(Null) },
	{ id: 2, at: tz("2024-02-29T05:30:00+05:30"), seen: Ok(tz_epoch) },
	{ id: 3, at: tz("1969-12-31T23:59:59.999999-01:00"), seen: Ok(tz("1969-12-31T23:59:59.999999-01:00")) },
	{ id: 4, at: tz("2038-01-19T03:14:08Z"), seen: Ok(tz("2038-01-19T03:14:08Z")) },
]

q_tz_after = |t| Sql.from(zoned({})).filter(|r| r.at > t).select(|r| { id: r.id }).ready()

q_tz_eq = |t| Sql.from(zoned({})).filter(|r| r.at == t).select(|r| { id: r.id }).ready()

q_tz_lte = |t| Sql.from(zoned({})).filter(|r| r.at <= t).select(|r| { id: r.id }).ready()

q_tz_seen = |t| Sql.from(zoned({})).filter(|r| r.seen == Ok(t)).select(|r| { id: r.id }).ready()

tz_out : Zoned, Postgres.Timestamptz -> { id : I64, later : Bool, same : Bool }
tz_out = |r, t| { id: r.id, later: r.at >= t, same: r.seen == Ok(t) }

q_tz_out = |t| Sql.from(zoned({})).select(|r| tz_out(r, t)).ready()

Person : { id : I64, name : Str, team ?: I64, score : I64, ratio : F64, nick ?: Str }

Team : { id : I64, title : Str, lead ?: I64 }

people : {} -> Sql.Table(db, Person)
people = |{}| Sql.table("people")

teams : {} -> Sql.Table(db, Team)
teams = |{}| Sql.table("teams")

people_rows : List(Person)
people_rows = [
	{ id: 1, name: "ann", team: 1, score: 2, ratio: 0.5, nick: "a" },
	{ id: 2, name: "bob", team: 1, score: 3, ratio: 1.25 },
	{ id: 3, name: "cy", team: 2, score: 10, ratio: 2.0, nick: "" },
	{ id: 4, name: "di", score: 7, ratio: 0.25, nick: "di" },
	{ id: 5, name: "ed", team: 2, score: -1, ratio: -1.5 },
	{ id: 6, name: "Zoë ✓", team: 3, score: 1000000000000, ratio: 3.75, nick: "zo" },
	{ id: 7, name: "ann", team: 3, score: 3, ratio: 0.0, nick: "a" },
	{ id: 8, name: "ålfa", score: 0, ratio: 1.0, nick: "ålfa" },
]

team_rows : List(Team)
team_rows = [{ id: 1, title: "red", lead: 2 }, { id: 2, title: "blue" }, { id: 4, title: "empty", lead: 1 }]

id_name : Person -> { id : I64, name : Str }
id_name = |p| { id: p.id, name: p.name }

title_out : Team -> { title : Str }
title_out = |t| { title: t.title }

team0 : Person -> I64
team0 = |p| p.?team ?? 0

# ---------------------------------------------------------------------------
# Builtins

keep_cmp : Person, I64 -> Bool
keep_cmp = |p, n| p.score > n and p.score <= 10 and p.ratio >= 0.5 and p.ratio < 3.0

q_cmp = |n| Sql.from(people({})).filter(|p| keep_cmp(p, n)).select(id_name).ready()

keep_eq : Person, Str -> Bool
keep_eq = |p, s| p.name == s or p.score == 7 or (p.score > 2) == (p.ratio > 1.0)

q_eq = |s| Sql.from(people({})).filter(|p| keep_eq(p, s)).select(id_name).ready()

keep_not : Person -> Bool
keep_not = |p| !(p.score == 3) and p.name != "cy"

q_not = |{}| Sql.from(people({})).filter(keep_not).select(id_name).ready()

arith_out : Person, I64 -> { id : I64, a : I64, b : I64, c : I64, d : I64, e : F64, f : F64 }
arith_out = |p, n| { id: p.id, a: p.score + 1, b: p.score - n, c: p.score * 2, d: -p.score, e: p.ratio * 2.0 + 1.0 - p.ratio, f: p.score.to_f64() }

q_arith = |n| Sql.from(people({})).select(|p| arith_out(p, n)).ready()

concat_out : Person -> { id : I64, s : Str, t : Str }
concat_out = |p| { id: p.id, s: "${p.name}-${p.name}!", t: Str.concat(p.name, "x") }

q_concat = |{}| Sql.from(people({})).select(concat_out).ready()

q_starts = |prefix| Sql.from(people({})).filter(|p| p.name.starts_with(prefix)).select(id_name).ready()

q_ends = |suffix| Sql.from(people({})).filter(|p| p.name.ends_with(suffix)).select(id_name).ready()

q_contains = |needle| Sql.from(people({})).filter(|p| p.name.contains(needle)).select(id_name).ready()

q_not_contains = |needle| Sql.from(people({})).filter(|p| !p.name.contains(needle)).select(id_name).ready()

## A text with `%` and `_` in it: they match only themselves.
keep_marked : Person, Str -> Bool
keep_marked = |p, needle| "${p.name}%_".contains(needle)

q_contains_marked = |needle| Sql.from(people({})).filter(|p| keep_marked(p, needle)).select(id_name).ready()

## The needle is a column, an absent one read as the empty text.
keep_contains_nick : Person -> Bool
keep_contains_nick = |p| p.name.contains(p.?nick ?? "")

q_contains_nick = |{}| Sql.from(people({})).filter(keep_contains_nick).select(id_name).ready()

## In the output, and on a nullable value through `map_ok`: absent stays absent.
contains_out : Person, Str -> { id : I64, found : Bool, nick_found : Try(Bool, [Null]) }
contains_out = |p, needle| { id: p.id, found: p.name.contains(needle), nick_found: Sql.null(p.?nick).map_ok(|n| n.contains("a")) }

q_contains_out = |needle| Sql.from(people({})).select(|p| contains_out(p, needle)).ready()

cased_out : Person -> { id : I64, up : Str, low : Str }
cased_out = |p| { id: p.id, up: p.name.with_ascii_uppercased(), low: "ÉA${p.name}".with_ascii_lowercased() }

q_cased = |{}| Sql.from(people({})).select(cased_out).ready()

## One case mapping inside another: on SQLite it is 52 nested `replace`
## calls, which SQLite 3.37.2 refuses ("parser stack overflow"; 3.46.1 grows
## its parser stack). So no SQLite target here (03 R280).
cased_twice : Person -> { id : I64, low : Str }
cased_twice = |p| { id: p.id, low: "ÉA${p.name.with_ascii_uppercased()}".with_ascii_lowercased() }

q_cased_twice = |{}| Sql.from(people({})).select(cased_twice).ready()

keep_lower_eq : Person, Str -> Bool
keep_lower_eq = |p, q| p.name == q.with_ascii_lowercased()

q_lower_eq = |q| Sql.from(people({})).filter(|p| keep_lower_eq(p, q)).select(id_name).ready()

q_caseless = |q| Sql.from(people({})).filter(|p| p.name.caseless_ascii_equals(q)).select(id_name).ready()

## A case-insensitive search for ASCII letters.
keep_search : Person, Str -> Bool
keep_search = |p, q| p.name.with_ascii_lowercased().contains(q.with_ascii_lowercased())

q_search = |q| Sql.from(people({})).filter(|p| keep_search(p, q)).select(id_name).ready()

q_ilike = |pattern| Sql.from(people({})).filter_with(|s, p| Postgres.ilike(s, p.name, pattern)).select(id_name).ready()

empty_names : List({ id : I64, name : Str })
empty_names = []

q_now_past = |{}| Sql.from(dated({})).filter_with(|s, r| r.at < Sql.now(s)).select(|r| { id: r.id }).ready()

q_now_out = |{}| Sql.from(dated({})).select_with(|s, r| { id: r.id, past: r.at <= Sql.now(s) }).ready()

q_now_tz = |{}| Sql.from(zoned({})).filter_with(|s, r| r.at < Postgres.now_tz(s)).select(|r| { id: r.id }).ready()

q_negated = |t| cards({}).dynamic().filter(Sql.Clause.negated(in_team(t)))

q_all_of = |m| cards({}).dynamic().filter(Sql.Clause.all_of([at_least(m), Sql.Clause.negated(prefixed("a"))]))

q_all_of_empty = |{}| cards({}).dynamic().filter(Sql.Clause.all_of([]))

q_none_of = |ts| cards({}).dynamic().filter(Sql.Clause.negated(Sql.Clause.any_of(ts.map(in_team))))

bytes_out : Person -> { id : I64, n : U64 }
bytes_out = |p| { id: p.id, n: p.name.count_utf8_bytes() }

q_bytes = |{}| Sql.from(people({})).select(bytes_out).ready()

keep_nick_empty : Person -> Bool
keep_nick_empty = |p| (p.?nick ?? "x").is_empty()

q_is_empty = |{}| Sql.from(people({})).filter(keep_nick_empty).select(id_name).ready()

## The fixture table `wide`: the narrower integer types, `F32` and `Dec`.
Wide : { id : I64, small : I32, tiny : U8, big : U64, f : F32, d : Dec }

wide : {} -> Sql.Table(db, Wide)
wide = |{}| Sql.table("wide")

wide_rows : List(Wide)
wide_rows = [
	{ id: 1, small: -5, tiny: 200, big: 7, f: 1.5, d: 0.1 },
	{ id: 2, small: 7, tiny: 0, big: 0, f: -2.25, d: 0.2 },
	{ id: 3, small: 0, tiny: 250, big: 9000000000, f: 0.0, d: 1.25 },
]

keep_narrow : Wide, I32 -> Bool
keep_narrow = |r, n| r.small < n and r.small >= -5 and r.tiny > 100 and r.tiny <= 250 and r.big >= 7

narrow_out : Wide -> { id : I64, a : I32, b : I32, c : I32, t : U8, u : U64, v : F64 }
narrow_out = |r| { id: r.id, a: r.small + 1, b: r.small * 2 - 1, c: -r.small, t: r.tiny + 1, u: r.big * 2, v: r.small.to_f64() }

q_narrow = |n| Sql.from(wide({})).filter(|r| keep_narrow(r, n)).select(narrow_out).ready()

keep_f32 : Wide -> Bool
keep_f32 = |r| r.f > -1.0 and r.f <= 1.5 and !(r.f < 0.0)

q_f32 = |{}| Sql.from(wide({})).filter(keep_f32).select(|r| { id: r.id }).ready()

dec_out : Wide -> { id : I64, e : Dec, g : Dec, h : Dec }
dec_out = |r| { id: r.id, e: r.d + 0.1, g: r.d - 0.05, h: -r.d }

q_dec = |x| Sql.from(wide({})).filter(|r| r.d > x).select(dec_out).ready()

# ---------------------------------------------------------------------------
# Nullable values

q_opt_eq = |n| Sql.from(people({})).filter(|p| p.?team == Ok(n)).select(id_name).ready()

q_opt_ne = |n| Sql.from(people({})).filter(|p| p.?team != Ok(n)).select(id_name).ready()

keep_cap_opt : Person, Try(I64, [Null]) -> Bool
keep_cap_opt = |p, t| Sql.null(p.?team) == t

q_cap_opt = |t| Sql.from(people({})).filter(|p| keep_cap_opt(p, t)).select(id_name).ready()

keep_is_ok : Person -> Bool
keep_is_ok = |p| p.?nick.is_ok() and !(p.?team.is_err())

q_is_ok = |{}| Sql.from(people({})).filter(keep_is_ok).select(id_name).ready()

default_out : Person -> { id : I64, team : I64, nick : Try(Str, [Null]) }
default_out = |p| { id: p.id, team: p.?team ?? 0, nick: Sql.null(p.?nick) }

q_default = |{}| Sql.from(people({})).select(default_out).ready()

## A function that does not read its argument: absent stays absent.
map_ok_constant_out : Person -> { id : I64, t : Try(I64, [Null]) }
map_ok_constant_out = |p| { id: p.id, t: Sql.null(p.?team).map_ok(|_| 5) }

q_map_ok_constant = |{}| Sql.from(people({})).select(map_ok_constant_out).ready()

map_ok_out : Person -> { id : I64, t : Try(I64, [Null]) }
map_ok_out = |p| { id: p.id, t: Sql.null(p.?team).map_ok(|x| x * 10) }

q_map_ok = |{}| Sql.from(people({})).select(map_ok_out).ready()

match_out : Person -> { id : I64, label : Str }
match_out = |p| {
	label = match p.?nick {
		Ok(s) => "has ${s}"
		Err(_) => "none"
	}
	{ id: p.id, label }
}

q_match = |{}| Sql.from(people({})).select(match_out).ready()

if_out : Person -> { id : I64, size : Str }
if_out = |p| { id: p.id, size: if (p.score > 5) "big" else "small" }

q_if = |{}| Sql.from(people({})).select(if_out).ready()

keep_if_neg : Person -> Bool
keep_if_neg = |p| if (p.?team == Ok(1)) Bool.False else Bool.True

q_if_neg = |{}| Sql.from(people({})).filter(keep_if_neg).select(id_name).ready()

# ---------------------------------------------------------------------------
# Lists

q_in_slot = |xs| Sql.from(people({})).filter(|p| xs.contains(p.score)).select(id_name).ready()

q_in_names = |names| Sql.from(people({})).filter(|p| names.contains(p.name)).select(id_name).ready()

q_not_in_slot = |xs| Sql.from(people({})).filter(|p| !(xs.contains(p.score))).select(id_name).ready()

keep_in_literal : Person -> Bool
keep_in_literal = |p| [1, 2].contains(p.?team ?? 0) and !([2, 7].contains(p.score))

q_in_literal = |{}| Sql.from(people({})).filter(keep_in_literal).select(id_name).ready()

# ---------------------------------------------------------------------------
# Ordering

by_desc : I64, I64 -> [Before, Same, After]
by_desc = |a, b| if (a > b) Before else if (a < b) After else Same

by_desc_then : U64, U64, I64, I64 -> [Before, Same, After]
by_desc_then = |a, b, x, y| if (a > b) Before else if (a < b) After else if (x < y) Before else if (x > y) After else Same

q_limit = |n| Sql.from(people({})).order_by(|p| p.score, Desc).order_by(|p| p.id, Asc).offset(1).limit(n).select(id_name).ready()

## Absent first when ascending, then by id: `team` is `?:`.
team_asc_then_id : Person, Person -> [Before, Same, After]
team_asc_then_id = |a, b| match (a.?team, b.?team) {
	(Err(_), Ok(_)) => Before
	(Ok(_), Err(_)) => After
	(Ok(x), Ok(y)) if x != y => if (x < y) Before else After
	_ => if (a.id < b.id) Before else if (a.id > b.id) After else Same
}

## Absent last when descending, then by id.
team_desc_then_id : Person, Person -> [Before, Same, After]
team_desc_then_id = |a, b| match (a.?team, b.?team) {
	(Err(_), Ok(_)) => After
	(Ok(_), Err(_)) => Before
	(Ok(x), Ok(y)) if x != y => if (x > y) Before else After
	_ => if (a.id < b.id) Before else if (a.id > b.id) After else Same
}

q_nulls_asc = |{}| Sql.from(people({})).order_by(|p| p.?team, Asc).order_by(|p| p.id, Asc).select(id_name).ready()

q_nulls_desc = |{}| Sql.from(people({})).order_by(|p| p.?team, Desc).order_by(|p| p.id, Asc).select(id_name).ready()

q_offset_only = |n| Sql.from(people({})).order_by(|p| p.id, Asc).offset(n).select(id_name).ready()

## By `team` (`?:`) in `direction`, its absent values at `nulls`, then by id.
team_then_id : Person, Person, [Asc, Desc], [First, Last] -> [Before, Same, After]
team_then_id = |a, b, direction, nulls| {
	absent_first = match nulls {
		First => Before
		Last => After
	}
	absent_second = match nulls {
		First => After
		Last => Before
	}
	match (a.?team, b.?team) {
		(Err(_), Ok(_)) => absent_first
		(Ok(_), Err(_)) => absent_second
		(Ok(x), Ok(y)) if x != y =>
			match direction {
				Asc => if (x < y) Before else After
				Desc => if (x > y) Before else After
			}
		_ => if (a.id < b.id) Before else if (a.id > b.id) After else Same
	}
}

q_nulls_last_asc = |{}| Sql.from(people({})).order_by_nulls(|p| p.?team, Asc, NullsLast).order_by(|p| p.id, Asc).select(id_name).ready()

q_nulls_first_desc = |{}| Sql.from(people({})).order_by_nulls(|p| p.?team, Desc, NullsFirst).order_by(|p| p.id, Asc).select(id_name).ready()

## A record key: each column is placed by itself (`team` may be absent, `id` not).
q_nulls_record = |{}| Sql.from(people({})).order_by_nulls(|p| { a: p.?team, b: p.id }, Asc, NullsLast).select(id_name).ready()

team_id : Person -> { id : I64, team : Try(I64, [Null]) }
team_id = |p| { id: p.id, team: Sql.null(p.?team) }

q_nulls_selected = |{}| Sql.from(people({})).select(team_id).order_by_nulls(|r| r.team, Asc, NullsLast).order_by(|r| r.id, Asc).ready()

## A set operation ordered by a nullable output column, absent values first
## although descending, then by id.
q_nulls_compound = |{}| Sql.from(people({})).select(team_id).union_all(Sql.from(teams({})).select(|t| { id: t.id + 100, team: Sql.null(t.?lead) })).order_by_nulls(|r| r.team, Desc, NullsFirst).order_by(|r| r.id, Asc).ready()

compound_nulls_rows : List({ id : I64, team : Try(I64, [Null]) })
compound_nulls_rows = {
	all = people_rows.map(team_id).concat(team_rows.map(|t| { id: t.id + 100, team: Sql.null(t.?lead) }))
	all.sort_with(
		|a, b| match (a.team, b.team) {
			(Err(_), Ok(_)) => Before
			(Ok(_), Err(_)) => After
			(Ok(x), Ok(y)) if x != y => if (x > y) Before else After
			_ => if (a.id < b.id) Before else if (a.id > b.id) After else Same
		},
	)
}

## Window ORDER BY on a nullable key: the default placement and both explicit ones.
q_nulls_window = |{}| Sql.from(people({})).select_w(
	|w, _s, p| {
		first = Sql.over(w).order_asc(p.?team).order_asc(p.id)
		last = Sql.over(w).order_asc_nulls(p.?team, NullsLast).order_asc(p.id)
		desc_first = Sql.over(w).order_desc_nulls(p.?team, NullsFirst).order_asc(p.id)
		{ id: p.id, first: Sql.row_number(w, first), last: Sql.row_number(w, last), desc_first: Sql.row_number(w, desc_first) }
	},
).ready()

nulls_window_rows : List({ id : I64, first : I64, last : I64, desc_first : I64 })
nulls_window_rows = {
	pos = |p, cmp| people_rows.sort_with(cmp).find_first_index(|q| q.id == p.id).map_ok(|i| i.to_i64_wrap() + 1) ?? 0
	people_rows.map(
		|p| {
			id: p.id,
			first: pos(p, |a, b| team_then_id(a, b, Asc, First)),
			last: pos(p, |a, b| team_then_id(a, b, Asc, Last)),
			desc_first: pos(p, |a, b| team_then_id(a, b, Desc, First)),
		},
	)
}

q_distinct = |{}| Sql.from(people({})).select(|p| { name: p.name }).distinct().ready()

distinct_names : List({ name : Str })
distinct_names = dedup(people_rows.map(|p| { name: p.name }))

## `DISTINCT ON` (03 R191): each team's best score, ties by id. The `ORDER BY`
## starts with the team, absent teams first ascending (03 R3).
q_distinct_on_best = |{}| Sql.from(people({})).select(card).distinct_on(|c| c.team, Asc).order_by(|c| c.score, Desc).order_by(|c| c.id, Asc).ready()

## The first card of each team in `cmp`'s order: what `DISTINCT ON (team)` keeps.
first_per_team : (Card, Card -> [Before, Same, After]) -> List(Card)
first_per_team = |cmp| card_rows.sort_with(cmp).fold([], |kept, c| if (kept.any(|k| k.team == c.team)) kept else kept.append(c))

## By team in `direction` (absent first ascending, last descending), then `rest`.
team_then : Card, Card, [Asc, Desc], [Before, Same, After] -> [Before, Same, After]
team_then = |a, b, direction, rest| match (a.team, b.team) {
	(Err(_), Ok(_)) => if (direction == Asc) Before else After
	(Ok(_), Err(_)) => if (direction == Asc) After else Before
	(Ok(x), Ok(y)) if x != y => if (direction == Asc) cmp_i64(x, y) else cmp_i64(y, x)
	_ => rest
}

distinct_on_best_rows : List(Card)
distinct_on_best_rows = first_per_team(
	|a, b| team_then(
		a,
		b,
		Asc,
		match cmp_i64(b.score, a.score) {
			Same => cmp_i64(a.id, b.id)
			other => other
		},
	),
)

## An `order_by` before `distinct_on`: the key still goes first. Each team's
## lowest id, teams descending (absent last), the first `n`.
q_distinct_on_after_order = |n| Sql.from(people({})).select(card).order_by(|c| c.id, Asc).distinct_on(|c| c.team, Desc).limit(n).ready()

distinct_on_lowest_id : [Asc, Desc] -> List(Card)
distinct_on_lowest_id = |direction| first_per_team(|a, b| team_then(a, b, direction, cmp_i64(a.id, b.id)))

distinct_on_after_order_rows : U64 -> List(Card)
distinct_on_after_order_rows = |n| distinct_on_lowest_id(Desc).take_first(n)

## A page and its total: the total counts the keys (the count drops the `ORDER BY`).
q_distinct_on_paged = |{}| Sql.from(people({})).select(card).distinct_on(|c| c.team, Asc).order_by(|c| c.id, Asc).limit(2).ready_paged()

dedup : List(a) -> List(a) where [a.is_eq : a, a -> Bool]
dedup = |xs| xs.fold([], |seen, x| if (seen.contains(x)) seen else seen.append(x))

# ---------------------------------------------------------------------------
# Joins

on_team : Person, Team -> Bool
on_team = |p, t| p.?team == Ok(t.id)

q_inner = |{}| Sql.from(people({})).join(teams({}), on_team).select(|(p, t)| { name: p.name, title: t.title }).ready()

inner_rows : List({ name : Str, title : Str })
inner_rows = people_rows.join_map(|p| team_rows.keep_if(|t| on_team(p, t)).map(|t| { name: p.name, title: t.title }))

## The rows of a left join as plain Roc: each person with each matching team,
## or with `Err(Null)` when none matches.
left_pairs : List((Person, Try(Team, [Null])))
left_pairs = people_rows.join_map(
	|p| match team_rows.keep_if(|t| on_team(p, t)) {
		[] => [(p, Err(Null))]
		ts => ts.map(|t| (p, Ok(t)))
	},
)

left_out : (Person, Try(Team, [Null])) -> { id : I64, title : Try(Str, [Null]) }
left_out = |(p, t)| { id: p.id, title: t.map_ok(|x| x.title) }

q_left = |{}| Sql.from(people({})).left_join(teams({}), on_team).select(left_out).ready()

left_rows : List({ id : I64, title : Try(Str, [Null]) })
left_rows = left_pairs.map(left_out)

keep_absent : (Person, Try(Team, [Null])) -> Bool
keep_absent = |(_, t)| t.is_err()

q_left_absent = |{}| Sql.from(people({})).left_join(teams({}), on_team).filter(keep_absent).select(left_out).ready()

left_absent_rows : List({ id : I64, title : Try(Str, [Null]) })
left_absent_rows = left_pairs.keep_if(keep_absent).map(left_out)

right_out : (Try(Person, [Null]), Team) -> { name : Try(Str, [Null]), title : Str }
right_out = |(p, t)| { name: p.map_ok(|x| x.name), title: t.title }

q_right = |{}| Sql.from(people({})).right_join(teams({}), on_team).select(right_out).ready()

q_right_as_left = |{}| Sql.from(teams({})).left_join(people({}), |t, p| p.?team == Ok(t.id)).select(|(t, p)| { name: p.map_ok(|x| x.name), title: t.title }).ready()

right_rows : List({ name : Try(Str, [Null]), title : Str })
right_rows = team_rows.join_map(
	|t| match people_rows.keep_if(|p| on_team(p, t)) {
		[] => [right_out((Err(Null), t))]
		ps => ps.map(|p| right_out((Ok(p), t)))
	},
)

full_out : (Try(Person, [Null]), Try(Team, [Null])) -> { id : Try(I64, [Null]), tid : Try(I64, [Null]) }
full_out = |(p, t)| { id: p.map_ok(|x| x.id), tid: t.map_ok(|x| x.id) }

q_full = |{}| Sql.from(people({})).full_join(teams({}), on_team).select(full_out).ready()

full_rows : List({ id : Try(I64, [Null]), tid : Try(I64, [Null]) })
full_rows = {
	matched = left_pairs.map(|(p, t)| full_out((Ok(p), t)))
	lonely = team_rows.keep_if(|t| !(people_rows.any(|p| on_team(p, t)))).map(|t| full_out((Err(Null), Ok(t))))
	matched.concat(lonely)
}

keep_cross : (Person, Team) -> Bool
keep_cross = |(p, t)| p.id < 3 and t.id < 3

q_cross = |{}| Sql.from(people({})).cross_join(teams({})).filter(keep_cross).select(|(p, t)| { a: p.id, b: t.id }).ready()

cross_rows : List({ a : I64, b : I64 })
cross_rows = people_rows.join_map(|p| team_rows.map(|t| (p, t))).keep_if(keep_cross).map(|(p, t)| { a: p.id, b: t.id })

on_next : Person, Person -> Bool
on_next = |a, b| b.id == a.id + 1

q_self = |{}| Sql.from(people({})).join(people({}), on_next).select(|(a, b)| { a: a.name, b: b.name }).ready()

self_rows : List({ a : Str, b : Str })
self_rows = people_rows.join_map(|a| people_rows.keep_if(|b| on_next(a, b)).map(|b| { a: a.name, b: b.name }))

on_lead : (Person, Team), Person -> Bool
on_lead = |(_, t), l| t.?lead == Ok(l.id)

q_three = |{}| Sql.from(people({})).join(teams({}), on_team).join(people({}), on_lead).select(|((p, _), l)| { name: p.name, lead: l.name }).ready()

three_rows : List({ name : Str, lead : Str })
three_rows = people_rows.join_map(|p| team_rows.keep_if(|t| on_team(p, t)).map(|t| (p, t))).join_map(|pt| people_rows.keep_if(|l| on_lead(pt, l)).map(|l| { name: pt.0.name, lead: l.name }))

# ---------------------------------------------------------------------------
# Aggregates

## Groups as plain Roc: each distinct key with its rows, in first-seen order.
groups_of : List(a), (a -> k) -> List((k, List(a))) where [k.is_eq : k, k -> Bool]
groups_of = |rows, key| {
	keys = dedup(rows.map(key))
	keys.map(|k| (k, rows.keep_if(|r| key(r) == k)))
}

group_out : Try(I64, [MissingField]), List(Person) -> { team : Try(I64, [Null]), n : U64, total : I64, best : Try(I64, [Null]), worst : Try(I64, [Null]), avg : Try(F64, [Null]), names : U64, pos : U64, high : Bool }
group_out = |k, rows| {
	team: Sql.null(k),
	n: rows.len(),
	total: rows.map(|r| r.score).sum(),
	best: Sql.max_of(rows.map(|r| r.score)),
	worst: Sql.min_of(rows.map(|r| r.score)),
	avg: Sql.avg_of(rows.map(|r| r.score)),
	names: Sql.count_distinct(rows.map(|r| r.name)),
	pos: rows.keep_if(|r| r.score > 2).len(),
	high: rows.any(|r| r.score > 5),
}

q_group = |{}| Sql.from(people({})).group_by(|p| p.?team).aggregate(group_out).ready()

having_out : I64, List(Person) -> { team : I64, n : U64 }
having_out = |k, rows| { team: k, n: rows.len() }

q_having = |m| Sql.from(people({})).group_by(team0).aggregate(having_out).filter(|r| r.n > m).ready()

totals_out : List(Person) -> { n : U64, total : I64, fsum : F64, top : Try(F64, [Null]) }
totals_out = |rows| { n: rows.len(), total: rows.map(|r| r.score).sum(), fsum: rows.map(|r| r.ratio).sum(), top: Sql.max_of(rows.map(|r| r.ratio)) }

q_totals = |{}| Sql.from(people({})).totals(totals_out).ready()

q_totals_empty = |m| Sql.from(people({})).filter(|p| p.id > m).totals(totals_out).ready()

filtered_sum_out : I64, List(Person), I64 -> { team : I64, s : I64 }
filtered_sum_out = |k, rows, m| { team: k, s: rows.keep_if(|r| r.score > m).map(|r| r.score).sum() }

q_filtered_sum = |m| Sql.from(people({})).group_by(team0).aggregate(|k, rows| filtered_sum_out(k, rows, m)).ready()

q_agg_order = |{}| Sql.from(people({})).group_by(team0).aggregate(having_out).order_by(|r| r.n, Desc).order_by(|r| r.team, Asc).ready()

record_key : Person -> { t : I64, big : Bool }
record_key = |p| { t: team0(p), big: p.score > 2 }

record_key_out : { t : I64, big : Bool }, List(Person) -> { t : I64, big : Bool, n : U64 }
record_key_out = |k, rows| { t: k.t, big: k.big, n: rows.len() }

q_record_key = |{}| Sql.from(people({})).group_by(record_key).aggregate(record_key_out).ready()

# ---------------------------------------------------------------------------
# Windows

q_window = |{}| Sql.from(people({})).select_w(
	|w, _s, p| {
		o = Sql.over(w).partition(p.?team ?? 0).order_desc(p.score).order_asc(p.id)
		{ id: p.id, rank: Sql.rank(w, o), dense: Sql.dense_rank(w, o), row: Sql.row_number(w, o), prev: Sql.lag(w, o, p.score), next: Sql.lead(w, o, p.score), n: Sql.count_over(w, Sql.over(w).partition(p.?team ?? 0)) }
	},
).ready()

## The window values of `q_window` as plain Roc: each partition sorted by
## score (descending) then id.
window_rows : List({ id : I64, rank : I64, dense : I64, row : I64, prev : Try(I64, [Null]), next : Try(I64, [Null]), n : I64 })
window_rows = people_rows.map(
	|p| {
		part = people_rows.keep_if(|q| team0(q) == team0(p)).sort_with(|a, b| if (a.score != b.score) by_desc(a.score, b.score) else if (a.id < b.id) Before else After)
		pos = part.find_first_index(|q| q.id == p.id) ?? 0
		better = part.keep_if(|q| q.score > p.score)
		{
			id: p.id,
			rank: better.len().to_i64_wrap() + 1,
			dense: dedup(better.map(|q| q.score)).len().to_i64_wrap() + 1,
			row: pos.to_i64_wrap() + 1,
			prev: if (pos == 0) Err(Null) else part.get(pos - 1).map_ok(|q| q.score).map_err(|_| Null),
			next: part.get(pos + 1).map_ok(|q| q.score).map_err(|_| Null),
			n: part.len().to_i64_wrap(),
		}
	},
)

## A window function and a subquery in one projection: `select_w` gives its
## lambda the scope next to `Win` (03 R7).
q_window_sub = |{}| Sql.from(teams({})).select_w(
	|w, s, t| { id: t.id, row: Sql.row_number(w, Sql.over(w).order_desc(t.id)), n: people({}).rows(s).keep_if(|p| p.?team == Ok(t.id)).len() },
).ready()

window_sub_rows : List({ id : I64, row : I64, n : U64 })
window_sub_rows = team_rows.map(
	|t| {
		row = team_rows.keep_if(|u| u.id >= t.id).len().to_i64_wrap()
		{ id: t.id, row, n: people_rows.keep_if(|p| p.?team == Ok(t.id)).len() }
	},
)

q_frames = |{}| Sql.from(people({})).select_w(
	|w, _s, p| {
		by_id = Sql.over(w).order_asc(p.id)
		{
			id: p.id,
			run: Sql.sum_over(w, by_id.rows_between(UnboundedPreceding, Current), p.score),
			pair: Sql.sum_over(w, by_id.rows_between(Preceding(1), Current), p.score),
			gap: Sql.sum_over(w, by_id.rows_between(Preceding(2), Preceding(1)), p.score),
			around: Sql.count_over(w, by_id.rows_between(Preceding(1), Following(1))),
			ties: Sql.count_over(w, Sql.over(w).order_asc(p.name).groups_between(Current, Current).exclude_ties()),
			peers: Sql.count_over(w, Sql.over(w).order_asc(p.name).range_between(Current, Current)),
		}
	},
).ready()

## `q_frames` with `ROWS` in place of `GROUPS`: a frame of the current row
## alone counts 1, as the group of the current row without its ties.
q_frames_rows = |{}| Sql.from(people({})).select_w(
	|w, _s, p| {
		by_id = Sql.over(w).order_asc(p.id)
		{
			id: p.id,
			run: Sql.sum_over(w, by_id.rows_between(UnboundedPreceding, Current), p.score),
			pair: Sql.sum_over(w, by_id.rows_between(Preceding(1), Current), p.score),
			gap: Sql.sum_over(w, by_id.rows_between(Preceding(2), Preceding(1)), p.score),
			around: Sql.count_over(w, by_id.rows_between(Preceding(1), Following(1))),
			ties: Sql.count_over(w, Sql.over(w).order_asc(p.name).rows_between(Current, Current)),
			peers: Sql.count_over(w, Sql.over(w).order_asc(p.name).range_between(Current, Current)),
		}
	},
).ready()

## The frame values of `q_frames` as plain Roc, over the rows sorted by id.
frame_rows : List({ id : I64, run : I64, pair : I64, gap : I64, around : I64, ties : I64, peers : I64 })
frame_rows = people_rows.map_with_index(
	|p, i| {
		at = |k| people_rows.get(k).map_ok(|q| q.score) ?? 0
		same_name = people_rows.keep_if(|q| q.name == p.name).len().to_i64_wrap()
		{
			id: p.id,
			run: people_rows.take_first(i + 1).map(|q| q.score).sum(),
			pair: at(i) + (if (i >= 1) at(i - 1) else 0),
			gap: (if (i >= 1) at(i - 1) else 0) + (if (i >= 2) at(i - 2) else 0),
			around: (if (i >= 1) 1 else 0) + 1 + (if (i + 1 < people_rows.len()) 1 else 0),
			ties: 1,
			peers: same_name,
		}
	},
)

# ---------------------------------------------------------------------------
# Subqueries

## A table read with `rows(s)` is tied to the outer query by the scope `s`, so
## the generic handles `people({})` and `teams({})` serve here too, with no
## annotation (03 R6; 09 F-2.9, F-2.19).
q_exists = |min| Sql.from(teams({})).filter_with(|s, t| people({}).rows(s).any(|p| p.?team == Ok(t.id) and p.score > min)).select(title_out).ready()

q_not_exists = |{}| Sql.from(teams({})).filter_with(|s, t| people({}).rows(s).keep_if(|p| p.?team == Ok(t.id)).is_empty()).select(title_out).ready()

q_scalars = |{}| Sql.from(teams({})).select_with(
	|s, t| {
		mine = people({}).rows(s).keep_if(|p| p.?team == Ok(t.id))
		{ title: t.title, n: mine.len(), total: mine.map(|p| p.score).sum(), top: Sql.max_of(mine.map(|p| p.score)) }
	},
).ready()

scalars_out : Team -> { title : Str, n : U64, total : I64, top : Try(I64, [Null]) }
scalars_out = |t| {
	mine = people_rows.keep_if(|p| p.?team == Ok(t.id))
	{ title: t.title, n: mine.len(), total: mine.map(|p| p.score).sum(), top: Sql.max_of(mine.map(|p| p.score)) }
}

q_contains_query = |{}| Sql.from(teams({})).filter_with(|s, t| people({}).rows(s).map(team0).contains(t.id)).select(title_out).ready()

q_contains_nullable = |{}| Sql.from(people({})).filter_with(|s, p| teams({}).rows(s).map(|t| Sql.null(t.?lead)).contains(Sql.null(p.?team))).select(id_name).ready()

q_where_in = |min| Sql.from(people({})).where_in(team0, Sql.from(teams({})).filter(|t| t.id > min).select(|t| t.id)).select(id_name).ready()

q_where_in_nullable = |{}| Sql.from(people({})).where_in(|p| Sql.null(p.?team), Sql.from(teams({})).select(|t| Sql.null(t.?lead))).select(id_name).ready()

q_nested = |{}| Sql.from(teams({})).filter_with(|s, t| people({}).rows(s).any(|p| p.?team == Ok(t.id) and people({}).rows(s).any(|q| q.score > p.score + 5))).select(title_out).ready()

## A nested chain whose own filter has a correlated subquery: its aliases are
## renumbered when it is nested (05 §5.6).
q_renumbered = |min| Sql.from(people({})).where_in(team0, Sql.from(teams({})).filter_with(|s, t| people({}).rows(s).any(|q| q.?team == Ok(t.id) and q.score > min)).select(|t| t.id)).select(id_name).ready()

renumbered_rows : I64 -> List({ id : I64, name : Str })
renumbered_rows = |min| {
	keep = team_rows.keep_if(|t| people_rows.any(|q| q.?team == Ok(t.id) and q.score > min)).map(|t| t.id)
	people_rows.keep_if(|p| keep.contains(team0(p))).map(id_name)
}

q_derived = |m| Sql.from_query(Sql.from(people({})).select(|p| { name: p.name, score: p.score })).filter(|r| r.score > m).select(|r| { name: r.name }).ready()

# ---------------------------------------------------------------------------
# CTEs

TeamTotal : { team : I64, total : I64 }

team_totals : {} -> Sql.Table(db, TeamTotal)
team_totals = |{}| Sql.table("team_totals")

total_of : I64, List(Person) -> TeamTotal
total_of = |k, rows| { team: k, total: rows.map(|r| r.score).sum() }

q_cte = |min| Sql.with_cte(team_totals({}), Sql.from(people({})).group_by(team0).aggregate(total_of)).then_from(team_totals({})).join(teams({}), |b, t| t.id == b.team).filter(|(b, _)| b.total > min).select(|(b, t)| { title: t.title, total: b.total }).ready()

cte_rows : I64 -> List({ title : Str, total : I64 })
cte_rows = |min| groups_of(people_rows, team0).map(|(k, rows)| total_of(k, rows)).join_map(|b| team_rows.keep_if(|t| t.id == b.team).map(|t| (b, t))).keep_if(|(b, _)| b.total > min).map(|(b, t)| { title: t.title, total: b.total })

Named : { id : I64, label : Str }

named : {} -> Sql.Table(db, Named)
named = |{}| Sql.table("named")

q_two_ctes = |{}| Sql.with_cte(team_totals({}), Sql.from(people({})).group_by(team0).aggregate(total_of)).and_cte(named({}), Sql.from(teams({})).select(|t| { id: t.id, label: t.title })).then_from(named({})).join(team_totals({}), |n, b| b.team == n.id).select(|(n, b)| { label: n.label, total: b.total }).ready()

two_cte_rows : List({ label : Str, total : I64 })
two_cte_rows = team_rows.join_map(|t| groups_of(people_rows, team0).map(|(k, rows)| total_of(k, rows)).keep_if(|b| b.team == t.id).map(|b| { label: t.title, total: b.total }))

Num : { n : I64 }

nums : {} -> Sql.Table(db, Num)
nums = |{}| Sql.table("nums")

q_recursive = |top| Sql.with_recursive(nums({}), Sql.from(teams({})).filter(|t| t.id == 1).select(|t| { n: t.id }), Sql.from(nums({})).filter(|r| r.n < top).select(|r| { n: r.n + 1 })).then_from(nums({})).ready()

# ---------------------------------------------------------------------------
# Set operations

q_union_all = |{}| Sql.from(people({})).filter(|p| p.score > 5).select(|p| { label: p.name }).union_all(Sql.from(teams({})).select(|t| { label: t.title })).ready()

high_names : List({ label : Str })
high_names = people_rows.keep_if(|p| p.score > 5).map(|p| { label: p.name })

q_union = |{}| Sql.from(people({})).select(|p| { label: p.name }).union(Sql.from(people({})).select(|p| { label: p.name })).ready()

q_intersect = |{}| Sql.from(people({})).filter(|p| p.score > 2).select(|p| { label: p.name }).intersect(Sql.from(people({})).filter(|p| p.score < 5).select(|p| { label: p.name })).ready()

q_except = |{}| Sql.from(people({})).select(|p| { label: p.name }).except(Sql.from(people({})).filter(|p| p.score > 2).select(|p| { label: p.name })).ready()

## (A UNION B) INTERSECT C: the renderer wraps the nested set operation.
q_nested_compound = |{}| Sql.from(people({})).filter(|p| p.score < 3).select(|p| { label: p.name }).union(Sql.from(teams({})).select(|t| { label: t.title })).intersect(Sql.from(people({})).filter(|p| p.id < 5).select(|p| { label: p.name })).ready()

nested_compound_rows : List({ label : Str })
nested_compound_rows = {
	ab = dedup(people_rows.keep_if(|p| p.score < 3).map(|p| { label: p.name }).concat(team_rows.map(|t| { label: t.title })))
	ab.keep_if(|r| people_rows.any(|p| p.id < 5 and p.name == r.label))
}

q_compound_order = |{}| Sql.from(people({})).select(|p| { label: p.name, n: p.score }).union_all(Sql.from(teams({})).select(|t| { label: t.title, n: t.id })).order_by(|r| r.n, Desc).limit(4).ready()

compound_order_rows : List({ label : Str, n : I64 })
compound_order_rows = people_rows.map(|p| { label: p.name, n: p.score }).concat(team_rows.map(|t| { label: t.title, n: t.id })).sort_with(|a, b| by_desc(a.n, b.n)).take_first(4)

## An arm with its own ORDER BY and LIMIT: wrapped in a derived table (05 §5.5).
q_arm_limit = |{}| Sql.from(people({})).select(|p| { label: p.name, n: p.score }).order_by(|r| r.n, Desc).limit(2).union(Sql.from(teams({})).select(|t| { label: t.title, n: t.id })).ready()

arm_limit_rows : List({ label : Str, n : I64 })
arm_limit_rows = dedup(people_rows.map(|p| { label: p.name, n: p.score }).sort_with(|a, b| by_desc(a.n, b.n)).take_first(2).concat(team_rows.map(|t| { label: t.title, n: t.id })))

# ---------------------------------------------------------------------------
# Polarity (05 §5.4): the Roc functions of g6, as filters and outputs on `t`.

nulls_table : {} -> Sql.Table(db, Polarity.Row)
nulls_table = |{}| Sql.table("t")

on_nulls : Str, List(Case.R), (Polarity.Row -> Bool) -> Case.Tr
on_nulls = |name, renders, keep| { name: "tr_${name}", rule: "polarity", fixture: "nulls", renders, want: Polarity.rows.keep_if(keep).map(|r| json({ id: r.id })), ordered: Bool.False, all_steps: Bool.False }

valued : Str, List(Case.R), (Polarity.Row -> Bool) -> Case.Tr
valued = |name, renders, value| { name: "tr_${name}", rule: "polarity", fixture: "nulls", renders, want: Polarity.rows.map(|r| json({ id: r.id, v: value(r) })), ordered: Bool.False, all_steps: Bool.False }

ids = |r| { id: r.id }

p_c01 = |r| r.a == Ok(r.c)

p_c02 = |r| !(r.a == Ok(r.c))

p_c03 = |r| r.a != Ok(r.c)

p_c04 = |r| r.a == r.b

p_c05 = |r| !(r.a == r.b)

p_c06 = |r| r.a != r.b

p_c07 = |r| !(!(r.a == Ok(r.c)))

p_c08 = |r| r.a == Ok(r.c) or !(r.b == Ok(r.c))

p_c09 = |r| !(r.a == Ok(r.c) and r.b == Ok(r.c))

p_c10 = |r| !(r.a == Ok(r.c) or r.c == 2)

p_c11 = |r| if (r.a == Ok(r.c)) Bool.False else Bool.True

p_c12 = |r| r.a == Ok(1)

p_c13 = |r| !(r.a == Ok(1))

p_c14 = |r| r.a == Ok(r.c) and r.b != Ok(r.c)

p_cap_eq = |r, n| r.a == Ok(n)

p_cap_ne = |r, n| r.a != Ok(n)

p_cap_opt_eq = |r, m| r.a == m

p_cap_opt_ne = |r, m| r.a != m

p_v1 = |r| r.a == Ok(r.c)

p_v2 = |r| r.a == r.b

p_v3 = |r| !(r.a == Ok(r.c))

p_k1 = |r| if (r.a == Ok(r.c)) r.b == Ok(r.c) else Bool.True

p_k2 = |r| !(if (r.a == Ok(r.c)) r.b == Ok(r.c) else Bool.False)

p_k3 = |r| if (r.a == r.b) Bool.False else r.b == Ok(r.c)

pc01 = |{}| Sql.from(nulls_table({})).filter(p_c01).select(ids).ready()

pc02 = |{}| Sql.from(nulls_table({})).filter(p_c02).select(ids).ready()

pc03 = |{}| Sql.from(nulls_table({})).filter(p_c03).select(ids).ready()

pc04 = |{}| Sql.from(nulls_table({})).filter(p_c04).select(ids).ready()

pc05 = |{}| Sql.from(nulls_table({})).filter(p_c05).select(ids).ready()

pc06 = |{}| Sql.from(nulls_table({})).filter(p_c06).select(ids).ready()

pc07 = |{}| Sql.from(nulls_table({})).filter(p_c07).select(ids).ready()

pc08 = |{}| Sql.from(nulls_table({})).filter(p_c08).select(ids).ready()

pc09 = |{}| Sql.from(nulls_table({})).filter(p_c09).select(ids).ready()

pc10 = |{}| Sql.from(nulls_table({})).filter(p_c10).select(ids).ready()

pc11 = |{}| Sql.from(nulls_table({})).filter(p_c11).select(ids).ready()

pc12 = |{}| Sql.from(nulls_table({})).filter(p_c12).select(ids).ready()

pc13 = |{}| Sql.from(nulls_table({})).filter(p_c13).select(ids).ready()

pc14 = |{}| Sql.from(nulls_table({})).filter(p_c14).select(ids).ready()

pcap_eq = |n| Sql.from(nulls_table({})).filter(|r| p_cap_eq(r, n)).select(ids).ready()

pcap_ne = |n| Sql.from(nulls_table({})).filter(|r| p_cap_ne(r, n)).select(ids).ready()

pcap_opt_eq = |m| Sql.from(nulls_table({})).filter(|r| p_cap_opt_eq(r, m)).select(ids).ready()

pcap_opt_ne = |m| Sql.from(nulls_table({})).filter(|r| p_cap_opt_ne(r, m)).select(ids).ready()

pv1 = |{}| Sql.from(nulls_table({})).select(|r| { id: r.id, v: p_v1(r) }).ready()

pv2 = |{}| Sql.from(nulls_table({})).select(|r| { id: r.id, v: p_v2(r) }).ready()

pv3 = |{}| Sql.from(nulls_table({})).select(|r| { id: r.id, v: p_v3(r) }).ready()

pk1 = |{}| Sql.from(nulls_table({})).filter(p_k1).select(ids).ready()

pk2 = |{}| Sql.from(nulls_table({})).filter(p_k2).select(ids).ready()

pk3 = |{}| Sql.from(nulls_table({})).select(|r| { id: r.id, v: p_k3(r) }).ready()

# ---------------------------------------------------------------------------
# Refactor tests (05 §13): spellings of the same Roc meaning give the same SQL
# on each dialect, inputs included.

same : Case.R, Case.R -> Bool
same = |a, b| match (a.steps, b.steps) {
	(Ok(x), Ok(y)) => x.map(|s| s.sql) == y.map(|s| s.sql) and a.inputs == b.inputs
	_ => Bool.False
}

sql_text : Case.R -> Str
sql_text = |r| match r.steps {
	Ok(xs) => Str.join_with(xs.map(|s| s.sql), "; ")
	Err(Db(e)) => "ERROR ${Str.inspect(e)}"
}

# `a > b` and `b < a`.
r_gt = |n| Sql.from(people({})).filter(|p| p.score > n).select(id_name).ready()

r_lt = |n| Sql.from(people({})).filter(|p| n < p.score).select(id_name).ready()
expect same(pg(r_gt(3)), pg(r_lt(3))) and same(lite(r_gt(3)), lite(r_lt(3)))

# A named function and the same lambda inline.
r_inline = |n| Sql.from(people({})).filter(|p| p.score > n and p.score <= 10 and p.ratio >= 0.5 and p.ratio < 3.0).select(|p| { id: p.id, name: p.name }).ready()
expect same(pg(q_cmp(1)), pg(r_inline(1))) and same(lite(q_cmp(1)), lite(r_inline(1)))

# `!=` and `!(==)`.
r_ne = |{}| Sql.from(people({})).filter(|p| p.name != "cy").select(id_name).ready()

r_not_eq = |{}| Sql.from(people({})).filter(|p| !(p.name == "cy")).select(id_name).ready()
expect same(pg(r_ne({})), pg(r_not_eq({}))) and same(lite(r_ne({})), lite(r_not_eq({})))

# Two filters and one filter with `and`.
r_two = |n| Sql.from(people({})).filter(|p| p.score > n).filter(|p| p.name != "cy").select(id_name).ready()

r_and = |n| Sql.from(people({})).filter(|p| p.score > n and p.name != "cy").select(id_name).ready()
expect same(pg(r_two(1)), pg(r_and(1))) and same(lite(r_two(1)), lite(r_and(1)))

# A local definition and its value written out.
r_local = |n| Sql.from(people({})).filter(
	|p| {
		s = p.score
		s > n and s < 100
	},
).select(id_name).ready()

r_plain = |n| Sql.from(people({})).filter(|p| p.score > n and p.score < 100).select(id_name).ready()
expect same(pg(r_local(1)), pg(r_plain(1))) and same(lite(r_local(1)), lite(r_plain(1)))

# `?? d` and the `match` it stands for.
r_default = |{}| Sql.from(people({})).select(|p| { id: p.id, t: p.?team ?? 0 }).ready()

r_match = |{}| Sql.from(people({})).select(
	|p| {
		t = match p.?team {
			Ok(x) => x
			Err(_) => 0
		}
		{ id: p.id, t }
	},
).ready()
expect same(pg(r_default({})), pg(r_match({}))) and same(lite(r_default({})), lite(r_match({})))

# `if c Bool.False else Bool.True` and `!c`.
r_if = |{}| Sql.from(people({})).filter(|p| if (p.score == 3) Bool.False else Bool.True).select(id_name).ready()

r_not = |{}| Sql.from(people({})).filter(|p| !(p.score == 3)).select(id_name).ready()
expect same(pg(r_if({})), pg(r_not({}))) and same(lite(r_if({})), lite(r_not({})))

# Record fields in any order give the same columns.
r_ab = |{}| Sql.from(people({})).select(|p| { a: p.id, b: p.name }).ready()

r_ba = |{}| Sql.from(people({})).select(|p| { b: p.name, a: p.id }).ready()
expect same(pg(r_ab({})), pg(r_ba({})))

# A pair pattern and `.0`/`.1` on the pair.
r_pat = |{}| Sql.from(people({})).join(teams({}), on_team).select(|(p, t)| { name: p.name, title: t.title }).ready()

r_idx = |{}| Sql.from(people({})).join(teams({}), on_team).select(|pt| { name: pt.0.name, title: pt.1.title }).ready()
expect same(pg(r_pat({})), pg(r_idx({}))) and same(lite(r_pat({})), lite(r_idx({})))

# The same filter, captured value or literal: only the input differs.
expect sql_text(pg(r_gt(3))) == "SELECT \"t1\".\"id\" AS \"id\", \"t1\".\"name\" AS \"name\" FROM \"people\" AS \"t1\" WHERE ($1::BIGINT < \"t1\".\"score\")"
expect sql_text(lite(r_gt(3))) == "SELECT \"t1\".\"id\" AS \"id\", \"t1\".\"name\" AS \"name\" FROM \"people\" AS \"t1\" WHERE (?1 < \"t1\".\"score\")"
expect pg(r_gt(3)).inputs == [Int(3)]

# Explicit default placement is the implicit one (03 R3): `Asc` with
# `NullsFirst`, `Desc` with `NullsLast`, in a static ORDER BY and a window.
r_implicit_asc = |{}| Sql.from(people({})).order_by(|p| p.?team, Asc).order_by(|p| p.id, Asc).select(id_name).ready()

r_explicit_asc = |{}| Sql.from(people({})).order_by_nulls(|p| p.?team, Asc, NullsFirst).order_by(|p| p.id, Asc).select(id_name).ready()
expect same(pg(r_implicit_asc({})), pg(r_explicit_asc({}))) and same(lite(r_implicit_asc({})), lite(r_explicit_asc({})))

r_implicit_desc = |{}| Sql.from(people({})).select(team_id).order_by(|r| r.team, Desc).ready()

r_explicit_desc = |{}| Sql.from(people({})).select(team_id).order_by_nulls(|r| r.team, Desc, NullsLast).ready()
expect same(pg(r_implicit_desc({})), pg(r_explicit_desc({}))) and same(lite(r_implicit_desc({})), lite(r_explicit_desc({})))

r_window_implicit = |{}| Sql.from(people({})).select_w(|w, _s, p| { id: p.id, a: Sql.row_number(w, Sql.over(w).order_asc(p.?team)), d: Sql.row_number(w, Sql.over(w).order_desc(p.?team)) }).ready()

r_window_explicit = |{}| Sql.from(people({})).select_w(|w, _s, p| { id: p.id, a: Sql.row_number(w, Sql.over(w).order_asc_nulls(p.?team, NullsFirst)), d: Sql.row_number(w, Sql.over(w).order_desc_nulls(p.?team, NullsLast)) }).ready()
expect same(pg(r_window_implicit({})), pg(r_window_explicit({}))) and same(lite(r_window_implicit({})), lite(r_window_explicit({})))

# A key that is never absent has nothing to place: no NULLS clause either way.
r_required_plain = |{}| Sql.from(people({})).order_by(|p| p.score, Desc).select(id_name).ready()

r_required_placed = |{}| Sql.from(people({})).order_by_nulls(|p| p.score, Desc, NullsFirst).select(id_name).ready()
expect same(pg(r_required_plain({})), pg(r_required_placed({}))) and same(lite(r_required_plain({})), lite(r_required_placed({})))

# The placement as rendered, the same on both engines.
expect sql_text(pg(q_nulls_last_asc({}))).ends_with(" ORDER BY \"t1\".\"team\" ASC NULLS LAST, \"t1\".\"id\" ASC")
expect sql_text(lite(q_nulls_first_desc({}))).ends_with(" ORDER BY \"t1\".\"team\" DESC NULLS FIRST, \"t1\".\"id\" ASC")
expect sql_text(lite(q_nulls_window({}))).contains("OVER (ORDER BY \"t1\".\"team\" ASC NULLS LAST, \"t1\".\"id\" ASC)")

# `DISTINCT ON` (03 R191): the key opens the `ORDER BY`, in its direction and
# with its absent values placed (03 R3), even after an earlier `order_by`.
expect sql_text(pg(q_distinct_on_best({}))) == "SELECT DISTINCT ON (\"t1\".\"team\") \"t1\".\"id\" AS \"id\", \"t1\".\"name\" AS \"name\", \"t1\".\"score\" AS \"score\", \"t1\".\"team\" AS \"team\" FROM \"people\" AS \"t1\" ORDER BY \"t1\".\"team\" ASC NULLS FIRST, \"t1\".\"score\" DESC, \"t1\".\"id\" ASC"
expect sql_text(duck(q_distinct_on_after_order(2))).ends_with(" ORDER BY \"t1\".\"team\" DESC NULLS LAST, \"t1\".\"id\" ASC LIMIT $1::BIGINT")

# Dynamic statements (Phase 6): the SQL of a dynamic statement is the SQL of
# the static chain with the same conditions and keys, on both dialects.
static_search = |s, m| Sql.from(cards({})).filter(|c| keep_prefix(c, s)).filter(|c| keep_min(c, m)).order_by(|c| c.team, Desc).order_by(|c| c.id, Asc).ready()

expect sql_text(pg(search({ ..no_form, prefix: Ok("a"), min: Ok(3), desc: Bool.True }).ready())) == sql_text(pg(static_search("a", 3)))
expect sql_text(lite(search({ ..no_form, prefix: Ok("a"), min: Ok(3), desc: Bool.True }).ready())) == sql_text(lite(static_search("a", 3)))

# Slots shift: each clause's values follow the values before it, in order.
expect pg(search({ ..no_form, prefix: Ok("a"), min: Ok(3), teams: [1, 3] }).ready()).params == [[Text("a"), Int(3), Int(1), Int(3)]]

# `LIMIT` and `OFFSET` are bound parameters, after the clauses' values.
expect {
	r = pg(search({ ..paging(2), min: Ok(3) }).ready())
	sql_text(r).ends_with(" LIMIT $2::BIGINT OFFSET $3::BIGINT") and r.params == [[Int(3), Int(2), Int(4)]]
}

# A page and its total: the count drops the order and the limits, and binds
# the same values.
expect {
	r = lite(search({ ..paging(1), min: Ok(3) }).ready_paged())
	match r.steps {
		Ok([_, total]) => total.sql == "SELECT count(*) AS \"total\" FROM (SELECT \"t1\".\"id\" AS \"id\", \"t1\".\"name\" AS \"name\", \"t1\".\"score\" AS \"score\", \"t1\".\"team\" AS \"team\" FROM \"people\" AS \"t1\" WHERE (?1 <= \"t1\".\"score\")) AS \"t1\""
		_ => Bool.False
	}
}

# A clause written over another query than the statement's is refused when
# the statement is finished.
titled_red = |{}| Sql.from(people({})).left_join(teams({}), |p, t| p.?team == Ok(t.id)).select(joined_out).clause(|o| o.title == Ok("red"))

expect match pg(joined_search_all({}).filter(titled_red({})).ready()).steps {
	Ok(_) => Bool.True
	_ => Bool.False
}

## The same row type as `cards`, over another query: a join.
joined_min = |m| Sql.from(people({})).left_join(teams({}), |p, t| p.?team == Ok(t.id)).select(|(p, _)| card(p)).clause(|c| keep_min(c, m))

expect match pg(cards({}).dynamic().filter(joined_min(3)).ready()).steps {
	Err(Db(Unsupported(why))) => why.contains("another query")
	_ => Bool.False
}

# A limit that the engines cannot bind (above the largest I64) is a bind error.
expect match pg(cards({}).dynamic().limit(18_446_744_073_709_551_615).ready()).steps {
	Err(Db(Bind(_))) => Bool.True
	_ => Bool.False
}

# A captured value of the package's column types in a clause binds through its
# encoder (12 F-5.9), with the column's SQL type.
dated_since = |since| dated({}).clause(|r| r.day > since)

expect {
	r = pg(dated({}).dynamic().filter(dated_since(leap)).ready())
	sql_text(r).contains("$1::DATE") and Str.inspect(r.params).contains("2024-02-29")
}
