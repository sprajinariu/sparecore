// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

`timescale 1ns / 1ps
module tb_rv_regfile;

  localparam int CLK_PERIOD = 10;

  logic clk = 0;
  always #(CLK_PERIOD / 2) clk = ~clk;

  logic rst_n;

  // Driver intermediaries, set with blocking = and registered onto DUT inputs
  logic [ 4:0] drv_raddr1 = '0;
  logic [ 4:0] drv_raddr2 = '0;
  logic        drv_we = 1'b0;
  logic [ 4:0] drv_waddr = '0;
  logic [31:0] drv_wdata = '0;

  logic [ 4:0] raddr1;
  logic [ 4:0] raddr2;
  logic        we;
  logic [ 4:0] waddr;
  logic [31:0] wdata;

  always_ff @(posedge clk) begin
    raddr1 <= drv_raddr1;
    raddr2 <= drv_raddr2;
    we     <= drv_we;
    waddr  <= drv_waddr;
    wdata  <= drv_wdata;
  end

  logic [31:0] rdata1;
  logic [31:0] rdata2;

  rv_regfile u_dut (
      .clk_i   (clk),
      .rst_ni  (rst_n),
      .raddr1_i(raddr1),
      .raddr2_i(raddr2),
      .rdata1_o(rdata1),
      .rdata2_o(rdata2),
      .we_i    (we),
      .waddr_i (waddr),
      .wdata_i (wdata)
  );

  integer num_errors = 0;

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] expected);
    if (got !== expected) begin
      $display("FAIL %s: got %08h expected %08h", name, got, expected);
      num_errors = num_errors + 1;
    end else $display("PASS %s", name);
  endtask

  // Advance to just after the next posedge, so drv_* changes never race the
  // registering always_ff.
  task automatic tick;
    @(posedge clk);
    #1;
  endtask

  // Issue a write request for one cycle; the write lands at the second
  // posedge after the call (one for the register stage, one in the DUT).
  task automatic write_reg(input logic [4:0] a, input logic [31:0] d);
    drv_we    = 1'b1;
    drv_waddr = a;
    drv_wdata = d;
    tick;
    drv_we = 1'b0;
    tick;
  endtask

  initial begin
    rst_n = 0;
    repeat (4) @(posedge clk);
    rst_n = 1;
    tick;

    // Write x5, read it back on both ports
    write_reg(5'd5, 32'hdeadbeef);
    drv_raddr1 = 5'd5;
    drv_raddr2 = 5'd5;
    tick;
    check("x5 read on port 1", rdata1, 32'hdeadbeef);
    check("x5 read on port 2", rdata2, 32'hdeadbeef);

    // Independent ports
    write_reg(5'd31, 32'h12345678);
    drv_raddr1 = 5'd5;
    drv_raddr2 = 5'd31;
    tick;
    check("x5 on port 1, x31 on port 2: port 1", rdata1, 32'hdeadbeef);
    check("x5 on port 1, x31 on port 2: port 2", rdata2, 32'h12345678);

    // x0 ignores writes and reads 0
    write_reg(5'd0, 32'hffffffff);
    drv_raddr1 = 5'd0;
    drv_raddr2 = 5'd0;
    tick;
    check("x0 after write, port 1", rdata1, 32'h0);
    check("x0 after write, port 2", rdata2, 32'h0);

    // A write with we=0 changes nothing
    drv_we    = 1'b0;
    drv_waddr = 5'd5;
    drv_wdata = 32'h0badf00d;
    drv_raddr1 = 5'd5;
    repeat (2) tick;
    check("no write when we=0", rdata1, 32'hdeadbeef);

    // Read in the write cycle returns the old value, next cycle the new one.
    // x7 is first given a known old value.
    write_reg(5'd7, 32'h0000_0001);
    drv_raddr1 = 5'd7;
    drv_we     = 1'b1;
    drv_waddr  = 5'd7;
    drv_wdata  = 32'h0000_0002;
    tick;  // we/waddr/wdata now visible at the DUT inputs
    drv_we = 1'b0;
    check("x7 read in write cycle returns old value", rdata1, 32'h1);
    tick;
    check("x7 read next cycle returns new value", rdata1, 32'h2);

    // Reset clears the registers
    drv_raddr1 = 5'd5;
    tick;
    rst_n = 0;
    #1;
    check("x5 cleared by reset", rdata1, 32'h0);
    rst_n = 1;

    if (num_errors == 0) $display("ALL TESTS PASSED");
    else $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end
endmodule
