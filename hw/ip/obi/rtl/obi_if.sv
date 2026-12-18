// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// OBI bus bundle (signals as in docs/arch/background/obi.md section 3). Directions are from the manager (core) side.
interface obi_if (
    input logic clk_i,
    input logic rst_ni
);

  logic        req;
  logic        gnt;
  logic [31:0] addr;
  logic        we;
  logic [3:0]  be;
  logic [31:0] wdata;
  logic        rvalid;
  logic [31:0] rdata;
  logic        err;

  modport manager(
      input clk_i, rst_ni, gnt, rvalid, rdata, err,
      output req, addr, we, be, wdata
  );

  modport subordinate(
      input clk_i, rst_ni, req, addr, we, be, wdata,
      output gnt, rvalid, rdata, err
  );

  modport monitor(
      input clk_i, rst_ni, req, gnt, addr, we, be, wdata, rvalid, rdata, err
  );

endinterface
