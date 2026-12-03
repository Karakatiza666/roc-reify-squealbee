"""Shared parts of the engine relays of Phase 12.0 (19 §5.1, 03 R109).

A relay answers the pipe mode of a Roc test app, as tests/e2e.py does for
SQLite: the app writes each request as one line of JSON on stdout, the relay
writes each answer as one line of JSON on its stdin.

A line from the app is a request (connection 0), or
`{"conn": n, "pinned": b, "request": r}`, or a script
`{"conn": n, "pinned": b, "script": text}` (a text of several statements
with no values, `Dialect.Connection.script!`, 03 R419). A request is
`{"sql", "params", "columns", "returns_rows"}`. An answer is one of:

  {"Reply": {"rows": [[{"name", "cell"}, ..], ..], "affected": n, "tag": t,
             "columns": [{"name", "type_name"}, ..]}}
                    (`columns` is optional: a relay that knows the reply's
                     column types gives them, `Dialect.Reply.columns`)
  {"Server": {"code": c, "message": m, ..}}
                    (and any optional field of `Dialect.ServerFailure` that
                     the relay has: `detail`, `hint`, `position`, `context`,
                     `schema`, `table`, `column`, `data_type`, `constraint`)
  "InTransaction"   (the busy guard of 03 Q5: an unpinned request on a
                     connection inside a transaction)

The pipe driver of tests/e2e/dialects_<engine>.roc parses each answer straight into
the `Dialect` records, so every field given here reaches `Sql.Error.info`
and the reply check. A script runs through the connection's `script(text)`,
which returns an answer (`script_reply()` or `server(..)`); a relay whose
connections have no `script` answers `no_script()`: `Server` with code
`relay-script`. The busy guard and the time limit apply to scripts too.

Connections: connection 0 has a database of its own; connections 1 and 2
share a second database, 3 and 4 a third (group (n + 1) // 2), as in
tests/e2e.py. Each relay makes its databases new when it starts.

Bounds (the machine rules): at most MAX_REQUESTS requests, MAX_ROWS rows per
reply, and REQUEST_SECONDS for each request. A request over its time limit
kills its engine process and is answered `Server` with code `relay-timeout`;
the next request on that connection opens a new one.

Usage of each relay (relay_mysql.py, relay_mssql.py, relay_duckdb.py):
  relay_X.py BINARY [ARGS...]    run `BINARY ARGS...` (default ARGS: pipe)
                                 and answer its requests; exits with its code
  relay_X.py --lines FILE        answer each line of FILE (JSON, as the app
                                 writes them) and print each answer as one
                                 line of JSON
"""
import json
import os
import re
import selectors
import subprocess
import sys
import time

MAX_REQUESTS = 10000
MAX_ROWS = 10000
REQUEST_SECONDS = 20
MAX_OUTPUT = 64 * 1024 * 1024
MARK = '\x1f'


class Timeout(Exception):
    pass


class Proc:
    """An engine process with line-based stdout and a stderr that is drained
    after each request. Every read has a deadline."""

    def __init__(self, argv, env=None):
        self.p = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
        os.set_blocking(self.p.stdout.fileno(), False)
        os.set_blocking(self.p.stderr.fileno(), False)
        self.out = b''
        self.err = b''
        self.sel = selectors.DefaultSelector()
        self.sel.register(self.p.stdout, selectors.EVENT_READ, 'out')
        self.sel.register(self.p.stderr, selectors.EVENT_READ, 'err')

    def write(self, text):
        self.p.stdin.write(text.encode())
        self.p.stdin.flush()

    def _pump(self, deadline):
        left = deadline - time.monotonic()
        if left <= 0:
            raise Timeout()
        events = self.sel.select(timeout=min(left, 1.0))
        got = False
        for key, _ in events:
            chunk = os.read(key.fileobj.fileno(), 1 << 16)
            if not chunk:
                self.sel.unregister(key.fileobj)
                continue
            got = True
            if key.data == 'out':
                self.out += chunk
            else:
                self.err += chunk
            if len(self.out) + len(self.err) > MAX_OUTPUT:
                raise Timeout()
        if not events and self.p.poll() is not None and not self.sel.get_map():
            raise EOFError()
        return got

    def read_until(self, pred, deadline, stream='out'):
        """Read until `pred(lines)` returns an index i. Returns the lines up to
        and with line i (decoded text); the rest stays for the next read."""
        for _ in range(10 ** 7):
            buf = self.out if stream == 'out' else self.err
            text = buf.decode('utf-8', errors='replace')
            lines = text.split('\n')
            i = pred(lines[:-1])
            if i is not None:
                rest = '\n'.join(lines[i + 1:]).encode()
                if stream == 'out':
                    self.out = rest
                else:
                    self.err = rest
                return lines[:i + 1]
            if not self.sel.get_map():
                raise EOFError()
            self._pump(deadline)
        raise Timeout()

    def take_err(self, deadline=None):
        """All of stderr that has arrived."""
        for _ in range(100):
            events = self.sel.select(timeout=0)
            if not events:
                break
            for key, _ in events:
                chunk = os.read(key.fileobj.fileno(), 1 << 16)
                if not chunk:
                    self.sel.unregister(key.fileobj)
                elif key.data == 'out':
                    self.out += chunk
                else:
                    self.err += chunk
        text = self.err.decode('utf-8', errors='replace')
        self.err = b''
        return text

    def close(self):
        try:
            self.p.stdin.close()
        except OSError:
            pass
        try:
            self.p.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.p.kill()
            self.p.wait(timeout=10)

    def kill(self):
        self.p.kill()
        try:
            self.p.wait(timeout=10)
        except subprocess.TimeoutExpired:
            pass


