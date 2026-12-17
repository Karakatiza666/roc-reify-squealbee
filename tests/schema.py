#!/usr/bin/env python3
"""The DDL runner of Phase 3 (05 §15: generated DDL creates working tables).

Usage:
  schema.py CASES.jsonl sqlite LIBRARY     LIBRARY is a libsqlite3 shared library, or `system`
  schema.py CASES.jsonl postgres           runs `$PSQL` (default `psql`)
  schema.py CASES.jsonl duckdb             libduckdb v2.0.1 (differential.py, LIBDUCKDB); its
                                           setup is the statements of `Sql.create`
  schema.py CASES.jsonl mysql              MySQL 8.4 (relay_mysql.py); the setup is the
                                           statements of `Sql.create` (03 R151)
  schema.py CASES.jsonl mssql              SQL Server 2022 (relay_mssql.py); the setup is the
                                           statements of `Sql.create` (03 R151)

CASES.jsonl is the output of tests/schema/main.roc: one line per case and
target, with the schema's statements for that target (`setup`, the snapshot
text of 05 §9.1, one statement per line), the case's statements (writes, then
usually a translated read) and what to expect. For each line of this engine's
targets (`postgres`, or `sqlite` and `sqlite+json1`), on a fresh database:

  - the setup runs (SQLite with `PRAGMA foreign_keys = ON`, as every connection
    of the runner will open, 05 §11), then the steps;
  - a case with `expect_objects` passes when the rows of the last step equal
    them (in any order; numbers compare by value, as in differential.py);
  - a case with `refused` passes when every step but the last succeeds and the
    last fails with an error of that kind (a NOT NULL, unique, foreign key or
    CHECK constraint, a type's own range, a column type, or invalid JSON), in
    the engine's words;
  - a `sqlite+json1` case on a library without JSON1 must fail in its setup on
    `json_valid`: that confirms the capability is needed.

With `--snapshot=FILE` (repeatable), each snapshot file (05 §9.1: one
statement per line, such as tests/snapshot/db/postgres/schema.sql) must also create
its tables on a fresh database of this engine.

Every PostgreSQL call has a time limit (differential.py); SQLite reads at most
10,000 rows a step. Prints one line per case; exits 1 on any failure.
"""
import collections
import ctypes.util
import importlib.util
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location('differential', os.path.join(HERE, 'differential.py'))
differential = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(differential)

# What each engine says when it refuses a write, by kind.
REFUSALS = {
    'postgres': {
        'not_null': ['violates not-null constraint'],
        'unique': ['violates unique constraint'],
        'fk': ['violates foreign key constraint'],
        'check': ['violates check constraint'],
        'range': ['out of range', 'violates check constraint', 'numeric field overflow'],
        'type': ['invalid input syntax', 'out of range', 'is of type'],
        'json': ['invalid input syntax for type json'],
        'long': ['value too long for type'],
    },
    'sqlite': {
        'not_null': ['NOT NULL constraint failed'],
        'unique': ['UNIQUE constraint failed'],
        'fk': ['FOREIGN KEY constraint failed'],
        'check': ['CHECK constraint failed'],
        'range': ['CHECK constraint failed'],
        'type': ['cannot store'],
        'json': ['CHECK constraint failed'],
        'long': ['CHECK constraint failed'],
    },
    'duckdb': {
        'not_null': ['NOT NULL constraint failed'],
        'unique': ['Duplicate key', 'duplicate key'],
        'fk': ['foreign key constraint'],
        'check': ['CHECK constraint failed'],
        'range': ['CHECK constraint failed', 'out of range'],
        'type': ['Conversion Error'],
        'json': ['Malformed JSON'],
        'long': ['CHECK constraint failed'],
    },
    # SQL Server: the error numbers (19 §2.8), which differential.Ms puts first.
    'mssql': {
        'not_null': ['515:'],
        'unique': ['2627:', '2601:'],
        'fk': ['547:'],
        'check': ['547:'],
        'range': ['547:', '220:', '8115:', '244:', '248:'],
        'type': ['8114:', '241:', '242:', '245:', '8169:'],
        'json': ['547:'],
        'long': ['2628:', '8152:'],
    },
    # MySQL: the error codes, which differential.My puts first.
    'mysql': {
        'not_null': ['1048:'],
        'unique': ['1062:'],
        'fk': ['1451:', '1452:'],
        'check': ['3819:'],
        'range': ['3819:', '1264:'],
        'type': ['1292:', '1366:', '1265:'],
        'json': ['3140:'],
        'long': ['1406:'],
    },
}


