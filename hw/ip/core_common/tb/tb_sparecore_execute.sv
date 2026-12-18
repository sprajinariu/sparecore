// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Unit test of the execute step: operand selection, results, branch decision, targets and alignment checks. The
// arithmetic itself is tested in tb_rv_alu and tb_rv_branch_cmp. The decoded instruction is driven directly, without a
// decoder.
`timescale 1ns / 1ps
module tb_sparecore_execute;
  import rv32i_pkg::*;

  // Four operand sources with different values, so that a wrong selection shows
  localparam logic [31:0] PC = 32'h8000_0100;
  localparam logic [31:0] RS1 = 32'h0000_1000;
  localparam logic [31:0] RS2 = 32'h0000_0030;
  localparam logic [31:0] IMM = 32'h0000_0204;

  // Combinational DUT: drive with blocking =, wait #1, check.
  decoded_t drv_dec = '0;
  logic [31:0] drv_pc = PC;
  logic [31:0] drv_rs1 = RS1;
  logic [31:0] drv_rs2 = RS2;

  sparecore_pkg::execute_result_t result;

  sparecore_execute u_dut (
      .dec_i      (drv_dec),
      .pc_i       (drv_pc),
      .rs1_rdata_i(drv_rs1),
      .rs2_rdata_i(drv_rs2),
      .result_o   (result)
  );

  integer num_errors = 0;

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] expected);
    if (got !== expected) begin
      $display("FAIL %s: got %08h expected %08h", name, got, expected);
      num_errors = num_errors + 1;
    end else $display("PASS %s", name);
  endtask

  // Back to an instruction without effect and the default operands
  task automatic clear;
    drv_dec = '0;
    drv_dec.imm = IMM;
    drv_pc  = PC;
    drv_rs1 = RS1;
    drv_rs2 = RS2;
  endtask

  // An instruction that is no jump and no memory access: the result, and neither a jump nor a misaligned address,
  // whatever the low bits of the result are
  task automatic compute(input string name, input op_a_sel_e a, input op_b_sel_e b,
                         input alu_op_e op, input logic [31:0] exp_result);
    drv_dec.op_a_sel = a;
    drv_dec.op_b_sel = b;
    drv_dec.alu_op   = op;
    #1;
    check({name, " result"}, result.alu, exp_result);
    check({name, " not taken"}, {31'b0, result.jump_taken}, 32'd0);
    check({name, " not misaligned"}, {31'b0, result.misaligned}, 32'd0);
  endtask

  // Branch with target PC + offset
  task automatic branch(input string name, input branch_op_e op, input logic [31:0] rs1,
                        input logic [31:0] rs2, input logic [31:0] offset, input logic exp_taken,
                        input logic exp_mis);
    clear;
    drv_dec.is_branch = 1'b1;
    drv_dec.branch_op = op;
    drv_dec.op_a_sel  = OPA_PC;
    drv_dec.op_b_sel  = OPB_IMM;
    drv_dec.imm       = offset;
    drv_rs1           = rs1;
    drv_rs2           = rs2;
    #1;
    check({name, " taken"}, {31'b0, result.jump_taken}, {31'b0, exp_taken});
    if (exp_taken) check({name, " target"}, result.jump_target, PC + offset);
    check({name, " misaligned"}, {31'b0, result.misaligned}, {31'b0, exp_mis});
  endtask

  // jal (base PC) and jalr (base rs1)
  task automatic jump(input string name, input logic is_jalr, input logic [31:0] rs1,
                      input logic [31:0] offset, input logic [31:0] exp_target,
                      input logic exp_mis);
    clear;
    drv_dec.is_jal   = !is_jalr;
    drv_dec.is_jalr  = is_jalr;
    drv_dec.op_a_sel = is_jalr ? OPA_RS1 : OPA_PC;
    drv_dec.op_b_sel = OPB_IMM;
    drv_dec.imm      = offset;
    drv_rs1          = rs1;
    #1;
    check({name, " taken"}, {31'b0, result.jump_taken}, 32'd1);
    check({name, " target"}, result.jump_target, exp_target);
    check({name, " link"}, result.pc_plus4, PC + 32'd4);
    check({name, " misaligned"}, {31'b0, result.misaligned}, {31'b0, exp_mis});
  endtask

  // Load or store at rs1 + imm, every size at every offset in a word
  task automatic access(input string name, input logic is_store);
    mem_size_e size;
    logic exp_mis;
    for (int s = 0; s < 3; s++) begin
      size = mem_size_e'(s);
      for (int offset = 0; offset < 4; offset++) begin
        clear;
        drv_dec.is_load  = !is_store;
        drv_dec.is_store = is_store;
        drv_dec.mem_size = size;
        drv_dec.op_b_sel = OPB_IMM;
        drv_dec.imm      = 32'(offset) - 32'd4;
        #1;
        exp_mis = (offset % (1 << s)) != 0;
        check($sformatf("%s size %0d offset %0d address", name, 1 << s, offset), result.alu,
              RS1 - 32'd4 + 32'(offset));
        check($sformatf("%s size %0d offset %0d misaligned", name, 1 << s, offset),
              {31'b0, result.misaligned}, {31'b0, exp_mis});
        check($sformatf("%s size %0d offset %0d not taken", name, 1 << s, offset),
              {31'b0, result.jump_taken}, 32'd0);
      end
    end
  endtask

  initial begin
    // Operand selection
    clear;
    compute("rs1 + rs2", OPA_RS1, OPB_RS2, ALU_ADD, 32'h0000_1030);
    compute("rs1 - rs2", OPA_RS1, OPB_RS2, ALU_SUB, 32'h0000_0fd0);
    compute("rs1 + imm", OPA_RS1, OPB_IMM, ALU_ADD, 32'h0000_1204);
    compute("pc + imm", OPA_PC, OPB_IMM, ALU_ADD, 32'h8000_0304);
    compute("0 + imm", OPA_ZERO, OPB_IMM, ALU_ADD, 32'h0000_0204);
    // A result with the low bits set is not an address
    drv_rs2 = 32'h0000_0033;
    compute("odd result", OPA_RS1, OPB_RS2, ALU_ADD, 32'h0000_1033);
    drv_dec.mem_size = MEM_W;
    compute("odd result, size word", OPA_RS1, OPB_RS2, ALU_ADD, 32'h0000_1033);
    // Equal operands satisfy the condition of beq, but this is no branch
    clear;
    drv_rs2 = RS1;
    compute("equal operands", OPA_RS1, OPB_RS2, ALU_ADD, 32'h0000_2000);

    // PC + 4, also across the end of the address space
    clear;
    #1;
    check("pc + 4", result.pc_plus4, 32'h8000_0104);
    drv_pc = 32'hffff_fffc;
    #1;
    check("pc + 4 wraps", result.pc_plus4, 32'h0000_0000);

    // Branches: the comparison uses rs1 and rs2 while the ALU computes the target
    branch("beq equal", BR_EQ, 32'd7, 32'd7, 32'h40, 1'b1, 1'b0);
    branch("beq different", BR_EQ, 32'd7, 32'd8, 32'h40, 1'b0, 1'b0);
    branch("bne different", BR_NE, 32'd7, 32'd8, 32'hffff_ffc0, 1'b1, 1'b0);
    branch("blt signed", BR_LT, 32'hffff_ffff, 32'd1, 32'h40, 1'b1, 1'b0);
    branch("blt order", BR_LT, 32'd1, 32'hffff_ffff, 32'h40, 1'b0, 1'b0);
    branch("bltu unsigned", BR_LTU, 32'hffff_ffff, 32'd1, 32'h40, 1'b0, 1'b0);
    // The target matters only if the branch is taken
    branch("taken to pc + 6", BR_EQ, 32'd7, 32'd7, 32'h6, 1'b1, 1'b1);
    branch("not taken to pc + 6", BR_EQ, 32'd7, 32'd8, 32'h6, 1'b0, 1'b0);

    // Jumps
    jump("jal forward", 1'b0, RS1, 32'h80, PC + 32'h80, 1'b0);
    jump("jal backward", 1'b0, RS1, 32'hffff_ff80, PC - 32'h80, 1'b0);
    jump("jal to pc + 2", 1'b0, RS1, 32'h2, PC + 32'h2, 1'b1);
    jump("jalr", 1'b1, RS1, 32'h10, RS1 + 32'h10, 1'b0);
    jump("jalr clears bit 0", 1'b1, RS1, 32'h1, RS1, 1'b0);
    jump("jalr bit 1", 1'b1, RS1, 32'h2, RS1 + 32'h2, 1'b1);
    jump("jalr bits 1 and 0", 1'b1, RS1, 32'h3, RS1 + 32'h2, 1'b1);

    // Loads and stores
    access("load", 1'b0);
    access("store", 1'b1);

    if (num_errors == 0) $display("ALL TESTS PASSED");
    else $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end
endmodule
