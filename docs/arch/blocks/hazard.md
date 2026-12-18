# Hazard unit — stall and forwarding decisions

The hazard unit is the block of the pipeline core that detects data hazards. In every cycle it compares the registers that the instructions in ID and EX read with the registers that older instructions are about to write. From this it decides two things: whether the instruction in ID has to wait, and from which stage each operand in EX is taken. It is purely combinational and handles register numbers only; the register values never pass through it.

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

An instruction reads its registers in ID, but older instructions write theirs only in WB. Up to three older instructions can be in between, in EX, MEM and WB, each with a result that the register file does not hold yet. The hazard unit finds out whether one of them matters for the instruction at hand.

Keeping this decision in one small block without state makes it easy to check: its behaviour fits in the tables of section 5, and a testbench can compare it with them line by line.

Control hazards are not handled here. A taken branch redirects the fetch unit and flushes ID directly ([core-pipeline.md](../core-pipeline.md) §5.2).

## 2. Concept

[pipelining.md](../background/pipelining.md) §4.2 and §4.3 introduce data hazards, stalling and forwarding with examples. Two questions follow from them.

**Is there a conflict?** An instruction in a later stage conflicts with a source register if all of these hold:

- the stage holds an instruction, not a bubble;
- that instruction writes a register;
- the register it writes is not `x0`;
- its number equals that of the source register.

This document calls such a case a *match*. A source register that an instruction does not use is reported as number 0, so it can never match.

**What to do about it?** The two profiles of the core answer differently:

| | Stalls only (`stall`) | Forwarding (`fwd`) |
|---|---|---|
| Idea | Wait until the value can be read from the register file | Take the value from the stage that has it; wait only if no stage has it yet |
| Where the decision falls | In ID, before the instruction enters EX | Stall in ID; choice of the operand source one cycle later, in EX |
| Reason to wait | The producer is in EX or MEM | The producer is in EX and its result will be known only in WB |

A result that is known only in WB is called *late*. In this core only loads are late. All other results exist at the end of EX.

The stage WB is never a reason to wait, in either profile. The register read in ID gets the value being written in the same cycle ([core-pipeline.md](../core-pipeline.md) §4).

## 3. Interface

**Parameter**

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `FORWARDING` | `bit` | 1 | 0: stalls only. 1: forwarding, with a stall for late results. |

**Ports.** There is no clock and no reset: the outputs depend only on the inputs of the same cycle. In the port names, `rs1` and `rs2` are the source registers of an instruction and `rd` is its destination register. These ports carry register numbers, not values. Only ID reads the register file; the source registers of the instruction in EX are needed to decide whether the values it read there are out of date.

| Port | Direction | Width | Description |
|---|---|---|---|
| **Instruction in ID** | | | |
| `id_valid_i` | input | 1 | ID holds an instruction |
| `id_rs1_i`, `id_rs2_i` | input | 5 each | Its source registers, read from the register file in this cycle; 0 if not used |
| **Instruction in EX** | | | |
| `ex_valid_i` | input | 1 | EX holds an instruction |
| `ex_rd_we_i` | input | 1 | It writes a register |
| `ex_rd_i` | input | 5 | Its destination register, which it will write in WB |
| `ex_late_i` | input | 1 | Its result is known only in WB (a load) |
| `ex_rs1_i`, `ex_rs2_i` | input | 5 each | Its source registers, already read while it was in ID; 0 if not used |
| **Instruction in MEM** | | | |
| `mem_valid_i`, `mem_rd_we_i` | input | 1 each | As for EX |
| `mem_rd_i` | input | 5 | Its destination register |
| **Instruction in WB** | | | |
| `wb_valid_i`, `wb_rd_we_i` | input | 1 each | As for EX |
| `wb_rd_i` | input | 5 | Its destination register |
| **Decisions** | | | |
| `stall_id_o` | output | 1 | Keep the instruction in ID. If EX can take an instruction at the end of this cycle, it gets a bubble instead. |
| `fwd_rs1_o`, `fwd_rs2_o` | output | `sparecore_pipe_pkg::fwd_sel_e` | Where the instruction in EX takes its `rs1` value and its `rs2` value from |

