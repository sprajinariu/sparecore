#!/usr/bin/env python3
# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Pipeline table: shows a run of the pipeline core as instruction by cycle.

Reads the pipe log that the program testbench writes with +PIPE (format:
docs/arch/background/test-flow.md section 3.4) and writes a markdown table like
those of docs/arch/background/pipelining.md: one row per fetched instruction, one
column per cycle, and in each cell the stage the instruction is in. A repeated
stage name means that the instruction is held there.

Marks behind the instruction:
  (flushed)    dropped in IF or ID: fetched on the wrong path, or behind an
               instruction that stops the core
  (discarded)  dropped in EX or MEM, behind a load or store with an error response
The cell 'WB: halt record' is the cycle in which the core stops on the
instruction, which does not retire.

The log is checked while it is read: an instruction starts in IF, moves by at
most one stage per cycle and leaves only from WB or with its end marked. A log
that breaks this is an error, not a table.

Usage (make pipeview calls it after the run):
  pipeview.py --elf <glob> --pipe-dir DIR [--cfg NAME] [--mem-lat NAME]
              [--seeds N] [--cycles FROM:TO]
  pipeview.py --check-cycles FROM:TO

  --elf       the program that was run; must match exactly one ELF
  --pipe-dir  directory of the logs, as given to run_tests.py. The table of
              <suite>/<name>.pipe is written next to it as <name>.md.
  --cfg, --mem-lat  shown in the title of the table
  --seeds     as given to run_tests.py; one table per seed
  --cycles    cycles to show, both included; default the whole run, at most its
              first 200 cycles

--check-cycles only checks the form of a cycle window and exits; make pipeview
uses it to stop before it builds anything.

