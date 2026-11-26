## SCRAM-SHA-256 (RFC 5802, RFC 7677), the client side, as PostgreSQL uses it
## (no channel binding). The nonce comes from the caller: this module has no
## source of randomness. The password is used as given (no SASLprep), which
## is correct for an ASCII password.
Scram :: [].{

	## The state between the client's first and final messages.
	Client : { bare : Str, nonce : Str, secret : Str }

	## The client-first message and the state to keep. PostgreSQL ignores the
	## user name here (it takes the startup message's), so it may be empty.
	first : Str, Str, Str -> (Str, Scram.Client)
	first = |user, secret, nonce| {
		bare = "n=${user},r=${nonce}"
		("n,,${bare}", { bare, nonce, secret })
	}

	## The client-final message, and the server signature that the
	## server-final message must carry, from the server-first message.
	final : Scram.Client, Str -> Try({ message : Str, server_signature : List(U8) }, [Auth(Str)])
	final = |client, server_first| {
		attrs = attributes(server_first)
		full_nonce = attr(attrs, "r")?
		salt_text = attr(attrs, "s")?
		count_text = attr(attrs, "i")?
		if !full_nonce.starts_with(client.nonce) {
			return Err(Auth("the server's nonce does not start with the client's"))
		}
		salt = Scram.base64_decode(salt_text) ? |_| Auth("the salt is not base64")
		count = U64.from_str(count_text) ? |_| Auth("the iteration count is not a number")
		if count == 0 or count > 1_000_000 {
			return Err(Auth("the iteration count ${count_text} is out of range"))
		}
		salted = hi(client.secret.to_utf8(), salt, count)
		client_key = Scram.hmac(salted, "Client Key".to_utf8())
		stored_key = sha256(client_key)
		without_proof = "c=biws,r=${full_nonce}"
		auth_message = "${client.bare},${server_first},${without_proof}".to_utf8()
		signature = Scram.hmac(stored_key, auth_message)
		proof = xor(client_key, signature)
		server_key = Scram.hmac(salted, "Server Key".to_utf8())
		Ok({ message: "${without_proof},p=${Scram.base64_encode(proof)}", server_signature: Scram.hmac(server_key, auth_message) })
	}

	## Checks the server-final message (`v=` and the server signature).
	verify : Str, List(U8) -> Try({}, [Auth(Str)])
	verify = |server_final, expected| {
		attrs = attributes(server_final)
		match attr(attrs, "e") {
			Ok(why) => return Err(Auth("the server refused the proof: ${why}"))
			Err(_) => {}
		}
		v = attr(attrs, "v")?
		got = Scram.base64_decode(v) ? |_| Auth("the server signature is not base64")
		if (got == expected) Ok({}) else Err(Auth("the server signature is wrong"))
	}

	## HMAC-SHA-256 (RFC 2104).
	hmac : List(U8), List(U8) -> List(U8)
	hmac = |key, message| {
		short = if (key.len() > 64) sha256(key) else key
		padded = short.concat(List.repeat(0, 64 - short.len()))
		inner = sha256(padded.map(|b| b.bitwise_xor(0x36)).concat(message))
		sha256(padded.map(|b| b.bitwise_xor(0x5c)).concat(inner))
	}

	base64_encode : List(U8) -> Str
	base64_encode = |bytes| {
		var $out = []
		var $i = 0
		n = bytes.len()
		while $i < n {
			b0 = (bytes.get($i) ?? 0).to_u32()
			b1 = (bytes.get($i + 1) ?? 0).to_u32()
			b2 = (bytes.get($i + 2) ?? 0).to_u32()
			triple = b0.shl_wrap(16).bitwise_or(b1.shl_wrap(8)).bitwise_or(b2)
			$out = $out.append(letter(triple.shr_zf_wrap(18))).append(letter(triple.shr_zf_wrap(12)))
			$out = $out.append(if ($i + 1 < n) letter(triple.shr_zf_wrap(6)) else '=')
			$out = $out.append(if ($i + 2 < n) letter(triple) else '=')
			$i = $i + 3
		}
		Str.from_utf8_lossy($out)
	}

	base64_decode : Str -> Try(List(U8), [BadBase64])
	base64_decode = |text| {
		chars = text.to_utf8().drop_if(|c| c == '=')
		var $out = []
		var $acc = 0.U32
		var $bits = 0.U8
		for c in chars {
			v = value_of(c)?
			$acc = $acc.shl_wrap(6).bitwise_or(v)
			$bits = $bits + 6
			if $bits >= 8 {
				$bits = $bits - 8
				$out = $out.append($acc.shr_zf_wrap($bits).to_u8_wrap())
				$acc = $acc.bitwise_and((1.U32).shl_wrap($bits) - 1)
			}
		}
		Ok($out)
	}
}

