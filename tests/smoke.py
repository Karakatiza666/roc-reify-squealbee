#!/usr/bin/env python3
"""Smoke queries for the CI engine matrix (05 §13: PostgreSQL 15, SQLite 3.37.2 and current).

Usage:
  smoke.py sqlite LIBRARY [VERSION]   LIBRARY is a libsqlite3 shared library, or `system`
  smoke.py postgres MAJOR             runs `$PSQL` (default `psql`; connection from the PG* variables)

Each mode checks the engine version and runs the statements whose support the
design depends on at the floor: `RETURNING`, `IS` as the null-safe equality on
SQLite (05 §5.4), `?32766`, and `IS NOT DISTINCT FROM` and `= ANY` on
PostgreSQL. At SQLite 3.37.2 it also checks that `RIGHT JOIN`, `json_each`
(JSON1, the optional capability `json1` of 03 P1) and `?32767` are missing,
so a run that claims the plain floor build really has it; from 3.38 it checks
that `json_each` works. Every query has a time limit (PostgreSQL) or a row
limit (SQLite); the exit code is 1 on any failure.
"""
import ctypes
import ctypes.util
import os
import shlex
import subprocess
import sys

SQLITE_ROW, SQLITE_DONE = 100, 101


class Lite:
    def __init__(self, path):
        lib = ctypes.CDLL(path)
        vp = ctypes.c_void_p
        lib.sqlite3_libversion.restype = ctypes.c_char_p
        lib.sqlite3_open.argtypes = [ctypes.c_char_p, ctypes.POINTER(vp)]
        lib.sqlite3_prepare_v2.argtypes = [vp, ctypes.c_char_p, ctypes.c_int, ctypes.POINTER(vp), vp]
        lib.sqlite3_step.argtypes = [vp]
        lib.sqlite3_finalize.argtypes = [vp]
        lib.sqlite3_close.argtypes = [vp]
        lib.sqlite3_column_count.argtypes = [vp]
        lib.sqlite3_column_text.argtypes = [vp, ctypes.c_int]
        lib.sqlite3_column_text.restype = ctypes.c_char_p
        lib.sqlite3_errmsg.argtypes = [vp]
        lib.sqlite3_errmsg.restype = ctypes.c_char_p
        self.lib = lib
        self.db = vp()
        if lib.sqlite3_open(b':memory:', ctypes.byref(self.db)) != 0:
            raise RuntimeError('sqlite3_open failed')

    def version(self):
        return self.lib.sqlite3_libversion().decode()

    def query(self, sql):
        """Rows of text, or an error string."""
        st = ctypes.c_void_p()
        if self.lib.sqlite3_prepare_v2(self.db, sql.encode(), -1, ctypes.byref(st), None) != 0:
            return 'error: ' + self.lib.sqlite3_errmsg(self.db).decode()
        rows = []
        try:
            for _ in range(10000):
                rc = self.lib.sqlite3_step(st)
                if rc == SQLITE_ROW:
                    n = self.lib.sqlite3_column_count(st)
                    rows.append(tuple((self.lib.sqlite3_column_text(st, i) or b'NULL').decode() for i in range(n)))
                elif rc == SQLITE_DONE:
                    return rows
                else:
                    return 'error: ' + self.lib.sqlite3_errmsg(self.db).decode()
            return 'error: more than 10000 rows'
        finally:
            self.lib.sqlite3_finalize(st)


def sqlite(lib_path, want):
    if lib_path == 'system':
        lib_path = ctypes.util.find_library('sqlite3') or 'libsqlite3.so.0'
    db = Lite(lib_path)
    v = db.version()
    print('sqlite %s (%s)' % (v, lib_path))
    failures = []
    if want and v != want:
        failures.append('version %s, expected %s' % (v, want))
    if tuple(int(x) for x in v.split('.')[:2]) < (3, 37):
        failures.append('older than the 3.37 floor')
    checks = [
        ('CREATE TABLE t (id INTEGER PRIMARY KEY, a INTEGER, b TEXT) STRICT', []),
        ("INSERT INTO t (a, b) VALUES (1, 'x'), (NULL, 'y') RETURNING id", [('1',), ('2',)]),
        ('SELECT id FROM t WHERE a IS NULL', [('2',)]),
        ('SELECT count(*) FROM t AS x JOIN t AS y ON x.a IS y.a', [('2',)]),
        ('SELECT ?32766', [('NULL',)]),
    ]
    for sql, expected in checks:
        got = db.query(sql)
        if got != expected:
            failures.append('%s: %r, expected %r' % (sql, got, expected))
    # JSON1 is part of every build from 3.38; at the 3.37 floor it is the optional
    # capability `json1` (03 P1), and the CI's 3.37.2 is built without it.
    json_each = db.query("SELECT value FROM json_each('[3,1,2]') ORDER BY value")
    has_json1 = json_each == [('1',), ('2',), ('3',)]
    print('json1: %s' % ('yes' if has_json1 else 'no (%s)' % json_each))
    if v == '3.37.2':
        if has_json1:
            failures.append('json_each ran, but the floor build must lack JSON1 (03 P1)')
        if db.query('SELECT ?32767') == [('NULL',)]:
            failures.append('?32767 was accepted, but the floor build keeps the default limit of 32,766')
        right = db.query('SELECT 1 FROM t AS x RIGHT JOIN t AS y ON x.id = y.id')
        if not (isinstance(right, str) and right.startswith('error')):
            failures.append('RIGHT JOIN ran, but 3.37.2 lacks it: is this really 3.37.2?')
    elif tuple(int(x) for x in v.split('.')[:2]) >= (3, 38) and not has_json1:
        failures.append('json_each failed, but JSON1 is built in from 3.38: %s' % json_each)
    return failures


def postgres(major):
    psql = shlex.split(os.environ.get('PSQL', 'psql'))

    def q(sql):
        p = subprocess.run(psql + ['-X', '-q', '-A', '-t', '-v', 'ON_ERROR_STOP=1', '-c', sql],
                           capture_output=True, text=True, timeout=60)
        return p.stdout.strip() if p.returncode == 0 else 'error: ' + p.stderr.strip()

    failures = []
    num = q('SHOW server_version_num')
    print('postgres %s (server_version_num %s)' % (q('SHOW server_version'), num))
    if not num.isdigit() or int(num) // 10000 != int(major):
        failures.append('server_version_num %s, expected major %s' % (num, major))
    checks = [
        ('DROP TABLE IF EXISTS smoke_t', ''),
        ('CREATE TABLE smoke_t (id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, a BIGINT, b TEXT)', ''),
        ("INSERT INTO smoke_t (a, b) VALUES (1, 'x'), (NULL, 'y') RETURNING id", '1\n2'),
        ('SELECT count(*) FROM smoke_t AS x JOIN smoke_t AS y ON x.a IS NOT DISTINCT FROM y.a', '2'),
        ('SELECT id FROM smoke_t WHERE a = ANY($$ {1,5} $$::BIGINT[])', '1'),
        ('DROP TABLE smoke_t', ''),
    ]
    for sql, expected in checks:
        got = q(sql)
        if got != expected:
            failures.append('%s: %r, expected %r' % (sql, got, expected))
    return failures


def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ('sqlite', 'postgres'):
        print(__doc__, file=sys.stderr)
        return 2
    if sys.argv[1] == 'sqlite':
        failures = sqlite(sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else None)
    else:
        failures = postgres(sys.argv[2])
    for f in failures:
        print('FAIL ' + f)
    print('smoke %s: %s' % (sys.argv[1], 'FAIL' if failures else 'ok'))
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
