#!/usr/bin/env python3
"""The SQL Server 2022 relay of Phase 12.0 (19 §5.1, 03 R109).

Usage: relay_mssql.py [--contend FILE] BINARY [ARGS...] | --lines FILE   (tests/relay_common.py)

Needs the container of scripts/mssql_local.sh (MSSQL_CONTAINER, default
reify-mssql-local). Each connection is one
`docker exec -i <c> sqlcmd -S localhost -U sa -C -I -x -r1 -y 0 -s <U+001F>`;
the sa password goes through the environment (SQLCMDPASSWORD), never on a
command line. One request is two batches: the statement, then a batch that
reads the row count and @@TRANCOUNT and writes the end markers (on stdout
with SELECT, on stderr with PRINT, as -r1 sends messages to stderr).

What the probes found (20-phase12-findings.md) and the relay does about it:
  - sqlcmd breaks an input line longer than about 4,000 bytes (F-12.0.4). So
    the statement and each text or bytes parameter go as hex pieces on short
    lines into a VARBINARY(MAX) variable, then CAST to NVARCHAR(MAX).
  - Any statement after an error in the same batch breaks the sqlcmd
    session ("Invalid cursor state", F-12.0.5). So the statement is the last
    of its batch, and the next batch reads @@ROWCOUNT first (it survives the
    end of a batch; a PRINT resets it).
  - Statements with no parameters that return no rows run as they are in the
    batch (session SET, BEGIN, COMMIT, SAVE TRANSACTION stay in the session);
    the others run through sp_executesql with the declarations of 19 G21.
  - Rows: `SELECT` and `WITH` statements get `FOR JSON PATH,
    INCLUDE_NULL_VALUES` (before a last `OPTION (..)`); other row statements
    (`OUTPUT`) are read from the text grid (columns split by U+001F, `NULL`
    is NULL: the fixture rule of 19 §5.1). Column types come from
    sys.dm_exec_describe_first_result_set, so bytes (base64 in JSON, 0x.. in
    the grid), DECIMAL (text) and BIT (Bool) decode exactly.
  - A `SELECT` or `WITH` is described first, in a batch of its own. FOR JSON
    PATH refuses a column with no name (13605, `SELECT 1`) or two columns of
    one name (13601, `SELECT k, k`), and inside a transaction such an error
    also ends the transaction (F-15l2.1 to F-15l2.3). Such a read runs as
    `INSERT INTO #reify_r EXEC sp_executesql ..` into a temporary table with
    numbered columns of the described types, which a second batch reads in
    order with FOR JSON PATH; the cells keep the described names ("" for none).
  - Each reply that the engine described carries `columns` (name and
    `system_type_name`, 03 R421); a failure carries `context` from the
    message's header (`procedure P, line N` or `line N`, 03 R399).
  - A script (`{"script": text}`, 03 R419) is one batch: the text goes through
    the hex path into NVARCHAR(MAX) and runs with `EXEC (@reify_s)`.

`--contend FILE` (03 R135): as in tests/relay_mysql.py. The first line of FILE
is `match: <text>`; the first request whose `sql` holds the text starts the
rest of FILE (one batch per line) on a second session of that request's
database: the lines before `-- wait` first, then the request, then the rest
in a thread; the app gets its answer 1 s after the script's next batch is
sent, so a real deadlock (1205) follows. Once per run.

`RELAY_MSSQL_KEEP=1` keeps a database that exists (two relays on one database,
scripts/race.sh mssql, 03 R163).

Databases: `reify_g<group>` (tests/relay_common.py), dropped and made again
when the relay first opens a connection of the group. Busy guard: @@TRANCOUNT.
"""
import base64
import json
import os
import re
import subprocess
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import relay_common as rc  # noqa: E402

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CONTAINER = os.environ.get('MSSQL_CONTAINER', 'reify-mssql-local')
PASSWORD_FILE = os.path.join(REPO, '.tmp', 'mssql-local', 'password')
SIDE_HOME = '/var/opt/mssql/relay'
SQLCMD = '/opt/mssql-tools18/bin/sqlcmd'
HEX_LINE = 1000
INTS = {'bigint', 'int', 'smallint', 'tinyint'}
REALS = {'float', 'real'}
BYTES = {'varbinary', 'binary', 'image', 'timestamp', 'rowversion'}
DECLARE = {'Int': 'BIGINT', 'Real': 'FLOAT', 'Text': 'NVARCHAR(MAX)', 'Bool': 'BIT', 'Bytes': 'VARBINARY(MAX)', 'Null': 'NVARCHAR(1)', 'Typed': 'NVARCHAR(MAX)'}
# The columns of sp_describe_undeclared_parameters, for INSERT .. EXEC.
UNDECLARED_COLUMNS = [
    'parameter_ordinal INT', 'name NVARCHAR(128)', 'suggested_system_type_id INT', 'suggested_system_type_name NVARCHAR(256)',
    'suggested_max_length SMALLINT', 'suggested_precision TINYINT', 'suggested_scale TINYINT', 'suggested_user_type_id INT',
    'suggested_user_type_database NVARCHAR(128)', 'suggested_user_type_schema NVARCHAR(128)', 'suggested_user_type_name NVARCHAR(128)',
    'suggested_assembly_qualified_type_name NVARCHAR(4000)', 'suggested_xml_collection_id INT',
    'suggested_xml_collection_database NVARCHAR(128)', 'suggested_xml_collection_schema NVARCHAR(128)',
    'suggested_xml_collection_name NVARCHAR(128)', 'suggested_is_xml_document BIT', 'suggested_is_case_sensitive BIT',
    'suggested_is_fixed_length_clr_type BIT', 'suggested_is_input BIT', 'suggested_is_output BIT',
    'formal_parameter_name NVARCHAR(128)', 'suggested_tds_type_id INT', 'suggested_tds_length INT',
]
OPTION_TAIL = re.compile(r'\s+(OPTION\s*\([^()]*\))\s*;?\s*$', re.I | re.S)


