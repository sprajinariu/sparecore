#!/usr/bin/env bash
# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0
#
# py/spike_diff.py must report a real trace with one wrong register value as a
# mismatch at that instruction, naming its PC, and the unchanged trace as clean.
# The changed value is the loop counter of docs/arch/background/spike-diff.md
# section 1: instruction 125 of rv32ui/add, addi x4, x4, 1 at 800001f4.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

elf=build/sw/rv32ui/add.elf
trace=build/trace/fwd/rv32ui/add.trace
want="125 800001f4 00120213 x4=00000001"

if ! make --no-print-directory run TEST=rv32ui/add CFG=fwd MEM_LAT=fixed SEEDS=1 > "$tmp/run.log" 2>&1; then
    cat "$tmp/run.log"; echo "FAIL: make run TEST=rv32ui/add"; exit 1
fi
if [ "$(sed -n 126p "$trace")" != "$want" ]; then
    echo "FAIL: line 126 of $trace is not '$want'; the program has changed"; exit 1
fi

# The unchanged trace is clean.
out="$(python3 py/spike_diff.py --elf "$elf" --trace "$trace" 2>&1)"
rc=$?
if [ "$rc" -ne 0 ]; then printf '%s\n' "$out"; echo "FAIL: the unchanged trace is not clean (exit $rc)"; exit 1; fi

# One hex digit of one register value changed: x4=00000001 becomes x4=00000002.
sed '126s/x4=00000001$/x4=00000002/' "$trace" > "$tmp/add.trace"
out="$(python3 py/spike_diff.py --elf "$elf" --trace "$tmp/add.trace" 2>&1)"
rc=$?
if [ "$rc" -ne 1 ]; then printf '%s\n' "$out"; echo "FAIL: exit $rc for a changed trace, expected 1"; exit 1; fi
if ! printf '%s\n' "$out" | grep -qx 'MISMATCH at instruction 125'; then
    printf '%s\n' "$out"; echo "FAIL: the report does not name instruction 125"; exit 1
fi
if ! printf '%s\n' "$out" | grep -qx '  > 125 800001f4 00120213 x4=00000002'; then
    printf '%s\n' "$out"; echo "FAIL: the report does not show the changed line with its PC"; exit 1
fi
# The make targets use only the pinned Spike: one of another commit, or another
# copy earlier on PATH, stops them with a message that names make setup.
sed 's/^SPIKE_COMMIT=.*/SPIKE_COMMIT=0000000000000000000000000000000000000000/' tools/versions.env > "$tmp/versions.env"
out="$(VERSIONS_FILE="$tmp/versions.env" make --no-print-directory spike-present 2>&1)"
rc=$?
if [ "$rc" -eq 0 ] || ! printf '%s\n' "$out" | grep -q 'make setup'; then
    printf '%s\n' "$out"; echo "FAIL: a Spike of another commit does not stop the targets"; exit 1
fi
mkdir "$tmp/shadow"
ln -s "$ROOT/tools/install/bin/spike" "$tmp/shadow/spike"
out="$(PATH="$tmp/shadow:$PATH" make --no-print-directory spike-present 2>&1)"
rc=$?
if [ "$rc" -eq 0 ] || ! printf '%s\n' "$out" | grep -q 'make setup'; then
    printf '%s\n' "$out"; echo "FAIL: a Spike outside tools/install/bin does not stop the targets"; exit 1
fi

# A program that is not expected to pass is refused before anything runs.
out="$(make --no-print-directory diff TEST=illegal 2>&1)"
rc=$?
if [ "$rc" -eq 0 ] || ! printf '%s\n' "$out" | grep -q 'not compared'; then
    printf '%s\n' "$out"; echo "FAIL: make diff TEST=illegal is not refused"; exit 1
fi

# With several seeds, each report names its run.
out="$(make --no-print-directory diff TEST=rv32ui/add CFG=fwd MEM_LAT=random SEEDS=2 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] || ! printf '%s\n' "$out" | grep -qx '== rv32ui/add.s1' || ! printf '%s\n' "$out" | grep -qx '== rv32ui/add.s2'; then
    printf '%s\n' "$out" | tail -8; echo "FAIL: the reports of make diff with SEEDS=2 do not name their runs"; exit 1
fi

echo "spike_diff_negative: PASS"
