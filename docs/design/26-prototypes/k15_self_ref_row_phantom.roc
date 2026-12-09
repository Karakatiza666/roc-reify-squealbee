# K15 (negative): with the row as the phantom (k14), a foreign key to the
# row's own table names the row inside itself: `boss : Key(Employee)` in
# `Employee`. Expected: recursive alias, as k01.

Key(row) := I64.{
	is_eq : Key(row), Key(row) -> Bool
	is_eq = |Key.(a), Key.(b)| a == b
}

Employee : { id : I64, name : Str, boss : Try(Key(Employee), [Null]) }

main! = |_| Ok({})
