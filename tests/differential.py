#!/usr/bin/env python3
"""The differential runner of Phases 1 and 2 (05 §13.1, §15).

Usage:
  differential.py CASES.jsonl sqlite LIBRARY           LIBRARY is a libsqlite3 shared library, or `system`
  differential.py CASES.jsonl postgres                 runs `$PSQL` (default `psql`)
  differential.py CASES.jsonl duckdb                   libduckdb v2.0.1 through tests/relay_duckdb.py
      (LIBDUCKDB, its sha256 checked; 03 R138): a fresh in-memory database per case
  differential.py CASES.jsonl mysql                    MySQL 8.4 through tests/relay_mysql.py (the container
      of scripts/mysql_local.sh): one session, a fresh database per case
  differential.py CASES.jsonl mssql                    SQL Server 2022 through tests/relay_mssql.py (the
      container of scripts/mssql_local.sh): one session, the database emptied per case
  differential.py CASES.jsonl pgwire BINARY            runs BINARY, the built
      adapters/postgres/tests/differential.roc: the Roc PostgreSQL driver (Phase 10),
      on the server of PGHOST and PGPORT
  --rule=RULE (repeatable) runs only the cases of that rule, such as `polarity`.

CASES.jsonl is the output of tests/differential/main.roc: one line per case and
target, with the finished steps (SQL and slot plan) the renderer produced, the
inputs and extras to bind, a fixture, an optional check query, and the rows
plain Roc expects. For each line of this engine's targets (`postgres`, or
`sqlite` and `sqlite+json1`):

  - a case that expects a render error passes when the renderer refused it with
    that message (nothing runs);
  - any other case runs on a fresh fixture: each step is bound from its plan and
    executed, and the rows of the check query (or of the last step) must equal
    the expected rows (sorted, unless the case is ordered);
  - a `sqlite+json1` case on a library without JSON1 must fail with
    `no such table: json_each`: that confirms the capability is needed;
  - a `sqlite+new` case (JSON1 and `right_join`, SQLite 3.39+) on an older
    library must fail on its RIGHT or FULL JOIN (or on json_each).

A translated case (Phase 2) has `expect_objects` in place of `expect`: one JSON
object per row, as plain Roc encodes the result record. Its values in field-name
order are the row (the translator orders output columns by name); numbers
compare by value, `null` is NULL, `true` and `false` are 1 and 0. The cases of
the rule `numeric` (`Sql.Numeric`) compare as exact text, so the scale counts.

Values compare as text: NULL is `NULL`, booleans are `1` and `0`. Every
PostgreSQL call has a time limit; SQLite reads at most 10,000 rows a step.
Prints one line per case and a summary per rule; exits 1 on any failure.
"""
import collections
import ctypes
import ctypes.util
import json
import os
import shlex
import subprocess
import sys