def main():
    snapshots = [a[len('--snapshot='):] for a in sys.argv if a.startswith('--snapshot=')]
    sys.argv = [a for a in sys.argv if not a.startswith('--snapshot=')]
    if len(sys.argv) < 3 or sys.argv[2] not in ('sqlite', 'postgres', 'duckdb', 'mysql', 'mssql') or (sys.argv[2] == 'sqlite' and len(sys.argv) < 4):
        print(__doc__, file=sys.stderr)
        return 2
    cases = [json.loads(l) for l in open(sys.argv[1], encoding='utf8') if l.strip()]
    kind_of_engine = sys.argv[2]
    if kind_of_engine == 'sqlite':
        path = sys.argv[3]
        if path == 'system':
            path = ctypes.util.find_library('sqlite3') or 'libsqlite3.so.0'
        engine = differential.Lite(path)
        label = 'sqlite-%s' % engine.version()
        targets = ('sqlite', 'sqlite+json1')
        json1 = engine.has_json1()
        prelude = 'PRAGMA foreign_keys = ON;\n'
        print('%s (%s), json1: %s' % (label, path, 'yes' if json1 else 'no'))
    elif kind_of_engine == 'duckdb':
        engine = differential.Duck()
        label = 'duckdb-%s' % engine.version()
        targets = ('duckdb',)
        json1 = True
        prelude = ''
        print(label)
    elif kind_of_engine == 'mysql':
        engine = differential.My(raw=True)
        label = 'mysql-%s' % engine.version()
        targets = ('mysql',)
        json1 = True
        prelude = ''
        print(label)
    elif kind_of_engine == 'mssql':
        engine = differential.Ms(raw=True)
        label = 'mssql-%s' % engine.version()
        targets = ('mssql',)
        json1 = True
        prelude = ''
        print(label)
    else:
        engine = differential.Pg()
        label = 'postgres-%s' % engine.version()
        targets = ('postgres',)
        json1 = True
        prelude = ''
        print(label)
    words = REFUSALS[kind_of_engine]
    counts = collections.Counter()
    failed = 0
    for c in cases:
        if c['target'] not in targets:
            continue
        setup = prelude + '\n'.join(x if x.endswith(';') else x + ';' for x in c['setup'])
        steps = [(s['sql'], []) for s in c['steps']]
        kind, ok, detail = 'rows', False, ''
        if any(s.startswith('RENDER ERROR') for s, _ in steps):
            detail = 'render error: %s' % [s for s, _ in steps if s.startswith('RENDER ERROR')]
        elif c['target'] == 'sqlite+json1' and not json1:
            kind = 'needs json1'
            good, got = engine.run_case(setup, [], None)
            ok = not good and 'json_valid' in got
            detail = 'expected the setup to fail on json_valid; got %r' % (got,)
        elif c['refused'] is not None:
            kind = 'refused ' + c['refused']
            good, got = engine.run_case(setup, steps[:-1], None)
            if not good:
                detail = 'the statements before the refused one failed: %s' % got
            else:
                good, got = engine.run_case(setup, steps, None)
                ok = not good and any(w in got for w in words[c['refused']])
                detail = 'expected a refusal (%s); got %s' % (' or '.join(words[c['refused']]), 'success' if good else repr(got))
        else:
            good, got = engine.run_case(setup, steps, None)
            if not good:
                detail = 'engine error: %s' % got
            else:
                want = sorted(differential.object_row(o) for o in c['expect_objects'])
                rows = sorted([differential.canon(x) for x in row] for row in got)
                ok = rows == want
                detail = 'expected %s\n       got      %s' % (want, rows)
        counts[kind.split(' ')[0] + (' ok' if ok else ' FAIL')] += 1
        if not ok:
            failed += 1
        print('%s %-26s %-13s %s' % ('OK  ' if ok else 'FAIL', c['case'], c['target'], kind))
        if not ok:
            print('     ' + detail)
    for path in snapshots:
        text = open(path, encoding='utf8').read()
        good, got = engine.run_case(prelude + text, [], None)
        counts['snapshot' + (' ok' if good else ' FAIL')] += 1
        if not good:
            failed += 1
        print('%s %-40s snapshot' % ('OK  ' if good else 'FAIL', os.path.relpath(path)))
        if not good:
            print('     engine error: %s' % got)
    total = sum(counts.values())
    print('schema %s: %d checks, %d failed (%s)' % (label, total, failed, ', '.join('%s %d' % kv for kv in sorted(counts.items()))))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
