// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

`timescale 1ns / 1ps
module tb_rv_branch_cmp;
  import rv32i_pkg::*;

  // Combinational DUT: drive with blocking =, wait #1, check.
  branch_op_e  drv_op = BR_EQ;
  logic [31:0] drv_a = '0;
  logic [31:0] drv_b = '0;
  logic        taken;

  rv_branch_cmp u_dut (
      .op_i   (drv_op),
      .a_i    (drv_a),
      .b_i    (drv_b),
      .taken_o(taken)
  );

  integer num_errors = 0;

  task automatic check(input string name, input branch_op_e op, input logic [31:0] a,
                       input logic [31:0] b, input logic expected);
    drv_op = op;
    drv_a  = a;
    drv_b  = b;
    #1;
    if (taken !== expected) begin
      $display("FAIL %s: got %b expected %b", name, taken, expected);
      num_errors = num_errors + 1;
    end else $display("PASS %s", name);
  endtask

  initial begin
    check("beq equal", BR_EQ, 32'h1234, 32'h1234, 1'b1);
    check("beq differ", BR_EQ, 32'h1234, 32'h1235, 1'b0);
    check("bne differ", BR_NE, 32'h1234, 32'h1235, 1'b1);
    check("bne equal", BR_NE, 32'h1234, 32'h1234, 1'b0);
    check("blt true", BR_LT, 32'h1, 32'h2, 1'b1);
    check("blt false", BR_LT, 32'h2, 32'h1, 1'b0);
    check("blt equal", BR_LT, 32'h2, 32'h2, 1'b0);
    check("bge true", BR_GE, 32'h2, 32'h1, 1'b1);
    check("bge equal", BR_GE, 32'h2, 32'h2, 1'b1);
    check("bge false", BR_GE, 32'h1, 32'h2, 1'b0);
    check("bltu true", BR_LTU, 32'h1, 32'h2, 1'b1);
    check("bltu false", BR_LTU, 32'h2, 32'h1, 1'b0);
    check("bgeu true", BR_GEU, 32'h2, 32'h1, 1'b1);
    check("bgeu equal", BR_GEU, 32'h2, 32'h2, 1'b1);
    check("bgeu false", BR_GEU, 32'h1, 32'h2, 1'b0);
    // signed vs unsigned on a = 0xffffffff (-1), b = 1
    check("blt -1 < 1 taken", BR_LT, 32'hffffffff, 32'h1, 1'b1);
    check("bltu 0xffffffff < 1 not taken", BR_LTU, 32'hffffffff, 32'h1, 1'b0);
    check("bge -1 >= 1 not taken", BR_GE, 32'hffffffff, 32'h1, 1'b0);
    check("bgeu 0xffffffff >= 1 taken", BR_GEU, 32'hffffffff, 32'h1, 1'b1);

    if (num_errors == 0) $display("ALL TESTS PASSED");
    else $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end
endmodule