FIXTURES = {
    'none': '',
    'nulls': """
CREATE TABLE t (id BIGINT PRIMARY KEY, a BIGINT, b BIGINT, c BIGINT NOT NULL);
INSERT INTO t VALUES (1, NULL, NULL, 1), (2, NULL, NULL, 2),
 (3, NULL, 1, 1), (4, NULL, 1, 2), (5, NULL, 2, 1), (6, NULL, 2, 2),
 (7, 1, NULL, 1), (8, 1, NULL, 2), (9, 1, 1, 1), (10, 1, 1, 2), (11, 1, 2, 1), (12, 1, 2, 2),
 (13, 2, NULL, 1), (14, 2, NULL, 2), (15, 2, 1, 1), (16, 2, 1, 2), (17, 2, 2, 1), (18, 2, 2, 2);
""",
    'people': """
CREATE TABLE p (id BIGINT PRIMARY KEY, name TEXT NOT NULL, team BIGINT, score BIGINT NOT NULL);
INSERT INTO p VALUES (1, 'ann', 1, 2), (2, 'bob', 1, 3), (3, 'cy', 2, 10), (4, 'di', NULL, 7), (5, 'ed', 2, 1);
CREATE TABLE vals (x BIGINT);
INSERT INTO vals VALUES (1), (3), (NULL);
CREATE TABLE w (id BIGINT PRIMARY KEY, a BIGINT DEFAULT 7, b TEXT DEFAULT 'd');
INSERT INTO w VALUES (1, 1, 'one'), (2, 2, 'two'), (3, NULL, 'three');
CREATE TABLE tenanted (id BIGINT PRIMARY KEY, tenant BIGINT NOT NULL, name TEXT NOT NULL);
INSERT INTO tenanted VALUES (1, 7, 'x'), (2, 8, 'y'), (3, 7, 'z');
""",
    # Phase 2 (tests/differential/Translated.roc): the same rows as `people_rows`
    # and `team_rows` there.
    'roc': """
CREATE TABLE people (id BIGINT PRIMARY KEY, name TEXT NOT NULL, team BIGINT, score BIGINT NOT NULL, ratio DOUBLE PRECISION NOT NULL, nick TEXT);
INSERT INTO people VALUES (1, 'ann', 1, 2, 0.5, 'a'), (2, 'bob', 1, 3, 1.25, NULL), (3, 'cy', 2, 10, 2.0, ''),
 (4, 'di', NULL, 7, 0.25, 'di'), (5, 'ed', 2, -1, -1.5, NULL), (6, 'Zoë ✓', 3, 1000000000000, 3.75, 'zo'),
 (7, 'ann', 3, 3, 0.0, 'a'), (8, 'ålfa', NULL, 0, 1.0, 'ålfa');
CREATE TABLE teams (id BIGINT PRIMARY KEY, title TEXT NOT NULL, lead BIGINT);
INSERT INTO teams VALUES (1, 'red', 2), (2, 'blue', NULL), (4, 'empty', 1);
CREATE TABLE notes (id BIGINT PRIMARY KEY, person BIGINT NOT NULL, body TEXT NOT NULL, prio BIGINT, done BOOLEAN NOT NULL, weight DOUBLE PRECISION NOT NULL);
INSERT INTO notes VALUES (1, 1, 'first', 2, TRUE, 0.5), (2, 1, 'say "hi"	there', NULL, FALSE, -1.25),
 (3, 3, 'Zoë 日本 🐦', 1, TRUE, 1e20), (4, 1, '', 1, FALSE, 0.0), (5, 6, 'x', NULL, TRUE, 3.75);
CREATE TABLE wide (id BIGINT PRIMARY KEY, small INTEGER NOT NULL, tiny SMALLINT NOT NULL, big BIGINT NOT NULL, f REAL NOT NULL, d NUMERIC(39, 18) NOT NULL);
INSERT INTO wide VALUES (1, -5, 200, 7, 1.5, 0.1), (2, 7, 0, 0, -2.25, 0.2), (3, 0, 250, 9000000000, 0.0, 1.25);
CREATE TABLE dated (id BIGINT PRIMARY KEY, day DATE NOT NULL, clock TIME NOT NULL, at TIMESTAMP NOT NULL, key UUID NOT NULL, seen DATE);
INSERT INTO dated VALUES
 (1, '2024-02-29', '12:34:56.500000', '1970-01-01T00:00:01.000001Z', '0e1a2b3c-4d5e-4f70-8192-a3b4c5d6e7f8', NULL),
 (2, '1999-12-31', '00:00:00.000000', '2038-01-19T03:14:08.000000Z', 'ffffffff-ffff-4fff-bfff-ffffffffffff', '2024-02-29'),
 (3, '0001-01-01', '23:59:59.999999', '1969-12-31T23:59:59.000000Z', '00000000-0000-4000-8000-000000000003', '0001-01-01'),
 (4, '2024-03-01', '12:00:00.000000', '2024-02-29T23:59:59.999999Z', '12345678-9abc-4def-8123-456789abcdef', '2024-03-01');
CREATE TABLE zoned (id BIGINT PRIMARY KEY, at TIMESTAMPTZ NOT NULL, seen TIMESTAMPTZ);
INSERT INTO zoned VALUES
 (1, '2024-02-29 00:00:00+00', NULL),
 (2, '2024-02-29T05:30:00+05:30', '1970-01-01T00:00:00Z'),
 (3, '1969-12-31T23:59:59.999999-01:00', '1969-12-31T23:59:59.999999-01:00'),
 (4, '2038-01-19T03:14:08Z', '2038-01-19T03:14:08Z');
""",
    # Phase 15 (`Sql.Numeric`, PostgreSQL only): the same rows as `amount_rows`
    # in tests/differential/Translated.roc.
    'numeric': """
CREATE TABLE amounts (id BIGINT PRIMARY KEY, a NUMERIC NOT NULL, b NUMERIC NOT NULL, c NUMERIC);
INSERT INTO amounts VALUES (1, '1.50', '2.25', '1.5'), (2, '-0.005', '3', NULL),
 (3, '123456789012345678901234567890123456789012345678901234567890', '0.000000000000000000000000000001', '-7'),
 (4, '-0.00', '0', '0.000'), (5, '2.5', '-2.5', NULL), (6, '-1.005', '1.005', '-1.005'),
 (7, '999999999999999999999.999999999999999999', '-0.15', '1.50');
""",
    # Phase 15 (`Sql.Numeric` on MySQL, 03 R406): the same rows as `my_rows`
    # in tests/differential/SecondCases.roc, each with its column's scale.
    'numeric_mysql': """
CREATE TABLE amounts (id BIGINT PRIMARY KEY, a DECIMAL(30, 3) NOT NULL, b DECIMAL(30, 2) NOT NULL, c DECIMAL(30, 3));
INSERT INTO amounts VALUES (1, 1.500, 2.25, 1.500), (2, -0.005, 3.00, NULL),
 (3, 123456789012345678901234567.891, 0.01, -7.000), (4, 0.000, 0.00, 0.000), (5, 2.500, -2.50, NULL),
 (6, -1.005, 1.01, -1.005), (7, 999999999999999999999999999.999, -0.15, 1.500);
""",
    # Phase 15, DuckDB (package M): `DECIMAL(p, s)` columns, each value with
    # its column's scale; the rows of `dk_rows` in tests/differential/SecondCases.roc.
    'numeric_duckdb': """
CREATE TABLE amounts (id BIGINT PRIMARY KEY, a DECIMAL(20, 3) NOT NULL, b DECIMAL(20, 2) NOT NULL, c DECIMAL(10, 3));
INSERT INTO amounts VALUES (1, '1.500', '2.25', '1.500'), (2, '-0.005', '3.00', NULL),
 (3, '12345678901234567.890', '0.01', '-7.000'), (4, '0.000', '0.00', '0.000'), (5, '2.500', '-2.50', NULL),
 (6, '-1.005', '1.01', '-1.005'), (7, '99999999999999999.999', '-0.15', '1.500');
""",
    # Phase 15, SQL Server (`Def.numeric`, 03 R406): the same rows as
    # `ms_amount_rows` in tests/differential/SecondCases.roc.
    'numeric_mssql': """
CREATE TABLE amounts (id BIGINT PRIMARY KEY, a DECIMAL(20, 3) NOT NULL, b DECIMAL(10, 2) NOT NULL, c DECIMAL(10, 3));
INSERT INTO amounts VALUES (1, 1.500, 2.25, 1.500), (2, -0.005, 3.00, NULL),
 (3, 12345678901234567.890, 0.01, -7.000), (4, 2.500, -2.50, NULL), (5, -1.005, 1.01, -1.005),
 (6, 99999999999999999.999, -0.15, 1.500);
""",
}

