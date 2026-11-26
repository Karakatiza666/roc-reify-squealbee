#!/usr/bin/env python3
"""Two concurrent upserts on SQL Server (19 G29, 05 §15 row 12.4).

Usage: mssql_merge_race.py [--mutant] [ROUNDS]

Two sessions (tests/relay_mssql.py, the container of scripts/mssql_local.sh)
run the package's captured MERGE of tests/expected/writes.jsonl (the case
`upsert_distinct_keys`) at the same time, one key per round, the same keys in
the same order, so both try to insert each new key. With `WITH (HOLDLOCK)`
no round fails and every key ends with n = 2. `--mutant` removes the hint:
then some rounds fail with 2627 (both sessions insert the key), which shows
that the test can see the difference. ROUNDS (default 200) and a time limit
of 300 s bound the run. Exit 0 when the result is the expected one.
"""
import json
import os
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import relay_mssql  # noqa: E402

LIMIT_SECONDS = 300


def main():
    mutant = '--mutant' in sys.argv
    args = [a for a in sys.argv[1:] if a != '--mutant']
    rounds = int(args[0]) if args else 200
    case = next(json.loads(l) for l in open(os.path.join(HERE, 'expected', 'writes.jsonl'), encoding='utf8')
                if json.loads(l)['target'] == 'mssql' and json.loads(l)['case'] == 'upsert_distinct_keys')
    merge = case['writes'][-1][0]['sql']
    # One row: the MERGE of the first row of the case's VALUES list.
    head, rest = merge.split(' USING (VALUES ', 1)
    first, tail = rest.split('), ', 1)[0] + ')', rest.split(') AS [reify_src]', 1)[1]
    one = '%s USING (VALUES %s) AS [reify_src]%s' % (head, first, tail)
    if mutant:
        one = one.replace(' WITH (HOLDLOCK)', '')
    setup = relay_mssql.Conn(None, 0, 'reify_merge_race', True)
    for x in case['setup']:
        a = setup.run({'sql': x, 'params': [], 'returns_rows': False})
        if 'Server' in a:
            print('setup: %s' % a['Server']['message'])
            return 1
    conns = [setup, relay_mssql.Conn(None, 1, 'reify_merge_race', False)]
    errors = []
    start = time.monotonic()
    barrier = threading.Barrier(2)

    def worker(conn):
        for k in range(rounds):
            if time.monotonic() - start > LIMIT_SECONDS:
                errors.append('time limit')
                return
            try:
                barrier.wait(30)
            except threading.BrokenBarrierError:
                return
            a = conn.run({'sql': one, 'params': [{'Text': 'k%d' % k}, {'Int': 1}], 'returns_rows': False})
            if 'Server' in a:
                errors.append('%s: %s' % (a['Server']['code'], a['Server']['message'].splitlines()[0][:100]))

    threads = [threading.Thread(target=worker, args=(c,)) for c in conns]
    for t in threads:
        t.start()
    for t in threads:
        t.join(LIMIT_SECONDS + 60)
    a = setup.run({'sql': 'SELECT COUNT(*) AS [n], SUM(CASE WHEN [n] = 2 THEN 1 ELSE 0 END) AS [twice] FROM [codes]',
                   'params': [], 'returns_rows': True})
    row = [c['cell'] for c in a['Reply']['rows'][0]]
    for c in conns:
        c.close()
    print('rounds %d, errors %d, keys %s, keys with n = 2: %s%s' % (rounds, len(errors), row[0], row[1], ' (mutant)' if mutant else ''))
    for e in sorted(set(errors))[:5]:
        print('  ' + e)
    if mutant:
        ok = any(e.startswith('2627') for e in errors)
        print('mutant caught' if ok else 'the mutant SURVIVED: no 2627 without HOLDLOCK')
    else:
        ok = not errors and row[0] == {'Int': rounds} and row[1] == {'Int': rounds}
        print('concurrent MERGE ok' if ok else 'concurrent MERGE FAILED')
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
