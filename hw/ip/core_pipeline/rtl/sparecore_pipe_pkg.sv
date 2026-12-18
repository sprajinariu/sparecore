// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Types of the pipeline core: what each stage works on, and the forwarding selection.
//
// One structure per stage. Common to all of them:
//   valid  the stage holds an instruction. 0 is a bubble: all other fields are then meaningless and must not be used.
//   pc     address of the instruction
//   insn   the instruction word, kept for the retire report
//   seq    sequence tag, for tracing in simulation only (see id_seq in the core)
package sparecore_pipe_pkg;
  import rv32i_pkg::*;

  // ID: the instruction that the fetch unit presents. There is no register in front of ID, so this structure is never
  // stored.
  typedef struct packed {
    logic        valid;
    logic [31:0] pc;
    logic [31:0] insn;       // 0 if fetch_err
    logic        fetch_err;  // the fetch response carried err
  } id_stage_t;

  // EX: the decoded instruction and the registers it read in ID
  typedef struct packed {
    logic        valid;
    logic [31:0] seq;
    logic [31:0] pc;
    logic [31:0] insn;
    decoded_t    dec;
    logic [31:0] rs1_rdata;  // before forwarding
    logic [31:0] rs2_rdata;
    logic        fault;      // found in ID: failed fetch or illegal instruction
  } ex_stage_t;

  // MEM and WB: the executed instruction. Both stages need the same fields. An instruction with fault = 1 has rd_we,
  // is_load and is_store cleared, so it writes no register and accesses no memory on its way to WB.
  typedef struct packed {
    logic        valid;
    logic [31:0] seq;
    logic [31:0] pc;
    logic [31:0] insn;
    logic [31:0] next_pc;       // address of the instruction that executes next
    // Sources: numbers and the values EX computed with
    logic [4:0]  rs1;
    logic [4:0]  rs2;
    logic [31:0] rs1_rdata;
    logic [31:0] rs2_rdata;     // also the data of a store
    // Destination
    logic [4:0]  rd;
    logic        rd_we;
    logic [31:0] result;        // value for rd; for a load or store its byte address
    // Memory access
    logic        is_load;
    logic        is_store;
    mem_size_e   mem_size;
    logic        mem_unsigned;
    // Found in ID or EX: must not execute, halts the core when it reaches WB
    logic        fault;
  } mem_wb_stage_t;

  // Where an operand in EX is taken from (see docs/arch/blocks/hazard.md section 3).
  typedef enum logic [1:0] {
    FWD_NONE,  // the value read from the register file in ID
    FWD_MEM,   // the result of the instruction in MEM
    FWD_WB     // the value the instruction in WB writes to its register
  } fwd_sel_e;

endpackage