The values of `fwd_sel_e`:

| Value | The operand in EX is |
|---|---|
| `FWD_NONE` | The value read from the register file in ID |
| `FWD_MEM` | The result of the instruction in MEM |
| `FWD_WB` | The value that the instruction in WB writes to its register |

## 4. Architecture

```mermaid
flowchart LR
    IDR["Registers read in ID<br/>rs1, rs2"] --> C1["Compare with rd<br/>in EX and MEM"]
    EXR["Registers read in EX<br/>rs1, rs2"] --> C2["Compare with rd<br/>in MEM and WB"]
    C1 --> ST["Stall decision"]
    LATE["Result in EX is late"] --> ST
    ST --> SO(["stall_id_o"])
    C2 --> FS["Priority: MEM before WB"]
    FS --> FO(["fwd_rs1_o, fwd_rs2_o"])
```

The two halves are independent. The upper half looks at the instruction in ID and decides whether it may enter EX at the end of the cycle. The lower half looks at the instruction in EX and selects its operands for the current cycle.

Design choices:

- **All operands are treated alike.** The selected values feed the ALU, the branch comparator and the store data. The unit does not need to know what kind of instruction the consumer is.
- **MEM wins over WB.** If both write the register that EX reads, the instruction in MEM is the younger one, and in program order its value is the one to use.
- **The unit trusts the stall.** It does not check whether an instruction in MEM is a load before it selects `FWD_MEM`. This combination cannot occur: the stall keeps a consumer out of EX until the load has reached WB.

## 5. Behaviour and timing

### 5.1 Stall decision

The table applies to each of the two source registers of the instruction in ID. `stall_id_o` is high if at least one of them requires it. A dash means that the column does not matter.

| Row | `FORWARDING` | Match in EX | `ex_late_i` | Match in MEM | Match in WB | Stall | Reason |
|---|---|---|---|---|---|---|---|
| S1 | 0 | Yes | — | — | — | Yes | The producer writes the register in two cycles at the earliest |
| S2 | 0 | No | — | Yes | — | Yes | The producer writes the register in the next cycle at the earliest |
| S3 | 0 | No | — | No | Yes | No | The value is being written and is passed to the register read |
| S4 | 0 | No | — | No | No | No | The register file holds the value |
| S5 | 1 | Yes | Yes | — | — | Yes | The value is known only in WB; if the instruction entered EX now, the producer would only be in MEM |
| S6 | 1 | Yes | No | — | — | No | When the instruction enters EX, the producer enters MEM, and the value is forwarded from there |
| S7 | 1 | No | — | Yes | — | No | When the instruction enters EX, the producer enters WB, and the value is forwarded from there |
| S8 | 1 | No | — | No | Yes | No | As S3 |
| S9 | 1 | No | — | No | No | No | As S4 |

If ID holds no instruction, there is no stall.

The decision is made anew in every cycle. An instruction that stays in ID, for whatever reason, also reads its registers again, so it does not miss a value written in the meantime.

### 5.2 Forwarding decision

The table applies separately to `rs1` of the instruction in EX, which gives `fwd_rs1_o`, and to `rs2`, which gives `fwd_rs2_o`.

| Row | `FORWARDING` | Match in MEM | Match in WB | Operand source |
|---|---|---|---|---|
| F1 | 0 | — | — | `FWD_NONE` |
| F2 | 1 | Yes | — | `FWD_MEM` |
| F3 | 1 | No | Yes | `FWD_WB` |
| F4 | 1 | No | No | `FWD_NONE` |

If EX holds a bubble, there is no operand to select and the outputs do not matter.

