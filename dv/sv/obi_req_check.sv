// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Simulation-only check of OBI rule 1 (docs/arch/background/obi.md): a request that has not been granted stays on the
// bus, with the same address-phase signals, until it is granted. One instance watches one port; the program testbench
// instantiates it for the instruction port and the data port.
//
// Reset. The checks are off while rst_ni is low. Both cores already hold req high with BOOT_ADDR in reset, because
// their state allows a first request, and the memory model does not grant while rst_ni is low
// (docs/arch/blocks/fetch.md section 5.1). That request is not on the bus yet; it counts from the first cycle with
// rst_ni high. With the fastest memory it is granted in that cycle; with random latency the grant can come later, and
// the request must then stay.
module obi_req_check (
    input logic        clk_i,
    input logic        rst_ni,
    input logic        req_i,
    input logic        gnt_i,
    input logic [31:0] addr_i,
    input logic        we_i,
    input logic [ 3:0] be_i,
    input logic [31:0] wdata_i
);

  logic waiting;  // a request is on the bus and has not been granted
  assign waiting = req_i && !gnt_i;

  a_req_held :
  assert property (@(posedge clk_i) disable iff (!rst_ni) waiting |=> req_i)
  else $fatal(1, "obi_req_check: req dropped before the grant (OBI rule 1)");
  a_addr_stable :
  assert property (@(posedge clk_i) disable iff (!rst_ni) waiting |=> $stable(addr_i))
  else $fatal(1, "obi_req_check: addr changed before the grant (OBI rule 1)");
  a_we_stable :
  assert property (@(posedge clk_i) disable iff (!rst_ni) waiting |=> $stable(we_i))
  else $fatal(1, "obi_req_check: we changed before the grant (OBI rule 1)");
  a_be_stable :
  assert property (@(posedge clk_i) disable iff (!rst_ni) waiting |=> $stable(be_i))
  else $fatal(1, "obi_req_check: be changed before the grant (OBI rule 1)");
  a_wdata_stable :
  assert property (@(posedge clk_i) disable iff (!rst_ni) waiting |=> $stable(wdata_i))
  else $fatal(1, "obi_req_check: wdata changed before the grant (OBI rule 1)");

endmodule