def kind_of(p):
    return 'Null' if p == 'Null' else next(iter(p))


def hex_var(var, data, lines, declared):
    """Lines that put `data` (bytes) into the VARBINARY(MAX) variable `var`."""
    h = data.hex()
    lines.append(('SET %s = 0x;' if declared else 'DECLARE %s VARBINARY(MAX) = 0x;') % var)
    for i in range(0, len(h), HEX_LINE):
        lines.append('SET %s = %s + 0x%s;' % (var, var, h[i:i + HEX_LINE]))


def ntext_var(name, text, lines, state):
    hex_var('@reify_b', text.encode('utf-16-le'), lines, state['b'])
    state['b'] = True
    lines.append('DECLARE %s NVARCHAR(MAX) = CAST(@reify_b AS NVARCHAR(MAX));' % name)


def placeholders(sql):
    """The numbers N of the placeholders @pN outside quoted text."""
    out = set()
    for part in re.split(r"N?'(?:[^']|'')*'|\[(?:[^\]]|\]\])*\]|\"(?:[^\"]|\"\")*\"", sql):
        out.update(int(m) for m in re.findall(r'@p(\d+)\b', part))
    return out


def direct_ok(sql):
    """A statement that can go into the batch as it is."""
    for line in sql.split('\n'):
        s = line.strip()
        if len(line.encode()) > 3000 or s.upper() == 'GO' or s.startswith(':') or s.startswith('!!'):
            return False
    return True


def parse_errors(text):
    """The first error (Level 11 and up) of sqlcmd's stderr: (number, message,
    context). The context is where the header says it was: `procedure P,
    line N` or `line N` (03 R399)."""
    lines = [l for l in text.split('\n') if not l.startswith(rc.MARK)]
    for i, l in enumerate(lines):
        m = re.match(r'Msg (\d+), Level (\d+), State \d+(?:, Server [^,]*)?(?:, Procedure (.*?))?(?:, Line (\d+))?\s*$', l.rstrip('\r'))
        if m and int(m.group(2)) >= 11:
            msg = []
            for x in lines[i + 1:]:
                if re.match(r'Msg \d+, Level', x) or x.startswith('SqlState'):
                    break
                msg.append(x.rstrip('\r'))
            where = ('procedure %s, line %s' % (m.group(3), m.group(4))) if m.group(3) and m.group(4) else ('line %s' % m.group(4) if m.group(4) else '')
            return m.group(1), "\n".join(x for x in msg if x and x != "The statement has been terminated.").strip(), where
    for l in lines:
        if l.startswith('SqlState') or l.startswith('Sqlcmd: Error'):
            return 'relay-sqlcmd', l.strip(), ''
    return None


