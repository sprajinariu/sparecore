#!/usr/bin/env python3
# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Test runner: runs ELF programs on the program testbench and checks results.

Steps 2 to 6 of docs/arch/background/test-flow.md section 4 (extract, load_mem, run_sim, end_sim, report). For each ELF:

  extract   objcopy writes the hex memory image next to the ELF (addresses
            relative to the RAM base); nm gives the address of tohost.
  The simulator binary is run with +HEX, +TOHOST, +MEM_LAT, +MEM_SEED (and
  +TRACE, +TIMEOUT); the testbench does load_mem, run_sim, end_sim and
  report, and prints one result line. +verilator+quiet drops Verilator's
  end-of-run statistics. The runner then compares the result line with the
  expected result.

With --cycles the runner also checks the cycle count of a run: the testbench
prints a line 'CYCLES <n>' just before the result line (test-flow.md section
3.2), and a test listed in the cycles file for the profile of --cfg must print
exactly that number. The check applies only at --mem-lat fixed, where the count
is the same in every run, and only to a run whose result line is as expected.

Prints a summary table and exits non-zero if any run does not match. A test
is named <suite>/<name> after the ELF's directory and file name, for example
rv32ui/add for build/sw/rv32ui/add.elf; its log is written next to the ELF and
its trace to <trace-dir>/<suite>/<name>.trace, its pipe log to
<pipe-dir>/<suite>/<name>.pipe. With several seeds <name> is <name>.s<seed>.

Usage:
  run_tests.py --sim <binary> --elf <glob> [--elf <glob> ...]
               [--expect <file> ...] [--cfg simple|stall|fwd]
               [--cycles <file>] [--mem-lat fixed|random] [--seeds N]
               [--jobs N] [--trace-dir DIR] [--pipe-dir DIR]
               [--timeout CYCLES] [--single]

  --sim        program testbench binary (make sim-build builds it)
  --elf        ELF file or glob; repeatable
  --expect     expectation file (format below); repeatable
  --cfg        build profile of the simulator binary; selects the entries
               of the cycles file
  --cycles     cycles file (format below); needs --cfg
  --mem-lat    memory latency model of the testbench, default fixed
  --seeds      run each test with memory seeds 1..N, default 1
  --jobs       simulator runs in parallel, default the number of CPUs
  --trace-dir  write a retire trace per run under this directory
  --pipe-dir   write a pipe log per run under this directory, the input of
               py/pipeview.py; pipeline profiles only
  --timeout    cycles before a run ends as TEST FAIL timeout (the
               testbench's default if omitted)
  --single     the patterns must match exactly one ELF; its log is printed

An expectation file has one line per test, '<name> <expected result prefix>',
for example 'fail TEST FAIL test 3'; '#' starts a comment. A test without an
expectation is expected to print TEST PASS.

A cycles file has one line per test and profile, '<name> <profile> <cycles>',
for example 'load_store stall 24'; '#' starts a comment. A test without an
entry for the profile is not checked. A run whose count differs, or that prints
no CYCLES line, has status CYCLES and the expected and actual count in the
result column.

Errors that make the run exit non-zero before any test runs: an --elf pattern
that matches no file; an expectation with no matching ELF (not checked with
--single, which picks one ELF out of several suites); a cycles entry with no
matching ELF (same exception) or with an unknown profile, a malformed cycles
file, --cycles without --cfg; with --single, patterns
that match more than one ELF. An ELF whose extract step fails (objcopy or nm
fails, or no tohost symbol) is an ERROR row; the other tests still run.
"""

import argparse
import concurrent.futures
import glob
import os
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

RISCV_PREFIX = os.environ.get("RISCV_PREFIX", "riscv-none-elf-")
MEM_BASE = 0x80000000
DEFAULT_EXPECT = "TEST PASS"
RESULT_PREFIXES = ("TEST PASS", "TEST FAIL")
CYCLES_PREFIX = "CYCLES "
PROFILES = ("simple", "stall", "fwd")
SIM_WALL_TIMEOUT = 600  # seconds; a guard only, +TIMEOUT ends hung programs


class ExtractError(Exception):
    """Step 2 failed for one ELF; the message carries the tool's stderr."""


@dataclass
class Run:
    name: str
    elf: Path
    hex: Path | None
    tohost: str
    seed: int
    expect: str
    cycles: int | None  # expected cycle count, None if not checked
    log: Path
    trace: Path | None
    pipe: Path | None
    result: str = ""
    status: str = ""
    output: str = ""


def run_tool(cmd: list[str]) -> str:
    """Runs one extract tool; raises ExtractError with its stderr on failure."""
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True)
    except OSError as e:
        raise ExtractError(f"{cmd[0]}: {e}") from e
    if proc.returncode != 0:
        msg = proc.stderr.strip() or f"exit {proc.returncode}"
        raise ExtractError(f"{cmd[0]} failed: {msg}")
    return proc.stdout


