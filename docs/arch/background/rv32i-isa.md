# RV32I — RISC-V base integer instruction set

RV32I is the 32-bit base integer instruction set of RISC-V: 32 general-purpose registers of 32 bits, 40 instructions, and six fixed 32-bit instruction formats. Every RISC-V processor implements a base set like this one; multiply, floating point, compressed instructions and everything else are optional extensions on top. In this project, RV32I is what the Phase 0 core executes and what the Phase 1 pipeline starts from.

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

An instruction set architecture (ISA) is the contract between software and a processor. It lists the registers a program can see, the instructions it can use, how each instruction is encoded as bits, and what each instruction does to registers, memory and the program counter. It does not say how the processor is built: a small multi-cycle core and a large out-of-order core run the same program and produce the same results, only at different speeds.

For a hardware designer, an ISA plays the role a protocol specification plays for a bus. It defines what is observable at the boundary and leaves the implementation free. The compiler produces programs against it, the core's decoder and execution units implement it, and the test suites check the core against it.

RISC-V is an open ISA standard maintained by RISC-V International. Anyone may implement it without a licence, and compilers, simulators and test suites for it are freely available. This project uses it for both reasons.

## 2. Concept

### 2.1 Naming: base, width and extensions

A RISC-V ISA name is a base plus a list of extensions, for example `RV32IMC`.

| Part | Meaning | Examples |
|---|---|---|
| `RV` | RISC-V | |
| Width (XLEN) | Register width in bits | `32`, `64` |
| Base | The mandatory integer instruction set | `I` (integer, 32 registers), `E` (embedded, 16 registers) |
| Single-letter extensions | Major optional features | `M` integer multiply and divide, `A` atomic memory operations, `F` / `D` single- / double-precision floating point, `C` compressed 16-bit instructions |
| `Z` extensions | Smaller, separately named extensions | `Zicsr` (control and status register instructions), `Zifencei` (instruction-fetch fence), `Zba` / `Zbb` (bit manipulation) |
| `G` | Shorthand for the general-purpose set | `IMAFD_Zicsr_Zifencei` |

Multi-letter extensions are separated by underscores: `RV32IMC_Zicsr_Zifencei`.

Typical configurations:

| Configuration | Typical use | Examples |
|---|---|---|
| `RV32EC` | The smallest controllers; 16 registers save area | WCH CH32V003 |
| `RV32IMC` | General-purpose microcontrollers | lowRISC Ibex, Espressif ESP32-C3 |
| `RV32IMAC` | Microcontrollers running an RTOS (atomics for locks) | GigaDevice GD32VF103 |
| `RV64GC` | Application processors running Linux | SiFive U74 |

### 2.2 A load-store machine

RV32I is a *load-store* architecture: arithmetic and logic instructions operate only on registers, and only load and store instructions access memory. Adding a value held in memory to a register therefore takes three instructions: load the value into a register, add, store the result back.

The state a program can see is:

- 32 registers `x0`–`x31`, each 32 bits wide.
- The program counter (PC): the address of the instruction being executed. It is not one of the 32 registers.
- Memory: 2³² bytes, byte-addressed, little-endian (the lowest-addressed byte of a word holds its least significant bits).

Register `x0` always reads as zero and ignores writes. Many common operations need no instruction of their own because of it. The assembler accepts *pseudo-instructions* — convenient names that it translates into real instructions — and most of them use `x0`:

| Pseudo-instruction | Real instruction | Effect |
|---|---|---|
| `nop` | `addi x0, x0, 0` | Nothing |
| `mv x1, x2` | `addi x1, x2, 0` | Copy `x2` into `x1` |
| `j label` | `jal x0, label` | Jump, discard the return address |
| `not x5, x6` | `xori x5, x6, -1` | Bitwise invert |

### 2.3 Fixed-length instructions

Every RV32I instruction is 32 bits long and sits at an address that is a multiple of 4. The core always fetches one aligned word per instruction, and the next instruction in sequence is at PC + 4. (The `C` extension, planned for Phase 2, adds 16-bit instructions and relaxes this.)

### 2.4 Exceptions, interrupts, traps and handlers