def failure(bad):
    """The `Server` answer of an error of `parse_errors`."""
    return rc.server(bad[0], bad[1], context=bad[2])


def names_unique(described):
    """Whether FOR JSON PATH can read these columns: each has a name, and no
    two the same (else 13605 or 13601, which also ends a transaction, F-15l2.3)."""
    names = [c.get('name') for c in described]
    return all(names) and len(set(names)) == len(names)


def cell(v, typ):
    base = (typ or '').split('(')[0].lower()
    if v is None:
        return 'Null'
    if base in BYTES:
        return {'Bytes': list(base64.b64decode(v))}
    if base == 'bit':
        return {'Bool': v in (True, 'true', '1', 1)}
    if base in INTS:
        return {'Int': int(v)}
    if base in REALS:
        return {'Real': float(v)}
    if isinstance(v, bool):
        return {'Bool': v}
    if isinstance(v, (dict, list)):
        return {'Text': json.dumps(v, separators=(',', ':'), ensure_ascii=False)}
    return {'Text': str(v)}


def grid_cell(v, typ):
    base = (typ or '').split('(')[0].lower()
    if v == 'NULL':
        return 'Null'
    if base in BYTES:
        return {'Bytes': list(bytes.fromhex(v[2:]))}
    if base == 'bit':
        return {'Bool': v == '1'}
    if base in INTS:
        return {'Int': int(v)}
    if base in REALS:
        return {'Real': float(v)}
    return {'Text': v}


