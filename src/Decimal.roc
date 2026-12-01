## Exact decimal numbers of any size for `Sql.Numeric` (03 R298): a sign,
## the digits of the unscaled value and a scale, with the arithmetic of
## PostgreSQL's `numeric`, so that a lambda run as plain Roc and the same
## lambda run by the database agree (03 U7):
##
## | Operation | Scale of the result |
## | --- | --- |
## | `plus`, `minus` | the larger scale |
## | `times` | the sum of the scales |
## | `round_to(s)` | `s`, half away from zero |
##
## There is no negative zero (`-0.00` is `0.00`). Plain Roc, no `Dec`: the
## digits are a list, most significant first, with no leading zero.
## Internal: `Sql.Numeric` wraps it.
Decimal :: { neg : Bool, digits : List(U8), scale : U64 }.{

	## `[+-]digits[.digits]`, as PostgreSQL writes a `numeric` and more: `5.`
	## and `.5` too. An exponent, `NaN`, `Infinity` and spaces are refused.
	from_str : Str -> Try(Decimal, [InvalidNumeric(Str)])
	from_str = |text| {
		bytes = text.to_utf8()
		(neg, start) =
			match bytes.first() {
				Ok('-') => (Bool.True, 1)
				Ok('+') => (Bool.False, 1)
				_ => (Bool.False, 0)
			}
		var $digits = []
		var $scale = 0
		var $point = Bool.False
		var $i = start
		while $i < bytes.len() {
			c = bytes.get($i) ?? 0
			if c >= '0' and c <= '9' {
				$digits = $digits.append(c - '0')
				if $point {
					$scale = $scale + 1
				}
			} else if c == '.' and !$point {
				$point = Bool.True
			} else {
				return Err(InvalidNumeric(text))
			}
			$i = $i + 1
		}
		if $digits.is_empty() {
			Err(InvalidNumeric(text))
		} else {
			Ok(make(neg, $digits, $scale))
		}
	}

	## The canonical text: every place of the scale kept, `-12.340`, `0.00`.
	to_str : Decimal -> Str
	to_str = |Decimal.(d)| {
		padded = if (d.digits.len() > d.scale) d.digits else List.repeat(0, d.scale + 1 - d.digits.len()).concat(d.digits)
		whole = padded.take_first(padded.len() - d.scale)
		part = padded.drop_first(padded.len() - d.scale)
		sign = if (d.neg) "-" else ""
		if d.scale == 0 {
			"${sign}${text_of(whole)}"
		} else {
			"${sign}${text_of(whole)}.${text_of(part)}"
		}
	}

	## An integer, scale 0.
	from_i64 : I64 -> Decimal
	from_i64 = |n| from_i128(n.to_i128(), 0)

	## The value of a `Dec`, with the places `Dec.to_str` writes: no trailing zero.
	from_dec : Dec -> Decimal
	from_dec = |x| {
		Decimal.(d) = from_i128(x.to_attos(), 18)
		var $digits = d.digits
		var $scale = d.scale
		while $scale > 0 and ($digits.last() ?? 0) == 0 and !$digits.is_empty() {
			$digits = $digits.drop_last(1)
			$scale = $scale - 1
		}
		make(d.neg, $digits, $scale)
	}

	## The value as a `Dec`, rounded to its 18 places (half away from zero);
	## `OutOfRange` when it does not fit.
	to_dec : Decimal -> Try(Dec, [OutOfRange])
	to_dec = |x| {
		Decimal.(d) = Decimal.round_to(x, 18)
		var $attos = 0.I128
		for digit in d.digits {
			step = $attos.times_try(10)
			next = match step {
				Ok(t) => if (d.neg) t.minus_try(digit.to_i128()) else t.plus_try(digit.to_i128())
				Err(e) => Err(e)
			}
			match next {
				Ok(v) => {
					$attos = v
				}
				Err(_) => return Err(OutOfRange)
			}
		}
		Ok(Dec.from_attos($attos))
	}

	scale : Decimal -> U64
	scale = |Decimal.(d)| d.scale

	negate : Decimal -> Decimal
	negate = |Decimal.(d)| make(!d.neg, d.digits, d.scale)

	## The sum, with the larger scale.
	plus : Decimal, Decimal -> Decimal
	plus = |Decimal.(a), Decimal.(b)| {
		s = if (a.scale > b.scale) a.scale else b.scale
		x = widened(a.digits, s - a.scale)
		y = widened(b.digits, s - b.scale)
		if a.neg == b.neg {
			make(a.neg, mag_add(x, y), s)
		} else {
			match mag_cmp(x, y) {
				Lt => make(b.neg, mag_sub(y, x), s)
				_ => make(a.neg, mag_sub(x, y), s)
			}
		}
	}

	## The difference, with the larger scale.
	minus : Decimal, Decimal -> Decimal
	minus = |a, b| Decimal.plus(a, Decimal.negate(b))

	## The product, exact: its scale is the sum of the scales.
	times : Decimal, Decimal -> Decimal
	times = |Decimal.(a), Decimal.(b)| make(a.neg != b.neg, mag_mul(a.digits, b.digits), a.scale + b.scale)

	## Rounded (or padded) to `places` places, half away from zero, as
	## PostgreSQL's `round(numeric, integer)`.
	round_to : Decimal, U64 -> Decimal
	round_to = |Decimal.(d), places|
		if places >= d.scale {
			make(d.neg, widened(d.digits, places - d.scale), places)
		} else {
			cut = d.scale - places
			n = d.digits.len()
			kept = if (n > cut) d.digits.take_first(n - cut) else []
			first = if (n >= cut) d.digits.get(n - cut) ?? 0 else 0
			make(d.neg, if (first >= 5) mag_add(kept, [1]) else kept, places)
		}

	## The order by value: `1.5` and `1.50` are equal.
	compare : Decimal, Decimal -> [Lt, Eq, Gt]
	compare = |Decimal.(a), Decimal.(b)|
		if a.neg != b.neg {
			if (a.neg) Lt else Gt
		} else {
			s = if (a.scale > b.scale) a.scale else b.scale
			c = mag_cmp(widened(a.digits, s - a.scale), widened(b.digits, s - b.scale))
			if a.neg {
				match c {
					Lt => Gt
					Gt => Lt
					Eq => Eq
				}
			} else {
				c
			}
		}

	is_eq : Decimal, Decimal -> Bool
	is_eq = |a, b| Decimal.compare(a, b) == Eq
}

