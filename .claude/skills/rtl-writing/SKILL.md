---
name: rtl-writing
description: Use when writing, editing, or reviewing SystemVerilog RTL modules for the sparecore project. Covers file structure, coding conventions, signal declarations, always blocks, and lint compliance.
---

# RTL Writing

## Overview

Produce clean, lint-passing SystemVerilog RTL that follows the conventions in `CLAUDE.md`. Every RTL file must be self-consistent, match its design doc in `docs/arch/`, and pass Verilator `-Wall` before committing.

## Checklist Before Writing Any RTL

- [ ] A design doc (or the plan step) defines the unit and its interface table
- [ ] All port names and widths match the interface table in the doc
- [ ] `sparecore_pkg` has all required types; do not define shared types inline in modules
- [ ] No existing module already does the job
- [ ] Any new concept used here has been introduced to the author (see the learning workflow in `CLAUDE.md`)

## File Template

Port conventions:

- Clock `clk_i`, active-low reset `rst_ni`, suffix `_i` for inputs and `_o` for outputs.
- Multi-clock modules: `clk_<domain>_i`, `rst_<domain>_ni`.
- OBI ports are `obi_if` interfaces with the manager modport: `obi_if.manager instr_obi`, `obi_if.manager data_obi`. Plain signals named `<prefix>_req_o`, `<prefix>_gnt_i` and so on appear only in the lint tops in `hw/ip/<block>/lint/`, which bring an interface out as ports.

```systemverilog
// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// <What the module is, in one sentence>: docs/arch/<doc>.md.
//
// <How the module works, and in which order to read its sections.>
module sparecore_<name>
  import rv32i_pkg::*;
#(
    parameter int unsigned DEPTH = 2
) (
    // --- Clock and reset ---
    input logic clk_i,
    input logic rst_ni,  // active-low reset, asynchronous assertion

    // --- OBI data port (manager side) ---
    obi_if.manager data_obi,

    // --- To the next stage ---
    output logic        valid_o,
    output logic [31:0] data_o
);

  // ------------------------------------------------------ types ------------------------------------------------------
  typedef struct packed {
    logic [31:0] addr;
    logic        last;  // what the field means
  } entry_t;

  // ------------------------------------------------- state registers -------------------------------------------------
  entry_t      queue_q;
  logic [ 1:0] cnt_q;    // 0 to 2

  // ------------------------------------------------ next-state values ------------------------------------------------
  entry_t      queue_d;
  logic [ 1:0] cnt_d;

  // -------------------------------------------------- combinational --------------------------------------------------
  logic        req_new;  // a new request goes out in this cycle

  // ===================================================================================================================
  // Request
  // ===================================================================================================================

  always_comb begin
    queue_d = queue_q;  // default: keep
    cnt_d   = cnt_q;
    // ...
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      queue_q <= '0;
      cnt_q   <= '0;
    end else begin
      queue_q <= queue_d;
      cnt_q   <= cnt_d;
    end
  end

  // ===================================================================================================================
  // Assertions
  // ===================================================================================================================

endmodule
```

## Key Rules

**Names**
- `sparecore_<name>`: the cores and their parts. A module for a pipeline stage is named after what the stage does (`sparecore_fetch`, `sparecore_execute`). Parts that several cores share are in `hw/ip/core_common`.
- `rv_<name>`: a small generic RISC-V building block with one function (`rv_alu`, `rv_decoder`), in `hw/ip/rv_common`. It knows nothing about the core around it, so any RISC-V core could use it.
- Interfaces and packages of a standard carry the name of the standard (`obi_if`, `rv32i_pkg`).
- A block that implements a RISC-V feature but depends on this project's cores is `sparecore_*`, not `rv_*`. Example: the counter CSRs of Phase 1c count lost cycles by causes that only this project's pipeline defines, so they are `sparecore_counters`.
- The folder says who uses a block: `hw/ip/core_pipeline` and `hw/ip/core_simple` hold what only that core uses, `hw/ip/core_common` what both cores use, `hw/ip/rv_common` the generic `rv_*` blocks. A change in a `common` folder affects both cores.

