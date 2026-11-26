## The calendar and clock arithmetic of the column types `Sql.Date`,
## `Sql.Time` and `Sql.Timestamp` (05 §8.3): the proleptic Gregorian
## calendar, days since 1970-01-01, microseconds, and their text forms.
##
## The text forms are the ones the engines write: `YYYY-MM-DD`,
## `HH:MM:SS[.ffffff]`, and a timestamp as a date and a time joined by `T`
## (SQLite, 05 §8.3: `YYYY-MM-DDTHH:MM:SS.ffffffZ`) or by a space (PostgreSQL's
## text output), with no offset or with `Z`. Years 0001 to 9999 only: BC dates
## and `infinity` are not values of these types, so they do not parse.
##
## Run-time code (08 §7). Internal: `Sql`'s column types call it.
Clock :: {}.{

	## Days since 1970-01-01 of a calendar date, or `Err` when the date does
	## not exist (month 13, February 30, year 0).
	days_of : I64, I64, I64 -> Try(I64, [InvalidDate])
	days_of = |year, month, day|
		if year < 1 or year > 9999 or month < 1 or month > 12 or day < 1 or day > month_length(year, month) {
			Err(InvalidDate)
		} else {
			# Howard Hinnant's days_from_civil.
			y = if (month <= 2) year - 1 else year
			era = (if (y >= 0) y else y - 399) // 400
			yoe = y - era * 400
			mp = (month + 9) % 12
			doy = (153 * mp + 2) // 5 + day - 1
			doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
			Ok(era * 146097 + doe - 719468)
		}

	## The calendar date of a day count.
	civil : I64 -> { year : I64, month : I64, day : I64 }
	civil = |days| {
		z = days + 719468
		era = (if (z >= 0) z else z - 146096) // 146097
		doe = z - era * 146097
		yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
		doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
		mp = (5 * doy + 2) // 153
		day = doy - (153 * mp + 2) // 5 + 1
		month = if (mp < 10) mp + 3 else mp - 9
		y = yoe + era * 400
		{ year: if (month <= 2) y + 1 else y, month, day }
	}

	## `YYYY-MM-DD`.
	date_text : I64 -> Str
	date_text = |days| {
		c = Clock.civil(days)
		"${pad(c.year, 4)}-${pad(c.month, 2)}-${pad(c.day, 2)}"
	}

	## `HH:MM:SS.ffffff`, always with six digits, so texts sort as times do.
	time_text : I64 -> Str
	time_text = |micros| {
		secs = micros // 1_000_000
		"${pad(secs // 3600, 2)}:${pad((secs // 60) % 60, 2)}:${pad(secs % 60, 2)}.${pad(micros % 1_000_000, 6)}"
	}

	## `YYYY-MM-DDTHH:MM:SS.ffffffZ`: one fixed-width form (05 §8.3).
	timestamp_text : I64 -> Str
	timestamp_text = |micros| {
		day_micros = 86_400_000_000
		days = (if (micros >= 0) micros else micros - (day_micros - 1)) // day_micros
		"${Clock.date_text(days)}T${Clock.time_text(micros - days * day_micros)}Z"
	}

	## A date from `YYYY-MM-DD`.
	parse_date : Str -> Try(I64, [InvalidDate])
	parse_date = |text| match text.to_utf8() {
		[y1, y2, y3, y4, '-', m1, m2, '-', d1, d2] => Clock.days_of(digits([y1, y2, y3, y4])?, digits([m1, m2])?, digits([d1, d2])?)
		_ => Err(InvalidDate)
	}

	## Microseconds since midnight from `HH:MM:SS` with up to six fraction digits.
	parse_time : Str -> Try(I64, [InvalidDate])
	parse_time = |text| match text.to_utf8() {
		[h1, h2, ':', m1, m2, ':', s1, s2, .. as rest] => {
			h = digits([h1, h2])?
			m = digits([m1, m2])?
			s = digits([s1, s2])?
			fraction = match rest {
				[] => 0
				['.', .. as fs] if !fs.is_empty() and fs.len() <= 6 => digits(fs)? * pow10(6 - fs.len())
				_ => return Err(InvalidDate)
			}
			if h > 23 or m > 59 or s > 59 {
				Err(InvalidDate)
			} else {
				Ok(((h * 60 + m) * 60 + s) * 1_000_000 + fraction)
			}
		}
		_ => Err(InvalidDate)
	}

	## Microseconds since 1970-01-01T00:00:00 UTC from a date and a time joined
	## by `T` or a space, with no offset or with `Z`.
	parse_timestamp : Str -> Try(I64, [InvalidDate])
	parse_timestamp = |text| {
		bytes = text.to_utf8()
		date = Clock.parse_date(Str.from_utf8(bytes.take_first(10)) ?? "")?
		time_part = match bytes.drop_first(10) {
			['T', .. as rest] | [' ', .. as rest] => rest
			_ => return Err(InvalidDate)
		}
		plain = match time_part.last() {
			Ok('Z') => time_part.drop_last(1)
			_ => time_part
		}
		time = Clock.parse_time(Str.from_utf8(plain) ?? "")?
		Ok(date * 86_400_000_000 + time)
	}

	## A point in time and its offset in minutes east of UTC, from a date and a
	## time joined by `T` or a space, then `Z`, `+HH`, `+HH:MM`, `+HHMM` or
	## `+HH:MM:00` (or `-`): ISO 8601 and PostgreSQL's `TIMESTAMPTZ` output.
	## The micros are those of the instant in UTC. An offset of more than
	## 15:59 or with seconds is refused.
	parse_timestamptz : Str -> Try({ micros : I64, offset : I64 }, [InvalidDate])
	parse_timestamptz = |text| {
		bytes = text.to_utf8()
		date = Clock.parse_date(Str.from_utf8(bytes.take_first(10)) ?? "")?
		time_part = match bytes.drop_first(10) {
			['T', .. as rest] | [' ', .. as rest] => rest
			_ => return Err(InvalidDate)
		}
		split = match time_part.last() {
			Ok('Z') => { clock: time_part.drop_last(1), offset: 0 }
			_ =>
			# The time of day has no sign, so the zone starts at the first one.
				match time_part.find_first_index(|b| b == '+' or b == '-') {
					Ok(i) => { clock: time_part.take_first(i), offset: zone_minutes(time_part.drop_first(i))? }
					Err(_) => return Err(InvalidDate)
				}
		}
		time = Clock.parse_time(Str.from_utf8(split.clock) ?? "")?
		Ok({ micros: date * 86_400_000_000 + time - split.offset * 60_000_000, offset: split.offset })
	}

	## `YYYY-MM-DDTHH:MM:SS.ffffff+HH:MM`: the local time at the offset, then
	## the offset (ISO 8601; PostgreSQL reads it as `TIMESTAMPTZ` input).
	timestamptz_text : I64, I64 -> Str
	timestamptz_text = |micros, offset| {
		local = Clock.timestamp_text(micros + offset * 60_000_000).drop_suffix("Z")
		sign = if (offset < 0) "-" else "+"
		size = offset.abs()
		"${local}${sign}${pad(size // 60, 2)}:${pad(size % 60, 2)}"
	}
}

