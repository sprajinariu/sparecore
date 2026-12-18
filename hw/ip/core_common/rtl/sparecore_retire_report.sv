// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Builds the retire report of a core: one record per retired instruction, and one with trap = 1 when the core stops.
// Fields: docs/arch/core-simple.md section 3.
//
// Shared by both cores. The only state is the instruction count; the record is given out in the cycle in which the core
// signals retire_i or halt_i. instr_i describes the instruction that retires or halts; it and bus_rdata_i are ignored
// when both signals are 0.
module sparecore_retire_report
  import rv32i_pkg::*;
(
    // --- Clock and reset ---
    input logic clk_i,
    input logic rst_ni,  // active-low reset, asynchronous assertion

    // --- Event; at most one of the two is 1 ---
    input logic retire_i,  // the instruction retires
    input logic halt_i,    // the instruction stops the core

    // --- The instruction that retires or halts ---
    input sparecore_pkg::retired_t instr_i,

    // --- Load data as on the bus, in its byte lanes ---
    input logic [31:0] bus_rdata_i,

    // --- Retire report ---
    output sparecore_pkg::rvfi_t rvfi_o
);

  // ------------------------------------------------- state registers -------------------------------------------------
  logic [63:0] order_q;  // number of instructions retired so far

  // ------------------------------------------------ next-state values ------------------------------------------------
  logic [63:0] order_d;

  // -------------------------------------------------- combinational --------------------------------------------------
  logic [ 3:0] mem_mask;   // bytes accessed, relative to the byte address
  logic [31:0] mem_bytes;  // the same as a 32-bit bit mask

  assign order_d = retire_i ? order_q + 64'd1 : order_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) order_q <= '0;
    else order_q <= order_d;
  end

  always_comb begin
    mem_mask = 4'b0000;
    unique case (instr_i.mem_size)
      MEM_B:   mem_mask = 4'b0001;
      MEM_H:   mem_mask = 4'b0011;
      MEM_W:   mem_mask = 4'b1111;
      default: mem_mask = 4'b0000;
    endcase
  end

  assign mem_bytes = {{8{mem_mask[3]}}, {8{mem_mask[2]}}, {8{mem_mask[1]}}, {8{mem_mask[0]}}};

  // The halt record carries only the instruction's identity: no register write and no memory access.
  always_comb begin
    rvfi_o = '0;
    if (retire_i) begin
      rvfi_o.valid     = 1'b1;
      rvfi_o.order     = order_q;
      rvfi_o.insn      = instr_i.insn;
      rvfi_o.pc_rdata  = instr_i.pc;
      rvfi_o.pc_wdata  = instr_i.next_pc;
      rvfi_o.rs1_addr  = instr_i.rs1;
      rvfi_o.rs2_addr  = instr_i.rs2;
      rvfi_o.rs1_rdata = instr_i.rs1_rdata;
      rvfi_o.rs2_rdata = instr_i.rs2_rdata;
      rvfi_o.rd_addr   = instr_i.rd;
      rvfi_o.rd_wdata  = (instr_i.rd != 5'd0) ? instr_i.rd_wdata : '0;
      if (instr_i.is_load || instr_i.is_store) begin
        rvfi_o.mem_addr = instr_i.mem_addr;
      end
      if (instr_i.is_load) begin
        rvfi_o.mem_rmask = mem_mask;
        rvfi_o.mem_rdata = (bus_rdata_i >> {instr_i.mem_addr[1:0], 3'b000}) & mem_bytes;
      end
      if (instr_i.is_store) begin
        rvfi_o.mem_wmask = mem_mask;
        rvfi_o.mem_wdata = instr_i.rs2_rdata & mem_bytes;
      end
    end else if (halt_i) begin
      rvfi_o.valid    = 1'b1;
      rvfi_o.trap     = 1'b1;
      rvfi_o.order    = order_q;
      rvfi_o.insn     = instr_i.insn;
      rvfi_o.pc_rdata = instr_i.pc;
    end
  end

  // ===================================================================================================================
  // Assertions
  // ===================================================================================================================
  a_retire_or_halt :
  assert property (@(posedge clk_i) !(retire_i && halt_i));

endmodule
