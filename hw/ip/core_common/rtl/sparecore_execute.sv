// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Execute step of one instruction, combinational: ALU result, branch decision, jump target and alignment checks
// (docs/arch/core-simple.md section 4).
//
// Shared by both cores. Registers, forwarding and the decision what to do with a taken jump or a misaligned address
// stay in the core.
module sparecore_execute
  import rv32i_pkg::*;
(
    // --- Instruction and operands ---
    input decoded_t    dec_i,
    input logic [31:0] pc_i,
    input logic [31:0] rs1_rdata_i,
    input logic [31:0] rs2_rdata_i,

    // --- Result ---
    output sparecore_pkg::execute_result_t result_o
);

  // -------------------------------------------------- combinational --------------------------------------------------
  logic [31:0] alu_a;
  logic [31:0] alu_b;
  logic        is_access;  // load or store
  logic [31:0] alu_result;

  // ------------------------------------------------ submodule signals ------------------------------------------------
  logic        branch_taken;

  // ALU operand selection (core-simple.md section 4, per-class table)
  always_comb begin
    alu_a = '0;
    unique case (dec_i.op_a_sel)
      OPA_RS1:  alu_a = rs1_rdata_i;
      OPA_PC:   alu_a = pc_i;
      OPA_ZERO: alu_a = '0;
      default:  alu_a = '0;
    endcase
  end

  assign alu_b = (dec_i.op_b_sel == OPB_IMM) ? dec_i.imm : rs2_rdata_i;

  rv_alu u_alu (
      .op_i    (dec_i.alu_op),
      .a_i     (alu_a),
      .b_i     (alu_b),
      .result_o(alu_result)
  );

  rv_branch_cmp u_branch_cmp (
      .op_i   (dec_i.branch_op),
      .a_i    (rs1_rdata_i),
      .b_i    (rs2_rdata_i),
      .taken_o(branch_taken)
  );

  assign is_access = dec_i.is_load || dec_i.is_store;

  // Bit 0 of a target is always 0 (branch and jal offsets are even, jalr clears it), so bit 1 alone tells whether the
  // target is a multiple of 4.
  always_comb begin
    result_o             = '0;
    result_o.alu         = alu_result;
    result_o.pc_plus4    = pc_i + 32'd4;
    result_o.jump_taken  = dec_i.is_jal || dec_i.is_jalr || (dec_i.is_branch && branch_taken);
    result_o.jump_target = dec_i.is_jalr ? {alu_result[31:1], 1'b0} : alu_result;
    result_o.misaligned  = (is_access && is_misaligned(dec_i.mem_size, alu_result[1:0])) ||
                           (result_o.jump_taken && result_o.jump_target[1]);
  end

endmodule
