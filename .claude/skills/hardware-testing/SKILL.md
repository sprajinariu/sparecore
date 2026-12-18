---
name: hardware-testing
description: Use when writing SystemVerilog unit testbenches or program-level tests for hardware verification in the sparecore project.
---

# Hardware Testing

## Overview

Two test layers exist in sparecore:

1. **SV unit testbenches**: one per RTL block, in `hw/ip/<block>/tb/tb_<module>.sv`.
2. **Program-running testbench**: one generic TB in `dv/` that loads a hex image of the ELF, serves it through OBI memory models, watches stores to `tohost`, and ends with pass or fail (plus a cycle timeout). It runs `riscv-tests` and every other software test. The standard suites and Spike are the references; there is no homegrown golden model.

Both layers must pass before a block is complete.

## Layer 1: SV Unit Testbenches

### Testbench Template

**Critical**: for clocked DUT inputs, use `drv_*` intermediaries assigned with blocking `=` in the initial block, then register them onto the DUT inputs with `always_ff @(posedge clk)`. This avoids Verilator races where assignments in initial blocks arrive after the DUT has sampled at the posedge. See "Race-free stimulus" below for the full set of patterns and when to use each.

The example drives an OBI response channel for a block that is a manager on an OBI port.

```systemverilog
// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

`timescale 1ns/1ps
module tb_<module>;

  localparam int CLK_PERIOD = 10; // ns

  // Clock
  logic clk = 0;
  always #(CLK_PERIOD/2) clk = ~clk;

  // Reset, released through a register like every other input
  logic drv_rst_n = 1'b0;
  logic rst_n     = 1'b0;
  always_ff @(posedge clk) rst_n <= drv_rst_n;

  // Driver intermediaries: driven with blocking = in the initial block.
  // Initialised, so the registered DUT inputs are never X after the first edge.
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

  // Advance to just after the next posedge: drv_* changes and output checks
  // then never fall on a clock edge.
  task automatic tick;
    @(posedge clk);
    #1;
  endtask

  initial begin
    // Reset
    repeat (4) tick;
    drv_rst_n = 1'b1;
    tick;  // rst_n rises at this edge
    tick;

    // --- Test cases ---
    // Set drv_* with blocking =, then tick: the DUT sees the new value from
    // the next edge on. Read DUT outputs after a tick.

    drv_gnt = 1'b1;
    tick;  // gnt is 1 from here
    // sample outputs here

    // Report
    if (num_errors == 0) $display("ALL TESTS PASSED");
    else                 $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end
endmodule
```

### Race-free stimulus

In Verilator, an initial block that wakes on `@(posedge clk)` runs in the same time step as every `always_ff` on that edge, in no fixed order. A value it writes at the edge may or may not be seen by the DUT at that edge. The testbenches use these patterns to remove the race:

| DUT | Pattern | Used in |
|---|---|---|
| Combinational (no clock) | `drv_*` feed the DUT inputs directly; drive, wait `#1`, check | `tb_rv_alu`, `tb_rv_branch_cmp`, `tb_rv_decoder`, `tb_rv_lsu_align`, `tb_sparecore_execute` |
| Clocked | `drv_*`, initialised at declaration, registered onto the DUT inputs by `always_ff @(posedge clk)`; advance with `tick` (`@(posedge clk); #1;`) | `tb_rv_regfile`, `tb_sparecore_retire_report` |
| Clocked, with other processes reacting to reset (memory model, monitors) | Reset released through a register too: `drv_rst_n` set in the initial block, `always_ff @(posedge clk) rst_n <= drv_rst_n;` | `tb_top` |
| Clocked, `tb_obi_mem_model` | Reset driven directly by the initial block. Acceptable there because the first check waits two edges plus `#1`; new TBs should use the registered release above | `tb_obi_mem_model` |

- Initialise every `drv_*` where it is declared (`logic drv_we = 1'b0;`), so the registered DUT inputs hold known values from the first edge and no X enters the DUT.
- Use `tick` whenever the initial block changes `drv_*` and checks outputs cycle by cycle. After `#1` the edge's updates have settled: changing `drv_*` cannot race the registering `always_ff`, and outputs read are those of the cycle that just started. A registered input reaches the DUT at the edge after the `drv_*` change: one cycle of latency to count in expected timing.
- A bare `@(posedge clk)` before changing `drv_*` is enough only where it does not matter whether the change lands at this edge or the next, for example reset release followed by `wait (rst_n)`.
- Asserting the asynchronous reset directly (`rst_n = 0; #1; check`) is fine away from an edge, to test that reset acts without a clock.

### Rules

- Your job is to discover implementation issues, not to confirm that the code runs.
- Layer 1 testing is more diligent than layer 2: debugging a failure inside a running program costs far more.
- Cover the main use cases with simple synthetic inputs first, then boundaries: zero, maximum, overflow, sign-extension edge cases.
- For OBI-facing blocks, test varied latency: grant in the same cycle as the request, grant delayed, response one cycle after grant, response delayed, back-to-back requests. Results must not depend on latency.
- Use `!==` (4-state inequality), never `!=`; it catches X and Z.
- Each test case is one `check()` call with a descriptive name.
- Use the `drv_*` plus posedge-register pattern for clocked DUT inputs.
- Use `$display` plus the `num_errors` counter for accumulated failures; `$fatal(1, ...)` at the end if any failed.
- Verilator only.
- Check a new testbench by planting bugs. Copy the module to a scratch directory, change one line at a time (a wrong select, a dropped condition, an off-by-one), build the testbench against the copy, and confirm it fails. Every mutation that still passes is a missing test case, or an equivalent change that is noted as such. Report the count: "caught 18 of 19".

### Running

Each block's testbench is a FuseSoC target in the block's `.core` file. Do not write per-block Makefile rules by hand. The `make test-ip` aggregate runs every block's testbench; it discovers them from the `.core` files.

To add a block's testbench:

1. Add the TB source and a `sim_<module>` target (Verilator, top `tb_<module>`) to `hw/ip/<block>/<block>.core`; `make test-ip` runs every target whose name starts with `sim_`.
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

### Checking a change that must not alter behaviour

A rename, a restructuring or logic moved into a block must leave every run unchanged, cycle for cycle. Before the change, record a reference; after it, record again and compare:

1. For each profile (`simple`, `stall`, `fwd`): `make sim-build CFG=<p>`, then run every program (`build/sw/*/*.elf`) with `py/run_tests.py` at `--mem-lat fixed` and at `--mem-lat random --seeds 5`, with `--trace-dir` and, for `stall` and `fwd`, `--pipe-dir`. Keep the `CYCLES` and result line of every log.
2. Keep the reference outside the repo (the session scratch directory); it is several hundred MB.
3. After the change, repeat into a second directory and compare: retire traces, pipe logs and the `CYCLES` lines must be identical (`diff -r`, `cmp`). Identical pipe logs show that every instruction was in the same stage in every cycle, not only that the results agree.

Report the number of runs compared, for example "1,116 runs, traces, pipe logs and cycle counts identical".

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