def marker_index(name):
    """A `read_until` predicate: the first line that ends with MARK + name
    (a prompt can come before it on the same line)."""
    tail = MARK + name

    def pred(lines):
        for i, l in enumerate(lines):
            if l.rstrip('\r').endswith(tail):
                return i
        return None
    return pred


# The optional fields of `Dialect.ServerFailure` (the app reads them when present).
SERVER_FIELDS = ('detail', 'hint', 'position', 'context', 'schema', 'table', 'column', 'data_type', 'constraint')


def server(code, message, **fields):
    """A `Server` answer. Each keyword is an optional field of
    `Dialect.ServerFailure`; an empty text (or None) is left out, so that the
    app reads it as absent."""
    out = {'code': str(code), 'message': message}
    for k, v in fields.items():
        if k not in SERVER_FIELDS:
            raise ValueError('not a ServerFailure field: %s' % k)
        if v is None or v == '':
            continue
        out[k] = int(v) if k == 'position' else str(v)
    return {'Server': out}


def script_reply():
    """The answer to a script that ran: no rows, nothing counted."""
    return {'Reply': {'rows': [], 'affected': 0, 'tag': 'SCRIPT'}}


def no_script():
    """The answer of a relay whose connections run no scripts."""
    return server('relay-script', 'this relay runs no scripts',
                  hint='a relay runs a script when its connection has script(text)')


def first_word(sql):
    m = re.match(r'\s*([A-Za-z]+)', sql)
    return m.group(1).upper() if m else ''


def tag_of(sql):
    """The command tag, as tests/e2e.py gives it."""
    return sql.split(' ')[0]


class Relay:
    """The connection map, the busy guard and the request bounds. A subclass
    gives `open(n, group, fresh)`, which returns a connection with
    `execute(request)`, `in_transaction()` and `close()`."""

    name = 'engine'

    def __init__(self):
        self.conns = {}
        self.groups = set()

    def connection(self, n):
        c = self.conns.get(n)
        if c is None or not c.alive():
            group = (n + 1) // 2
            fresh = group not in self.groups
            c = self.open(n, group, fresh)
            self.groups.add(group)
            self.conns[n] = c
        return c

    def answer(self, line):
        script = None
        if isinstance(line, dict) and 'script' in line:
            n, pinned, script = int(line['conn']), bool(line['pinned']), str(line['script'])
        elif isinstance(line, dict) and 'request' in line:
            n, pinned, request = int(line['conn']), bool(line['pinned']), line['request']
        else:
            n, pinned, request = 0, True, line
        try:
            c = self.connection(n)
        except (Timeout, EOFError, OSError, RuntimeError) as e:
            return server('relay-connect', 'cannot open connection %d: %s' % (n, e))
        if not pinned and c.in_transaction():
            return 'InTransaction'
        try:
            if script is not None:
                run = getattr(c, 'script', None)
                return no_script() if run is None else run(script)
            return c.execute(request)
        except Timeout:
            c.kill()
            self.conns.pop(n, None)
            return server('relay-timeout', 'the request took more than %d s; the connection was closed' % REQUEST_SECONDS)
        except EOFError:
            c.kill()
            self.conns.pop(n, None)
            return server('relay-eof', 'the engine process ended')

    def close(self):
        for c in self.conns.values():
            try:
                c.close()
            except Exception:
                c.kill()
        self.conns = {}


def main(make_relay, doc):
    args = sys.argv[1:]
    if not args:
        print(doc)
        return 2
    relay = make_relay()
    try:
        print('# %s' % relay.version(), file=sys.stderr, flush=True)
        if args[0] == '--lines':
            with open(args[1], encoding='utf8') as f:
                for i, line in enumerate(f):
                    if i >= MAX_REQUESTS:
                        print('more than %d requests' % MAX_REQUESTS, file=sys.stderr)
                        return 1
                    if line.strip():
                        print(json.dumps(relay.answer(json.loads(line))), flush=True)
            return 0
        argv = args if len(args) > 1 else [args[0], 'pipe']
        app = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        for _ in range(MAX_REQUESTS):
            line = app.stdout.readline()
            if not line:
                break
            answer = relay.answer(json.loads(line))
            app.stdin.write(json.dumps(answer) + '\n')
            app.stdin.flush()
        else:
            app.kill()
            print('more than %d requests' % MAX_REQUESTS, file=sys.stderr)
            return 1
        return app.wait(timeout=60)
    finally:
        relay.close()