class Conn:
    def __init__(self, relay, n, db, fresh):
        self.relay = relay
        self.tag = 'c%d_%d_%d' % (os.getpid(), n, int(time.time() * 1000) % 100000000)
        env = dict(os.environ)
        with open(PASSWORD_FILE) as f:
            env['SQLCMDPASSWORD'] = f.read().strip()
        script = 'mkdir -p %s && echo $$ > %s/pid.%s && exec %s -S localhost -U sa -C -I -x -r1 -y 0 -s "$(printf \'\\037\')"' % (
            SIDE_HOME, SIDE_HOME, self.tag, SQLCMD)
        self.proc = rc.Proc(['docker', 'exec', '-i', '-e', 'SQLCMDPASSWORD', CONTAINER, 'sh', '-c', script], env=env)
        self.trancount = 0
        self.batch('SET NOCOUNT ON;')
        if fresh and os.environ.get('RELAY_MSSQL_KEEP') == '1':
            self.batch("IF DB_ID(N'%s') IS NULL CREATE DATABASE [%s];" % (db, db))
        elif fresh:
            self.batch("IF DB_ID(N'%s') IS NOT NULL BEGIN ALTER DATABASE [%s] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [%s]; END" % (db, db, db))
            out, err = self.batch('CREATE DATABASE [%s];' % db)
            if parse_errors(err):
                raise RuntimeError(err.strip())
        out, err = self.batch('USE [%s];' % db)
        if parse_errors(err):
            raise RuntimeError(err.strip())

    def alive(self):
        return self.proc.p.poll() is None

    def batch(self, text, deadline=None):
        """Send one batch and the end batch; return (stdout lines, stderr text)."""
        deadline = deadline or time.monotonic() + rc.REQUEST_SECONDS
        self.proc.write(text + '\nGO\n'
                        "SELECT CONCAT(NCHAR(31), N'RC ', @@ROWCOUNT, N' ', @@TRANCOUNT);\n"
                        "PRINT NCHAR(31) + N'END';\nGO\n")
        out = self.proc.read_until(lambda ls: next((i for i, l in enumerate(ls) if l.startswith(rc.MARK + 'RC ')), None), deadline)
        err = self.proc.read_until(rc.marker_index('END'), deadline, stream='err')
        m = re.match(r'\x1fRC (-?\d*) (\d+)', out[-1])
        self.rc = int(m.group(1)) if m and m.group(1) else -1
        self.trancount = int(m.group(2)) if m else 0
        return out[:-1], '\n'.join(err[:-1]) + '\n' + self.proc.take_err()

    def execute(self, request):
        contend = self.relay.contend_for(self, request['sql']) if self.relay else None
        answer = self.run(request)
        if contend:
            contend.done(answer)
        return answer

    def describe(self, sql, decl):
        """The columns of the first result of `sql` (sys.dm_exec_describe_first_result_set):
        `[{name, system_type_name}]`, or None when the engine cannot tell (a
        batch of several statements, or an error, which the run then reports)."""
        lines = []
        state = {'b': False}
        ntext_var('@reify_t', sql.rstrip().rstrip(';'), lines, state)
        ntext_var('@reify_d', decl, lines, state)
        lines.append('SELECT name, system_type_name, error_number FROM sys.dm_exec_describe_first_result_set(@reify_t, @reify_d, 0) '
                     'ORDER BY column_ordinal FOR JSON PATH, INCLUDE_NULL_VALUES;')
        out, err = self.batch('\n'.join(lines))
        if parse_errors(err):
            return None
        described = json.loads(''.join(out) or '[]')
        if not described or any(c.get('error_number') is not None or not c.get('system_type_name') for c in described):
            return None
        return described

    def describe_params(self, sql):
        """The types that SQL Server suggests for the placeholders `@p1`, `@p2`, ..
        of `sql` from where they are used (sp_describe_undeclared_parameters):
        `{'@p1': 'binary(16)', ..}`, empty when the engine cannot tell (a
        placeholder in an expression, or an error, which the run then reports).
        A NULL has no type of its own on the wire, and a NVARCHAR(1) NULL is
        refused by a BINARY column (error 257, F-27.WP8.7)."""
        lines = []
        state = {'b': False}
        ntext_var('@reify_t', sql.rstrip().rstrip(';'), lines, state)
        lines.append('DECLARE @reify_p TABLE (%s);' % ', '.join(UNDECLARED_COLUMNS))
        lines.append('INSERT INTO @reify_p EXEC sp_describe_undeclared_parameters @tsql = @reify_t;')
        lines.append('SELECT name, suggested_system_type_name FROM @reify_p FOR JSON PATH, INCLUDE_NULL_VALUES;')
        out, err = self.batch('\n'.join(lines))
        if parse_errors(err):
            return {}
        described = json.loads(''.join(out) or '[]')
        return {c['name']: c['suggested_system_type_name'] for c in described if c.get('name') and c.get('suggested_system_type_name')}

    def run(self, request):
        sql, params, returns_rows = request['sql'], request['params'], request['returns_rows']
        used = placeholders(sql)
        if used != set(range(1, len(params) + 1)) and (params or used):
            return rc.server('relay-params', 'the statement uses placeholders %s but has %d parameters' % (sorted(used), len(params)))
        lines = []
        state = {'b': False}
        is_select = rc.first_word(sql) in ('SELECT', 'WITH')
        # A NULL is declared with the type of the place it is used in, when the engine says.
        suggested = self.describe_params(sql) if 'Null' in params else {}
        null_type = lambda i: suggested.get('@p%d' % i, DECLARE['Null'])
        decl = ', '.join('@p%d %s' % (i, null_type(i) if p == 'Null' else DECLARE[kind_of(p)]) for i, p in enumerate(params, 1))
        # A read is described first, in a batch of its own: FOR JSON PATH
        # refuses a column with no name (13605) or two of one name (13601),
        # and such an error also ends a transaction (F-15l2.1 to F-15l2.3).
        # Those reads go through a temporary table with numbered columns.
        described = self.describe(sql, decl) if returns_rows and is_select else None
        wrapped = described is not None and not names_unique(described)
        if not params and not returns_rows and direct_ok(sql):
            lines.append(sql)
        else:
            # A MERGE needs its `;` (error 10713); FOR JSON goes before a last `;`.
            run_sql = sql.rstrip().rstrip(';') if is_select else sql.rstrip()
            if returns_rows and is_select and not wrapped:
                m = OPTION_TAIL.search(run_sql)
                if m:
                    run_sql = run_sql[:m.start()] + ' FOR JSON PATH, INCLUDE_NULL_VALUES ' + m.group(1)
                else:
                    run_sql += ' FOR JSON PATH, INCLUDE_NULL_VALUES'
            if wrapped:
                cols = ', '.join('[c%d] %s NULL' % (i, c['system_type_name']) for i, c in enumerate(described, 1))
                lines.append("IF OBJECT_ID(N'tempdb..#reify_r') IS NOT NULL DROP TABLE #reify_r;")
                lines.append('CREATE TABLE #reify_r ([reify_ord] INT IDENTITY, %s);' % cols)
            ntext_var('@reify_q', run_sql, lines, state)
            ntext_var('@reify_d', decl, lines, state)
            args = []
            for i, p in enumerate(params, 1):
                k = kind_of(p)
                v = None if p == 'Null' else p[k]
                name = '@reify_a%d' % i
                if k == 'Int':
                    lines.append('DECLARE %s BIGINT = %d;' % (name, int(v)))
                elif k == 'Real':
                    r = repr(float(v))
                    if r in ('nan', 'inf', '-inf'):
                        return rc.server('relay-bind', 'the float %s has no SQL Server form' % r)
                    lines.append('DECLARE %s FLOAT = %s;' % (name, r if 'e' in r else r + 'E0'))
                elif k == 'Bool':
                    lines.append('DECLARE %s BIT = %d;' % (name, 1 if v else 0))
                elif k == 'Null':
                    lines.append('DECLARE %s %s = NULL;' % (name, null_type(i)))
                elif k == 'Bytes':
                    hex_var('@reify_b', bytes(v), lines, state['b'])
                    state['b'] = True
                    lines.append('DECLARE %s VARBINARY(MAX) = @reify_b;' % name)
                else:
                    ntext_var(name, v if k == 'Text' else v['text'], lines, state)
                args.append('@p%d = %s' % (i, name))
            if returns_rows and not is_select:
                ntext_var('@reify_t', sql.rstrip().rstrip(';'), lines, state)
                lines.append('SELECT name, system_type_name FROM sys.dm_exec_describe_first_result_set(@reify_t, @reify_d, 0) '
                             'ORDER BY column_ordinal FOR JSON PATH, INCLUDE_NULL_VALUES;')
            if returns_rows:
                lines.append("SELECT NCHAR(31) + N'TYPES';")
            into = 'INSERT INTO #reify_r ' if wrapped else ''
            if params:
                lines.append(into + 'EXEC sp_executesql @reify_q, @reify_d')
                for a in args:
                    lines.append(', ' + a)
                lines.append(';')
            else:
                lines.append(into + 'EXEC sp_executesql @reify_q;')
        out, err = self.batch('\n'.join(lines))
        bad = parse_errors(err)
        if bad:
            return failure(bad)
        rows = []
        columns = None
        if returns_rows:
            try:
                t = out.index(rc.MARK + 'TYPES')
            except ValueError:
                return rc.server('relay-protocol', 'no types: %s' % '\n'.join(out)[:500])
            types = (described or []) if is_select else json.loads(''.join(out[:t]) or '[]')
            body = out[t + 1:]
            if wrapped:
                # The rows of the temporary table, in the order they came (its identity).
                listed = ', '.join('[c%d]' % i for i in range(1, len(described) + 1))
                out2, err2 = self.batch('SELECT %s FROM #reify_r ORDER BY [reify_ord] FOR JSON PATH, INCLUDE_NULL_VALUES;\nDROP TABLE #reify_r;' % listed)
                bad = parse_errors(err2)
                if bad:
                    return failure(bad)
                body = out2
            # A batch of several statements has no described result (the lock request): the request names the columns.
            names = [c['name'] for c in types if c.get('name')] or list(request.get('columns') or [])
            kinds = [c['system_type_name'] for c in types]
            # The reply's columns (03 R421), when the engine described them all.
            if types and all(c.get('system_type_name') for c in types):
                columns = [{'name': c.get('name') or '', 'type_name': c['system_type_name']} for c in types]
            if is_select:
                data = json.loads(''.join(body) or '[]', parse_float=str, parse_int=str)
                if len(data) > rc.MAX_ROWS:
                    return rc.server('relay-rows', 'more than %d rows' % rc.MAX_ROWS)
                for obj in data:
                    if wrapped:
                        rows.append([{'name': c.get('name') or '', 'cell': cell(obj.get('c%d' % i), c['system_type_name'])} for i, c in enumerate(described, 1)])
                        continue
                    keys = names if names else list(obj)
                    rows.append([{'name': k, 'cell': cell(obj.get(k), kinds[i] if i < len(kinds) else None)} for i, k in enumerate(keys)])
            else:
                for line in body:
                    vals = line.rstrip('\r').split(rc.MARK)
                    if len(rows) == rc.MAX_ROWS:
                        return rc.server('relay-rows', 'more than %d rows' % rc.MAX_ROWS)
                    rows.append([{'name': names[i] if i < len(names) else str(i), 'cell': grid_cell(v, kinds[i] if i < len(kinds) else None)}
                                 for i, v in enumerate(vals)])
        affected = 0 if returns_rows else max(self.rc, 0)
        reply = {'rows': rows, 'affected': affected, 'tag': rc.tag_of(sql)}
        if columns is not None:
            reply['columns'] = columns
        return {'Reply': reply}

    def script(self, text):
        """A script (03 R419): the text as one batch, through `EXEC (@s)` (the
        relay's hex path into NVARCHAR(MAX)); the first error is the answer.
        A driver of SQL Server's own protocol sends the text as one SQLBatch."""
        lines = []
        ntext_var('@reify_s', text, lines, {'b': False})
        lines.append('EXEC (@reify_s);')
        out, err = self.batch('\n'.join(lines))
        bad = parse_errors(err)
        if bad:
            return failure(bad)
        return rc.script_reply()

    def in_transaction(self):
        return self.trancount > 0

    def close(self):
        self.proc.close()
        subprocess.run(['docker', 'exec', CONTAINER, 'rm', '-f', '%s/pid.%s' % (SIDE_HOME, self.tag)],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)

    def kill(self):
        self.proc.kill()
        subprocess.run(['docker', 'exec', CONTAINER, 'sh', '-c', 'kill -9 $(cat %s/pid.%s) 2>/dev/null; rm -f %s/pid.%s' % (SIDE_HOME, self.tag, SIDE_HOME, self.tag)],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)


