#!/usr/bin/env python3
"""The DuckDB 2.0.1 relay of Phase 12.0 (19 §5.1, 03 R109).

Usage: relay_duckdb.py [--lib] [--contend FILE] BINARY [ARGS...] | --lines FILE
       (tests/relay_common.py)

Two modes. `--lib` (03 R138, the default of every DuckDB suite): libduckdb
v2.0.1 through ctypes (LIBDUCKDB, default .tmp/duckdb/v2.0.1/libduckdb.so;
its sha256 is checked before it is loaded, scripts/env.sh). One database per
connection group with `memory_limit` 1GB and 2 `threads`, one connection per
connection, so connections 1 and 2 are two connections of one process and
can meet a write-write conflict. Parameters are bound with `duckdb_bind_*`;
the cells come from the value API with the column types of the result, or
from data chunks for a result with a UUID or TIMESTAMPTZ column, which the
value API gives as empty text (20 F-12.2.x), or a LIST column, whose cell is
the text of a JSON array (03 R300, R420). A reply of rows has `columns`, the
names and type names of the result (03 R421). A script (`{"script": ..}`,
03 R419) runs through `duckdb_query`. A
request over its time limit is interrupted (`duckdb_interrupt`).

`--contend FILE` (03 R135): the first line of FILE is `match: <text>`; the
first request whose `sql` holds the text starts the rest of FILE (one
statement per line) on a second connection of that request's group, in a
thread. At a line `-- wait` the script lets the request run and waits for
its answer; then it goes on. Once per relay run. With `--lib` only.

Without `--lib`, the CLI mode of Phase 12.0:

Each connection is one pinned CLI process (DUCKDB, default
.tmp/duckdb/v2.0.1/duckdb) with `-no-agent -json`, `AI_AGENT` removed from
its environment and TMPDIR under .tmp/. Database files are under
.tmp/relay-duckdb/<pid>/: connection 0 has `g0.duckdb`, connections 1 and 2
`g1.duckdb`, and so on (tests/relay_common.py). A DuckDB file has one writer
process, so the second connection of a group is a second process that fails
to open the file: it is answered `Server` with the engine's `IO Error`
(20 F-12.0.9).

Each session starts with `SET TimeZone = 'UTC'` (19 R123) and `.changes on`.
A statement with parameters, or one that returns rows, runs as
`PREPARE reify_s AS <sql>`, `EXECUTE reify_s(<literals>)`, `DEALLOCATE`;
the result types come from duckdb_prepared_statements(), so a BLOB (written
with \\xHH escapes in the JSON output) and a VARCHAR decode exactly. Other
statements run as they are. `affected` is the change of `total_changes` that
`.changes on` prints.

Busy guard: the relay counts `BEGIN` against `COMMIT`, `END`, `ROLLBACK` and
`ABORT` on each connection.

DuckDB answers the `COMMIT` of a transaction that an error aborted with
success, and keeps nothing of it (20 F-12.0.13). From Phase 12.2 the relay
passes that answer on as it is: the runner's probe before `COMMIT` finds the
aborted transaction (03 R134, R142).
"""
import json
import os
import re
import ctypes
import hashlib
import shutil
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import relay_common as rc  # noqa: E402

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DUCKDB = os.environ.get('DUCKDB', os.path.join(REPO, '.tmp', 'duckdb', 'v2.0.1', 'duckdb'))
LIBDUCKDB = os.environ.get('LIBDUCKDB', os.path.join(REPO, '.tmp', 'duckdb', 'v2.0.1', 'libduckdb.so'))
LIBDUCKDB_SHA256 = os.environ.get('LIBDUCKDB_SHA256', '8c21ed8e6016bda56658332f00cc3c36c9fe37950a18ce5fd25d963d848e2b8b')
INTS = {'TINYINT', 'SMALLINT', 'INTEGER', 'BIGINT', 'UTINYINT', 'USMALLINT', 'UINTEGER', 'UBIGINT', 'HUGEINT', 'UHUGEINT'}
REALS = {'FLOAT', 'DOUBLE', 'REAL'}
CHANGES = re.compile(r'^changes:\s+(\d+)\s+total_changes:\s+(\d+)\s*$')


def text_lit(s):
    return "'" + s.replace("'", "''") + "'"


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
        return "'%s'::DOUBLE" % r if r in ('nan', 'inf', '-inf') else r + '::DOUBLE'
    if tag == 'Text':
        return text_lit(v)
    if tag == 'Typed':
        return text_lit(v['text'])
    if tag == 'Bytes':
        return "'%s'::BLOB" % ''.join('\\x%02X' % b for b in bytes(v))
    raise ValueError('cannot bind %r' % (p,))


def blob(text):
    out = bytearray()
    i = 0
    while i < len(text):
        if text[i] == '\\' and text[i + 1:i + 2] == 'x':
            out.append(int(text[i + 2:i + 4], 16))
            i += 4
        else:
            out.extend(text[i].encode('utf-8'))
            i += 1
    return list(out)


