---
name: hardware-testing
description: Use when writing SystemVerilog unit testbenches or program-level tests for hardware verification in the sparecore project.
---

# Hardware Testing

## Overview

Two test layers exist in sparecore:

1. **SV unit testbenches**: one per RTL block, in `hw/ip/<block>/tb/tb_<block>.sv`.
2. **Program-running testbench**: one generic TB in `dv/` that loads an ELF, serves it through OBI memory models, watches stores to `tohost`, and ends with pass or fail (plus a cycle timeout). It runs `riscv-tests` and every other software test. The standard suites and Spike are the references; there is no homegrown golden model.

Both layers must pass before a block is complete.

## Layer 1: SV Unit Testbenches

### Testbench Template

**Critical**: always use `drv_*` intermediaries assigned with blocking `=` in the initial block, then register them onto the DUT inputs with `always_ff @(posedge clk)`. This avoids Verilator races where assignments in initial blocks arrive after the DUT has sampled at the posedge.

The example drives an OBI response channel for a block that is a manager on an OBI port.

```systemverilog
// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

`timescale 1ns/1ps
module tb_sparecore_<name>;

  localparam int CLK_PERIOD = 10; // ns

  // Clock
  logic clk = 0;
  always #(CLK_PERIOD/2) clk = ~clk;

  // Reset
  logic rst_n;

  // Driver intermediaries: driven with blocking = in the initial block
  logic        drv_gnt    = 1'b0;
  logic        drv_rvalid = 1'b0;
  logic [31:0] drv_rdata  = '0;

  // DUT inputs: registered on posedge
  logic        gnt;
  logic        rvalid;
  logic [31:0] rdata;

  always_ff @(posedge clk) begin
    gnt    <= drv_gnt;
    rvalid <= drv_rvalid;
    rdata  <= drv_rdata;
  end

  // DUT outputs
  logic        req;
  logic [31:0] addr;

  // DUT instantiation: always named connections
  sparecore_<name> u_dut (
    .clk_i         (clk),
    .rst_ni        (rst_n),
    .data_req_o    (req),
    .data_gnt_i    (gnt),
    .data_addr_o   (addr),
    .data_we_o     (),
    .data_be_o     (),
    .data_wdata_o  (),
    .data_rvalid_i (rvalid),
    .data_rdata_i  (rdata)
  );

  // Error counter
  integer num_errors = 0;

  // Check task
  task automatic check(
    input string       name,
    input logic [31:0] got,
    input logic [31:0] expected
  );
    if (got !== expected) begin
      $display("FAIL %s: got %08h expected %08h", name, got, expected);
      num_errors = num_errors + 1;
    end else
      $display("PASS %s", name);
  endtask

  initial begin
    // Reset
    rst_n = 0;
    repeat (4) @(posedge clk);
    rst_n = 1;
    @(posedge clk);

    // --- Test cases ---
    // Set drv_* with blocking =, then @(posedge clk) to advance,
    // then read DUT outputs (stable at/after the posedge).

    drv_gnt = 1'b1;
    @(posedge clk);
    // sample outputs here

    // Report
    if (num_errors == 0) $display("ALL TESTS PASSED");
    else                 $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end
endmodule
```

### Rules

- Your job is to discover implementation issues, not to confirm that the code runs.
- Layer 1 testing is more diligent than layer 2: debugging a failure inside a running program costs far more.
- Cover the main use cases with simple synthetic inputs first, then boundaries: zero, maximum, overflow, sign-extension edge cases.
- For OBI-facing blocks, test varied latency: grant in the same cycle as the request, grant delayed, response one cycle after grant, response delayed, back-to-back requests. Results must not depend on latency.
- Use `!==` (4-state inequality), never `!=`; it catches X and Z.
- Each test case is one `check()` call with a descriptive name.
- Always use the `drv_*` plus posedge-register pattern for DUT inputs.
- Use `$display` plus the `num_errors` counter for accumulated failures; `$fatal(1, ...)` at the end if any failed.
- Verilator only.

### Running

Each block's testbench is a FuseSoC target in the block's `.core` file. Do not write per-block Makefile rules by hand. The `make test-ip` aggregate runs every block's testbench; it discovers them from the `.core` files.

To add a block's testbench:

1. Add the TB source and a `tb` target (Verilator, top `tb_sparecore_<name>`) to `hw/ip/<block>/<block>.core`.
2. Confirm `make test-ip` picks it up.
3. Document the new test in `CLAUDE.md` if it adds a make target or changes usage.

Expected output: `ALL TESTS PASSED`.

## Layer 2: Program-running testbench

Lives in `dv/`. Its job is end-to-end correctness on real programs.

### Rules

- Software tests end by writing to `tohost`; the TB decodes the value to pass or fail and reports the failing test number.
- Every run has a cycle timeout so a hung core fails instead of hanging CI.
- The OBI memory model must support configurable latency, so the same program is run at several latencies.
- Do not modify tests to hide core bugs. A custom test environment may only omit features the core legitimately lacks (for example S-mode probes); each exclusion is documented with its reason.
- Use the same `drv_*` plus posedge-register pattern when the TB drives the DUT.

### Checking results

- `make test-smoke` is the quick end-to-end check; `make test-isa` runs the `riscv-tests` rv32ui suite.
- `make run` runs a single program, for example for debugging; waveforms (`.vcd`/`.fst`) go under `build/` and are never committed.
- For a quick pass/fail, look for `ALL TESTS PASSED` or the failing test's name in the TB output.

## Common Mistakes

| Mistake | Fix |
|---------|-----|
| `!=` instead of `!==` | Use `!==` to catch X/Z |
| Reading a combinational output right after changing an input, in the same time step | Advance with `@(posedge clk)` or wait `#1` before reading |
| Testing only the happy path | Always test boundary and negative cases |
| Testing only one memory latency | Run at several OBI latencies |
| Assigning DUT inputs directly with `<=` in an initial block | Use `drv_*` with `=` and register them |
| Hand-written Makefile rule for a block TB | Add a FuseSoC target in the `.core` file |
