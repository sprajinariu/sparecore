# Pipelining — overlapping instructions

Pipelining is a way to organise a processor so that several instructions are in progress at once, each in a different step of its execution. A pipelined core does not finish a single instruction sooner than a multi-cycle core, but it finishes one instruction per clock cycle instead of one every few cycles. The overlap has a price: an instruction can need something that an earlier, unfinished instruction has not produced yet. Such a conflict is called a *hazard*, and most of the work in designing a pipeline goes into handling hazards correctly and cheaply.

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

The simple core of Phase 0 ([core-simple.md](../core-simple.md)) executes one instruction at a time. With the fastest memory, an [`add`](rv32i-isa.md#r-type-instructions) takes 3 cycles and a load takes 5:

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| `add x3, x1, x2` | FETCH | FETCH_WAIT | EXEC | | | | | |
| `lw x4, 0(x5)` | | | | FETCH | FETCH_WAIT | EXEC | MEM | MEM_WAIT |

Most of the hardware is idle most of the time. While the ALU works in cycle 2, the instruction port does nothing; while the instruction port works in cycle 3, the ALU does nothing. Pipelining puts every part to work in every cycle, on different instructions.

The measure of success is *CPI* (cycles per instruction): the number of clock cycles a program takes divided by the number of instructions it retires. An instruction *retires* when it completes and its effects become part of the program-visible state. The simple core has a CPI of 3 to 5. A pipeline that starts one instruction per cycle approaches a CPI of 1, with the same clock period or a shorter one.

## 2. Concept

### 2.1 Five stages

The work of an instruction is divided into five steps, and each step gets its own hardware, called a *stage*. This is the classic five-stage division, here with the memory timing of this project. OBI returns data at the earliest one cycle after the request ([obi.md](obi.md) §4), so each memory access spans two stages: the request goes out in one stage and the response arrives in the next.

| Stage | Name | What happens |
|---|---|---|
| IF | Instruction fetch | Request the instruction word at the PC |
| ID | Instruction decode | The instruction word arrives; decode it and read its source registers |
| EX | Execute | The ALU computes a result, an address or a jump target; the comparator evaluates a branch condition |
| MEM | Memory | Request the load or store |
| WB | Write-back | The load data or store acknowledgement arrives; write `rd`; the instruction retires |

Every instruction passes through all five stages in this order, including those that have nothing to do in one of them. An [`add`](rv32i-isa.md#r-type-instructions) makes no memory access and still spends a cycle in MEM. This keeps the instructions in order and ensures that no two of them need the same stage in the same cycle.

Between two stages sits a *pipeline register*: the flip-flops that hold everything the next stage needs about the instruction it is about to work on. (Between IF and ID, this project uses the buffer of the fetch unit instead; see [core-pipeline.md](../core-pipeline.md) §4.) On each clock edge, every instruction moves one stage forward. An instruction carries its own control signals along, so there is no central state machine that knows what the whole core is doing.

### 2.2 Five instructions overlapping

Five instructions that do not depend on each other flow through like this. Each row is one instruction, each column one clock cycle, and each cell names the stage the instruction is in.

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|---|
| `add x5, x1, x2` | IF | ID | EX | MEM | WB | | | | |
| `sub x6, x1, x2` | | IF | ID | EX | MEM | WB | | | |
| `or x7, x1, x2` | | | IF | ID | EX | MEM | WB | | |
| `and x8, x1, x2` | | | | IF | ID | EX | MEM | WB | |
| `xor x9, x1, x2` | | | | | IF | ID | EX | MEM | WB |

Read a row to follow one instruction: the `add` takes 5 cycles, more than the 3 it takes in the simple core. Read a column to see the hardware: in cycle 4 all five stages are busy, each with a different instruction. From cycle 4 on, one instruction retires in every cycle.

The five instructions take 9 cycles; the simple core needs 15. The first four cycles, in which nothing retires yet, are the *pipeline fill*. In general, N instructions without any conflict take N + 4 cycles, so the CPI is (N + 4) / N: 1.8 for these five instructions and 1.004 for a thousand.

### 2.3 Hazards

A *hazard* is a situation in which the next instruction cannot simply advance on the next clock edge, because an earlier instruction is still in the pipeline. There are three kinds:

| Kind | Conflict | Example |
|---|---|---|
| Structural hazard | Two instructions need the same hardware in the same cycle | A fetch and a load through a single memory port |
| Data hazard | An instruction needs a register value that an earlier instruction has not written yet | `add x5, x1, x2` followed by `sub x6, x5, x3` |
| Control hazard | The address of the next instruction is not known yet | The instructions behind a branch |

In a data hazard, the instruction that writes the register is the *producer* and the one that reads it the *consumer*. The *distance* between them is counted in instructions: the instruction directly behind the producer is at distance 1.

Four techniques deal with hazards, and the rest of this document uses their names:

- **Stall.** Hold an instruction in its stage for one or more cycles until the conflict is gone. Every instruction behind it must be held too.
- **Bubble.** The empty slot that a stall or a flush leaves in the pipeline: a stage with no instruction in it. It moves towards WB like an instruction, and in the cycle it reaches WB nothing retires. Each bubble costs one cycle.
- **Flush.** Throw away instructions that were fetched but must not execute. Their slots become bubbles.
- **Forwarding** (also called *bypassing*). Take a result directly from the stage it is in, instead of waiting until it has been written to the register file.

With bubbles, the run time of a program becomes

cycles = N + 4 + bubbles

as long as memory answers at its fastest; slower memory adds waiting cycles.

## 3. Interface

Pipelining is internal to the core, so it has no interface of its own: the two memory ports and the retire report are the same as those of the simple core ([core-simple.md](../core-simple.md) §3).

What a program sees does not change either. The ISA describes instructions as if they ran strictly one after the other, and a pipelined core must produce exactly those results. Only the number of cycles differs.

## 4. Behaviour

The tables of this section use the timing of this project's pipeline with the fastest memory: a request is granted in the cycle it is made, and the response arrives in the next cycle. A stage name repeated along a row means that the instruction is held there.

### 4.1 Structural hazards

This pipeline avoids structural hazards by having enough hardware:

- Fetch and data accesses use separate memory ports, so a fetch in IF and a load in MEM can send their requests in the same cycle.
- The register file has two read ports and one write port, used by ID and WB.
- PC + 4 and the branch condition have their own adder and comparator, so that a branch or a jump needs the ALU only once, for its target.

### 4.2 Data hazard at distance 1

The [`sub`](rv32i-isa.md#r-type-instructions) needs `x5`, which the [`add`](rv32i-isa.md#r-type-instructions) in front of it computes:

```asm
add x5, x1, x2
sub x6, x5, x3
or  x7, x1, x4
```

Without any handling, the `sub` would read `x5` in ID in cycle 2, when the `add` is still in EX. It would get the old value of `x5` and compute a wrong result.

**With stalls only.** The `sub` waits in ID until the `add` is in WB. In that cycle the register file is being written; the value is passed straight to the read port, so the `sub` can read it in the same cycle and need not wait for the next one.

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|---|
| `add x5, x1, x2` | IF | ID | EX | MEM | WB | | | | |
| `sub x6, x5, x3` | | IF | ID | ID | ID | EX | MEM | WB | |
| `or x7, x1, x4` | | | IF | IF | IF | ID | EX | MEM | WB |

The `sub` enters EX in cycle 5 instead of cycle 3: 2 bubbles. The [`or`](rv32i-isa.md#r-type-instructions) depends on nothing, but it is held as well, because instructions stay in order.

The same run seen from the hardware, one row per stage, shows the two bubbles moving through the pipeline:

| Stage | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|---|
| IF | `add` | `sub` | `or` | `or` | `or` | … | … | … | … |
| ID | | `add` | `sub` | `sub` | `sub` | `or` | … | … | … |
| EX | | | `add` | bubble | bubble | `sub` | `or` | … | … |
| MEM | | | | `add` | bubble | bubble | `sub` | `or` | … |
| WB | | | | | `add` | bubble | bubble | `sub` | `or` |

(… stands for the instructions that follow.)

The farther apart producer and consumer are, the less the consumer waits. At distance 2, the producer is already in MEM when the consumer reaches ID, which leaves 1 bubble. At distance 3, the producer is in WB and there is none.

**With forwarding.** The sum exists at the end of cycle 2, when the `add` leaves EX; only its way into the register file takes two more cycles. In cycle 3 the `add` is in MEM, holding its result, and the `sub` is in EX, where the value is needed. A multiplexer in front of the ALU takes the operand from MEM instead of using the one read in ID:

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|---|
| `add x5, x1, x2` | IF | ID | EX | MEM | WB | | |
| `sub x6, x5, x3` | | IF | ID | EX | MEM | WB | |
| `or x7, x1, x4` | | | IF | ID | EX | MEM | WB |

There is no bubble. A consumer at distance 2 is in EX when the producer is in WB, so a second path, from WB, covers that case. At distance 3 the consumer is in ID when the producer is in WB, and the register read gets the new value, as it does without forwarding.

### 4.3 Load-use hazard

A load has its result later than an ALU instruction: it sends the request in MEM, and the data arrives in WB. An instruction that uses the loaded value directly behind the load is a *load-use hazard*:

```asm
lw  x5, 0(x1)
add x6, x5, x2
or  x7, x1, x4
```

**With stalls only**, the table is the same as for the `add`, because the consumer waits for WB in any case: 2 bubbles.

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|---|
| `lw x5, 0(x1)` | IF | ID | EX | MEM | WB | | | | |
| `add x6, x5, x2` | | IF | ID | ID | ID | EX | MEM | WB | |
| `or x7, x1, x4` | | | IF | IF | IF | ID | EX | MEM | WB |

**With forwarding**, 1 bubble remains. The data arrives in cycle 4. Without a stall, the `add` would be in EX in cycle 3, one cycle too early, and no multiplexer can deliver a value that does not exist yet. The `add` is held in ID for one cycle and then takes the value from WB:

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| `lw x5, 0(x1)` | IF | ID | EX | MEM | WB | | | |
| `add x6, x5, x2` | | IF | ID | ID | EX | MEM | WB | |
| `or x7, x1, x4` | | | IF | IF | ID | EX | MEM | WB |

At distance 2 a forwarding pipeline has no bubble: the consumer reaches EX just as the data arrives in WB.

### 4.4 Control hazard: a taken branch

A branch computes its target and its condition in EX. By then, two younger instructions have been fetched. The pipeline has to fetch something in those two cycles, and the simplest choice is the instructions that follow the branch in memory. This is called *predict-not-taken*: the core continues as if no branch were ever taken.

If the branch is not taken, the guess was right and nothing is lost. If it is taken, the two younger instructions are on the *wrong path* and are flushed:

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| `beq x1, x2, target` (taken) | IF | ID | EX | MEM | WB | | | |
| `add x5, x1, x2` (flushed) | | IF | ID | | | | | |
| `sub x6, x1, x2` (flushed) | | | IF | | | | | |
| `target: and x8, x1, x2` | | | | IF | ID | EX | MEM | WB |

The branch is in EX in cycle 2 and the fetch of its target starts in cycle 3, two cycles after the `add` was fetched in its place: 2 bubbles. Forwarding does not change this number. Without forwarding, the branch may in addition have to wait for its operands, which is a data hazard like any other.

The flush is safe because a wrong-path instruction has not changed anything yet when it is thrown away. Registers are written in WB and memory requests are sent in MEM, and the wrong-path instructions get no farther than ID.

The unconditional jumps [`jal`](rv32i-isa.md#j-type-instructions) and [`jalr`](rv32i-isa.md#i-type-instructions) also compute their target in EX and cost the same 2 bubbles every time.

### 4.5 All of it together: a loop

This loop adds up the words of an array: `x10` points at the next element, `x11` counts the elements left, `x6` holds the sum.

```asm
loop:
    lw   x5, 0(x10)
    add  x6, x6, x5
    addi x10, x10, 4
    addi x11, x11, -1
    bne  x11, x0, loop
```

Cycles per iteration, with the branch taken and the fastest memory:

| | Simple core | Pipeline, stalls only | Pipeline, forwarding |
|---|---|---|---|
| Five instructions without any conflict | 4 × 3 + 1 × 5 = 17 cycles | 5 cycles | 5 cycles |
| `add` uses `x5` from the `lw` at distance 1 | — | 2 bubbles | 1 bubble |
| `bne` uses `x11` from the `addi` at distance 1 | — | 2 bubbles | 0 |
| `bne` taken | — | 2 bubbles | 2 bubbles |
| **Cycles per iteration** | **17** | **11** | **8** |
| **CPI** | **3.4** | **2.2** | **1.6** |

Software can help too. Moving [`addi x10, x10, 4`](rv32i-isa.md#i-type-instructions) between the [`lw`](rv32i-isa.md#i-type-instructions) and the `add` puts producer and consumer at distance 2 and leaves the result unchanged. With forwarding, an iteration then takes 7 cycles instead of 8. Compilers reorder instructions in this way when they know the pipeline they compile for.

## 5. Rules

1. The results of a program are those of executing its instructions one at a time, in order. A pipeline may change only the number of cycles.
2. A consumer gets the value of the youngest older instruction that writes its source register. If two instructions ahead of it write the same register, the nearer one counts.
3. Register `x0` never causes a data hazard: it always reads as zero, whatever an instruction writes to it.
4. An instruction changes registers or memory only when every older branch and jump has been resolved.
5. When a stage is held, every younger instruction behind it is held too. Older instructions ahead of it move on.
6. Every cycle in which the pipeline retires nothing has a cause: pipeline fill, a bubble from a data hazard, a bubble from a control hazard, or slow memory.

## 6. Comparison with alternatives

### 6.1 Stalls only or forwarding

| | Stalls only | Forwarding |
|---|---|---|
| Bubbles, ALU result used at distance 1 / 2 / 3 | 2 / 1 / 0 | 0 / 0 / 0 |
| Bubbles, loaded value used at distance 1 / 2 / 3 | 2 / 1 / 0 | 1 / 0 / 0 |
| Bubbles, taken branch or jump | 2 | 2 |
| Extra hardware | Register-number comparators that decide when to stall | Comparators that decide when to stall and which value to take, and a multiplexer in front of each ALU operand |
| Effect on timing | None on the ALU path | The multiplexers are in series with the ALU, usually on the critical path |

Forwarding removes every data-hazard bubble except the one after a load, and programs often use a result right after computing it. Nearly every pipelined core therefore has forwarding. This project builds both versions so that the difference can be measured.

### 6.2 Resolving branches in ID or in EX

The sooner a branch is resolved, the fewer instructions are fetched on the wrong path. A core can resolve branches in ID, with a comparator and a target adder placed there:

| | Branch resolved in EX | Branch resolved in ID |
|---|---|---|
| Bubbles, taken branch | 2 | 1 |
| Extra bubbles with forwarding, operand from the ALU instruction directly ahead | 0 | 1: the branch needs the value one stage earlier, when the producer is still in EX |
| Extra bubbles with forwarding, operand from the load directly ahead | 1 | 2 |
| Extra hardware | None: the ALU computes the target | A target adder, and forwarding paths into ID |
| Longest path through the stage | Forwarding multiplexer and comparator, or forwarding multiplexer and ALU, then next fetch address | Instruction arriving from memory, register read, forwarding multiplexer, comparator, then next fetch address |

Compare-and-branch sequences such as the [`addi`](rv32i-isa.md#i-type-instructions)/[`bne`](rv32i-isa.md#b-type-instructions) pair of section 4.5 lose in ID what they gain from the shorter flush. In this project the instruction word also arrives from memory during ID, so that stage has less time left than EX. Branches are therefore resolved in EX.

### 6.3 Predicting branches

Predict-not-taken is the simplest form of *branch prediction*: guess the next address, fetch from there, and flush if the guess was wrong. Loops are its worst case, because the branch at the end of a loop is taken in every iteration but the last. Better predictors remember what each branch did before; they arrive in Phase 3.

## 7. Use in this project

Phase 1 builds this pipeline and keeps the simple core next to it. A build-time *profile* selects the core:

| Profile | Core | Data hazards handled by |
|---|---|---|
| `simple` | Simple core of Phase 0 | Not applicable: instructions never overlap |
| `stall` | Pipeline | Stalls only |
| `fwd` | Pipeline | Forwarding, plus the one-cycle stall after a load |

The design is described in three documents, best read in this order:

- [core-pipeline.md](../core-pipeline.md): the pipeline as a whole, its stages, what happens when an instruction cannot be executed, and the cycle counts of small test programs.
- [fetch.md](../blocks/fetch.md): the unit that keeps instructions coming, one per cycle, from a memory with any latency.
- [hazard.md](../blocks/hazard.md): the unit that decides when to stall and what to forward.

The programs in `sw/hazard/` each contain one of the hazards of section 4. Their expected cycle counts are worked out in [core-pipeline.md](../core-pipeline.md) §5.6.

To see the tables of section 4 in the real core, run a program on both pipeline profiles:

```sh
make pipeview TEST=load_use CFG=stall
make pipeview TEST=load_use CFG=fwd
```

Each command runs the program and prints a table with one row per fetched instruction and one column per cycle. The table is also written to `build/pipeview/<profile>/hazard/load_use.md`, for example `build/pipeview/fwd/hazard/load_use.md`. The line above the table gives the length of the run, `Cycles 0 to 26 of a run of 27 cycles` with `fwd`; the 27 is the number n of the line `CYCLES <n>` that the run prints ([test-flow.md](test-flow.md) §3.2). A table shows at most 200 cycles. To see others, name them with `CYCLES=<from>:<to>`, both ends included, for example `make pipeview TEST=load_use CFG=fwd CYCLES=8:14`. The registers have their ABI names ([rv32i-isa.md](rv32i-isa.md) §3.1). What to look for:

- **The load-use hazard.** [`add t4, t2, t0`](rv32i-isa.md#r-type-instructions) at `80000018` uses the value that the [`lw`](rv32i-isa.md#i-type-instructions) above it loads. It is in ID for three cycles with `stall` and for two with `fwd`, as in the two tables of section 4.3. The `nop` behind it is held in IF for the same time.
- **The bubbles.** A bubble has no row of its own. Look for a column without WB: between the `lw` and the `add`, nothing retires in cycles 12 and 13 with `stall`, and in cycle 10 with `fwd`.
- **Forwarding.** In the first two rows, the [`addi`](rv32i-isa.md#i-type-instructions) uses the result of the [`auipc`](rv32i-isa.md#u-type-instructions) directly ahead. With `stall` the `addi` is in ID for three cycles (2 to 4), until the `auipc` has written its result; with `fwd` it is in ID for one cycle and goes straight on to EX while the `auipc` is in MEM, which is the cycle in which the value is forwarded.
- **The flush.** The program ends with a jump to itself, `j 80000054`. The two rows behind the jump are marked `(flushed)`: one got as far as ID, the other only to IF. They are the same in both profiles. The last row has the same address as the jump. The target of the jump is the jump itself, so the fetch unit goes back to it and fetches it again. The table has one row for each fetch, which is why the address appears twice; the second row is a new instruction that has only reached IF when the run ends.

Other programs to try are `branch_dep` for a taken branch, and any program with `MEM_LAT=random`, where slow memory holds instructions in MEM and WB ([core-pipeline.md](../core-pipeline.md) §5.2 explains why) and two instructions can wait in IF at once.

## 8. References

- D. Patterson and J. Hennessy, *Computer Organization and Design, RISC-V Edition*, chapter 4 (pipelined datapath and control, data and control hazards).
- S. Harris and D. Harris, *Digital Design and Computer Architecture, RISC-V Edition*, chapter 7 (pipelined processor).
- J. Hennessy and D. Patterson, *Computer Architecture: A Quantitative Approach*, appendix C (pipelining basics).
- This project: [core-simple.md](../core-simple.md) (the multi-cycle core), [obi.md](obi.md) (memory timing), [rv32i-isa.md](rv32i-isa.md) (the instructions).