def cell(v, typ):
    if v is None:
        return 'Null'
    base = typ.split('(')[0] if typ else ''
    if base == 'BLOB':
        return {'Bytes': blob(v)}
    if base == 'BOOLEAN':
        return {'Bool': bool(v)}
    if base in INTS:
        n = int(v)
        return {'Int': n} if -(1 << 63) <= n < (1 << 63) else {'Text': str(n)}
    if base in REALS:
        return {'Real': float(v)}
    if isinstance(v, (dict, list)):
        return {'Typed': {'type_name': typ or 'JSON', 'text': json.dumps(v, separators=(',', ':'), ensure_ascii=False)}}
    if isinstance(v, bool):
        return {'Bool': v}
    if isinstance(v, int) and base == '':
        return {'Int': v}
    if isinstance(v, float) and base == '':
        return {'Real': v}
    return {'Text': v if isinstance(v, str) else str(v)}


def error_of(text):
    """`Type Error: message` from the CLI's stderr: (type, message)."""
    text = text.strip()
    if not text:
        return None
    first = text.split('\n')[0]
    m = re.match(r'([A-Za-z ]+? Error): (.*)', first)
    if m:
        return m.group(1), text[len(m.group(1)) + 2:].strip()
    return 'relay-cli', text


class Conn:
    def __init__(self, relay, n, path):
        env = {k: v for k, v in os.environ.items() if k != 'AI_AGENT'}
        env['TMPDIR'] = relay.tmp
        env['DUCKDB_AGENT_MODE'] = '0'
        self.proc = rc.Proc([DUCKDB, '-no-agent', '-json', '-no-init', '-batch', path], env=env)
        self.depth = 0
        self.failed = False
        self.total = 0
        self.seq = 0
        self.open_error = None
        try:
            out, err = self.step(".changes on\nSET TimeZone = 'UTC';")
        except EOFError:
            err = self.proc.take_err() or 'the CLI ended'
        if err.strip():
            self.open_error = error_of(err)

    def alive(self):
        return self.proc.p.poll() is None

    def step(self, text):
        """Send text and a marker; return (stdout lines before it, stderr text)."""
        self.seq += 1
        name = 'S%d' % self.seq
        self.proc.write(text + '\n.print ' + rc.MARK + name + '\n')
        lines = self.proc.read_until(rc.marker_index(name), time.monotonic() + rc.REQUEST_SECONDS)
        out = []
        for l in lines[:-1]:
            m = CHANGES.match(l)
            if m:
                self.total = int(m.group(2))
            else:
                out.append(l)
        return out, self.proc.take_err()

    def execute(self, request):
        if self.open_error:
            return rc.server(*self.open_error)
        sql, params, returns_rows = request['sql'], request['params'], request['returns_rows']
        body = sql.rstrip().rstrip(';')
        try:
            lits = [lit(p) for p in params]
        except ValueError as e:
            return rc.server('relay-bind', str(e))
        before = self.total
        types = None
        prepared = False
        if params or returns_rows:
            _, err = self.step('PREPARE reify_s AS ' + body + '\n;')
            bad = error_of(err)
            if bad and (params or 'not a preparable statement' not in bad[1]):
                return rc.server(*bad)
            prepared = not bad
        try:
            if prepared and returns_rows:
                types = self.result_types(body, lits)
            run = ('EXECUTE reify_s' + ('(%s)' % ', '.join(lits) if lits else '')) if prepared else body
            before = self.total
            out, err = self.step(run + '\n;')
            bad = error_of(err)
        finally:
            if prepared:
                self.step('DEALLOCATE reify_s;')
        word = rc.first_word(sql)
        tag = rc.tag_of(sql)
        if word in ('BEGIN', 'START') and not bad:
            self.depth, self.failed = 1, False
        elif word in ('COMMIT', 'END', 'ROLLBACK', 'ABORT'):
            self.depth, self.failed = 0, False
        if bad:
            if self.depth:
                self.failed = True
            return rc.server(*bad)
        rows = []
        if returns_rows:
            data = json.loads('\n'.join(out) or '[]')
            if len(data) > rc.MAX_ROWS:
                return rc.server('relay-rows', 'more than %d rows' % rc.MAX_ROWS)
            for obj in data:
                keys = list(obj)
                rows.append([{'name': k, 'cell': cell(obj[k], types[i] if types and i < len(types) else None)} for i, k in enumerate(keys)])
        affected = 0 if returns_rows else self.total - before
        return {'Reply': {'rows': rows, 'affected': affected, 'tag': tag}}

    def result_types(self, body, lits):
        """The column types: DESCRIBE of the statement with each $N written as
        its literal (a SELECT or WITH), else the prepared statement's
        result_types, which DuckDB 2.0.1 leaves NULL for a statement that reads
        a table (20 F-12.0.8)."""
        if rc.first_word(body) in ('SELECT', 'WITH', 'FROM', 'VALUES', 'TABLE'):
            parts = re.split(r"('(?:[^']|'')*'|\"(?:[^\"]|\"\")*\")", body)
            for i in range(0, len(parts), 2):
                parts[i] = re.sub(r'\$(\d+)', lambda m: '(%s)' % lits[int(m.group(1)) - 1] if int(m.group(1)) <= len(lits) else m.group(0), parts[i])
            out, err = self.step('DESCRIBE ' + ''.join(parts) + '\n;')
            if not err.strip():
                return [c['column_type'] for c in json.loads(''.join(out) or '[]')]
        out, err = self.step("SELECT result_types FROM duckdb_prepared_statements() WHERE name = 'reify_s';")
        got = json.loads(''.join(out) or '[]') if not err.strip() else []
        return got[0]['result_types'] if got else None

    def in_transaction(self):
        return self.depth > 0

    def close(self):
        self.proc.close()

    def kill(self):
        self.proc.kill()