make : Bool, List(U8), U64 -> Decimal
make = |neg, digits, scale| {
	ds = trimmed(digits)
	Decimal.({ neg: neg and !ds.is_empty(), digits: ds, scale })
}

from_i128 : I128, U64 -> Decimal
from_i128 = |n, scale| {
	var $m = if (n < 0) (0.U128).minus_wrap(n.to_u128_wrap()) else n.to_u128_wrap()
	var $out = []
	while $m > 0 {
		$out = $out.append(($m % 10).to_u8_wrap())
		$m = $m // 10
	}
	make(n < 0, $out.rev(), scale)
}

text_of : List(U8) -> Str
text_of = |ds| if (ds.is_empty()) "0" else Str.from_utf8(ds.map(|x| x + '0')) ?? "0"

trimmed : List(U8) -> List(U8)
trimmed = |ds| {
	var $i = 0
	while $i < ds.len() and (ds.get($i) ?? 0) == 0 {
		$i = $i + 1
	}
	ds.drop_first($i)
}

## The digits times 10^k.
widened : List(U8), U64 -> List(U8)
widened = |ds, k| if (ds.is_empty() or k == 0) ds else ds.concat(List.repeat(0, k))

## The digit `i` places from the right, 0 past the left end.
from_right : List(U8), U64 -> U8
from_right = |ds, i| if (i < ds.len()) ds.get(ds.len() - 1 - i) ?? 0 else 0

mag_cmp : List(U8), List(U8) -> [Lt, Eq, Gt]
mag_cmp = |a, b|
	if a.len() != b.len() {
		if (a.len() < b.len()) Lt else Gt
	} else {
		var $i = 0
		var $out = Eq
		while $i < a.len() {
			x = a.get($i) ?? 0
			y = b.get($i) ?? 0
			if x != y {
				$out = if (x < y) Lt else Gt
				break
			}
			$i = $i + 1
		}
		$out
	}

mag_add : List(U8), List(U8) -> List(U8)
mag_add = |a, b| {
	var $out = []
	var $carry = 0
	var $i = 0
	while $i < a.len() or $i < b.len() or $carry > 0 {
		s = from_right(a, $i) + from_right(b, $i) + $carry
		$out = $out.append(s % 10)
		$carry = s // 10
		$i = $i + 1
	}
	trimmed($out.rev())
}

## `a - b`, for `a >= b`.
mag_sub : List(U8), List(U8) -> List(U8)
mag_sub = |a, b| {
	var $out = []
	var $borrow = 0
	var $i = 0
	while $i < a.len() {
		x = from_right(a, $i)
		y = from_right(b, $i) + $borrow
		if x >= y {
			$out = $out.append(x - y)
			$borrow = 0
		} else {
			$out = $out.append(x + 10 - y)
			$borrow = 1
		}
		$i = $i + 1
	}
	trimmed($out.rev())
}