def extract(elf: Path) -> tuple[Path, str]:
    """Step 2: writes <elf>.hex and returns it with the tohost address."""
    hex_path = elf.with_suffix(".hex")
    run_tool([f"{RISCV_PREFIX}objcopy", "-O", "verilog",
              "--change-addresses", f"-{MEM_BASE:#x}", str(elf), str(hex_path)])
    tohost = None
    for line in run_tool([f"{RISCV_PREFIX}nm", str(elf)]).splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[2] == "tohost":
            tohost = fields[0].lower()
    if tohost is None:
        raise ExtractError(f"no tohost symbol in {elf}")
    print(f"[extract] {hex_path}, tohost={tohost}", flush=True)
    return hex_path, tohost


def test_name(elf: Path) -> str:
    """<suite>/<name>: the ELF's directory and file name, e.g. rv32ui/add."""
    return f"{elf.parent.name}/{elf.stem}"


def run_tag(elf: Path, seed: int, seeds: int) -> str:
    """File name, without suffix, of what one of the runs 1..seeds writes."""
    return elf.stem if seeds == 1 else f"{elf.stem}.s{seed}"


def output_path(directory: str | None, elf: Path, tag: str, suffix: str) -> Path | None:
    """<directory>/<suite>/<tag><suffix>, None without a directory."""
    if not directory:
        return None
    path = Path(directory) / elf.parent.name / f"{tag}{suffix}"
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def read_expectations(files: list[str]) -> dict[str, str]:
    expect = {}
    for f in files:
        for line in Path(f).read_text().splitlines():
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            name, _, prefix = line.partition(" ")
            if not prefix.strip():
                raise ValueError(f"{f}: no expected result for '{name}'")
            expect[name] = prefix.strip()
    return expect


def read_cycles(files: list[str]) -> dict[tuple[str, str], int]:
    """Cycles files: {(name, profile): cycles} of every entry.

    Every entry is checked here, also those of other profiles than cfg: the
    profile must be known and the line well formed."""
    entries = {}
    for f in files:
        for n, line in enumerate(Path(f).read_text().splitlines(), 1):
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            fields = line.split()
            if len(fields) != 3 or not fields[2].isdigit():
                raise ValueError(f"{f}:{n}: expected '<name> <profile> <cycles>'")
            name, profile, count = fields[0], fields[1], int(fields[2])
            if profile not in PROFILES:
                raise ValueError(f"{f}:{n}: unknown profile '{profile}' "
                                 f"(use {', '.join(PROFILES)})")
            if (name, profile) in entries:
                raise ValueError(f"{f}:{n}: '{name} {profile}' listed twice")
            entries[(name, profile)] = count
    return entries


def matches(result: str, expect: str) -> bool:
    """Prefix match on whole words: 'TEST FAIL test 3' does not match 'test 31'."""
    return result == expect or result.startswith(expect + " ")