# ---------------------------------------------------------------------------
# --lib: libduckdb through ctypes (03 R138).

T_BOOLEAN, T_FLOAT, T_DOUBLE, T_VARCHAR, T_BLOB, T_LIST, T_STRUCT, T_MAP, T_ARRAY = 1, 10, 11, 17, 18, 24, 25, 26, 33
T_INTS = {2, 3, 4, 5, 6, 7, 8, 9, 16, 32}
T_TIMESTAMP_TZ, T_UUID = 31, 27
T_TIMESTAMP, T_DATE, T_TIME, T_HUGEINT, T_DECIMAL, T_ENUM, T_UHUGEINT = 12, 13, 14, 16, 19, 23, 32
# The value API gives no text for these (UUID, TIMESTAMPTZ), a NULL ENUM as
# not NULL with the text "" (F-15m), or DuckDB's own
# text where the driver contract wants JSON (LIST, 03 R420): a result with one
# is read by data chunks.
T_CHUNKED = {T_TIMESTAMP_TZ, T_UUID, T_LIST, T_ENUM}
# The names of the reply's `columns` (`Dialect.Reply.columns`, 03 R421): the
# logical type's, a DECIMAL with its width and scale, a LIST as `T[]`, a type
# with an alias (JSON) by its alias.
TYPE_NAMES = {1: 'BOOLEAN', 2: 'TINYINT', 3: 'SMALLINT', 4: 'INTEGER', 5: 'BIGINT', 6: 'UTINYINT',
              7: 'USMALLINT', 8: 'UINTEGER', 9: 'UBIGINT', 10: 'FLOAT', 11: 'DOUBLE', 12: 'TIMESTAMP',
              13: 'DATE', 14: 'TIME', 15: 'INTERVAL', 16: 'HUGEINT', 17: 'VARCHAR', 18: 'BLOB',
              20: 'TIMESTAMP_S', 21: 'TIMESTAMP_MS', 22: 'TIMESTAMP_NS', 23: 'ENUM', 25: 'STRUCT',
              26: 'MAP', 27: 'UUID', 28: 'UNION', 29: 'BIT', 30: 'TIME WITH TIME ZONE',
              31: 'TIMESTAMP WITH TIME ZONE', 32: 'UHUGEINT', 33: 'ARRAY', 35: 'BIGNUM', 36: '"NULL"'}
CHUNK_INTS = {2: ctypes.c_int8, 3: ctypes.c_int16, 4: ctypes.c_int32, 5: ctypes.c_int64,
              6: ctypes.c_uint8, 7: ctypes.c_uint16, 8: ctypes.c_uint32, 9: ctypes.c_uint64}


class DuckResult(ctypes.Structure):
    _fields_ = [('column_count', ctypes.c_uint64), ('row_count', ctypes.c_uint64), ('rows_changed', ctypes.c_uint64),
                ('columns', ctypes.c_void_p), ('error_message', ctypes.c_char_p), ('internal_data', ctypes.c_void_p)]


class DuckBlob(ctypes.Structure):
    _fields_ = [('data', ctypes.c_void_p), ('size', ctypes.c_uint64)]


_LIB = None


