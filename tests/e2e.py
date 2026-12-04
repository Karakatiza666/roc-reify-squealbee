#!/usr/bin/env python3
"""The end-to-end reads of Phase 4 on another SQLite (05 §13, §15).

Usage: e2e.py BINARY LIBRARY
  BINARY   the built app tests/e2e/cli_lite.roc
  LIBRARY  a libsqlite3 shared library, or `system`

The app runs in pipe mode (`BINARY pipe`): it writes each request of its
driver as one line of JSON on stdout, and reads each reply as one line of JSON
from stdin. This script answers them from LIBRARY, a fresh in-memory database,
so the same translated statements, decoding and checks run on SQLite 3.37.2
without JSON1 (the floor of 03 U1 and P1) as on the platform's own SQLite.

The app prints its checks on stderr, which this script passes through. A
failure of SQLite is answered as `Server`, with the extended result code and
the message, as the platform's driver reports it. Exits with the app's code.

A line is either a request (connection 0) or `{conn, pinned, request}`
(tests/e2e/cli_lite.roc, Phase 7). Connection 0 is a fresh in-memory database;
connections 1 and 2 open one database file in a temporary directory, and
connections 3 and 4 another (the migrations of Phase 8), each with a 100 ms
busy timeout, so the app's transactions can meet a
second connection's locks (SQLITE_BUSY, SQLITE_BUSY_SNAPSHOT). A request that
did not come through a transaction's pinned connection (`pinned` false) while
its connection is inside a transaction (`sqlite3_get_autocommit` is 0) is
answered `InTransaction`: the busy guard of 03 Q5, which this driver can give
because it can ask its SQLite (14 F-7.1).

A script is a line of its own, `{conn, pinned, script}` (tests/e2e/
dialects_lite.roc, 03 R481): `sqlite3_exec` runs its statements in order and
stops at the first that fails, as basic-cli's `execute_script!` does.
"""
import ctypes
import ctypes.util
import json
import os
import shutil
import subprocess
import sys
import tempfile

SQLITE_ROW, SQLITE_DONE = 100, 101
SQLITE_TRANSIENT = ctypes.c_void_p(-1)
MAX_ROWS = 10000
MAX_REQUESTS = 10000