Prints the path of each table, and the table itself if it is small.
"""

import argparse
import glob
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

from run_tests import RISCV_PREFIX, ExtractError, run_tag, run_tool, test_name

STAGES = ("IF", "ID", "EX", "MEM", "WB")
HALT_CELL = "WB: halt record"
DEFAULT_CYCLES = 200  # widest table without an explicit window
PRINT_CYCLES = 40     # largest table printed to the terminal
PRINT_ROWS = 40

ENTRY = re.compile(r"(\d+):([0-9a-f]{8})(!?)")
OBJDUMP_LINE = re.compile(r"\s*([0-9a-f]+):\t[0-9a-f ]+\t(.*)")


class LogError(Exception):
    """The pipe log is malformed or shows something a pipeline cannot do."""


@dataclass
class Instr:
    """One fetched instruction. The same address fetched again is another one."""
    pc: int
    stages: dict[int, str] = field(default_factory=dict)  # cycle -> cell
    last: int = 0       # index in STAGES of the latest stage
    ended: bool = False  # dropped, or stopped the core
    mark: str = ""      # "flushed", "discarded" or ""


@dataclass
class Log:
    instrs: list[Instr]  # in the order of their requests
    cycles: int          # length of the run


def parse_log(text: str) -> Log:
    """Builds the instructions from the log and checks that each moves as it can."""
    instrs: dict[int, Instr] = {}
    present: set[int] = set()  # instructions in the pipeline in the last cycle
    cycles = 0
    for n, line in enumerate(text.splitlines(), 1):
        def error(message: str) -> LogError:
            return LogError(f"line {n}: {message}")

        fields = line.split()
        if len(fields) != 1 + len(STAGES):
            raise error(f"expected {1 + len(STAGES)} fields, got {len(fields)}")
        if fields[0] != str(cycles):
            raise error(f"cycle {fields[0]}, expected {cycles}")

        now: set[int] = set()
        for index, (stage, cell) in enumerate(zip(STAGES, fields[1:])):
            entries = [] if cell == "-" else cell.split(",")
            if stage != "IF" and len(entries) > 1:
                raise error(f"{len(entries)} instructions in {stage}")
            for entry in entries:
                m = ENTRY.fullmatch(entry)
                if not m:
                    raise error(f"bad entry '{entry}'")
                number, pc, ends = int(m[1]), int(m[2], 16), bool(m[3])
                if number in now:
                    raise error(f"instruction {number} listed twice")
                if number not in instrs:
                    if stage != "IF":
                        raise error(f"instruction {number} starts in {stage}")
                    instrs[number] = Instr(pc)
                ins = instrs[number]
                if ins.ended:
                    raise error(f"instruction {number} goes on after its end")
                if ins.pc != pc:
                    raise error(f"instruction {number} changes its pc")
                if index - ins.last not in (0, 1):
                    raise error(f"instruction {number} goes from {STAGES[ins.last]} to {stage}")
                ins.last = index
                ins.stages[cycles] = HALT_CELL if ends and stage == "WB" else stage
                ins.ended = ends
                if ends and stage != "WB":
                    ins.mark = "flushed" if stage in ("IF", "ID") else "discarded"
                now.add(number)

        for number in present - now:
            ins = instrs[number]
            if not ins.ended and STAGES[ins.last] != "WB":
                raise error(f"instruction {number} vanishes from {STAGES[ins.last]}")
            ins.ended = True
        present = now
        cycles += 1
    if cycles == 0:
        raise LogError("empty log")
    return Log([instrs[number] for number in sorted(instrs)], cycles)


def parse_objdump(text: str) -> dict[int, str]:
    """Address -> short disassembly, from the output of objdump -d.

    The comment is dropped. A jump target is given by its label, or by its address
    if it has none of its own."""
    asm = {}
    for line in text.splitlines():
        m = OBJDUMP_LINE.fullmatch(line)
        if m:
            insn = re.sub(r"\s+#.*", "", m[2])
            insn = re.sub(r" <[^>]+\+0x[0-9a-f]+>", "", insn)
            insn = re.sub(r"\b[0-9a-f]+ <([^>]+)>", r"\1", insn)
            asm[int(m[1], 16)] = insn.strip().replace("\t", " ").replace(",", ", ")
    return asm


def parse_window(text: str) -> tuple[int, int]:
    m = re.fullmatch(r"(\d+):(\d+)", text)
    if not m or int(m[1]) > int(m[2]):
        raise ValueError(f"bad cycle window '{text}': use <from>:<to>, for example 10:30")
    return int(m[1]), int(m[2])


def render(log: Log, asm: dict[int, str], title: str,
           window: tuple[int, int] | None = None) -> str:
    """The markdown text: title, table of the cycles in the window, notes."""
    first, last = window or (0, DEFAULT_CYCLES - 1)
    if first >= log.cycles:
        raise ValueError(f"no cycle {first}: the run has {log.cycles} cycles, counted from 0")
    last = min(last, log.cycles - 1)
    cycles = range(first, last + 1)

    table = [["PC", "Instruction", *map(str, cycles)]]
    shown = [i for i in log.instrs if any(c in i.stages for c in cycles)]
    for ins in shown:
        label = f"`{asm[ins.pc]}`" if ins.pc in asm else "not in the program code"
        if ins.mark:
            label += f" ({ins.mark})"
        table.append([f"{ins.pc:08x}", label, *(ins.stages.get(c, "") for c in cycles)])
    widths = [max(3, *map(len, column)) for column in zip(*table)]
    lines = ["|" + "|".join(f"{c:<{w}}" for c, w in zip(row, widths)) + "|" for row in table]
    lines.insert(1, "|" + "|".join("-" * w for w in widths) + "|")

    notes = []
    if window is None and last < log.cycles - 1:
        notes.append(f"Only the first {DEFAULT_CYCLES} cycles are shown. "
                     "Select others with `CYCLES=<from>:<to>`.")
    unfinished = [i for i in shown if not i.ended and STAGES[i.last] != "WB"]
    if unfinished and last == log.cycles - 1:
        notes.append(f"Unmarked rows without WB at the bottom ({len(unfinished)}): instructions "
                     "still in the pipeline when the run ended.")
    text = [f"# {title}", "", f"Cycles {first} to {last} of a run of {log.cycles} cycles.", "",
            *lines]
    for note in notes:
        text += ["", note]
    return "\n".join(text) + "\n"


def is_small(text: str) -> bool:
    table = [l for l in text.splitlines() if l.startswith("|")]
    return len(table) - 2 <= PRINT_ROWS and table[0].count("|") - 3 <= PRINT_CYCLES


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check-cycles", help="check the form of a cycle window and exit")
    ap.add_argument("--elf", help="the program that was run (path or glob)")
    ap.add_argument("--pipe-dir", help="directory of the pipe logs")
    ap.add_argument("--cfg", help="build profile, for the title")
    ap.add_argument("--mem-lat", help="memory latency model, for the title")
    ap.add_argument("--seeds", type=int, default=1, help="one table per seed 1..N")
    ap.add_argument("--cycles", help="cycles to show, <from>:<to>")
    args = ap.parse_args()

    if args.check_cycles is not None:
        try:
            parse_window(args.check_cycles)
        except ValueError as e:
            print(f"pipeview: error: {e}", file=sys.stderr)
            return 1
        return 0
    if not args.elf or not args.pipe_dir:
        ap.error("--elf and --pipe-dir are required")

    try:
        window = parse_window(args.cycles) if args.cycles else None
        elfs = glob.glob(args.elf)
        if len(elfs) != 1:
            raise ValueError(f"{len(elfs)} ELF files match '{args.elf}', expected 1")
        elf = Path(elfs[0])
        asm = parse_objdump(run_tool([f"{RISCV_PREFIX}objdump", "-d", "-z", str(elf)]))
        for seed in range(1, args.seeds + 1):
            path = Path(args.pipe_dir) / elf.parent.name / f"{run_tag(elf, seed, args.seeds)}.pipe"
            title = test_name(elf)
            if args.cfg:
                title += f", CFG={args.cfg}"
            if args.mem_lat:
                title += f", MEM_LAT={args.mem_lat}"
            if args.mem_lat == "random":
                title += f", seed {seed}"
            try:
                text = render(parse_log(path.read_text()), asm, title, window)
            except LogError as e:
                raise LogError(f"{path}: {e}") from e
            out = path.with_suffix(".md")
            out.write_text(text)
            if is_small(text):
                print(f"\n{text}")
            print(f"[pipeview] {out}")
    except (LogError, ExtractError, ValueError, OSError) as e:
        print(f"pipeview: error: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