def library():
    """libduckdb, loaded once, after its sha256 is checked."""
    global _LIB
    if _LIB is not None:
        return _LIB
    with open(LIBDUCKDB, 'rb') as f:
        digest = hashlib.sha256(f.read()).hexdigest()
    if digest != LIBDUCKDB_SHA256:
        raise RuntimeError('%s has sha256 %s, not the pinned %s' % (LIBDUCKDB, digest, LIBDUCKDB_SHA256))
    lib = ctypes.CDLL(LIBDUCKDB)
    vp, u64, ci, cp = ctypes.c_void_p, ctypes.c_uint64, ctypes.c_int, ctypes.c_char_p
    rp = ctypes.POINTER(DuckResult)
    sig = {
        'duckdb_create_config': ([ctypes.POINTER(vp)], ci),
        'duckdb_set_config': ([vp, cp, cp], ci),
        'duckdb_destroy_config': ([ctypes.POINTER(vp)], None),
        'duckdb_open_ext': ([cp, ctypes.POINTER(vp), vp, ctypes.POINTER(cp)], ci),
        'duckdb_close': ([ctypes.POINTER(vp)], None),
        'duckdb_connect': ([vp, ctypes.POINTER(vp)], ci),
        'duckdb_disconnect': ([ctypes.POINTER(vp)], None),
        'duckdb_interrupt': ([vp], None),
        'duckdb_query': ([vp, cp, rp], ci),
        'duckdb_prepare': ([vp, cp, ctypes.POINTER(vp)], ci),
        'duckdb_prepare_error': ([vp], cp),
        'duckdb_destroy_prepare': ([ctypes.POINTER(vp)], None),
        'duckdb_nparams': ([vp], u64),
        'duckdb_bind_null': ([vp, u64], ci),
        'duckdb_bind_boolean': ([vp, u64, ctypes.c_bool], ci),
        'duckdb_bind_int64': ([vp, u64, ctypes.c_int64], ci),
        'duckdb_bind_double': ([vp, u64, ctypes.c_double], ci),
        'duckdb_bind_varchar_length': ([vp, u64, cp, u64], ci),
        'duckdb_bind_blob': ([vp, u64, cp, u64], ci),
        'duckdb_execute_prepared': ([vp, rp], ci),
        'duckdb_result_error': ([rp], cp),
        'duckdb_destroy_result': ([rp], None),
        'duckdb_column_count': ([rp], u64),
        'duckdb_column_name': ([rp, u64], cp),
        'duckdb_column_type': ([rp, u64], ci),
        'duckdb_row_count': ([rp], u64),
        'duckdb_rows_changed': ([rp], u64),
        'duckdb_value_is_null': ([rp, u64, u64], ctypes.c_bool),
        'duckdb_value_boolean': ([rp, u64, u64], ctypes.c_bool),
        'duckdb_value_int64': ([rp, u64, u64], ctypes.c_int64),
        'duckdb_value_double': ([rp, u64, u64], ctypes.c_double),
        'duckdb_value_varchar': ([rp, u64, u64], vp),
        'duckdb_result_get_chunk': ([DuckResult, u64], vp),
        'duckdb_result_chunk_count': ([DuckResult], u64),
        'duckdb_data_chunk_get_size': ([vp], u64),
        'duckdb_data_chunk_get_vector': ([vp, u64], vp),
        'duckdb_vector_get_data': ([vp], vp),
        'duckdb_vector_get_validity': ([vp], ctypes.POINTER(ctypes.c_uint64)),
        'duckdb_destroy_data_chunk': ([ctypes.POINTER(vp)], None),
        'duckdb_value_blob': ([rp, u64, u64], DuckBlob),
        'duckdb_free': ([vp], None),
        'duckdb_column_logical_type': ([rp, u64], vp),
        'duckdb_get_type_id': ([vp], ci),
        'duckdb_destroy_logical_type': ([ctypes.POINTER(vp)], None),
        'duckdb_logical_type_get_alias': ([vp], vp),
        'duckdb_decimal_width': ([vp], ctypes.c_uint8),
        'duckdb_decimal_scale': ([vp], ctypes.c_uint8),
        'duckdb_decimal_internal_type': ([vp], ci),
        'duckdb_enum_internal_type': ([vp], ci),
        'duckdb_enum_dictionary_size': ([vp], ctypes.c_uint32),
        'duckdb_enum_dictionary_value': ([vp, u64], vp),
        'duckdb_list_type_child_type': ([vp], vp),
        'duckdb_list_vector_get_child': ([vp], vp),
        'duckdb_library_version': ([], cp),
    }
    for name, (args, res) in sig.items():
        f = getattr(lib, name)
        f.argtypes = args
        f.restype = res
    _LIB = lib
    return lib


class LibDb:
    """One database of a connection group: memory_limit 1GB, 2 threads (03 R138)."""

    def __init__(self, path, temp=None):
        lib = library()
        self.lib = lib
        config = ctypes.c_void_p()
        if lib.duckdb_create_config(ctypes.byref(config)) != 0:
            raise RuntimeError('duckdb_create_config failed')
        for k, v in (('memory_limit', '1GB'), ('threads', '2'), ('temp_directory', temp or os.path.join(os.path.dirname(path), 'tmp'))):
            lib.duckdb_set_config(config, k.encode(), v.encode())
        self.db = ctypes.c_void_p()
        err = ctypes.c_char_p()
        state = lib.duckdb_open_ext(path.encode(), ctypes.byref(self.db), config, ctypes.byref(err))
        lib.duckdb_destroy_config(ctypes.byref(config))
        if state != 0:
            raise RuntimeError('duckdb_open_ext: %s' % (err.value.decode() if err.value else '?'))

    def close(self):
        self.lib.duckdb_close(ctypes.byref(self.db))


def lib_text(lib, ptr):
    if not ptr:
        return ''
    text = ctypes.string_at(ptr).decode('utf-8', errors='replace')
    lib.duckdb_free(ptr)
    return text


