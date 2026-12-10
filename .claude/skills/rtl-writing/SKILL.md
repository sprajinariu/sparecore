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
- OBI ports use a bundle prefix (`instr_*`, `data_*`) and the OBI signal names: `<prefix>_req_o`, `<prefix>_gnt_i`, `<prefix>_addr_o`, `<prefix>_we_o`, `<prefix>_be_o`, `<prefix>_wdata_o`, `<prefix>_rvalid_i`, `<prefix>_rdata_i`.

```systemverilog
// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

module sparecore_<name> #(
    parameter int unsigned EXAMPLE_PARAM = 4
) (
    // --- Clock and reset ---
    input  logic        clk_i,
    input  logic        rst_ni,          // active-low reset

    // --- OBI data port (manager side) ---
    output logic        data_req_o,
    input  logic        data_gnt_i,
    output logic [31:0] data_addr_o,
    output logic        data_we_o,
    output logic [3:0]  data_be_o,
    output logic [31:0] data_wdata_o,
    input  logic        data_rvalid_i,
    input  logic [31:0] data_rdata_i
);
  import sparecore_pkg::*;

  // Constants
  localparam int unsigned DEPTH = 4;

  // State registers (driven by always_ff)
  logic [31:0] state_q;

  // Combinational signals (driven by always_comb / assign)
  logic [31:0] state_d;

  // Submodule interface signals
  logic [31:0] sub_result;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) state_q <= '0;
    else         state_q <= state_d;
  end

  always_comb begin
    state_d = state_q;     // default
    // ...
  end

  // SVAs at the bottom (Verilator only)

endmodule
```

## Key Rules

**Style**
- Write decoupled code where possible, for reuse and maintainability.
- Comments carry the RTL-level detail (why a register exists, what a state means). The design doc stays at concept and interface level.

**Signals**
- `logic` only; never `wire` or `reg`.
- All signals declared at the top, grouped in order: constants, structs, state registers, combinational, submodule signals.
- Registers end in `_q`, their next-state values in `_d`.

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
- Unused outputs: `()`. Unused inputs: `'0`.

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

## After Writing RTL

1. Run lint; fix all errors and warnings.
2. Verify every port matches the design doc's interface table.
3. Add new files to the block's FuseSoC `.core` file.
4. Write or update the corresponding testbench (see the `hardware-testing` skill).