A processor normally runs one instruction after another, moving only where branches and jumps send it. Four terms describe what happens when something breaks that flow. The first two are *causes*, the third is what the *hardware* does, and the fourth is *software*.

| Term | What it is | Example |
|---|---|---|
| *Exception* | A condition caused by the instruction being executed. It is *synchronous*: it belongs to one particular instruction. | Illegal instruction, misaligned load, `ecall` |
| *Interrupt* | A request from outside the instruction stream. It is *asynchronous*: no instruction caused it, and it can arrive between any two. | A timer expires, a device has data ready |
| *Trap* | The transfer of control that either of them causes: the hardware saves where the program was and why it stopped, then continues at an address that software chose in advance. | The PC moves from the program to the handler |
| *Trap handler* | The software routine at that address. It finds out the cause, deals with it, and usually returns to the program. The part that deals with interrupts is called the *interrupt handler*. | Read the timer, set its next deadline, return |

In short, an exception or an interrupt causes a trap, and the trap starts the handler.

Exceptions and interrupts share this mechanism but differ in where the program continues. Take a program with instructions at `0x100`, `0x104` and `0x108`:

- **Exception.** The instruction at `0x104` is illegal. It does not complete, and the saved address is `0x104`, the instruction that failed. The handler decides what comes next: repair the problem and run `0x104` again, skip it, or end the program. For `ecall` the saved address is that of the `ecall` itself, so the handler adds 4 before returning.
- **Interrupt.** A timer expires while `0x104` executes. The core can let `0x104` complete and then trap, with the saved address `0x108`, the first instruction that has not run. The handler returns there, and the program continues as if nothing had happened.

Not every exception is an error: `ecall` and `ebreak` raise one on purpose. These are the RISC-V meanings of the words. Other architectures use them differently; Arm, for example, counts interrupts as a kind of exception.

Traps arrive in Phase 2. Until then the cores of this project *halt* where RISC-V requires an exception. The testbench result `TEST FAIL trap` and the `trap` field of the retire report mark such a halt: no handler runs.

## 3. Interface

The interface of an ISA is what software sees of the processor: its registers and its instruction encodings.

### 3.1 Registers and ABI names

The hardware treats `x1`–`x31` identically; only `x0` is special. The *ABI* (application binary interface: the convention compilers follow so that separately compiled code can call each other) gives each register a name and a role. Disassemblers print the ABI names, so they appear in every listing.

| Register | ABI name | Role |
|---|---|---|
| `x0` | `zero` | Always zero |
| `x1` | `ra` | Return address of a function call |
| `x2` | `sp` | Stack pointer |
| `x3` | `gp` | Global pointer (riscv-tests use it for the test-case number) |
| `x4` | `tp` | Thread pointer |
| `x5`–`x7` | `t0`–`t2` | Temporaries |
| `x8` | `s0` / `fp` | Saved register / frame pointer |
| `x9` | `s1` | Saved register |
| `x10`–`x11` | `a0`–`a1` | Function arguments and return values |
| `x12`–`x17` | `a2`–`a7` | Function arguments |
| `x18`–`x27` | `s2`–`s11` | Saved registers |
| `x28`–`x31` | `t3`–`t6` | Temporaries |

*Saved* registers must be preserved by a called function; *temporaries* may be overwritten by it.

These roles are a software convention: the hardware does not know which register is the stack pointer. The *stack* is a region of RAM where functions keep local variables and the registers they must preserve; `sp` holds the address of its current top, and it grows towards lower addresses. A function reserves space on entry by decrementing `sp` (`addi sp, sp, -16`), saves what it needs (`sw ra, 12(sp)`), and restores both before returning. Phase 0 runs only assembly tests, which use no stack; the C runtime (startup code that sets `sp`, the full calling convention) is introduced in Phase 1, when the first C programs run.

### 3.2 Instruction formats

An instruction's operands come from two places: registers, named by 5-bit register numbers, and an *immediate*, a constant stored directly in the instruction word. In `addi x1, x2, -1`, `x1` and `x2` are register numbers and `-1` is the immediate. It is called "immediate" because the value is available as soon as the instruction is fetched, without reading a register or memory. The *immediate bits* are the instruction bits that hold this constant.

An instruction is divided into fields. Every format uses a subset of these:

