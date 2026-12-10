// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

`timescale 1ns / 1ps
module tb_rv_decoder;
  import rv32i_pkg::*;

  // Combinational DUT: drive with blocking =, wait #1, check.
  logic [31:0] drv_insn = '0;
  decoded_t    dec;

  rv_decoder u_dut (
      .insn_i(drv_insn),
      .dec_o (dec)
  );

  integer num_errors = 0;

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] expected);
    if (got !== expected) begin
      $display("FAIL %s: got %08h expected %08h", name, got, expected);
      num_errors = num_errors + 1;
    end else $display("PASS %s", name);
  endtask

  // Side-effect flags packed as {rd_we, is_load, is_store, is_branch, is_jal, is_jalr, is_fence}.
  function automatic logic [6:0] flags();
    return {dec.rd_we, dec.is_load, dec.is_store, dec.is_branch, dec.is_jal, dec.is_jalr,
            dec.is_fence};
  endfunction

  // Decode one instruction; check the illegal bit, register fields, immediate and flags.
  task automatic decode(input string name, input logic [31:0] insn, input logic exp_illegal,
                        input logic [4:0] exp_rd, input logic [4:0] exp_rs1,
                        input logic [4:0] exp_rs2, input logic [31:0] exp_imm,
                        input logic [6:0] exp_flags);
    drv_insn = insn;
    #1;
    check({name, " illegal"}, {31'b0, dec.illegal}, {31'b0, exp_illegal});
    check({name, " rd"}, {27'b0, dec.rd}, {27'b0, exp_rd});
    check({name, " rs1"}, {27'b0, dec.rs1}, {27'b0, exp_rs1});
    check({name, " rs2"}, {27'b0, dec.rs2}, {27'b0, exp_rs2});
    check({name, " imm"}, dec.imm, exp_imm);
    check({name, " flags"}, {25'b0, flags()}, {25'b0, exp_flags});
  endtask

  // Check the ALU and write-back controls of the instruction just decoded.
  task automatic ctl(input string name, input alu_op_e alu, input op_a_sel_e opa,
                     input op_b_sel_e opb, input wb_sel_e wb);
    check({name, " alu_op"}, 32'(dec.alu_op), 32'(alu));
    check({name, " op_a_sel"}, 32'(dec.op_a_sel), 32'(opa));
    check({name, " op_b_sel"}, 32'(dec.op_b_sel), 32'(opb));
    check({name, " wb_sel"}, 32'(dec.wb_sel), 32'(wb));
  endtask

  task automatic mem(input string name, input mem_size_e size, input logic uns);
    check({name, " mem_size"}, 32'(dec.mem_size), 32'(size));
    check({name, " mem_unsigned"}, {31'b0, dec.mem_unsigned}, {31'b0, uns});
  endtask

  // Illegal: every side-effect output must be 0.
  task automatic illegal(input string name, input logic [31:0] insn);
    decode(name, insn, 1'b1, 5'd0, 5'd0, 5'd0, 32'h0, 7'b0);
  endtask

  // flag bit positions: rd_we, load, store, branch, jal, jalr, fence
  localparam logic [6:0] F_WE = 7'b1000000;
  localparam logic [6:0] F_LD = 7'b1100000;
  localparam logic [6:0] F_ST = 7'b0010000;
  localparam logic [6:0] F_BR = 7'b0001000;
  localparam logic [6:0] F_JAL = 7'b1000100;
  localparam logic [6:0] F_JALR = 7'b1000010;
  localparam logic [6:0] F_FNC = 7'b0000001;

  initial begin
    // --- Register-register ---
    decode("sra x3,x4,x5", 32'h405251b3, 1'b0, 5'd3, 5'd4, 5'd5, 32'h0, F_WE);
    ctl("sra", ALU_SRA, OPA_RS1, OPB_RS2, WB_ALU);
    decode("add x1,x2,x3", 32'h003100b3, 1'b0, 5'd1, 5'd2, 5'd3, 32'h0, F_WE);
    ctl("add", ALU_ADD, OPA_RS1, OPB_RS2, WB_ALU);
    decode("sub x1,x2,x3", 32'h403100b3, 1'b0, 5'd1, 5'd2, 5'd3, 32'h0, F_WE);
    ctl("sub", ALU_SUB, OPA_RS1, OPB_RS2, WB_ALU);
    decode("sltu x1,x2,x3", 32'h003130b3, 1'b0, 5'd1, 5'd2, 5'd3, 32'h0, F_WE);
    ctl("sltu", ALU_SLTU, OPA_RS1, OPB_RS2, WB_ALU);
    decode("and x1,x2,x3", 32'h003170b3, 1'b0, 5'd1, 5'd2, 5'd3, 32'h0, F_WE);
    ctl("and", ALU_AND, OPA_RS1, OPB_RS2, WB_ALU);
    illegal("add with funct7=0x01 (M ext)", 32'h023100b3);
    illegal("sub-funct7 on xor", 32'h403140b3);

    // --- Register-immediate ---
    decode("addi x1,x2,-1", 32'hfff10093, 1'b0, 5'd1, 5'd2, 5'd0, 32'hffffffff, F_WE);
    ctl("addi", ALU_ADD, OPA_RS1, OPB_IMM, WB_ALU);
    decode("slti x1,x2,5", 32'h00512093, 1'b0, 5'd1, 5'd2, 5'd0, 32'h5, F_WE);
    ctl("slti", ALU_SLT, OPA_RS1, OPB_IMM, WB_ALU);
    decode("xori x1,x2,-1", 32'hfff14093, 1'b0, 5'd1, 5'd2, 5'd0, 32'hffffffff, F_WE);
    ctl("xori", ALU_XOR, OPA_RS1, OPB_IMM, WB_ALU);
    decode("slli x1,x2,3", 32'h00311093, 1'b0, 5'd1, 5'd2, 5'd0, 32'h3, F_WE);
    ctl("slli", ALU_SLL, OPA_RS1, OPB_IMM, WB_ALU);
    decode("srli x1,x2,31", 32'h01f15093, 1'b0, 5'd1, 5'd2, 5'd0, 32'h1f, F_WE);
    ctl("srli", ALU_SRL, OPA_RS1, OPB_IMM, WB_ALU);
    decode("srai x1,x2,4", 32'h40415093, 1'b0, 5'd1, 5'd2, 5'd0, 32'h4, F_WE);
    ctl("srai", ALU_SRA, OPA_RS1, OPB_IMM, WB_ALU);
    illegal("slli with funct7=0x20", 32'h40311093);
    illegal("srli with funct7=0x01", 32'h02315093);

    // --- Upper immediates ---
    decode("lui x10,0x12345", 32'h12345537, 1'b0, 5'd10, 5'd0, 5'd0, 32'h12345000, F_WE);
    ctl("lui", ALU_ADD, OPA_ZERO, OPB_IMM, WB_ALU);
    decode("auipc x5,0xfffff", 32'hfffff297, 1'b0, 5'd5, 5'd0, 5'd0, 32'hfffff000, F_WE);
    ctl("auipc", ALU_ADD, OPA_PC, OPB_IMM, WB_ALU);

    // --- Loads ---
    decode("lbu x7,-1(x8)", 32'hfff44383, 1'b0, 5'd7, 5'd8, 5'd0, 32'hffffffff, F_LD);
    ctl("lbu", ALU_ADD, OPA_RS1, OPB_IMM, WB_MEM);
    mem("lbu", MEM_B, 1'b1);
    decode("lb x7,4(x8)", 32'h00440383, 1'b0, 5'd7, 5'd8, 5'd0, 32'h4, F_LD);
    mem("lb", MEM_B, 1'b0);
    decode("lh x7,4(x8)", 32'h00441383, 1'b0, 5'd7, 5'd8, 5'd0, 32'h4, F_LD);
    mem("lh", MEM_H, 1'b0);
    decode("lw x7,4(x8)", 32'h00442383, 1'b0, 5'd7, 5'd8, 5'd0, 32'h4, F_LD);
    mem("lw", MEM_W, 1'b0);
    decode("lhu x7,4(x8)", 32'h00445383, 1'b0, 5'd7, 5'd8, 5'd0, 32'h4, F_LD);
    mem("lhu", MEM_H, 1'b1);
    illegal("load funct3=3", 32'h00443383);
    illegal("load funct3=6", 32'h00446383);
    illegal("load funct3=7", 32'h00447383);

    // --- Stores ---
    decode("sw x5,8(x6)", 32'h00532423, 1'b0, 5'd0, 5'd6, 5'd5, 32'h8, F_ST);
    ctl("sw", ALU_ADD, OPA_RS1, OPB_IMM, WB_ALU);
    mem("sw", MEM_W, 1'b0);
    decode("sb x5,-1(x6)", 32'hfe530fa3, 1'b0, 5'd0, 5'd6, 5'd5, 32'hffffffff, F_ST);
    mem("sb", MEM_B, 1'b0);
    decode("sh x5,-2048(x6)", 32'h80531023, 1'b0, 5'd0, 5'd6, 5'd5, 32'hfffff800, F_ST);
    mem("sh", MEM_H, 1'b0);
    illegal("store funct3=3", 32'h00533423);

    // --- Branches ---
    decode("beq x1,x2,-4", 32'hfe208ee3, 1'b0, 5'd0, 5'd1, 5'd2, 32'hfffffffc, F_BR);
    ctl("beq", ALU_ADD, OPA_PC, OPB_IMM, WB_ALU);
    check("beq branch_op", 32'(dec.branch_op), 32'(BR_EQ));
    decode("bne x1,x2,8", 32'h00209463, 1'b0, 5'd0, 5'd1, 5'd2, 32'h8, F_BR);
    check("bne branch_op", 32'(dec.branch_op), 32'(BR_NE));
    decode("blt x1,x2,8", 32'h0020c463, 1'b0, 5'd0, 5'd1, 5'd2, 32'h8, F_BR);
    check("blt branch_op", 32'(dec.branch_op), 32'(BR_LT));
    decode("bge x1,x2,8", 32'h0020d463, 1'b0, 5'd0, 5'd1, 5'd2, 32'h8, F_BR);
    check("bge branch_op", 32'(dec.branch_op), 32'(BR_GE));
    decode("bltu x1,x2,8", 32'h0020e463, 1'b0, 5'd0, 5'd1, 5'd2, 32'h8, F_BR);
    check("bltu branch_op", 32'(dec.branch_op), 32'(BR_LTU));
    decode("bgeu x1,x2,4094", 32'h7e20ffe3, 1'b0, 5'd0, 5'd1, 5'd2, 32'hffe, F_BR);
    check("bgeu branch_op", 32'(dec.branch_op), 32'(BR_GEU));
    illegal("branch funct3=2", 32'h0020a463);
    illegal("branch funct3=3", 32'h0020b463);

    // --- Jumps ---
    decode("jal x1,8", 32'h008000ef, 1'b0, 5'd1, 5'd0, 5'd0, 32'h8, F_JAL);
    ctl("jal", ALU_ADD, OPA_PC, OPB_IMM, WB_PC4);
    decode("jal x0,-2", 32'hfffff06f, 1'b0, 5'd0, 5'd0, 5'd0, 32'hfffffffe, F_JAL);
    decode("jalr x1,4(x2)", 32'h004100e7, 1'b0, 5'd1, 5'd2, 5'd0, 32'h4, F_JALR);
    ctl("jalr", ALU_ADD, OPA_RS1, OPB_IMM, WB_PC4);
    illegal("jalr funct3=1", 32'h004110e7);

    // --- Fence and illegal ---
    decode("fence", 32'h0ff0000f, 1'b0, 5'd0, 5'd0, 5'd0, 32'h0, F_FNC);
    decode("fence.tso (fields ignored)", 32'h8330000f, 1'b0, 5'd0, 5'd0, 5'd0, 32'h0, F_FNC);
    illegal("fence.i", 32'h0000100f);
    illegal("ecall", 32'h00000073);
    illegal("ebreak", 32'h00100073);
    illegal("csrrw x0,mstatus,x0", 32'h30001073);
    illegal("all-zero", 32'h00000000);
    illegal("compressed (low bits 01)", 32'h00000001);
    illegal("unknown opcode 0x7f", 32'hffffffff);
    illegal("amo opcode 0x2f", 32'h0000202f);

    if (num_errors == 0) $display("ALL TESTS PASSED");
    else $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end
endmodule
