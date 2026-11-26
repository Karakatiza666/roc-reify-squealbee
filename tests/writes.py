#!/usr/bin/env python3
"""The write runner of Phase 5 (05 §15: differential tests for writes).

Usage:
  writes.py CASES.jsonl sqlite LIBRARY     LIBRARY is a libsqlite3 shared library, or `system`
  writes.py CASES.jsonl postgres           runs `$PSQL` (default `psql`)
  writes.py CASES.jsonl duckdb           libduckdb v2.0.1 (differential.py, LIBDUCKDB)
  writes.py CASES.jsonl mysql              MySQL 8.4 (relay_mysql.py: the container of scripts/mysql_local.sh)
  writes.py CASES.jsonl mssql              SQL Server 2022 (relay_mssql.py: the container of scripts/mssql_local.sh)
  writes.py CASES.jsonl pgvector           the same, for the target `postgres+pgvector`
                                           (a server with the extension `vector`)

CASES.jsonl is the output of tests/writes/main.roc: one line per case and
target, with the schema's statements (the package's DDL, `setup`), the seed
rows (`seed`, plain SQL), the case's writes as the steps `run!` would send
(each with the values it binds), and a translated read of the table
afterwards (`check`). For each line of this engine's targets (`postgres`,
or `sqlite` and `sqlite+json1`), on a fresh database (SQLite with
`PRAGMA foreign_keys = ON`, as the runner opens a connection; PostgreSQL in a
transaction that is rolled back):

  - the rows that the steps of the last write return (`RETURNING`, the steps'
    rows in order) must equal `returning`, in order when `ordered`;
  - the rows of the check read must equal `expect_objects`, in any order;
  - a case with `fails` (03 R147): its last write must fail with the
    repeated-key error, on the engine (PostgreSQL 21000, the SQLite guard's
    `integer overflow`, 03 R168) or before it
    (the package's `Unsupported`, a RENDER ERROR line; also the refusal of
    an upsert split into statements, 03 R176), and the check read
    after the writes before it must equal `expect_objects` (nothing kept);
  - a `sqlite+json1` case on a library without JSON1 must fail in its setup on
    `json_valid` (the package's DDL of a `Sql.JsonOf` column): that confirms
    the capability is needed.

Rows compare as in differential.py: values in field-name order (the
translator orders output and RETURNING columns by name), numbers by value,
NULL as `null`; a JSON object or array compares as JSON. Every PostgreSQL call has a time limit; SQLite reads at most
10,000 rows a step. Prints one line per case; exits 1 on any failure.
"""
import collections
import ctypes
import ctypes.util
import importlib.util
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location('differential', os.path.join(HERE, 'differential.py'))
differential = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(differential)

MAX_ROWS = 10000

# The repeated-key errors (03 R147): PostgreSQL's 21000, the package's
# refusal (the text of the DuckDB guard of 03 R136), and the SQLite guard's
# overflow (03 R168).
# The `NoForm` of a `DO UPDATE` whose rows become more than one statement (03 R176).
REPEATED_KEY = ('cannot affect row a second time', 'would change one row twice', 'integer overflow',
                'become more than one statement',
                # SQL Server (19 G29): a MERGE that updates one row twice (8672), or inserts one key twice (2627).
                'attempted to UPDATE or DELETE the same row more than once', 'Violation of UNIQUE KEY constraint')


def lite_run(engine, setup, statements):
    """(True, rows of each statement) or (False, error), on a fresh in-memory database."""
    lib = engine.lib
    db = ctypes.c_void_p()
    if lib.sqlite3_open(b':memory:', ctypes.byref(db)) != 0:
        return False, 'sqlite3_open failed'
    try:
        if lib.sqlite3_exec(db, setup.encode(), None, None, None) != 0:
            return False, 'setup: ' + lib.sqlite3_errmsg(db).decode()
        out = []
        for sql, values in statements:
            st = ctypes.c_void_p()
            if lib.sqlite3_prepare_v2(db, sql.encode(), -1, ctypes.byref(st), None) != 0:
                return False, lib.sqlite3_errmsg(db).decode()
            try:
                for i, v in enumerate(values, 1):
                    if engine.bind(st, i, v) != 0:
                        return False, 'bind %d: %s' % (i, lib.sqlite3_errmsg(db).decode())
                rows = []
                for _ in range(MAX_ROWS):
                    rc = lib.sqlite3_step(st)
                    if rc == differential.SQLITE_ROW:
                        n = lib.sqlite3_column_count(st)
                        rows.append([(None if lib.sqlite3_column_type(st, c) == 5 else lib.sqlite3_column_text(st, c).decode()) for c in range(n)])
                    elif rc == differential.SQLITE_DONE:
                        break
                    else:
                        return False, lib.sqlite3_errmsg(db).decode()
                else:
                    return False, 'more than %d rows' % MAX_ROWS
                out.append(rows)
            finally:
                lib.sqlite3_finalize(st)
        return True, out
    finally:
        lib.sqlite3_close(db)