def run_one(sim: str, mem_lat: str, timeout: int | None, run: Run) -> Run:
    if run.status:  # extract failed: already an ERROR row
        return run
    # A failing run ends with $fatal; Verilator then exits with status 1
    # (it calls abort(), and may dump core, only with +verilator+debug).
    cmd = [sim, "+verilator+quiet", f"+HEX={run.hex}", f"+TOHOST={run.tohost}",
           f"+MEM_LAT={mem_lat}", f"+MEM_SEED={run.seed}"]
    if run.trace is not None:
        cmd.append(f"+TRACE={run.trace}")
    if run.pipe is not None:
        cmd.append(f"+PIPE={run.pipe}")
    if timeout is not None:
        cmd.append(f"+TIMEOUT={timeout}")
    try:
        proc = subprocess.run(cmd, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True,
                              timeout=SIM_WALL_TIMEOUT)
        run.output, code = proc.stdout, proc.returncode
    except subprocess.TimeoutExpired as e:
        out = e.stdout.decode() if isinstance(e.stdout, bytes) else (e.stdout or "")
        run.output, code = out, None
    run.log.write_text(run.output)

    counts = [l.strip()[len(CYCLES_PREFIX):] for l in run.output.splitlines()
              if l.strip().startswith(CYCLES_PREFIX)]
    results = [l.strip() for l in run.output.splitlines()
               if l.strip().startswith(RESULT_PREFIXES)]
    if code is None:
        run.result, run.status = "(simulator wall-clock timeout)", "ERROR"
    elif len(results) != 1:
        run.result = f"({len(results)} result lines, exit {code})"
        run.status = "ERROR"
    else:
        run.result = results[0]
        # Rule 6 of test-flow.md section 5: exit 0 only for TEST PASS.
        if (code == 0) != (run.result == "TEST PASS"):
            run.status = "ERROR"
            run.result += f" (exit {code})"
        else:
            run.status = "ok" if matches(run.result, run.expect) else "MISMATCH"
        if run.status == "ok" and run.cycles is not None:
            got = counts[0] if len(counts) == 1 and counts[0].isdigit() else None
            if got is None or int(got) != run.cycles:
                run.status = "CYCLES"
                run.result += f" (cycles expected {run.cycles}, got {got or 'none'})"
    return run


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sim", required=True, help="program testbench binary")
    ap.add_argument("--elf", required=True, action="append",
                    help="ELF file or glob (repeatable)")
    ap.add_argument("--expect", action="append", default=[],
                    help="expectation file (repeatable)")
    ap.add_argument("--cfg", choices=PROFILES,
                    help="build profile of the simulator binary")
    ap.add_argument("--cycles", action="append", default=[],
                    help="cycles file (repeatable); needs --cfg")
    ap.add_argument("--mem-lat", choices=["fixed", "random"], default="fixed")
    ap.add_argument("--seeds", type=int, default=1,
                    help="run each test with seeds 1..N")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--trace-dir", help="write a retire trace per run here")
    ap.add_argument("--pipe-dir", help="write a pipe log per run here")
    ap.add_argument("--timeout", type=int,
                    help="cycles before a timeout (testbench default if omitted)")
    ap.add_argument("--single", action="store_true",
                    help="the patterns must match exactly one ELF")
    args = ap.parse_args()

    errors = []
    elfs = set()
    for pat in args.elf:
        found = glob.glob(pat)
        if not found:
            errors.append(f"no ELF matches '{pat}'")
        elfs.update(Path(p) for p in found)
    elfs = sorted(elfs)
    if args.single and len(elfs) > 1:
        errors.append("more than one ELF matches: "
                      + ", ".join(test_name(e) for e in elfs)
                      + "; name the suite, e.g. TEST=" + test_name(elfs[0]))
    expect = read_expectations(args.expect)
    cycles = {}
    if args.cycles and not args.cfg:
        errors.append("--cycles needs --cfg")
    else:
        try:
            cycles = read_cycles(args.cycles)
        except (ValueError, OSError) as e:
            errors.append(str(e))
    if not args.single:
        stems = {e.stem for e in elfs}
        errors += [f"expectation for '{n}' matches no ELF"
                   for n in sorted(expect) if n not in stems]
        errors += [f"cycles entry for '{n}' matches no ELF"
                   for n in sorted({n for n, _ in cycles}) if n not in stems]
    if not os.access(args.sim, os.X_OK):
        errors.append(f"simulator '{args.sim}' not found (make sim-build)")
    if errors:
        for e in errors:
            print(f"run_tests: error: {e}", file=sys.stderr)
        return 2

    runs = []
    for elf in elfs:
        name = test_name(elf)
        hex_path, tohost, err = None, "", ""
        try:
            hex_path, tohost = extract(elf)
        except ExtractError as e:
            err = str(e)
        for seed in range(1, args.seeds + 1):
            tag = run_tag(elf, seed, args.seeds)
            run = Run(
                name=name, elf=elf, hex=hex_path, tohost=tohost, seed=seed,
                expect=expect.get(elf.stem, DEFAULT_EXPECT),
                cycles=(cycles.get((elf.stem, args.cfg))
                        if args.mem_lat == "fixed" else None),
                log=elf.with_name(f"{tag}.log"),
                trace=output_path(args.trace_dir, elf, tag, ".trace"),
                pipe=output_path(args.pipe_dir, elf, tag, ".pipe"))
            if err:
                run.status, run.output = "ERROR", err + "\n"
                run.result = "(extract failed)"
                run.log.write_text(run.output)
            runs.append(run)

    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        done = list(pool.map(
            lambda r: run_one(args.sim, args.mem_lat, args.timeout, r), runs))

    # A single run prints its whole testbench log; otherwise the logs stay in
    # the files named in the table.
    if len(done) == 1:
        print(done[0].output, end="")

    w_name = max(len("test"), *(len(r.name) for r in done))
    w_exp = max(len("expected"), *(len(r.expect) for r in done))
    w_res = max(len("result"), *(len(r.result) for r in done))
    print()
    print(f"mem_lat={args.mem_lat}")
    header = (f"{'test':<{w_name}}  {'seed':>4}  {'expected':<{w_exp}}  "
              f"{'result':<{w_res}}  status")
    print(header)
    print("-" * len(header))
    for r in done:
        print(f"{r.name:<{w_name}}  {r.seed:>4}  {r.expect:<{w_exp}}  "
              f"{r.result:<{w_res}}  {r.status}")
    bad = [r for r in done if r.status != "ok"]
    print(f"\n{len(done) - len(bad)}/{len(done)} runs as expected")
    for r in bad:
        print(f"  {r.status}: {r.name} seed {r.seed}, log {r.log}")
        if r.hex is None:  # extract failed: show the tool's message
            print(f"    {r.output.strip()}")
    if args.trace_dir:
        print(f"traces in {args.trace_dir}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
