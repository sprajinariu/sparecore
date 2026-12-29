#!/usr/bin/env python3
# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Comparison of the core's retire trace with Spike's commit log of the same ELF.

Spike runs the program with its commit log on; both logs are brought to one
normalised form, one line per retired instruction,

  <pc> <insn> [x<rd>=<value>] [mem <addr> [<store data>]]

and compared line by line (docs/arch/background/spike-diff.md). Spike's
boot-ROM lines (PC below the RAM base) are dropped, and its log is cut after the
first store to tohost.

Usage:
  spike_diff.py --elf E --trace T [--context N]

Writes <T>.spike.norm and <T>.core.norm next to the trace. Prints
'DIFF CLEAN <n> instructions' and exits 0, or 'MISMATCH at instruction <i>'
with N lines of context from both sides and exits 1. Exits 2 on a usage error
or when a tool is missing or fails.
"""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
from pathlib import Path

# Spike's view of the machine: the instruction set and the memory regions
# (base, size). Plan 1c adds the console region and the counter CSRs here.
SPIKE_ISA = "rv32i"
SPIKE_MEM = [(0x80000000, 0x100000)]
RAM_BASE = 0x80000000

# A Spike run that does not reach its tohost store would run forever.
SPIKE_TIMEOUT_S = 120

# Values that legitimately differ between Spike and the core, replaced on both
# sides before the comparison: (pattern on a normalised line, replacement,
# reason). Phase 1b has none; plan 1c adds the values read from counter CSRs.
MASKS: list[tuple[re.Pattern, str, str]] = []

_SPIKE_LINE = re.compile(r"^core\s+\d+:\s+\d+\s+0x([0-9a-f]+)\s+\(0x([0-9a-f]+)\)(.*)$")
_SPIKE_REG = re.compile(r"^x(\d+)$")
_HEX = re.compile(r"^0x([0-9a-f]+)$")
_CORE_LINE = re.compile(
    r"^\d+ ([0-9a-f]{8}) ([0-9a-f]{8})"
    r"(?: x(\d+)=([0-9a-f]{8}))?"
    r"(?: mem ([rw]) ([0-9a-f]{8}) ([0-9a-f]{8}))?$"
)


def _form(pc: int, insn: int, rd: int | None, value: int | None, addr: int | None, data: int | None) -> str:
    """One line of the normalised form; rd 0 and absent fields are left out."""
    out = f"{pc:08x} {insn:08x}"
    if rd is not None and rd != 0:
        out += f" x{rd}={value:08x}"
    if addr is not None:
        out += f" mem {addr:08x}"
        if data is not None:
            out += f" {data:08x}"
    return out


def _hex_field(tokens: list[str], i: int, line: str) -> int:
    if i >= len(tokens) or not _HEX.match(tokens[i]):
        raise ValueError(f"commit log line: expected a 0x number after '{tokens[i - 1]}': {line}")
    return int(tokens[i], 16)


def normalise_spike(log_lines: list[str], tohost: int) -> list[str]:
    """Spike's commit log in the normalised form, cut after the tohost store.

    Lines that are not commit-log lines (other messages on Spike's standard
    error) are ignored. A commit-log line with a field this script does not
    know, such as a CSR write, is an error, so that it cannot pass unnoticed.
    """
    out = []
    for line in log_lines:
        m = _SPIKE_LINE.match(line.strip())
        if not m:
            continue
        pc, insn = int(m.group(1), 16), int(m.group(2), 16)
        if pc < RAM_BASE:
            continue
        tokens = m.group(3).split()
        rd = value = addr = data = None
        i = 0
        while i < len(tokens):
            reg = _SPIKE_REG.match(tokens[i])
            if reg:
                if rd is not None:
                    raise ValueError(f"commit log line: two register writes: {line}")
                rd, value = int(reg.group(1)), _hex_field(tokens, i + 1, line)
                i += 2
            elif tokens[i] == "mem":
                if addr is not None:
                    raise ValueError(f"commit log line: two memory accesses: {line}")
                addr = _hex_field(tokens, i + 1, line)
                i += 2
                if i < len(tokens) and _HEX.match(tokens[i]):
                    data = int(tokens[i], 16)
                    i += 1
            else:
                raise ValueError(f"commit log line: unknown field '{tokens[i]}': {line}")
        out.append(_form(pc, insn, rd, value, addr, data))
        if addr == tohost and data is not None:
            break
    return out


def normalise_core(trace_lines: list[str]) -> list[str]:
    """The core's retire trace (test-flow.md section 3.3) in the normalised form."""
    out = []
    for line in trace_lines:
        m = _CORE_LINE.match(line.strip())
        if not m:
            raise ValueError(f"trace line not in the format of test-flow.md section 3.3: {line}")
        pc, insn = int(m.group(1), 16), int(m.group(2), 16)
        rd = int(m.group(3)) if m.group(3) else None
        value = int(m.group(4), 16) if m.group(4) else None
        addr = data = None
        if m.group(5):
            addr = int(m.group(6), 16)
            if m.group(5) == "w":
                data = int(m.group(7), 16)
        out.append(_form(pc, insn, rd, value, addr, data))
    return out