def pg_run(pg, setup, statements):
    """(True, rows of each statement) or (False, error), in one transaction that is rolled back."""
    script = ["SET client_encoding = 'UTF8';", 'BEGIN;', setup]
    for k, (sql, values) in enumerate(statements):
        script.append('\\echo @@STEP')
        if values:
            script.append('PREPARE s%d AS %s;' % (k, sql))
            script.append('EXECUTE s%d(%s);' % (k, ', '.join(differential.pg_literal(v) for v in values)))
        else:
            script.append(sql + ';')
    script.append('\\echo @@END')
    script.append('ROLLBACK;')
    try:
        p = subprocess.run(pg.psql + ['-X', '-q', '-A', '-t', '-F', '\x1f', '-P', 'null=@@NULL', '-v', 'ON_ERROR_STOP=1', '-f', '-'],
                           input='\n'.join(script) + '\n', capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        return False, 'time limit'
    if p.returncode != 0:
        err = [l for l in p.stderr.strip().splitlines() if 'ERROR' in l] or p.stderr.strip().splitlines() or ['psql exit %d' % p.returncode]
        return False, err[0]
    chunks = p.stdout.split('@@STEP\n')[1:]
    out = []
    for chunk in chunks:
        chunk = chunk.split('@@END\n')[0]
        out.append([[None if x == '@@NULL' else x for x in l.split('\x1f')] for l in chunk.splitlines() if l != ''])
    return True, out


def canon_cell(x):
    """A cell as differential.canon has it; a JSON object or array as its
    compact text with sorted keys, since PostgreSQL's JSONB text spaces and
    orders it otherwise than the text the package binds."""
    if isinstance(x, str) and x[:1] in ('{', '['):
        try:
            return json.dumps(json.loads(x), sort_keys=True, separators=(',', ':'), ensure_ascii=False)
        except ValueError:
            pass
    return differential.canon(x)


def canon_rows(rows):
    return [[canon_cell(x) for x in row] for row in rows]


def object_row(text):
    obj = json.loads(text) if isinstance(text, str) else text
    return [canon_cell(obj[k]) for k in sorted(obj)]


def main():
    if len(sys.argv) < 3 or sys.argv[2] not in ('sqlite', 'postgres', 'pgvector', 'duckdb', 'mysql', 'mssql') or (sys.argv[2] == 'sqlite' and len(sys.argv) < 4):
        print(__doc__, file=sys.stderr)
        return 2
    cases = [json.loads(l) for l in open(sys.argv[1], encoding='utf8') if l.strip()]
    if sys.argv[2] == 'sqlite':
        path = sys.argv[3]
        if path == 'system':
            path = ctypes.util.find_library('sqlite3') or 'libsqlite3.so.0'
        engine = differential.Lite(path)
        label = 'sqlite-%s' % engine.version()
        targets = ('sqlite', 'sqlite+json1')
        json1 = engine.has_json1()
        prelude = 'PRAGMA foreign_keys = ON;\n'
        run = lambda setup, statements: lite_run(engine, setup, statements)
        print('%s (%s), json1: %s' % (label, path, 'yes' if json1 else 'no'))
    elif sys.argv[2] == 'duckdb':
        engine = differential.Duck()
        label = 'duckdb-%s' % engine.version()
        targets = ('duckdb',)
        json1 = True
        prelude = ''
        run = engine.run_all
        print(label)
    elif sys.argv[2] == 'mysql':
        engine = differential.My()
        label = 'mysql-%s' % engine.version()
        targets = ('mysql',)
        json1 = True
        prelude = ''
        run = engine.run_all
        print(label)
    elif sys.argv[2] == 'mssql':
        engine = differential.Ms()
        label = 'mssql-%s' % engine.version()
        targets = ('mssql',)
        json1 = True
        prelude = ''
        run = engine.run_all
        print(label)
    else:
        engine = differential.Pg()
        label = 'postgres-%s' % engine.version()
        targets = ('postgres+pgvector',) if sys.argv[2] == 'pgvector' else ('postgres',)
        json1 = True
        prelude = ''
        run = lambda setup, statements: pg_run(engine, setup, statements)
        print(label)
    by_shape = collections.OrderedDict()
    failed = 0
    for c in cases:
        if c['target'] not in targets:
            continue
        setup = prelude + ''.join(x.rstrip().rstrip(';') + ';\n' for x in c['setup'] + c['seed'])
        writes = [[(s['sql'], s['params']) for s in w] for w in c['writes']]
        check = [(s['sql'], s['params']) for s in c['check']]
        statements = [s for w in writes for s in w] + check
        ok, detail = False, ''
        if c.get('fails'):
            before = [s for w in writes[:-1] for s in w]
            last = writes[-1] if writes else []
            errors = [s for s, _ in last if s.startswith('RENDER ERROR')]
            if errors:
                err = errors[0]
            else:
                good, got = run(setup, before + last)
                err = None if good else got
            if err is None:
                detail = 'expected the repeated-key error; the write succeeded'
            elif not any(t in err for t in REPEATED_KEY):
                detail = 'expected the repeated-key error; got %s' % err
            else:
                # Nothing kept: the statement failed as a whole, or was never sent.
                good, got = run(setup, before + check)
                if not good:
                    detail = 'engine error in the check: %s' % got
                else:
                    want = sorted(object_row(o) for o in c['expect_objects'])
                    have = sorted(canon_rows(got[-1]))
                    ok = want == have
                    detail = '' if ok else 'table expected %s\n       got      %s' % (want, have)
        elif any(s.startswith('RENDER ERROR') for s, _ in statements):
            detail = 'render error: %s' % [s for s, _ in statements if s.startswith('RENDER ERROR')]
        elif c['target'] == 'sqlite+json1' and not json1:
            # The package's DDL of a JSON column calls json_valid: without
            # JSON1 the setup fails, which confirms the capability is needed.
            good, got = run(setup, [])
            ok = not good and 'json_valid' in got
            detail = 'expected the setup to fail on json_valid; got %r' % (got,)
        else:
            good, got = run(setup, statements)
            if not good:
                detail = 'engine error: %s' % got
            else:
                last = len(writes[-1]) if writes else 0
                first_of_last = len(statements) - len(check) - last
                returned = [row for rows in got[first_of_last:first_of_last + last] for row in rows]
                table = got[-1] if check else []
                ok = True
                if c['returning'] is not None:
                    want = [object_row(o) for o in c['returning']]
                    have = canon_rows(returned)
                    if not c['ordered']:
                        want, have = sorted(want), sorted(have)
                    if want != have:
                        ok = False
                        detail += 'RETURNING expected %s\n       got      %s\n     ' % (want, have)
                want = sorted(object_row(o) for o in c['expect_objects'])
                have = sorted(canon_rows(table))
                if want != have:
                    ok = False
                    detail += 'table expected %s\n       got      %s' % (want, have)
        counts = by_shape.setdefault(c['shape'], collections.Counter())
        counts['ok' if ok else 'FAIL'] += 1
        if not ok:
            failed += 1
        steps = sum(len(w) for w in writes)
        needs = ', needs json1: the setup fails' if c['target'] == 'sqlite+json1' and not json1 else ''
        print('%s %-26s %-13s %d statement%s%s' % ('OK  ' if ok else 'FAIL', c['case'], c['shape'], steps, '' if steps == 1 else 's', needs))
        if not ok:
            print('     ' + detail)
    print('--- %s: by shape' % label)
    for shape, counts in by_shape.items():
        print('  %-14s %s' % (shape, ', '.join('%s %d' % kv for kv in sorted(counts.items()))))
    total = sum(sum(c.values()) for c in by_shape.values())
    print('writes %s: %d checks, %d failed' % (label, total, failed))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