def utc_text(micros):
    """A TIMESTAMPTZ as DuckDB prints it in UTC: `2024-02-29 00:00:00.5+00`."""
    import datetime
    t = datetime.datetime(1970, 1, 1) + datetime.timedelta(microseconds=micros)
    frac = ('.%06d' % t.microsecond).rstrip('0') if t.microsecond else ''
    return '%04d-%02d-%02d %02d:%02d:%02d%s+00' % (t.year, t.month, t.day, t.hour, t.minute, t.second, frac)


def describe(lib, lt):
    """A logical type as the chunk reader needs it: `id`, `name` (for the
    reply's `columns`), and for a DECIMAL its scale and storage, for an ENUM
    its labels and storage, for a LIST its element's description."""
    tid = lib.duckdb_get_type_id(lt)
    out = {'id': tid, 'name': TYPE_NAMES.get(tid, 'TYPE%d' % tid)}
    if tid == T_DECIMAL:
        width, scale = lib.duckdb_decimal_width(lt), lib.duckdb_decimal_scale(lt)
        out.update(name='DECIMAL(%d,%d)' % (width, scale), scale=scale, store=lib.duckdb_decimal_internal_type(lt))
    elif tid == T_ENUM:
        out['store'] = lib.duckdb_enum_internal_type(lt)
        out['labels'] = [lib_text(lib, lib.duckdb_enum_dictionary_value(lt, i)) for i in range(lib.duckdb_enum_dictionary_size(lt))]
    elif tid == T_LIST:
        child = ctypes.c_void_p(lib.duckdb_list_type_child_type(lt))
        try:
            out['item'] = describe(lib, child)
        finally:
            lib.duckdb_destroy_logical_type(ctypes.byref(child))
        out['name'] = out['item']['name'] + '[]'
    alias = lib_text(lib, lib.duckdb_logical_type_get_alias(lt))
    if alias:
        out['name'] = alias
    return out


def column_types(lib, res, ncol):
    """The description of each column of a result."""
    out = []
    for c in range(ncol):
        lt = ctypes.c_void_p(lib.duckdb_column_logical_type(res, c))
        try:
            out.append(describe(lib, lt))
        finally:
            lib.duckdb_destroy_logical_type(ctypes.byref(lt))
    return out


def stored_int(store, data, r):
    """The integer at row r of a vector whose values are stored as `store`
    (a type id: an integer type, HUGEINT as two 64-bit halves)."""
    if store in (T_HUGEINT, T_UHUGEINT):
        p = ctypes.cast(data, ctypes.POINTER(ctypes.c_uint64))
        upper = p[2 * r + 1]
        if store == T_HUGEINT and upper >= 1 << 63:
            upper -= 1 << 64
        return (upper << 64) | p[2 * r]
    return ctypes.cast(data, ctypes.POINTER(CHUNK_INTS[store]))[r]


def decimal_text(n, scale):
    """A DECIMAL's text from its scaled integer: `3.37500`, `-0.005`."""
    digits = str(abs(n)).rjust(scale + 1, '0')
    text = digits[:len(digits) - scale] + ('.' + digits[len(digits) - scale:] if scale else '')
    return ('-' if n < 0 else '') + text


def date_text(days):
    import datetime
    return (datetime.date(1970, 1, 1) + datetime.timedelta(days=days)).isoformat()


