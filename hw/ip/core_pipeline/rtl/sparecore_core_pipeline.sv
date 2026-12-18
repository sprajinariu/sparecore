// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// 5-stage in-order RV32I pipeline core: docs/arch/core-pipeline.md.
//
// HOW TO READ THIS FILE
//
// Part 1 goes through the stages from left to right. Each section works on the one instruction in its stage and builds
// what the stage hands to the next one:
//
//   stage | works on | does                                        | hands over
//   ------+----------+---------------------------------------------+-----------
//   IF    | -        | sends the fetch requests (sparecore_fetch)  | id
//   ID    | id       | decodes, reads the registers                | id_to_ex
//   EX    | ex_pipe  | computes, decides branches, finds faults    | ex_to_mem
//   MEM   | mem_pipe | sends the data request                      | mem_to_wb
//   WB    | wb_pipe  | takes the data response, writes rd, retires | -
//
// Part 2 connects the stages. This is where an instruction depends on the others in the pipeline:
//
//   Data hazards         must ID wait for a register, where does EX take its operands from
//   Pipeline control     which stages hold, drop or pass on their instruction
//   Pipeline registers   ex_pipe, mem_pipe and wb_pipe, loaded as the control says
//   Retire report        rvfi_o
//
// NAMES
//
// The instruction in a stage: id as the fetch unit presents it, and the pipeline registers ex_pipe, mem_pipe and
// wb_pipe; so ex_pipe.pc is the address of the instruction in EX. The prefix of every other signal is the stage whose
// instruction it belongs to: ex_fault is about the instruction in EX, wb_retire about the one in WB. So mem_ always
// means the stage MEM; the data memory port is data_obi.
//
// Two suffixes of control signals:
//   <stage>_hold     the stage keeps its content in this cycle
//   <stage>_flush    the instruction in the stage is dropped in this cycle
module sparecore_core_pipeline
  import rv32i_pkg::*;
  import sparecore_pipe_pkg::*;