| Field | Bits | Meaning |
|---|---|---|
| `opcode` | [6:0] | Major instruction class (for example "load" or "branch"). Bits [1:0] are always `11` for 32-bit instructions. |
| `rd` | [11:7] | Destination register number |
| `funct3` | [14:12] | Selects the operation within the class (for example `beq` or `bne`) |
| `rs1` | [19:15] | First source register number |
| `rs2` | [24:20] | Second source register number |
| `funct7` | [31:25] | Further selects the operation (`add` or `sub`, `srl` or `sra`) |
| `imm` | various | Immediate: a constant encoded in the instruction itself |

Two properties of the layout make the decoder simple:

- `rs1`, `rs2` and `rd` sit at the same bit positions in every format that has them, so the register file can be read before the format is known.
- The sign bit of every immediate is instruction bit 31, so sign extension (section 4.2) can start before the format is known.

There are six formats. In the figures, bit 31 is on the left; grey fields select the operation, red fields are register numbers, and blue-green fields are immediate bits.

**R-type:** register-register operations. Example: `add x3, x1, x2` (add) sets `x3 = x1 + x2`.

![R-type](../figures/rv32i-fmt-r.svg)

**I-type:** operations with a 12-bit immediate: register-immediate arithmetic, loads and `jalr`. Examples: `addi x1, x2, -1` (add immediate) sets `x1 = x2 - 1`; `lw x5, 8(x6)` (load word) loads the 32-bit word at address `x6 + 8` into `x5` (`offset(base)` reads as "base register plus offset").

![I-type](../figures/rv32i-fmt-i.svg)

**S-type:** stores, which copy a register into memory. Example: `sw x5, 8(x6)` (store word) writes `x5` to address `x6 + 8`. A store writes no register, so there is no `rd`; the immediate uses those bits instead, split so that `rs1` and `rs2` stay in place.

![S-type](../figures/rv32i-fmt-s.svg)

**B-type:** conditional branches. Example: `beq x1, x2, loop` (branch if equal) jumps to `loop` if `x1 == x2`, otherwise execution continues with the next instruction. The immediate is the distance from the branch to its target (±4 KiB); the assembler computes it from the label. Like a store, a branch reads two registers and writes none, so it uses the S-type layout with the immediate bits rearranged (section 4.2).

![B-type](../figures/rv32i-fmt-b.svg)

**U-type:** `lui` and `auipc`, whose 20-bit immediate forms the upper 20 bits of a 32-bit value. Example: `lui x5, 0x12345` (load upper immediate) sets `x5 = 0x12345000`. Followed by `addi x5, x5, 0x678`, it builds the full constant `0x12345678` — the usual two-instruction way to load any 32-bit value. `auipc x5, 0x1` (add upper immediate to PC) sets `x5 = PC + 0x1000`, for addresses relative to the current instruction.

![U-type](../figures/rv32i-fmt-u.svg)

**J-type:** `jal` (jump and link), used for function calls. Example: `jal ra, func` jumps to `func` and saves the return address (the address of the next instruction) in `ra`. The immediate is the distance to the target (±1 MiB). It uses the U-type layout with the immediate bits rearranged (section 4.2).

![J-type](../figures/rv32i-fmt-j.svg)

## 4. Behaviour

### 4.1 Instruction list

All 40 RV32I instructions, grouped by format. The *Name* column spells out each mnemonic. `funct3` (and `funct7` where used) distinguish instructions that share an `opcode`. In the examples, `L` stands for a label (an address the assembler turns into an offset).

#### R-type instructions

`opcode` `0110011`.