class Contend:
    """The second session of a deadlock test (03 R135): the lines before
    `-- wait` run at once; the rest run in a thread after the app's request."""

    def __init__(self, db, lines):
        self.conn = Conn(None, -1, db, False)
        self.log = []
        cut = lines.index('-- wait') if '-- wait' in lines else len(lines)
        for line in lines[:cut]:
            self.log.append((line, self.one(line)))
        self.rest = lines[cut + 1:]
        self.sent = threading.Event()
        self.thread = None

    def one(self, line):
        return self.conn.run({'sql': line, 'params': [], 'returns_rows': False})

    def main(self):
        try:
            for line in self.rest:
                self.sent.set()
                self.log.append((line, self.one(line)))
        finally:
            self.sent.set()

    def done(self, answer):
        self.thread = threading.Thread(target=self.main, daemon=True)
        self.thread.start()
        self.sent.wait(rc.REQUEST_SECONDS)
        time.sleep(1)
        print('# contend: the app got %s' % json.dumps(answer)[:200], file=sys.stderr, flush=True)

    def close(self):
        if self.thread:
            self.thread.join(rc.REQUEST_SECONDS * 2)
        print('# contend: the script ran %s' % json.dumps(self.log)[:600], file=sys.stderr, flush=True)
        self.conn.close()


