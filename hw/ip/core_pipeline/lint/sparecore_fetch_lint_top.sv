// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Lint-only top for sparecore_fetch: the unit with its OBI interface brought out as plain ports. Linting the unit on
// its own leaves the subordinate-driven interface signals (gnt, rvalid, rdata, err) without a driver; here they are
// driven from top-level inputs, as a real system would.
module sparecore_fetch_lint_top (
    input logic clk_i,
    input logic rst_ni,

    // --- Instruction OBI port ---
    output logic        instr_req_o,
    input  logic        instr_gnt_i,
    output logic [31:0] instr_addr_o,
    output logic        instr_we_o,
    output logic [ 3:0] instr_be_o,
    output logic [31:0] instr_wdata_o,
    input  logic        instr_rvalid_i,
    input  logic [31:0] instr_rdata_i,
    input  logic        instr_err_i,

    // --- To decode ---
    output logic        valid_o,
    input  logic        ready_i,
    output logic [31:0] pc_o,
    output logic [31:0] insn_o,
    output logic        err_o,

    // --- From the later stages ---
    input logic        redirect_i,
    input logic [31:0] redirect_pc_i,
    input logic        halt_i
);

  obi_if instr_obi (
      .clk_i (clk_i),
      .rst_ni(rst_ni)
  );

  assign instr_req_o      = instr_obi.req;
  assign instr_addr_o     = instr_obi.addr;
  assign instr_we_o       = instr_obi.we;
  assign instr_be_o       = instr_obi.be;
  assign instr_wdata_o    = instr_obi.wdata;
  assign instr_obi.gnt    = instr_gnt_i;
  assign instr_obi.rvalid = instr_rvalid_i;
  assign instr_obi.rdata  = instr_rdata_i;
  assign instr_obi.err    = instr_err_i;

  sparecore_fetch u_fetch (
      .clk_i        (clk_i),
      .rst_ni       (rst_ni),
      .instr_obi    (instr_obi),
      .valid_o      (valid_o),
      .ready_i      (ready_i),
      .pc_o         (pc_o),
      .insn_o       (insn_o),
      .err_o        (err_o),
      .redirect_i   (redirect_i),
      .redirect_pc_i(redirect_pc_i),
      .halt_i       (halt_i)
  );

endmodule
