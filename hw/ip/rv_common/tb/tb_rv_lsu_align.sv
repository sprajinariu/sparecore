// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

`timescale 1ns / 1ps
module tb_rv_lsu_align;
  import rv32i_pkg::*;

  // Combinational DUT: drive with blocking =, wait #1, check.
  logic [31:0] drv_addr = '0;
  mem_size_e   drv_size = MEM_W;
  logic        drv_unsigned = 1'b0;
  logic [31:0] drv_store_data = '0;
  logic [31:0] drv_rdata = '0;

  logic [ 3:0] be;
  logic [31:0] wdata;
  logic        misaligned;
  logic [31:0] load_data;

  rv_lsu_align u_dut (
      .addr_i       (drv_addr),
      .size_i       (drv_size),
      .mem_unsigned_i(drv_unsigned),
      .store_data_i (drv_store_data),
      .be_o         (be),
      .wdata_o      (wdata),
      .misaligned_o (misaligned),
      .rdata_i      (drv_rdata),
      .load_data_o  (load_data)
  );

  integer num_errors = 0;

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] expected);
    if (got !== expected) begin
      $display("FAIL %s: got %08h expected %08h", name, got, expected);
      num_errors = num_errors + 1;
    end else $display("PASS %s", name);
  endtask

  // Store: check byte enables, write data and misaligned flag.
  task automatic store(input string name, input logic [31:0] addr, input mem_size_e size,
                       input logic [31:0] data, input logic [3:0] exp_be,
                       input logic [31:0] exp_wdata, input logic exp_mis);
    drv_addr = addr;
    drv_size = size;
    drv_store_data = data;
    #1;
    check({name, " be"}, {28'b0, be}, {28'b0, exp_be});
    check({name, " wdata"}, wdata, exp_wdata);
    check({name, " misaligned"}, {31'b0, misaligned}, {31'b0, exp_mis});
  endtask

  // Load: check extended load data and misaligned flag.
  task automatic load(input string name, input logic [31:0] addr, input mem_size_e size,
                      input logic uns, input logic [31:0] rdata, input logic [31:0] exp_data,
                      input logic exp_mis);
    drv_addr = addr;
    drv_size = size;
    drv_unsigned = uns;
    drv_rdata = rdata;
    #1;
    check({name, " misaligned"}, {31'b0, misaligned}, {31'b0, exp_mis});
    if (!exp_mis) check({name, " data"}, load_data, exp_data);
  endtask

  initial begin
    // Stores: byte
    store("sb off0", 32'h100, MEM_B, 32'hdeadbeef, 4'b0001, 32'h000000ef, 1'b0);
    store("sb off1", 32'h101, MEM_B, 32'hdeadbeef, 4'b0010, 32'h0000ef00, 1'b0);
    store("sb off2", 32'h102, MEM_B, 32'hdeadbeef, 4'b0100, 32'h00ef0000, 1'b0);
    store("sb off3", 32'h103, MEM_B, 32'hdeadbeef, 4'b1000, 32'hef000000, 1'b0);
    // Stores: halfword
    store("sh off0", 32'h100, MEM_H, 32'hdeadbeef, 4'b0011, 32'h0000beef, 1'b0);
    store("sh off2", 32'h102, MEM_H, 32'hdeadbeef, 4'b1100, 32'hbeef0000, 1'b0);
    store("sh off1 misaligned", 32'h101, MEM_H, 32'hdeadbeef, 4'b0000, 32'h0, 1'b1);
    store("sh off3 misaligned", 32'h103, MEM_H, 32'hdeadbeef, 4'b0000, 32'h0, 1'b1);
    // Stores: word
    store("sw off0", 32'h100, MEM_W, 32'hdeadbeef, 4'b1111, 32'hdeadbeef, 1'b0);
    store("sw off1 misaligned", 32'h101, MEM_W, 32'hdeadbeef, 4'b0000, 32'h0, 1'b1);
    store("sw off2 misaligned", 32'h102, MEM_W, 32'hdeadbeef, 4'b0000, 32'h0, 1'b1);
    store("sw off3 misaligned", 32'h103, MEM_W, 32'hdeadbeef, 4'b0000, 32'h0, 1'b1);

    // Loads: byte
    load("lb lane0", 32'h200, MEM_B, 1'b0, 32'h11223380, 32'hffffff80, 1'b0);
    load("lb lane1", 32'h201, MEM_B, 1'b0, 32'h11228011, 32'hffffff80, 1'b0);
    load("lb lane2 positive", 32'h202, MEM_B, 1'b0, 32'h117f2233, 32'h0000007f, 1'b0);
    load("lb lane3", 32'h203, MEM_B, 1'b0, 32'h80223344, 32'hffffff80, 1'b0);
    load("lbu lane1", 32'h201, MEM_B, 1'b1, 32'h11228011, 32'h00000080, 1'b0);
    load("lbu lane3", 32'h203, MEM_B, 1'b1, 32'hf0223344, 32'h000000f0, 1'b0);
    // Loads: halfword
    load("lh lower", 32'h200, MEM_H, 1'b0, 32'h11228001, 32'hffff8001, 1'b0);
    load("lh upper", 32'h202, MEM_H, 1'b0, 32'h80011122, 32'hffff8001, 1'b0);
    load("lh upper positive", 32'h202, MEM_H, 1'b0, 32'h7fff1122, 32'h00007fff, 1'b0);
    load("lhu upper", 32'h202, MEM_H, 1'b1, 32'h80011122, 32'h00008001, 1'b0);
    load("lhu lower", 32'h200, MEM_H, 1'b1, 32'h1122ffff, 32'h0000ffff, 1'b0);
    load("lh off1 misaligned", 32'h201, MEM_H, 1'b0, 32'h0, 32'h0, 1'b1);
    load("lhu off3 misaligned", 32'h203, MEM_H, 1'b1, 32'h0, 32'h0, 1'b1);
    // Loads: word
    load("lw off0", 32'h200, MEM_W, 1'b0, 32'h89abcdef, 32'h89abcdef, 1'b0);
    load("lw off1 misaligned", 32'h201, MEM_W, 1'b0, 32'h0, 32'h0, 1'b1);
    load("lw off2 misaligned", 32'h202, MEM_W, 1'b0, 32'h0, 32'h0, 1'b1);
    load("lw off3 misaligned", 32'h203, MEM_W, 1'b0, 32'h0, 32'h0, 1'b1);

    if (num_errors == 0) $display("ALL TESTS PASSED");
    else $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end
endmodule
