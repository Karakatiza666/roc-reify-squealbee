# K08: a foreign key to the row's own table (no recursive alias with a tag
# marker), and a nullable foreign key in both of the package's forms:
# `Try(Key(..), [Null])` and `?:`. Compare with a key and with `Ok(key)`.

Key(t) := I64.{
	is_eq : _
	of : I64 -> Key(t)
	of = |n| Key.(n)
}

Employee : { id : Key([Employees]), name : Str, boss : Try(Key([Employees]), [Null]), mentor ?: Key([Employees]) }

boss : Employee
boss = { id: Key.of(1), name: "ada", boss: Err(Null) }

e : Employee
e = { id: Key.of(2), name: "bo", boss: Ok(boss.id), mentor: boss.id }

reports_to : Employee, Employee -> Bool
reports_to = |a, b| a.boss == Ok(b.id)

mentored_by : Employee, Employee -> Bool
mentored_by = |a, b| match a.?mentor {
	Ok(m) => m == b.id
	Err(_) => Bool.False
}

main! = |_| {
	echo!("${Str.inspect(reports_to(e, boss))} ${Str.inspect(mentored_by(e, boss))}\n")
	Ok({})
}