| Instruction | Name | `funct3` | `funct7` | Example | Effect |
|---|---|---|---|---|---|
| `add` | add | 000 | 0000000 | `add x3, x1, x2` | `x3 = x1 + x2` |
| `sub` | subtract | 000 | 0100000 | `sub x3, x1, x2` | `x3 = x1 - x2` |
| `sll` | shift left logical | 001 | 0000000 | `sll x3, x1, x2` | `x3 = x1 << x2[4:0]` |
| `slt` | set if less than | 010 | 0000000 | `slt x3, x1, x2` | `x3 = 1` if `x1 < x2` (signed), else `0` |
| `sltu` | set if less than, unsigned | 011 | 0000000 | `sltu x3, x1, x2` | Same, unsigned comparison |
| `xor` | exclusive or | 100 | 0000000 | `xor x3, x1, x2` | `x3 = x1 ^ x2` |
| `srl` | shift right logical | 101 | 0000000 | `srl x3, x1, x2` | `x3 = x1 >> x2[4:0]`, filling with zeros |
| `sra` | shift right arithmetic | 101 | 0100000 | `sra x3, x1, x2` | Same, filling with copies of the sign bit |
| `or` | or | 110 | 0000000 | `or x3, x1, x2` | `x3 = x1 \| x2` |
| `and` | and | 111 | 0000000 | `and x3, x1, x2` | `x3 = x1 & x2` |

#### I-type instructions

Several opcodes, listed in the table.

| Instruction | Name | `opcode` | `funct3` | Example | Effect |
|---|---|---|---|---|---|
| `addi` | add immediate | `0010011` | 000 | `addi x5, x6, -1` | `x5 = x6 - 1` |
| `slti` | set if less than immediate | `0010011` | 010 | `slti x5, x6, 10` | `x5 = 1` if `x6 < 10` (signed), else `0` |
| `sltiu` | set if less than immediate, unsigned | `0010011` | 011 | `sltiu x5, x6, 10` | Same, unsigned comparison |
| `xori` | exclusive or immediate | `0010011` | 100 | `xori x5, x6, 0xff` | `x5 = x6 ^ 0xff` |
| `ori` | or immediate | `0010011` | 110 | `ori x5, x6, 0xff` | `x5 = x6 \| 0xff` |
| `andi` | and immediate | `0010011` | 111 | `andi x5, x6, 0xff` | `x5 = x6 & 0xff` |
| `slli` | shift left logical immediate | `0010011` | 001 | `slli x5, x6, 3` | `x5 = x6 << 3` (`imm[11:5] = 0000000`) |
| `srli` | shift right logical immediate | `0010011` | 101 | `srli x5, x6, 3` | `x5 = x6 >> 3`, zero fill (`imm[11:5] = 0000000`) |
| `srai` | shift right arithmetic immediate | `0010011` | 101 | `srai x5, x6, 3` | `x5 = x6 >> 3`, sign fill (`imm[11:5] = 0100000`) |
| `lb` | load byte | `0000011` | 000 | `lb x5, 0(x6)` | Load the byte at `x6`, sign-extended |
| `lh` | load halfword | `0000011` | 001 | `lh x5, 0(x6)` | Load the halfword at `x6`, sign-extended |
| `lw` | load word | `0000011` | 010 | `lw x5, 0(x6)` | Load the word at `x6` |
| `lbu` | load byte unsigned | `0000011` | 100 | `lbu x5, 0(x6)` | Load the byte at `x6`, zero-extended |
| `lhu` | load halfword unsigned | `0000011` | 101 | `lhu x5, 0(x6)` | Load the halfword at `x6`, zero-extended |
| `jalr` | jump and link register | `1100111` | 000 | `jalr ra, 0(x5)` | `ra = PC + 4`; jump to `x5 + 0` with bit 0 cleared |
| `fence` | fence | `0001111` | 000 | `fence` | Orders memory accesses as seen by other processors and devices |
| `ecall` | environment call | `1110011` | 000 | `ecall` | Exception: request a service from the operating environment (`imm` = 0) |
| `ebreak` | environment break | `1110011` | 000 | `ebreak` | Exception: return control to a debugger (`imm` = 1) |

#### S-type instructions

`opcode` `0100011`.

| Instruction | Name | `funct3` | Example | Effect |
|---|---|---|---|---|
| `sb` | store byte | 000 | `sb x5, 0(x6)` | Store the low byte of `x5` at `x6` |
| `sh` | store halfword | 001 | `sh x5, 0(x6)` | Store the low halfword of `x5` at `x6` |
| `sw` | store word | 010 | `sw x5, 0(x6)` | Store `x5` at `x6` |

#### B-type instructions

`opcode` `1100011`.