SQLITE_ROW, SQLITE_DONE = 100, 101
SQLITE_TRANSIENT = ctypes.c_void_p(-1)
MAX_ROWS = 10000


def norm(x):
    s = 'NULL' if x is None else str(x)
    return {'t': '1', 'f': '0'}.get(s, s)


def canon(x):
    """A cell as comparable text: numbers by value, so `2`, `2.0` and `2e0` agree."""
    if x is None:
        return 'NULL'
    if isinstance(x, bool):
        return '1' if x else '0'
    s = norm(x)
    try:
        return str(int(s))
    except ValueError:
        pass
    try:
        f = float(s)
    except ValueError:
        return s
    if f == int(f) and abs(f) < 2 ** 53:
        return str(int(f))
    return ('%.9f' % f).rstrip('0')


def flat(obj, prefix=''):
    """An object's values by dotted key: `{"a": {"b": 1}}` and `{"a.b": 1}` agree."""
    out = {}
    for k, v in obj.items():
        if isinstance(v, dict):
            out.update(flat(v, prefix + k + '.'))
        else:
            out[prefix + k] = v
    return out


def canon_list(items):
    """A nested list (03 R250) as comparable text: each element an object of
    canonical values by dotted key, an element `{"value": x}` as `x`."""
    out = []
    for x in items:
        if isinstance(x, dict):
            f = flat(x)
            out.append(canon(f['value']) if list(f) == ['value'] else sorted((k, canon(v)) for k, v in f.items()))
        else:
            out.append(canon(x))
    return 'LIST' + json.dumps(out)


def cell_canon(x, want):
    """A cell as `canon`, or a nested list's JSON text where one is expected."""
    if isinstance(want, str) and want.startswith('LIST') and isinstance(x, str):
        try:
            return canon_list(json.loads(x))
        except ValueError:
            return x
    return canon(x)


def object_row(text):
    obj = json.loads(text) if isinstance(text, str) else text
    return [canon_list(obj[k]) if isinstance(obj[k], list) else canon(obj[k]) for k in sorted(obj)]


def bound_values(step, case):
    """The values of a step's placeholders, in order, from its plan."""
    extras = dict((k, v) for k, v in case['extras'])
    out = []
    for i, slot in enumerate(step['plan']):
        if 'input' in slot:
            out.append(case['inputs'][slot['input']])
        elif 'extra' in slot:
            if slot['extra'] not in extras:
                raise KeyError('the value `%s` that a transform asked for was not supplied' % slot['extra'])
            out.append(extras[slot['extra']])
        elif 'pre' in slot and 'values' in step:
            # A dynamic statement (Phase 6): its values were bound before it.
            out.append(step['values'][i])
        else:
            raise KeyError('a Pre slot with no bound values')
    return out


