// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Lint-only top for sparecore_core_pipeline: the core with its two OBI interfaces brought out as plain ports. Linting
// the core on its own leaves the subordinate-driven interface signals (gnt, rvalid, rdata, err) without a driver; here
// they are driven from top-level inputs, as a real system would. FORWARDING selects the profile: 0 is stall, 1 is fwd.
module sparecore_core_pipeline_lint_top #(
    parameter bit FORWARDING = 1'b1
) (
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

    // --- Data OBI port ---
    output logic        data_req_o,
    input  logic        data_gnt_i,
    output logic [31:0] data_addr_o,
    output logic        data_we_o,
    output logic [ 3:0] data_be_o,
    output logic [31:0] data_wdata_o,
    input  logic        data_rvalid_i,
    input  logic [31:0] data_rdata_i,
    input  logic        data_err_i,

    // --- Retire report ---
    output sparecore_pkg::rvfi_t rvfi_o
);

  obi_if instr_obi (
      .clk_i (clk_i),
      .rst_ni(rst_ni)
  );
  obi_if data_obi (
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

  assign data_req_o       = data_obi.req;
  assign data_addr_o      = data_obi.addr;
  assign data_we_o        = data_obi.we;
  assign data_be_o        = data_obi.be;
  assign data_wdata_o     = data_obi.wdata;
  assign data_obi.gnt     = data_gnt_i;
  assign data_obi.rvalid  = data_rvalid_i;
  assign data_obi.rdata   = data_rdata_i;
  assign data_obi.err     = data_err_i;

  sparecore_core_pipeline #(
      .CFG('{core: sparecore_cfg_pkg::CORE_PIPELINE, forwarding: FORWARDING})
  ) u_core (
      .clk_i    (clk_i),
      .rst_ni   (rst_ni),
      .instr_obi(instr_obi),
      .data_obi (data_obi),
      .rvfi_o   (rvfi_o)
  );

endmodule