**Style**
- Write decoupled code where possible, for reuse and maintainability.
- Section headers have two forms. In the declarations at the top, a one-line header with the title centered groups the signals, dashes on both sides out to the 120-character limit: `// ------------ state registers ------------` (shortened here). In the body, a section is a box with the title on the left, its bars as wide as the limit:
  ```systemverilog
  // ===================================================================================================================
  // Pipeline control
  // ===================================================================================================================
  ```
  Never use the one-line form in the body.
- Structure a long module by function, one box per section, and explain the reading order in the file header. Logic that depends on several stages at once belongs in one section with a comment that covers all cases, best as a table (see *Pipeline control* in `sparecore_core_pipeline.sv`).
- Comments carry the RTL-level detail (why a register exists, what a state means). The design doc stays at concept and interface level.
- Comments describe the hardware as it is: what it does and why. Never how the code came to be: earlier versions, alternatives that were tried, or why a coding style was chosen. Those belong in the commit message, the plan or this skill.

**Signals**
- `logic` only; never `wire` or `reg`.
- All signals declared at the top, grouped in order: constants, structs, state registers, combinational, submodule signals.
- Registers end in `_q`, their next-state values in `_d`.
- A name says whose signal it is. In a module with several stages or steps, the prefix is the stage (`ex_fault`, `wb_retire`) or the step (`req_*`, `resp_*`); a bare `hold`, `start` or `err` is not enough.
- Registers belong to the section whose logic computes them. A section with more than one register keeps them in one packed structure (`flight_q`, `flight_d`), and its `always_ff` sits directly after the `always_comb` that computes its `_d`, so logic, reset and update of a register are in one place. A register whose fields each follow one simple rule of their own needs no `_d`: write it directly in its `always_ff` (`request` in `sparecore_fetch.sv`). Keep `_q`/`_d` where one step of the logic builds on another, such as a queue that takes an entry out and puts one in during the same cycle. One `always_ff` for several sections only where they follow one common rule (the pipeline registers `ex_pipe`, `mem_pipe`, `wb_pipe` of the pipeline core, which have no `_d` either: each line is `if (!<stage>_hold) <stage>_pipe <= <handover>;`; the state machine of the simple core).
- Signals that travel together are one packed structure with a commented field list, with a `valid` field if it can be empty. Fill a structure with an assignment pattern that names every field (`'{valid: ..., pc: ...}`): a forgotten field is then an error.

**Layout**
- Lines are at most 120 characters (verible rule `line-length`, set in `.rules.verible_lint`). Comment paragraphs use the full width; a list item or a wrapped trailing comment continues with a hanging indent under its first word. Split a long statement where the split shows its structure (one operand group per line), not at the limit.
- Format by hand; there is no automatic formatter. (`verible-verilog-format` would undo the alignment below: it does not align `assign` statements or trailing comments.)
- Consecutive assignments form a table: the `=` or `<=` of every line in a group are in one column, and so are trailing comments. A blank line or a comment line ends a group.
- A chain of one-line `if`/`else if` statements is aligned the same way, conditions and assignments each in a column:
  ```systemverilog
  if      (redirect_i) next_pc <= redirect_pc_i;
  else if (req_new)    next_pc <= next_pc + 32'd4;
  ```
- Declarations align their types, names and trailing comments in columns, as do the named connections of an instance.
- A multi-line assignment pattern has one field per line, indented one step (4 spaces) from the line that opens it, with the values in one column; the closing `};` is level with the opening line:
  ```systemverilog
  assign id_to_ex = '{
      valid:     id_advance,
      pc:        id.pc,
      rs1_rdata: id_rs1_rdata,
      fault:     id.fetch_err || id_dec.illegal
  };
  ```

**Always blocks**
- `always_ff` for registers, `always_comb` for combinational logic; nothing else.
- `always_comb`: assign defaults at the top, then override in branches.

**Case statements**
- `unique case` always; never plain `case`, `casex` or `casez`.
- Always include a `default` branch.

```systemverilog
always_comb begin
  result = '0;                     // default
  unique case (op)
    ALU_ADD: result = a + b;
    ALU_SUB: result = a - b;
    default: result = '0;
  endcase
end
```

