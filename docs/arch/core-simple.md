# Simple core — non-pipelined RV32I core

The simple core is a non-pipelined RV32I processor that executes one instruction at a time. A small state machine steps each instruction through fetch, execute and, for loads and stores, a memory access; with the fastest memory this takes 3 clock cycles for most instructions and 5 for loads and stores. The core reaches memory through two OBI ports, one for instructions and one for data, and reports every retired instruction on a trace output. It is the Phase 0 core of this project (module `sparecore_core_simple`); Phase 1 adds a 5-stage pipeline built from the same blocks and keeps this core as the baseline to compare it with.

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

Phase 0 needs a core that runs real RISC-V programs correctly, so that everything around it — memory model, program testbench, test runner, riscv-tests and CI — can be built and proven. The simple core is the smallest design that does this. Correctness and readability matter; speed does not.

Its building blocks — instruction decoder, register file, ALU, branch comparator and load/store alignment — are separate units with their own unit tests, because the Phase 1 pipeline reuses them unchanged. Only the state machine that sequences them is specific to this core.

## 2. Concept

### 2.1 The steps of an instruction

Executing an instruction ([rv32i-isa.md](background/rv32i-isa.md)) means performing some of these steps:

| Step | What happens | Needed by |
|---|---|---|
| Fetch | Read the instruction word at the PC from memory | All instructions |
| Decode | Determine the instruction's class, its registers and its immediate | All |
| Register read | Read `rs1` and `rs2` from the register file | Most |
| Execute | The ALU computes a result, a memory address or a jump target; the comparator evaluates a branch condition | All |
| Memory | Perform one data load or store | Loads and stores |
| Write-back | Write the result to `rd` | Arithmetic, loads, jumps, `lui`, `auipc` |
| Next PC | PC + 4, or the branch or jump target | All |

### 2.2 Three ways to organise the steps

*CPI* (cycles per instruction) is the number of clock cycles a program takes divided by the number of instructions it retires. The run time of a program is instructions × CPI × clock period. The three standard ways to organise a core trade these factors against each other:

| Organisation | How it works | CPI | Clock period | Extra hardware |
|---|---|---|---|---|
| Single-cycle | All steps of an instruction in one clock cycle | 1 | Long: fetch, decode, register read, ALU, memory access and write-back form one combinational path | None, but memory must return data in the same cycle it is addressed |
| Multi-cycle | One instruction at a time, split into states wherever the core must wait for memory; each state may do several steps in one cycle. A state machine sequences the states. | 3–5 in this core, with the fastest memory | Short | A state machine, and registers that hold values between steps |
| Pipelined | Steps of different instructions overlap: while one instruction executes, the next is decoded and the one after is fetched. There is no central state machine: each instruction carries its control signals with it from stage to stage. | About 1, plus cycles in which an instruction must wait for an earlier one | Short | Registers between stages, and logic that detects and resolves conflicts between overlapping instructions (*hazards*) |

### 2.3 Why multi-cycle

OBI ([obi.md](background/obi.md)) returns read data at the earliest one cycle after the request is granted. A single-cycle core needs its instruction in the same cycle it asks for it, which OBI cannot deliver. A multi-cycle core waits in a state until the response arrives. Because it waits for the response instead of counting cycles, the same core works with any memory latency; the random-latency mode of the memory model checks this.

Loads and stores get their own `MEM` state instead of sending the data request straight from `EXEC`. The address and store data are captured at the end of `EXEC`, so in `MEM` the request comes from registers: it stays stable for as long as memory withholds the grant (OBI rule 1), and the path from the register file through the ALU does not reach the memory port. The price is one cycle per load or store.

A pipeline is faster, but it brings hazards, which are the topic of Phase 1. Building the infrastructure around a multi-cycle core keeps infrastructure bugs and hazard bugs apart.

## 3. Interface

**Parameter**

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `BOOT_ADDR` | `logic [31:0]` | `sparecore_pkg::BOOT_ADDR` = `0x8000_0000` | Address of the first instruction fetched after reset |

**Ports**

| Port | Direction or modport | Type | Description |
|---|---|---|---|
| `clk_i` | input | `logic` | Clock; all state changes on the rising edge |
| `rst_ni` | input | `logic` | Reset, active low, asynchronous assertion |
| `instr_obi` | `obi_if.manager` | `obi_if` interface (signals as in [obi.md](background/obi.md) §3) | Instruction fetch port |
| `data_obi` | `obi_if.manager` | `obi_if` interface | Load and store port |
| `rvfi_o` | output | `sparecore_pkg::rvfi_t` (packed structure) | Retire report, one record per retired instruction |

