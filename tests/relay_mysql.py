#!/usr/bin/env python3
"""The MySQL 8.4 relay of Phase 12.0 (19 §5.1, 03 R109).

Usage: relay_mysql.py [--contend FILE] BINARY [ARGS...] | --lines FILE
       (tests/relay_common.py)

Needs the container of scripts/mysql_local.sh (MYSQL_CONTAINER, default
reify-mysql-local). Each connection is one `docker exec -i <c> mysqlsh --py
--file <side>` with a classic session over the server's Unix socket, where
<side> is this checkout's tests/relay/mysqlsh_side.py, copied into the
container under the hash of its text (the container's /relay mount is the
checkout that started it). The root password goes to the shell on its stdin
(`--passwords-from-stdin`), never on a command line.

Scripts (03 R419): `{"script": text}` runs each statement of the shell's
splitter (`mysql.split_script`) on the connection's session, up to the first
error. Replies carry `columns` with the shell's type names (03 R421).

Databases: `reify_g<group>` (tests/relay_common.py), dropped and made again
when the relay first opens a connection of the group. With RELAY_MYSQL_KEEP=1
the database is kept (made when it is not there), so that two relays share
it (scripts/race.sh mysql).

Busy guard: MySQL 8.4 has no `@@in_transaction` (20 F-12.0.2), so the relay
counts: a connection is in a transaction from a `START TRANSACTION` or `BEGIN`
that succeeds until a `COMMIT` or `ROLLBACK` (not `ROLLBACK TO`), a
statement that commits by itself (DDL), or a deadlock (error 1213), which
rolls back the whole transaction.

`--contend FILE` (03 R135): the first line of FILE is `match: <text>`; the
first request whose `sql` holds the text starts the rest of FILE (one
statement per line) on a second session of that request's database. The
lines before `-- wait` run first; then the request runs. After its answer the
script goes on in a thread, and the app gets the answer only when the
script's next statement has been sent and 1 s has passed, so that a
statement of the script that waits for the app's lock is waiting when the
app sends its next request (a real deadlock, error 1213). Once per run.
"""
import hashlib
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
CONTAINER = os.environ.get('MYSQL_CONTAINER', 'reify-mysql-local')
PASSWORD_FILE = os.path.join(REPO, '.tmp', 'mysql-local', 'password')
SIDE_HOME = '/var/lib/mysql-files/relay'
IMPLICIT_COMMIT = {'CREATE', 'ALTER', 'DROP', 'RENAME', 'TRUNCATE', 'LOCK', 'UNLOCK', 'GRANT', 'REVOKE'}


SIDE_SOURCE = os.path.join(REPO, 'tests', 'relay', 'mysqlsh_side.py')
_side_path = None


def side_path():
    """The side script of this checkout, copied into the container once per
    relay process under a name of its content's hash. The container's mount
    /relay is the tests/relay/ of the checkout that started it, which may be
    another worktree (20 F-15n.1)."""
    global _side_path
    if _side_path is None:
        with open(SIDE_SOURCE, 'rb') as f:
            body = f.read()
        path = '%s/side-%s.py' % (SIDE_HOME, hashlib.sha256(body).hexdigest()[:16])
        subprocess.run(['docker', 'exec', '-i', CONTAINER, 'sh', '-c',
                        'mkdir -p %s && cat > %s.%d && mv %s.%d %s' % (SIDE_HOME, path, os.getpid(), path, os.getpid(), path)],
                       input=body, stdout=subprocess.DEVNULL, check=True, timeout=30)
        _side_path = path
    return _side_path


