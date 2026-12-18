#!/usr/bin/env python3
# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Checks relative links in README.md and docs/**/*.md (make docs-check).

A link must point to an existing file and, if it has a #fragment, to a heading
of that file. Heading anchors follow GitHub's rule, which the VS Code preview
shares. Fenced code blocks are skipped. Prints each broken link as file:line and
exits non-zero if there is any. Web links are not checked.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LINK = re.compile(r"\[(?:`[^`]*`|[^\]`])*\]\(([^)\s]+)\)")
HEADING = re.compile(r"#{1,6}\s+(.*?)\s*$")


def text_lines(path: Path):
    """Yields (line number, line) outside fenced code blocks."""
    in_code = False
    for number, line in enumerate(path.read_text().splitlines(), 1):
        if line.lstrip().startswith("```"):
            in_code = not in_code
        elif not in_code:
            yield number, line


def anchors(path: Path) -> set[str]:
    """Heading anchors: lower case, punctuation dropped, spaces to hyphens."""
    found: dict[str, int] = {}
    result = set()
    for _, line in text_lines(path):
        m = HEADING.match(line)
        if not m:
            continue
        title = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", m[1]).lower()
        slug = re.sub(r"[^\w\- ]", "", title).replace(" ", "-")
        repeat = found.get(slug, 0)
        found[slug] = repeat + 1
        result.add(f"{slug}-{repeat}" if repeat else slug)
    return result


def main() -> int:
    links = 0
    broken = []
    for doc in [ROOT / "README.md", *sorted((ROOT / "docs").rglob("*.md"))]:
        for number, line in text_lines(doc):
            for target in LINK.findall(line):
                if re.match(r"[a-z]+:", target):
                    continue
                links += 1
                name, _, fragment = target.partition("#")
                dest = (doc.parent / name).resolve() if name else doc
                if not dest.exists():
                    why = "no such file"
                elif fragment and fragment not in anchors(dest):
                    why = "no such heading"
                else:
                    continue
                broken.append(f"{doc.relative_to(ROOT)}:{number}: {target}: {why}")
    print("\n".join(broken + [f"{links} links checked, {len(broken)} broken"]))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