| Instruction | Name | `funct3` | Example | Effect |
|---|---|---|---|---|
| `beq` | branch if equal | 000 | `beq x1, x2, L` | Jump to `L` if `x1 == x2` |
| `bne` | branch if not equal | 001 | `bne x1, x2, L` | Jump to `L` if `x1 != x2` |
| `blt` | branch if less than | 100 | `blt x1, x2, L` | Jump to `L` if `x1 < x2` (signed) |
| `bge` | branch if greater or equal | 101 | `bge x1, x2, L` | Jump to `L` if `x1 >= x2` (signed) |
| `bltu` | branch if less than, unsigned | 110 | `bltu x1, x2, L` | Jump to `L` if `x1 < x2` (unsigned) |
| `bgeu` | branch if greater or equal, unsigned | 111 | `bgeu x1, x2, L` | Jump to `L` if `x1 >= x2` (unsigned) |

If the condition is false, execution continues with the next instruction.

#### U-type instructions

| Instruction | Name | `opcode` | Example | Effect |
|---|---|---|---|---|
| `lui` | load upper immediate | `0110111` | `lui x5, 0x12345` | `x5 = 0x12345000`. "Load" here means placing a constant in a register; there is no memory access. |
| `auipc` | add upper immediate to PC | `0010111` | `auipc x5, 0x1` | `x5 = PC + 0x1000` |

#### J-type instructions

| Instruction | Name | `opcode` | Example | Effect |
|---|---|---|---|---|
| `jal` | jump and link | `1101111` | `jal ra, L` | `ra = PC + 4`; jump to `L` |

#### Notes on some instructions

`slt` and `sltu` ("set less than") write `1` to `rd` if `rs1 < rs2` (signed or unsigned comparison) and `0` otherwise.

The *link* in jump-and-link is the return address `PC + 4` written to `rd`. A function call is `jal ra, func`; the function returns with `jalr x0, 0(ra)` (the pseudo-instruction `ret`).

The last three I-type instructions do not compute anything; they talk to the world outside the program.

- **`fence`** guarantees ordering of memory accesses as seen by *other* agents (other cores, DMA engines, devices). Every load and store before the fence becomes visible before any load or store after it. Example: a program writes a data buffer, then writes a "ready" flag that a device polls; a `fence` between the two ensures the device never sees the flag before the data. A simple in-order core with one memory already performs accesses in program order, so for it `fence` does nothing. It matters once caches, write buffers or other bus masters can reorder what the outside world sees.
- **`ecall`** (environment call) is how a program asks the layer below it — an operating system or firmware — to do something it cannot or should not do itself: print, exit, read a file. It works by raising an *exception*: the processor stops executing the program and jumps to a handler routine set up by that layer, which reads the request from registers (by convention `a7` holds the service number, `a0`–`a5` the arguments), performs it, and returns. It is the RISC-V equivalent of a system call.
- **`ebreak`** (environment break) is a breakpoint. A debugger replaces an instruction with `ebreak`; when the processor reaches it, it raises an exception that hands control to the debugger, which can then inspect registers and memory.

How exceptions are handled is defined by the privileged specification and arrives in Phase 2; until then this project's core simply stops on `ecall` and `ebreak` (section 7).

### 4.2 Immediates and sign extension

An immediate field holds a two's-complement number narrower than 32 bits. Before use, it is *sign-extended* to 32 bits: its top bit is copied into all higher bits. A 12-bit `-1` (`0xfff`) becomes `0xffffffff`; a 12-bit `+5` (`0x005`) becomes `0x00000005`.

This is how each format builds its 32-bit immediate from the instruction word `insn` (Verilog concatenation notation):

| Format | 32-bit immediate | Range |
|---|---|---|
| I | `{{21{insn[31]}}, insn[30:20]}` | −2048 to +2047 |
| S | `{{21{insn[31]}}, insn[30:25], insn[11:7]}` | −2048 to +2047 |
| B | `{{20{insn[31]}}, insn[7], insn[30:25], insn[11:8], 1'b0}` | −4096 to +4094, even |
| U | `{insn[31:12], 12'b0}` | Upper 20 bits; low 12 bits zero |
| J | `{{12{insn[31]}}, insn[19:12], insn[20], insn[30:21], 1'b0}` | −1 MiB to +1 MiB − 2, even |

