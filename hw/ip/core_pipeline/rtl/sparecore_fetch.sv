// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Fetch unit of the pipeline core (stage IF): docs/arch/blocks/fetch.md.
//
// Requests instructions at consecutive addresses, with up to two requests in flight, and presents them to decode in
// order. An instruction passes through up to four places, and the signals are named after them:
//
//   req_*     the request on the bus; held there until it is granted
//   flight_*  granted requests whose response has not arrived: address, and whether the response is to be discarded
//   resp_*    the response arriving in this cycle
//   buf_*     instructions that arrived while decode was held
//
// The instruction presented to decode is the oldest one: the first in the buffer, or the response itself if the buffer
// is empty.
//
// flight and buf are small queues. Both keep their oldest entry at index 0 and shift down when it leaves. A request
// needs a free place: entries in both queues together are at most two, so a response always finds room in the buffer.
//
// A redirect or a halt empties the buffer and marks everything on the bus as to be discarded. The request outputs
// depend on registers only, so it shows on the port in the next cycle.
module sparecore_fetch #(
    parameter logic [31:0] BOOT_ADDR = sparecore_pkg::BOOT_ADDR
) (
    // --- Clock and reset ---
    input logic clk_i,
    input logic rst_ni,  // active-low reset, asynchronous assertion

    // --- OBI instruction port (manager side, reads only) ---
    obi_if.manager instr_obi,

    // --- To decode ---
    output logic        valid_o,  // an instruction is presented
    input  logic        ready_i,  // decode takes it at the end of this cycle
    output logic [31:0] pc_o,
    output logic [31:0] insn_o,   // 0 if err_o
    output logic        err_o,    // the fetch response carried err

    // --- From the later stages ---
    input logic        redirect_i,     // drop everything, continue at redirect_pc_i
    input logic [31:0] redirect_pc_i,  // multiple of 4
    input logic        halt_i          // drop everything, stop until reset
);

  // ------------------------------------------------------ types ------------------------------------------------------
  typedef struct packed {
    logic [31:0] addr;
    logic        discard;  // belongs to an abandoned path: ignore the response
  } request_t;

  typedef struct packed {
    logic [31:0] pc;
    logic [31:0] insn;
    logic        err;
  } fetched_t;

  // One structure per section, for the registers of that section
  typedef struct packed {
    logic        halted;      // no new requests until reset
    logic [31:0] next_pc;     // address of the next new request
    logic        held_valid;  // held was on the bus and not granted: send it again
    request_t    held;
  } request_state_t;

  typedef struct packed {
    request_t [1:0] entry;  // oldest at index 0
    logic     [1:0] cnt;    // 0 to 2
  } flight_t;

  typedef struct packed {
    fetched_t [1:0] entry;  // oldest at index 0
    logic     [1:0] cnt;    // 0 to 2
  } buffer_t;

  // ------------------------------------------------- state registers -------------------------------------------------
  request_state_t  request;    // section Request
  flight_t         flight_q;   // section Requests in flight
  buffer_t         buf_q;      // section Buffer

  // ------------------------------------------------ next-state values ------------------------------------------------
  flight_t         flight_d;
  buffer_t         buf_d;

  // -------------------------------------------------- combinational --------------------------------------------------
  logic            flush;         // redirect or halt: abandon the current path

  // Request
  logic            has_room;      // credit rule: a new request may go out
  logic            req_new;       // a new request goes out in this cycle
  logic            req_valid;     // a request is on the bus, new or held
  request_t        req_cur;       // that request
  logic            req_granted;

  // Response
  logic            resp_wanted;   // a response arrives that is not to be discarded
  fetched_t        resp_insn;     // the instruction it carries

  // Presented instruction
  fetched_t        oldest;
  logic            oldest_taken;  // decode takes it, so it leaves the unit

  assign flush = redirect_i || halt_i;

  // ===================================================================================================================
  // Request
  // ===================================================================================================================

  // Either the request that waits for its grant, or a new one if there is room. Registers only: no ready_i, redirect_i,
  // halt_i or rvalid in this decision.
  assign has_room    = ({1'b0, flight_q.cnt} + {1'b0, buf_q.cnt}) < 3'd2;
  assign req_new     = !request.held_valid && !request.halted && has_room;
  assign req_valid   = request.held_valid || req_new;
  assign req_cur     = request.held_valid ? request.held : '{addr: request.next_pc, discard: 1'b0};
  assign req_granted = req_valid && instr_obi.gnt;

  assign instr_obi.req   = req_valid;
  assign instr_obi.addr  = req_cur.addr;
  assign instr_obi.we    = 1'b0;
  assign instr_obi.be    = 4'b1111;
  assign instr_obi.wdata = '0;

  // An ungranted request stays on the bus, even if its path is abandoned.
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      request <= '{halted: 1'b0, next_pc: BOOT_ADDR, held_valid: 1'b0, held: '0};
    end else begin
      request.halted     <= request.halted || halt_i;
      request.held_valid <= req_valid && !instr_obi.gnt;
      request.held       <= '{addr: req_cur.addr, discard: req_cur.discard || flush};

      if      (redirect_i) request.next_pc <= redirect_pc_i;
      else if (req_new)    request.next_pc <= request.next_pc + 32'd4;
    end
  end

  // ===================================================================================================================
  // Requests in flight
  // ===================================================================================================================

  // A granted request enters the queue, its response takes it out. Responses come in request order, so a response
  // belongs to entry 0.
  always_comb begin
    flight_d = flight_q;
    if (instr_obi.rvalid) begin
      flight_d.entry[0] = flight_q.entry[1];
      flight_d.cnt      = flight_q.cnt - 2'd1;
    end
    // Grants happen only with has_room, so the entry written is 0 or 1.
    if (req_granted) begin
      flight_d.entry[flight_d.cnt[0]] = req_cur;
      flight_d.cnt                    = flight_d.cnt + 2'd1;
    end
    // Marks both entries; the mark on an unused one is overwritten with the entry.
    if (flush) begin
      flight_d.entry[0].discard = 1'b1;
      flight_d.entry[1].discard = 1'b1;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) flight_q <= '0;
    else flight_q <= flight_d;
  end

  // ===================================================================================================================
  // Response
  // ===================================================================================================================

  assign resp_wanted    = instr_obi.rvalid && !flight_q.entry[0].discard;
  assign resp_insn.pc   = flight_q.entry[0].addr;
  assign resp_insn.insn = instr_obi.err ? '0 : instr_obi.rdata;
  assign resp_insn.err  = instr_obi.err;

  // ===================================================================================================================
  // Presented instruction
  // ===================================================================================================================

  // The oldest instruction: the buffer first, else the response arriving now.
  assign oldest  = (buf_q.cnt != 2'd0) ? buf_q.entry[0] : resp_insn;
  assign valid_o = (buf_q.cnt != 2'd0) || resp_wanted;
  assign pc_o    = oldest.pc;
  assign insn_o  = oldest.insn;
  assign err_o   = oldest.err;

  assign oldest_taken = valid_o && ready_i;

  // ===================================================================================================================
  // Buffer
  // ===================================================================================================================

  // An arriving instruction is added behind the others, then the oldest leaves if decode takes it. With an empty buffer
  // both can be the same instruction: it then passes through without being stored.
  always_comb begin
    buf_d = buf_q;
    if (resp_wanted) begin
      buf_d.entry[buf_q.cnt[0]] = resp_insn;  // the credit rule leaves a free entry
      buf_d.cnt                 = buf_q.cnt + 2'd1;
    end
    if (oldest_taken) begin
      buf_d.entry[0] = buf_d.entry[1];
      buf_d.cnt      = buf_d.cnt - 2'd1;
    end
    if (flush) buf_d.cnt = 2'd0;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) buf_q <= '0;
    else buf_q <= buf_d;
  end

  // ===================================================================================================================
  // Assertions
  // ===================================================================================================================

  // No reset qualifier is needed. In tb_top the memory model clears rvalid at the first clock edge with rst_ni low and
  // reset is applied only once, before the first request. tb_sparecore_fetch resets many times and masks rvalid while
  // reset is active. The later stages raise no redirect in reset. The unit itself holds req high in reset (its
  // registers allow a first request); the model does not grant it until rst_ni is high.

  // OBI rule 2: memory answers only requests it has granted.
  a_resp_has_request :
  assert property (@(posedge clk_i) instr_obi.rvalid |-> (flight_q.cnt != 2'd0));
  // The credit rule: a response always finds a free buffer entry.
  a_credit :
  assert property (@(posedge clk_i) ({1'b0, flight_q.cnt} + {1'b0, buf_q.cnt}) <= 3'd2);
   //. Targets are multiples of 4: EX halts the core on a misaligned one.
  a_target_aligned :
  assert property (@(posedge clk_i) (redirect_i && !halt_i) |-> (redirect_pc_i[1:0] == 2'b00));

endmodule