**Signed arithmetic**
```systemverilog
$signed(a) < $signed(b)             // signed comparison
$signed(a) >>> b[4:0]               // arithmetic right shift
{{24{byte_val[7]}}, byte_val}       // sign-extend 8 to 32 bits
{{20{instr[31]}}, instr[31:20]}     // sign-extend a 12-bit immediate
```

**Port connections**
- Named connections always: `.port(signal)`; never positional.
- An instance whose connections belong to more than one stage, port or source is split into groups, each headed by a comment in the style of the port lists, `// --- <stage>: <what> ---`. Clock and reset form a group of their own. The column of the signals stays the same across the whole instance. An instance that works within one stage (decoder, execute block) has no groups.
  ```systemverilog
  rv_regfile u_regfile (
      // --- Clock and reset ---
      .clk_i   (clk_i),
      .rst_ni  (rst_ni),
      // --- ID: read ports ---
      .raddr1_i(id_dec.rs1),
      .raddr2_i(id_dec.rs2),
      .rdata1_o(id_rf_rs1_rdata),
      .rdata2_o(id_rf_rs2_rdata),
      // --- WB: write port ---
      .we_i    (wb_rf_we),
      .waddr_i (wb_pipe.rd),
      .wdata_i (wb_rd_wdata)
  );
  ```
- A block with several inputs or outputs that describe one thing takes or gives them as one struct port (`result_o` of `sparecore_execute`, type `execute_result_t`; `instr_i` of `sparecore_retire_report`, type `retired_t`). The core fills an input struct in one aligned assignment pattern next to the instance. The type goes in `sparecore_pkg` when both cores use the block. In the core, the signal it connects to names the stage and what the struct is (`ex_result`), so `ex_result.jump_taken` reads as "computed in EX", unlike `ex_pipe.*` (the pipeline register, received by EX).
- Unused outputs: connected to a signal named `unused_*`, declared in the module (`logic unused_x;`). An empty `()` warns under `-Wall` (PINCONNECTEMPTY). Unused inputs: `'0`.

**Pipelines and handshakes**
- Add pipeline stages to split large combinational logic.
- Prefer adding a stage or FIFO over propagating back-pressure far upstream.
- On OBI, never assume a response latency; a response comes at the earliest one cycle after the request is granted.

**SVAs**
- Write assertions at the bottom of the module to check the assumptions correct operation relies on (for example OBI protocol rules on the module's ports).
- Verilator only.

## Lint

Run before every commit:

```bash
make lint
```

Fix all warnings. `-Wno-UNUSED` is the only suppression permitted.

## Common Mistakes

| Mistake | Fix |
|---------|-----|
| `always @(posedge clk)` | Use `always_ff @(posedge clk_i or negedge rst_ni)` |
| `always @(*)` | Use `always_comb` |
| `case` without `unique` | Use `unique case` |
| Missing `default` | Add `default: signal = '0;` |
| Signal declared mid-module | Move to the declaration block at the top |
| Positional port connection | Use named: `.port(signal)` |
| Latch inferred | Add a default assignment at the top of `always_comb` |
| Width mismatch silently truncates | Use explicit casts or intermediate signals |
| Reset named `rst_n_i` or `rst_n` | Use `rst_ni` |
| Short bare names such as `hold`, `start`, `err` in a module with stages | Prefix with the stage or step: `mem_hold`, `req_new`, `wb_data_err` |
| One-line header inside the module body | Box with the title on the left; one-line headers, title centered, only in the declarations |
| Assignments of a group not aligned | Align `=`/`<=` and trailing comments in columns |
| Comment that explains how the code came to be | Describe the hardware; history goes in the commit message |
| Assignment pattern that leaves out fields of a structure | Name every field, or start from `'0` and set fields one by one |

## After Writing RTL

1. Run lint; fix all errors and warnings.
2. Verify every port matches the design doc's interface table.
3. Add new files to the block's FuseSoC `.core` file.
4. Write or update the corresponding testbench (see the `hardware-testing` skill).
5. If a signal or register inside a core was renamed, update the hierarchical references to it in the program testbench: `grep -n "u_core\." dv/sv/tb_top.sv` (the pipe log reads the stages and the fetch unit this way). The build fails on a stale reference only when the profile that uses it is built.
6. A change that must not alter behaviour (renaming, restructuring, moving logic into a block) is checked against a reference run, as described in the `hardware-testing` skill.
