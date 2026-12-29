# Spike comparison — checking the core against a reference model

The Spike comparison is a check of the core against Spike, the reference simulator of RISC-V: the same program runs on the core and on Spike, and a script compares the two records of what each instruction did, line by line. The first line that differs names the first instruction the core got wrong, with its address, its encoding and both values. This finds wrong results that the program itself never checks.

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

A riscv-tests program checks itself ([test-flow.md](test-flow.md) §2.3). It computes a result, compares it with the expected value written into the program, and reports pass or fail through `tohost`. That check covers only the values the program compares. Every other value an instruction produces, such as a loop counter, an address or an intermediate result, can be wrong without the program noticing.

An example from `add.S`: test case 20 runs its instruction twice in a loop. The upstream suite repeats it so that the second pass runs with the instructions already in caches and branch predictors, on cores that have them. The loop counter is register `x4`:

```asm
test_20:
    li   gp, 20
    li   x4, 0               # loop counter
1:  li   x1, 13
    li   x2, 11
    add  x14, x1, x2         # instruction under test
    mv   x6, x14
    addi x4, x4, 1           # count the pass
    li   x5, 2
    bne  x4, x5, 1b          # second pass
    li   x7, 24
    bne  x6, x7, fail        # the only value the program checks
```

Suppose a core bug makes the [`addi`](rv32i-isa.md#i-type-instructions) `x4, x4, 1` of the first pass write 2 instead of 1. The loop then ends after one pass instead of two, `x6` still holds 24, and the program reports `TEST PASS`. The second pass, the one the test case exists for, never ran.

A *reference model* closes this gap. It is a second, trusted implementation of the instruction set that runs the same program and records every value it produces. If the core's record differs from the model's in any value, the core is wrong at that instruction, whatever the program checks.

## 2. Concept

### 2.1 Instruction-set simulator

An *instruction-set simulator* (ISS) is a program that executes machine code one instruction at a time and models only the architectural state: the registers, the program counter (PC), memory and the control and status registers (CSRs). It has no clock, no pipeline and no bus timing. Each instruction reads that state, updates it, and is done before the next one starts. This is the instruction set as the specification defines it, with none of the hardware that makes a real core fast.

Spike (the repository is named `riscv-isa-sim`) is the reference ISS of RISC-V. RISC-V International maintains it, new extensions are usually implemented in Spike first, and many open cores, Ibex and CVA6 among them, are verified against it. When Spike and the core disagree, the core is assumed wrong until shown otherwise.

A second executable model, Sail, is written directly from the formal specification and is the reference of the compliance suite riscv-arch-test. This project uses it from Phase 2 ([test-flow.md](test-flow.md) §1). For the comparison of every instruction, Spike is the usual choice: it is faster, its commit log has a fixed one-line-per-instruction format, and the cores named above are compared against it.

### 2.2 How Spike runs a program

Spike runs the same ELF file as the core. Two command-line options make Spike match the core and its testbench: the instruction set (`rv32i`) and the memory map (RAM at `0x8000_0000`, 1 MiB, the same as `link.ld`).

Spike does not start at `0x8000_0000`. Like a real board, it starts in a small *boot ROM* at `0x1000`, five instructions that Spike writes there itself:

| Address | Instruction | What it does |
|---|---|---|
| `0x1000` | `auipc t0, 0` | `t0` = `0x1000`, the ROM's own address |
| `0x1004` | `addi a1, t0, 32` | `a1` = `0x1020`, address of a description of the simulated machine (device tree) |
| `0x1008` | `csrr a0, mhartid` | `a0` = number of this hart (hardware thread), 0 |
| `0x100c` | `lw t0, 24(t0)` | `t0` = the ELF's entry address, `0x8000_0000`, stored in the ROM at `0x1018` |
| `0x1010` | `jr t0` | Jump to the program |

The program then starts at `0x8000_0000`, as it does on the core. Two differences remain, and the comparison deals with both:

- **The boot ROM instructions** appear in Spike's log but not in the core's trace, because the core starts at `0x8000_0000` directly. The comparison drops every Spike line with a PC below `0x8000_0000`.
- **Two registers start with different values.** After the boot ROM, Spike has `t0` (`x5`) = `0x8000_0000` and `a1` (`x11`) = `0x1020`; `a0` (`x10`) is 0, as on the core, where every register is 0 after reset. The test programs write a register before they read it, so the difference never reaches a result. A program that read `x5` or `x11` before writing it would give a mismatch, and the comparison would be right to report it: such a program depends on register values that the specification leaves unspecified at reset.

**How Spike ends.** Spike uses the same `tohost` convention as the testbench ([test-flow.md](test-flow.md) §2.4). Its HTIF (Host-Target Interface, the channel between the simulated program and Spike itself) looks up the `tohost` symbol in the ELF and reads that address from time to time. After the program's store of 1, the program loops on a jump to itself, and Spike keeps executing that loop until its next look at `tohost`, which can be thousands of instructions later. Then Spike exits with status 0. The comparison cuts Spike's log after the store to `tohost`, the same point where the testbench ends the core's run.

### 2.3 Spike's commit log

With the option `--log-commits`, Spike writes one line per *committed* (retired) instruction. Each line holds the PC, the encoding, the register written with its new value, and the memory access. Three lines, from the programs `add`, `lb` and `sb`. The disassembly and the comments below use the ABI names of the registers (`gp` is `x3`, `tp` is `x4`, `sp` is `x2`, `ra` is `x1`, `a4` is `x14`; [rv32i-isa.md](rv32i-isa.md) §3.1):

```text
core   0: 3 0x80000000 (0x00200193) x3  0x00000002
core   0: 3 0x80000010 (0x00010703) x14 0xffffffff mem 0x80000310
core   0: 3 0x80000018 (0x00110023) mem 0x80000510 0xaa
```

Reading the first line from left to right: `core   0:` is Spike's label for hart 0 (a *hart* is a hardware thread; Spike calls each one a core, which has nothing to do with the core under test), privilege mode 3 (machine mode), PC `0x80000000`, encoding `0x00200193` ([`li`](rv32i-isa.md#i-type-instructions) `gp, 2`, which is `addi x3, x0, 2`), register `x3` written with `0x00000002`.

The second line is a [`lb`](rv32i-isa.md#i-type-instructions) `a4, 0(sp)`. It writes `x14` with `0xffffffff` and reads memory at `0x80000310`. Spike logs only the address of a load, not the value it read; the value appears through the register the load writes, here the byte `0xff` sign-extended.

The third line is an [`sb`](rv32i-isa.md#s-type-instructions) `ra, 0(sp)`. It writes no register, and stores the byte `0xaa` at `0x80000510`. Spike prints store data with as many hex digits as the store is wide: two for a byte, four for a half-word, eight for a word.

A write to `x0` is never logged, because `x0` stays 0 whatever is written to it.

### 2.4 The normalised form

The core's retire trace ([test-flow.md](test-flow.md) §3.3) records the same facts in a different format. The three instructions above appear in the core's traces as:

```text
0 80000000 00200193 x3=00000002
4 80000010 00010703 x14=ffffffff mem r 80000310 000000ff
6 80000018 00110023 mem w 80000510 000000aa
```

The two formats cannot be compared with `diff` as they are. The comparison therefore first brings each one to a common *normalised form*, one line per instruction:

```text
<pc> <insn> [x<rd>=<value>] [mem <addr> [<store data>]]
```

Each side drops what the other does not have, and both change to one number format:

| Field | Spike's log | Core's trace | Normalised |
|---|---|---|---|
| Hart and privilege mode | Present | Absent | Dropped: always hart 0, machine mode in Phase 1 |
| Position in program order | Absent | `<order>` | Dropped: the line number is the position |
| Number format | `0x` prefix, register field padded | No prefix | 8 lowercase hex digits, no prefix |
| Load data | Absent | Present | Dropped: checked through the register the load writes |
| Read or write marker | Absent: two fields mean a store | `r` or `w` | Absent: `mem <addr>` is a load, `mem <addr> <data>` a store |
| Store data | As wide as the store | Zero-extended to 8 digits | Zero-extended to 8 digits |

All three examples normalise to the same line from either side:

```text
80000000 00200193 x3=00000002
80000010 00010703 x14=ffffffff mem 80000310
80000018 00110023 mem 80000510 000000aa
```

After that the comparison is a plain line-by-line comparison of two lists of strings.

### 2.5 What the comparison catches and what it misses

The comparison sees every register write, every store, and the address of every load, of every instruction in order. It sees nothing about time.

| Kind of bug | Caught | How |
|---|---|---|
| Wrong value written to any register | Yes | The `x<rd>` field differs |
| Load from the wrong address, or the wrong value loaded | Yes | The `mem` address differs, or the loaded value shows in `x<rd>` |
| Store to the wrong address or with the wrong data | Yes | The `mem` fields differ |
| Wrong branch decision or jump target | Yes | The PC of the next line differs |
| An instruction skipped or executed twice | Yes | The lines shift; the first shifted line differs |
| The core stops early or runs on | Yes | One side ends first; the first missing line is the mismatch |
| Store of the wrong width, same data | Only later | See the example below the table |
| Too many stall cycles, wrong cycle count | No | Neither log has time in it; the cycle counts checked for the hazard programs ([core-pipeline.md](../core-pipeline.md) §5.6) cover this |
| A memory access issued and then dropped, a bus handshake broken | No | Not a retired instruction; the testbench checks these itself ([test-flow.md](test-flow.md) §5, rules 9 and 12) |
| A bug in an instruction no program executes | No | The comparison is only as wide as the programs run |
| A program that ends in a trap | Not in Phase 1 | The core halts where Spike would take a trap; the logs diverge by design (section 7) |

The width case, worked: the program has `sb x1, 0(x2)` with `x1` = `0x000000aa`, and a core bug executes it as a word store. The core's trace shows `mem w <addr> 000000aa`; Spike logs `mem 0x<addr> 0xaa`, which normalises to `000000aa` as well. The lines are equal, although the core also wrote zeros into the three bytes above. The mismatch appears only when a later load reads one of those bytes and gets 0 instead of the old value. If `x1` had a non-zero upper byte, the store data itself would differ at once.

## 3. Interface

### 3.1 Spike command line

```text
spike --isa=rv32i -m0x80000000:0x100000 --log-commits <program.elf>
```

| Option | Meaning |
|---|---|
| `--isa=rv32i` | Instruction set: the RV32I base only, as the core implements it |
| `-m0x80000000:0x100000` | One RAM region, base `0x8000_0000`, size 1 MiB |
| `--log-commits` | Write the commit log, one line per retired instruction, to standard error |

Spike exits with status 0 when the program stores 1 to `tohost`, and with status v >> 1 for another odd value v. (Spike treats an even value as a request to the host, not as an exit; the test environment never writes one.)

### 3.2 Commit log line

```text
core   <hart>: <priv> 0x<pc> (0x<insn>) [x<rd> 0x<value>] [mem 0x<addr> [0x<store data>]]
```

| Field | Format | Meaning |
|---|---|---|
| `<hart>` | Decimal, right-aligned in 4 characters | Hart number; always 0 here |
| `<priv>` | Decimal | Privilege mode: 3 is machine mode |
| `<pc>`, `<insn>` | 8 hex digits | Address and encoding of the instruction |
| `x<rd> 0x<value>` | Register number left-aligned in 2 characters; value 8 hex digits | Register written and its new value; absent for `x0` and for instructions without a destination |
| `mem 0x<addr>` | 8 hex digits | Byte address of a load |
| `mem 0x<addr> 0x<store data>` | 8 hex digits; data 2, 4 or 8 hex digits | Byte address and data of a store |

The table lists the fields Phase 1 programs produce. Spike also logs CSR writes, as `c<number>_<name> 0x<value>`; they appear in this comparison from Phase 2, when the core has CSRs.

### 3.3 Normalised line

| Field | Format | Meaning |
|---|---|---|
| `<pc>` | 8 hex digits | Address of the instruction |
| `<insn>` | 8 hex digits | Encoding |
| `x<rd>=<value>` | Register number in decimal; value 8 hex digits | Register written and its new value; absent when the instruction writes no register or writes `x0` |
| `mem <addr>` | 8 hex digits | Load: byte address |
| `mem <addr> <store data>` | 8 hex digits each; data zero-extended | Store: byte address and data |

Fields are separated by single spaces and appear in the order shown. Hex digits are lowercase.

### 3.4 The comparison script

```text
python3 py/spike_diff.py --elf <program.elf> --trace <core.trace> [--context <n>]
```

The script reads the `tohost` address from the ELF with `riscv-none-elf-nm`, runs Spike, normalises both logs, and compares them.

| Output | Meaning |
|---|---|
| `<trace>.spike.norm`, `<trace>.core.norm` | The two normalised logs, written next to the trace, for reading or for `diff` |
| `DIFF CLEAN <n> instructions` on standard output, exit status 0 | The logs are equal; n is the number of lines |
| `MISMATCH at instruction <i>` followed by both sides' lines around it, exit status 1 | Line i (counted from 0, the same as the trace's `<order>`) is the first that differs. `--context` sets how many lines before and after are shown; the default is 3 |
| A message on standard error, exit status 2 | Usage error, or a tool is missing or failed (Spike not installed, Spike crashed, ELF without `tohost`) |

In a mismatch report every line carries its index, the differing line is marked with `>`, and a side that has ended shows `(end of log)`.

## 4. Behaviour

### 4.1 One comparison, step by step

```mermaid
flowchart LR
    ELF["ELF file"] --> SPIKE["Spike<br/>--log-commits"]
    ELF --> NM["nm"]
    ELF --> CORE["core in the testbench<br/>(make run)"]
    NM --> TOHOST["tohost address"]
    SPIKE --> LOG["commit log"]
    CORE --> TRACE["retire trace"]
    LOG --> NS["normalise Spike<br/>drop boot ROM, cut after tohost store"]
    TOHOST --> NS
    TRACE --> NC["normalise core"]
    NS --> CMP["compare line by line"]
    NC --> CMP
    CMP --> REP["DIFF CLEAN or MISMATCH at instruction i"]
```

1. The core runs the program in the testbench with the trace on, as `make run` does. The run ends when the store to `tohost` retires, so that store is the trace's last line.
2. Spike runs the same ELF with the commit log on.
3. The script normalises Spike's log: it drops each line whose PC is below `0x8000_0000`, keeps the rest in order, stops after the first store to the `tohost` address, and converts each kept line as in section 2.4.
4. The script normalises the core's trace line by line.
5. It compares the two lists from the start. The first index at which the lines differ, or at which one list has ended and the other has not, is the mismatch.

The core's trace records what each instruction did, not when, so the trace of step 1 is the same for every memory latency and every seed of the random latency model, and so is the result of the comparison. A comparison that is clean at one latency but not at another points at a core bug that depends on timing.

### 4.2 Worked example: a wrong loop counter

Take the bug of section 1: the first `addi x4, x4, 1` of test case 20 in `add` writes 2 instead of 1. The program still prints `TEST PASS`. Both normalised logs agree up to instruction 124:

| # | Spike, normalised | Core, normalised |
|---|---|---|
| 123 | `800001ec 00208733 x14=00000018` | `800001ec 00208733 x14=00000018` |
| 124 | `800001f0 00070313 x6=00000018` | `800001f0 00070313 x6=00000018` |
| 125 | `800001f4 00120213 x4=00000001` | `800001f4 00120213 x4=00000002` |
| 126 | `800001f8 00200293 x5=00000002` | `800001f8 00200293 x5=00000002` |
| 127 | `800001fc fe5214e3` | `800001fc fe5214e3` |
| 128 | `800001e4 00d00093 x1=0000000d` | `80000200 01800393 x7=00000018` |

Line 125 differs in the value of `x4`. Line 128 differs too, in the PC: Spike takes the branch back for the second pass, the core does not. Only the first difference matters; everything after it follows from it. The script reports:

```text
MISMATCH at instruction 125
spike:
    122 800001e8 00b00113 x2=0000000b
    123 800001ec 00208733 x14=00000018
    124 800001f0 00070313 x6=00000018
  > 125 800001f4 00120213 x4=00000001
    126 800001f8 00200293 x5=00000002
    127 800001fc fe5214e3
    128 800001e4 00d00093 x1=0000000d
core:
    122 800001e8 00b00113 x2=0000000b
    123 800001ec 00208733 x14=00000018
    124 800001f0 00070313 x6=00000018
  > 125 800001f4 00120213 x4=00000002
    126 800001f8 00200293 x5=00000002
    127 800001fc fe5214e3
    128 80000200 01800393 x7=00000018
```

The report gives the PC `800001f4`. The disassembly of the ELF (`riscv-none-elf-objdump -d`) shows `addi tp, tp, 1` there (`tp` is `x4`), in `test_20`. From that line in the trace, `make pipeview` or a waveform at that instruction's cycles shows why the value is wrong.

### 4.3 Worked example: the core stops early

Take the program `add`, whose normalised logs have 428 lines when the core is correct. If the core stops after instruction 300 with `TEST FAIL timeout`, its trace has 301 lines and Spike's still has 428. The lines agree up to 300; at index 301 the core side has ended:

```text
MISMATCH at instruction 301
spike:
    ...
  > 301 8000038c 00208733 x14=00000018
core:
    ...
  > 301 (end of log)
```

A shorter trace is never reported as clean, even when all its lines agree. The same holds the other way: a core trace longer than Spike's is a mismatch at the first line Spike does not have.

## 5. Rules

1. Spike runs the same ELF as the core, with the instruction set and memory map of section 3.1.
2. Spike's lines with a PC below `0x8000_0000`, the boot ROM's, are dropped.
3. Spike's log is cut after the first store to the `tohost` address, the address `nm` gives for the symbol `tohost`. The core's trace already ends there.
4. A normalised line has the fields of section 3.3, in that order. Writes to `x0` are omitted, load data is not compared, store data is zero-extended to 8 hex digits.
5. The logs are compared line by line from the start. The first differing line is the mismatch; if one log ends first, its first missing line is the mismatch. Equal logs of equal length are clean.
6. A value that legitimately differs between Spike and the core is replaced by a fixed marker on both sides before the comparison. Each such *mask* is listed with the reason the difference is not a bug. Phase 1b has none. Plan 1c adds one: the value read from a cycle counter, which depends on timing.
7. A mismatch caused by a core bug is fixed in the core, never masked.
8. For a correct core, the comparison must be clean at every memory latency and seed, because neither log depends on timing. A mismatch at some latencies only is a core bug that depends on timing.

## 6. Comparison with alternatives

There are four common ways to decide whether a core ran a program correctly:

| Method | What is compared | When the bug is found | Set-up cost | Handles events the program does not control (interrupts, timers, device input) | Used by |
|---|---|---|---|---|---|
| Self-checking program | The values the program compares | At the end, as pass or fail | None beyond the test | Only if the test is written for them | riscv-tests |
| Signature comparison | A memory region the test fills with results, dumped after the run | After the run, region against region | Low | No | riscv-arch-test (Phase 2) |
| Offline trace comparison | Every retired instruction, from two complete logs | After both runs, first differing line | Low: Spike is a separate program | No: both runs must be fully determined by the program | This project, Phase 1 |
| Lockstep co-simulation | Every retired instruction, as it retires | At the instruction where it happens; the run stops there | High: Spike built as a library and called from the testbench through DPI after every retire | Yes: the testbench tells the model when an interrupt arrives or what a device returned | Ibex, CVA6, OpenHW core-v-verif |

In *lockstep* co-simulation, the reference model runs inside the testbench. Each time the core retires an instruction, the testbench steps the model by one instruction and compares at once. The advantage is not speed but control: when the core takes an interrupt or reads a timer, the testbench forces the model to do the same, so the two can stay in step even when the outcome depends on timing.

Phase 1 has no interrupts, no timers and no devices. Every run is fully determined by the program, and Spike can run alone. Offline comparison finds the same first mismatch as lockstep would, needs no C++ in the testbench, and keeps the two logs as files to read afterwards. A timer read can still be handled offline with a mask (rule 6): only its value differs, and the instructions after it are the same. An interrupt cannot: the instruction at which it arrives depends on timing, so the two logs take different paths from there. Lockstep becomes worth its cost when interrupts arrive, in Phase 2 and later.

## 7. Use in this project

| File | Role |
|---|---|
| `tools/install-pinned.sh`, `tools/versions.env` | Build Spike from source at the commit `SPIKE_COMMIT` into `tools/install/` ([setup.md](../../setup.md)) |
| `py/spike_diff.py` | The comparison script of section 3.4. It holds the masks of rule 6 in one table, and the Spike memory regions and ISA string of section 3.1 in one place |
| `py/tests/test_spike_diff.py` | Unit tests of the normalisation and the comparison, on a real Spike log excerpt and a real core trace |
| `tools/tests/spike_diff_negative.sh` | Self-test: one register value in a copy of a real trace is changed, and the script must report a mismatch at that instruction |

**Programs compared.** Every rv32ui program and every hazard program that ends with its store of 1 to `tohost`: 51 programs. The hazard programs `halt_shadow_store`, `err_shadow_store` and `err_shadow_fault` end in a halt and are not compared, because Spike takes a trap where the core halts and the logs diverge by design. The smoke programs are not compared either: they test the test flow itself, and all but `pass` end in a halt, a failure or a timeout. Plan 1c adds its kernels.

**Masks.** None in Phase 1b. Plan 1c adds a second Spike memory region for the console, enables the counter CSRs, and masks the values read from them.

Make targets:

- `make diff TEST=<name>` — run one program with the trace on, as `make run` does, then compare it with Spike and print the script's report. `CFG`, `MEM_LAT` and `SEEDS` apply; each run's report is printed under a line `== <suite>/<name>` (with several seeds, `<name>.s<seed>`). A program that is expected to end otherwise than with `TEST PASS`, such as `illegal`, is refused before anything is built. `make diff TEST=rv32ui/add` prints `DIFF CLEAN 428 instructions`; `build/trace/fwd/rv32ui/add.trace.spike.norm` and `.core.norm` next to the trace are the two normalised logs.
- `make test-diff` — run every program of the list above and compare each run with Spike: one line per run (`rv32ui/add    DIFF CLEAN 428 instructions`), then `<n>/<n> runs clean against Spike`. It fails if a run does not print `TEST PASS` or is not clean; the full report of such a run is in `<trace>.diff` next to its trace. Every call writes its traces into a new directory, `build/diff/<profile>-<mem_lat>-<date>-<time>/`. `CFG`, `MEM_LAT` and `SEEDS` apply. CI runs it for `stall` and `fwd`, at the fastest memory and with `MEM_LAT=random SEEDS=3`.
- Both targets use only the Spike that `make setup` built: if the `spike` found first on the path is another copy, or was built from another commit than `SPIKE_COMMIT`, they stop at once with a message that names `make setup`.

## 8. References

- Spike (riscv-isa-sim): README; the commit log (`--log-commits`); the boot ROM in `riscv/sim.cc`; HTIF in `fesvr/`.
- riscv-tests: README and `isa/macros/scalar/test_macros.h` (the test case macros, such as the loop of section 1).
- Sail RISC-V model: README.
- Ibex documentation: "Co-simulation System", lockstep comparison with Spike.
- This project: [test-flow.md](test-flow.md) (retire trace, `tohost`), [rv32i-isa.md](rv32i-isa.md), [core-pipeline.md](../core-pipeline.md).