**Instruction port rules.** Used for reads only: `we` is always 0, `be` always `1111`, `wdata` always 0. `addr` is the PC, always a multiple of 4.

**Data port rules.** `addr` is the word-aligned address of the access (low two bits zero). `be` selects the bytes accessed: `1111` for a word, two adjacent bits for a halfword, one bit for a byte. Store data travels in its byte lanes: the byte for address A is in `wdata` bits [8·(A mod 4) + 7 : 8·(A mod 4)]. Load data is taken from the same lanes of `rdata`.

On both ports the core has at most one request outstanding and holds every request stable until it is granted (OBI rule 1).

**Retire output fields.** `rvfi_o` uses RVFI field names. RVFI (RISC-V Formal Interface) is a de facto convention defined by the riscv-formal project, not a RISC-V International specification; many open cores provide it so that riscv-formal can check them. RVFI lists separate signals named `rvfi_<field>`; this core groups the same fields in one structure. It provides the subset a single-issue, machine-mode-only core without interrupts needs: the RVFI fields `halt`, `intr`, `mode` and `ixl` are omitted, and the CSR fields arrive with CSRs in Phase 2. `rvfi_o` reports each instruction as it retires; the testbench turns it into the retire trace ([test-flow.md](background/test-flow.md) §2.6).

| Field | Width | Meaning |
|---|---|---|
| `valid` | 1 | High for exactly one cycle per retired instruction, and for one cycle when the core halts (section 5.1) |
| `order` | 64 | Index of the instruction in program order, counting from 0. The halt record carries the next index, which equals the number of instructions retired before it. |
| `insn` | 32 | Instruction encoding (0 if the fetch itself failed) |
| `trap` | 1 | The instruction could not be executed and the core has stopped (section 5.1) |
| `pc_rdata` | 32 | Address of this instruction |
| `pc_wdata` | 32 | Address of the next instruction (0 in the halt record) |
| `rs1_addr`, `rs2_addr` | 5 each | Source registers read; 0 if not used and in the halt record |
| `rs1_rdata`, `rs2_rdata` | 32 each | Values read from them; 0 if not used and in the halt record |
| `rd_addr` | 5 | Destination register written; 0 if none |
| `rd_wdata` | 32 | Value written; 0 when `rd_addr` is 0 |
| `mem_addr` | 32 | Byte address of the load or store (`rs1 + imm`); 0 if the instruction makes no memory access |
| `mem_rmask`, `mem_wmask` | 4 each | Bytes read or written, counted from `mem_addr`: `0001` byte, `0011` halfword, `1111` word; 0 if none |
| `mem_rdata`, `mem_wdata` | 32 each | Data read or written, with the byte at `mem_addr` in bits [7:0]; before sign or zero extension. Bytes outside the mask are 0; both are 0 if there is no memory access. |

## 4. Architecture

![Datapath of the simple core](figures/core-simple-datapath.svg)