## Minutes east of UTC from `+HH`, `+HH:MM`, `+HHMM` or `+HH:MM:00`.
zone_minutes : List(U8) -> Try(I64, [InvalidDate])
zone_minutes = |bytes| {
	(sign, rest) = match bytes {
		['+', .. as r] => (1, r)
		['-', .. as r] => (-1, r)
		_ => return Err(InvalidDate)
	}
	(h, m) = match rest {
		[h1, h2] => (digits([h1, h2])?, 0)
		[h1, h2, ':', m1, m2] | [h1, h2, m1, m2] | [h1, h2, ':', m1, m2, ':', '0', '0'] => (digits([h1, h2])?, digits([m1, m2])?)
		_ => return Err(InvalidDate)
	}
	if (h > 15 or m > 59) Err(InvalidDate) else Ok(sign * (h * 60 + m))
}

month_length : I64, I64 -> I64
month_length = |year, month| match month {
	2 => if (year % 4 == 0 and (year % 100 != 0 or year % 400 == 0)) 29 else 28
	4 | 6 | 9 | 11 => 30
	_ => 31
}

## A non-negative number of `width` digits at least, padded with zeros.
pad : I64, U64 -> Str
pad = |n, width| {
	text = n.to_str()
	short = width - text.count_utf8_bytes().min(width)
	"${Str.repeat("0", short)}${text}"
}

