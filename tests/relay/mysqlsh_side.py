# The side of tests/relay_mysql.py that runs inside the MySQL container, in
# MySQL Shell's Python mode, with the classic session that the shell opened
# (`mysqlsh --py --uri .. --passwords-from-stdin --file /relay/mysqlsh_side.py`).
#
# It reads one request per line on stdin: {"sql", "params", "returns_rows"},
# or a script {"script": text} (03 R419): the shell's own splitter
# (`mysql.split_script`, the rules of the `mysql` client: quotes, comments,
# `DELIMITER`) cuts the text, and each statement runs in order on the same
# session; the first error stops the script, and the statements before it
# stay. The answer to a script also has `ran`, the statements that ran, so
# that the relay keeps its count of the transaction (the busy guard).
# It writes one answer per line on stdout, after MARK + "J" (the shell can
# print other text). Statements with parameters run as server-side prepared
# statements: PREPARE reify_s FROM @reify_q, SET @reify_pN = <literal>,
# EXECUTE reify_s USING @reify_p1, .., DEALLOCATE PREPARE (19 §5.1). Text and
# the statement are hex literals with the utf8mb4 introducer, so no escape
# rule of the session (`NO_BACKSLASH_ESCAPES`) can change them.
import datetime
import json
import os
import sys

MARK = '\x1f'
MAX_REQUESTS = 10000
MAX_ROWS = 10000
TYPE_NAMES = {'BYTES': 'BLOB'}
INTS = {'TINYINT', 'SMALLINT', 'MEDIUMINT', 'INTEGER', 'INT', 'BIGINT', 'YEAR', 'UINTEGER', 'UBIGINT'}


def text_lit(s):
    return "_utf8mb4 X'%s' COLLATE utf8mb4_0900_bin" % s.encode('utf-8').hex()


def lit(p):
    if p == 'Null':
        return 'NULL'
    (tag, v), = p.items()
    if tag == 'Bool':
        return 'TRUE' if v else 'FALSE'
    if tag == 'Int':
        return str(int(v))
    if tag == 'Real':
        r = repr(float(v))
        if r in ('nan', 'inf', '-inf'):
            raise ValueError('the float %s has no MySQL form' % r)
        return r if ('e' in r or 'E' in r) else r + 'e0'
    if tag == 'Text':
        return text_lit(v)
    if tag == 'Typed':
        return text_lit(v['text'])
    if tag == 'Bytes':
        return "X'%s'" % bytes(v).hex()
    raise ValueError('cannot bind %r' % (p,))


def cell(v, kind):
    if v is None:
        return 'Null'
    if isinstance(v, bool):
        return {'Int': int(v)}
    if isinstance(v, int):
        if -(1 << 63) <= v < (1 << 63):
            return {'Int': v}
        return {'Text': str(v)}
    if isinstance(v, float):
        return {'Real': v}
    if isinstance(v, (bytes, bytearray)):
        return {'Bytes': list(v)}
    if isinstance(v, datetime.datetime):
        return {'Text': v.isoformat(sep=' ')}
    if isinstance(v, (datetime.date, datetime.time)):
        return {'Text': v.isoformat()}
    if isinstance(v, datetime.timedelta):
        sec = int(v.total_seconds())
        sign = '-' if sec < 0 else ''
        sec = abs(sec)
        text = '%s%02d:%02d:%02d' % (sign, sec // 3600, sec % 3600 // 60, sec % 60)
        if v.microseconds:
            text += '.%06d' % v.microseconds
        return {'Text': text}
    if kind in INTS and isinstance(v, str):
        return {'Int': int(v)}
    return {'Text': str(v)}


def run(s, req):
    sql, params = req['sql'], req['params']
    if not params:
        r = s.run_sql(sql)
    else:
        s.run_sql('SET @reify_q = ' + text_lit(sql))
        s.run_sql('PREPARE reify_s FROM @reify_q')
        try:
            names = ['@reify_p%d' % i for i in range(1, len(params) + 1)]
            s.run_sql('SET ' + ', '.join('%s = %s' % (n, lit(p)) for n, p in zip(names, params)))
            r = s.run_sql('EXECUTE reify_s USING ' + ', '.join(names))
            return result(r, req)
        finally:
            s.run_sql('DEALLOCATE PREPARE reify_s')
    return result(r, req)


def result(r, req):
    rows = []
    if r.has_data():
        cols = r.get_columns()
        names = [c.get_column_label() for c in cols]
        kinds = [c.get_type().data for c in cols]
        for _ in range(MAX_ROWS + 1):
            row = r.fetch_one()
            if row is None:
                break
            if len(rows) == MAX_ROWS:
                return {'Server': {'code': 'relay-rows', 'message': 'more than %d rows' % MAX_ROWS}}
            rows.append([{'name': names[i], 'cell': cell(row[i], kinds[i])} for i in range(len(cols))])
    affected = 0 if req['returns_rows'] else r.get_affected_items_count()
    reply = {'rows': rows, 'affected': affected, 'tag': req['sql'].split(' ')[0]}
    if r.has_data():
        # The shell's names of the column types (03 R421): BIGINT, STRING,
        # DECIMAL, DATETIME, ..; its BYTES is MySQL's BLOB.
        reply['columns'] = [{'name': n, 'type_name': TYPE_NAMES.get(k, k)} for n, k in zip(names, kinds)]
    return {'Reply': reply}


def run_script(s, text):
    """A script: each statement of the shell's splitter, in order. An error
    is raised as it is (the relay answers it); the statements before it ran."""
    ran = []
    try:
        for stmt in mysql.split_script(text):  # noqa: F821 (the shell's module)
            if stmt.strip():
                s.run_sql(stmt)
                ran.append(stmt)
    except Exception as e:
        e.reify_ran = ran
        raise
    return {'Reply': {'rows': [], 'affected': 0, 'tag': 'SCRIPT'}, 'ran': ran}


def main():
    s = session  # noqa: F821 (the shell's global session)
    s.run_sql('SET NAMES utf8mb4 COLLATE utf8mb4_0900_bin')
    inp = os.fdopen(0, 'rb')
    out = sys.stdout
    out.write('\n' + MARK + 'READY ' + str(s.run_sql('SELECT CONNECTION_ID()').fetch_one()[0]) + '\n')
    out.flush()
    for _ in range(MAX_REQUESTS):
        line = inp.readline()
        if not line:
            break
        req = json.loads(line)
        try:
            answer = run_script(s, req['script']) if 'script' in req else run(s, req)
        except ValueError as e:
            answer = {'Server': {'code': 'relay-bind', 'message': str(e)}}
        except Exception as e:  # mysqlsh.DBError
            code = getattr(e, 'code', None)
            msg = getattr(e, 'msg', str(e))
            if code is None:
                answer = {'Server': {'code': 'relay-shell', 'message': str(e)}}
            else:
                for prefix in ('ClassicSession.run_sql: ',):
                    if msg.startswith(prefix):
                        msg = msg[len(prefix):]
                answer = {'Server': {'code': str(code), 'message': msg}}
            if hasattr(e, 'reify_ran'):
                answer['ran'] = e.reify_ran
        out.write(MARK + 'J' + json.dumps(answer) + '\n')
        out.flush()


main()