sha256 : List(U8) -> List(U8)
sha256 = |bytes| Crypto.SHA256.hash(bytes).to_bytes()

# PBKDF2-HMAC-SHA-256 with one block: RFC 5802's Hi().
hi : List(U8), List(U8), U64 -> List(U8)
hi = |secret, salt, count| {
	var $u = Scram.hmac(secret, salt.concat([0, 0, 0, 1]))
	var $out = $u
	var $k = 1
	while $k < count {
		$u = Scram.hmac(secret, $u)
		$out = xor($out, $u)
		$k = $k + 1
	}
	$out
}

xor : List(U8), List(U8) -> List(U8)
xor = |a, b| List.map2(a, b, |x, y| x.bitwise_xor(y))

attributes : Str -> List({ key : Str, value : Str })
attributes = |text| text.split_on(",").keep_oks(
	|part| match part.split_first("=") {
		Ok(p) => Ok({ key: p.before, value: p.after })
		Err(e) => Err(e)
	},
)

attr : List({ key : Str, value : Str }), Str -> Try(Str, [Auth(Str)])
attr = |attrs, key| match attrs.find_first(|a| a.key == key) {
	Ok(a) => Ok(a.value)
	Err(_) => Err(Auth("the server's SCRAM message has no `${key}=`"))
}

alphabet : List(U8)
alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".to_utf8()

letter : U32 -> U8
letter = |n| alphabet.get(n.bitwise_and(63).to_u64()) ?? '='

value_of : U8 -> Try(U32, [BadBase64])
value_of = |c|
	if c >= 'A' and c <= 'Z' {
		Ok((c - 'A').to_u32())
	} else if c >= 'a' and c <= 'z' {
		Ok((c - 'a' + 26).to_u32())
	} else if c >= '0' and c <= '9' {
		Ok((c - '0' + 52).to_u32())
	} else if c == '+' {
		Ok(62)
	} else if c == '/' {
		Ok(63)
	} else {
		Err(BadBase64)
	}

expect Scram.base64_encode("n,,".to_utf8()) == "biws"
expect Scram.base64_encode("ab".to_utf8()) == "YWI="
expect Scram.base64_encode("a".to_utf8()) == "YQ=="
expect Scram.base64_decode("YWI=") == Ok("ab".to_utf8())
expect Scram.base64_decode("W22ZaJ0SNY7soEsUEjb6gQ==").map_ok(|b| b.len()) == Ok(16)
expect Scram.base64_decode("a*b") == Err(BadBase64)

# RFC 4231, test case 2.
expect Scram.hmac("Jefe".to_utf8(), "what do ya want for nothing?".to_utf8()) == Scram.base64_decode("W9zBRr9gdU5qBCQmCJV1x1oAPwidJzmDnexYuWTsOEM=").ok_or([])

# RFC 7677 §3: the whole exchange.
expect {
	(first_message, client) = Scram.first("user", "pencil", "rOprNGfwEbeRWgbNEkqO")
	server_first = "r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"
	match Scram.final(client, server_first) {
		Ok(f) =>
			first_message
				== "n,,n=user,r=rOprNGfwEbeRWgbNEkqO"
				and f.message
					== "c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ="
				and Scram.verify("v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=", f.server_signature)
					== Ok({})
				and Scram.verify("v=AAAA", f.server_signature)
					!= Ok({})
		Err(_) => Bool.False
	}
}

# A server nonce that does not extend the client's is refused.
expect {
	(_, client) = Scram.first("", "pencil", "abc")
	Scram.final(client, "r=xyz,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096").is_err()
}
