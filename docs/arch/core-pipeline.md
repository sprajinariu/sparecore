# Pipeline core — 5-stage in-order RV32I core

The pipeline core is an in-order RV32I processor that overlaps the execution of up to five instructions, one per stage: instruction fetch (IF), decode (ID), execute (EX), memory (MEM) and write-back (WB). With the fastest memory it retires one instruction per cycle, except where a data dependency or a taken branch costs extra cycles. It has the same ports as the simple core and gives the same results. A build-time profile selects the core: `stall` is the pipeline that handles data hazards only by waiting, `fwd` is the pipeline that forwards results between stages, and `simple` is the simple core, which stays available.

## Contents

1. [Purpose](#1-purpose)
2. [Concept](#2-concept)
3. [Interface](#3-interface)
4. [Architecture](#4-architecture)
5. [Behaviour and timing](#5-behaviour-and-timing)
6. [Configuration](#6-configuration)
7. [Performance](#7-performance)
8. [Limitations](#8-limitations)
9. [References](#9-references)

---

## 1. Purpose

The simple core of Phase 0 needs 3 to 5 cycles per instruction ([core-simple.md](core-simple.md) §5.3). The pipeline core runs the same programs with a CPI close to 1. It is the base for everything that follows in this project: multiply and compressed instructions, exceptions, branch prediction and caches are all added to this pipeline.

It is also the project's first design with hazards. For that reason the pipeline exists in two profiles, so that the effect of forwarding can be seen by running the same program on both.

## 2. Concept

[pipelining.md](background/pipelining.md) explains the idea: stages, hazards, stalls, bubbles, flushes and forwarding. This section adds the two problems that arise when the idea meets this project's memory interface and its rule for instructions that cannot be executed.

**Memory answers late.** OBI returns data at the earliest one cycle after a request is granted, and possibly much later ([obi.md](background/obi.md) §4). The textbook pipeline assumes a memory that delivers in the same cycle it is addressed. There are three ways to adapt:

| Approach | CPI without hazards, fastest memory | Cost |
|---|---|---|
| Send a fetch request only after the previous response has arrived | 2 | None, but the pipeline is half empty |
| Spread each access over two stages: request in one, response in the next | 1 | A small buffer for instructions that arrive while ID is held |
| Fetch far ahead into a deep queue, independently of the pipeline | 1; loses fewer cycles than the others when memory is slow | A prefetch unit of its own |

This core uses the second approach. It keeps the bubble counts of the standard five-stage pipeline: two for a taken branch and, with forwarding, one for a load followed by its use.

**Stopping precisely.** When an instruction cannot be executed, the core must stop so that every older instruction has completed and no younger one has had any effect. This property is called a *precise* halt. In the simple core it comes for free. In a pipeline, up to four younger instructions are already in progress when the problem is found, and older ones may not have finished. In Phase 2 such an instruction raises an exception, and the core traps to a handler instead of halting ([rv32i-isa.md](background/rv32i-isa.md) §2.4). That needs the same property: the handler must see exactly which instruction failed, and be able to resume from there.

## 3. Interface

**Parameters**

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `BOOT_ADDR` | `logic [31:0]` | `sparecore_pkg::BOOT_ADDR` = `0x8000_0000` | Address of the first instruction fetched after reset |
| `CFG` | `sparecore_cfg_pkg::cfg_t` | `CFG_FWD` | Build-time configuration (section 6) |

**Ports.** The ports are those of the simple core, unchanged:

| Port | Direction or modport | Type | Description |
|---|---|---|---|
| `clk_i` | input | `logic` | Clock; all state changes on the rising edge |
| `rst_ni` | input | `logic` | Reset, active low, asynchronous assertion |
| `instr_obi` | `obi_if.manager` | `obi_if` interface (signals as in [obi.md](background/obi.md) §3) | Instruction fetch port |
| `data_obi` | `obi_if.manager` | `obi_if` interface | Load and store port |
| `rvfi_o` | output | `sparecore_pkg::rvfi_t` (packed structure) | Retire report, one record per retired instruction |

**Instruction port rules.** Reads only, as in the simple core: `we` is 0, `be` is `1111`, `wdata` is 0, and `addr` is a multiple of 4. Unlike the simple core, this core can have up to two requests outstanding, and it also fetches instructions that it later throws away.

**Data port rules.** Address, byte enables and byte lanes are those of [core-simple.md](core-simple.md) §3. At most one data access is outstanding. Only instructions that are certain to execute access this port.

Every request stays stable until it is granted (OBI rule 1).

**Retire output.** The fields and their meaning are those of [core-simple.md](core-simple.md) §3. Two of them deserve a note in a pipeline. `pc_wdata` is the address of the next instruction that really executes: the target after a taken branch, not the address that was fetched next. `rs1_rdata` and `rs2_rdata` are the values the instruction computed with, whether they came from the register file or were forwarded. A program therefore gives the same retire trace on every profile.

## 4. Architecture

![Datapath of the pipeline core](figures/core-pipeline-datapath.svg)

Each column is one stage. The columns are those of the simple core's datapath ([core-simple.md](core-simple.md) §4), but here each holds a different instruction. The narrow bars are the pipeline registers: a wire that passes through a bar is registered there, and a wire above or below the bars is not. Dashed wires exist only in the `fwd` profile; without them, the forwarding selectors pass on the values read in ID.

The two memory ports work alike. The request goes out in one stage, and the response arrives in the column of the next: the instruction leaves `instr_obi` in IF and arrives in ID, and load data leaves `data_obi` in MEM and arrives in WB. Neither wire passes through a pipeline register, because the memory itself takes the cycle between the two stages. The fetch unit is one block drawn in two parts: the part that sends requests is in IF, and its buffer, which an instruction passes straight through when the buffer is empty and ID is free, is in ID.

The wires that run from right to left connect a younger instruction with an older one. WB sends the number and the new value of `rd` to the write port of the register file and to the pass-through beside it; the value also goes to the forwarding selectors. The register file therefore serves two stages at once: ID reads `rs1` and `rs2` through its two read ports, while WB writes the `rd` of an older instruction through its write port. The branch outcome and the target redirect the fetch unit. The fault check halts it; it is drawn in EX, but a data error reaches it from WB.

The horizontal line at the bottom is the edge of the core. Below it are the signals of the two OBI ports ([obi.md](background/obi.md) §3), one wire per direction: the core drives the request and, for a store, the data; memory answers with the grant, and at least one cycle later with the response. The instruction port only reads, so its `we`, `be` and `wdata` are constant and not drawn. The two ports are independent, so a fetch and a data access can take place in the same cycle. How the memory behind them is built makes no difference to the core.

The retire report `rvfi_o` also leaves the core here. It is driven from WB, because that is where an instruction retires. Its record holds more than the `rd` value: the instruction, its address, its operands and its memory access travel with the instruction through the pipeline registers, so that WB can report them together (section 3). A halt is reported from WB in the same way.

The figure leaves out the register numbers that the later stages send to the hazard unit, the immediate and PC choice at the ALU inputs, the PC + 4 that jumps write to `rd`, the decoder's control lines, the wires that flush and hold stages, and the marks that faults put on an instruction.

The decoder, register file and load/store alignment are the blocks of the simple core, unchanged. So is everything EX computes once it has its operands (the ALU result, the branch decision, the target and the alignment checks), which both cores take from one module, `sparecore_execute`, and the retire report, `sparecore_retire_report`. Two units are new and have their own documents: the fetch unit ([fetch.md](blocks/fetch.md)) and the hazard unit ([hazard.md](blocks/hazard.md)).

Design choices:

- **Each memory access spans two stages.** The fetch request goes out in IF and the instruction arrives in ID; the data request goes out in MEM and the response arrives in WB. An instruction is in IF from the cycle of its request until the cycle before it reaches ID, and in WB until its data response has arrived.
- **The fetch buffer takes the place of a register between IF and ID.** The instruction word arrives from memory in the ID cycle and goes straight to the decoder, so there is nothing to store between the two stages. Only when ID is held does the word need a place. The fetch unit's buffer then keeps it and presents it again in every cycle until ID takes it.
- **The register file passes a value from WB to ID in the same cycle.** An instruction in ID that reads the register being written by WB gets the new value. Textbooks describe this as "write in the first half of the cycle, read in the second half"; here it is a comparison and a multiplexer next to the register file. Both profiles have it, and it is not counted as forwarding.
- **Branches and jumps are resolved in EX, with predict-not-taken.** The fetch unit continues with the next address in memory until EX tells it otherwise. [pipelining.md](background/pipelining.md) §6.2 compares this with resolving branches in ID.
- **One data access at a time.** MEM sends its request only when no older access is still waiting for its response, or when that response arrives without an error in the same cycle. With the fastest memory, loads and stores still follow each other in every cycle. The rule exists for the precise halt: when a request goes out, every older access is known to have succeeded.
- **Faults travel with their instruction.** A *fault* is any of the conditions listed in section 5.3, such as an illegal instruction. The stage that finds one marks the instruction instead of stopping the core. The mark takes effect at two points. When the marked instruction leaves EX, every older branch has been resolved, so it is certain to be on the right path; from then on nothing younger may follow it. When it reaches WB, every older instruction has retired, and the core reports the halt and stops. A marked instruction on the wrong path is flushed before it gets to either point.

## 5. Behaviour and timing

### 5.1 The stages

| Stage | Every instruction | Loads and stores | Branches and jumps | Leaves when |
|---|---|---|---|---|
| IF | The fetch unit requests the instruction word | | | The word arrives in the next cycle or is already buffered, and ID is free to take it |
| ID | Decode; read `rs1` and `rs2`; check for an illegal instruction | | | No data hazard holds it and EX is free |
| EX | The ALU computes on the operands | The ALU computes the address; check its alignment | The ALU computes the target and the comparator evaluates the condition; check the alignment of the target; if taken, redirect the fetch unit and flush ID | MEM is free |
| MEM | Pass the result on | Place store data in its byte lanes; send the data request | | The request is granted; at once if there is none |
| WB | Write `rd`; report on `rvfi_o`; retire | Wait for the response; extract and extend load data | `jal` and `jalr` write PC + 4 to `rd` | The response has arrived; at once if none is expected |

An instruction that is held in ID reads its registers again in every cycle. It enters EX with the values of its last cycle in ID.

### 5.2 Hold, stall and flush

Three things can disturb the regular advance of one stage per cycle:

| Event | Cause | Stages that keep their instruction | What happens ahead |
|---|---|---|---|
| WB wait | The data response has not arrived | WB, MEM, EX, ID | Nothing: WB is the last stage |
| MEM wait | The data request is not granted | MEM, EX, ID | The instruction in WB retires; a bubble follows it |
| ID stall | Data hazard ([hazard.md](blocks/hazard.md)) | ID | EX, MEM and WB advance; a bubble enters EX |

In all three cases the fetch unit goes on fetching until it has no room for another response ([fetch.md](blocks/fetch.md) §5.1). With the fastest memory, WB wait and MEM wait never occur.

These rules settle what happens when events coincide:

1. A WB wait or a MEM wait holds every stage behind it, bubbles included. A bubble between two held instructions stays where it is; the pipeline does not close up.
2. EX acts on the rest of the core (redirect, halt) only in the cycle in which its instruction leaves EX. A branch that is held in EX for several cycles redirects once, in the last of them, when its operands are certain to be valid. The same holds for a fault found in EX: the program `fault_held` (section 5.6) computes a misaligned address from an operand that has not arrived yet, and the core must not halt on it.
3. A redirect wins over an ID stall. The instruction in ID is on the wrong path, so what it was waiting for no longer matters.
4. In the `fwd` profile, an instruction held in EX can outlast the one it takes an operand from: the producer retires from WB while the consumer is still waiting for MEM. EX keeps the value for as long as it is held. The value from WB is valid only in the cycle in which the producer retires: a load in WB may still be waiting for its response, and until it arrives there is nothing to keep.

Rule 4 is the least obvious. Example, with the grant of the [`sw`](background/rv32i-isa.md#s-type-instructions) delayed by one cycle:

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| `add x5, x1, x2` | IF | ID | EX | MEM | WB | | | |
| `sw x8, 0(x9)` | | IF | ID | EX | MEM | MEM | WB | |
| `sub x6, x5, x3` | | | IF | ID | EX | EX | MEM | WB |

In cycle 4 the [`sub`](background/rv32i-isa.md#r-type-instructions) gets `x5` from WB. In cycle 5 it is still in EX, but the [`add`](background/rv32i-isa.md#r-type-instructions) has retired and WB holds a bubble. Nothing in the pipeline offers `x5` any more, and the value read in ID was the old one. With `MEM_LAT=random`, the program `fwd_held` (section 5.6) creates this case repeatedly; with the fastest memory it never occurs.

### 5.3 From fault to halt

The core stops on the same conditions as the simple core ([core-simple.md](core-simple.md) §5.1):

| Condition | Found in |
|---|---|
| Fetch response with `err` | ID |
| Illegal or unsupported instruction | ID |
| Misaligned load or store address | EX |
| Taken branch or jump to a target that is not a multiple of 4 | EX |
| Data response with `err` | WB |

A fault found in ID or EX is handled in three steps:

1. The instruction is marked. A marked instruction writes no register, sends no data request and does not redirect the fetch unit.
2. When it leaves EX, the fetch unit is told to stop fetching, and the instruction in ID is flushed. From now on nothing younger is in the pipeline, while the older instructions in MEM and WB complete normally.
3. When it reaches WB, the core reports the halt record on `rvfi_o`, with the same fields as the simple core, and stops.

A store directly behind an illegal instruction gets no farther than ID, two stages before it could send its request:

| Instruction | 0 | 1 | 2 | 3 | 4 |
|---|---|---|---|---|---|
| `.word 0` (illegal) | IF | ID | EX | MEM | WB: halt record |
| `sw` (flushed) | | IF | ID | | |

An error in a data response is found only in WB, when younger instructions may already be in ID, EX and MEM. Here the halt record is reported at once, in the cycle of the response, and the younger instructions are discarded. If the one in EX is a taken branch, it would redirect the fetch unit in the same cycle; the halt wins ([fetch.md](blocks/fetch.md) §3). The one in MEM could be a store. The rule of one data access at a time has kept back its request:

| Instruction | 0 | 1 | 2 | 3 | 4 |
|---|---|---|---|---|---|
| `lw` (error response) | IF | ID | EX | MEM | WB: halt record |
| `sw` (discarded) | | IF | ID | EX | MEM: no request sent |

Once stopped, the core retires nothing and starts no new request until reset. Two leftovers on the memory ports are harmless: a fetch request still waiting for its grant stays until it is granted, because OBI does not allow it to be withdrawn, and responses to requests already granted are ignored.

A marked instruction that is flushed by an older branch never reaches WB and has no effect. This matters in practice: the words behind the last jump of a program may be data, which decode as illegal instructions.

### 5.4 Timing example

The figure shows the `fwd` profile with the fastest memory, from the first cycle after reset. The program starts at address A:

```asm
A:      add x3, x1, x2
A+4:    lw  x4, 0(x3)
A+8:    add x5, x4, x3
A+12:   beq x5, x6, T     # taken
```

![add, lw, dependent add and taken beq in the fwd profile](figures/core-pipeline-fwd.svg)

- **Cycle 0**: the first fetch request goes out. An instruction is in IF in the cycle of its request and in ID in the cycle of its response, unless ID is held: the [`beq`](background/rv32i-isa.md#b-type-instructions) arrives in cycle 4 and enters ID in cycle 5.
- **Cycle 3**: the [`lw`](background/rv32i-isa.md#i-type-instructions) needs `x3` in EX. The first `add` is in MEM, and its result is forwarded.
- **Cycle 3**: the second `add` is in ID and needs `x4` from the `lw` in EX. This is a load-use hazard: it stays in ID for another cycle, and EX holds a bubble in cycle 4.
- **Cycle 4**: the `lw` sends its data request. The fetch unit sends none, because its buffer has no room left: it holds the waiting `add`, and the `beq` is arriving.
- **Cycle 5**: the load data arrives in WB and is forwarded to the second `add` in EX.
- **Cycle 6**: the `beq` is in EX and gets `x5` from MEM. It is taken. The instruction from A+16 in ID is flushed; the one from A+20, requested in this cycle, is discarded when it arrives in cycle 7.
- **Cycle 7**: the request for the target T goes out. The two flushed slots become the bubbles in EX in cycles 7 and 8.
- **Cycles 4, 5, 7, 8 and 11**: the instructions retire. The gap in cycle 6 is the load-use bubble; the gap in cycles 9 and 10 is the taken branch.

The same run as a pipeline table:

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `add x3, x1, x2` | IF | ID | EX | MEM | WB | | | | | | | |
| `lw x4, 0(x3)` | | IF | ID | EX | MEM | WB | | | | | | |
| `add x5, x4, x3` | | | IF | ID | ID | EX | MEM | WB | | | | |
| `beq x5, x6, T` | | | | IF | IF | ID | EX | MEM | WB | | | |
| A+16 (flushed) | | | | | | IF | ID | | | | | |
| A+20 (flushed) | | | | | | | IF | | | | | |
| T | | | | | | | | IF | ID | EX | MEM | WB |

### 5.5 Cycles per instruction

Cycles each instruction adds to the run time with the fastest memory, if none of its source registers causes a data hazard:

| Instruction class | `simple` | `stall` | `fwd` |
|---|---|---|---|
| Arithmetic and logic, `lui`, `auipc`, `fence` | 3 | 1 | 1 |
| Load, store | 5 | 1 | 1 |
| Branch, not taken | 3 | 1 | 1 |
| Branch, taken | 3 | 3 | 3 |
| `jal`, `jalr` | 3 | 3 | 3 |

A taken branch takes as long as in the simple core: the pipeline gains nothing where it has to start over.

Extra bubbles when an instruction uses the result of an earlier one:

| Producer | Distance to the consumer | `stall` | `fwd` |
|---|---|---|---|
| Arithmetic and logic, `lui`, `auipc` | 1 | 2 | 0 |
| | 2 | 1 | 0 |
| | 3 or more | 0 | 0 |
| Load | 1 | 2 | 1 |
| | 2 | 1 | 0 |
| | 3 or more | 0 | 0 |
| `jal`, `jalr` (the link register) | Any | 0 | 0 |

The kind of consumer makes no difference. A store needs its data register in EX like any other operand, and a branch needs both of its operands there. A jump never causes a data hazard, because the two bubbles behind it already separate it from its consumer.

Bubbles do not add up when several dependencies overlap. If both sources of an instruction cause a stall, it waits for the later one only. A bubble inserted for one instruction also moves every later consumer away from the producers ahead of the bubble. In the sequence `add x5`, `add x6` using `x5`, `add x7` using `x5`, the `stall` profile inserts 2 bubbles in front of the second instruction; by then `x5` is written, and the third instruction does not wait at all.

Slower memory adds cycles on top of these numbers: each cycle of WB wait or MEM wait adds one cycle, and so does each cycle in which EX could take an instruction but ID is empty, because none has arrived yet.

### 5.6 Hazard programs: expected cycles

The programs in `sw/hazard/` contain one hazard each. Their cycle counts at `MEM_LAT=fixed` follow from the tables above and are checked against the core. The check catches a pipeline that computes the right results but waits more often than it should.

**The rule.** Cycles are numbered from 0, the first cycle after reset, in which the first fetch request goes out. The first instruction is in WB in cycle 4. After that, every cycle retires one instruction unless a bubble reaches WB. The N-th and last instruction therefore retires in cycle 4 + (N − 1) + bubbles, and the run, counted from cycle 0 up to and including that cycle, takes

cycles = N + 4 + bubbles

The last instruction counted is the store to `tohost`, which ends the run when it retires ([test-flow.md](background/test-flow.md) §5). The jump behind it, on which the program would wait, is not counted.

**One program in full.** `load_store` copies a word and reads it back. The assembler expands `la` and the store of `RVTEST_PASS` into two instructions each, and the second one uses the result of the first. These pairs are data hazards at distance 1, in addition to the one under test. The listing uses the ABI names of the registers ([rv32i-isa.md](background/rv32i-isa.md) §3.1): `gp` is `x3`, `t2` is `x7`, `a0` is `x10`. The program retires N = 14 instructions.

In the `stall` profile, 6 bubbles (2 for `la`, 2 for the `sw` behind the `lw`, 2 for the store to `tohost`) give 14 + 4 + 6 = 24 cycles:

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 15 | 16 | 17 | 18 | 19 | 20 | 21 | 22 | 23 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `auipc a0, …` (`la`) | IF | ID | EX | MEM | WB | | | | | | | | | | | | | | | | | | | |
| `addi a0, a0, …` (`la`) | | IF | ID | ID | ID | EX | MEM | WB | | | | | | | | | | | | | | | | |
| `li t3, 100` | | | IF | IF | IF | ID | EX | MEM | WB | | | | | | | | | | | | | | | |
| `li gp, 2` | | | | | | IF | ID | EX | MEM | WB | | | | | | | | | | | | | | |
| `lw t2, 0(a0)` | | | | | | | IF | ID | EX | MEM | WB | | | | | | | | | | | | | |
| `sw t2, 4(a0)` | | | | | | | | IF | ID | ID | ID | EX | MEM | WB | | | | | | | | | | |
| `lw t4, 4(a0)` | | | | | | | | | IF | IF | IF | ID | EX | MEM | WB | | | | | | | | | |
| `nop` | | | | | | | | | | | | IF | ID | EX | MEM | WB | | | | | | | | |
| `nop` | | | | | | | | | | | | | IF | ID | EX | MEM | WB | | | | | | | |
| `bne t4, t3, fail` | | | | | | | | | | | | | | IF | ID | EX | MEM | WB | | | | | | |
| `fence` | | | | | | | | | | | | | | | IF | ID | EX | MEM | WB | | | | | |
| `li gp, 1` | | | | | | | | | | | | | | | | IF | ID | EX | MEM | WB | | | | |
| `auipc t5, …` | | | | | | | | | | | | | | | | | IF | ID | EX | MEM | WB | | | |
| `sw gp, …(t5)` (`tohost`) | | | | | | | | | | | | | | | | | | IF | ID | ID | ID | EX | MEM | WB |

In the `fwd` profile the two [`auipc`](background/rv32i-isa.md#u-type-instructions) results are forwarded and the `sw` behind the `lw` waits for one cycle instead of two. One bubble remains, which gives 14 + 4 + 1 = 19 cycles.

**All programs.** Data-hazard bubbles per cause: the first factor is the number of occurrences, the second the bubbles of each. The column "`la`" is the address load at the start of some programs, "Under test" the hazard the program exists for, "Report" the store to `tohost` at the end.

| Program | Hazard under test | `stall`: `la` | `stall`: under test | `stall`: report | `fwd`: under test | Taken branches and jumps, both profiles |
|---|---|---|---|---|---|---|
| `raw_dist1` | ALU result used at distance 1, twice | — | 2 × 2 | 2 | 0 | 0 |
| `raw_dist2` | ALU result used at distance 2, twice | — | 2 × 1 | 2 | 0 | 0 |
| `raw_dist3` | ALU result used at distance 3, twice | — | 0 | 2 | 0 | 0 |
| `load_use` | Loaded value used at distance 1, twice | 2 | 2 × 2 | 2 | 2 × 1 | 0 |
| `load_store` | Loaded value stored at distance 1 | 2 | 1 × 2 | 2 | 1 × 1 | 0 |
| `branch_dep` | Branch operand written at distance 1, one branch taken and one not | — | 2 × 2 | 2 | 0 | 1 |
| `jalr_dep` | `jalr` base register written at distance 1 | 2 | 1 × 2 | 2 | 0 | 1 |
| `branch_shadow_store` | Stores behind a taken branch and behind a jump | 2 | 0 | 2 | 0 | 2 |
| `fwd_held` | Result used at distance 2, with a store in between, four times | 2 | 4 × 1 | 2 | 0 | 0 |
| `fault_held` | Loaded value used as an address at distance 1, four times | 2 | 4 × 2 | 2 | 4 × 1 | 0 |

In the `fwd` profile, `la` and the report cause no bubbles. Each taken branch or jump costs 2 control-hazard bubbles in both profiles. With these numbers the rule gives:

| Program | Retired instructions N | `stall`: data-hazard bubbles | `stall`: control bubbles | `stall`: cycles | `fwd`: data-hazard bubbles | `fwd`: control bubbles | `fwd`: cycles |
|---|---|---|---|---|---|---|---|
| `raw_dist1` | 20 | 6 | 0 | **30** | 0 | 0 | **24** |
| `raw_dist2` | 22 | 4 | 0 | **30** | 0 | 0 | **26** |
| `raw_dist3` | 24 | 2 | 0 | **30** | 0 | 0 | **28** |
| `load_use` | 21 | 8 | 0 | **33** | 2 | 0 | **27** |
| `load_store` | 14 | 6 | 0 | **24** | 1 | 0 | **19** |
| `branch_dep` | 14 | 6 | 2 | **26** | 0 | 2 | **20** |
| `jalr_dep` | 14 | 6 | 2 | **26** | 0 | 2 | **20** |
| `branch_shadow_store` | 16 | 4 | 4 | **28** | 0 | 4 | **24** |
| `fwd_held` | 47 | 8 | 0 | **59** | 0 | 0 | **51** |
| `fault_held` | 34 | 12 | 0 | **50** | 4 | 0 | **42** |

The three `raw_dist` programs take the same 30 cycles in the `stall` profile. They differ only in the `nop` instructions between producer and consumer, and each `nop` fills a slot that would otherwise be a bubble.

Three more programs, `halt_shadow_store`, `err_shadow_store` and `err_shadow_fault`, end in a halt (section 5.3) and have no expected cycle count.

## 6. Configuration

The configuration of a core is fixed when the simulator or the netlist is built. A package, `sparecore_cfg_pkg`, defines a structure `cfg_t` with one field per switchable feature, and one named constant per *profile*, a combination of settings worth building and measuring.

| Field | Values | Meaning |
|---|---|---|
| `core` | `CORE_SIMPLE`, `CORE_PIPELINE` | Which core is built |
| `forwarding` | 0, 1 | Pipeline core only. 0: data hazards are handled by stalls. 1: results are forwarded from MEM and WB to EX. |

| Profile | Constant | `core` | `forwarding` |
|---|---|---|---|
| `simple` | `CFG_SIMPLE` | `CORE_SIMPLE` | 0 (not used) |
| `stall` | `CFG_STALL` | `CORE_PIPELINE` | 0 |
| `fwd` | `CFG_FWD` | `CORE_PIPELINE` | 1 |

The make targets that build or run a core take the profile name as `CFG=<profile>`; the default is `fwd`. Each profile is built in its own directory, `build/sim/<profile>/`, so switching between profiles does not rebuild the simulator. The test programs and their logs are shared by all profiles, in `build/sw/`, so make commands of different profiles must not run at the same time. An unknown name is an error that lists the valid ones.

The ports of the core are the same in every profile. Later phases add fields for their features, such as a branch predictor and caches.

## 7. Performance

**What the pipeline buys.** Cycles for two pieces of code on each profile, at `MEM_LAT=fixed` (grant in the request cycle, response in the next cycle):

| Code | Instructions | `simple` | `stall` | `fwd` |
|---|---|---|---|---|
| `load_store`, whole program (section 5.6) | 14 | 50 cycles, CPI 3.57 | 24 cycles, CPI 1.71 | 19 cycles, CPI 1.36 |
| One iteration of the array-sum loop of [pipelining.md](background/pipelining.md) §4.5 | 5 | 17 cycles, CPI 3.4 | 11 cycles, CPI 2.2 | 8 cycles, CPI 1.6 |

The 50 cycles of `load_store` on the simple core are measured in simulation; the other numbers are derived by hand from section 5.5 and from [core-simple.md](core-simple.md) §5.3. These are short sequences chosen for their hazards, so they say nothing about typical programs. Phase 1 later adds benchmark kernels for that purpose.

**What forwarding costs.** In the `fwd` profile each of the two register operands in EX gets a 32-bit multiplexer with three inputs: the value read in ID, the result in MEM and the result in WB. The select signals come from comparing register numbers ([hazard.md](blocks/hazard.md) §7). The multiplexers are in series with the ALU and the branch comparator, whose outputs reach the fetch unit in the same cycle. The longest path of the core probably starts at the data port: load data arrives in WB, is extracted and extended, passes the multiplexer and goes through the ALU. The `stall` profile has none of this. A measured cost, in cells and logic depth, arrives with the synthesis check later in Phase 1; until then the gain above has no number to weigh it against.

**What shows it.** The core has no performance counters yet; counters for cycles, retired instructions and the causes of lost cycles arrive later in Phase 1. Until then the cycle count of a run is the measure, and section 5.6 gives the values to expect.

## 8. Limitations

- **No traps and no CSRs.** Where RISC-V requires an exception, the core halts (section 5.3), and it takes no interrupts ([rv32i-isa.md](background/rv32i-isa.md) §2.4). Phase 2.
- **Predict-not-taken only.** Every taken branch and every jump costs 2 bubbles, also at the end of a loop, where the outcome is easy to guess. Phase 3.
- **One outstanding data access.** With memory that answers later than in the next cycle, consecutive loads and stores wait for each other.
- **A load followed by a store of the loaded value costs a bubble** in the `fwd` profile. The store needs its data only in MEM, so a further forwarding path from WB to MEM could avoid it. It is left out to keep one rule for all operands: they are complete in EX.
- **[`fence`](background/rv32i-isa.md#i-type-instructions) is a no-op.** This is correct for this core: it has one data port, accesses memory in program order and has no caches.
- **`fence.i` is not supported**, and a program must not modify its own code. Instructions may have been fetched before an older store changes them.

## 9. References

- This project: [pipelining.md](background/pipelining.md) (the concepts), [fetch.md](blocks/fetch.md) and [hazard.md](blocks/hazard.md) (the two units), [core-simple.md](core-simple.md) (retire record, halt conditions, shared blocks), [obi.md](background/obi.md) (memory ports), [test-flow.md](background/test-flow.md) (how programs run).
- RISC-V International, *The RISC-V Instruction Set Manual, Volume I: Unprivileged ISA*.
- D. Patterson and J. Hennessy, *Computer Organization and Design, RISC-V Edition*, chapter 4 (pipelined datapath, hazards, forwarding, exceptions in a pipeline).
- S. Harris and D. Harris, *Digital Design and Computer Architecture, RISC-V Edition*, chapter 7 (pipelined processor).
- riscv-formal: RVFI (RISC-V Formal Interface) specification.
