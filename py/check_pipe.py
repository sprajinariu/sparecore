#!/usr/bin/env python3
# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Check of the pipe log against the retire trace of the same run.

The program testbench numbers the instructions in IF itself, from the signals of
the fetch unit (docs/arch/background/test-flow.md section 3.4); the core numbers
them only from ID on. A wrong numbering would still give a table that looks
right. This check compares what the log says with what the retire trace says,
for every run:

  - the rows that reach WB, in row order, have the PCs of the trace lines, in the
    same order, and leave WB in increasing cycles;
  - a run that ends in a halt record (result 'TEST FAIL trap') has exactly one
    row with the halt cell, and any other run has none;
  - the last cycle in which any row is in WB is CYCLES - 1.

Usage (make test-pipe-numbering calls it after the runs):
  check_pipe.py --elf <glob> --pipe-dir DIR --trace-dir DIR [--seeds N]

  --elf        the programs that were run, as given to run_tests.py
  --pipe-dir, --trace-dir  directories of the logs and traces, as given to
               run_tests.py; the log of each run is next to its ELF
  --seeds      as given to run_tests.py

Exits non-zero if any run differs, or if no run is found.
"""

import argparse
import glob
import re
import sys
from pathlib import Path

from pipeview import HALT_CELL, LogError, parse_log
from run_tests import run_tag, test_name


def check_run(elf: Path, tag: str, pipe_dir: Path, trace_dir: Path) -> str:
    """Returns '' if the run is consistent, else what differs."""
    suite = elf.parent.name
    log = parse_log((pipe_dir / suite / f"{tag}.pipe").read_text())
    trace = [line.split()[1] for line in (trace_dir / suite / f"{tag}.trace").read_text().splitlines()]
    out = elf.with_name(f"{tag}.log").read_text()
    cycles = re.search(r"^CYCLES (\d+)$", out, re.M)
    if not cycles:
        return "no CYCLES line in the log"
    trapped = "TEST FAIL trap" in out

    in_wb = [(i, [c for c, cell in i.stages.items() if cell in ("WB", HALT_CELL)]) for i in log.instrs]
    in_wb = [(i, wb) for i, wb in in_wb if wb]
    halts = [i for i, _ in in_wb if HALT_CELL in i.stages.values()]
    retired = [(i, wb) for i, wb in in_wb if i not in halts]

    pcs = [f"{i.pc:08x}" for i, _ in retired]
    if pcs != trace:
        n = next((k for k, (a, b) in enumerate(zip(pcs, trace)) if a != b), min(len(pcs), len(trace)))
        return (f"rows in WB and trace lines differ from number {n}: {len(pcs)} rows, "
                f"{len(trace)} lines; row {pcs[n] if n < len(pcs) else 'none'}, "
                f"line {trace[n] if n < len(trace) else 'none'}")
    if not in_wb:
        return "no row reaches WB"
    leaves = [max(wb) for _, wb in in_wb]
    if any(a >= b for a, b in zip(leaves, leaves[1:])):
        return "rows do not leave WB in increasing cycles"
    if len(halts) != int(trapped):
        return f"{len(halts)} halt cells, the run {'ends' if trapped else 'does not end'} in a halt record"
    if leaves[-1] != int(cycles[1]) - 1:
        return f"last cycle in WB is {leaves[-1]}, CYCLES is {cycles[1]}"
    return ""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--elf", required=True, help="programs that were run (glob)")
    ap.add_argument("--pipe-dir", required=True)
    ap.add_argument("--trace-dir", required=True)
    ap.add_argument("--seeds", type=int, default=1)
    args = ap.parse_args()

    elfs = sorted(Path(p) for p in glob.glob(args.elf))
    if not elfs:
        print(f"check_pipe: error: no ELF matches '{args.elf}'", file=sys.stderr)
        return 1
    bad = runs = 0
    for elf in elfs:
        for seed in range(1, args.seeds + 1):
            tag = run_tag(elf, seed, args.seeds)
            runs += 1
            try:
                problem = check_run(elf, tag, Path(args.pipe_dir), Path(args.trace_dir))
            except (LogError, OSError) as e:
                problem = str(e)
            if problem:
                bad += 1
                print(f"check_pipe: {test_name(elf)} seed {seed}: {problem}")
    print(f"check_pipe: {runs - bad}/{runs} runs have a pipe log that matches the retire trace")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