class Engine:
    def __init__(self, path):
        if path == 'system':
            path = ctypes.util.find_library('sqlite3')
        lib = ctypes.CDLL(path)
        vp, ci = ctypes.c_void_p, ctypes.c_int
        lib.sqlite3_libversion.restype = ctypes.c_char_p
        lib.sqlite3_open.argtypes = [ctypes.c_char_p, ctypes.POINTER(vp)]
        lib.sqlite3_close.argtypes = [vp]
        lib.sqlite3_extended_result_codes.argtypes = [vp, ci]
        lib.sqlite3_prepare_v2.argtypes = [vp, ctypes.c_char_p, ci, ctypes.POINTER(vp), vp]
        lib.sqlite3_step.argtypes = [vp]
        lib.sqlite3_finalize.argtypes = [vp]
        lib.sqlite3_changes.argtypes = [vp]
        lib.sqlite3_bind_int64.argtypes = [vp, ci, ctypes.c_longlong]
        lib.sqlite3_bind_double.argtypes = [vp, ci, ctypes.c_double]
        lib.sqlite3_bind_null.argtypes = [vp, ci]
        lib.sqlite3_bind_text.argtypes = [vp, ci, ctypes.c_char_p, ci, vp]
        lib.sqlite3_bind_blob.argtypes = [vp, ci, ctypes.c_char_p, ci, vp]
        lib.sqlite3_column_count.argtypes = [vp]
        lib.sqlite3_column_name.argtypes = [vp, ci]
        lib.sqlite3_column_name.restype = ctypes.c_char_p
        lib.sqlite3_column_type.argtypes = [vp, ci]
        lib.sqlite3_column_int64.argtypes = [vp, ci]
        lib.sqlite3_column_int64.restype = ctypes.c_longlong
        lib.sqlite3_column_double.argtypes = [vp, ci]
        lib.sqlite3_column_double.restype = ctypes.c_double
        lib.sqlite3_column_text.argtypes = [vp, ci]
        lib.sqlite3_column_text.restype = ctypes.c_void_p
        lib.sqlite3_column_blob.argtypes = [vp, ci]
        lib.sqlite3_column_blob.restype = ctypes.c_void_p
        lib.sqlite3_column_bytes.argtypes = [vp, ci]
        lib.sqlite3_errmsg.argtypes = [vp]
        lib.sqlite3_errmsg.restype = ctypes.c_char_p
        lib.sqlite3_extended_errcode.argtypes = [vp]
        lib.sqlite3_get_autocommit.argtypes = [vp]
        lib.sqlite3_busy_timeout.argtypes = [vp, ci]
        lib.sqlite3_exec.argtypes = [vp, ctypes.c_char_p, vp, vp, vp]
        self.lib = lib
        self.dir = tempfile.mkdtemp(prefix='e2e-')
        self.conns = {}
        self.db = self.connection(0)

    def connection(self, n):
        """Connection 0: in memory. 1 and 2 share one database file (the
        transactions of Phase 7), 3 and 4 another (the migrations of Phase 8)."""
        if n not in self.conns:
            db = ctypes.c_void_p()
            path = b':memory:' if n == 0 else os.path.join(self.dir, 'db%d.sqlite' % ((n + 1) // 2)).encode()
            if self.lib.sqlite3_open(path, ctypes.byref(db)) != 0:
                raise RuntimeError('sqlite3_open failed')
            self.lib.sqlite3_extended_result_codes(db, 1)
            if n != 0:
                self.lib.sqlite3_busy_timeout(db, 100)
            self.conns[n] = db
        return self.conns[n]

    def answer(self, line):
        if isinstance(line, dict) and 'script' in line:
            self.db = self.connection(int(line['conn']))
            if not line['pinned'] and self.lib.sqlite3_get_autocommit(self.db) == 0:
                return 'InTransaction'
            if self.lib.sqlite3_exec(self.db, line['script'].encode(), None, None, None) != 0:
                return self.failure()
            return {'Reply': {'rows': [], 'affected': 0, 'tag': 'SCRIPT'}}
        if isinstance(line, dict) and 'request' in line:
            self.db = self.connection(int(line['conn']))
            if not line['pinned'] and self.lib.sqlite3_get_autocommit(self.db) == 0:
                return 'InTransaction'
            return self.execute(line['request'])
        self.db = self.connection(0)
        return self.execute(line)

    def version(self):
        return self.lib.sqlite3_libversion().decode()

    def failure(self):
        return {'Server': {'code': str(self.lib.sqlite3_extended_errcode(self.db)), 'message': self.lib.sqlite3_errmsg(self.db).decode()}}

    def bind(self, st, i, p):
        lib = self.lib
        if p == 'Null':
            return lib.sqlite3_bind_null(st, i)
        (tag, v), = p.items()
        if tag == 'Bool':
            return lib.sqlite3_bind_int64(st, i, 1 if v else 0)
        if tag == 'Int':
            return lib.sqlite3_bind_int64(st, i, v)
        if tag == 'Real':
            return lib.sqlite3_bind_double(st, i, v)
        if tag in ('Text', 'Typed'):
            b = (v if tag == 'Text' else v['text']).encode()
            return lib.sqlite3_bind_text(st, i, b, len(b), SQLITE_TRANSIENT)
        if tag == 'Bytes':
            b = bytes(v)
            return lib.sqlite3_bind_blob(st, i, b, len(b), SQLITE_TRANSIENT)
        raise ValueError('cannot bind %r' % (p,))

    def cell(self, st, c):
        lib = self.lib
        kind = lib.sqlite3_column_type(st, c)
        if kind == 1:
            return {'Int': lib.sqlite3_column_int64(st, c)}
        if kind == 2:
            return {'Real': lib.sqlite3_column_double(st, c)}
        if kind == 3:
            n = lib.sqlite3_column_bytes(st, c)
            return {'Text': ctypes.string_at(lib.sqlite3_column_text(st, c), n).decode()}
        if kind == 4:
            n = lib.sqlite3_column_bytes(st, c)
            ptr = lib.sqlite3_column_blob(st, c)
            return {'Bytes': list(ctypes.string_at(ptr, n)) if n else []}
        return 'Null'

    def execute(self, request):
        lib = self.lib
        st = ctypes.c_void_p()
        if lib.sqlite3_prepare_v2(self.db, request['sql'].encode(), -1, ctypes.byref(st), None) != 0:
            return self.failure()
        try:
            for i, p in enumerate(request['params'], 1):
                if self.bind(st, i, p) != 0:
                    return self.failure()
            rows = []
            for _ in range(MAX_ROWS):
                rc = lib.sqlite3_step(st)
                if rc == SQLITE_ROW:
                    n = lib.sqlite3_column_count(st)
                    rows.append([{'name': lib.sqlite3_column_name(st, c).decode(), 'cell': self.cell(st, c)} for c in range(n)])
                elif rc == SQLITE_DONE:
                    break
                else:
                    return self.failure()
            else:
                return {'Server': {'code': '1', 'message': 'more than %d rows' % MAX_ROWS}}
        finally:
            lib.sqlite3_finalize(st)
        affected = 0 if request['returns_rows'] else lib.sqlite3_changes(self.db)
        return {'Reply': {'rows': rows, 'affected': affected, 'tag': request['sql'].split(' ')[0]}}


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    engine = Engine(sys.argv[2])
    print('# SQLite %s' % engine.version(), flush=True)
    app = subprocess.Popen([sys.argv[1], 'pipe'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    for _ in range(MAX_REQUESTS):
        line = app.stdout.readline()
        if not line:
            break
        answer = engine.answer(json.loads(line))
        app.stdin.write(json.dumps(answer) + '\n')
        app.stdin.flush()
    else:
        app.kill()
        print('more than %d requests' % MAX_REQUESTS)
        return 1
    code = app.wait(timeout=60)
    shutil.rmtree(engine.dir, ignore_errors=True)
    return code


if __name__ == '__main__':
    sys.exit(main())
