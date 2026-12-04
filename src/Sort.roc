## Stable sorts written as loops, for run-time code (08 §7 item 5, 03 R171):
## a `List.sort_with` brings the builtin sort, about 200 KB of code per
## element type. The order is given by keys, not by a comparator, so that no
## function is passed down (08 §7 item 2): each item has a key, and items
## with equal keys keep their order.
##
## Run-time code. Internal: `Canon`, `Sqlite` and `Translate` call it.
Sort :: {}.{

	## `items` in the byte order of `keys` (the UTF-8 bytes, a prefix first),
	## stable. `keys` has one key per item.
	by_text : List(a), List(Str) -> List(a)
	by_text = |items, keys| by_bytes(items, keys.map(|k| k.to_utf8()))

	## `items` in the order of `keys`, stable. `keys` has one key per item.
	by_int : List(a), List(I64) -> List(a)
	by_int = |items, keys| by_bytes(items, keys.map(int_bytes))
}

## The items in the order of their byte keys, through a sort of their indexes.
by_bytes : List(a), List(List(U8)) -> List(a)
by_bytes = |items, keys| {
	order = sorted_indexes(keys)
	var $out = List.with_capacity(items.len())
	for i in order {
		match items.get(i) {
			Ok(x) => {
				$out = $out.append(x)
			}
			Err(_) => {}
		}
	}
	$out
}

## The indexes of `keys` in key order: a bottom-up merge sort that takes the
## left run's index when two keys are equal, so it is stable.
sorted_indexes : List(List(U8)) -> List(U64)
sorted_indexes = |keys| {
	n = keys.len()
	var $xs = List.with_capacity(n)
	var $k = 0
	while $k < n {
		$xs = $xs.append($k)
		$k = $k + 1
	}
	var $width = 1
	while $width < n {
		var $out = List.with_capacity(n)
		var $lo = 0
		while $lo < n {
			mid = if ($lo + $width < n) $lo + $width else n
			hi = if ($lo + 2 * $width < n) $lo + 2 * $width else n
			var $i = $lo
			var $j = mid
			while $i < mid or $j < hi {
				left = $xs.get($i) ?? 0
				right = $xs.get($j) ?? 0
				take_left = if $i >= mid {
					Bool.False
				} else if $j >= hi {
					Bool.True
				} else {
					match bytes_order(keys.get(left) ?? [], keys.get(right) ?? []) {
						After => Bool.False
						_ => Bool.True
					}
				}
				if take_left {
					$out = $out.append(left)
					$i = $i + 1
				} else {
					$out = $out.append(right)
					$j = $j + 1
				}
			}
			$lo = hi
		}
		$xs = $out
		$width = $width * 2
	}
	$xs
}

## The order of two byte strings: the first differing byte, else the shorter first.
bytes_order : List(U8), List(U8) -> [Before, Same, After]
bytes_order = |a, b| {
	var $i = 0
	while $i < a.len() and $i < b.len() {
		x = a.get($i) ?? 0
		y = b.get($i) ?? 0
		if x < y {
			return Before
		}
		if x > y {
			return After
		}
		$i = $i + 1
	}
	if a.len() < b.len() {
		Before
	} else if a.len() > b.len() {
		After
	} else {
		Same
	}
}

## Eight bytes whose byte order is the order of the numbers: the sign bit
## flipped, most significant byte first.
int_bytes : I64 -> List(U8)
int_bytes = |n| {
	u = n.to_u64_wrap().bitwise_xor(0x8000_0000_0000_0000)
	[56, 48, 40, 32, 24, 16, 8, 0].map(|s| u.shr_zf_wrap(s).to_u8_wrap())
}

expect Sort.by_text(["b", "a", "c"], ["b", "a", "c"]) == ["a", "b", "c"]
expect Sort.by_text([], []) == []
expect Sort.by_text(["x"], ["k"]) == ["x"]
# A prefix comes first; bytes, not letters, order the keys.
expect Sort.by_text([1, 2, 3, 4], ["ab", "a", "B", ""]) == [4, 3, 2, 1]
# Ties keep their order (stable), at every run width.
expect Sort.by_text([1, 2, 3, 4, 5, 6, 7], ["b", "a", "b", "a", "b", "a", "a"]) == [2, 4, 6, 7, 1, 3, 5]
expect Sort.by_text(["p", "q", "r"], ["k", "k", "k"]) == ["p", "q", "r"]
expect Sort.by_int(["c", "a", "b"], [3, 1, 2]) == ["a", "b", "c"]
expect Sort.by_int([1, 2, 3, 4, 5], [0, -1, 9223372036854775807, -9223372036854775808, -1]) == [4, 2, 5, 1, 3]
expect Sort.by_int([1, 2, 3], [5, 5, 4]) == [3, 1, 2]
# The same order as `List.sort_with` with the same comparison, on more items
# than one run width.
expect {
	keys = ["m", "c", "x", "a", "c", "z", "b", "m", "a", "q", "c"]
	items = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
	old = items.sort_with(|i, j| bytes_order((keys.get(i) ?? "").to_utf8(), (keys.get(j) ?? "").to_utf8()))
	Sort.by_text(items, keys) == old
}
