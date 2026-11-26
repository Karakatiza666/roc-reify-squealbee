## MD5 (RFC 1321), for PostgreSQL's `md5` password authentication only.
## MD5 is broken as a hash; do not use it for anything else.
Md5 :: [].{

	## The 16-byte digest of `bytes`.
	digest : List(U8) -> List(U8)
	digest = |bytes| {
		bit_len = bytes.len() * 8
		var $msg = bytes.append(0x80)
		while $msg.len() % 64 != 56 {
			$msg = $msg.append(0)
		}
		$msg = $msg.concat(le64(bit_len))
		var $a0 = 0x67452301.U32
		var $b0 = 0xefcdab89.U32
		var $c0 = 0x98badcfe.U32
		var $d0 = 0x10325476.U32
		var $chunk = 0
		while $chunk * 64 < $msg.len() {
			base = $chunk * 64
			words = words_at($msg, base)
			var $a = $a0
			var $b = $b0
			var $c = $c0
			var $d = $d0
			var $i = 0
			while $i < 64 {
				(f, g) =
					if $i < 16 {
						($b.bitwise_and($c).bitwise_or($b.bitwise_not().bitwise_and($d)), $i)
					} else if $i < 32 {
						($d.bitwise_and($b).bitwise_or($d.bitwise_not().bitwise_and($c)), (5 * $i + 1) % 16)
					} else if $i < 48 {
						($b.bitwise_xor($c).bitwise_xor($d), (3 * $i + 5) % 16)
					} else {
						($c.bitwise_xor($b.bitwise_or($d.bitwise_not())), (7 * $i) % 16)
					}
				sum = f.plus_wrap($a).plus_wrap(k_at($i)).plus_wrap(words.get(g) ?? 0)
				$a = $d
				$d = $c
				$c = $b
				$b = $b.plus_wrap(rotl(sum, s_at($i)))
				$i = $i + 1
			}
			$a0 = $a0.plus_wrap($a)
			$b0 = $b0.plus_wrap($b)
			$c0 = $c0.plus_wrap($c)
			$d0 = $d0.plus_wrap($d)
			$chunk = $chunk + 1
		}
		le32($a0).concat(le32($b0)).concat(le32($c0)).concat(le32($d0))
	}

	## The digest as 32 lowercase hex digits.
	hex : List(U8) -> Str
	hex = |bytes| Md5.to_hex(Md5.digest(bytes))

	## Bytes as lowercase hex digits.
	to_hex : List(U8) -> Str
	to_hex = |bytes| {
		digits = "0123456789abcdef".to_utf8()
		out = bytes.fold([], |acc, b| acc.append(digits.get((b // 16).to_u64()) ?? '0').append(digits.get((b % 16).to_u64()) ?? '0'))
		Str.from_utf8_lossy(out)
	}

	## PostgreSQL's `md5` answer: `md5` then hex(md5(hex(md5(password ++ user)) ++ salt)).
	password : Str, Str, List(U8) -> Str
	password = |user, secret, salt| {
		inner = Md5.hex(secret.to_utf8().concat(user.to_utf8()))
		"md5${Md5.hex(inner.to_utf8().concat(salt))}"
	}
}

# The 16 little-endian words of the 64-byte block at `base`.
words_at : List(U8), U64 -> List(U32)
words_at = |msg, base| List.repeat(0, 16).map_with_index(|_, j| U32.from_le_bytes(msg, base + 4 * j) ?? 0)

le32 : U32 -> List(U8)
le32 = |n| [n.to_u8_wrap(), n.shr_zf_wrap(8).to_u8_wrap(), n.shr_zf_wrap(16).to_u8_wrap(), n.shr_zf_wrap(24).to_u8_wrap()]

le64 : U64 -> List(U8)
le64 = |n| List.repeat(0, 8).map_with_index(|_, k| n.shr_zf_wrap((8 * k).to_u8_wrap()).to_u8_wrap())

rotl : U32, U8 -> U32
rotl = |x, c| x.shl_wrap(c).bitwise_or(x.shr_zf_wrap(32 - c))

s_at : U64 -> U8
s_at = |i| {
	row = match i // 16 {
		0 => [7, 12, 17, 22]
		1 => [5, 9, 14, 20]
		2 => [4, 11, 16, 23]
		_ => [6, 10, 15, 21]
	}
	row.get(i % 4) ?? 0
}

k_at : U64 -> U32
k_at = |i| constants.get(i) ?? 0

constants : List(U32)
constants = [
	0xd76aa478,
	0xe8c7b756,
	0x242070db,
	0xc1bdceee,
	0xf57c0faf,
	0x4787c62a,
	0xa8304613,
	0xfd469501,
	0x698098d8,
	0x8b44f7af,
	0xffff5bb1,
	0x895cd7be,
	0x6b901122,
	0xfd987193,
	0xa679438e,
	0x49b40821,
	0xf61e2562,
	0xc040b340,
	0x265e5a51,
	0xe9b6c7aa,
	0xd62f105d,
	0x02441453,
	0xd8a1e681,
	0xe7d3fbc8,
	0x21e1cde6,
	0xc33707d6,
	0xf4d50d87,
	0x455a14ed,
	0xa9e3e905,
	0xfcefa3f8,
	0x676f02d9,
	0x8d2a4c8a,
	0xfffa3942,
	0x8771f681,
	0x6d9d6122,
	0xfde5380c,
	0xa4beea44,
	0x4bdecfa9,
	0xf6bb4b60,
	0xbebfbc70,
	0x289b7ec6,
	0xeaa127fa,
	0xd4ef3085,
	0x04881d05,
	0xd9d4d039,
	0xe6db99e5,
	0x1fa27cf8,
	0xc4ac5665,
	0xf4292244,
	0x432aff97,
	0xab9423a7,
	0xfc93a039,
	0x655b59c3,
	0x8f0ccc92,
	0xffeff47d,
	0x85845dd1,
	0x6fa87e4f,
	0xfe2ce6e0,
	0xa3014314,
	0x4e0811a1,
	0xf7537e82,
	0xbd3af235,
	0x2ad7d2bb,
	0xeb86d391,
]

expect Md5.hex([]) == "d41d8cd98f00b204e9800998ecf8427e"
expect Md5.hex("abc".to_utf8()) == "900150983cd24fb0d6963f7d28e17f72"
expect Md5.hex("The quick brown fox jumps over the lazy dog".to_utf8()) == "9e107d9d372bb6826bd81d3542a419d6"
# Two blocks: 80 bytes.
expect Md5.hex(List.repeat('a', 80)) == "b15af9cdabbaea0516866a33d8fd0f98"
expect Md5.password("alice", "secret", [1, 2, 3, 4]) == "md598a0412b9c31436fc53776e863350083"