class Conn:
    def __init__(self, relay, n, db, fresh):
        self.relay = relay
        self.tag = 'c%d_%d_%d' % (os.getpid(), n, int(time.time() * 1000) % 100000000)
        script = ('mkdir -p %s && echo $$ > %s/pid.%s && exec mysqlsh --py --uri root@localhost '
                  '--socket=/var/run/mysqld/mysqld.sock --passwords-from-stdin --file %s') % (SIDE_HOME, SIDE_HOME, self.tag, side_path())
        self.proc = rc.Proc(['docker', 'exec', '-i', '-e', 'HOME=' + SIDE_HOME, '-e', 'MYSQLSH_USER_CONFIG_HOME=' + SIDE_HOME,
                             '-e', 'LC_ALL=C', CONTAINER, 'sh', '-c', script])
        self.tx = False
        with open(PASSWORD_FILE) as f:
            self.proc.write(f.read().strip() + '\n')
        self.proc.read_until(lambda ls: next((i for i, l in enumerate(ls) if rc.MARK + 'READY' in l), None),
                             time.monotonic() + rc.REQUEST_SECONDS)
        if fresh and os.environ.get('RELAY_MYSQL_KEEP') != '1':
            self.must('DROP DATABASE IF EXISTS `%s`' % db)
        self.must('CREATE DATABASE IF NOT EXISTS `%s` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_bin' % db)
        self.must('USE `%s`' % db)

    def must(self, sql):
        a = self.raw({'sql': sql, 'params': [], 'returns_rows': False})
        if 'Server' in a:
            raise RuntimeError('%s: %s' % (sql, a['Server']['message']))

    def alive(self):
        return self.proc.p.poll() is None

    def raw(self, request):
        self.proc.write(json.dumps({'sql': request['sql'], 'params': request['params'], 'returns_rows': request['returns_rows']}) + '\n')
        return self.answer_line()

    def answer_line(self):
        lines = self.proc.read_until(lambda ls: next((i for i, l in enumerate(ls) if l.startswith(rc.MARK + 'J')), None),
                                     time.monotonic() + rc.REQUEST_SECONDS)
        return json.loads(lines[-1][2:])

    def track(self, sql, ok, code=''):
        """The count of the transaction after one statement."""
        word = rc.first_word(sql)
        if ok:
            if word == 'START' or (word == 'BEGIN' and not re.match(r'\s*BEGIN\s+NOT\b', sql, re.I)):
                self.tx = True
            elif word == 'COMMIT' or (word == 'ROLLBACK' and not re.match(r'\s*ROLLBACK\s+(WORK\s+)?TO\b', sql, re.I)):
                self.tx = False
            elif word in IMPLICIT_COMMIT:
                self.tx = False
        elif word in ('COMMIT', 'ROLLBACK') and not re.match(r'\s*ROLLBACK\s+(WORK\s+)?TO\b', sql, re.I):
            self.tx = False
        elif code == '1213':
            # A deadlock rolls back the whole transaction (20 F-12.0.6).
            self.tx = False

    def execute(self, request):
        contend = self.relay.contend_for(self, request['sql']) if self.relay else None
        answer = self.raw(request)
        if contend:
            contend.done(answer)
        self.track(request['sql'], 'Reply' in answer, '' if 'Reply' in answer else answer['Server']['code'])
        return answer

    def script(self, text):
        """A script (03 R419): the side splits it with the shell's splitter
        and runs each statement on this session, up to the first error. A
        driver sends it in one COM_QUERY with CLIENT_MULTI_STATEMENTS, where
        `DELIMITER` (a client command) is a syntax error: refused here too."""
        if re.search(r'^\s*DELIMITER\s', text, re.I | re.M):
            return rc.server('relay-script', 'DELIMITER is a command of the mysql client, not SQL',
                             hint='a driver sends a script in one COM_QUERY (CLIENT_MULTI_STATEMENTS); the server reads a procedure body whole')
        self.proc.write(json.dumps({'script': text}) + '\n')
        answer = self.answer_line()
        ran = answer.pop('ran', [])
        for stmt in ran:
            self.track(stmt, True)
        if 'Server' in answer:
            self.track('', False, answer['Server']['code'])
        return answer

    def in_transaction(self):
        return self.tx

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
            self.log.append((line, self.conn.raw({'sql': line, 'params': [], 'returns_rows': False})))
        self.rest = lines[cut + 1:]
        self.sent = threading.Event()
        self.thread = None

    def main(self):
        try:
            for line in self.rest:
                self.sent.set()
                self.log.append((line, self.conn.raw({'sql': line, 'params': [], 'returns_rows': False})))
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


class MysqlRelay(rc.Relay):
    name = 'mysql'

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
        a = self.answer({'sql': 'SELECT VERSION() AS v', 'params': [], 'columns': ['v'], 'returns_rows': True})
        return 'MySQL %s' % a['Reply']['rows'][0][0]['cell']['Text']


if __name__ == '__main__':
    contend = None
    if len(sys.argv) > 2 and sys.argv[1] == '--contend':
        sys.argv.pop(1)
        contend = sys.argv.pop(1)
    sys.exit(rc.main(lambda: MysqlRelay(contend), __doc__))
