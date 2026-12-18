// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Unit testbench of sparecore_fetch. Contract: docs/arch/blocks/fetch.md.
//
// The unit fetches from obi_mem_model. A monitor checks every cycle against a reference model written from the
// contract, not from the RTL:
//   - the stream: one expected address, +4 per transferred instruction, replaced by the target of a redirect; the word
//     at each address is a fixed function of the address, so a wrong, missing or repeated instruction shows;
//   - the request addresses, in the same way;
//   - wanted and unwanted responses: every request is tagged with the number of the path it was issued on, and a
//     redirect or halt starts a new path;
//   - when a request goes out: the credit rule of section 5.1, from requests and responses counted on the bus;
//   - the bus rules of section 3 (stable until granted, at most two in flight).
//
// Every sub-test counts the cases it exists for and fails if one never occurred.
// +MEM_LAT selects the latency for the whole run. Two cases need slow memory (a
// request waiting for its grant, two requests in flight); they are required with
// +MEM_LAT=random only. The exact cycle counts are checked with +MEM_LAT=fixed.
`timescale 1ns / 1ps
module tb_sparecore_fetch;

  localparam int CLK_PERIOD = 10;
  localparam logic [31:0] BASE = sparecore_pkg::BOOT_ADDR;
  localparam int unsigned SIZE = 16384;
  localparam int unsigned WORDS = SIZE / 4;
  localparam int GUARD = 20000;  // steps after which a sub-test gives up

  // Cases counted by the monitor
  typedef enum int {
    C_TRANSFER,           // instruction transferred to decode
    C_HOLD,               // instruction presented and refused
    C_BUFFER_FULL,        // two instructions buffered
    C_TWO_IN_FLIGHT,      // two requests in flight
    C_REDIRECT,           // redirect (not halted)
    C_REDIR_DROP_READY,   // redirect drops a presented instruction, ready_i = 1
    C_REDIR_DROP_HELD,    // redirect drops a presented instruction, ready_i = 0
    C_REDIR_BUFFERED,     // redirect with instructions in the buffer
    C_REDIR_UNGRANTED,    // redirect while a request waits for its grant
    C_DISCARD_UNGRANTED,  // response discarded whose request was waiting then
    C_REDIR_TWO,          // redirect with two requests in flight, none answered now
    C_REDIR_SECOND,       // redirect before the previous target has arrived
    C_REDIR_SECOND_BUS,   // the same, previous target already requested
    C_REDIR_LATENCY,      // redirect-to-target time measured
    C_DISCARD,            // response discarded
    C_HALT,               // halt
    C_HALT_UNGRANTED,     // halt while a request waits for its grant
    C_HALT_IN_FLIGHT,     // halt with a request in flight
    C_HALT_BUFFERED,      // halt with instructions in the buffer
    C_HALT_REDIRECT,      // halt and redirect in the same cycle
    C_REDIR_AFTER_HALT,   // redirect while halted
    C_ERR,                // instruction with err_o transferred
    C_GOOD_AFTER_ERR,     // good instruction transferred right after one with err_o
    C_ERR_DISCARD,        // error response discarded
    C_ERR_DROP,           // presented error dropped by a redirect
    C_NUM
  } case_e;

  // -------------------------------------------------- clock, reset ---------------------------------------------------
  logic clk = 0;
  always #(CLK_PERIOD / 2) clk = ~clk;

  logic drv_rst_n = 1'b0;
  logic rst_n = 1'b0;
  always_ff @(posedge clk) rst_n <= drv_rst_n;

  // --------------------------------------------------- DUT inputs ----------------------------------------------------
  logic        drv_ready = 1'b0;
  logic        drv_redirect = 1'b0;
  logic [31:0] drv_redirect_pc = '0;
  logic        drv_halt = 1'b0;

  logic        ready;
  logic        redirect;
  logic [31:0] redirect_pc;
  logic        halt;

  always_ff @(posedge clk) begin
    ready       <= drv_ready;
    redirect    <= drv_redirect;
    redirect_pc <= drv_redirect_pc;
    halt        <= drv_halt;
  end

  // ------------------------------------------------- DUT and memory --------------------------------------------------
  logic        valid;
  logic [31:0] pc;
  logic [31:0] insn;
  logic        err;

  obi_if dut_obi (.clk_i(clk), .rst_ni(rst_n));
  obi_if mem_obi (.clk_i(clk), .rst_ni(rst_n));
  obi_if data_obi (.clk_i(clk), .rst_ni(rst_n));  // data port of the model, idle

  sparecore_fetch u_dut (
      .clk_i        (clk),
      .rst_ni       (rst_n),
      .instr_obi    (dut_obi),
      .valid_o      (valid),
      .ready_i      (ready),
      .pc_o         (pc),
      .insn_o       (insn),
      .err_o        (err),
      .redirect_i   (redirect),
      .redirect_pc_i(redirect_pc),
      .halt_i       (halt)
  );

  obi_mem_model #(.BASE(BASE), .SIZE(SIZE)) u_mem (
      .clk_i    (clk),
      .rst_ni   (rst_n),
      .instr_obi(mem_obi),
      .data_obi (data_obi)
  );

  assign data_obi.req   = 1'b0;
  assign data_obi.addr  = '0;
  assign data_obi.we    = 1'b0;
  assign data_obi.be    = '0;
  assign data_obi.wdata = '0;

  // The model returns zeros where OBI promises nothing. Put junk there instead: gnt without req, err without rvalid,
  // rdata without rvalid or with err. The model resets at a clock edge, so a response can reach into the first cycle of
  // a reset; it is masked, because a subordinate gives no response in reset.
  logic [31:0] junk = '0;
  always_ff @(posedge clk) junk <= $urandom;

  assign mem_obi.req    = dut_obi.req;
  assign mem_obi.addr   = dut_obi.addr;
  assign mem_obi.we     = dut_obi.we;
  assign mem_obi.be     = dut_obi.be;
  assign mem_obi.wdata  = dut_obi.wdata;
  assign dut_obi.gnt    = dut_obi.req ? mem_obi.gnt : junk[0];
  assign dut_obi.rvalid = rst_n && mem_obi.rvalid;
  assign dut_obi.err    = mem_obi.rvalid ? mem_obi.err : junk[1];
  assign dut_obi.rdata  = (mem_obi.rvalid && !mem_obi.err) ? mem_obi.rdata : junk;

  // ---------------------------------------------------- checking -----------------------------------------------------
  integer num_errors = 0;
  string  test_name = "reset";

  task automatic fail(input string msg);
    num_errors = num_errors + 1;
    if (num_errors <= 20) $display("FAIL %s @%0t: %s", test_name, $time, msg);
  endtask

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] expected);
    if (got !== expected) fail($sformatf("%s: got %08h expected %08h", name, got, expected));
  endtask

  // Contents of the memory: a different word at every address.
  function automatic logic [31:0] word_at(input logic [31:0] a);
    return (a * 32'h9E37_79B1) ^ 32'h5A5A_0F0F;
  endfunction

  function automatic logic in_ram(input logic [31:0] a);
    return (a >= BASE) && ((a - BASE) < SIZE);
  endfunction

  // ------------------------------------------------- reference model -------------------------------------------------
  typedef struct {
    int path;         // path the request was issued on
    bit was_waiting;  // a redirect or halt came while it waited for its grant
  } req_t;

  logic [31:0] m_pc;           // next address decode must receive
  logic [31:0] m_req_addr;     // address of the next new request
  int          m_path;         // number of the current path
  logic        m_halted;
  req_t        m_flight   [$];  // granted, not answered
  int          m_buffered;     // wanted responses received and not transferred
  logic        m_pend;         // the last cycle ended with an ungranted request
  req_t        m_req;          // the request on the bus
  logic [31:0] m_last_addr;
  logic        m_target_due;   // the last redirect target has not arrived yet
  logic        m_target_req;   // ... but its request has gone out
  int          m_redir_cyc;    // cycle of the last redirect
  logic        m_measure;      // measuring the time to the target
  logic        m_last_err;     // the last transferred instruction had err_o
  int          m_cyc;          // cycles since reset, 0 for the first one
  int          m_first_cyc;    // cycle of the first transfer
  int          m_last_cyc;     // cycle of the latest transfer
  int          cnt        [C_NUM];
  logic        random_lat = 1'b0;

  task automatic monitor_cycle;
    logic rsp, wanted, exp_valid, exp_req, grant, flush, transfer;
    req_t r;

    // ---- response
    rsp = dut_obi.rvalid;
    wanted = 1'b0;
    if (m_flight.size() == 2) cnt[C_TWO_IN_FLIGHT]++;
    if (rsp) begin
      if (m_flight.size() == 0) begin
        fail("response without a request in flight");
      end else begin
        wanted = (m_flight[0].path == m_path);
        if (!wanted) begin
          cnt[C_DISCARD]++;
          if (m_flight[0].was_waiting) cnt[C_DISCARD_UNGRANTED]++;
          if (dut_obi.err) cnt[C_ERR_DISCARD]++;
        end
      end
    end

    // ---- request
    exp_req = m_pend || (!m_halted && (m_flight.size() + m_buffered < 2));
    check("req", 32'(dut_obi.req), 32'(exp_req));
    if (dut_obi.req === 1'b1) begin
      if (m_pend) begin
        check("address stable until granted", dut_obi.addr, m_last_addr);
      end else begin
        check("request address", dut_obi.addr, m_req_addr);
        m_req_addr = m_req_addr + 32'd4;
        m_req = '{path: m_path, was_waiting: 1'b0};
        m_target_req = 1'b1;
      end
      check("we", 32'(dut_obi.we), 32'd0);
      check("be", 32'(dut_obi.be), 32'hF);
      check("wdata", dut_obi.wdata, 32'd0);
      check("addr[1:0]", 32'(dut_obi.addr[1:0]), 32'd0);
    end
    grant = (dut_obi.req === 1'b1) && dut_obi.gnt;

    // ---- presented instruction
    exp_valid = (m_buffered > 0) || wanted;
    check("valid_o", 32'(valid), 32'(exp_valid));
    if (valid === 1'b1) begin
      check("pc_o", pc, m_pc);
      check("insn_o", insn, in_ram(m_pc) ? word_at(m_pc) : 32'd0);
      check("err_o", 32'(err), in_ram(m_pc) ? 32'd0 : 32'd1);
    end
    flush = redirect || halt;
    transfer = (valid === 1'b1) && ready && !flush;

    if (wanted) begin
      if (m_measure) begin
        cnt[C_REDIR_LATENCY]++;
        if (!random_lat) check("cycles from redirect to target", 32'(m_cyc - m_redir_cyc), 32'd2);
      end
      m_measure = 1'b0;
      m_target_due = 1'b0;
    end

    // ---- case counts
    if (valid && !ready && !flush) cnt[C_HOLD]++;
    if (m_buffered == 2) cnt[C_BUFFER_FULL]++;
    if (redirect && !halt && !m_halted) begin
      cnt[C_REDIRECT]++;
      if (valid && ready) cnt[C_REDIR_DROP_READY]++;
      if (valid && !ready) cnt[C_REDIR_DROP_HELD]++;
      if (valid && err) cnt[C_ERR_DROP]++;
      if (m_buffered > 0) cnt[C_REDIR_BUFFERED]++;
      if (dut_obi.req && !grant) cnt[C_REDIR_UNGRANTED]++;
      if (m_flight.size() == 2 && !rsp && m_flight[0].path == m_path && m_flight[1].path == m_path) cnt[C_REDIR_TWO]++;
      if (m_target_due) cnt[C_REDIR_SECOND]++;
      if (m_target_due && m_target_req) cnt[C_REDIR_SECOND_BUS]++;
    end
    if (halt && !m_halted) begin
      cnt[C_HALT]++;
      if (redirect) cnt[C_HALT_REDIRECT]++;
      if (dut_obi.req && !grant) cnt[C_HALT_UNGRANTED]++;
      if (m_flight.size() > 0) cnt[C_HALT_IN_FLIGHT]++;
      if (m_buffered > 0) cnt[C_HALT_BUFFERED]++;
    end
    if (redirect && m_halted) cnt[C_REDIR_AFTER_HALT]++;

    // ---- advance the model to the next cycle
    if (transfer) begin
      cnt[C_TRANSFER]++;
      if (err) cnt[C_ERR]++;
      else if (m_last_err) cnt[C_GOOD_AFTER_ERR]++;
      m_last_err = err;
      if (cnt[C_TRANSFER] == 1) m_first_cyc = m_cyc;
      m_last_cyc = m_cyc;
      m_pc = m_pc + 32'd4;
    end
    m_buffered = m_buffered + int'(wanted) - int'(transfer);
    if (m_buffered < 0) m_buffered = 0;  // only after an error reported above
    if (rsp && m_flight.size() > 0) void'(m_flight.pop_front());
    if (grant) m_flight.push_back(m_req);
    if (m_flight.size() > 2) fail($sformatf("%0d requests in flight", m_flight.size()));
    m_pend = (dut_obi.req === 1'b1) && !grant;
    m_last_addr = dut_obi.addr;
    if (flush) begin
      m_path++;
      m_buffered = 0;
      m_req.was_waiting = 1'b1;
      m_target_req = 1'b0;
      if (halt) m_halted = 1'b1;
      if (m_halted) begin
        m_target_due = 1'b0;
        m_measure = 1'b0;
      end else begin
        m_pc = redirect_pc;
        m_req_addr = redirect_pc;
        m_target_due = 1'b1;
        m_measure = 1'b1;
        m_redir_cyc = m_cyc;
      end
    end
    m_cyc++;
  endtask

  task automatic model_reset;
    m_pc = BASE;
    m_req_addr = BASE;
    m_path = 0;
    m_halted = 1'b0;
    m_flight.delete();
    m_buffered = 0;
    m_pend = 1'b0;
    m_target_due = 1'b0;
    m_target_req = 1'b0;
    m_measure = 1'b0;
    m_last_err = 1'b0;
    m_cyc = 0;
  endtask

  // Observes the cycle that ends at this edge.
  always @(posedge clk) begin
    if (!rst_n) model_reset;
    else monitor_cycle;
  end

  // ---------------------------------------------------- stimulus -----------------------------------------------------
  int ready_pct = 100;  // how often decode is ready, in percent

  function automatic logic chance(input int pct);
    return int'($urandom_range(99)) < pct;
  endfunction

  function automatic logic [31:0] rand_target();
    return BASE + 32'(4 * $urandom_range(WORDS - 1));
  endfunction

  // Starts the next cycle with these inputs. On return that cycle has begun and its outputs are settled. redirect_pc_i
  // is junk while redirect_i is low.
  task automatic step(input logic redir = 1'b0, input logic [31:0] target = '0,
                      input logic hlt = 1'b0);
    drv_ready = chance(ready_pct);
    drv_redirect = redir;
    drv_redirect_pc = redir ? target : $urandom;
    drv_halt = hlt;
    @(posedge clk);
    #1;
  endtask

  task automatic steps(input int n);
    repeat (n) step();
  endtask

  // On return the first cycle after reset has begun. Leaves the previous activity, requests in flight included, to be
  // cleared by the reset.
  task automatic do_reset;
    drv_rst_n = 1'b0;
    steps(3);
    drv_rst_n = 1'b1;
    step();
  endtask

  int errors_before;

  task automatic begin_test(input string name, input int pct);
    test_name = name;
    ready_pct = pct;
    errors_before = num_errors;
    do_reset;
    for (int i = 0; i < C_NUM; i++) cnt[i] = 0;
  endtask

  // The case must have occurred in this sub-test.
  task automatic need(input case_e c);
    $display("  %-24s %-20s %0d", test_name, c.name(), cnt[c]);
    if (cnt[c] == 0) fail({"case never occurred: ", c.name()});
  endtask

  task automatic end_test;
    step();  // lets the monitor see the last cycle
    $display("%s %s", (num_errors == errors_before) ? "PASS" : "FAIL", test_name);
  endtask

  // Steps until n instructions have been transferred in this sub-test.
  task automatic run_transfers(input int n);
    int guard;
    guard = 0;
    while (cnt[C_TRANSFER] < n && guard < GUARD) begin
      step();
      guard++;
    end
    if (guard >= GUARD) fail("timed out waiting for transfers");
  endtask

  // ---------------------------------------------------- sub-tests ----------------------------------------------------
  task automatic test_straight_line;
    begin_test("straight_line", 100);
    run_transfers(500);
    // The first instruction is transferred in cycle 1, then one per cycle.
    if (!random_lat) begin
      check("first transfer in cycle", 32'(m_first_cyc), 32'd1);
      check("500th transfer in cycle", 32'(m_last_cyc), 32'd500);
    end
    need(C_TRANSFER);
    if (random_lat) need(C_TWO_IN_FLIGHT);
    end_test;
  endtask

  // A single refusal costs one cycle and not more (fetch.md section 5.1).
  task automatic test_single_hold;
    begin_test("single_hold", 100);
    run_transfers(20);
    ready_pct = 0;
    step();
    ready_pct = 100;
    run_transfers(100);
    check("100th transfer in cycle", 32'(m_last_cyc), 32'd101);
    need(C_HOLD);
    end_test;
  endtask

  task automatic test_random_ready;
    begin_test("random_ready", 50);
    run_transfers(1000);
    ready_pct = 0;  // a long hold: the buffer fills and the port goes idle
    steps(30);
    ready_pct = 50;
    run_transfers(1100);
    need(C_TRANSFER);
    need(C_HOLD);
    need(C_BUFFER_FULL);
    end_test;
  endtask

  task automatic test_random_redirect;
    begin_test("random_redirect", 50);
    repeat (6000) step(chance(5), rand_target());
    need(C_TRANSFER);
    need(C_REDIRECT);
    need(C_REDIR_DROP_READY);
    need(C_REDIR_DROP_HELD);
    need(C_REDIR_BUFFERED);
    need(C_DISCARD);
    need(C_REDIR_LATENCY);
    end_test;
  endtask

  // Redirects in the cycle after one with an ungranted request; the request is often still waiting then.
  task automatic test_redirect_while_ungranted;
    int guard;
    begin_test("redirect_while_ungranted", 80);
    guard = 0;
    while (cnt[C_REDIR_UNGRANTED] < 50 && guard < GUARD) begin
      step(dut_obi.req && !dut_obi.gnt, rand_target());
      steps($urandom_range(8));
      guard++;
    end
    steps(20);
    need(C_REDIR_UNGRANTED);
    need(C_DISCARD_UNGRANTED);
    end_test;
  endtask

  task automatic test_redirect_two_in_flight;
    int guard;
    begin_test("redirect_two_in_flight", 100);
    guard = 0;
    while (cnt[C_REDIR_TWO] < 50 && guard < GUARD) begin
      step(m_flight.size() == 2, rand_target());
      steps($urandom_range(8));
      guard++;
    end
    steps(20);
    need(C_REDIR_TWO);
    end_test;
  endtask

  task automatic test_second_redirect;
    begin_test("second_redirect", 70);
    repeat (100) begin
      step(1'b1, rand_target());
      steps($urandom_range(3));
      step(1'b1, rand_target());
      steps($urandom_range(12));
    end
    need(C_REDIR_SECOND);
    need(C_REDIR_SECOND_BUS);
    end_test;
  endtask

  // Each halt ends in a reset. The monitor checks that nothing is presented and that no new request starts; the wait is
  // longer than any pending response.
  task automatic test_halt;
    begin_test("halt", 50);
    repeat (60) begin
      repeat ($urandom_range(15)) step(chance(5), rand_target());
      step(.hlt(1'b1));
      if (chance(25)) step(.hlt(1'b1));
      steps(20);
      do_reset;
    end
    need(C_HALT);
    need(C_HALT_IN_FLIGHT);
    need(C_HALT_BUFFERED);
    if (random_lat) need(C_HALT_UNGRANTED);
    end_test;
  endtask

  task automatic test_halt_with_redirect;
    begin_test("halt_with_redirect", 50);
    repeat (40) begin
      steps($urandom_range(15));
      step(1'b1, rand_target(), 1'b1);
      steps(20);
      do_reset;
    end
    need(C_HALT_REDIRECT);
    end_test;
  endtask

  task automatic test_redirect_after_halt;
    begin_test("redirect_after_halt", 50);
    repeat (40) begin
      steps($urandom_range(15));
      step(.hlt(1'b1));
      steps($urandom_range(6));
      step(1'b1, rand_target());
      steps(20);
      do_reset;
    end
    need(C_REDIR_AFTER_HALT);
    end_test;
  endtask

  // Addresses outside the RAM, entered by a redirect or by running into them.
  task automatic test_fetch_err;
    logic [31:0] targets[5];
    int goal;
    begin_test("fetch_err", 60);
    targets = '{32'h0000_0000, BASE - 8, BASE + SIZE - 8, BASE + SIZE, 32'hFFFF_FFFC};
    foreach (targets[i]) begin
      step(1'b1, targets[i]);
      step();  // the redirect cycle is over: transfers now belong to the target
      goal = cnt[C_TRANSFER] + 8;
      run_transfers(goal);
    end
    need(C_ERR);
    need(C_GOOD_AFTER_ERR);
    end_test;
  endtask

  // Jumps to the last word of the RAM and away again a little later, like a jump at the end of memory: the unit has run
  // into the addresses behind it.
  task automatic test_wrong_path_err;
    begin_test("wrong_path_err", 100);
    repeat (150) begin
      step(1'b1, BASE + SIZE - 4);
      steps($urandom_range(8));
      step(1'b1, BASE + 32'(4 * $urandom_range(WORDS / 2)));
      steps($urandom_range(10));
    end
    need(C_ERR_DISCARD);
    need(C_ERR_DROP);
    end_test;
  endtask

  initial begin
    string lat;
    lat = "fixed";
    void'($value$plusargs("MEM_LAT=%s", lat));
    random_lat = (lat == "random");
    #1;  // after the model has cleared its memory
    for (int i = 0; i < SIZE; i += 4)
      {u_mem.mem[i+3], u_mem.mem[i+2], u_mem.mem[i+1], u_mem.mem[i]} = word_at(BASE + 32'(i));

    test_straight_line;
    if (!random_lat) test_single_hold;
    test_random_ready;
    test_random_redirect;
    if (random_lat) begin
      test_redirect_while_ungranted;
      test_redirect_two_in_flight;
    end else begin
      $display("SKIP redirect_while_ungranted, redirect_two_in_flight: need +MEM_LAT=random");
    end
    test_second_redirect;
    test_halt;
    test_halt_with_redirect;
    test_redirect_after_halt;
    test_fetch_err;
    test_wrong_path_err;

    if (num_errors == 0) $display("ALL TESTS PASSED");
    else $fatal(1, "%0d CHECK(S) FAILED", num_errors);
    $finish;
  end

  initial begin
    #50_000_000;
    $fatal(1, "global timeout");
  end

endmodule
