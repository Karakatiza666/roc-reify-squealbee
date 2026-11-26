"""The HTTP checks of a running PgServer app (05 §15 Phase 11, 03 R101, R96).

Usage: python3 -I tests/http_pg.py PORT

The app is examples/e2e/serve_pg.roc on 127.0.0.1:PORT. A fixed number of
requests (about 140), each with a time limit:

| Step | Requests | Pass |
| --- | --- | --- |
| In sequence | 66 on /close, /early, /login, /txerr in turn | Each its status; no 503 (a kept stream shows as CapacityExhausted) |
| Two handlers at once | 2 on /pair, then 1 | Each sees only its own row; the two transactions overlap; the third sees both |
| 64 at once | 64 on /hold, then 1 on /close | The 64 are 200; the 65th is 503 with CapacityExhausted, at once |
| After | 1 on /close | 200: a new Conn opens |
| Crash | 1 on /crash | Recorded: the platform ends the process |

Exit 0 when every check passes.
"""

import sys
import threading
import time
import urllib.error
import urllib.request

TIMEOUT = 20
HOLD_MS = 4000


def get(port, path, timeout=TIMEOUT):
    """(status, body); status 0 when there is no HTTP answer."""
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}{path}", timeout=timeout) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
    except Exception as e:  # no answer: refused, reset or timed out
        return 0, repr(e)


def main():
    port = int(sys.argv[1])
    failures = []

    def check(name, ok, detail=""):
        print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f": {detail}"), flush=True)
        if not ok:
            failures.append(name)

    # Ready: at most 40 tries, 0.25 s apart.
    for _ in range(40):
        if get(port, "/now", 2)[0] == 200:
            break
        time.sleep(0.25)
    else:
        check("the server answers", False, "no answer on /now")
        return 1

    # 03 R101: more than 64 requests in sequence, each with its own Conn.
    paths = [("/close", 200, "read Ok"), ("/early", 200, "read Ok"), ("/login", 200, "refused"), ("/txerr", 500, "")]
    seen = {p: 0 for p, _, _ in paths}
    bad = []
    for i in range(66):
        path, want, text = paths[i % len(paths)]
        status, body = get(port, path)
        seen[path] += 1
        if status != want or text not in body:
            bad.append(f"request {i + 1} {path}: {status} {body[:200]}")
    check(f"66 requests in sequence ({', '.join(f'{p} x{n}' for p, n in seen.items())}) keep no stream", not bad, "; ".join(bad[:5]))

    # Two handlers at once, each with its own Conn and transaction.
    tag = f"pair-{time.time_ns()}"
    results = {}

    def pair(name):
        results[name] = get(port, f"/pair?{tag}-{name}")

    threads = [threading.Thread(target=pair, args=(n,)) for n in ("a", "b")]
    for t in threads:
        t.start()
    for t in threads:
        t.join(TIMEOUT + 5)
    ok = all(results.get(n, (0, ""))[0] == 200 for n in ("a", "b"))
    detail = str(results)
    if ok:
        parts = {n: results[n][1].split(" ") for n in ("a", "b")}
        own = all(parts[n][0] == f"{tag}-{n}" for n in ("a", "b"))
        # Each snapshot (taken by the insert) comes before the other's COMMIT.
        inserted = [int(parts[n][1]) for n in ("a", "b")]
        read = [int(parts[n][2]) for n in ("a", "b")]
        overlap = max(inserted) < min(read)
        ok = own and overlap
        detail = f"own rows only: {own}, overlap: {overlap}, {results}"
    check("two handlers at once: each sees only its own uncommitted row, and the transactions overlap", ok, detail)
    status, body = get(port, f"/pair?{tag}-c")
    words = body.split(" ")
    check("after them a third sees both committed rows", status == 200 and words[0] == f"{tag}-a,{tag}-b,{tag}-c", f"{status} {body}")

    # 03 R96, R101: 64 handlers hold a stream each; the 65th request is refused at once.
    holds = {}

    def hold(i):
        holds[i] = get(port, f"/hold?{HOLD_MS}")

    threads = [threading.Thread(target=hold, args=(i,)) for i in range(64)]
    for t in threads:
        t.start()
    time.sleep(1.5)
    now_status, now = get(port, "/now")
    began = time.monotonic()
    status, body = get(port, "/close", 10)
    took = time.monotonic() - began
    for t in threads:
        t.join(TIMEOUT + 5)
    held = [holds.get(i, (0, "no answer")) for i in range(64)]
    held_ok = [h for h in held if h[0] == 200]
    check("64 handlers at once each open a Conn", len(held_ok) == 64, f"{len(held_ok)} of 64: {[h for h in held if h[0] != 200][:3]}")
    timing = now_status == 200 and all(int(h[1]) < int(now) for h in held_ok)
    check("the 64 had their Conn before the 65th request", timing, "a hold connected late; the 65th request proves nothing")
    check(
        "the 65th is 503 with CapacityExhausted and does not hang",
        status == 503 and "CapacityExhausted" in body and took < 5,
        f"{status} after {took:.1f} s: {body[:200]}",
    )
    status, body = get(port, "/close")
    check("after them a new Conn opens", status == 200 and "read Ok" in body, f"{status} {body[:200]}")

    # A Roc crash inside a handler: basic-webserver 0.22.0 ends the process.
    status, body = get(port, "/crash", 10)
    after, _ = get(port, "/now", 2)
    print(f"note  /crash: status {status}; the server {'still answers' if after == 200 else 'stopped'}", flush=True)

    print(f"{len(failures)} HTTP checks failed" if failures else "all HTTP checks passed", flush=True)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