mag_mul : List(U8), List(U8) -> List(U8)
mag_mul = |a, b|
	if a.is_empty() or b.is_empty() {
		[]
	} else {
		var $acc = List.repeat(0.U64, a.len() + b.len())
		var $i = 0
		while $i < a.len() {
			x = from_right(a, $i).to_u64()
			var $j = 0
			while $j < b.len() {
				k = $i + $j
				$acc = $acc.set(k, ($acc.get(k) ?? 0) + x * from_right(b, $j).to_u64()) ?? $acc
				$j = $j + 1
			}
			$i = $i + 1
		}
		var $out = []
		var $carry = 0.U64
		for v in $acc {
			s = v + $carry
			$out = $out.append((s % 10).to_u8_wrap())
			$carry = s // 10
		}
		while $carry > 0 {
			$out = $out.append(($carry % 10).to_u8_wrap())
			$carry = $carry // 10
		}
		trimmed($out.rev())
	}

# The arithmetic: carry, borrow, signs, scales.
num : Str -> Decimal
num = |t| Decimal.from_str(t) ?? crash "a decimal"

txt : Decimal -> Str
txt = |x| x.to_str()

expect txt(num("-12.340")) == "-12.340"
expect txt(num("-0.00")) == "0.00"
expect txt(num("+.5")) == "0.5"
expect txt(num("5.")) == "5"
expect txt(num("007.10")) == "7.10"
expect Decimal.from_str("1e3") == Err(InvalidNumeric("1e3"))
expect Decimal.from_str("NaN") == Err(InvalidNumeric("NaN"))
expect Decimal.from_str("-") == Err(InvalidNumeric("-"))
expect Decimal.from_str("1.2.3") == Err(InvalidNumeric("1.2.3"))
expect Decimal.from_str(" 1") == Err(InvalidNumeric(" 1"))
expect txt(num("999.99").plus(num("0.01"))) == "1000.00"
expect txt(num("1000").minus(num("0.001"))) == "999.999"
expect txt(num("1.5").minus(num("2.25"))) == "-0.75"
expect txt(num("-1.5").plus(num("1.50"))) == "0.00"
expect txt(num("-1.5").minus(num("-2"))) == "0.5"
expect txt(num("1.25").times(num("1.25"))) == "1.5625"
expect txt(num("-0.5").times(num("0.20"))) == "-0.100"
expect txt(num("0.00").times(num("-3"))) == "0.00"
expect txt(num("-3").negate()) == "3"
# 40 digits each side.
expect txt(num("1234567890123456789012345678901234567890").plus(num("8765432109876543210987654321098765432110"))) == "10000000000000000000000000000000000000000"
expect txt(num("99999999999999999999").times(num("99999999999999999999"))) == "9999999999999999999800000000000000000001"
expect txt(num("0.000000000000000000000000000001").times(num("1000000000000000000000000000000"))) == "1.000000000000000000000000000000"
# Ties go away from zero, with either sign.
expect txt(num("2.5").round_to(0)) == "3"
expect txt(num("-2.5").round_to(0)) == "-3"
expect txt(num("1.005").round_to(2)) == "1.01"
expect txt(num("-1.005").round_to(2)) == "-1.01"
expect txt(num("1.004").round_to(2)) == "1.00"
expect txt(num("0.004").round_to(2)) == "0.00"
expect txt(num("-0.004").round_to(2)) == "0.00"
expect txt(num("9.99").round_to(1)) == "10.0"
expect txt(num("0.5").round_to(3)) == "0.500"
expect txt(num("0.0005").round_to(0)) == "0"
# By value: `1.5` and `1.50` are one number.
expect num("1.5") == num("1.50")
expect num("1.5") != num("1.51")
expect num("-2").compare(num("1")) == Lt
expect num("-2").compare(num("-10")) == Gt
expect num("10").compare(num("9.999")) == Gt
expect num("0.00").compare(num("-0")) == Eq
expect txt(Decimal.from_i64(-9223372036854775808)) == "-9223372036854775808"
expect txt(Decimal.from_i64(0)) == "0"
expect txt(Decimal.from_dec(-12.5)) == "-12.5"
expect txt(Decimal.from_dec(3)) == "3"
expect num("1.25").to_dec() == Ok(1.25)
expect num("-0.0000000000000000005").to_dec() == Ok(-0.000000000000000001)
expect num("170141183460469231732").to_dec() == Err(OutOfRange)
expect num("-170141183460469231731.687303715884105728").to_dec() == Ok(Dec.lowest)