Each column holds the blocks of one step of [section 2.1](#21-the-steps-of-an-instruction). The columns are not separate cycles: an ALU instruction decodes, reads its registers, executes and writes back in the one `EXEC` cycle; only fetch and the memory access take cycles of their own. In the Phase 1 pipeline, the columns become pipeline stages. The figure leaves out the state machine that sequences the cycles (section 5.1), the ALU operand selectors, the decoder's control lines, and the data-request register between load/store alignment and `data_obi`.

The decoder turns each instruction into a set of controls: which ALU operation, where the ALU operands come from, what is written back, and whether the instruction is a load, store, branch or jump. The table shows the data flow for each class.

| Class | ALU operand A | ALU operand B | ALU computes | Written to `rd` | Next PC |
|---|---|---|---|---|---|
| Register-register | `rs1` | `rs2` | Result | ALU result | PC + 4 |
| Register-immediate | `rs1` | imm | Result | ALU result | PC + 4 |
| `lui` | 0 | imm | imm | ALU result | PC + 4 |
| `auipc` | PC | imm | PC + imm | ALU result | PC + 4 |
| Load | `rs1` | imm | Address | Load data, extended | PC + 4 |
| Store | `rs1` | imm | Address | Nothing | PC + 4 |
| Branch | PC | imm | Target | Nothing | Target if the comparator says taken, else PC + 4 |
| `jal` | PC | imm | Target | PC + 4 | Target |
| `jalr` | `rs1` | imm | Target, bit 0 cleared | PC + 4 | Target |
| `fence` | — | — | — | Nothing | PC + 4 |

Everything in this table up to the ALU result and the branch decision, together with the check for misaligned addresses, is one module, `sparecore_execute`. It has no registers. The retire report of section 3 is a second one, `sparecore_retire_report`. The pipeline core uses the same two modules.

Design choices:

- **One ALU, used three ways.** It computes arithmetic results, load/store addresses and jump/branch targets; no instruction needs more than one of these. A separate comparator evaluates the branch condition on `rs1` and `rs2`, so a branch computes its target and its condition in the same cycle. A separate adder computes PC + 4.
- **Instruction register.** OBI read data is valid only in the response cycle ([obi.md](background/obi.md) §3), but the instruction is needed until it retires. The core captures it on the response.
- **Register file.** Two combinational read ports and one write port; `x0` reads as zero. Registers are read during execute and written at the end of the cycle in which the instruction retires.
- **Load/store alignment.** For a store it moves the data into the byte lanes of its address and sets the byte enables. For a load it selects the byte or halfword from its lane and sign- or zero-extends it. It also flags misaligned addresses.
- **Two OBI ports.** The pipeline needs separate instruction and data ports, because it fetches and accesses data in the same cycle. This core never uses both in the same cycle, but it has the same ports, so the testbench and memory model carry over to Phase 1 unchanged.

## 5. Behaviour and timing

### 5.1 State machine

```mermaid
stateDiagram-v2
    [*] --> FETCH : reset, PC = BOOT_ADDR
    FETCH --> FETCH : not granted
    FETCH --> FETCH_WAIT : granted
    FETCH_WAIT --> FETCH_WAIT : no response
    FETCH_WAIT --> EXEC : response, no err
    FETCH_WAIT --> HALT : response with err
    EXEC --> FETCH : ALU, branch, jump, fence - retire
    EXEC --> MEM : load or store
    EXEC --> HALT : illegal instruction, misaligned address or target
    MEM --> MEM : not granted
    MEM --> MEM_WAIT : granted
    MEM_WAIT --> MEM_WAIT : no response
    MEM_WAIT --> FETCH : response - retire
    MEM_WAIT --> HALT : response with err
    HALT --> HALT
```

| State | Instruction port | Data port | What happens | Leaves when |
|---|---|---|---|---|
| `FETCH` | Request at PC | Idle | — | Request granted |
| `FETCH_WAIT` | Waiting | Idle | Instruction word captured on the response | Response arrives |
| `EXEC` | Idle | Idle | Decode, register read, ALU, branch comparison, alignment check. For instructions without a memory access: write `rd`, update the PC, retire. | Always, after one cycle |
| `MEM` | Idle | Request: address, byte enables, store data | — | Request granted |
| `MEM_WAIT` | Idle | Waiting | Load: aligned and extended data written to `rd`. Load or store: PC + 4, retire. | Response arrives |
| `HALT` | Idle | Idle | Nothing | Never; only reset leaves it |

An instruction *retires* in the cycle its results are written; in that cycle `rvfi_o.valid` is high and `rvfi_o.trap` low. A store retires when memory has acknowledged the write.

**Halting.** The core stops in `HALT` when an instruction cannot be executed. In the cycle the problem is detected, `rvfi_o` reports the instruction with `valid` and `trap` both high, `order` equal to the number of instructions retired so far, and only `valid`, `trap`, `order`, `insn` and `pc_rdata` set (`insn` is 0 if the fetch failed) and every other field 0, so no register write or memory access; then the core stays in `HALT` until reset. The program testbench reports this as `TEST FAIL trap` ([test-flow.md](background/test-flow.md) §3.2).

| Condition | Detected in |
|---|---|
| Fetch response with `err` | `FETCH_WAIT` |
| Illegal or unsupported instruction, including `ecall`, `ebreak`, `fence.i` and CSR instructions | `EXEC` |
| Misaligned load or store address | `EXEC` |
| Taken branch or jump to a target that is not a multiple of 4 | `EXEC` |
| Data response with `err` | `MEM_WAIT` |

### 5.2 Timing: one `add` and one `lw`

The figure shows [`add x3, x1, x2`](background/rv32i-isa.md#r-type-instructions) followed by [`lw x4, 0(x5)`](background/rv32i-isa.md#i-type-instructions) with the fastest memory: grant in the request cycle, response in the next cycle.

![add then lw, fastest memory](figures/core-simple-add-lw.svg)

- **Cycle 0** (`FETCH`): the core requests the word at the PC; memory grants at once.
- **Cycle 1** (`FETCH_WAIT`): the response carries the `add` instruction, which the core captures.
- **Cycle 2** (`EXEC`): the ALU adds `x1` and `x2`; the sum is written to `x3` at the end of the cycle and the `add` retires.
- **Cycles 3–4**: the `lw` is fetched the same way.
- **Cycle 5** (`EXEC`): the ALU computes the address `x5 + 0`; the alignment check passes.
- **Cycle 6** (`MEM`): the core requests the word on the data port; memory grants at once.
- **Cycle 7** (`MEM_WAIT`): the response carries the data, which is written to `x4`; the `lw` retires.
- **Cycle 8**: the next fetch begins.

The same sequence as an instruction-by-cycle table. Instructions never overlap: the next fetch begins only after the previous instruction has retired.

| Instruction | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| `add x3, x1, x2` | FETCH | FETCH_WAIT | EXEC | | | | | |
| `lw x4, 0(x5)` | | | | FETCH | FETCH_WAIT | EXEC | MEM | MEM_WAIT |

### 5.3 Cycles per instruction

| Instruction class | States visited | Cycles, fastest memory |
|---|---|---|
| Arithmetic and logic (register and immediate), `lui`, `auipc` | `FETCH`, `FETCH_WAIT`, `EXEC` | 3 |
| Branches (taken or not), `jal`, `jalr` | `FETCH`, `FETCH_WAIT`, `EXEC` | 3 |
| `fence` | `FETCH`, `FETCH_WAIT`, `EXEC` | 3 |
| Loads and stores | `FETCH`, `FETCH_WAIT`, `EXEC`, `MEM`, `MEM_WAIT` | 5 |

Slower memory adds cycles: each cycle the grant is delayed adds one cycle in `FETCH` or `MEM`, and each extra cycle before the response adds one cycle in `FETCH_WAIT` or `MEM_WAIT`. With the memory model's random mode (grant after 0–3 cycles, response 1–4 cycles after the grant), an arithmetic instruction takes 3–9 cycles and a load or store 5–17.

## 6. Configuration

The core has one parameter, `BOOT_ADDR` (section 3). It has no switchable features of its own. It is the build profile `simple` of the make targets (`CFG=simple`), the reference that the pipeline profiles `stall` and `fwd` are compared with; the profiles are described in [core-pipeline.md](core-pipeline.md) §6.

## 7. Performance

The CPI of a program depends on its instruction mix. If one instruction in three is a load or store, then with the fastest memory:

CPI = ⅔ × 3 + ⅓ × 5 ≈ 3.7

A 5-stage pipeline aims at a CPI close to 1, so for the same program it needs roughly a quarter of the cycles. In exchange for the extra cycles, the simple core has the smallest control logic: one state machine and no logic for hazards between overlapping instructions.

The core has no performance counters; the standard counters `mcycle` (cycles) and `minstret` (instructions retired) arrive later in Phase 1. In Phase 0, the number of instructions is the number of lines in the retire trace.

## 8. Limitations

- **No CSRs.** The `Zicsr` instructions are not implemented and stop the core (Phase 2).
- **No exceptions.** Every condition that RISC-V turns into an exception stops the core instead (section 5.1): unsupported instructions ([`ecall`](background/rv32i-isa.md#i-type-instructions), [`ebreak`](background/rv32i-isa.md#i-type-instructions), `fence.i`, CSR instructions, any illegal encoding), misaligned loads and stores, misaligned jump and branch targets, and error responses on either port. Exception handling arrives in Phase 2.
- **No interrupts.**
- **[`fence`](background/rv32i-isa.md#i-type-instructions) is a no-op.** This is correct for this core: it performs one memory access at a time, in program order, and has no caches.
- **`fence.i` is not supported** (`Zifencei`, Phase 2).
- **One instruction at a time.** CPI is 3 to 5 at best.
- **No performance counters.**

## 9. References

- This project: [rv32i-isa.md](background/rv32i-isa.md) (the instructions), [obi.md](background/obi.md) (the memory ports), [test-flow.md](background/test-flow.md) (how programs run and how results and the trace are reported).
- RISC-V International, *The RISC-V Instruction Set Manual, Volume I: Unprivileged ISA*.
- D. Patterson and J. Hennessy, *Computer Organization and Design, RISC-V Edition*, chapter 4 (datapath, control and pipelining).
- S. Harris and D. Harris, *Digital Design and Computer Architecture, RISC-V Edition*, chapter 7 (single-cycle, multicycle and pipelined processors).
- riscv-formal: RVFI (RISC-V Formal Interface) specification.
