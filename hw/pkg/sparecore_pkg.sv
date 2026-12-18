// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Project-wide constants and the structures that the blocks shared by both cores give out.
package sparecore_pkg;
  import rv32i_pkg::mem_size_e;

  // Memory map: one RAM region, the core boots at its base.
  localparam logic [31:0] MEM_BASE  = 32'h8000_0000;
  localparam logic [31:0] MEM_SIZE  = 32'h0010_0000;
  localparam logic [31:0] BOOT_ADDR = MEM_BASE;

  // Retire report, one record per retired instruction (RVFI field names). Field meanings: docs/arch/core-simple.md
  // section 3.
  typedef struct packed {
    logic        valid;
    logic [63:0] order;
    logic [31:0] insn;
    logic        trap;
    logic [31:0] pc_rdata;
    logic [31:0] pc_wdata;
    logic [4:0]  rs1_addr;
    logic [4:0]  rs2_addr;
    logic [31:0] rs1_rdata;
    logic [31:0] rs2_rdata;
    logic [4:0]  rd_addr;
    logic [31:0] rd_wdata;
    logic [31:0] mem_addr;
    logic [3:0]  mem_rmask;
    logic [3:0]  mem_wmask;
    logic [31:0] mem_rdata;
    logic [31:0] mem_wdata;
  } rvfi_t;

  // An instruction as the retire report describes it (sparecore_retire_report). Each core fills it from the place where
  // the instruction retires: WB in the pipeline core, EXEC or MEM_WAIT in the simple core.
  typedef struct packed {
    logic [31:0] insn;       // 0 if the fetch failed
    logic [31:0] pc;
    logic [31:0] next_pc;    // address of the instruction that executes next
    // Registers; a number is 0 if the instruction does not use that register
    logic [4:0]  rs1;
    logic [4:0]  rs2;
    logic [31:0] rs1_rdata;  // the values the instruction computed with
    logic [31:0] rs2_rdata;  // also the data of a store
    logic [4:0]  rd;
    logic [31:0] rd_wdata;   // value written to rd
    // Memory access
    logic        is_load;
    logic        is_store;
    mem_size_e   mem_size;
    logic [31:0] mem_addr;   // byte address
  } retired_t;

  // Result of the execute step (sparecore_execute), for the instruction it was given
  typedef struct packed {
    logic [31:0] alu;          // ALU result; for a load or store its byte address
    logic [31:0] pc_plus4;     // address of the next instruction in memory
    logic        jump_taken;   // jal, jalr, or a branch whose condition holds
    logic [31:0] jump_target;  // meaningful only if jump_taken is 1
    logic        misaligned;   // load or store address, or target of a taken jump
  } execute_result_t;

endpackage
