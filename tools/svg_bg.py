#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Insert an opaque white background rect as the first child of an SVG root.

Idempotent: a file that already has the rect is left untouched.
Usage: svg_bg.py FILE.svg [FILE.svg ...]
"""
import re
import sys

RECT = '<rect x="0" y="0" width="100%" height="100%" fill="#ffffff"/>'
ROOT = re.compile(r"<svg\b[^>]*>", re.DOTALL)


def add_background(path):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    m = ROOT.search(text)
    if m is None:
        sys.exit(f"{path}: no <svg> root element")
    if text.startswith(RECT, m.end()):
        return
    with open(path, "w", encoding="utf-8") as f:
        f.write(text[: m.end()] + RECT + text[m.end():])


if __name__ == "__main__":
    for p in sys.argv[1:]:
        add_background(p)
