// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Program testbench: runs one program on the core and reports its result
// (docs/arch/test-flow.md). The core and the OBI memory model are connected
// port to port; the testbench drives clock and reset and watches the data
// port and the retire report.
//
// Plusargs (test-flow.md section 3.1):
//   +HEX=<file>      memory image, required (loaded by obi_mem_model)
//   +TOHOST=<addr>   address of tohost, hex without 0x, required
//   +TRACE=<file>    write the retire trace to this file
//   +TIMEOUT=<n>     cycles after reset release before a timeout (1000000)
//   +MEM_LAT, +MEM_SEED  memory latency mode and seed (read by obi_mem_model)
//
// End of run, first of (test-flow.md sections 4 and 5):
//   - tohost: memory grants a write on the data port to the word of +TOHOST.
//     The value is captured; the run ends at the next retirement, which is
//     the store itself, so the store is the last trace line.
//   - trap: the core reports a retirement with trap set (no trace line).
//   - timeout: +TIMEOUT cycles pass.
// Then exactly one result line (test-flow.md section 3.2), $finish on
// TEST PASS and $fatal on every failure.
`timescale 1ns / 1ps
module tb_top;
  import sparecore_pkg::*;

  localparam int CLK_PERIOD = 10;  // ns
  localparam int RESET_CYCLES = 4;
  localparam longint TIMEOUT_DEFAULT = 1000000;

  // ----------------------------------------------------------- clock, reset
  logic clk = 1'b0;
  always #(CLK_PERIOD / 2) clk = ~clk;

  // Reset is released through a register: the initial block sets drv_rst_n,
  // the rising edge copies it to rst_n. Every block then sees the release at
  // the same edge, with no race between the initial block and the memory
  // model, which grants combinationally on req.
  logic drv_rst_n = 1'b0;
  logic rst_n = 1'b0;
  always_ff @(posedge clk) rst_n <= drv_rst_n;

  // ------------------------------------------------------------ core, memory
  obi_if instr_obi (
      .clk_i (clk),
      .rst_ni(rst_n)
  );
  obi_if data_obi (
      .clk_i (clk),
      .rst_ni(rst_n)
  );
  rvfi_t rvfi;

  sparecore_core_simple #(
      .BOOT_ADDR(BOOT_ADDR)
  ) u_core (
      .clk_i    (clk),
      .rst_ni   (rst_n),
      .instr_obi(instr_obi),
      .data_obi (data_obi),
      .rvfi_o   (rvfi)
  );

  obi_mem_model #(
      .BASE(MEM_BASE),
      .SIZE(MEM_SIZE)
  ) u_mem (
      .clk_i    (clk),
      .rst_ni   (rst_n),
      .instr_obi(instr_obi),
      .data_obi (data_obi)
  );

  // ---------------------------------------------------------------- state
  string       hex_file;
  string       trace_file;
  int          trace_fd = 0;
  logic [31:0] tohost_addr;
  longint      timeout;

  longint      cycle = 0;  // cycles since reset release, counting from 0
  logic [31:0] last_pc = '0;  // address of the last retired instruction
  bit          tohost_seen = 1'b0;
  logic [31:0] tohost_val = '0;
  longint      tohost_cycle = 0;
  bit          done = 1'b0;

  // ------------------------------------------------------- load_mem, run_sim
  initial begin
    if (!$value$plusargs("HEX=%s", hex_file)) begin
      $fatal(1, "tb_top: +HEX=<file> is required (memory image from objcopy -O verilog)");
    end
    if (!$value$plusargs("TOHOST=%h", tohost_addr)) begin
      $fatal(1, "tb_top: +TOHOST=<addr> is required (address of tohost, hex without 0x)");
    end
    timeout = TIMEOUT_DEFAULT;
    void'($value$plusargs("TIMEOUT=%d", timeout));
    if ($value$plusargs("TRACE=%s", trace_file)) begin
      trace_fd = $fopen(trace_file, "w");
      if (trace_fd == 0) $fatal(1, "tb_top: cannot open +TRACE file '%s'", trace_file);
    end

    // The memory model loads +HEX itself, in its own initial block.
    $display("[load_mem] %s", hex_file);

    repeat (RESET_CYCLES) @(posedge clk);
    drv_rst_n = 1'b1;
    wait (rst_n);
    $display("[run_sim] reset released, pc=%08h", BOOT_ADDR);
  end

  // ------------------------------------------------------------------ trace
  // One line per retired instruction (test-flow.md section 3.3):
  //   <order> <pc> <insn> [x<rd>=<value>] [mem <r|w> <addr> <data>]
  function automatic string trace_line(input rvfi_t r);
    string s;
    s = $sformatf("%0d %08h %08h", r.order, r.pc_rdata, r.insn);
    if (r.rd_addr != 5'd0) s = {s, $sformatf(" x%0d=%08h", r.rd_addr, r.rd_wdata)};
    if (r.mem_wmask != 4'b0000) begin
      s = {s, $sformatf(" mem w %08h %08h", r.mem_addr, r.mem_wdata)};
    end else if (r.mem_rmask != 4'b0000) begin
      s = {s, $sformatf(" mem r %08h %08h", r.mem_addr, r.mem_rdata)};
    end
    return s;
  endfunction

  // ----------------------------------------------------------------- report
  // Prints the result line, closes the trace and ends the simulation with the
  // matching exit status.
  task automatic report(input string result);
    done = 1'b1;
    $display("%s", result);
    if (trace_fd != 0) $fclose(trace_fd);
    if (result == "TEST PASS") $finish;
    else $fatal(1, "tb_top: run failed");
  endtask

  // ---------------------------------------------------------------- end_sim
  // Sampled at each rising edge after reset release: the values seen are
  // those of the cycle that just ended, numbered by cycle.
  always @(posedge clk) begin
    if (rst_n && !done) begin
      if (rvfi.valid && rvfi.trap) begin
        // The halt record: the instruction did not retire, no trace line.
        $display("[end_sim] trap at cycle %0d", cycle);
        report($sformatf("TEST FAIL trap pc=%08h insn=%08h", rvfi.pc_rdata, rvfi.insn));
      end else if (rvfi.valid) begin
        if (trace_fd != 0) $fdisplay(trace_fd, "%s", trace_line(rvfi));
        last_pc = rvfi.pc_rdata;
        // A retirement after the tohost write was granted: the store itself.
        if (tohost_seen) begin
          $display("[end_sim] tohost write %08h at cycle %0d", tohost_val, tohost_cycle);
          if (tohost_val == 32'd1) report("TEST PASS");
          else report($sformatf("TEST FAIL test %0d", tohost_val >> 1));
        end
      end

      // A write granted to the word of tohost (the core sends word-aligned
      // addresses). Only the first one counts.
      if (!done && !tohost_seen && data_obi.req && data_obi.gnt && data_obi.we &&
          data_obi.addr[31:2] == tohost_addr[31:2]) begin
        tohost_seen  = 1'b1;
        tohost_val   = data_obi.wdata;
        tohost_cycle = cycle;
      end

      cycle = cycle + 1;
      if (!done && cycle >= timeout) begin
        $display("[end_sim] timeout at cycle %0d", cycle);
        report($sformatf("TEST FAIL timeout pc=%08h", last_pc));
      end
    end
  end

endmodule
