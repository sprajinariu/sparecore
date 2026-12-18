// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Build-time configuration of the core: one field per switchable feature and one constant per profile
// (docs/arch/core-pipeline.md section 6).
package sparecore_cfg_pkg;

  typedef enum logic {
    CORE_SIMPLE,   // sparecore_core_simple
    CORE_PIPELINE  // sparecore_core_pipeline
  } core_e;

  typedef struct packed {
    core_e core;
    logic  forwarding;  // pipeline core only: forward results from MEM and WB to EX
  } cfg_t;

  localparam cfg_t CFG_SIMPLE = '{core: CORE_SIMPLE, forwarding: 1'b0};
  localparam cfg_t CFG_STALL  = '{core: CORE_PIPELINE, forwarding: 1'b0};
  localparam cfg_t CFG_FWD    = '{core: CORE_PIPELINE, forwarding: 1'b1};

  // Profile names as given to make (CFG=<profile>), for the program testbench.
  function automatic bit cfg_name_known(string name);
    return (name == "simple") || (name == "stall") || (name == "fwd");
  endfunction

  // An unknown name gives CFG_FWD; the caller checks cfg_name_known.
  function automatic cfg_t cfg_from_name(string name);
    if (name == "simple") return CFG_SIMPLE;
    if (name == "stall") return CFG_STALL;
    return CFG_FWD;
  endfunction

endpackage