def apply_masks(lines: list[str], masks: list[tuple[re.Pattern, str, str]]) -> list[str]:
    """Each line with every mask's pattern replaced by its replacement."""
    out = []
    for line in lines:
        for pattern, replacement, _reason in masks:
            line = pattern.sub(replacement, line)
        out.append(line)
    return out


def first_mismatch(spike: list[str], core: list[str]) -> int | None:
    """Index of the first line that differs, or at which one list has ended
    and the other has not; None if both are equal."""
    for i, (s, c) in enumerate(zip(spike, core)):
        if s != c:
            return i
    if len(spike) != len(core):
        return min(len(spike), len(core))
    return None


def _side(name: str, lines: list[str], at: int, context: int, width: int) -> list[str]:
    out = [f"{name}:"]
    for i in range(max(0, at - context), min(len(lines), at + context + 1)):
        mark = "  > " if i == at else "    "
        out.append(f"{mark}{i:>{width}} {lines[i]}")
    if at - context <= len(lines) <= at + context:
        mark = "  > " if len(lines) == at else "    "
        out.append(f"{mark}{len(lines):>{width}} (end of log)")
    return out


def report(spike: list[str], core: list[str], at: int, context: int) -> None:
    """Print the mismatch at index `at` with `context` lines before and after."""
    width = len(str(at + context))
    lines = [f"MISMATCH at instruction {at}"]
    lines += _side("spike", spike, at, context, width)
    lines += _side("core", core, at, context, width)
    print("\n".join(lines))


def _fail(message: str) -> None:
    """Report a tool or usage error and exit with status 2."""
    print(f"spike_diff: {message}", file=sys.stderr)
    sys.exit(2)


def _tool(name: str) -> str:
    path = shutil.which(name)
    if path is None:
        _fail(f"{name} not found on PATH: run make setup, then source tools/env.sh")
    return path


def _tohost(elf: Path) -> int:
    out = subprocess.run([_tool("riscv-none-elf-nm"), str(elf)], capture_output=True, text=True)
    if out.returncode != 0:
        _fail(f"nm failed on {elf}: {out.stderr.strip()}")
    for line in out.stdout.splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[2] == "tohost":
            return int(fields[0], 16)
    _fail(f"{elf} has no symbol tohost")


def _run_spike(elf: Path) -> list[str]:
    mem = ",".join(f"0x{base:x}:0x{size:x}" for base, size in SPIKE_MEM)
    cmd = [_tool("spike"), f"--isa={SPIKE_ISA}", f"-m{mem}", "--log-commits", str(elf)]
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=SPIKE_TIMEOUT_S)
    except subprocess.TimeoutExpired:
        _fail(f"Spike did not end within {SPIKE_TIMEOUT_S} s: {' '.join(cmd)}")
    if out.returncode != 0:
        tail = "\n".join(out.stderr.splitlines()[-5:])
        _fail(f"Spike exited with status {out.returncode}: {' '.join(cmd)}\n{tail}")
    return out.stderr.splitlines()


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description="Compare a core retire trace with Spike's commit log.")
    ap.add_argument("--elf", required=True, type=Path, help="the program the core ran")
    ap.add_argument("--trace", required=True, type=Path, help="the core's retire trace of that run")
    ap.add_argument("--context", type=int, default=3, help="lines shown before and after a mismatch")
    args = ap.parse_args(argv)
    for path in (args.elf, args.trace):
        if not path.is_file():
            _fail(f"no such file: {path}")

    try:
        tohost = _tohost(args.elf)
        spike = normalise_spike(_run_spike(args.elf), tohost)
        core = normalise_core(args.trace.read_text().splitlines())
    except ValueError as err:
        _fail(str(err))
    # An empty or uncut Spike log would compare against a broken trace without
    # showing why; the log must end with the store to tohost.
    if not spike or not re.search(rf" mem {tohost:08x} [0-9a-f]{{8}}$", spike[-1]):
        _fail(f"Spike's log has no store to tohost (0x{tohost:08x}) after the boot ROM")
    spike, core = apply_masks(spike, MASKS), apply_masks(core, MASKS)
    Path(f"{args.trace}.spike.norm").write_text("".join(line + "\n" for line in spike))
    Path(f"{args.trace}.core.norm").write_text("".join(line + "\n" for line in core))

    at = first_mismatch(spike, core)
    if at is None:
        print(f"DIFF CLEAN {len(spike)} instructions")
        return 0
    report(spike, core, at, args.context)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
