// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Hazard unit: decides whether the instruction in ID must wait and from which stage the instruction in EX takes each
// operand. Purely combinational, works on register numbers only. Contract: docs/arch/blocks/hazard.md, decision tables
// S1-S9 (stall) and F1-F4 (forwarding).
module   sparecore_hazard
  import sparecore_pipe_pkg::*;
#(
    parameter bit FORWARDING = 1'b1
) (
    // --- Instruction in ID ---
    input logic       id_valid_i,
    input logic [4:0] id_rs1_i,    // 0 = not used
    input logic [4:0] id_rs2_i,    // 0 = not used

    // --- Instruction in EX ---
    input logic       ex_valid_i,
    input logic       ex_rd_we_i,
    input logic [4:0] ex_rd_i,
    input logic       ex_late_i,   // result known only in WB (a load)
    input logic [4:0] ex_rs1_i,    // 0 = not used
    input logic [4:0] ex_rs2_i,    // 0 = not used

    // --- Instruction in MEM ---
    input logic       mem_valid_i,
    input logic       mem_rd_we_i,
    input logic [4:0] mem_rd_i,

    // --- Instruction in WB ---
    input logic       wb_valid_i,
    input logic       wb_rd_we_i,
    input logic [4:0] wb_rd_i,

    // --- Decisions ---
    output logic     stall_id_o,  // hold ID, insert a bubble into EX
    output fwd_sel_e fwd_rs1_o,   // source of the rs1 value in EX
    output fwd_sel_e fwd_rs2_o    // source of the rs2 value in EX
);

  // A match: the instruction in stage <producer> writes the register that <source> of the consuming instruction reads.
  // Named <consumer>_<source>_match_<producer>.

  // Consumer in ID, producer in EX or MEM (stall decision)
  logic id_rs1_match_ex;
  logic id_rs1_match_mem;
  logic id_rs2_match_ex;
  logic id_rs2_match_mem;
  // Consumer in EX, producer in MEM or WB (forwarding decision)
  logic ex_rs1_match_mem;
  logic ex_rs1_match_wb;
  logic ex_rs2_match_mem;
  logic ex_rs2_match_wb;

  // Register 0 never matches: it covers both x0 as a destination and "source not used".
  function automatic logic is_match(input logic valid, input logic rd_we, input logic [4:0] rd,
                                    input logic [4:0] rs);
    return valid && rd_we && (rd != 5'd0) && (rd == rs);
  endfunction

  assign id_rs1_match_ex  = is_match(ex_valid_i, ex_rd_we_i, ex_rd_i, id_rs1_i);
  assign id_rs1_match_mem = is_match(mem_valid_i, mem_rd_we_i, mem_rd_i, id_rs1_i);
  assign id_rs2_match_ex  = is_match(ex_valid_i, ex_rd_we_i, ex_rd_i, id_rs2_i);
  assign id_rs2_match_mem = is_match(mem_valid_i, mem_rd_we_i, mem_rd_i, id_rs2_i);

  assign ex_rs1_match_mem = is_match(mem_valid_i, mem_rd_we_i, mem_rd_i, ex_rs1_i);
  assign ex_rs1_match_wb  = is_match(wb_valid_i, wb_rd_we_i, wb_rd_i, ex_rs1_i);
  assign ex_rs2_match_mem = is_match(mem_valid_i, mem_rd_we_i, mem_rd_i, ex_rs2_i);
  assign ex_rs2_match_wb  = is_match(wb_valid_i, wb_rd_we_i, wb_rd_i, ex_rs2_i);

  always_comb begin
    stall_id_o = 1'b0;
    fwd_rs1_o  = FWD_NONE;
    fwd_rs2_o  = FWD_NONE;

    if (FORWARDING) begin
      // S5-S9: only a late result in EX makes ID wait. Every other value can be forwarded once the consumer is in EX.
      stall_id_o = id_valid_i && ex_late_i && (id_rs1_match_ex || id_rs2_match_ex);
      // F2-F4: if both MEM and WB write the register, MEM holds the younger instruction and so the value that program
      // order asks for.
      if      (ex_rs1_match_mem) fwd_rs1_o = FWD_MEM;
      else if (ex_rs1_match_wb)  fwd_rs1_o = FWD_WB;
      if      (ex_rs2_match_mem) fwd_rs2_o = FWD_MEM;
      else if (ex_rs2_match_wb)  fwd_rs2_o = FWD_WB;
    end else begin
      // S1-S4: wait while the producer is in EX or MEM. In WB it is close enough: the core passes the value written
      // there to the register read in ID. F1: no forwarding.
      stall_id_o = id_valid_i && (id_rs1_match_ex || id_rs1_match_mem ||
                                  id_rs2_match_ex || id_rs2_match_mem);
    end
  end

endmodule
