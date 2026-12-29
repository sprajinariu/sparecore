# Test flow — running a program on the simulated core

The test flow is the chain of tools and conventions that turns a RISC-V assembly test into a pass or fail result from the simulated core. The compiler builds an ELF file; two small tools extract a memory image and the address of one variable named `tohost`; the testbench loads the image into a memory model, runs the core from reset, and ends the run when the program writes its result to `tohost`. Along the way, the testbench can write a retire trace: one line per executed instruction.

## Contents

1. [Purpose](#1-purpose)
2. [Concept](#2-concept)
3. [Interface](#3-interface)
4. [Behaviour](#4-behaviour)
5. [Rules](#5-rules)
6. [Comparison with alternatives](#6-comparison-with-alternatives)
7. [Use in this project](#7-use-in-this-project)
8. [References](#8-references)

---

## 1. Purpose

The core is verified at several levels. Each level covers more than the one before it, and each lower level makes a bug easier to locate:

| Level | What it checks | How pass or fail is decided | From phase |
|---|---|---|---|
| Unit testbenches | One block alone: ALU, decoder, register file, memory model | The testbench compares outputs with expected values written into it | 0 |
| Smoke programs | The test flow itself: that pass, fail, hang and a stopped core each give the right result line | Each program has a known expected result | 0 |
| riscv-tests | Each instruction, through short assembly programs (section 2.3) | The program checks its own results and reports through `tohost` | 0 (`rv32ui`); 2 (`M`, `C`, machine mode) |
| Spike comparison | Every instruction the core executes, not only the final result | The core's retire trace is compared line by line with the log of Spike running the same program ([spike-diff.md](spike-diff.md)) | 1 |
| riscv-arch-test | Conformance to the specification, with more corner cases | Results are compared with those of Sail, an executable model of the specification | 2 |
| Benchmarks (CoreMark, Embench) | Performance, not correctness | Cycle counts read from the core | 3 |

Spike is the RISC-V reference instruction-set simulator: it executes a program instruction by instruction, with no notion of clock cycles or pipeline. A difference between its log and the core's trace points at the first instruction the core got wrong.

Two further levels are optional and not yet planned: random instruction streams compared against Spike, and riscv-formal, which proves properties of the core's retire report (RVFI, see [core-simple.md](../core-simple.md) §3) for every instruction sequence up to a bounded number of cycles instead of running programs.

This document describes the flow that runs programs on the core, which every level except the unit testbenches uses. A core in simulation has no screen, no operating system and no debugger. Testing it with real programs needs four things:

1. A way to place the program in memory at the address where the core starts.
2. A way for the program to report its own result.
3. A way to stop a run that never reports, because the core is stuck or the program loops.
4. A way to see what the core did when a result is wrong.

The test flow provides each of these with a tool or convention the RISC-V community already uses. The official test suite, riscv-tests, therefore runs with its test code unchanged, and in Phase 1 the same programs can be compared against the reference simulator Spike.

## 2. Concept

```mermaid
flowchart LR
    SRC[".S test source"] --> GCC["riscv-none-elf-gcc<br/>assemble and link with link.ld"]
    GCC --> ELF["ELF file"]
    ELF --> OBJCOPY["objcopy -O verilog"]
    ELF --> NM["nm"]
    OBJCOPY --> HEX["hex memory image"]
    NM --> TOHOST["tohost address"]
    HEX --> SIM["simulator<br/>core + memory model + testbench"]
    TOHOST --> SIM
    SIM --> RESULT["TEST PASS or TEST FAIL ..."]
    SIM --> TRACE["retire trace"]
```

All the tools in this chain come from one prebuilt RISC-V cross toolchain, xPack `riscv-none-elf-gcc`, which `make setup` installs at a pinned version ([setup.md](../../setup.md)). Each tool name carries the prefix `riscv-none-elf-`. `gcc` is a driver: it runs the assembler (`as`), which turns assembly text into machine code, and then the linker (`ld`), which joins the pieces and gives every instruction and variable its final address. `objcopy` and `nm` are small utilities from GNU binutils that read the finished ELF file: `objcopy` copies its bytes out in another format, `nm` lists its symbol names and addresses. The linker script `link.ld` is not a tool but a short text file written for this project (`sw/env/link.ld`) that tells the linker where memory is; section 2.2 describes it.

### 2.1 ELF: what the compiler produces

ELF (Executable and Linkable Format) is the standard file format for compiled programs, used by Linux and by bare-metal toolchains alike. Three of its parts matter here:

- **Sections:** named blocks of bytes, each with the address it must be loaded at. `.text` holds instructions, `.data` initialised variables, `.bss` variables that start at zero.
- **Symbols:** names with addresses, such as `_start` (the first instruction) and `tohost`.
- **Entry point:** the address where execution starts; here, the address of `_start`.

Everything else in the file, such as debug information, is ignored by this flow.

Example: a minimal program that reports "pass" and then waits.

```asm
    .section .text.init
    .globl _start
_start:
    li   gp, 1            # value to report: 1 = pass
    la   t0, tohost       # t0 = address of tohost
    sw   gp, 0(t0)        # report
1:  j    1b               # wait for the testbench to end the run

    .section .tohost, "aw", @progbits
    .align 6
    .globl tohost
tohost:   .dword 0
    .align 6
    .globl fromhost
fromhost: .dword 0
```

`li`, `la` and `j` are pseudo-instructions ([rv32i-isa.md](rv32i-isa.md) §2.2); `la` becomes two instructions, [`auipc`](rv32i-isa.md#u-type-instructions) and [`addi`](rv32i-isa.md#i-type-instructions). `1:` is a local label and `1b` means "label `1`, searching backwards", so `j 1b` jumps to itself; `.align 6` moves to the next multiple of 2^6 = 64 bytes and `.dword 0` reserves one 8-byte zero. Linked with this project's linker script (section 2.2), the ELF contains:

| Section | Load address | Size (bytes) | Contents |
|---|---|---|---|
| `.text.init` | `0x8000_0000` | `0x14` | The five instructions |
| `.tohost` | `0x8000_0040` | `0x48` | `tohost` and `fromhost` |

| Symbol | Address |
|---|---|
| `_start` (entry point) | `0x8000_0000` |
| `tohost` | `0x8000_0040` |
| `fromhost` | `0x8000_0080` |

The simulator's memory model cannot read ELF. `objcopy -O verilog` writes the loadable bytes as a text file that the SystemVerilog task `$readmemh` can load:

```text
@00000000
93 01 10 00 97 02 00 00 93 82 C2 03 23 A0 32 00
6F 00 00 00
@00000040
00 00 00 00 00 00 00 00 ...
```

An `@` line gives an address; the bytes that follow are stored from that address upward. The addresses here are offsets from the start of RAM: the runner asks `objcopy` to subtract `0x8000_0000`, so they index the memory model's array directly. The bytes are little-endian: the first instruction, `li gp, 1` = `0x00100193`, appears as `93 01 10 00`.

`nm` lists the symbols; the runner takes the address of `tohost` from it and passes it to the testbench, which then watches the core's data port for a store to that address (section 2.4). The start address is not passed: the core always starts at `_start`, which the linker script places at the core's reset address (section 2.2).

### 2.2 Linker script and memory map

The linker decides at which address each section is placed, following a *linker script*. The script encodes the memory map of the simulated system, which has a single RAM:

| Region | Start | End | Size |
|---|---|---|---|
| RAM | `0x8000_0000` | `0x800F_FFFF` | 1 MiB |

An access to any other address has no device behind it; the memory model answers it with an error response (OBI `err`, see [obi.md](obi.md)).

The core's *reset address* (also called boot address) is the address of the first instruction it fetches after reset: `0x8000_0000`, the start of RAM. The linker script `sw/env/link.ld` places the sections in this order:

1. `.text.init` — the start-up code, so that `_start` lands exactly on the reset address.
2. `.tohost` — `tohost` and `fromhost`, each 64-byte aligned.
3. `.text`, `.data`, `.bss`.

RAM starts at `0x8000_0000` because Spike places its RAM there and riscv-tests are linked there. Using the same address lets the same ELF run on both, which the Phase 1 comparison with Spike relies on. The 64-byte alignment of `tohost` is also the riscv-tests convention, kept for the same reason.

### 2.3 riscv-tests

riscv-tests is the RISC-V community's suite of small, self-checking assembly programs, roughly one per instruction. Suites are named `rv<XLEN><mode><extension>`: `rv32ui` is "RV32, user-level, integer base set". Others include `rv32um` (the `M` extension), `rv32uc` (`C`) and `rv32mi` (machine-mode features). Phase 0 runs `rv32ui`, about 40 programs (`add.S`, `lw.S`, `beq.S`, …).

Each program is a sequence of numbered test cases written with macros. Before each case, the program puts the case number into register `gp` (`x3`), which the macros call `TESTNUM`. It then runs the instruction under test on known operands, compares the result with the expected value, and jumps to `fail` on a mismatch. Case 3 of `add.S` is written as:

```asm
TEST_RR_OP( 3, add, 0x00000002, 0x00000001, 0x00000001 );
```

and expands, slightly simplified, to:

```asm
test_3:
    li   gp, 3                # TESTNUM = 3
    li   x11, 0x00000001      # first operand
    li   x12, 0x00000001      # second operand
    add  x14, x11, x12        # instruction under test
    li   x7, 0x00000002       # expected result
    bne  x14, x7, fail        # mismatch: report failure
```

If every case passes, the program reaches `pass`. The test needs no reference model, only a way to report its outcome, and that is delegated to macros defined by a *test environment*: a header `riscv_test.h` that every test includes. The environment defines how a test starts (`RVTEST_CODE_BEGIN`), how it reports (`RVTEST_PASS`, `RVTEST_FAIL`) and where its data goes (`RVTEST_DATA_BEGIN`, `RVTEST_DATA_END`). Replacing the environment changes how tests start and report without touching the test cases.

### 2.4 `tohost`

`tohost` is a 64-bit variable in its own section that a program writes once to report its result. The name comes from HTIF (Host-Target Interface), Spike's mechanism through which a simulated program (the *target*) sends requests to the simulator (the *host*). The value encodes the result:

| Value written | Meaning |
|---|---|
| `1` | All test cases passed |
| `(n << 1) \| 1`, n ≥ 1 | Test case n failed |

Example: case 3 fails, so `gp = 3` and the program writes `(3 << 1) | 1 = 7`. The testbench sees the write, computes `7 >> 1 = 3`, and prints `TEST FAIL test 3`.

The testbench does not need to understand the program. It watches the core's data port for a write to the `tohost` address.

### 2.5 This project's minimal environment

The standard riscv-tests environment starts each test by configuring control and status registers (CSRs: special registers that control the processor itself), installs a trap handler (the routine that runs when an exception or interrupt occurs; [rv32i-isa.md](rv32i-isa.md) §2.4), and reports the result with an [`ecall`](rv32i-isa.md#i-type-instructions) instruction whose handler writes `tohost`. The Phase 0 core has no CSRs and no exception handling, so the project supplies its own minimal environment in `sw/env/riscv_test.h`:

- Everything runs in machine mode. RISC-V defines privilege modes — machine (M), supervisor (S) and user (U) — of which only M, the most privileged, is mandatory. A core with only M-mode runs all code in it.
- `RVTEST_CODE_BEGIN` places `_start` in `.text.init` and falls straight into the first test case: no CSR set-up, no trap handler.
- `RVTEST_PASS` stores `1` to `tohost`, then loops forever.
- `RVTEST_FAIL` stores `(TESTNUM << 1) | 1` to `tohost`, then loops forever; when `TESTNUM` is 0 it loops before the store, so a failure before the first test case ends as a timeout, not `FAIL test 0`.
- `TESTNUM` is `gp`, as in the standard environment.

The test cases themselves are the unmodified upstream code. The environment leaves out only the set-up of features the core does not have.

**Exclusion rule.** A test that needs a feature the core legitimately lacks is listed in `sw/isa/exclusions.txt`, one line per test: `<test> <reason>`. The reason names the missing feature and the phase that adds it. A test is never excluded because the core has a bug. The Phase 0 exclusions are:

| Test | Reason |
|---|---|
| `fence_i` | Needs `Zifencei` (instruction-fetch fence), Phase 2 |
| `ma_data` | Performs misaligned loads and stores, which stop this core; needs exception handling, Phase 2 |

### 2.6 Retire trace

An instruction *retires* when it completes and its effects — register write, memory write, next PC — become part of the program-visible state. The *retire trace* is a text file with one line per retired instruction, in program order.

The trace records what each instruction did, not when it did it. A simple core and a pipelined core running the same program produce the same trace; only their cycle counts differ. That property makes the trace useful twice:

- **Debugging:** find the first wrong line of the trace instead of searching a waveform.
- **Comparison with Spike (Phase 1):** Spike's commit log records the same facts for each instruction of the same ELF — PC, encoding, register written and its value, memory address and store data — in its own format, and it also lists the instructions of Spike's built-in boot code before the program starts. A script brings both traces to a common form and then compares them line by line. [spike-diff.md](spike-diff.md) describes the comparison.

The core reports each retired instruction on its `rvfi_o` output port, using the signal names of RVFI (RISC-V Formal Interface, a convention from the riscv-formal project). The testbench formats these reports as trace lines.

## 3. Interface

The program testbench is a simulation binary built by Verilator. It takes plusargs as input and produces one result line, an exit status and, optionally, a trace file and a pipe log.

### 3.1 Plusargs

A *plusarg* is a command-line option of a simulation binary, written `+NAME=value` and read inside SystemVerilog with `$value$plusargs`.

| Plusarg | Value | Default | Meaning |
|---|---|---|---|
| `+HEX=<file>` | Path | Required | Memory image from `objcopy -O verilog`, addresses relative to the RAM base `0x8000_0000` |
| `+TOHOST=<addr>` | Hex, no `0x` prefix (e.g. `80000040`) | Required | Address of `tohost`, as printed by `nm` |
| `+TRACE=<file>` | Path | No trace | Write the retire trace to this file |
| `+PIPE=<file>` | Path | No pipe log | Write the stages of the pipeline in every cycle to this file (section 3.4). Profiles `stall` and `fwd` only; with `simple`, which has no stages, the run stops with an error. |
| `+TIMEOUT=<n>` | Decimal cycle count | `1000000` | End the run as a timeout failure after n cycles |
| `+MEM_LAT=<mode>` | `fixed` or `random` | `fixed` | Memory model latency. `fixed`: grant in the request cycle, response in the next cycle. `random`: grant delayed by 0–3 cycles, response 1–4 cycles after the grant. |
| `+MEM_SEED=<n>` | Decimal | `1` | Seed for the random latencies |

### 3.2 Result lines

Every run that ends normally prints exactly one of these lines, preceded by a line `CYCLES <n>` (see below):

| Line | When | Exit status |
|---|---|---|
| `TEST PASS` | The program wrote `1` to `tohost` | 0 |
| `TEST FAIL test <n>` | The program wrote a value v ≠ 1 to `tohost`; n = v >> 1, in decimal. The environment only ever writes odd values; an even value still counts as a failure, but the printed number then means nothing. | Non-zero |
| `TEST FAIL timeout pc=<hex>` | `+TIMEOUT` cycles passed without a write to `tohost`. `pc` is the address of the last retired instruction, or `00000000` if none retired. | Non-zero |
| `TEST FAIL trap pc=<hex> insn=<hex>` | The core stopped on an instruction it cannot execute. `pc` and `insn` are that instruction's address and encoding. | Non-zero |

`<hex>` is 8 lowercase hex digits without a prefix. The test runner checks results by line prefix, for example `TEST FAIL trap`.

**The `CYCLES` line.** Just before the result line, the testbench prints `CYCLES <n>`, where n is the number of clock cycles from reset release up to and including the cycle in which the end of the run is seen. Cycle 0 is the first cycle after reset release, the one in which the first fetch request goes out. The end of the run is seen in different cycles:

| Run ends with | n counts up to and including |
|---|---|
| `TEST PASS` or `TEST FAIL test <n>` | The cycle in which the store to `tohost` retires |
| `TEST FAIL trap` | The cycle of the halt report, not the 16 cycles watched after it (section 5, rule 9) |
| `TEST FAIL timeout` | The last cycle before the timeout, so n equals `+TIMEOUT` |

The line is not a result line: a run still prints exactly one `TEST` line. A run that ends without a result line (rules 9 to 12 of section 5) prints no `CYCLES` line either. The runner compares n with an expected count only for the programs listed in a cycles file such as `sw/hazard/cycles.txt`, which has one line `<name> <profile> <cycles>` per program and build profile, and only at `MEM_LAT=fixed`. With random latency the count varies with the seed. A mismatch has the status `CYCLES`. How the expected counts are derived is in [core-pipeline.md](../core-pipeline.md) §5.6.

### 3.3 Trace line format

No standard text format for a retire trace exists. RVFI standardises only the signal names the core reports, and Spike's commit log is Spike's own format. The format below is this project's: one line per instruction, fixed field order and fixed-width numbers, so that two traces can be compared with `diff`.

```text
<order> <pc> <insn> [x<rd>=<value>] [mem <r|w> <addr> <data>]
```

| Field | Format | Meaning |
|---|---|---|
| `<order>` | Decimal | Position in program order, counting from 0 |
| `<pc>` | 8 hex digits | Address of the instruction |
| `<insn>` | 8 hex digits | Instruction encoding |
| `x<rd>=<value>` | Register number in decimal; value in 8 hex digits | Register written and the value written. Omitted when the instruction writes no register or its `rd` is `x0`. |
| `mem <r\|w> <addr> <data>` | `r` or `w`; address and data in 8 hex digits | Memory read (load) or write (store). `addr` is the byte address the instruction accessed. `data` is the value read or written, zero-extended from the access size. Omitted for instructions that do not access memory. |

Two fields are decimal: `<order>` and the register number in `x<rd>`. All other numbers — `<pc>`, `<insn>`, `<value>`, `<addr>` and `<data>` — are exactly 8 lowercase hex digits without a `0x` prefix. Fields are separated by single spaces, and the optional fields appear in the order shown.

The Phase 0 core has no CSRs and takes no traps, so the format has no field for either. Phase 2, which adds both, extends it with the CSR an instruction writes and its new value, and with the entry into a trap handler, because Spike's commit log reports both and the comparison must cover them.

Example: the trace of the program in section 2.1.

```text
0 80000000 00100193 x3=00000001
1 80000004 00000297 x5=80000004
2 80000008 03c28293 x5=80000040
3 8000000c 0032a023 mem w 80000040 00000001
```

Line 3 is the store to `tohost`, which ends the run, so the jump that follows never appears. For a load, the `mem` field shows the raw value read and the register field shows it after extension. A [`lb x7, -1(x8)`](rv32i-isa.md#i-type-instructions) at address `80000100` with `x8 = 80001001`, reading the byte `0x80`, gives:

```text
17 80000100 fff40383 x7=ffffff80 mem r 80001000 00000080
```

### 3.4 Pipe log format

The *pipe log* records when each instruction was where, which the retire trace leaves out on purpose. It has one line per cycle and shows the instructions in the five stages of the pipeline core ([pipelining.md](pipelining.md) §2.1). The format is this project's own, made to be read by `py/pipeview.py`, which turns it into a table of instructions by cycles (section 7).

```text
<cycle> <IF> <ID> <EX> <MEM> <WB>
```

`<cycle>` counts from 0 as in section 3.2, so the last line of a run that ends with a result line has the number n − 1 of its `CYCLES <n>` line. Each stage is `-` if it holds no instruction, otherwise an entry:

```text
<number>:<pc>[!]
```

| Field | Format | Meaning |
|---|---|---|
| `<number>` | Decimal | Position of the instruction in the order of the fetch requests, counting from 0. It stays with the instruction in all stages. An address that is fetched again, as in a loop, gets a new number. |
| `<pc>` | 8 hex digits | Address of the instruction |
| `!` | | The instruction ends here: at the end of this cycle it is dropped. In WB, the mark means that the core stops on the instruction: this is the cycle of the [halt record](../core-pipeline.md#53-from-fault-to-halt). |

An instruction is in IF from the first cycle of its fetch request until the cycle before it reaches ID. If memory is slow or ID is held, two instructions can be in IF at once. IF then has two entries, the older one first, separated by a comma without a space. The other stages hold at most one instruction. A wrong-path instruction is listed up to and including the cycle of the flush; its request may stay on the bus for longer ([fetch.md](../blocks/fetch.md) §5.2), but nothing waits for it any more.

Example: a taken branch at `80000000` with the target `80000020` and the fastest memory. It is the table of [pipelining.md](pipelining.md) §4.4 up to cycle 4; the instructions fetched behind the target are left out.

```text
0 0:80000000 - - - -
1 1:80000004 0:80000000 - - -
2 2:80000008! 1:80000004! 0:80000000 - -
3 3:80000020 - - 0:80000000 -
4 - 3:80000020 - - 0:80000000
```

In cycle 2 the branch is in EX and flushes the two instructions behind it. With slow memory, a line with two instructions in IF looks like this:

```text
23 7:8000001c,8:80000020 - - - -
```

## 4. Behaviour

One run proceeds in six steps. Each step has a short name; the build files, the runner and the testbench use the same name as a prefix on their log lines, so a log line points back to the step described here.

| Step | Name | Done by |
|---|---|---|
| 1 | `build` | `sw/` Makefile |
| 2 | `extract` | Runner (`py/run_tests.py`) |
| 3 | `load_mem` | Testbench |
| 4 | `run_sim` | Testbench |
| 5 | `end_sim` | Testbench |
| 6 | `report` | Testbench |

1. **`build`.** GCC assembles the test with the environment header and links it with `link.ld` into an ELF.
2. **`extract`.** `objcopy` writes the hex memory image; `nm` gives the `tohost` address.
3. **`load_mem`.** The testbench loads the image into the memory model and holds the core in reset.
4. **`run_sim`.** After reset, the core fetches its first instruction from `0x8000_0000` and executes the program. The testbench writes one trace line per retired instruction if `+TRACE` is given.
5. **`end_sim`.** The first of these events ends the run:
   - the program writes to `tohost` → `TEST PASS` or `TEST FAIL test <n>`;
   - the core stops on an instruction it cannot execute → `TEST FAIL trap ...`, after a check that nothing younger had an effect (section 5, rule 9);
   - `+TIMEOUT` cycles pass → `TEST FAIL timeout ...`.
6. **`report`.** The testbench prints the `CYCLES` line and the result line, closes the trace file and exits with the matching status.

The result line itself carries no prefix, so that it keeps the exact form of section 3.

Example log of one run, ending in a failure (the first line comes from the `sw/` Makefile, the second from the runner, the rest from the testbench; illustrative paths):

```text
[build] sw/smoke/fail.S -> build/sw/smoke/fail.elf
[extract] build/sw/smoke/fail.hex, tohost=80000040
[load_mem] build/sw/smoke/fail.hex
[run_sim] reset released, pc=80000000
[end_sim] tohost write 00000007 at cycle 24
CYCLES 25
TEST FAIL test 3
```

A failing run also makes Verilator print `%Fatal: tb_top.sv:...: Assertion failed in tb_top.report: tb_top: run failed`, `%Error: ... Verilog $stop` and `Aborting...` after the result line, and a passing run prints a one-line `- tb_top.sv:...: Verilog $finish` notice. This is how Verilator reports the testbench's own `$fatal` and `$finish` (exit status 1 on failure), not a core assertion; the runner reads only the `CYCLES` and `TEST` lines.

Worked example: a program sets `gp = 3` and executes `RVTEST_FAIL`. The store writes `7` to `tohost`; the testbench sees the write on the data port, prints `TEST FAIL test 3` and exits with a non-zero status.

## 5. Rules

1. A program's first instruction, `_start`, is at `0x8000_0000`.
2. Every loadable section lies inside RAM, `0x8000_0000`–`0x800F_FFFF`.
3. A program reports its result by writing `tohost` once. The testbench detects the write when memory accepts it on the data port. It ends the run once that store has retired, so the store is the last line of the trace.
4. The value `1` means pass; any other value v is a failure, reported as test case v >> 1. Only odd values come from `RVTEST_FAIL`; for an even value the reported number is meaningless.
5. A core halt (`TEST FAIL trap`) or a timeout is a failure, whatever `tohost` holds.
6. Every run prints exactly one result line, in the exact format of section 3.2. The exit status is 0 only for `TEST PASS`. The exception is a run that breaks rule 9, 10, 11 or 12.
7. The trace has one line per retired instruction, in program order. An instruction that stops the core does not retire and has no trace line; its address and encoding appear in the `TEST FAIL trap` line instead.
8. The test environment omits only features the core lacks. A test is excluded only for a missing feature, with the reason and the phase that adds it.
9. A core halt must be precise: no instruction younger than the halting one may access data memory. The result line cannot show this, because a core could let a younger store through and still report the halt correctly. The testbench therefore counts. In the cycle of the halt report, the number of data requests granted so far must equal the number of loads and stores retired; it is one higher if the core halts on an error response, because the access that failed was granted but did not retire. For the next 16 cycles there must be no further grant and no further retire report. Only then does the testbench print `TEST FAIL trap`; the cycle in its `[end_sim]` line is that of the halt report. A violation ends the run with `data access younger than the halting instruction` and without a result line, which the runner reports as `ERROR`.
10. Retire reports come in program order. On every report, the halt record included, `pc_rdata` equals the `pc_wdata` of the report before (the first one equals the reset address) and `order` counts up from 0 without a gap. The `order` number alone cannot show a lost or repeated instruction, because the core counts it itself; the chain of addresses can. A violation ends the run with `retired out of program order` and without a result line, which the runner reports as `ERROR`.
11. Every retired instruction reports the operand values that the program order gives it. The testbench keeps its own copy of the registers, all 0 at reset like those of the core, and writes it from the `rd` fields of each retire report. On the next reports, `rs1_rdata` and `rs2_rdata` must equal the copy's values of the registers `rs1_addr` and `rs2_addr`, which is 0 for address 0. The comparison comes before the report's own `rd` is written. The halt record is not checked, because its operand fields are always 0. The check finds an operand that a pipeline took from the wrong place even if the program's result does not depend on it. A violation ends the run with `operand differs from the last value written` and without a result line, which the runner reports as `ERROR`.
12. On both OBI ports, a request that has not been granted stays on the bus, with the same `addr`, `we`, `be` and `wdata`, until it is granted ([obi.md](obi.md), rule 1). Each port has a checker, `dv/sv/obi_req_check.sv`, for every profile. It is off while reset is active: in reset the cores already hold `req` high with `BOOT_ADDR`, and memory does not grant. A violation ends the run with `Assertion failed ... obi_req_check` and without a result line, which the runner reports as `ERROR`.

## 6. Comparison with alternatives

There are several ways for a test to report its result.

| Method | How it works | Used by |
|---|---|---|
| `tohost` write | The program writes a value to a known address; the testbench watches the bus. | riscv-tests on Spike; this project |
| `ecall` and trap handler | The test executes `ecall`; a trap handler writes `tohost`. | The standard riscv-tests environment. Needs CSRs and exception handling. |
| Signature dump | The test writes results to a memory region; after the run, the region is dumped and compared with the same region from a reference model. | riscv-arch-test (Phase 2) |
| Memory-mapped device register | The program writes to an "exit" or console register that the testbench handles. | Many SoC testbenches; this project's console output for benchmarks (later phases) |

`tohost` needs nothing from the core beyond correct stores, which suits a core without exceptions. The signature method checks more state per test and arrives with the compliance suite in Phase 2.

For loading the program, the alternative to a hex file is an ELF loader inside the simulator, written in C and called through DPI. It saves the conversion step but adds C code to the testbench; the hex file plus `$readmemh` keeps the testbench pure SystemVerilog.

For debugging, the trace and the waveform answer different questions. The trace shows *which* instruction first went wrong; the waveform around that instruction's cycles shows *why*.

## 7. Use in this project

| File | Role |
|---|---|
| `sw/env/riscv_test.h` | The minimal test environment (section 2.5) |
| `sw/env/link.ld` | The linker script (section 2.2) |
| `sw/smoke/*.S` | Smoke programs, one per way a run can end |
| `sw/isa/exclusions.txt` | Excluded riscv-tests, with reasons |
| `dv/sv/tb_top.sv` | The program testbench |
| `sw/hazard/*.S`, `expected.txt`, `cycles.txt` | Hazard programs of the pipelined core, their expected result lines and their expected cycle counts |
| `py/run_tests.py` | The runner: converts each ELF, runs the simulator, checks the result line and, where listed, the cycle count, prints a summary table |
| `py/pipeview.py` | Turns a pipe log (section 3.4) into a table of instructions by cycles |
| `py/check_pipe.py` | Compares the pipe logs of a set of runs with their retire traces (`make test-pipe-numbering`) |
| `dv/sv/obi_req_check.sv` | The check of rule 12, one instance per OBI port of the testbench |

The smoke programs check that each ending of a run is reported correctly, so a broken testbench cannot report a false pass:

| Program | What it does | Expected result |
|---|---|---|
| `pass` | Executes `RVTEST_PASS` at once | `TEST PASS` |
| `fail` | Sets `TESTNUM = 3`, executes `RVTEST_FAIL` | `TEST FAIL test 3` |
| `hang` | Jumps to itself forever (`j .`) | `TEST FAIL timeout pc=80000000` |
| `illegal` | Executes the all-zero word | `TEST FAIL trap pc=80000000 insn=00000000` |
| `misaligned` | Loads a word from `0x8000_0002` | `TEST FAIL trap pc=80000008 insn=0002a303` |
| `bus_err` | Loads a word from `0x100`, outside RAM (data response with `err`) | `TEST FAIL trap pc=80000004 insn=0002a303` |
| `fetch_err` | Jumps to `0x100`, outside RAM (fetch response with `err`) | `TEST FAIL trap pc=00000100 insn=00000000` |
| `misaligned_jump` | Jumps to `0x8000_0002` | `TEST FAIL trap pc=80000008 insn=00028067` |

Make targets:

- `make test-smoke` — run the smoke programs.
- `make test-hazard` — run the hazard programs of [core-pipeline.md](../core-pipeline.md) §5.6; at `MEM_LAT=fixed` also check each cycle count listed for `CFG` in `sw/hazard/cycles.txt`. `CFG` must be one profile name.
- `make test-isa` — run riscv-tests `rv32ui`. `make test-isa MEM_LAT=random SEEDS=3` repeats every test with random memory latency and three seeds.
- `make run TEST=<name>` — run one test with the trace on; the trace is `build/trace/<profile>/<suite>/<name>.trace`, for example `build/trace/fwd/rv32ui/add.trace`. A name that exists in more than one suite is an error; give the suite as well (`TEST=rv32ui/add`). Read the trace next to the disassembly (`riscv-none-elf-objdump -d` of the ELF) to follow the program instruction by instruction.
- `make pipeview TEST=<name> CFG=<stall|fwd>` — run one test and show the run as a pipeline table like those of [pipelining.md](pipelining.md), with the disassembly from the ELF. The table is written to `build/pipeview/<profile>/<suite>/<name>.md` and, if it has at most 40 cycles and 40 rows, also printed. It shows the whole run up to 200 cycles; `CYCLES=<from>:<to>` selects other cycles, both ends included, and is checked before anything is built. If the program does not give its expected result, the table is still written and printed, and the target then exits with an error. Instructions dropped in IF or ID are marked `(flushed)`, those dropped in EX or MEM behind an access with an error response `(discarded)`. With `MEM_LAT=random` there is one table per seed.
- `make test-trace-eq CFG=<stall|fwd>` — check that a pipeline profile gives the same retire traces as the simple core. It runs `rv32ui` and the hazard programs, except those that halt, first on `simple` and then on `CFG`, and compares the two sets of traces with `diff`. Any difference fails, and so does a run that leaves no trace. Each call writes into a new directory, `build/trace-eq/<date>-<time>/`, so traces of earlier runs cannot affect the result. The old directories stay until you delete them; nothing else uses them.
- `make test-pipe-numbering CFG=<stall|fwd>` — check the numbering of the instructions in the pipe log. The testbench numbers the instructions in IF itself, and a wrong numbering would still give a table that looks right. The target runs every hazard program, with the fastest memory and with `MEM_LAT=random` and three seeds, and `py/check_pipe.py` compares each pipe log with the retire trace of the same run: the rows that reach WB have the PCs of the trace lines in the same order, a run that ends in a halt record has one row with the halt cell, and the last cycle in which a row is in WB is `CYCLES` − 1. Each call writes into a new directory, `build/pipe-check/<date>-<time>/`.
- `make diff TEST=<name>` and `make test-diff` — compare retire traces with Spike's commit log of the same program; [spike-diff.md](spike-diff.md) §7.
- `make test-py` — run the unit tests of the Python tools, `py/tests/`, which use hand-written logs and need no simulator.
- `make ci` — what CI runs after `make lint` and `make test-ip`: `make docs-check`, `make test-py`, the self-test of the Spike comparison (`tools/tests/spike_diff_negative.sh`), and for each profile `make ci-profile CFG=<profile>`. That target runs `test-smoke`, `test-hazard` and `test-isa` at the fastest memory, `test-isa` with `MEM_LAT=random SEEDS=3`, `test-smoke` with `MEM_LAT=random SEEDS=3`, `test-hazard` with `MEM_LAT=random SEEDS=10` (the program `fwd_held` needs the seeds to reach all its cases), and for `stall` and `fwd` also `test-trace-eq` and `test-diff` (each fixed, and `MEM_LAT=random SEEDS=3`) and `test-pipe-numbering`. The profiles share `build/sw/`, so they run one after the other, never at the same time.

## 8. References

- riscv-tests: README, the environment header `env/p/riscv_test.h`, and the test macros `isa/macros/scalar/test_macros.h`.
- *Tool Interface Standard (TIS) Executable and Linking Format (ELF) Specification*, and RISC-V International, *RISC-V ABIs Specification* (RISC-V ELF conventions).
- GNU binutils documentation: `ld` (linker scripts), `objcopy`, `nm`.
- riscv-formal: RVFI (RISC-V Formal Interface) specification.
- Spike (riscv-isa-sim): README, HTIF and the commit log.
- This project: [rv32i-isa.md](rv32i-isa.md), [obi.md](obi.md), [core-simple.md](../core-simple.md).
