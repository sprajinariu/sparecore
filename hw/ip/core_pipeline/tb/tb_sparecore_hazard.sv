// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Unit testbench of the hazard unit: one directed case per row of the decision tables S1-S9 and F1-F4 of
// docs/arch/blocks/hazard.md, a few special cases, then random cases against a reference model. Both values of
// FORWARDING are instantiated and driven by the same inputs.
`timescale 1ns / 1ps
module tb_sparecore_hazard;
  import sparecore_pipe_pkg::*;

  // Stage numbers of the older instructions, used as array indices
  localparam int EX  = 1;
  localparam int MEM = 2;
  localparam int WB  = 3;

  // Combinational DUTs: drive with blocking =, wait #1, check.
  logic       drv_id_valid = 1'b0;
  logic [4:0] drv_id_rs1 = '0;
  logic [4:0] drv_id_rs2 = '0;
  logic       drv_late = 1'b0;
  logic [4:0] drv_ex_rs1 = '0;
  logic [4:0] drv_ex_rs2 = '0;
  // Per older stage (index EX, MEM, WB; index 0 unused)
  logic       drv_valid           [1:3] = '{default: 1'b0};
  logic       drv_we              [1:3] = '{default: 1'b0};
  logic [4:0] drv_rd              [1:3] = '{default: '0};

  logic       stall_f0;
  logic       stall_f1;
  fwd_sel_e fwd1_f0, fwd2_f0, fwd1_f1, fwd2_f1;

  sparecore_hazard #(
      .FORWARDING(1'b0)
  ) u_dut_stall (
      .id_valid_i (drv_id_valid),
      .id_rs1_i   (drv_id_rs1),
      .id_rs2_i   (drv_id_rs2),
      .ex_valid_i (drv_valid[EX]),
      .ex_rd_we_i (drv_we[EX]),
      .ex_rd_i    (drv_rd[EX]),
      .ex_late_i  (drv_late),
      .ex_rs1_i   (drv_ex_rs1),
      .ex_rs2_i   (drv_ex_rs2),
      .mem_valid_i(drv_valid[MEM]),
      .mem_rd_we_i(drv_we[MEM]),
      .mem_rd_i   (drv_rd[MEM]),
      .wb_valid_i (drv_valid[WB]),
      .wb_rd_we_i (drv_we[WB]),
      .wb_rd_i    (drv_rd[WB]),
      .stall_id_o (stall_f0),
      .fwd_rs1_o  (fwd1_f0),
      .fwd_rs2_o  (fwd2_f0)
  );

  sparecore_hazard #(
      .FORWARDING(1'b1)
  ) u_dut_fwd (
      .id_valid_i (drv_id_valid),
      .id_rs1_i   (drv_id_rs1),
      .id_rs2_i   (drv_id_rs2),
      .ex_valid_i (drv_valid[EX]),
      .ex_rd_we_i (drv_we[EX]),
      .ex_rd_i    (drv_rd[EX]),
      .ex_late_i  (drv_late),
      .ex_rs1_i   (drv_ex_rs1),
      .ex_rs2_i   (drv_ex_rs2),
      .mem_valid_i(drv_valid[MEM]),
      .mem_rd_we_i(drv_we[MEM]),
      .mem_rd_i   (drv_rd[MEM]),
      .wb_valid_i (drv_valid[WB]),
      .wb_rd_we_i (drv_we[WB]),
      .wb_rd_i    (drv_rd[WB]),
      .stall_id_o (stall_f1),
      .fwd_rs1_o  (fwd1_f1),
      .fwd_rs2_o  (fwd2_f1)
  );

  integer num_errors = 0;
  // How often each table row was exercised: index 1..9 for S1-S9, 1..4 for F1-F4
  integer hits_s[1:9];
  integer hits_f[1:4];

  // ---------------------------------------------------------------------------
  // Reference model, written from the tables with a different structure than the RTL: look for the nearest older
  // instruction that writes the register, then decide from where it is.
  // ---------------------------------------------------------------------------

  // Nearest stage, from first to WB, whose instruction writes register r; 0 if none
  function automatic int nearest(input int first, input logic [4:0] r);
    int found = 0;
    for (int s = WB; s >= first; s--) begin
      if (drv_valid[s] === 1'b1 && drv_we[s] === 1'b1 && r !== 5'd0 && drv_rd[s] === r) found = s;
    end
    return found;
  endfunction

  // Does source register r of the instruction in ID force a stall?
  function automatic logic ref_stall_one(input logic fwd, input logic [4:0] r);
    int p = nearest(EX, r);
    if (fwd) return (p == EX) && drv_late;
    else return (p == EX) || (p == MEM);
  endfunction

  function automatic logic ref_stall(input logic fwd);
    return drv_id_valid && (ref_stall_one(fwd, drv_id_rs1) || ref_stall_one(fwd, drv_id_rs2));
  endfunction

  function automatic fwd_sel_e ref_fwd(input logic fwd, input logic [4:0] r);
    int p = nearest(MEM, r);
    if (!fwd || p == 0) return FWD_NONE;
    return (p == MEM) ? FWD_MEM : FWD_WB;
  endfunction

  // ---------------------------------------------------------------------------
  // Row coverage: classified from the match flags of the stages
  // ---------------------------------------------------------------------------

  function automatic logic stage_matches(input int s, input logic [4:0] r);
    return drv_valid[s] && drv_we[s] && (drv_rd[s] != 5'd0) && (drv_rd[s] == r);
  endfunction

  task automatic count_s(input logic [4:0] r);
    logic m_ex = stage_matches(EX, r);
    logic m_mem = stage_matches(MEM, r);
    logic m_wb = stage_matches(WB, r);
    // FORWARDING = 0: S1-S4
    if (m_ex) hits_s[1]++;
    else if (m_mem) hits_s[2]++;
    else if (m_wb) hits_s[3]++;
    else hits_s[4]++;
    // FORWARDING = 1: S5-S9
    if (m_ex && drv_late) hits_s[5]++;
    else if (m_ex) hits_s[6]++;
    else if (m_mem) hits_s[7]++;
    else if (m_wb) hits_s[8]++;
    else hits_s[9]++;
  endtask

  task automatic count_f(input logic [4:0] r);
    hits_f[1]++;  // FORWARDING = 0 always gives F1
    if (stage_matches(MEM, r)) hits_f[2]++;
    else if (stage_matches(WB, r)) hits_f[3]++;
    else hits_f[4]++;
  endtask

  // ---------------------------------------------------------------------------
  // Checking
  // ---------------------------------------------------------------------------

  task automatic fail(input string name, input string what);
    $display("FAIL %s: %s", name, what);
    num_errors = num_errors + 1;
  endtask

  // Compare both instances with the reference model. The forwarding outputs are compared only when EX holds an
  // instruction (hazard.md 5.2).
  task automatic check_ref(input string name);
    #1;
    if (stall_f0 !== ref_stall(1'b0))
      fail(name, $sformatf("stall (FORWARDING=0) got %b", stall_f0));
    if (stall_f1 !== ref_stall(1'b1))
      fail(name, $sformatf("stall (FORWARDING=1) got %b", stall_f1));
    if (drv_valid[EX]) begin
      if (fwd1_f0 !== ref_fwd(1'b0, drv_ex_rs1))
        fail(name, $sformatf("fwd_rs1 (FORWARDING=0) got %0d", fwd1_f0));
      if (fwd2_f0 !== ref_fwd(1'b0, drv_ex_rs2))
        fail(name, $sformatf("fwd_rs2 (FORWARDING=0) got %0d", fwd2_f0));
      if (fwd1_f1 !== ref_fwd(1'b1, drv_ex_rs1))
        fail(name, $sformatf("fwd_rs1 (FORWARDING=1) got %0d", fwd1_f1));
      if (fwd2_f1 !== ref_fwd(1'b1, drv_ex_rs2))
        fail(name, $sformatf("fwd_rs2 (FORWARDING=1) got %0d", fwd2_f1));
    end
    if (drv_id_valid) begin
      count_s(drv_id_rs1);
      count_s(drv_id_rs2);
    end
    if (drv_valid[EX]) begin
      count_f(drv_ex_rs1);
      count_f(drv_ex_rs2);
    end
  endtask

  // Directed case: the expected values are written down in the test itself, and the reference model must agree as well.
  task automatic check_dir(input string name, input logic exp_stall0, input logic exp_stall1,
                           input fwd_sel_e exp_fwd1_rs1, input fwd_sel_e exp_fwd1_rs2);
    #1;
    if (stall_f0 !== exp_stall0)
      fail(name, $sformatf("stall (FORWARDING=0) got %b expected %b", stall_f0, exp_stall0));
    if (stall_f1 !== exp_stall1)
      fail(name, $sformatf("stall (FORWARDING=1) got %b expected %b", stall_f1, exp_stall1));
    // With a bubble in EX the forwarding outputs do not matter (hazard.md 5.2)
    if (drv_valid[EX]) begin
      if (fwd1_f0 !== FWD_NONE || fwd2_f0 !== FWD_NONE)
        fail(name, "FORWARDING=0 must give FWD_NONE");
      if (fwd1_f1 !== exp_fwd1_rs1)
        fail(name, $sformatf("fwd_rs1 got %0d expected %0d", fwd1_f1, exp_fwd1_rs1));
      if (fwd2_f1 !== exp_fwd1_rs2)
        fail(name, $sformatf("fwd_rs2 got %0d expected %0d", fwd2_f1, exp_fwd1_rs2));
    end
    check_ref(name);
    if (num_errors == 0) $display("PASS %s", name);
  endtask

  // Idle: no instruction in any stage, all registers 0
  task automatic idle;
    drv_id_valid = 1'b0;
    drv_id_rs1 = '0;
    drv_id_rs2 = '0;
    drv_late = 1'b0;
    drv_ex_rs1 = '0;
    drv_ex_rs2 = '0;
    for (int s = EX; s <= WB; s++) begin
      drv_valid[s] = 1'b0;
      drv_we[s] = 1'b0;
      drv_rd[s] = '0;
    end
  endtask

  // Set one older stage: valid, writes a register, destination
  task automatic stage(input int s, input logic we, input logic [4:0] rd);
    drv_valid[s] = 1'b1;
    drv_we[s] = we;
    drv_rd[s] = rd;
  endtask

  // ---------------------------------------------------------------------------
  // Random stimulus
  // ---------------------------------------------------------------------------

  integer seed = 1;

  function automatic logic [4:0] rnd_reg();
    // Mostly small numbers, so that matches are frequent
    if ($urandom_range(9) < 8) return 5'($urandom_range(3));
    return 5'($urandom_range(31));
  endfunction

  function automatic logic rnd_flag();
    return ($urandom_range(9) < 8);
  endfunction

  initial begin
    for (int i = 1; i <= 9; i++) hits_s[i] = 0;
    for (int i = 1; i <= 4; i++) hits_f[i] = 0;
    if ($value$plusargs("MEM_SEED=%d", seed)) $display("random seed %0d", seed);
    void'($urandom(seed));

    // --- Table S: stall decision, rs1 of ID is x5 ---
    // S1: FORWARDING=0, producer in EX
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 5;
    stage(EX, 1, 5);
    check_dir("S1 stall-only, producer in EX", 1, 0, FWD_NONE, FWD_NONE);
    // S2: FORWARDING=0, producer in MEM
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 5;
    stage(MEM, 1, 5);
    check_dir("S2 stall-only, producer in MEM", 1, 0, FWD_NONE, FWD_NONE);
    // S3: FORWARDING=0, producer in WB only
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 5;
    stage(WB, 1, 5);
    check_dir("S3 stall-only, producer in WB", 0, 0, FWD_NONE, FWD_NONE);
    // S4: no producer
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 5;
    stage(EX, 1, 6);
    stage(MEM, 1, 7);
    stage(WB, 1, 8);
    check_dir("S4 no producer", 0, 0, FWD_NONE, FWD_NONE);
    // S5: FORWARDING=1, late producer in EX
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 5;
    stage(EX, 1, 5);
    drv_late = 1;
    check_dir("S5 late producer in EX", 1, 1, FWD_NONE, FWD_NONE);
    // S6: FORWARDING=1, early producer in EX
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 5;
    stage(EX, 1, 5);
    check_dir("S6 early producer in EX", 1, 0, FWD_NONE, FWD_NONE);
    // S7: FORWARDING=1, producer in MEM
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 5;
    stage(MEM, 1, 5);
    check_dir("S7 producer in MEM", 1, 0, FWD_NONE, FWD_NONE);
    // S8: producer in WB only
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 5;
    stage(WB, 1, 5);
    check_dir("S8 producer in WB", 0, 0, FWD_NONE, FWD_NONE);
    // S9: no producer
    idle();
    drv_id_valid = 1;
    drv_id_rs1 = 5;
    drv_late = 1;
    check_dir("S9 no producer, late flag set", 0, 0, FWD_NONE, FWD_NONE);
    // The same through rs2
    idle();
    drv_id_valid = 1;
    drv_id_rs2   = 9;
    stage(EX, 1, 9);
    drv_late = 1;
    check_dir("S5 through rs2", 1, 1, FWD_NONE, FWD_NONE);
    idle();
    drv_id_valid = 1;
    drv_id_rs2   = 9;
    stage(MEM, 1, 9);
    check_dir("S2 through rs2", 1, 0, FWD_NONE, FWD_NONE);

    // --- Table F: forwarding decision, rs1 of EX is x5, rs2 is x6 ---
    // F1 is every FORWARDING=0 result with these cases (always FWD_NONE). F2: producer in MEM
    idle();
    stage(EX, 1, 20);
    drv_ex_rs1 = 5;
    stage(MEM, 1, 5);
    check_dir("F2 from MEM", 0, 0, FWD_MEM, FWD_NONE);
    // F3: producer in WB only
    idle();
    stage(EX, 1, 20);
    drv_ex_rs1 = 5;
    stage(WB, 1, 5);
    check_dir("F3 from WB", 0, 0, FWD_WB, FWD_NONE);
    // F4: no producer
    idle();
    stage(EX, 1, 20);
    drv_ex_rs1 = 5;
    stage(MEM, 1, 6);
    stage(WB, 1, 7);
    check_dir("F4 no producer", 0, 0, FWD_NONE, FWD_NONE);
    // rs2 alone
    idle();
    stage(EX, 1, 20);
    drv_ex_rs2 = 6;
    stage(MEM, 1, 6);
    check_dir("F2 through rs2", 0, 0, FWD_NONE, FWD_MEM);
    idle();
    stage(EX, 1, 20);
    drv_ex_rs2 = 6;
    stage(WB, 1, 6);
    check_dir("F3 through rs2", 0, 0, FWD_NONE, FWD_WB);

    // --- Special cases ---
    // x0 as destination with write enable never matches, in any stage
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 0;
    drv_id_rs2   = 0;
    stage(EX, 1, 0);
    drv_late = 1;
    stage(MEM, 1, 0);
    stage(WB, 1, 0);
    check_dir("x0_never_hazard (ID)", 0, 0, FWD_NONE, FWD_NONE);
    idle();
    drv_ex_rs1 = 0;
    drv_ex_rs2 = 0;
    stage(EX, 1, 3);
    stage(MEM, 1, 0);
    stage(WB, 1, 0);
    check_dir("x0_never_hazard (EX)", 0, 0, FWD_NONE, FWD_NONE);
    // A stage that does not write (we=0) is no producer
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 5;
    drv_ex_rs1   = 5;
    stage(EX, 0, 5);
    drv_late = 1;
    stage(MEM, 0, 5);
    stage(WB, 0, 5);
    check_dir("no write enable, no match", 0, 0, FWD_NONE, FWD_NONE);
    // A bubble (valid = 0) is no producer, even with we and the register set
    idle();
    drv_id_valid = 1;
    drv_id_rs1 = 5;
    drv_ex_rs1 = 5;
    drv_late = 1;
    drv_valid[EX] = 0;
    drv_we[EX] = 1;
    drv_rd[EX] = 5;
    drv_valid[MEM] = 0;
    drv_we[MEM] = 1;
    drv_rd[MEM] = 5;
    drv_valid[WB] = 0;
    drv_we[WB] = 1;
    drv_rd[WB] = 5;
    check_dir("invalid_stage_ignored", 0, 0, FWD_NONE, FWD_NONE);
    // An empty ID never stalls
    idle();
    drv_id_valid = 0;
    drv_id_rs1   = 5;
    drv_id_rs2   = 5;
    stage(EX, 1, 5);
    drv_late = 1;
    check_dir("empty ID never stalls", 0, 0, FWD_NONE, FWD_NONE);
    // MEM and WB both write x5: MEM is younger and wins
    idle();
    stage(EX, 1, 20);
    drv_ex_rs1 = 5;
    drv_ex_rs2 = 5;
    stage(MEM, 1, 5);
    stage(WB, 1, 5);
    check_dir("mem_beats_wb", 0, 0, FWD_MEM, FWD_MEM);
    // MEM does not write (we=0), WB does: WB is used
    idle();
    stage(EX, 1, 20);
    drv_ex_rs1 = 5;
    stage(MEM, 0, 5);
    stage(WB, 1, 5);
    check_dir("mem without write enable, wb used", 0, 0, FWD_WB, FWD_NONE);
    // rs1 from MEM, rs2 from WB
    idle();
    stage(EX, 1, 20);
    drv_ex_rs1 = 5;
    drv_ex_rs2 = 6;
    stage(MEM, 1, 5);
    stage(WB, 1, 6);
    check_dir("rs1_and_rs2_differ", 0, 0, FWD_MEM, FWD_WB);
    // Only the second source causes the stall
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 1;
    drv_id_rs2   = 2;
    stage(EX, 1, 2);
    check_dir("stall from rs2 only", 1, 0, FWD_NONE, FWD_NONE);
    // A bubble in EX still lets ID wait for a producer in MEM (stall-only)
    idle();
    drv_id_valid = 1;
    drv_id_rs1   = 5;
    stage(MEM, 1, 5);
    drv_valid[EX] = 0;
    check_dir("EX bubble, producer in MEM", 1, 0, FWD_NONE, FWD_NONE);

    // --- Random cases ---
    for (int i = 0; i < 10000; i++) begin
      drv_id_valid = rnd_flag();
      drv_id_rs1 = rnd_reg();
      drv_id_rs2 = rnd_reg();
      drv_ex_rs1 = rnd_reg();
      drv_ex_rs2 = rnd_reg();
      drv_late = ($urandom_range(1) == 1);
      for (int s = EX; s <= WB; s++) begin
        drv_valid[s] = rnd_flag();
        drv_we[s] = rnd_flag();
        drv_rd[s] = rnd_reg();
      end
      check_ref($sformatf("random case %0d", i));
    end

    // --- Every table row must have been exercised ---
    for (int i = 1; i <= 9; i++) begin
      $display("row S%0d hit %0d times", i, hits_s[i]);
      if (hits_s[i] == 0) fail($sformatf("row S%0d", i), "never exercised");
    end
    for (int i = 1; i <= 4; i++) begin
      $display("row F%0d hit %0d times", i, hits_f[i]);
      if (hits_f[i] == 0) fail($sformatf("row F%0d", i), "never exercised");
    end

    if (num_errors == 0) $display("ALL TESTS PASSED");
    else $fatal(1, "%0d TEST(S) FAILED", num_errors);
    $finish;
  end
endmodule