Every immediate is sign-extended, including those of logical operations and of `sltiu`. `xori x5, x6, -1` inverts all 32 bits, and `sltiu x1, x2, -1` compares `x2` with `0xffffffff` as an unsigned number.

**Why the B and J immediates look scrambled.** Branch and jump targets are always even, so bit 0 of the offset is not stored; this doubles the reach. The remaining bits are placed so that each immediate bit comes from as few instruction-bit positions as possible across formats. For example, `imm[10:5]` always comes from `insn[30:25]` (I, S, B and J agree), and `imm[4:1]` comes from `insn[11:8]` in both S and B. Each bit of the immediate generator then needs a small multiplexer instead of a wide one.

Example, B-type: `beq x1, x2, -4` (branch back one instruction). The offset −4 as a 13-bit number is `1_1111_1111_1100`, so `imm[12] = 1`, `imm[11] = 1`, `imm[10:5] = 111111`, `imm[4:1] = 1110`.

| Field | `imm[12]` | `imm[10:5]` | `rs2` | `rs1` | `funct3` | `imm[4:1]` | `imm[11]` | `opcode` |
|---|---|---|---|---|---|---|---|---|
| Bits | 31 | 30:25 | 24:20 | 19:15 | 14:12 | 11:8 | 7 | 6:0 |
| Value | 1 | 111111 | 00010 | 00001 | 000 | 1110 | 1 | 1100011 |

Concatenated: `1111 1110 0010 0000 1000 1110 1110 0011` = `0xfe208ee3`.

**Building a 32-bit constant.** `lui` sets the upper 20 bits and `addi` adds the lower 12. Because `addi` sign-extends, a lower part with bit 11 set counts as negative, and the upper part must be rounded up by one. The pseudo-instruction `li x5, 0x12345fff` becomes:

```asm
lui  x5, 0x12346      # x5 = 0x12346000
addi x5, x5, -1       # x5 = 0x12346000 + 0xffffffff = 0x12345fff
```

### 4.3 Worked example: assembling `addi x1, x2, -1`

The instruction subtracts one from `x2` and writes the result to `x1`.

1. **Class and format.** `addi` is a register-immediate instruction: I-type, `opcode = 0010011`, `funct3 = 000`.
2. **Registers.** `rd = x1 = 00001`, `rs1 = x2 = 00010`.
3. **Immediate.** −1 as a 12-bit two's-complement number is `1111 1111 1111`.
4. **Place the fields.**

   | Field | `imm[11:0]` | `rs1` | `funct3` | `rd` | `opcode` |
   |---|---|---|---|---|---|
   | Bits | 31:20 | 19:15 | 14:12 | 11:7 | 6:0 |
   | Value | 111111111111 | 00010 | 000 | 00001 | 0010011 |

5. **Read off the hex digits**, four bits at a time from bit 31. The digit boundaries do not line up with the field boundaries, which is why instruction words are hard to read in hex.

   | Bits | 31:28 | 27:24 | 23:20 | 19:16 | 15:12 | 11:8 | 7:4 | 3:0 |
   |---|---|---|---|---|---|---|---|---|
   | Binary | 1111 | 1111 | 1111 | 0001 | 0000 | 0000 | 1001 | 0011 |
   | Hex | f | f | f | 1 | 0 | 0 | 9 | 3 |
   | Fields | `imm` | `imm` | `imm` | `rs1[4:1]` | `rs1[0]`, `funct3` | `rd[4:1]` | `rd[0]`, `opcode[6:4]` | `opcode[3:0]` |

The instruction word is `0xfff10093`. The core decodes it in the opposite direction: `opcode` `0010011` with `funct3` `000` means `addi`; the immediate `0xfff` sign-extends to `0xffffffff`; the ALU computes `x2 + 0xffffffff`, which is `x2 − 1` modulo 2³², and writes it to `x1`.

## 5. Rules

