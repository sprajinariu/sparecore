// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Unit testbench of obi_mem_model. Two managers (one per port) issue random word, halfword and byte accesses with up to
// MAXOUT outstanding requests, hold every request until it is granted, and check each response against a shadow array,
// in request order. Also checks the latency bounds of the mode selected by +MEM_LAT, and that out-of-range accesses
// return err.
`timescale 1ns / 1ps
module tb_obi_mem_model;

  localparam int CLK_PERIOD = 10;
  localparam logic [31:0] BASE = 32'h8000_0000;
  localparam int unsigned SIZE = 4096;
  localparam int NOPS = 200;
  localparam int MAXOUT = 3;
  localparam int REGION_WORDS = 32;  // each port writes its own 32-word region

  logic clk = 0;
  always #(CLK_PERIOD / 2) clk = ~clk;

  logic rst_n = 1'b0;

  obi_if instr_obi (.clk_i(clk), .rst_ni(rst_n));
  obi_if data_obi (.clk_i(clk), .rst_ni(rst_n));

  obi_mem_model #(.BASE(BASE), .SIZE(SIZE)) u_dut (
      .clk_i(clk),
      .rst_ni(rst_n),
      .instr_obi(instr_obi),
      .data_obi(data_obi)
  );

  // ----------------------------------------------------- manager -----------------------------------------------------
  // Per-port arrays; the interfaces are driven from m_*, read into s_*.
  logic        m_req   [2];
  logic [31:0] m_addr  [2];
  logic        m_we    [2];
  logic [ 3:0] m_be    [2];
  logic [31:0] m_wdata [2];
  logic        s_gnt   [2];
  logic        s_rvalid[2];
  logic [31:0] s_rdata [2];
  logic        s_err   [2];

  initial begin
    for (int p = 0; p < 2; p++) begin
      m_req[p]   = 1'b0;
      m_addr[p]  = '0;
      m_we[p]    = 1'b0;
      m_be[p]    = '0;
      m_wdata[p] = '0;
    end
  end

  assign instr_obi.req = m_req[0];
  assign instr_obi.addr = m_addr[0];
  assign instr_obi.we = m_we[0];
  assign instr_obi.be = m_be[0];
  assign instr_obi.wdata = m_wdata[0];
  assign data_obi.req = m_req[1];
  assign data_obi.addr = m_addr[1];
  assign data_obi.we = m_we[1];
  assign data_obi.be = m_be[1];
  assign data_obi.wdata = m_wdata[1];
  assign s_gnt[0] = instr_obi.gnt;
  assign s_rvalid[0] = instr_obi.rvalid;
  assign s_rdata[0] = instr_obi.rdata;
  assign s_err[0] = instr_obi.err;
  assign s_gnt[1] = data_obi.gnt;
  assign s_rvalid[1] = data_obi.rvalid;
  assign s_rdata[1] = data_obi.rdata;
  assign s_err[1] = data_obi.err;

  typedef struct {
    logic [31:0] addr;
    logic        we;
    logic [ 3:0] be;
    logic [31:0] wdata;
  } op_t;

  typedef struct {
    logic [31:0] data;
    logic        err;
  } exp_t;

  op_t  ops   [2][$];
  exp_t expq  [2][$];
  int   gntq  [2][$];  // cycle of each grant still waiting for its response

  logic [7:0] shadow[SIZE];
  logic run = 1'b0;
  int   cyc = 0;
  int   out_cnt   [2];
  int   hold_cnt  [2];
  int   max_out   [2];
  int   n_resp    [2];
  int   delay_hist[4];
  int   lat_hist  [5];
  int   total_resp = 0;
  string mem_lat = "fixed";

  integer num_errors = 0;

  task automatic fail(input string msg);
    $display("FAIL %s", msg);
    num_errors = num_errors + 1;
  endtask

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] expected);
    if (got !== expected) begin
      $display("FAIL %s: got %08h expected %08h", name, got, expected);
      num_errors = num_errors + 1;
    end else $display("PASS %s", name);
  endtask

  function automatic logic in_range(input logic [31:0] a);
    return (a >= BASE) && ((a - BASE) < SIZE);
  endfunction

  // Expected response of an op, and the shadow update for in-range writes.
  function automatic exp_t apply(input op_t o);
    exp_t e;
    int unsigned idx;
    e = '{data: '0, err: 1'b0};
    if (!in_range(o.addr)) begin
      e.err = 1'b1;
    end else begin
      idx = {(o.addr - BASE) >> 2, 2'b00};
      if (o.we) begin
        for (int b = 0; b < 4; b++) if (o.be[b]) shadow[idx+b] = o.wdata[8*b+:8];
      end else begin
        e.data = {shadow[idx+3], shadow[idx+2], shadow[idx+1], shadow[idx]};
      end
    end
    return e;
  endfunction

  logic        prev_pend[2];
  logic [31:0] prev_addr[2];
  logic        prev_we  [2];
  logic [ 3:0] prev_be  [2];
  logic [31:0] prev_wd  [2];

  initial begin
    for (int p = 0; p < 2; p++) begin
      out_cnt[p] = 0; hold_cnt[p] = 0; max_out[p] = 0; n_resp[p] = 0;
      prev_pend[p] = 1'b0;
    end
    for (int i = 0; i < 4; i++) delay_hist[i] = 0;
    for (int i = 0; i < 5; i++) lat_hist[i] = 0;
    void'($value$plusargs("MEM_LAT=%s", mem_lat));
  end

  always @(posedge clk) begin
    cyc <= cyc + 1;
    for (int p = 0; p < 2; p++) begin
      if (rst_n) begin
        // ---- observe the cycle that just ended
        if (s_gnt[p] === 1'b1 && m_req[p] !== 1'b1) fail($sformatf("port %0d gnt without req", p));
        if (m_req[p] && s_gnt[p]) begin
          out_cnt[p]++;
          if (out_cnt[p] > max_out[p]) max_out[p] = out_cnt[p];
          if (hold_cnt[p] > 3) fail($sformatf("port %0d grant delayed %0d cycles", p, hold_cnt[p]));
          else delay_hist[hold_cnt[p]]++;
          if (mem_lat == "fixed" && hold_cnt[p] != 0)
            fail($sformatf("port %0d fixed mode grant delayed", p));
          gntq[p].push_back(cyc);
          hold_cnt[p] = 0;
        end else if (m_req[p]) begin
          hold_cnt[p]++;
        end
        // OBI rule 1: request held stable until granted
        if (prev_pend[p]) begin
          if (m_req[p] !== 1'b1 || m_addr[p] !== prev_addr[p] || m_we[p] !== prev_we[p] ||
              m_be[p] !== prev_be[p] || m_wdata[p] !== prev_wd[p])
            fail($sformatf("port %0d request changed before grant", p));
        end
        if (s_rvalid[p] === 1'b1) begin
          if (expq[p].size() == 0 || gntq[p].size() == 0) begin
            fail($sformatf("port %0d unexpected rvalid", p));
          end else begin
            exp_t e;
            int   lat;
            e = expq[p].pop_front();
            lat = cyc - gntq[p].pop_front();
            if (s_rdata[p] !== e.data)
              fail($sformatf("port %0d resp %0d rdata %08h expected %08h",
                             p, n_resp[p], s_rdata[p], e.data));
            if (s_err[p] !== e.err)
              fail($sformatf("port %0d resp %0d err %b expected %b",
                             p, n_resp[p], s_err[p], e.err));
            if (lat < 1 || lat > 4) fail($sformatf("port %0d response latency %0d", p, lat));
            else lat_hist[lat]++;
            if (mem_lat == "fixed" && lat != 1)
              fail($sformatf("port %0d fixed mode latency %0d", p, lat));
            out_cnt[p]--;
            n_resp[p]++;
            total_resp++;
          end
        end else begin
          if (s_rdata[p] !== 32'h0 || s_err[p] !== 1'b0 || s_rvalid[p] !== 1'b0)
            fail($sformatf("port %0d rdata/err/rvalid not clean outside a response", p));
        end

        // ---- decide what to drive in the next cycle
        prev_pend[p] = m_req[p] && !s_gnt[p];
        prev_addr[p] = m_addr[p];
        prev_we[p]   = m_we[p];
        prev_be[p]   = m_be[p];
        prev_wd[p]   = m_wdata[p];
        if (!prev_pend[p]) begin
          if (run && ops[p].size() > 0 && out_cnt[p] < MAXOUT && ($urandom_range(3) != 0)) begin
            op_t o;
            o = ops[p].pop_front();
            expq[p].push_back(apply(o));
            m_req[p]   <= 1'b1;
            m_addr[p]  <= o.addr;
            m_we[p]    <= o.we;
            m_be[p]    <= o.be;
            m_wdata[p] <= o.wdata;
          end else begin
            // idle: drive garbage on the payload, the model must ignore it
            m_req[p]   <= 1'b0;
            m_addr[p]  <= $urandom;
            m_we[p]    <= $urandom_range(1);
            m_be[p]    <= $urandom;
            m_wdata[p] <= $urandom;
          end
        end
      end else begin
        m_req[p] <= 1'b0;
      end
    end
  end

  // --------------------------------------------------- sequencing ----------------------------------------------------
  function automatic op_t rand_op(input int p, input bit write_ok, input bit whole_range);
    op_t o;
    int  word;
    int  kind;
    if (whole_range) word = $urandom_range(2 * REGION_WORDS - 1);
    else word = p * REGION_WORDS + $urandom_range(REGION_WORDS - 1);
    o.addr = BASE + 32'(word * 4);
    // the model ignores addr[1:0]: sometimes send a byte address
    if ($urandom_range(3) == 0) o.addr = o.addr + 32'($urandom_range(3));
    o.we = write_ok && ($urandom_range(2) != 0);
    kind = $urandom_range(3);
    case (kind)
      0: o.be = 4'b1111;
      1: o.be = 4'b0011 << (2 * $urandom_range(1));
      2: o.be = 4'b0001 << $urandom_range(3);
      default: o.be = 4'b1111;
    endcase
    if (!o.we) o.be = (kind == 0) ? 4'b1111 : 4'($urandom);
    o.wdata = $urandom;
    return o;
  endfunction

  task automatic run_phase(input string name);
    int guard;
    run = 1'b1;
    guard = 0;
    do begin
      @(posedge clk);
      #1;
      guard++;
    end while (!(ops[0].size() == 0 && ops[1].size() == 0 &&
                 m_req[0] === 1'b0 && m_req[1] === 1'b0 &&
                 out_cnt[0] == 0 && out_cnt[1] == 0) && guard < 20000);
    run = 1'b0;
    if (guard >= 20000) fail({name, " timed out"});
    else $display("PASS phase %s drained", name);
  endtask

  op_t o;

  initial begin
    for (int i = 0; i < SIZE; i++) shadow[i] = 8'h00;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    repeat (2) @(posedge clk);
    #1;

    // Phase 1: each port writes and reads back its own region, random mix.
    for (int p = 0; p < 2; p++)
      for (int i = 0; i < NOPS; i++) begin
        o = rand_op(p, 1'b1, 1'b0);
        if (i < 8) begin  // start with full-word writes so reads see data
          o.we = 1'b1; o.be = 4'b1111;
        end
        ops[p].push_back(o);
      end
    run_phase("mixed own-region");

    // Phase 2: both ports read the whole written range.
    for (int p = 0; p < 2; p++)
      for (int i = 0; i < NOPS; i++) begin
        o = rand_op(p, 1'b0, 1'b1);
        ops[p].push_back(o);
      end
    run_phase("reads whole range");

    // Phase 3: edges of the range and out-of-range accesses. Both ports write the same value to the shared last word,
    // so the cross-port order is moot.
    for (int p = 0; p < 2; p++) begin
      o = '{addr: BASE + SIZE - 4, we: 1'b1, be: 4'b1111, wdata: 32'hCAFE_F00D};
      ops[p].push_back(o);
      o = '{addr: BASE + SIZE, we: 1'b1, be: 4'b1111, wdata: 32'hDEAD_BEEF};
      ops[p].push_back(o);
      o = '{addr: BASE - 4, we: 1'b1, be: 4'b1111, wdata: 32'hDEAD_BEEF};
      ops[p].push_back(o);
      o = '{addr: BASE + SIZE, we: 1'b0, be: 4'b1111, wdata: 32'h0};
      ops[p].push_back(o);
      o = '{addr: BASE - 4, we: 1'b0, be: 4'b1111, wdata: 32'h0};
      ops[p].push_back(o);
      o = '{addr: 32'h0000_0000, we: 1'b0, be: 4'b1111, wdata: 32'h0};
      ops[p].push_back(o);
      o = '{addr: 32'hFFFF_FFFC, we: 1'b0, be: 4'b1111, wdata: 32'h0};
      ops[p].push_back(o);
      o = '{addr: BASE + SIZE - 4, we: 1'b0, be: 4'b1111, wdata: 32'h0};
      ops[p].push_back(o);
      o = '{addr: BASE, we: 1'b0, be: 4'b1111, wdata: 32'h0};
      ops[p].push_back(o);
    end
    run_phase("out of range");

    repeat (8) @(posedge clk);
    #1;

    check("port 0 responses", 32'(n_resp[0]), 32'(2 * NOPS + 9));
    check("port 1 responses", 32'(n_resp[1]), 32'(2 * NOPS + 9));
    // Fixed mode answers every request one cycle after its grant, so at most two requests overlap; random mode must
    // reach the full MAXOUT.
    check("port 0 max outstanding", 32'(max_out[0]), (mem_lat == "random") ? 32'(MAXOUT) : 32'd2);
    check("port 1 max outstanding", 32'(max_out[1]), (mem_lat == "random") ? 32'(MAXOUT) : 32'd2);
    if (mem_lat == "random") begin
      for (int i = 0; i < 4; i++) begin
        $display("grant delay %0d seen %0d times", i, delay_hist[i]);
        if (delay_hist[i] == 0) fail($sformatf("grant delay %0d never exercised", i));
      end
      for (int i = 1; i < 5; i++) begin
        $display("response latency %0d seen %0d times", i, lat_hist[i]);
        if (lat_hist[i] == 0) fail($sformatf("response latency %0d never exercised", i));
      end
    end

    if (num_errors == 0) $display("ALL TESTS PASSED");
    else $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end

  initial begin
    #50_000_000;
    $fatal(1, "global timeout");
  end

endmodule