def time_text(micros):
    seconds, frac = divmod(micros, 1000000)
    text = '%02d:%02d:%02d' % (seconds // 3600, seconds // 60 % 60, seconds % 60)
    return text + ('.%06d' % frac).rstrip('0') if frac else text


def timestamp_text(micros):
    days, rest = divmod(micros, 86400 * 1000000)
    return date_text(days) + ' ' + time_text(rest)


def json_item(cell):
    """A list element's cell as JSON (03 R300): numbers and booleans as
    themselves, the rest as strings of their text, NULL as null."""
    if cell == 'Null':
        return None
    (tag, v), = cell.items()
    if tag in ('Int', 'Bool'):
        return v
    if tag == 'Real':
        if v != v or v in (float('inf'), float('-inf')):
            raise ValueError('a list element %r has no JSON form' % v)
        return v
    if tag == 'Text':
        return v
    raise ValueError('the relay reads no list of %s elements' % tag)


def chunk_cell(info, vec, data, valid, r):
    """One cell of a data chunk's vector, of the column described by `info`."""
    lib = library()
    typ = info['id']
    if valid and not (valid[r // 64] >> (r % 64)) & 1:
        return 'Null'
    if typ == T_BOOLEAN:
        return {'Bool': bool(ctypes.cast(data, ctypes.POINTER(ctypes.c_uint8))[r])}
    if typ in CHUNK_INTS or typ in (T_HUGEINT, T_UHUGEINT):
        n = stored_int(typ, data, r)
        return {'Int': n} if -(1 << 63) <= n < (1 << 63) else {'Text': str(n)}
    if typ in (T_FLOAT, T_DOUBLE):
        return {'Real': ctypes.cast(data, ctypes.POINTER(ctypes.c_float if typ == T_FLOAT else ctypes.c_double))[r]}
    if typ == T_DECIMAL:
        return {'Text': decimal_text(stored_int(info['store'], data, r), info['scale'])}
    if typ == T_ENUM:
        return {'Text': info['labels'][stored_int(info['store'], data, r)]}
    if typ == T_DATE:
        return {'Text': date_text(ctypes.cast(data, ctypes.POINTER(ctypes.c_int32))[r])}
    if typ == T_TIME:
        return {'Text': time_text(ctypes.cast(data, ctypes.POINTER(ctypes.c_int64))[r])}
    if typ == T_TIMESTAMP:
        return {'Text': timestamp_text(ctypes.cast(data, ctypes.POINTER(ctypes.c_int64))[r])}
    if typ == T_TIMESTAMP_TZ:
        return {'Text': utc_text(ctypes.cast(data, ctypes.POINTER(ctypes.c_int64))[r])}
    if typ == T_UUID:
        # A 128-bit integer whose top bit is flipped.
        p = ctypes.cast(data, ctypes.POINTER(ctypes.c_uint64))
        h = '%032x' % ((((p[2 * r + 1]) ^ (1 << 63)) << 64) | p[2 * r])
        return {'Text': '-'.join([h[:8], h[8:12], h[12:16], h[16:20], h[20:]])}
    if typ in (T_VARCHAR, T_BLOB):
        # duckdb_string_t: a length, then the bytes inline (12 or fewer) or a pointer.
        base = data + 16 * r
        n = ctypes.c_uint32.from_address(base).value
        raw = ctypes.string_at(base + 4, n) if n <= 12 else ctypes.string_at(ctypes.c_void_p.from_address(base + 8).value, n)
        return {'Bytes': list(raw)} if typ == T_BLOB else {'Text': raw.decode()}
    if typ == T_LIST:
        # duckdb_list_entry: an offset and a length into the child vector; the
        # cell is the text of a JSON array (03 R300, R420).
        if info['item']['id'] in (T_LIST, T_STRUCT, T_MAP, T_ARRAY, T_BLOB):
            raise ValueError('the relay reads no list of %s elements' % info['item']['name'])
        p = ctypes.cast(data, ctypes.POINTER(ctypes.c_uint64))
        offset, length = p[2 * r], p[2 * r + 1]
        child = lib.duckdb_list_vector_get_child(vec)
        cdata, cvalid = lib.duckdb_vector_get_data(child), lib.duckdb_vector_get_validity(child)
        items = [json_item(chunk_cell(info['item'], child, cdata, cvalid, k)) for k in range(offset, offset + length)]
        return {'Text': json.dumps(items, separators=(',', ':'), ensure_ascii=False)}
    raise ValueError('the relay reads no column of type %s by data chunks' % info['name'])


class LibConn:
    """One connection of libduckdb: prepared statements, typed cells."""

    def __init__(self, relay, n, db):
        self.lib = db.lib
        self.relay = relay
        self.n = n
        self.con = ctypes.c_void_p()
        if self.lib.duckdb_connect(db.db, ctypes.byref(self.con)) != 0:
            raise RuntimeError('duckdb_connect failed')
        self.depth = 0
        self.closed = False
        self.open_error = None
        bad = self.run("SET TimeZone = 'UTC'", [], False)
        if 'Server' in bad:
            self.open_error = (bad['Server']['code'], bad['Server']['message'])

    def alive(self):
        return not self.closed

    def bind(self, st, i, p):
        lib = self.lib
        if p == 'Null':
            return lib.duckdb_bind_null(st, i)
        (tag, v), = p.items()
        if tag == 'Bool':
            return lib.duckdb_bind_boolean(st, i, bool(v))
        if tag == 'Int':
            return lib.duckdb_bind_int64(st, i, int(v))
        if tag == 'Real':
            return lib.duckdb_bind_double(st, i, float(v))
        if tag in ('Text', 'Typed'):
            b = (v['text'] if tag == 'Typed' else v).encode()
            return lib.duckdb_bind_varchar_length(st, i, b, len(b))
        if tag == 'Bytes':
            b = bytes(v)
            return lib.duckdb_bind_blob(st, i, b, len(b))
        raise ValueError('cannot bind %r' % (p,))

    def cell(self, res, col, row, typ):
        lib = self.lib
        if lib.duckdb_value_is_null(res, col, row):
            return 'Null'
        if typ == T_BOOLEAN:
            return {'Bool': bool(lib.duckdb_value_boolean(res, col, row))}
        if typ in T_INTS:
            text = lib_text(lib, lib.duckdb_value_varchar(res, col, row))
            n = int(text)
            return {'Int': n} if -(1 << 63) <= n < (1 << 63) else {'Text': text}
        if typ in (T_FLOAT, T_DOUBLE):
            return {'Real': float(lib.duckdb_value_double(res, col, row))}
        if typ == T_BLOB:
            b = lib.duckdb_value_blob(res, col, row)
            data = list(ctypes.string_at(b.data, b.size)) if b.size else []
            if b.data:
                lib.duckdb_free(b.data)
            return {'Bytes': data}
        text = lib_text(lib, lib.duckdb_value_varchar(res, col, row))
        if typ in (T_LIST, T_STRUCT, T_MAP, T_ARRAY):
            return {'Typed': {'type_name': 'duckdb', 'text': text}}
        return {'Text': text}

    def chunked(self, res, infos):
        """The rows of a result read by data chunks (the value API cannot be
        mixed with them): a result with a UUID, TIMESTAMPTZ or LIST column."""
        lib = self.lib
        out = []
        for k in range(lib.duckdb_result_chunk_count(res)):
            chunk = ctypes.c_void_p(lib.duckdb_result_get_chunk(res, k))
            try:
                size = lib.duckdb_data_chunk_get_size(chunk)
                cols = []
                for c, info in enumerate(infos):
                    vec = lib.duckdb_data_chunk_get_vector(chunk, c)
                    cols.append((info, vec, lib.duckdb_vector_get_data(vec), lib.duckdb_vector_get_validity(vec)))
                for r in range(size):
                    out.append([chunk_cell(info, vec, data, valid, r) for info, vec, data, valid in cols])
            finally:
                lib.duckdb_destroy_data_chunk(ctypes.byref(chunk))
        return out

    def script(self, text):
        """A script (03 R419): the whole text through `duckdb_query`, which
        runs its statements in turn and stops at the first error; the
        statements before it stay (each commits alone outside a
        transaction). A failed script that began a transaction of its own
        leaves it open and aborted, so the relay rolls it back when the
        connection was in none."""
        if self.open_error:
            return rc.server(*self.open_error)
        lib = self.lib
        res = DuckResult()
        timer = threading.Timer(rc.REQUEST_SECONDS, lambda: lib.duckdb_interrupt(self.con))
        timer.start()
        started = time.monotonic()
        try:
            state = lib.duckdb_query(self.con, text.encode(), ctypes.byref(res))
            try:
                if state == 0:
                    return rc.script_reply()
                if time.monotonic() - started >= rc.REQUEST_SECONDS:
                    raise rc.Timeout()
                why = lib.duckdb_result_error(ctypes.byref(res))
                answer = rc.server(*error_of(why.decode() if why else 'the script failed'))
            finally:
                lib.duckdb_destroy_result(ctypes.byref(res))
        finally:
            timer.cancel()
        if not self.depth and re.search(r'(^|;)\s*(BEGIN|START)\b', text, re.IGNORECASE):
            self.run('ROLLBACK', [], False)
        return answer

    def run(self, sql, params, returns_rows):
        """One statement: prepared and bound, or (a statement with no
        parameters that cannot be prepared) run as it is."""
        lib = self.lib
        res = DuckResult()
        st = ctypes.c_void_p()
        timer = threading.Timer(rc.REQUEST_SECONDS, lambda: lib.duckdb_interrupt(self.con))
        timer.start()
        started = time.monotonic()
        try:
            if lib.duckdb_prepare(self.con, sql.encode(), ctypes.byref(st)) != 0:
                why = lib.duckdb_prepare_error(st)
                why = why.decode() if why else 'prepare failed'
                lib.duckdb_destroy_prepare(ctypes.byref(st))
                if params:
                    return rc.server(*error_of(why))
                state = lib.duckdb_query(self.con, sql.encode(), ctypes.byref(res))
            else:
                try:
                    for i, p in enumerate(params, 1):
                        try:
                            if self.bind(st, i, p) != 0:
                                return rc.server('Invalid Input Error', 'cannot bind parameter %d of %d' % (i, lib.duckdb_nparams(st)))
                        except ValueError as e:
                            return rc.server('relay-bind', str(e))
                    state = lib.duckdb_execute_prepared(st, ctypes.byref(res))
                finally:
                    lib.duckdb_destroy_prepare(ctypes.byref(st))
            try:
                if state != 0:
                    if time.monotonic() - started >= rc.REQUEST_SECONDS:
                        raise rc.Timeout()
                    why = lib.duckdb_result_error(ctypes.byref(res))
                    return rc.server(*error_of(why.decode() if why else 'the statement failed'))
                rows = []
                if returns_rows:
                    ncol = lib.duckdb_column_count(ctypes.byref(res))
                    nrow = lib.duckdb_row_count(ctypes.byref(res))
                    if nrow > rc.MAX_ROWS:
                        return rc.server('relay-rows', 'more than %d rows' % rc.MAX_ROWS)
                    names = [lib.duckdb_column_name(ctypes.byref(res), c).decode() for c in range(ncol)]
                    types = [lib.duckdb_column_type(ctypes.byref(res), c) for c in range(ncol)]
                    infos = column_types(lib, ctypes.byref(res), ncol)
                    columns = [{'name': names[c], 'type_name': infos[c]['name']} for c in range(ncol)]
                    if T_CHUNKED & set(types):
                        try:
                            rows = [[{'name': names[c], 'cell': cell} for c, cell in enumerate(r)] for r in self.chunked(res, infos)]
                        except ValueError as e:
                            return rc.server('relay-type', str(e))
                    else:
                        for r in range(nrow):
                            rows.append([{'name': names[c], 'cell': self.cell(ctypes.byref(res), c, r, types[c])} for c in range(ncol)])
                affected = 0 if returns_rows else lib.duckdb_rows_changed(ctypes.byref(res))
                reply = {'rows': rows, 'affected': affected, 'tag': rc.tag_of(sql)}
                if returns_rows:
                    reply['columns'] = columns
                return {'Reply': reply}
            finally:
                lib.duckdb_destroy_result(ctypes.byref(res))
        finally:
            timer.cancel()

    def execute(self, request):
        if self.open_error:
            return rc.server(*self.open_error)
        sql = request['sql'].rstrip().rstrip(';')
        contend = self.relay.contend_for(self, sql)
        answer = self.run(sql, request['params'], request['returns_rows'])
        if contend:
            contend.done(answer)
        word = rc.first_word(sql)
        if word in ('BEGIN', 'START') and 'Reply' in answer:
            self.depth = 1
        elif word in ('COMMIT', 'END', 'ROLLBACK', 'ABORT'):
            self.depth = 0
        return answer

    def in_transaction(self):
        return self.depth > 0

    def close(self):
        if not self.closed:
            self.lib.duckdb_disconnect(ctypes.byref(self.con))
            self.closed = True

    def kill(self):
        self.lib.duckdb_interrupt(self.con)
        self.close()


class Contend:
    """The second session of a conflict test (03 R135): a script on its own
    connection, in a thread, that waits at `-- wait` for the app's request."""

    def __init__(self, relay, group, lines):
        self.lines = lines
        self.conn = LibConn(relay, -1, relay.database(group))
        self.ready = threading.Event()
        self.answered = threading.Event()
        self.log = []
        self.thread = threading.Thread(target=self.main, daemon=True)
        self.thread.start()
        if not self.ready.wait(10):
            raise rc.Timeout()

    def main(self):
        try:
            for line in self.lines:
                if line.strip() == '-- wait':
                    self.ready.set()
                    self.answered.wait(rc.REQUEST_SECONDS)
                    continue
                self.log.append((line, self.conn.run(line, [], False)))
        finally:
            self.ready.set()
            self.conn.close()

    def done(self, answer):
        self.answered.set()
        self.thread.join(rc.REQUEST_SECONDS)
        print('# contend: the app got %s; the script ran %s' % (json.dumps(answer)[:200], json.dumps(self.log)[:400]), file=sys.stderr, flush=True)


class DuckdbRelay(rc.Relay):
    name = 'duckdb'

    def __init__(self, lib=False, contend=None):
        super().__init__()
        self.lib = lib
        self.dir = os.path.join(REPO, '.tmp', 'relay-duckdb', str(os.getpid()))
        shutil.rmtree(self.dir, ignore_errors=True)
        os.makedirs(self.dir)
        self.tmp = os.path.join(self.dir, 'tmp')
        os.makedirs(self.tmp)
        self.dbs = {}
        self.contend = None
        if contend:
            with open(contend, encoding='utf8') as f:
                lines = [l.rstrip('\n') for l in f if l.strip()]
            if not lines[0].startswith('match: '):
                raise ValueError('the first line of %s is not `match: <text>`' % contend)
            self.contend = (lines[0][len('match: '):], lines[1:])
        self.contended = False

    def database(self, group):
        if group not in self.dbs:
            self.dbs[group] = LibDb(os.path.join(self.dir, 'g%d.duckdb' % group))
        return self.dbs[group]

    def open(self, n, group, fresh):
        if self.lib:
            return LibConn(self, n, self.database(group))
        return Conn(self, n, os.path.join(self.dir, 'g%d.duckdb' % group))

    def contend_for(self, conn, sql):
        """The second session, the first time a request matches (once per run)."""
        if self.contend is None or self.contended or self.contend[0] not in sql:
            return None
        self.contended = True
        return Contend(self, (conn.n + 1) // 2, self.contend[1])

    def version(self):
        a = self.answer({'sql': 'SELECT version() AS v', 'params': [], 'columns': ['v'], 'returns_rows': True})
        return 'DuckDB %s' % a['Reply']['rows'][0][0]['cell']['Text']

    def close(self):
        super().close()
        for db in self.dbs.values():
            db.close()
        self.dbs = {}
        shutil.rmtree(self.dir, ignore_errors=True)


def make_relay():
    """The relay of the command line: `--lib` and `--contend FILE` come first."""
    lib = False
    contend = None
    while len(sys.argv) > 1 and sys.argv[1] in ('--lib', '--contend'):
        flag = sys.argv.pop(1)
        if flag == '--lib':
            lib = True
        else:
            contend = sys.argv.pop(1)
    if contend and not lib:
        raise SystemExit('--contend needs --lib')
    return DuckdbRelay(lib=lib, contend=contend)


if __name__ == '__main__':
    if len(sys.argv) > 1 and sys.argv[1] in ('--lib', '--contend'):
        relay = make_relay()
        sys.exit(rc.main(lambda: relay, __doc__))
    sys.exit(rc.main(DuckdbRelay, __doc__))
