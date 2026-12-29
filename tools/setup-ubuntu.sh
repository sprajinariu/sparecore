#!/usr/bin/env bash
# Full tool setup on Ubuntu 24.04 (used by CI). Run via `make setup`.
# Safe to re-run: apt skips installed packages and install-pinned.sh skips
# every pinned tool whose version already matches (CI restores tools/install
# from its cache and still runs this script).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# apt must never stop to ask a question (no terminal in CI). sudo does not
# pass the environment on, hence `env` in the command.
export DEBIAN_FRONTEND=noninteractive
apt_get() {
    if [ "$(id -u)" -eq 0 ]; then apt-get "$@"
    else sudo env DEBIAN_FRONTEND=noninteractive apt-get "$@"; fi
}
apt_get update
apt_get install -y --no-install-recommends \
    autoconf automake bison ccache curl device-tree-compiler flex g++ gcc git help2man libfl-dev \
    libfl2 make nodejs npm perl python3 python3-pip python3-venv zlib1g-dev ca-certificates

"$ROOT/tools/install-pinned.sh"

# riscv-tests sources at the commit recorded by the superproject (also
# RISCV_TESTS_COMMIT in tools/versions.env). Not --recursive: only isa/ is used.
git submodule update --init third_party/riscv-tests

rm -rf .venv
python3 -m venv .venv
.venv/bin/pip install --quiet --upgrade pip
.venv/bin/pip install --quiet -r requirements.txt

npm ci
echo "setup-ubuntu: done. Next: source tools/env.sh && make doctor"