class Lite:
    def __init__(self, path):
        lib = ctypes.CDLL(path)
        vp, ci = ctypes.c_void_p, ctypes.c_int
        lib.sqlite3_libversion.restype = ctypes.c_char_p
        lib.sqlite3_open.argtypes = [ctypes.c_char_p, ctypes.POINTER(vp)]
        lib.sqlite3_close.argtypes = [vp]
        lib.sqlite3_exec.argtypes = [vp, ctypes.c_char_p, vp, vp, vp]
        lib.sqlite3_prepare_v2.argtypes = [vp, ctypes.c_char_p, ci, ctypes.POINTER(vp), vp]
        lib.sqlite3_step.argtypes = [vp]
        lib.sqlite3_finalize.argtypes = [vp]
        lib.sqlite3_bind_int64.argtypes = [vp, ci, ctypes.c_longlong]
        lib.sqlite3_bind_double.argtypes = [vp, ci, ctypes.c_double]
        lib.sqlite3_bind_null.argtypes = [vp, ci]
        lib.sqlite3_bind_text.argtypes = [vp, ci, ctypes.c_char_p, ci, vp]
        lib.sqlite3_bind_blob.argtypes = [vp, ci, ctypes.c_char_p, ci, vp]
        lib.sqlite3_column_count.argtypes = [vp]
        lib.sqlite3_column_type.argtypes = [vp, ci]
        lib.sqlite3_column_text.argtypes = [vp, ci]
        lib.sqlite3_column_text.restype = ctypes.c_char_p
        lib.sqlite3_errmsg.argtypes = [vp]
        lib.sqlite3_errmsg.restype = ctypes.c_char_p
        self.lib = lib

    def version(self):
        return self.lib.sqlite3_libversion().decode()

    def has_json1(self):
        ok, _ = self.run_case('', [("SELECT value FROM json_each('[]')", [])], None)
        return ok

    def bind(self, st, i, v):
        lib = self.lib
        if v is None:
            return lib.sqlite3_bind_null(st, i)
        if isinstance(v, bool):
            return lib.sqlite3_bind_int64(st, i, int(v))
        if isinstance(v, int):
            return lib.sqlite3_bind_int64(st, i, v)
        if isinstance(v, str):
            b = v.encode()
            return lib.sqlite3_bind_text(st, i, b, len(b), SQLITE_TRANSIENT)
        if isinstance(v, list):
            b = json.dumps(v).encode()
            return lib.sqlite3_bind_text(st, i, b, len(b), SQLITE_TRANSIENT)
        if isinstance(v, dict) and 'float' in v:
            return lib.sqlite3_bind_double(st, i, v['float'])
        if isinstance(v, dict) and 'bytes' in v:
            b = bytes(v['bytes'])
            return lib.sqlite3_bind_blob(st, i, b, len(b), SQLITE_TRANSIENT)
        raise ValueError('cannot bind %r' % (v,))

    def run_case(self, fixture, steps, check, all_steps=False):
        """(True, rows of the last statement, or of every statement) or (False, error)."""
        lib = self.lib
        db = ctypes.c_void_p()
        if lib.sqlite3_open(b':memory:', ctypes.byref(db)) != 0:
            return False, 'sqlite3_open failed'
        try:
            if fixture and lib.sqlite3_exec(db, fixture.encode(), None, None, None) != 0:
                return False, 'fixture: ' + lib.sqlite3_errmsg(db).decode()
            stmts = list(steps) + ([(check, [])] if check else [])
            rows = []
            every = []
            for sql, values in stmts:
                st = ctypes.c_void_p()
                if lib.sqlite3_prepare_v2(db, sql.encode(), -1, ctypes.byref(st), None) != 0:
                    return False, lib.sqlite3_errmsg(db).decode()
                try:
                    for i, v in enumerate(values, 1):
                        if self.bind(st, i, v) != 0:
                            return False, 'bind %d: %s' % (i, lib.sqlite3_errmsg(db).decode())
                    rows = []
                    for _ in range(MAX_ROWS):
                        rc = lib.sqlite3_step(st)
                        if rc == SQLITE_ROW:
                            n = lib.sqlite3_column_count(st)
                            rows.append([('NULL' if lib.sqlite3_column_type(st, c) == 5 else lib.sqlite3_column_text(st, c).decode()) for c in range(n)])
                        elif rc == SQLITE_DONE:
                            break
                        else:
                            return False, lib.sqlite3_errmsg(db).decode()
                    else:
                        return False, 'more than %d rows' % MAX_ROWS
                    every += rows
                finally:
                    lib.sqlite3_finalize(st)
            return True, (every if all_steps else rows)
        finally:
            lib.sqlite3_close(db)


def pg_literal(v):
    if v is None:
        return 'NULL'
    if isinstance(v, bool):
        return 'TRUE' if v else 'FALSE'
    if isinstance(v, int):
        return str(v)
    if isinstance(v, str):
        return "'" + v.replace("'", "''") + "'"
    if isinstance(v, list):
        return 'ARRAY[%s]' % ', '.join(pg_literal(x) for x in v) if v else "'{}'"
    if isinstance(v, dict) and 'float' in v:
        return repr(float(v['float']))
    if isinstance(v, dict) and 'bytes' in v:
        return "'\\x%s'" % bytes(v['bytes']).hex()
    raise ValueError('cannot bind %r' % (v,))


