#!/usr/bin/env python3
"""A smoke test of one engine relay of Phase 12.0 (19 §5.1, 03 R109).

Usage: relay_smoke.py mysql | mssql | duckdb | duckdb-lib

`duckdb-lib` is the relay's `--lib` mode (libduckdb, 03 R138).

Sends a fixed script through the relay's `answer` (the same path as the pipe
mode of a Roc app) and checks each answer: a table, an insert with every
`Param` kind (NULL, empty text, Unicode, the bytes 0 to 255), rows with NULL,
a unique violation and its error code, BEGIN and ROLLBACK, the busy guard,
and a wrong number of parameters. Prints one line per step; exits 1 if a
step fails. The engine must be running (scripts/relay_smoke.sh starts it).
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

UNICODE = 'aé€\U0001F600 \'"\\\n\tz'
BYTES = list(range(256))

# Per engine: placeholders, DDL, transaction words, the unique code, and the
# cell a Bool column gives back.
ENGINES = {
    'mysql': {
        'ph': lambda i, t: '?',
        'ddl': 'CREATE TABLE smoke (id BIGINT PRIMARY KEY, s LONGTEXT COLLATE utf8mb4_0900_bin, e VARCHAR(10) COLLATE utf8mb4_0900_bin, '
               'b LONGBLOB, f DOUBLE, ok TINYINT CHECK (ok IN (0, 1)), n BIGINT)',
        'begin': 'START TRANSACTION',
        'unique': '1062',
        'true': {'Int': 1},
        'wrong_params': '1210',
    },
    'mssql': {
        # A NULL parameter is declared NVARCHAR(1) (19 G21), which does not
        # convert to VARBINARY by itself (error 257), so a bytes slot is cast
        # (20 Q-12.0.3).
        'ph': lambda i, t: 'CAST(@p%d AS VARBINARY(MAX))' % i if t == 'BLOB' else '@p%d' % i,
        'ddl': 'CREATE TABLE smoke (id BIGINT PRIMARY KEY, s NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2, e NVARCHAR(10) COLLATE Latin1_General_100_BIN2, '
               'b VARBINARY(MAX), f FLOAT, ok BIT, n BIGINT)',
        'begin': 'BEGIN TRANSACTION',
        'unique': '2627',
        'true': {'Bool': True},
        'wrong_params': 'relay-params',
    },
    'duckdb': {
        'ph': lambda i, t: '$%d::%s' % (i, t),
        'ddl': 'CREATE TABLE smoke (id BIGINT PRIMARY KEY, s VARCHAR, e VARCHAR, b BLOB, f DOUBLE, ok BOOLEAN, n BIGINT)',
        'begin': 'BEGIN TRANSACTION',
        'unique': 'Constraint Error',
        'true': {'Bool': True},
        'wrong_params': 'Invalid Input Error',
    },
}


def req(sql, params=(), rows=False, conn=None, pinned=True):
    r = {'sql': sql, 'params': list(params), 'columns': [], 'returns_rows': rows}
    return r if conn is None else {'conn': conn, 'pinned': pinned, 'request': r}


def rows_of(a):
    return [[c['cell'] for c in row] for row in a['Reply']['rows']]


def script(e):
    ph = e['ph']
    types = ['BIGINT', 'VARCHAR', 'VARCHAR', 'BLOB', 'DOUBLE', 'BOOLEAN', 'BIGINT']
    insert = 'INSERT INTO smoke (id, s, e, b, f, ok, n) VALUES (%s)' % ', '.join(ph(i, t) for i, t in enumerate(types, 1))
    select = 'SELECT id, s, e, b, f, ok, n FROM smoke ORDER BY id'
    row1 = [{'Int': 1}, {'Text': UNICODE}, {'Text': ''}, {'Bytes': BYTES}, {'Real': 0.1}, {'Bool': True}, {'Int': -9223372036854775808}]
    row2 = [{'Int': 2}, 'Null', 'Null', 'Null', 'Null', 'Null', 'Null']
    want1 = [{'Int': 1}, {'Text': UNICODE}, {'Text': ''}, {'Bytes': BYTES}, {'Real': 0.1}, e['true'], {'Int': -9223372036854775808}]
    return [
        ('create a table', req(e['ddl']), lambda a: 'Reply' in a),
        ('insert with every Param kind', req(insert, row1), lambda a: a['Reply']['affected'] == 1),
        ('insert NULLs', req(insert, row2), lambda a: a['Reply']['affected'] == 1),
        ('select rows with NULL', req(select, rows=True), lambda a: rows_of(a) == [want1, row2]),
        ('column names', req(select, rows=True), lambda a: [c['name'] for c in a['Reply']['rows'][0]] == ['id', 's', 'e', 'b', 'f', 'ok', 'n']),
        ('select with a parameter', req('SELECT id FROM smoke WHERE id = %s' % ph(1, 'BIGINT'), [{'Int': 2}], rows=True), lambda a: rows_of(a) == [[{'Int': 2}]]),
        ('no rows', req('SELECT id FROM smoke WHERE id = %s' % ph(1, 'BIGINT'), [{'Int': 99}], rows=True), lambda a: rows_of(a) == []),
        ('unique violation', req(insert, row2), lambda a: a.get('Server', {}).get('code') == e['unique']),
        ('wrong number of parameters', req('SELECT %s AS a, %s AS b' % (ph(1, 'BIGINT'), ph(2, 'BIGINT')), [{'Int': 1}], rows=True),
         lambda a: a.get('Server', {}).get('code') == e['wrong_params']),
        ('update count', req('UPDATE smoke SET n = 5'), lambda a: a['Reply']['affected'] == 2),
        ('begin', req(e['begin'], conn=1, pinned=False), lambda a: 'Reply' in a),
        ('write inside the transaction', req('DELETE FROM smoke', conn=1), lambda a: 'Reply' in a),
        ('busy guard (unpinned request inside a transaction)', req('SELECT 1 AS x', rows=True, conn=1, pinned=False), lambda a: a == 'InTransaction'),
        ('pinned request inside the transaction', req('SELECT COUNT(*) AS c FROM smoke', rows=True, conn=1), lambda a: rows_of(a) == [[{'Int': 0}]]),
        ('rollback', req('ROLLBACK', conn=1), lambda a: 'Reply' in a),
        ('the rollback kept the rows', req('SELECT COUNT(*) AS c FROM smoke', rows=True, conn=1, pinned=False), lambda a: rows_of(a) == [[{'Int': 2}]]),
    ]


def duckdb_steps(lib):
    """DuckDB only: UUID and TIMESTAMPTZ cells (the value API of `--lib` gives
    them as empty text, so the relay reads such a result by data chunks), and
    the second connection of a database: in the CLI mode a second process,
    which DuckDB refuses (it cannot set the file's lock), in `--lib` a second
    connection of one process."""
    cells = 'SELECT CAST(%s AS UUID) AS u, CAST(%s AS TIMESTAMPTZ) AS z, %s AS s'
    params = [{'Text': 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'}, {'Text': '1969-12-31 22:59:59.999999-01'}, {'Text': 'a text longer than twelve bytes'}]
    want = [[{'Text': 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'}, {'Text': '1969-12-31 23:59:59.999999+00'}, {'Text': 'a text longer than twelve bytes'}]]
    second = (lambda a: 'Reply' in a) if lib else (lambda a: a['Server']['code'] == 'IO Error' and 'lock' in a['Server']['message'])
    return [
        ('UUID and TIMESTAMPTZ cells', {'conn': 1, 'pinned': False, 'request': req(cells % ('$1', '$2', '$3'), params, rows=True)}, lambda a: rows_of(a) == want),
        ('a second connection of the database: %s' % ('a second connection of one process' if lib else 'a second process is refused'),
         {'conn': 2, 'pinned': False, 'request': req('SELECT 1 AS x', rows=True)}, second),
    ]


def main():
    if len(sys.argv) != 2 or sys.argv[1].replace('-lib', '') not in ENGINES:
        print(__doc__)
        return 2
    engine = sys.argv[1].replace('-lib', '')
    if engine == 'mysql':
        import relay_mysql as m
        relay = m.MysqlRelay()
    elif engine == 'mssql':
        import relay_mssql as m
        relay = m.MssqlRelay()
    else:
        import relay_duckdb as m
        relay = m.DuckdbRelay(lib=sys.argv[1].endswith('-lib'))
    failed = 0
    try:
        print('# %s' % relay.version())
        # Every step goes to connection 1: an unpinned step is the busy guard's case.
        steps = [(n, r if 'request' in r else {'conn': 1, 'pinned': True, 'request': r}, ok) for n, r, ok in script(ENGINES[engine])]
        if engine == 'duckdb':
            steps += duckdb_steps(sys.argv[1].endswith('-lib'))
        for name, line, ok in steps:
            answer = relay.answer(line)
            try:
                good = ok(answer)
            except (KeyError, TypeError, IndexError):
                good = False
            failed += 0 if good else 1
            print('%s %s' % ('ok  ' if good else 'FAIL', name))
            if not good:
                print('     sent: %s' % json.dumps(line)[:300])
                print('     got:  %s' % json.dumps(answer)[:600])
    finally:
        relay.close()
    print('# %d steps, %d failed' % (len(steps), failed))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
