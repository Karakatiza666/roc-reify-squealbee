#!/usr/bin/env python3
"""The must-not-compile harness (05 §13).

Usage: python3 -I tests/must_not_compile.py ROC [CASE_SUBSTRING] [--root=DIR]

With `--root=DIR`, the cases are DIR/tests/must-not-compile/ and
DIR/tests/must-compile/ (the external plugins of Phase 9 use `--root=external`).

Each `NAME.roc` under tests/must-not-compile/ must fail `roc check`, and its
report must contain every line of `NAME.expected`, the file next to it:

  - the first line is the place of the error, `NAME.roc:LINE:COLUMN`;
  - every other line is a fragment of the report, such as the error title or
    the translator's reason.

Whitespace runs are compared as one space, so a fragment may span a line
break of the report. The report must have exactly one error, unless the
`.expected` file has a line `errors: N`. A case that fails for another reason
than the one it names therefore fails here.

A `.expected` file with a line `known failure: REASON` names a compiler bug that
lets the case compile. Such a case is reported as `known` and fails nothing. When
it is refused again it fails here, so that the line is removed.

Each `NAME.roc` under tests/must-compile/ is a control: `roc check` must
pass. Most controls are the negative cases with the mistake taken out, so a
negative case cannot pass only because the program is broken elsewhere.

Cases in a `proto/` subdirectory run against the design prototype in proto/
(05 Appendix A), because the package has no translator yet: each is copied,
with the prototype's modules, into its own directory under .tmp/harness/.
Other cases import the package through `../../src/main.roc` and run in place.

Every `roc check` runs alone in a memory-capped scope with a time limit
(scripts/capped.sh). The exit code is 1 when any case fails.
"""
import os
import re
import shutil
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CAPPED = os.path.join(REPO, 'scripts', 'capped.sh')
WORK = os.path.join(REPO, '.tmp', 'harness')
PROTO = os.path.join(REPO, 'proto')
TIME_LIMIT = '300'
MEMORY = '16G'
COMPILED = 'it compiled'
KNOWN_FAILURE = 'known failure: '


def env():
    e = dict(os.environ)
    e['TMPDIR'] = os.path.join(REPO, '.tmp', 'tmp')
    e.setdefault('ROC_CACHE_DIR', os.path.join(REPO, '.cache', 'roc'))
    e['XDG_CACHE_HOME'] = os.path.join(REPO, '.cache', 'xdg')
    e['NO_COLOR'] = '1'
    for d in (e['TMPDIR'], e['ROC_CACHE_DIR'], e['XDG_CACHE_HOME']):
        os.makedirs(d, exist_ok=True)
    return e


def squash(s):
    return re.sub(r'\s+', ' ', s).strip()


def place(path):
    """Where to run a case from: in place, or a fresh copy next to the prototype."""
    if os.path.basename(os.path.dirname(path)) != 'proto':
        return path
    name = os.path.splitext(os.path.basename(path))[0]
    kind = os.path.basename(os.path.dirname(os.path.dirname(path)))
    d = os.path.join(WORK, kind, name)
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    for f in os.listdir(PROTO):
        if f.endswith('.roc'):
            shutil.copy(os.path.join(PROTO, f), d)
    shutil.copy(path, d)
    return os.path.join(d, os.path.basename(path))


def check(roc, path):
    target = place(path)
    p = subprocess.run([CAPPED, MEMORY, TIME_LIMIT, roc, 'check', os.path.basename(target)],
                       cwd=os.path.dirname(target), env=env(), capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def cases(base, kind, only):
    root = os.path.join(base, 'tests', kind)
    found = []
    for d in (root, os.path.join(root, 'proto')):
        if os.path.isdir(d):
            found += [os.path.join(d, f) for f in sorted(os.listdir(d)) if f.endswith('.roc')]
    return [f for f in found if only in os.path.basename(f)]


def expected_file(path):
    return os.path.splitext(path)[0] + '.expected'


def known_failure(path):
    """The reason on the case's `known failure:` line, or None."""
    if not os.path.exists(expected_file(path)):
        return None
    for l in open(expected_file(path)):
        if l.startswith(KNOWN_FAILURE):
            return l[len(KNOWN_FAILURE):].strip()
    return None


def negative(roc, path):
    expected_path = expected_file(path)
    if not os.path.exists(expected_path):
        return 'no .expected file next to it'
    lines = [l.rstrip('\n') for l in open(expected_path) if l.strip() and not l.startswith(KNOWN_FAILURE)]
    errors = 1
    fragments = []
    for l in lines:
        m = re.match(r'errors: (\d+)$', l)
        if m:
            errors = int(m.group(1))
        else:
            fragments.append(l)
    rc, out = check(roc, path)
    if rc == 124:
        return 'roc check hit the time limit'
    if rc == 0:
        return COMPILED
    flat = squash(out)
    missing = [f for f in fragments if squash(f) not in flat]
    if missing:
        heads = [l for l in out.splitlines() if l.startswith('── ')][:5]
        return 'the report lacks %s; its errors: %s' % ('; '.join(repr(m) for m in missing), ' | '.join(heads) or out[-400:])
    m = re.search(r'── (\d+) errors? and', out)
    if not m or int(m.group(1)) != errors:
        return 'expected %d error(s), the report says %s' % (errors, m.group(1) if m else 'none')
    return None


def positive(roc, path):
    rc, out = check(roc, path)
    if rc == 124:
        return 'roc check hit the time limit'
    if rc != 0:
        heads = [l for l in out.splitlines() if l.startswith('── ')][:5]
        return 'it did not compile: ' + (' | '.join(heads) or out[-400:])
    return None


def main():
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    args = [a for a in sys.argv[1:] if not a.startswith('--root=')]
    roots = [a[len('--root='):] for a in sys.argv[1:] if a.startswith('--root=')]
    base = os.path.abspath(roots[-1]) if roots else REPO
    roc = args[0]
    if '/' in roc:
        roc = os.path.abspath(roc)
    only = args[1] if len(args) > 1 else ''
    failures = 0
    total = 0
    for kind, run in (('must-not-compile', negative), ('must-compile', positive)):
        for path in cases(base, kind, only):
            total += 1
            rel = os.path.relpath(path, REPO)
            why = run(roc, path)
            known = known_failure(path)
            if known and why == COMPILED:
                print('known %s: it compiled (%s)' % (rel, known))
                continue
            if known and not why:
                why = 'it is refused again: remove its `known failure:` line (%s)' % known
            if why:
                failures += 1
                print('FAIL %s: %s' % (rel, why))
            else:
                print('ok   %s' % rel)
    print('%d cases, %d failed' % (total, failures))
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