class Pg:
    def __init__(self):
        self.psql = shlex.split(os.environ.get('PSQL', 'psql'))

    def version(self):
        ok, rows = self.run_case('', [('SHOW server_version', [])], None)
        return rows[0][0] if ok and rows else '?'

    def run_case(self, fixture, steps, check, all_steps=False):
        """Runs in one transaction that is rolled back, so each case sees a fresh fixture."""
        script = ["SET client_encoding = 'UTF8';", 'BEGIN;', fixture]
        stmts = list(steps) + ([(check, [])] if check else [])
        for k, (sql, values) in enumerate(stmts):
            if k == len(stmts) - 1 or all_steps:
                script.append('\\echo @@RESULT')
            if values:
                script.append('PREPARE s%d AS %s;' % (k, sql))
                script.append('EXECUTE s%d(%s);' % (k, ', '.join(pg_literal(v) for v in values)))
            else:
                script.append(sql + ';')
        script.append('ROLLBACK;')
        try:
            p = subprocess.run(self.psql + ['-X', '-q', '-A', '-t', '-F', '|', '-P', 'null=NULL', '-v', 'ON_ERROR_STOP=1', '-f', '-'],
                               input='\n'.join(script) + '\n', capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            return False, 'time limit'
        if p.returncode != 0:
            err = [l for l in p.stderr.strip().splitlines() if 'ERROR' in l] or p.stderr.strip().splitlines() or ['psql exit %d' % p.returncode]
            return False, err[0]
        out = p.stdout.split('@@RESULT\n', 1)
        lines = out[1].replace('@@RESULT\n', '').splitlines() if len(out) == 2 else []
        return True, [l.split('|') for l in lines if l != '']


def pg_float(f):
    """A float8 as PostgreSQL prints it: the shortest digits, exponent below 1e-4 and from 1e15."""
    import decimal
    if f != f or f in (float('inf'), float('-inf')):
        return {'nan': 'NaN', 'inf': 'Infinity', '-inf': '-Infinity'}[repr(f)]
    if f == 0:
        return '-0' if repr(f).startswith('-') else '0'
    sign, digits, exp = decimal.Decimal(repr(f)).as_tuple()
    digits = list(digits)
    while len(digits) > 1 and digits[-1] == 0:
        digits.pop()
        exp += 1
    point = len(digits) + exp - 1
    text = ''.join(str(d) for d in digits)
    if point < -4 or point >= 15:
        out = text[0] + ('.' + text[1:] if len(text) > 1 else '') + 'e%s%02d' % ('-' if point < 0 else '+', abs(point))
    elif exp >= 0:
        out = text + '0' * exp
    elif point >= 0:
        out = text[:point + 1] + '.' + text[point + 1:]
    else:
        out = '0.' + '0' * (-point - 1) + text
    return ('-' if sign else '') + out


def wire_param(v):
    """A case value as the driver's `Dialect.Param`, in the app's JSON."""
    if v is None:
        return 'Null'
    if isinstance(v, bool):
        return {'Bool': v}
    if isinstance(v, int):
        return {'Int': v}
    if isinstance(v, str):
        return {'Text': v}
    if isinstance(v, list):
        return {'Typed': {'type_name': 'array', 'text': array_text(v)}}
    if isinstance(v, dict) and 'float' in v:
        return {'Real': float(v['float'])}
    if isinstance(v, dict) and 'bytes' in v:
        return {'Bytes': list(v['bytes'])}
    raise ValueError('cannot bind %r' % (v,))


def array_text(v):
    """A list as PostgreSQL's array input text."""
    def one(x):
        if x is None:
            return 'NULL'
        if isinstance(x, bool):
            return 't' if x else 'f'
        if isinstance(x, (int, float)):
            return str(x)
        return '"' + str(x).replace('\\', '\\\\').replace('"', '\\"') + '"'
    return '{' + ','.join(one(x) for x in v) + '}'


def cell_text(c):
    """A `Dialect.Cell` of the driver as psql prints the value."""
    if c == 'Null':
        return 'NULL'
    (tag, v), = c.items()
    if tag == 'Bool':
        return 't' if v else 'f'
    if tag == 'Int':
        return str(v)
    if tag == 'Real':
        return pg_float(float(v))
    if tag == 'Bytes':
        return '\\x' + bytes(v).hex()
    if tag == 'Typed':
        return v['text']
    return v


def duck_fixture(text):
    """A fixture in DuckDB's spelling: DECIMAL has at most 38 digits, and `at`
    is a keyword there, so the column `at` is quoted."""
    return text.replace('NUMERIC(39, 18)', 'DECIMAL(38, 18)').replace(' at TIMESTAMP', ' "at" TIMESTAMP')


def duck_param(v):
    """A case value as the relay binds it: a list is JSON text (`list_param: JsonArray`)."""
    return {'Text': json.dumps(v, ensure_ascii=False)} if isinstance(v, list) else wire_param(v)


class Duck:
    """DuckDB 2.0.1 through libduckdb (the relay's `--lib` mode): one fresh
    in-memory database per case, memory_limit 1GB and 2 threads."""

    def __init__(self):
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import relay_duckdb
        self.m = relay_duckdb
        self.temp = os.path.join(os.environ.get('TMPDIR', '.tmp/tmp'), 'differential-duckdb')
        os.makedirs(self.temp, exist_ok=True)

    def version(self):
        return self.m.library().duckdb_library_version().decode().lstrip('v')

    def run_all(self, setup, statements):
        """(True, the rows of each statement, NULL as None) or (False, error),
        on a fresh in-memory database after the `;`-separated `setup`."""
        db = self.m.LibDb(':memory:', self.temp)
        relay = collections.namedtuple('Stub', 'contend_for')(lambda conn, sql: None)
        conn = self.m.LibConn(relay, 0, db)
        try:
            for x in setup.split(';\n'):
                if x.strip():
                    a = conn.run(x.strip().rstrip(';'), [], False)
                    if 'Server' in a:
                        return False, 'setup: %s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0])
            out = []
            for sql, values in statements:
                a = conn.run(sql.strip().rstrip(';'), [duck_param(v) for v in values], True)
                if 'Server' in a:
                    return False, '%s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0])
                got = a['Reply']['rows']
                if got and [c['name'] for c in got[0]] == ['Count']:
                    got = []
                out.append([[None if c['cell'] == 'Null' else cell_text(c['cell']) for c in row] for row in got])
            return True, out
        finally:
            conn.close()
            db.close()

    def run_case(self, fixture, steps, check, all_steps=False):
        db = self.m.LibDb(':memory:', self.temp)
        relay = collections.namedtuple('Stub', 'contend_for')(lambda conn, sql: None)
        conn = self.m.LibConn(relay, 0, db)
        try:
            stmts = [(x, []) for x in duck_fixture(fixture).split(';\n') if x.strip()]
            first = len(stmts)
            stmts += list(steps) + ([(check, [])] if check else [])
            rows, every = [], []
            for k, (sql, values) in enumerate(stmts):
                a = conn.run(sql.strip().rstrip(';'), [duck_param(v) for v in values], True)
                if 'Server' in a:
                    return False, '%s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0])
                got = a['Reply']['rows']
                # A write with no RETURNING answers one row `Count`: it returns no rows.
                if got and [c['name'] for c in got[0]] == ['Count']:
                    got = []
                rows = [[cell_text(c['cell']) for c in row] for row in got]
                if k >= first:
                    every += rows
            return True, (every if all_steps else rows)
        finally:
            conn.close()
            db.close()


def my_fixture(text):
    """A fixture in MySQL's spelling: no UUID, TIMESTAMPTZ or literal TEXT
    default; `key` is a keyword; times keep microseconds."""
    out = []
    for stmt in text.split(';\n'):
        if 'zoned' in stmt:
            continue
        stmt = (stmt.replace(' key UUID', ' `key` CHAR(36)').replace(' at TIMESTAMP', ' `at` DATETIME(6)')
                .replace(' clock TIME', ' clock TIME(6)').replace(' lead BIGINT', ' `lead` BIGINT').replace("b TEXT DEFAULT 'd'", "b TEXT DEFAULT ('d')"))
        if 'INSERT INTO dated' in stmt:
            stmt = stmt.replace("Z'", "'")
        out.append(stmt)
    return ';\n'.join(out)


def my_param(v):
    """A case value as the relay binds it: a list is JSON text (`list_param: JsonArray`)."""
    return {'Text': json.dumps(v, ensure_ascii=False)} if isinstance(v, list) else wire_param(v)


class My:
    """MySQL 8.4 through the relay's container side: one session, and a fresh
    database `reify_diff` for each case, with the dialect's `on_connect`. With
    `raw`, a case's fixture is the package's MySQL DDL and runs as it is."""

    def __init__(self, raw=False):
        self.raw_fixture = raw
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import relay_mysql
        self.conn = relay_mysql.Conn(None, 0, 'reify_diff', True)
        for x in ("SET time_zone = '+00:00'", "SET NAMES utf8mb4 COLLATE utf8mb4_0900_bin"):
            self.conn.must(x)

    def version(self):
        a = self.conn.raw({'sql': 'SELECT VERSION() AS v', 'params': [], 'returns_rows': True})
        return a['Reply']['rows'][0][0]['cell']['Text']

    def run(self, sql, values):
        return self.conn.raw({'sql': sql.strip().rstrip(';'), 'params': [my_param(v) for v in values], 'returns_rows': True})

    def fresh(self):
        self.conn.must('DROP DATABASE IF EXISTS `reify_diff`')
        self.conn.must('CREATE DATABASE `reify_diff` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_bin')
        self.conn.must('USE `reify_diff`')

    def run_all(self, setup, statements):
        """(True, the rows of each statement, NULL as None) or (False, error),
        on a fresh database after the `;`-separated `setup` (tests/writes.py)."""
        self.fresh()
        for x in setup.split(';\n'):
            if x.strip():
                a = self.run(x, [])
                if 'Server' in a:
                    return False, 'setup: %s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0])
        out = []
        for sql, values in statements:
            a = self.run(sql, values)
            if 'Server' in a:
                return False, '%s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0])
            out.append([[None if c['cell'] == 'Null' else cell_text(c['cell']) for c in row] for row in a['Reply']['rows']])
        return True, out

    def run_case(self, fixture, steps, check, all_steps=False):
        self.conn.must('DROP DATABASE IF EXISTS `reify_diff`')
        self.conn.must('CREATE DATABASE `reify_diff` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_bin')
        self.conn.must('USE `reify_diff`')
        stmts = [(x, []) for x in (fixture if self.raw_fixture else my_fixture(fixture)).split(';\n') if x.strip()]
        first = len(stmts)
        stmts += list(steps) + ([(check, [])] if check else [])
        rows, every = [], []
        for k, (sql, values) in enumerate(stmts):
            a = self.run(sql, values)
            if 'Server' in a:
                return False, '%s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0])
            rows = [[cell_text(c['cell']) for c in row] for row in a['Reply']['rows']]
            if k >= first:
                every += rows
        return True, (every if all_steps else rows)


def ms_fixture(text):
    """A fixture in SQL Server's spelling (19 §2.5): binary-collated NVARCHAR
    text, N'..' literals, DATETIME2(6), TIME(6), CHAR(36) UUIDs, FLOAT for
    DOUBLE PRECISION, DECIMAL(38, 18); no TIMESTAMPTZ; `key` is a keyword."""
    import re
    out = []
    for stmt in text.split(';\n'):
        if 'zoned' in stmt:
            continue
        stmt = (stmt.replace(' TEXT', ' NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2').replace(' key UUID', ' [key] CHAR(36) COLLATE Latin1_General_100_BIN2')
                .replace(' at TIMESTAMP', ' at DATETIME2(6)').replace(' clock TIME', ' clock TIME(6)').replace('DOUBLE PRECISION', 'FLOAT')
                .replace('NUMERIC(39, 18)', 'DECIMAL(38, 18)').replace(' BOOLEAN', ' BIT'))
        if 'INSERT INTO notes' in stmt:
            stmt = stmt.replace(', TRUE,', ', 1,').replace(', FALSE,', ', 0,')
        stmt = re.sub(r"'([^']*)'", r"N'\1'", stmt)
        out.append(stmt)
    return ';\n'.join(out)


# Every table, view and sequence of every schema, then the schemas a case
# made (03 R402): the user schemas are those above `sys` and below the roles.
MS_CLEAR = ("DECLARE @s NVARCHAR(MAX) = N''; "
            "SELECT @s = @s + N'ALTER TABLE ' + QUOTENAME(OBJECT_SCHEMA_NAME(parent_object_id)) + N'.' + QUOTENAME(OBJECT_NAME(parent_object_id)) + N' DROP CONSTRAINT ' + QUOTENAME(name) + N'; ' FROM sys.foreign_keys; "
            "SELECT @s = @s + N'DROP VIEW ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name) + N'; ' FROM sys.views WHERE is_ms_shipped = 0; "
            "SELECT @s = @s + N'DROP TABLE ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name) + N'; ' FROM sys.tables WHERE is_ms_shipped = 0; "
            "SELECT @s = @s + N'DROP SEQUENCE ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name) + N'; ' FROM sys.sequences; "
            "SELECT @s = @s + N'DROP SCHEMA ' + QUOTENAME(name) + N'; ' FROM sys.schemas WHERE schema_id > 4 AND schema_id < 16384; "
            "EXEC (@s);")


class Ms:
    """SQL Server 2022 through the relay's container side: one session in the
    database `reify_diff`, emptied before each case. With `raw`, a case's
    fixture is the package's SQL Server DDL and runs as it is."""

    def __init__(self, raw=False):
        self.raw_fixture = raw
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import relay_mssql
        self.conn = relay_mssql.Conn(None, 0, 'reify_diff', True)

    def version(self):
        a = self.run("SELECT CAST(SERVERPROPERTY('ProductVersion') AS NVARCHAR(128)) AS v", [])
        return a['Reply']['rows'][0][0]['cell']['Text']

    def run(self, sql, values):
        return self.conn.execute({'sql': sql.strip(), 'params': [my_param(v) for v in values], 'columns': [], 'returns_rows': True})

    def fresh(self):
        if self.conn.in_transaction():
            self.conn.execute({'sql': 'ROLLBACK', 'params': [], 'columns': [], 'returns_rows': False})
        a = self.conn.execute({'sql': MS_CLEAR, 'params': [], 'columns': [], 'returns_rows': False})
        if 'Server' in a:
            raise RuntimeError(a['Server']['message'])

    def run_all(self, setup, statements):
        """As `My.run_all` (tests/writes.py)."""
        self.fresh()
        for x in setup.split(';\n'):
            if x.strip():
                a = self.conn.execute({'sql': x.strip(), 'params': [], 'columns': [], 'returns_rows': False})
                if 'Server' in a:
                    return False, 'setup: %s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0])
        out = []
        for sql, values in statements:
            a = self.run(sql, values)
            if 'Server' in a:
                return False, '%s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0])
            out.append([[None if c['cell'] == 'Null' else cell_text(c['cell']) for c in row] for row in a['Reply']['rows']])
        return True, out

    def run_case(self, fixture, steps, check, all_steps=False):
        self.fresh()
        setup = [x for x in (fixture if self.raw_fixture else ms_fixture(fixture)).split(';\n') if x.strip()]
        for x in setup:
            a = self.conn.execute({'sql': x.strip(), 'params': [], 'columns': [], 'returns_rows': False})
            if 'Server' in a:
                return False, 'setup: %s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0])
        rows, every = [], []
        for sql, values in list(steps) + ([(check, [])] if check else []):
            a = self.run(sql, values)
            if 'Server' in a:
                return False, '%s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0])
            rows = [[cell_text(c['cell']) for c in row] for row in a['Reply']['rows']]
            every += rows
        return True, (every if all_steps else rows)


class Wire:
    """The Roc driver: one process, one session, one case per line."""

    def __init__(self, binary):
        self.app = subprocess.Popen([binary], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def version(self):
        ok, rows = self.run_case('', [('SHOW server_version', [])], None)
        return rows[0][0] if ok and rows else '?'

    def run_case(self, fixture, steps, check, all_steps=False):
        stmts = [(x, []) for x in fixture.split(';\n') if x.strip()] + list(steps) + ([(check, [])] if check else [])
        first = len(stmts) - len(steps) - (1 if check else 0)
        keep = list(range(first, len(stmts))) if all_steps else [len(stmts) - 1]
        line = json.dumps({'stmts': [{'sql': q, 'params': [wire_param(v) for v in vs]} for q, vs in stmts], 'keep': keep})
        self.app.stdin.write(line + '\n')
        self.app.stdin.flush()
        answer = self.app.stdout.readline()
        if not answer:
            return False, 'the driver app ended'
        a = json.loads(answer)
        if 'Failed' in a:
            return False, a['Failed']
        return True, [[cell_text(c) for c in row] for row in a['Rows']]

    def close(self):
        self.app.stdin.close()
        self.app.wait(timeout=60)


def main():
    only = [a[len('--rule='):] for a in sys.argv if a.startswith('--rule=')]
    sys.argv = [a for a in sys.argv if not a.startswith('--rule=')]
    if len(sys.argv) < 3 or sys.argv[2] not in ('sqlite', 'postgres', 'pgwire', 'duckdb', 'mysql', 'mssql') or (sys.argv[2] in ('sqlite', 'pgwire') and len(sys.argv) < 4):
        print(__doc__, file=sys.stderr)
        return 2
    cases = [json.loads(l) for l in open(sys.argv[1], encoding='utf8') if l.strip()]
    if only:
        cases = [c for c in cases if c['rule'] in only]
    if sys.argv[2] == 'sqlite':
        path = sys.argv[3]
        if path == 'system':
            path = ctypes.util.find_library('sqlite3') or 'libsqlite3.so.0'
        engine = Lite(path)
        label = 'sqlite-%s' % engine.version()
        targets = ('sqlite', 'sqlite+json1', 'sqlite+new')
        json1 = engine.has_json1()
        v = tuple(int(x) for x in engine.version().split('.')[:2])
        new = json1 and v >= (3, 39)
        print('%s (%s), json1: %s' % (label, path, 'yes' if json1 else 'no'))
    elif sys.argv[2] == 'duckdb':
        engine = Duck()
        label = 'duckdb-%s' % engine.version()
        targets = ('duckdb',)
        json1 = new = True
        print(label)
    elif sys.argv[2] == 'mysql':
        engine = My()
        label = 'mysql-%s' % engine.version()
        targets = ('mysql',)
        json1 = new = True
        print(label)
    elif sys.argv[2] == 'mssql':
        engine = Ms()
        label = 'mssql-%s' % engine.version()
        targets = ('mssql',)
        json1 = new = True
        print(label)
    elif sys.argv[2] == 'pgwire':
        engine = Wire(sys.argv[3])
        label = 'postgres-%s-roc-driver' % engine.version()
        targets = ('postgres',)
        json1 = new = True
        print(label)
    else:
        engine = Pg()
        label = 'postgres-%s' % engine.version()
        targets = ('postgres',)
        json1 = new = True
        print(label)
    by_rule = collections.OrderedDict()
    failed = 0
    for c in cases:
        if c['target'] not in targets:
            continue
        kind, ok, detail = 'run', False, ''
        if c['expect_error'] is not None:
            kind = 'refused'
            ok = c['render_error'] is not None and c['expect_error'] in c['render_error']
            detail = 'render error %r, expected one containing %r' % (c['render_error'], c['expect_error'])
        elif c['render_error'] is not None:
            detail = 'render error: %s' % c['render_error']
        else:
            try:
                steps = [(s['sql'], bound_values(s, c)) for s in c['steps']]
            except KeyError as e:
                steps, detail = None, 'bind: %s' % e
            if steps is not None:
                good, got = engine.run_case(FIXTURES[c['fixture']], steps, c['check'], c.get('all_steps', False))
                if c['target'] == 'sqlite+json1' and not json1:
                    kind = 'needs json1'
                    ok = not good and ('json_each' in got or 'json_' in got)
                    detail = 'expected the library to lack json_each; got %r' % (got,)
                elif c['target'] == 'sqlite+new' and not new:
                    kind = 'needs 3.39'
                    ok = not good and ('RIGHT' in got or 'json_each' in got)
                    detail = 'expected the library to refuse RIGHT/FULL JOIN; got %r' % (got,)
                elif not good:
                    detail = 'engine error: %s' % got
                else:
                    if c['rule'] == 'numeric':
                        # `Sql.Numeric` (03 R298): exact text, so the scale counts.
                        want = [[norm(o[k]) for k in sorted(o)] for o in (x if isinstance(x, dict) else json.loads(x) for x in c['expect_objects'])]
                        got = [[norm(x) for x in row] for row in got]
                    elif 'expect_objects' in c:
                        want = [object_row(o) for o in c['expect_objects']]
                        shape = want[0] if want else []
                        got = [[cell_canon(x, shape[i] if i < len(shape) else None) for i, x in enumerate(row)] for row in got]
                    else:
                        want = [[norm(x) for x in row] for row in c['expect']]
                        got = [[norm(x) for x in row] for row in got]
                    if not c['ordered']:
                        want, got = sorted(want), sorted(got)
                    ok = got == want
                    detail = 'expected %s\n       got      %s' % (want, got)
        r = by_rule.setdefault(c['rule'], collections.Counter())
        r[kind + (' ok' if ok else ' FAIL')] += 1
        if not ok:
            failed += 1
        sql = ' ; '.join(s['sql'] for s in c['steps'])[:150]
        print('%s %-28s %-12s %-12s %s' % ('OK  ' if ok else 'FAIL', c['case'], c['target'], kind, sql))
        if not ok:
            print('     ' + detail)
    print('--- %s: by rule' % label)
    for rule, counts in by_rule.items():
        print('  %-28s %s' % (rule, ', '.join('%s %d' % kv for kv in sorted(counts.items()))))
    total = sum(sum(c.values()) for c in by_rule.values())
    print('differential %s: %d checks, %d failed' % (label, total, failed))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