Several rules say when an instruction causes an *exception* ([section 2.4](#24-exceptions-interrupts-traps-and-handlers)). RV32I defines when exceptions occur; the privileged specification (Phase 2 of this project) defines how they are handled.

1. `x0` always reads as zero; writes to it are ignored.
2. Every instruction is 32 bits at a 4-byte-aligned address. The next sequential instruction is at PC + 4.
3. Every immediate is sign-extended from instruction bit 31, except the U-type immediate, whose low 12 bits are zero.
4. Integer arithmetic wraps modulo 2³². Overflow sets no flag and causes no exception.
5. Shifts use only the low 5 bits of the shift amount (`rs2[4:0]` or `imm[4:0]`).
6. Branch and `jal` offsets are relative to the address of the branch or jump instruction itself.
7. `jalr` clears bit 0 of the computed target address.
8. A taken branch or a jump whose target is not a multiple of 4 causes an *instruction-address-misaligned* exception, reported on the branch or jump, not on the target. A branch that is not taken never causes it.
9. A word access at an address that is not a multiple of 4, or a halfword access at an odd address, is *misaligned*. An implementation may either perform it or raise an exception; the specification allows both.
10. Any encoding not defined by the ISA is an *illegal instruction* and causes an exception. The all-zero word is defined as illegal, so a program that runs into zero-filled memory stops at once.
11. Memory is little-endian.
12. `fence` only constrains the order in which other processors and devices observe memory accesses. A core that performs one memory access at a time, in program order, may execute it as a no-op.

## 6. Comparison with alternatives

RV32I is deliberately small. The comparison with two older ISAs shows what it leaves out.

| | RV32I | ARMv7-M (Cortex-M3/M4) | MIPS32 |
|---|---|---|---|
| Instruction length | 32 bits (16 bits added by `C`) | Mixed 16 and 32 bits | 32 bits |
| General-purpose registers | 32, `x0` = zero | 16, including stack pointer, link register and PC | 32, `$0` = zero |
| Condition flags | None | N, Z, C, V | None |
| Branch delay slot | No | No | Yes |
| Multiply in the base set | No (`M` extension) | Yes | Yes |
| Addressing modes | Base + 12-bit offset only | Many (register offset, pre/post-increment, …) | Base + 16-bit offset |
| Licence | Open, royalty-free | Commercial | Commercial |

**No condition flags.** In ARM, a `cmp` instruction sets flags and a later conditional branch reads them. The flags are a hidden extra register that many instructions write, which creates dependencies between instructions that a pipeline must track. RISC-V branches compare two registers directly, and `slt`/`sltu` write a comparison result into an ordinary register. A carry is computed explicitly when needed:

```asm
add  x3, x1, x2       # low word of the sum
sltu x4, x3, x1       # carry = 1 if the sum wrapped around (sum < operand)
```

**No multiply or divide.** A multiplier is large compared with a small core, and a divider takes many cycles. Keeping them in the `M` extension lets the smallest cores omit them; the compiler then calls a library routine instead.

**No branch delay slot.** In MIPS, the instruction after a branch always executes, because the original 5-stage pipeline had already fetched it. That exposes one implementation's timing in the ISA and becomes a burden for every other implementation.

**One addressing mode.** Base plus offset is enough for compilers. More complex modes need extra register-file ports or extra cycles.

## 7. Use in this project

- The Phase 0 core executes RV32I with these differences, all because it has no exception handling yet: `ecall` and `ebreak` stop the core; a misaligned load, store or jump target stops the core; `fence` executes as a no-op (rule 12). Details are in [core-simple.md](../core-simple.md).
- Programs are compiled with `-march=rv32i -mabi=ilp32`. `-march` tells the compiler which instructions it may use. `-mabi=ilp32` selects the 32-bit calling convention: `int`, `long` and pointers are 32 bits, and no floating-point registers are used.
- Phase 2 adds `Zicsr`, `M`, `C` and `Zifencei`, reaching `RV32IMC_Zicsr_Zifencei`. Phase 3 may add `Zba`/`Zbb` as a study.
- The decoder's unit test uses the encodings in this document, including `0xfff10093` and `0xfe208ee3`.

## 8. References

- RISC-V International, *The RISC-V Instruction Set Manual, Volume I: Unprivileged ISA* — chapter "RV32I Base Integer Instruction Set" (formats, immediates, instruction semantics) and the instruction-set listings chapter (opcode map).
- RISC-V International, *RISC-V ABIs Specification* — register names and calling convention.
- D. Patterson and A. Waterman, *The RISC-V Reader: An Open Architecture Atlas*.
