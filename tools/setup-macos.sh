#!/usr/bin/env bash
# Full tool setup on macOS (Homebrew). Run via `make setup`.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

brew bundle --file tools/Brewfile
"$ROOT/tools/install-pinned.sh"

# riscv-tests sources at the commit recorded by the superproject (also
# RISCV_TESTS_COMMIT in tools/versions.env). Not --recursive: only isa/ is used.
git submodule update --init third_party/riscv-tests

PY="$(brew --prefix python@3.13)/bin/python3.13"
rm -rf .venv
"$PY" -m venv .venv
.venv/bin/pip install --quiet --upgrade pip
.venv/bin/pip install --quiet -r requirements.txt

npm ci
echo "setup-macos: done. Next: source tools/env.sh && make doctor"
