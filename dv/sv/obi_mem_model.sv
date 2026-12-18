// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Simulation-only memory with two OBI subordinate ports (instruction and data) over one shared byte array. Not
// synthesizable.
//
// Plusargs:
//   +HEX=<file>        byte image from objcopy -O verilog, addresses are byte offsets from BASE (optional: no file
//                      means zero memory)
//   +MEM_LAT=fixed     gnt in the request cycle, rvalid one cycle after the grant (default)
//   +MEM_LAT=random    grant delayed 0-3 cycles, response 1-4 cycles after the grant, never before the previous
//                      response of the port
//   +MEM_SEED=<n>      seed of all random choices (default 1)
//
// Addressing: the word at (addr - BASE) with addr[1:0] ignored. Reads return the whole word, writes update the bytes
// whose be bit is set. An address outside [BASE, BASE + SIZE) is answered with err = 1, rdata = 0, no write. Outside a
// response cycle rdata and err are 0. The hazard program fault_held (sw/hazard/fault_held.S) relies on rdata being 0
// there: the core then computes the misaligned address 0 + 2 from the operand that has not arrived, and the program
// checks that the core does not halt on it. With another value, the address could happen to be aligned and the test
// would check nothing.
module obi_mem_model
  import sparecore_pkg::*;
#(
    parameter logic [31:0] BASE = MEM_BASE,
    parameter int unsigned SIZE = MEM_SIZE
) (
    input logic clk_i,
    input logic rst_ni,

    obi_if.subordinate instr_obi,
    obi_if.subordinate data_obi
);

  typedef struct {
    logic [31:0] rdata;
    logic        err;
    longint      due;  // cycle in which rvalid is high
  } resp_t;

  logic [7:0] mem[SIZE];

  bit         random_mode;
  string      lat_mode;
  string      hex_file;
  int         seed;
  longint     cycle;

  // Per-port view of the two interfaces
  logic        req    [2];
  logic [31:0] addr   [2];
  logic        we     [2];
  logic [ 3:0] be     [2];
  logic [31:0] wdata  [2];
  logic        gnt    [2];
  logic        rvalid [2];
  logic [31:0] rdata  [2];
  logic        err    [2];

  // Per-port state
  int     gnt_wait[2];  // cycles of request still to wait before the grant
  longint last_due [2];  // due cycle of the last queued response
  resp_t  rq       [2][$];

  assign req[0] = instr_obi.req;
  assign addr[0] = instr_obi.addr;
  assign we[0] = instr_obi.we;
  assign be[0] = instr_obi.be;
  assign wdata[0] = instr_obi.wdata;
  assign req[1] = data_obi.req;
  assign addr[1] = data_obi.addr;
  assign we[1] = data_obi.we;
  assign be[1] = data_obi.be;
  assign wdata[1] = data_obi.wdata;

  assign instr_obi.gnt = gnt[0];
  assign instr_obi.rvalid = rvalid[0];
  assign instr_obi.rdata = rdata[0];
  assign instr_obi.err = err[0];
  assign data_obi.gnt = gnt[1];
  assign data_obi.rvalid = rvalid[1];
  assign data_obi.rdata = rdata[1];
  assign data_obi.err = err[1];

  // Grant: combinational on req, held back while a delay is pending.
  always_comb begin
    for (int p = 0; p < 2; p++) begin
      gnt[p] = rst_ni && req[p] && (gnt_wait[p] == 0);
    end
  end

  // Performs the access of one granted request and returns its response.
  function automatic resp_t access(input logic [31:0] a, input logic w, input logic [3:0] b,
                                   input logic [31:0] d);
    resp_t r;
    logic [31:0] off;
    r.rdata = '0;
    r.err = 1'b0;
    r.due = 0;
    if ((a < BASE) || ((a - BASE) >= SIZE)) begin
      r.err = 1'b1;
    end else begin
      off = {(a - BASE) >> 2, 2'b00};
      if (w) begin
        for (int i = 0; i < 4; i++) if (b[i]) mem[off+i] = d[8*i+:8];
      end else begin
        r.rdata = {mem[off+3], mem[off+2], mem[off+1], mem[off]};
      end
    end
    return r;
  endfunction

  function automatic int next_gnt_wait();
    return random_mode ? int'($urandom_range(3)) : 0;
  endfunction

  initial begin
    for (int i = 0; i < SIZE; i++) mem[i] = 8'h00;
    lat_mode = "fixed";
    seed = 1;
    void'($value$plusargs("MEM_LAT=%s", lat_mode));
    void'($value$plusargs("MEM_SEED=%d", seed));
    if (lat_mode == "random") random_mode = 1'b1;
    else if (lat_mode == "fixed") random_mode = 1'b0;
    else $fatal(1, "obi_mem_model: +MEM_LAT must be fixed or random, got '%s'", lat_mode);
    void'($urandom(seed));
    if ($value$plusargs("HEX=%s", hex_file)) begin
      int fd;
      fd = $fopen(hex_file, "r");
      if (fd == 0) $fatal(1, "obi_mem_model: cannot open +HEX file '%s'", hex_file);
      $fclose(fd);
      $readmemh(hex_file, mem);
    end
    cycle = 0;
    for (int p = 0; p < 2; p++) begin
      gnt_wait[p] = 0;
      last_due[p] = 0;
      rvalid[p] = 1'b0;
      rdata[p] = '0;
      err[p] = 1'b0;
    end
  end

  always @(posedge clk_i) begin
    cycle <= cycle + 1;
    for (int p = 0; p < 2; p++) begin
      if (!rst_ni) begin
        rq[p].delete();
        gnt_wait[p] <= next_gnt_wait();
        last_due[p] <= 0;
        rvalid[p] <= 1'b0;
        rdata[p] <= '0;
        err[p] <= 1'b0;
      end else begin
        resp_t r;
        longint due_new;
        longint last;
        last = last_due[p];
        // Grant handshake of the cycle that just ended
        if (req[p] && gnt_wait[p] == 0) begin
          r = access(addr[p], we[p], be[p], wdata[p]);
          due_new = cycle + (random_mode ? longint'($urandom_range(3) + 1) : 1);
          if (due_new <= last) due_new = last + 1;  // keep request order
          r.due = due_new;
          rq[p].push_back(r);
          last = due_new;
          gnt_wait[p] <= next_gnt_wait();
        end else if (req[p]) begin
          gnt_wait[p] <= gnt_wait[p] - 1;
        end
        last_due[p] <= last;
        // Response for the next cycle
        if (rq[p].size() > 0 && rq[p][0].due <= cycle + 1) begin
          r = rq[p].pop_front();
          rvalid[p] <= 1'b1;
          rdata[p] <= r.rdata;
          err[p] <= r.err;
        end else begin
          rvalid[p] <= 1'b0;
          rdata[p] <= '0;
          err[p] <= 1'b0;
        end
      end
    end
  end

endmodule
