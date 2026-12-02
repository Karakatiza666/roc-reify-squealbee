"""The docs link check.

Usage: python3 -I scripts/doc_links.py DOC.md [DOC.md ...]

Each relative link in a doc (`[text](path)`, `[text](path#anchor)`,
`[text](#anchor)`) must name a file or folder that exists, relative to the
doc. When the link has an anchor and names a Markdown file (or the doc
itself), the anchor must be the slug of a heading of that file, as GitHub
makes it: lower case, the characters other than letters, digits, spaces, `-`
and `_` removed, each space a `-`, and `-1`, `-2`, .. after a repeated slug.
Links to other sites (`https:`, `mailto:`) are not checked. Text in code
blocks and code spans is not a link.
"""

import re
import sys
from pathlib import Path

FENCE = re.compile(r"^\s*(```|~~~)")
HEADING = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")
LINK = re.compile(r"(?<!!)\[(?:[^\[\]]|\[[^\]]*\])*\]\(([^()\s]+)(?:\s+\"[^\"]*\")?\)")
IMAGE = re.compile(r"!\[[^\]]*\]\(([^()\s]+)\)")
CODE_SPAN = re.compile(r"(`+).+?\1")
HTML_ANCHOR = re.compile(r"<a\s+(?:name|id)=\"([^\"]+)\"")


def prose_lines(text: str):
    """The lines outside fenced blocks, with their numbers."""
    inside = False
    for number, line in enumerate(text.splitlines(), 1):
        if FENCE.match(line):
            inside = not inside
            continue
        if not inside:
            yield number, line


def slug(heading: str) -> str:
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", heading)  # a link's text
    text = text.replace("`", "").lower()
    text = re.sub(r"[^\w\- ]", "", text)
    return text.replace(" ", "-")


def anchors(path: Path) -> set[str]:
    seen: dict[str, int] = {}
    found: set[str] = set()
    for _, line in prose_lines(path.read_text()):
        for name in HTML_ANCHOR.findall(line):
            found.add(name)
        m = HEADING.match(line)
        if not m:
            continue
        base = slug(m.group(2))
        n = seen.get(base, 0)
        seen[base] = n + 1
        found.add(base if n == 0 else f"{base}-{n}")
    return found


def check(doc: Path, cache: dict[Path, set[str]]) -> list[str]:
    problems = []
    for number, line in prose_lines(doc.read_text()):
        line = CODE_SPAN.sub("", line)
        targets = LINK.findall(line) + IMAGE.findall(line)
        for target in targets:
            if re.match(r"^[a-z][a-z0-9+.-]*:", target):
                continue  # https:, mailto: and other sites
            path_part, _, anchor = target.partition("#")
            path = (doc.parent / path_part).resolve() if path_part else doc.resolve()
            where = f"{doc}:{number}: {target}"
            if not path.exists():
                problems.append(f"{where}: no file {path_part}")
                continue
            if not anchor:
                continue
            if path.is_dir() or path.suffix != ".md":
                problems.append(f"{where}: an anchor on a file that is not Markdown")
                continue
            if path not in cache:
                cache[path] = anchors(path)
            if anchor not in cache[path]:
                problems.append(f"{where}: no heading with the anchor #{anchor}")
    return problems


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    cache: dict[Path, set[str]] = {}
    problems = []
    count = 0
    for name in argv[1:]:
        doc = Path(name)
        problems += check(doc, cache)
        count += 1
    for p in problems:
        print(p, file=sys.stderr)
    if problems:
        print(f"doc_links.py: {len(problems)} broken links", file=sys.stderr)
        return 1
    print(f"doc_links.py: the links of {count} docs are good", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
