// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Unit test of the retire report. Every check compares the whole record, so a field that should be 0 and is not shows
// up too.
`timescale 1ns / 1ps
module tb_sparecore_retire_report;
  import rv32i_pkg::*;
  import sparecore_pkg::*;

  localparam int CLK_PERIOD = 10;

  // All inputs that describe the instruction
  typedef struct packed {
    logic        retire;
    logic        halt;
    logic [31:0] insn;
    logic [31:0] pc;
    logic [31:0] next_pc;
    logic [4:0]  rs1_addr;
    logic [4:0]  rs2_addr;
    logic [31:0] rs1_rdata;
    logic [31:0] rs2_rdata;
    logic [4:0]  rd_addr;
    logic [31:0] rd_wdata;
    logic        is_load;
    logic        is_store;
    mem_size_e   mem_size;
    logic [31:0] mem_addr;
    logic [31:0] bus_rdata;
  } stim_t;

  logic clk = 0;
  always #(CLK_PERIOD / 2) clk = ~clk;

  // Driver intermediaries, set with blocking = and registered onto DUT inputs
  logic  drv_rst_n = 1'b0;
  stim_t drv = '0;

  logic  rst_n = 1'b0;
  stim_t in = '0;

  always_ff @(posedge clk) begin
    rst_n <= drv_rst_n;
    in    <= drv;
  end

  rvfi_t rvfi;
  rvfi_t exp;

  retired_t in_instr;

  assign in_instr = '{
      insn:      in.insn,
      pc:        in.pc,
      next_pc:   in.next_pc,
      rs1:       in.rs1_addr,
      rs2:       in.rs2_addr,
      rs1_rdata: in.rs1_rdata,
      rs2_rdata: in.rs2_rdata,
      rd:        in.rd_addr,
      rd_wdata:  in.rd_wdata,
      is_load:   in.is_load,
      is_store:  in.is_store,
      mem_size:  in.mem_size,
      mem_addr:  in.mem_addr
  };

  sparecore_retire_report u_dut (
      .clk_i      (clk),
      .rst_ni     (rst_n),
      .retire_i   (in.retire),
      .halt_i     (in.halt),
      .instr_i    (in_instr),
      .bus_rdata_i(in.bus_rdata),
      .rvfi_o     (rvfi)
  );

  integer num_errors = 0;

  task automatic check(input string name, input rvfi_t got, input rvfi_t expected);
    if (got !== expected) begin
      $display("FAIL %s:\n  got      %p\n  expected %p", name, got, expected);
      num_errors = num_errors + 1;
    end else $display("PASS %s", name);
  endtask

  // Advance to just after the next posedge: the DUT then sees drv, and the record is the one of the cycle that has just
  // started.
  task automatic tick;
    @(posedge clk);
    #1;
  endtask

  // Inputs that are all different and not 0, with no event and no memory access
  task automatic fill;
    drv           = '0;
    drv.insn      = 32'h1111_0001;
    drv.pc        = 32'h8000_0010;
    drv.next_pc   = 32'h8000_0200;
    drv.rs1_addr  = 5'd3;
    drv.rs2_addr  = 5'd4;
    drv.rs1_rdata = 32'h3333_0003;
    drv.rs2_rdata = 32'h89ab_cdef;
    drv.rd_addr   = 5'd5;
    drv.rd_wdata  = 32'h5555_0005;
    drv.mem_size  = MEM_W;
    drv.mem_addr  = 32'h8000_1000;
    drv.bus_rdata = 32'h7654_3210;
  endtask

  // The record of a retired instruction as set by fill, without a memory access
  task automatic expect_retire(input logic [63:0] order);
    exp           = '0;
    exp.valid     = 1'b1;
    exp.order     = order;
    exp.insn      = 32'h1111_0001;
    exp.pc_rdata  = 32'h8000_0010;
    exp.pc_wdata  = 32'h8000_0200;
    exp.rs1_addr  = 5'd3;
    exp.rs2_addr  = 5'd4;
    exp.rs1_rdata = 32'h3333_0003;
    exp.rs2_rdata = 32'h89ab_cdef;
    exp.rd_addr   = 5'd5;
    exp.rd_wdata  = 32'h5555_0005;
  endtask

  logic [63:0] order = '0;  // number of records with retire seen so far

  // One load or store of the given size at the given offset in its word
  task automatic access(input string name, input logic is_store, input mem_size_e size,
                        input logic [1:0] offset, input logic [3:0] exp_mask,
                        input logic [31:0] exp_data);
    fill;
    drv.retire   = 1'b1;
    drv.is_load  = !is_store;
    drv.is_store = is_store;
    drv.mem_size = size;
    drv.mem_addr = 32'h8000_1000 + 32'(offset);
    tick;
    expect_retire(order);
    exp.mem_addr = 32'h8000_1000 + 32'(offset);
    if (is_store) begin
      exp.mem_wmask = exp_mask;
      exp.mem_wdata = exp_data;
    end else begin
      exp.mem_rmask = exp_mask;
      exp.mem_rdata = exp_data;
    end
    check(name, rvfi, exp);
    order = order + 64'd1;
  endtask

  initial begin
    repeat (4) tick;
    drv_rst_n = 1'b1;
    tick;

    // No event: no record, whatever the other inputs are
    fill;
    drv.is_load = 1'b1;
    tick;
    check("idle", rvfi, '0);

    // Instruction without a memory access; the size and address inputs are ignored
    fill;
    drv.retire = 1'b1;
    tick;
    expect_retire(order);
    check("retire", rvfi, exp);
    order = order + 64'd1;

    // The next one in the next cycle has the next number
    tick;
    expect_retire(order);
    check("retire again", rvfi, exp);
    order = order + 64'd1;

    // Cycles without an event do not count
    drv.retire = 1'b0;
    repeat (3) tick;
    check("idle after retire", rvfi, '0);

    // Without a destination register the value is reported as 0
    fill;
    drv.retire  = 1'b1;
    drv.rd_addr = 5'd0;
    tick;
    expect_retire(order);
    exp.rd_addr  = 5'd0;
    exp.rd_wdata = '0;
    check("rd x0", rvfi, exp);
    order = order + 64'd1;

    // Loads: the bytes read move down to bit 0, the others are 0
    access("load byte 0", 1'b0, MEM_B, 2'd0, 4'b0001, 32'h0000_0010);
    access("load byte 1", 1'b0, MEM_B, 2'd1, 4'b0001, 32'h0000_0032);
    access("load byte 2", 1'b0, MEM_B, 2'd2, 4'b0001, 32'h0000_0054);
    access("load byte 3", 1'b0, MEM_B, 2'd3, 4'b0001, 32'h0000_0076);
    access("load half 0", 1'b0, MEM_H, 2'd0, 4'b0011, 32'h0000_3210);
    access("load half 2", 1'b0, MEM_H, 2'd2, 4'b0011, 32'h0000_7654);
    access("load word", 1'b0, MEM_W, 2'd0, 4'b1111, 32'h7654_3210);

    // Stores: the bytes come from rs2 and are not moved
    access("store byte 0", 1'b1, MEM_B, 2'd0, 4'b0001, 32'h0000_00ef);
    access("store byte 3", 1'b1, MEM_B, 2'd3, 4'b0001, 32'h0000_00ef);
    access("store half 0", 1'b1, MEM_H, 2'd0, 4'b0011, 32'h0000_cdef);
    access("store half 2", 1'b1, MEM_H, 2'd2, 4'b0011, 32'h0000_cdef);
    access("store word", 1'b1, MEM_W, 2'd0, 4'b1111, 32'h89ab_cdef);

    // Halt: only the identity, also for a load. The halt record takes the next number but does not count, so a second
    // one has the same number.
    fill;
    drv.halt    = 1'b1;
    drv.is_load = 1'b1;
    tick;
    exp          = '0;
    exp.valid    = 1'b1;
    exp.trap     = 1'b1;
    exp.order    = order;
    exp.insn     = 32'h1111_0001;
    exp.pc_rdata = 32'h8000_0010;
    check("halt", rvfi, exp);
    tick;
    check("halt does not count", rvfi, exp);

    // Reset sets the count back to 0
    fill;
    drv_rst_n = 1'b0;
    repeat (2) tick;
    drv_rst_n = 1'b1;
    tick;
    drv.retire = 1'b1;
    tick;
    expect_retire(64'd0);
    check("count after reset", rvfi, exp);

    if (num_errors == 0) $display("ALL TESTS PASSED");
    else $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end
endmodule