### 5.3 Examples

**Stalls only.** The [`sub`](../background/rv32i-isa.md#r-type-instructions) uses the result of the [`add`](../background/rv32i-isa.md#r-type-instructions) directly ahead:

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| `add x5, x1, x2` | IF | ID | EX | MEM | WB | | | |
| `sub x6, x5, x3` | | IF | ID | ID | ID | EX | MEM | WB |
| Row, for `x5` | | | S1: stall | S2: stall | S3 | | | |

**Forwarding after a load.** Both decisions take part: a stall in ID, then a selection in EX.

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|---|
| `lw x5, 0(x1)` | IF | ID | EX | MEM | WB | | |
| `add x6, x5, x2` | | IF | ID | ID | EX | MEM | WB |
| Row, for `x5` | | | S5: stall | S7 | F3: `FWD_WB` | | |

**Two producers of the same register.** The [`or`](../background/rv32i-isa.md#r-type-instructions) must get the value of the `sub`, not that of the `add`:

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|---|
| `add x5, x1, x2` | IF | ID | EX | MEM | WB | | |
| `sub x5, x5, x3` | | IF | ID | EX | MEM | WB | |
| `or x7, x5, x4` | | | IF | ID | EX | MEM | WB |

In cycle 4, with forwarding, both MEM and WB match `x5` of the `or`. Row F2 selects MEM, which holds the `sub`.

### 5.4 When the pipeline is held

The unit has no memory, so it describes only the current cycle. If slow memory holds the pipeline, the instructions in ID, EX and MEM stay where they are and the decisions stay the same, except in one case: while MEM waits for a grant, the instruction in WB retires, and a source selected as `FWD_WB` turns into `FWD_NONE` in the next cycle. The pipeline core has to keep the forwarded value itself. It takes it in the cycle in which the producer retires, because `FWD_WB` can be selected earlier, while a load in WB is still waiting for its response ([core-pipeline.md](../core-pipeline.md) §5.2, rule 4).

While the pipeline is held, the instruction in ID cannot advance whatever `stall_id_o` says. A redirect from EX also takes precedence over it.

## 6. Configuration

`FORWARDING` selects between the two sets of rules. The pipeline core sets it from the `forwarding` field of its configuration: 0 in the `stall` profile, 1 in the `fwd` profile ([core-pipeline.md](../core-pipeline.md) §6).

## 7. Performance

The bubbles that follow from these decisions are listed in [core-pipeline.md](../core-pipeline.md) §5.5.

The unit itself is small: 5-bit comparators and a few gates. With `FORWARDING` = 0 it needs four comparators (two source registers against two stages). With `FORWARDING` = 1 it needs six: two for the stall and four for the operand sources. The real cost of forwarding is outside this unit, in the 32-bit operand multiplexers that its outputs control ([core-pipeline.md](../core-pipeline.md) §7).

A stall that is longer than necessary does not produce wrong results, so ordinary tests miss it. The expected cycle counts in [core-pipeline.md](../core-pipeline.md) §5.6 are there to catch it.

## 8. Limitations

- **One late case.** The unit knows results that exist at the end of EX and results that exist in WB. An operation that takes several cycles in EX, such as a division (Phase 2), has to hold EX by other means.
- **A store waits for its data in ID.** A load followed by a store of the loaded value stalls for one cycle, although the store needs the data only in MEM ([core-pipeline.md](../core-pipeline.md) §8).

## 9. References

- This project: [pipelining.md](../background/pipelining.md) (hazards and forwarding), [core-pipeline.md](../core-pipeline.md) (how the decisions are used).
- D. Patterson and J. Hennessy, *Computer Organization and Design, RISC-V Edition*, chapter 4 (forwarding unit and hazard detection unit).
- S. Harris and D. Harris, *Digital Design and Computer Architecture, RISC-V Edition*, chapter 7 (hazards in the pipelined processor).
