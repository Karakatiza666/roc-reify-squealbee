"""The docs snippet check (05 §15.1, "Snippet rule").

Usage: python3 -I scripts/doc_snippets.py ROOT DOC.md [DOC.md ...]

Every fenced `roc` block in a doc must come right after a marker line that
names the file it is taken from, relative to ROOT:

    <!-- snippet: docs/guide/snippets/connect.roc -->         the whole file
    <!-- snippet: docs/guide/snippets/connect.roc#open -->    the lines between
                                                             `# snippet: open` and
                                                             `# snippet end: open`

A marker may also name a non-Roc file (SQL, shell); then the block after it is
checked the same way, whatever its fence language. The check fails when the
text of a block differs from its source, when a `roc` block has no marker, or
when a marker names a missing file or cut. It prints the names of the
snippet files, one per line, so that the caller can `roc check` them.

The error catalogue: in a table row that names a must-not-compile case
(`tests/must-not-compile/NAME.roc`), each code span of the second cell (the
message) must be part of the case's `NAME.expected` (the fragments that the
harness finds in the compiler's report), so the quoted messages are the
compiler's.
"""

import re
import sys
from pathlib import Path

MARKER = re.compile(r"^<!-- snippet: ([^#\s]+)(?:#([\w-]+))? -->$")
FENCE = re.compile(r"^```(\w*)\s*$")


def source_text(root: Path, rel: str, cut: str | None) -> str:
    path = root / rel
    if not path.is_file():
        raise ValueError(f"the snippet file {rel} does not exist")
    lines = path.read_text().splitlines()
    if cut is None:
        return "\n".join(lines)
    start = f"# snippet: {cut}"
    end = f"# snippet end: {cut}"
    stripped = [line.strip() for line in lines]
    if start not in stripped or end not in stripped:
        raise ValueError(f"{rel} has no cut `{cut}` (`{start}` .. `{end}`)")
    a = stripped.index(start)
    b = stripped.index(end)
    body = lines[a + 1 : b]
    # A cut inside a function body loses its common indentation.
    indents = [len(line) - len(line.lstrip("\t")) for line in body if line.strip()]
    drop = min(indents) if indents else 0
    return "\n".join(line[drop:] for line in body)


CASE = re.compile(r"`((?:external/)?tests/must-not-compile/[\w-]+)\.roc`")
SPAN = re.compile(r"(`+)(.+?)\1")


def squash(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip()


def check_catalogue(root: Path, doc: Path, line: str, at: int) -> list[str]:
    m = CASE.search(line)
    if not m or not line.startswith("|"):
        return []
    cells = [c.strip() for c in line.strip().strip("|").split(" | ")]
    if len(cells) < 2:
        return []
    expected = root / (m.group(1) + ".expected")
    if not expected.is_file():
        return [f"{doc}:{at}: {expected} does not exist"]
    report = squash(" ".join(expected.read_text().splitlines()[1:]))
    problems = []
    for span in SPAN.finditer(cells[1]):
        text = squash(span.group(2))
        if len(text) > 3 and text not in report:
            problems.append(f"{doc}:{at}: `{text}` is not in {expected.relative_to(root)}")
    return problems


def check(root: Path, doc: Path, used: set[str]) -> list[str]:
    problems = []
    lines = doc.read_text().splitlines()
    i = 0
    pending = None
    while i < len(lines):
        line = lines[i]
        m = MARKER.match(line.strip())
        if m:
            pending = (m.group(1), m.group(2), i + 1)
            i += 1
            continue
        f = FENCE.match(line)
        if f and line.startswith("```"):
            lang = f.group(1)
            j = i + 1
            while j < len(lines) and lines[j].strip() != "```":
                j += 1
            block = "\n".join(lines[i + 1 : j])
            if pending is not None:
                rel, cut, at = pending
                try:
                    want = source_text(root, rel, cut)
                    if block != want:
                        problems.append(f"{doc}:{i + 1}: the block differs from {rel}{'#' + cut if cut else ''}")
                    used.add(rel)
                except ValueError as e:
                    problems.append(f"{doc}:{at}: {e}")
            elif lang == "roc":
                problems.append(f"{doc}:{i + 1}: a roc block with no `<!-- snippet: .. -->` marker")
            pending = None
            i = j + 1
            continue
        problems += check_catalogue(root, doc, line, i + 1)
        if line.strip():
            pending = None
        i += 1
    return problems


def main() -> int:
    root = Path(sys.argv[1])
    problems: list[str] = []
    used: set[str] = set()
    for name in sys.argv[2:]:
        problems += check(root, Path(name), used)
    for p in problems:
        print(p, file=sys.stderr)
    for rel in sorted(used):
        print(rel)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
