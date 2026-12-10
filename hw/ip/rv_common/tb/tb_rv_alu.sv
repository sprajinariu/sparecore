// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

`timescale 1ns / 1ps
module tb_rv_alu;
  import rv32i_pkg::*;

  // The DUT is combinational and has no clock, so the testbench is stimulus
  // driven: drive, wait #1, check. drv_* are set with blocking = and fed to
  // the DUT through continuous assignments.
  alu_op_e     drv_op = ALU_ADD;
  logic [31:0] drv_a = '0;
  logic [31:0] drv_b = '0;
  logic [31:0] result;

  rv_alu u_dut (
      .op_i    (drv_op),
      .a_i     (drv_a),
      .b_i     (drv_b),
      .result_o(result)
  );

  integer num_errors = 0;

  task automatic check(input string name, input alu_op_e op, input logic [31:0] a,
                       input logic [31:0] b, input logic [31:0] expected);
    drv_op = op;
    drv_a  = a;
    drv_b  = b;
    #1;
    if (result !== expected) begin
      $display("FAIL %s: got %08h expected %08h", name, result, expected);
      num_errors = num_errors + 1;
    end else $display("PASS %s", name);
  endtask

  initial begin
    check("add overflow into sign", ALU_ADD, 32'h7fffffff, 32'h1, 32'h80000000);
    check("add wrap", ALU_ADD, 32'hffffffff, 32'h1, 32'h0);
    check("sub borrow", ALU_SUB, 32'h0, 32'h1, 32'hffffffff);
    check("sub equal", ALU_SUB, 32'h1234, 32'h1234, 32'h0);
    check("sll into sign", ALU_SLL, 32'h1, 32'd31, 32'h80000000);
    check("sll amount uses b[4:0]", ALU_SLL, 32'h1, 32'd33, 32'h2);
    check("sll by 0", ALU_SLL, 32'hdeadbeef, 32'h0, 32'hdeadbeef);
    check("slt signed less", ALU_SLT, 32'hffffffff, 32'h0, 32'h1);
    check("slt signed not less", ALU_SLT, 32'h0, 32'hffffffff, 32'h0);
    check("slt equal", ALU_SLT, 32'h5, 32'h5, 32'h0);
    check("sltu unsigned not less", ALU_SLTU, 32'hffffffff, 32'h0, 32'h0);
    check("sltu unsigned less", ALU_SLTU, 32'h0, 32'hffffffff, 32'h1);
    check("srl msb to bit 0", ALU_SRL, 32'h80000000, 32'd31, 32'h1);
    check("srl amount uses b[4:0]", ALU_SRL, 32'h80000000, 32'd63, 32'h1);
    check("sra sign fill", ALU_SRA, 32'h80000000, 32'd31, 32'hffffffff);
    check("sra positive", ALU_SRA, 32'h40000000, 32'd30, 32'h1);
    check("sra amount uses b[4:0]", ALU_SRA, 32'h80000000, 32'd33, 32'hc0000000);
    check("xor", ALU_XOR, 32'hf0f0f0f0, 32'hff00ff00, 32'h0ff00ff0);
    check("or", ALU_OR, 32'hf0f0f0f0, 32'h0f0f0000, 32'hffff_f0f0);
    check("and", ALU_AND, 32'hf0f0f0f0, 32'hff00ff00, 32'hf000f000);

    if (num_errors == 0) $display("ALL TESTS PASSED");
    else $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end
endmodule
