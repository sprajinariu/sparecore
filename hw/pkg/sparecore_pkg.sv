// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Project-wide constants and the retire-report structure.
package sparecore_pkg;

  // Memory map: one RAM region, the core boots at its base.
  localparam logic [31:0] MEM_BASE  = 32'h8000_0000;
  localparam logic [31:0] MEM_SIZE  = 32'h0010_0000;
  localparam logic [31:0] BOOT_ADDR = MEM_BASE;

  // Retire report, one record per retired instruction (RVFI field names).
  // Field meanings: docs/arch/core-simple.md section 3.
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

endpackage