#(
    parameter logic [31:0] BOOT_ADDR = sparecore_pkg::BOOT_ADDR,
    parameter sparecore_cfg_pkg::cfg_t CFG = sparecore_cfg_pkg::CFG_FWD
) (
    // --- Clock and reset ---
    input logic clk_i,
    input logic rst_ni,  // active-low reset, asynchronous assertion

    // --- OBI ports (manager side) ---
    obi_if.manager instr_obi,  // instruction fetch
    obi_if.manager data_obi,   // loads and stores

    // --- Retire report ---
    output sparecore_pkg::rvfi_t rvfi_o
);

  // ----------------------------------------------- pipeline registers ------------------------------------------------
  // Each is named after the stage that works on it, not after the one that fills it.
  ex_stage_t     ex_pipe;
  mem_wb_stage_t mem_pipe;
  mem_wb_stage_t wb_pipe;

  // Sequence tag of the instruction in ID, for tracing in simulation only. Every instruction presented in ID gets the
  // next number, also if it is flushed there, and carries it along as the field seq. A stage whose tag is the same as
  // in the last cycle holds the same instruction; two passes of a one-instruction loop have the same PC but different
  // tags. Nothing else depends on the tags, so synthesis removes them.
  logic [31:0] id_seq;

  // ---------------------------------------------------- handover -----------------------------------------------------
  // What each stage passes on. The valid bit is set by the pipeline control.
  ex_stage_t     id_to_ex;
  mem_wb_stage_t ex_to_mem;
  mem_wb_stage_t mem_to_wb;

  // ------------------------------------------------------- ID --------------------------------------------------------
  id_stage_t   id;               // the instruction presented by the fetch unit
  decoded_t    id_dec;
  logic [31:0] id_rf_rs1_rdata;  // as read from the register file
  logic [31:0] id_rf_rs2_rdata;
  logic [31:0] id_rs1_rdata;     // after the pass-through from WB
  logic [31:0] id_rs2_rdata;

  // ------------------------------------------------------- EX --------------------------------------------------------
  logic [31:0] ex_rs1_rdata;     // operands after forwarding: use these, not ex_pipe.rs*
  logic [31:0] ex_rs2_rdata;
  sparecore_pkg::execute_result_t ex_result;  // what the execute step computed
  logic        ex_fault;         // must not execute; found in ID or in EX

  // ------------------------------------------------------- MEM -------------------------------------------------------
  logic        mem_is_access;    // load or store
  logic        mem_grant_wait;   // the data request is out and not granted yet

  // ------------------------------------------------------- WB --------------------------------------------------------
  logic        wb_is_access;     // load or store
  logic        wb_resp_wait;     // the data response has not arrived yet
  logic        wb_data_err;      // the data response arrives and carries err
  logic        wb_retire;        // the instruction completes in this cycle
  logic        wb_halt;          // the instruction stops the core in this cycle
  logic        wb_rf_we;
  logic [31:0] wb_load_data;     // sign- or zero-extended
  logic [31:0] wb_rd_wdata;      // value for rd
  sparecore_pkg::retired_t wb_retired;  // what the retire report says about the instruction in WB

  // -------------------------------------------------- data hazards ---------------------------------------------------
  logic        id_hazard_stall;  // a source register of ID is not available yet
  fwd_sel_e    ex_fwd_rs1;       // where EX takes its operands from
  fwd_sel_e    ex_fwd_rs2;

  // ------------------------------------------------ pipeline control -------------------------------------------------
  logic        id_hold;
  logic        ex_hold;
  logic        mem_hold;
  logic        wb_hold;
  logic        ex_redirect;      // taken jump leaves EX: fetch continues at its target
  logic        ex_fault_leaves;  // instruction with a fault leaves EX: fetch stops
  logic        id_flush;
  logic        ex_flush;
  logic        mem_flush;
  logic        id_advance;       // an instruction moves on to the next stage
  logic        ex_advance;
  logic        mem_advance;

  // ----------------------------------------------------- unused ------------------------------------------------------
  // Outputs of rv_lsu_align that a stage has no use for (an empty connection is a lint warning)
  logic        unused_mem_misaligned;
  logic [31:0] unused_mem_load_data;
  logic [ 3:0] unused_wb_be;
  logic [31:0] unused_wb_wdata;
  logic        unused_wb_misaligned;

  // ---------------------------------------------------- functions ----------------------------------------------------
  // Forwarding multiplexer for one operand in EX
  function automatic logic [31:0] select_operand(
      input fwd_sel_e sel, input logic [31:0] from_id, input logic [31:0] from_mem,
      input logic [31:0] from_wb);
    unique case (sel)
      FWD_NONE: return from_id;
      FWD_MEM:  return from_mem;
      FWD_WB:   return from_wb;
      default:  return from_id;
    endcase
  endfunction

  // ===================================================================================================================
  // IF   Fetch
  // ===================================================================================================================
  // The fetch unit requests instructions ahead and presents them to ID in order. Its buffer takes the place of a
  // register between IF and ID: an instruction that ID does not take is presented again in the next cycle.

  sparecore_fetch #(
      .BOOT_ADDR(BOOT_ADDR)
  ) u_fetch (
      // --- Clock and reset ---
      .clk_i        (clk_i),
      .rst_ni       (rst_ni),
      // --- Instruction port ---
      .instr_obi    (instr_obi),
      // --- ID: the instruction presented ---
      .valid_o      (id.valid),
      .ready_i      (!id_hold),
      .pc_o         (id.pc),
      .insn_o       (id.insn),
      .err_o        (id.fetch_err),
      // --- EX and WB: a jump changes the path, a fault ends it ---
      .redirect_i   (ex_redirect),
      .redirect_pc_i(ex_result.jump_target),
      .halt_i       (ex_fault_leaves || wb_data_err)
  );

  // ===================================================================================================================
  // ID   Decode and register read
  // ===================================================================================================================

  rv_decoder u_decoder (
      .insn_i(id.insn),
      .dec_o (id_dec)
  );

  // Read by ID, written by WB for an older instruction
  rv_regfile u_regfile (
      // --- Clock and reset ---
      .clk_i   (clk_i),
      .rst_ni  (rst_ni),
      // --- ID: read ports ---
      .raddr1_i(id_dec.rs1),
      .raddr2_i(id_dec.rs2),
      .rdata1_o(id_rf_rs1_rdata),
      .rdata2_o(id_rf_rs2_rdata),
      // --- WB: write port ---
      .we_i    (wb_rf_we),
      .waddr_i (wb_pipe.rd),
      .wdata_i (wb_rd_wdata)
  );

  // Pass-through from WB: in the cycle of a write the register file still returns the old value, so ID takes the new
  // one directly from WB. x0 is never passed through; number 0 also stands for "source not used".
  always_comb begin
    id_rs1_rdata = id_rf_rs1_rdata;
    id_rs2_rdata = id_rf_rs2_rdata;
    if (wb_rf_we && (wb_pipe.rd != 5'd0)) begin
      if (wb_pipe.rd == id_dec.rs1) id_rs1_rdata = wb_rd_wdata;
      if (wb_pipe.rd == id_dec.rs2) id_rs2_rdata = wb_rd_wdata;
    end
  end

  // Handover to EX. A fault found here (failed fetch, illegal instruction) is only marked, not acted on: an older
  // branch in EX may still turn out taken and flush this instruction, for example a data word behind a jump. The mark
  // takes effect when the instruction leaves EX (ex_fault_leaves) and when it reaches WB (wb_halt).
  assign id_to_ex = '{
      valid:     id_advance,
      seq:       id_seq,
      pc:        id.pc,
      insn:      id.insn,
      dec:       id_dec,
      rs1_rdata: id_rs1_rdata,
      rs2_rdata: id_rs2_rdata,
      fault:     id.fetch_err || id_dec.illegal
  };

  // ===================================================================================================================
  // EX   Execute
  // ===================================================================================================================

  // Operands: the values read in ID, or newer ones from MEM or WB (forwarding). Two things make the forwarded values
  // safe to use:
  // - mem_pipe.result is the final value for rd. Only for a load it is not, and a load in MEM is never selected
  //   (assertion a_late_in_mem_not_forwarded).
  // - wb_rd_wdata of a load is valid only once its response has arrived. Until then EX is held, and nothing that EX
  //   computes is used.
  // With CFG.forwarding = 0 the selects are constant and the multiplexers vanish.
  assign ex_rs1_rdata = select_operand(ex_fwd_rs1, ex_pipe.rs1_rdata, mem_pipe.result, wb_rd_wdata);
  assign ex_rs2_rdata = select_operand(ex_fwd_rs2, ex_pipe.rs2_rdata, mem_pipe.result, wb_rd_wdata);

  sparecore_execute u_execute (
      // --- From the EX register: the instruction ID handed over ---
      .dec_i      (ex_pipe.dec),
      .pc_i       (ex_pipe.pc),
      // --- From the forwarding multiplexers above: the operands ---
      .rs1_rdata_i(ex_rs1_rdata),
      .rs2_rdata_i(ex_rs2_rdata),
      // --- To the handover to MEM, the fault check, and the fetch unit (redirect) ---
      .result_o   (ex_result)
  );

  assign ex_fault = ex_pipe.fault || ex_result.misaligned;

  // Handover to MEM. A fault disarms the instruction: it travels on to WB, where it halts the core, but writes no
  // register and accesses no memory.
  assign ex_to_mem = '{
      valid:        ex_advance,
      seq:          ex_pipe.seq,
      pc:           ex_pipe.pc,
      insn:         ex_pipe.insn,
      next_pc:      ex_result.jump_taken ? ex_result.jump_target : ex_result.pc_plus4,
      rs1:          ex_pipe.dec.rs1,
      rs2:          ex_pipe.dec.rs2,
      rs1_rdata:    ex_rs1_rdata,
      rs2_rdata:    ex_rs2_rdata,
      rd:           ex_pipe.dec.rd,
      rd_we:        ex_pipe.dec.rd_we && !ex_fault,
      result:       (ex_pipe.dec.wb_sel == WB_PC4) ? ex_result.pc_plus4 : ex_result.alu,
      is_load:      ex_pipe.dec.is_load && !ex_fault,
      is_store:     ex_pipe.dec.is_store && !ex_fault,
      mem_size:     ex_pipe.dec.mem_size,
      mem_unsigned: ex_pipe.dec.mem_unsigned,
      fault:        ex_fault
  };

  // ===================================================================================================================
  // MEM  Data request
  // ===================================================================================================================
  // Loads and stores send their request here; every other instruction passes through. The response arrives when the
  // instruction is in WB.

  assign mem_is_access = mem_pipe.is_load || mem_pipe.is_store;

  // One data access at a time: the request goes out only if WB waits for no response, or if that response arrives now
  // without err. Every older access is then known to have succeeded, so a store can never overtake a fault. Once the
  // request is out, WB empties and stays empty until the grant, so the request stays up (OBI rule 1).
  assign data_obi.req   = mem_pipe.valid && mem_is_access && !wb_resp_wait && !wb_data_err;
  assign data_obi.addr  = {mem_pipe.result[31:2], 2'b00};
  assign data_obi.we    = mem_pipe.is_store;
  assign mem_grant_wait = data_obi.req && !data_obi.gnt;

  // Byte enables, and store data moved into its byte lanes. WB has an instance of its own for the load data, because it
  // works on another instruction in the same cycle.
  rv_lsu_align u_mem_store_align (
      .addr_i        (mem_pipe.result),
      .size_i        (mem_pipe.mem_size),
      .mem_unsigned_i('0),
      .store_data_i  (mem_pipe.rs2_rdata),
      .be_o          (data_obi.be),
      .wdata_o       (data_obi.wdata),
      .misaligned_o  (unused_mem_misaligned),
      .rdata_i       ('0),
      .load_data_o   (unused_mem_load_data)
  );

  // ===================================================================================================================
  // WB   Data response, register write, retirement
  // ===================================================================================================================

  assign wb_is_access = wb_pipe.is_load || wb_pipe.is_store;

  // An instruction in WB does one of three things in a cycle:
  //   wait    a load or store whose data response has not arrived
  //   halt    it has a fault, or its data response carries err
  //   retire  everything else: it is complete and leaves the pipeline
  assign wb_resp_wait = wb_pipe.valid && wb_is_access && !data_obi.rvalid;
  assign wb_data_err  = wb_pipe.valid && wb_is_access && data_obi.rvalid && data_obi.err;
  assign wb_halt      = wb_data_err || (wb_pipe.valid && wb_pipe.fault);
  assign wb_retire    = wb_pipe.valid && !wb_resp_wait && !wb_halt;

  // Load data: taken from its byte lanes and extended
  rv_lsu_align u_wb_load_align (
      .addr_i        (wb_pipe.result),
      .size_i        (wb_pipe.mem_size),
      .mem_unsigned_i(wb_pipe.mem_unsigned),
      .store_data_i  ('0),
      .be_o          (unused_wb_be),
      .wdata_o       (unused_wb_wdata),
      .misaligned_o  (unused_wb_misaligned),
      .rdata_i       (data_obi.rdata),
      .load_data_o   (wb_load_data)
  );

  // Register write. The value also goes to the pass-through in ID and to the forwarding in EX.
  assign wb_rd_wdata = wb_pipe.is_load ? wb_load_data : wb_pipe.result;
  assign wb_rf_we    = wb_retire && wb_pipe.rd_we;

  // ===================================================================================================================
  // Data hazards
  // ===================================================================================================================
  // An instruction needs a register that an older one in the pipeline has not written yet. The hazard unit compares
  // register numbers and gives two answers:
  //   id_hazard_stall  the value cannot be had in time: ID must wait
  //   ex_fwd_rs1/rs2   the value can be had from MEM or WB: EX takes it from there
  // With CFG.forwarding = 0 there is only the first answer.

  sparecore_hazard #(
      .FORWARDING(CFG.forwarding)
  ) u_hazard (
      // --- ID: consumer of the stall decision ---
      .id_valid_i (id.valid),
      .id_rs1_i   (id_dec.rs1),
      .id_rs2_i   (id_dec.rs2),
      // --- EX: producer, and consumer of the forwarding decision ---
      .ex_valid_i (ex_pipe.valid),
      .ex_rd_we_i (ex_pipe.dec.rd_we),
      .ex_rd_i    (ex_pipe.dec.rd),
      .ex_late_i  (ex_pipe.dec.is_load),
      .ex_rs1_i   (ex_pipe.dec.rs1),
      .ex_rs2_i   (ex_pipe.dec.rs2),
      // --- MEM: producer ---
      .mem_valid_i(mem_pipe.valid),
      .mem_rd_we_i(mem_pipe.rd_we),
      .mem_rd_i   (mem_pipe.rd),
      // --- WB: producer ---
      .wb_valid_i (wb_pipe.valid),
      .wb_rd_we_i (wb_pipe.rd_we),
      .wb_rd_i    (wb_pipe.rd),
      // --- Decisions: stall for ID, operand sources for EX ---
      .stall_id_o (id_hazard_stall),
      .fwd_rs1_o  (ex_fwd_rs1),
      .fwd_rs2_o  (ex_fwd_rs2)
  );

  // ===================================================================================================================
  // Pipeline control
  // ===================================================================================================================
  // What happens to the instruction in each stage at the end of the cycle (core-pipeline.md sections 5.2 and 5.3):
  //
  //   event in this cycle           | ID    | EX    | MEM   | WB
  //   ------------------------------+-------+-------+-------+--------
  //   none                          | next  | next  | next  | retires
  //   data hazard                   | holds | next  | next  | retires
  //   jump taken in EX              | flush | next  | next  | retires
  //   fault leaves EX               | flush | next  | next  | retires
  //   MEM waits for its grant       | holds | holds | holds | retires
  //   WB waits for its response     | holds | holds | holds | holds
  //   data response with err in WB  | flush | flush | flush | halts
  //
  // Where a stage moves on and the one behind it holds or is flushed, a bubble fills the gap. If events coincide, the
  // one lower in the table wins. The last three exclude each other: MEM sends no request while WB waits or has an
  // error. An instruction that reaches WB with a fault halts the core instead of retiring; by then nothing is left
  // behind it.

  // Hold: a stage that cannot move on blocks every stage behind it, bubbles included. So each line contains the one
  // before it. ID alone also waits for a data hazard.
  assign wb_hold  = wb_resp_wait;
  assign mem_hold = wb_hold || mem_grant_wait;
  assign ex_hold  = mem_hold;
  assign id_hold  = ex_hold || id_hazard_stall;

  // Events in EX. They count only in the cycle in which the instruction leaves EX: while it is held, its operands may
  // not be valid yet. A jump to a misaligned target is a fault and does not redirect.
  assign ex_redirect     = ex_pipe.valid && !ex_hold && ex_result.jump_taken && !ex_fault;
  assign ex_fault_leaves = ex_pipe.valid && !ex_hold && ex_fault;

  // Flush: everything younger than the event is dropped. The fetch unit drops its own content, see redirect_i and
  // halt_i there.
  assign mem_flush = wb_data_err;
  assign ex_flush  = wb_data_err;
  assign id_flush  = wb_data_err || ex_redirect || ex_fault_leaves;

  // Advance: the valid bit that a stage hands to the next one. If it is 0, the next stage gets a bubble.
  assign id_advance  = id.valid && !id_hold && !id_flush;
  assign ex_advance  = ex_pipe.valid && !ex_hold && !ex_flush;
  assign mem_advance = mem_pipe.valid && !mem_hold && !mem_flush;

  // ===================================================================================================================
  // Pipeline registers
  // ===================================================================================================================
  // Each register follows the same rule: keep the content while the stage holds, else take what the stage before hands
  // over, which may be a bubble.

  // MEM adds nothing to the instruction, so it hands over its own register. WB can be free while MEM is held: it then
  // gets a bubble.
  always_comb begin
    mem_to_wb       = mem_pipe;
    mem_to_wb.valid = mem_advance;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      ex_pipe  <= '0;
      mem_pipe <= '0;
      wb_pipe  <= '0;
      id_seq   <= '0;
    end else begin
      if (!ex_hold)  ex_pipe  <= id_to_ex;
      if (!mem_hold) mem_pipe <= ex_to_mem;
      if (!wb_hold)  wb_pipe  <= mem_to_wb;

      // The exception to the rule. EX is held by MEM while the instruction in WB retires. If EX takes an operand from
      // there, this is the last cycle in which the value exists in the pipeline, so EX keeps it (core-pipeline.md
      // section 5.2, rule 4). A value from MEM needs no copy: MEM is held together with EX.
      if (ex_hold && wb_retire) begin
        if (ex_fwd_rs1 == FWD_WB) ex_pipe.rs1_rdata <= wb_rd_wdata;
        if (ex_fwd_rs2 == FWD_WB) ex_pipe.rs2_rdata <= wb_rd_wdata;
      end

      // The next instruction presented in ID gets the next tag.
      if (id.valid && (!id_hold || id_flush)) id_seq <= id_seq + 32'd1;
    end
  end

  // ===================================================================================================================
  // Retire report
  // ===================================================================================================================
  // One record per retired instruction, and one when the core halts. No halted state is needed: at the halt record the
  // stages behind WB are empty or are being flushed, and the fetch unit delivers nothing more until reset.

  assign wb_retired = '{
      insn:      wb_pipe.insn,
      pc:        wb_pipe.pc,
      next_pc:   wb_pipe.next_pc,
      rs1:       wb_pipe.rs1,
      rs2:       wb_pipe.rs2,
      rs1_rdata: wb_pipe.rs1_rdata,
      rs2_rdata: wb_pipe.rs2_rdata,
      rd:        wb_pipe.rd,
      rd_wdata:  wb_rd_wdata,
      is_load:   wb_pipe.is_load,
      is_store:  wb_pipe.is_store,
      mem_size:  wb_pipe.mem_size,
      mem_addr:  wb_pipe.result
  };

  sparecore_retire_report u_retire_report (
      // --- Clock and reset ---
      .clk_i      (clk_i),
      .rst_ni     (rst_ni),
      // --- WB: the event and the instruction ---
      .retire_i   (wb_retire),
      .halt_i     (wb_halt),
      .instr_i    (wb_retired),
      // --- Data port: the load data as on the bus ---
      .bus_rdata_i(data_obi.rdata),
      // --- Core output ---
      .rvfi_o     (rvfi_o)
  );

  // ===================================================================================================================
  // Assertions
  // ===================================================================================================================
  // No reset qualifier is needed: in reset every valid bit is 0, and the testbench applies reset only once, before the
  // first request.

  // OBI rule 1: a data request stays unchanged until it is granted.
  a_data_req_stable :
  assert property (@(posedge clk_i) (data_obi.req && !data_obi.gnt) |=> (data_obi.req && $stable(
      {data_obi.addr, data_obi.we, data_obi.be, data_obi.wdata}
  )));
  // OBI rule 2: a data response arrives only while its instruction waits in WB.
  a_data_resp_when_waiting :
  assert property (@(posedge clk_i) data_obi.rvalid |-> (wb_pipe.valid && wb_is_access));
  // A data error flushes MEM, EX and ID, so none of them may hold in that cycle because of MEM or WB.
  a_data_err_no_hold :
  assert property (@(posedge clk_i) wb_data_err |-> !mem_hold);
  // Precise halt: nothing younger follows an instruction with a fault beyond EX.
  a_nothing_behind_fault_mem :
  assert property (@(posedge clk_i) (mem_pipe.valid && mem_pipe.fault) |-> (!ex_pipe.valid && !id.valid));
  a_nothing_behind_fault_wb :
  assert property (@(posedge clk_i) (wb_pipe.valid && wb_pipe.fault) |->
                   (!mem_pipe.valid && !ex_pipe.valid && !id.valid));
  // A late instruction in MEM (a load, whose mem_pipe.result is the address) is never a forwarding source: the ID stall
  // keeps its consumer out of EX until it is in WB. For a bubble in EX the selects mean nothing.
  always_ff @(posedge clk_i) begin
    a_late_in_mem_not_forwarded :
    assert (!(ex_pipe.valid && mem_pipe.is_load && ((ex_fwd_rs1 == FWD_MEM) || (ex_fwd_rs2 == FWD_MEM))));
  end

endmodule