digits : List(U8) -> Try(I64, [InvalidDate])
digits = |bytes| bytes.fold_until(
	Ok(0),
	|acc, b| match acc {
		Ok(n) if b >= '0' and b <= '9' => Continue(Ok(n * 10 + (b - '0').to_i64()))
		_ => Break(Err(InvalidDate))
	},
)

pow10 : U64 -> I64
pow10 = |k| List.repeat(10, k).fold(1, |acc, x| acc * x)

expect Clock.days_of(1970, 1, 1) == Ok(0)
expect Clock.days_of(2000, 3, 1) == Ok(11017)
expect Clock.days_of(1969, 12, 31) == Ok(-1)
expect Clock.days_of(2023, 2, 29) == Err(InvalidDate)
expect Clock.days_of(2024, 2, 29) == Ok(19782)
expect Clock.civil(19782) == { year: 2024, month: 2, day: 29 }
expect Clock.civil(-719162) == { year: 1, month: 1, day: 1 }
expect Clock.date_text(-719162) == "0001-01-01"
expect Clock.parse_date("2024-02-29") == Ok(19782)
expect Clock.parse_date("2024-2-29") == Err(InvalidDate)
expect Clock.parse_time("12:34:56") == Ok(45_296_000_000)
expect Clock.parse_time("12:34:56.5") == Ok(45_296_500_000)
expect Clock.parse_time("24:00:00") == Err(InvalidDate)
expect Clock.time_text(45_296_500_000) == "12:34:56.500000"
expect Clock.parse_timestamp("1970-01-01T00:00:01.000001Z") == Ok(1_000_001)
expect Clock.parse_timestamp("1969-12-31 23:59:59") == Ok(-1_000_000)
expect Clock.timestamp_text(-1_000_000) == "1969-12-31T23:59:59.000000Z"
expect Clock.parse_timestamp("2024-01-02T03:04:05+01:00") == Err(InvalidDate)
expect Clock.parse_timestamptz("2024-02-29 00:00:00+00") == Ok({ micros: 1_709_164_800_000_000, offset: 0 })
expect Clock.parse_timestamptz("1970-01-01T05:30:00.5+05:30") == Ok({ micros: 500_000, offset: 330 })
expect Clock.parse_timestamptz("1970-01-01 00:00:00-0130") == Ok({ micros: 5_400_000_000, offset: -90 })
expect Clock.parse_timestamptz("1970-01-01T00:00:00Z") == Ok({ micros: 0, offset: 0 })
expect Clock.parse_timestamptz("1970-01-01T00:00:00") == Err(InvalidDate)
expect Clock.parse_timestamptz("1970-01-01T00:00:00+16:00") == Err(InvalidDate)
expect Clock.parse_timestamptz("1970-01-01T00:00:00+05:30:12") == Err(InvalidDate)
expect Clock.timestamptz_text(500_000, 330) == "1970-01-01T05:30:00.500000+05:30"
expect Clock.timestamptz_text(5_400_000_000, -90) == "1970-01-01T00:00:00.000000-01:30"