class MssqlRelay(rc.Relay):
    name = 'mssql'

    def __init__(self, contend=None):
        super().__init__()
        self.contend = None
        self.contending = None
        if contend:
            with open(contend, encoding='utf8') as f:
                lines = [l.rstrip('\n') for l in f if l.strip()]
            if not lines[0].startswith('match: '):
                raise ValueError('the first line of %s is not `match: <text>`' % contend)
            self.contend = (lines[0][len('match: '):], lines[1:])

    def open(self, n, group, fresh):
        c = Conn(self, n, 'reify_g%d' % group, fresh)
        c.db = 'reify_g%d' % group
        return c

    def contend_for(self, conn, sql):
        """The second session, the first time a request matches (once per run)."""
        if self.contend is None or self.contending is not None or self.contend[0] not in sql:
            return None
        self.contending = Contend(conn.db, self.contend[1])
        return self.contending

    def close(self):
        if self.contending is not None:
            self.contending.close()
        super().close()

    def version(self):
        a = self.answer({'sql': "SELECT CAST(SERVERPROPERTY('ProductVersion') AS NVARCHAR(128)) AS v", 'params': [], 'columns': ['v'], 'returns_rows': True})
        return 'SQL Server %s' % a['Reply']['rows'][0][0]['cell']['Text']


if __name__ == '__main__':
    contend = None
    if len(sys.argv) > 2 and sys.argv[1] == '--contend':
        sys.argv.pop(1)
        contend = sys.argv.pop(1)
    sys.exit(rc.main(lambda: MssqlRelay(contend), __doc__))
