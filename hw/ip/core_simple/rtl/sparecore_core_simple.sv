// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Simple (multi-cycle, non-pipelined) RV32I core: docs/arch/core-simple.md.
//
// One instruction at a time. A state machine steps each instruction through
//   FETCH -> FETCH_WAIT -> EXEC [-> MEM -> MEM_WAIT] -> FETCH
// and stops in HALT on anything it cannot execute (core-simple.md section 5.1). The datapath blocks are shared:
// decoder, register file and load/store alignment from hw/ip/rv_common, execute step and retire report from
// hw/ip/core_common. Only the sequencing in this file is specific to this core.
//
// The instruction register, the PC and the register file do not change from EXEC until the instruction retires, so the
// decoder outputs, the register values and the ALU result stay valid through MEM and MEM_WAIT. The data request itself
// comes from a register captured at the end of EXEC.
//
// There is only one instruction at a time, so every signal without another description belongs to the current
// instruction.
module sparecore_core_simple
  import rv32i_pkg::*;
#(
    parameter logic [31:0] BOOT_ADDR = sparecore_pkg::BOOT_ADDR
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

  // ------------------------------------------------------ types ------------------------------------------------------
  typedef enum logic [2:0] {
    S_FETCH,       // instruction request at PC, held until granted
    S_FETCH_WAIT,  // waiting for the instruction word
    S_EXEC,        // decode, read registers, ALU; non-memory instructions retire here
    S_MEM,         // data request, held until granted
    S_MEM_WAIT,    // waiting for the data response; loads and stores retire here
    S_HALT         // stopped on an instruction that cannot execute; only reset leaves
  } state_e;

  // Data request, as sent on data_obi
  typedef struct packed {
    logic [31:0] byte_addr;  // rs1 + imm; the port gets it with the low 2 bits 0
    logic        we;
    logic [3:0]  be;
    logic [31:0] wdata;      // store data, already in its byte lanes
  } data_req_t;

  // ------------------------------------------------- state registers -------------------------------------------------
  state_e      state_q;
  logic [31:0] pc_q;        // address of the current instruction
  logic [31:0] insn_q;      // instruction register, captured on the fetch response
  data_req_t   data_req_q;  // captured at the end of EXEC, held until retirement

  // ------------------------------------------------ next-state values ------------------------------------------------
  state_e      state_d;
  logic [31:0] pc_d;
  logic [31:0] insn_d;
  data_req_t   data_req_d;

  // -------------------------------------------------- combinational --------------------------------------------------
  // Control
  logic        is_access;   // load or store
  logic        exec_fault;  // EXEC finds that the instruction cannot execute
  logic        retire;      // the instruction retires in this cycle
  logic        halt;        // the instruction stops the core in this cycle

  // Results
  logic [31:0] next_pc;     // address of the next instruction
  logic [31:0] rd_wdata;    // value for rd, selected by dec.wb_sel
  sparecore_pkg::retired_t retired;  // what the retire report says about the current instruction
  logic        rf_we;

  // ------------------------------------------------ submodule signals ------------------------------------------------
  decoded_t    dec;
  logic [31:0] rs1_rdata;
  logic [31:0] rs2_rdata;
  sparecore_pkg::execute_result_t exec;  // what the execute step computed
  logic [ 3:0] store_be;
  logic [31:0] store_wdata;
  logic [31:0] load_data;              // sign- or zero-extended
  logic        unused_lsu_misaligned;  // checked in the execute step

  // ===================================================================================================================
  // Datapath
  // ===================================================================================================================

  rv_decoder u_decoder (
      .insn_i(insn_q),
      .dec_o (dec)
  );

  rv_regfile u_regfile (
      .clk_i   (clk_i),
      .rst_ni  (rst_ni),
      .raddr1_i(dec.rs1),
      .raddr2_i(dec.rs2),
      .rdata1_o(rs1_rdata),
      .rdata2_o(rs2_rdata),
      .we_i    (rf_we),
      .waddr_i (dec.rd),
      .wdata_i (rd_wdata)
  );

  sparecore_execute u_execute (
      // --- From the decoder and the register file ---
      .dec_i      (dec),
      .pc_i       (pc_q),
      .rs1_rdata_i(rs1_rdata),
      .rs2_rdata_i(rs2_rdata),
      // --- To the next PC, the write-back value, the data request and the fault check ---
      .result_o   (exec)
  );

  // The ALU result is the load/store address; it stays valid until the instruction retires, so one instance does both
  // jobs: the store lanes in EXEC and the load data in MEM_WAIT.
  rv_lsu_align u_lsu_align (
      .addr_i        (exec.alu),
      .size_i        (dec.mem_size),
      .mem_unsigned_i(dec.mem_unsigned),
      .store_data_i  (rs2_rdata),
      .be_o          (store_be),
      .wdata_o       (store_wdata),
      .misaligned_o  (unused_lsu_misaligned),
      .rdata_i       (data_obi.rdata),
      .load_data_o   (load_data)
  );

  // Next PC: the jump or branch target if taken, else PC + 4.
  assign next_pc = exec.jump_taken ? exec.jump_target : exec.pc_plus4;

  // Write-back value for rd
  always_comb begin
    rd_wdata = '0;
    unique case (dec.wb_sel)
      WB_ALU:  rd_wdata = exec.alu;
      WB_MEM:  rd_wdata = load_data;
      WB_PC4:  rd_wdata = exec.pc_plus4;
      default: rd_wdata = '0;
    endcase
  end

  // ===================================================================================================================
  // Control
  // ===================================================================================================================

  // Conditions that stop the core instead of executing the instruction.
  assign is_access  = dec.is_load || dec.is_store;
  assign exec_fault = dec.illegal || exec.misaligned;

  // An instruction retires in the cycle its results are written: in EXEC for everything without a memory access, in
  // MEM_WAIT when the data response arrives for loads and stores (a store retires once memory acknowledged it).
  assign retire = ((state_q == S_EXEC) && !exec_fault && !is_access) ||
                  ((state_q == S_MEM_WAIT) && data_obi.rvalid && !data_obi.err);

  assign halt = ((state_q == S_FETCH_WAIT) && instr_obi.rvalid && instr_obi.err) ||
                ((state_q == S_EXEC) && exec_fault) ||
                ((state_q == S_MEM_WAIT) && data_obi.rvalid && data_obi.err);

  // rd is written at the end of the retire cycle (rv_regfile ignores x0)
  assign rf_we = retire && dec.rd_we;

  // State machine and the registers it loads
  always_comb begin
    state_d    = state_q;
    pc_d       = pc_q;
    insn_d     = insn_q;
    data_req_d = data_req_q;

    unique case (state_q)
      // Request the instruction at PC; the request is held until granted.
      S_FETCH: begin
        if (instr_obi.gnt) state_d = S_FETCH_WAIT;
      end

      // Capture the instruction word on the response; err stops the core.
      S_FETCH_WAIT: begin
        if (instr_obi.rvalid) begin
          if (instr_obi.err) begin
            state_d = S_HALT;
          end else begin
            insn_d  = instr_obi.rdata;
            state_d = S_EXEC;
          end
        end
      end

      // Execute. Loads and stores capture their request and go to MEM; everything else writes rd (rf_we), updates the
      // PC and retires.
      S_EXEC: begin
        if (exec_fault) begin
          state_d = S_HALT;
        end else if (is_access) begin
          data_req_d = '{
              byte_addr: exec.alu,
              we:        dec.is_store,
              be:        store_be,
              wdata:     store_wdata
          };
          state_d = S_MEM;
        end else begin
          pc_d    = next_pc;
          state_d = S_FETCH;
        end
      end

      // Request the load or store; the request is held until granted.
      S_MEM: begin
        if (data_obi.gnt) state_d = S_MEM_WAIT;
      end

      // On the response a load writes rd (rf_we); both retire, err stops the core.
      S_MEM_WAIT: begin
        if (data_obi.rvalid) begin
          if (data_obi.err) begin
            state_d = S_HALT;
          end else begin
            pc_d    = exec.pc_plus4;
            state_d = S_FETCH;
          end
        end
      end

      // Stopped: nothing happens until reset.
      S_HALT: begin
        state_d = S_HALT;
      end

      default: state_d = S_HALT;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q    <= S_FETCH;
      pc_q       <= BOOT_ADDR;
      insn_q     <= '0;
      data_req_q <= '0;
    end else begin
      state_q    <= state_d;
      pc_q       <= pc_d;
      insn_q     <= insn_d;
      data_req_q <= data_req_d;
    end
  end

  // ===================================================================================================================
  // OBI ports
  // ===================================================================================================================

  // Instruction port: reads only (we = 0, be = 1111, wdata = 0).
  assign instr_obi.req   = (state_q == S_FETCH);
  assign instr_obi.addr  = pc_q;
  assign instr_obi.we    = 1'b0;
  assign instr_obi.be    = 4'b1111;
  assign instr_obi.wdata = '0;

  // Data port: word-aligned address, bytes selected by be.
  assign data_obi.req   = (state_q == S_MEM);
  assign data_obi.addr  = {data_req_q.byte_addr[31:2], 2'b00};
  assign data_obi.we    = data_req_q.we;
  assign data_obi.be    = data_req_q.be;
  assign data_obi.wdata = data_req_q.wdata;

  // ===================================================================================================================
  // Retire report
  // ===================================================================================================================

  // A failed fetch has no instruction word.
  assign retired = '{
      insn:      (state_q == S_FETCH_WAIT) ? '0 : insn_q,
      pc:        pc_q,
      next_pc:   next_pc,
      rs1:       dec.rs1,
      rs2:       dec.rs2,
      rs1_rdata: rs1_rdata,
      rs2_rdata: rs2_rdata,
      rd:        dec.rd,
      rd_wdata:  rd_wdata,
      is_load:   dec.is_load,
      is_store:  dec.is_store,
      mem_size:  dec.mem_size,
      mem_addr:  data_req_q.byte_addr
  };

  sparecore_retire_report u_retire_report (
      // --- Clock and reset ---
      .clk_i      (clk_i),
      .rst_ni     (rst_ni),
      // --- The event and the current instruction ---
      .retire_i   (retire),
      .halt_i     (halt),
      .instr_i    (retired),
      // --- Data port: the load data as on the bus ---
      .bus_rdata_i(data_obi.rdata),
      // --- Core output ---
      .rvfi_o     (rvfi_o)
  );

  // ===================================================================================================================
  // Assertions
  // ===================================================================================================================
  // OBI: this core has at most one request outstanding per port, so a response can only arrive in the matching wait
  // state. (No reset qualifier needed: a subordinate gives no response while the core is in reset.)
  a_instr_resp_when_waiting :
  assert property (@(posedge clk_i) instr_obi.rvalid |-> (state_q == S_FETCH_WAIT));
  a_data_resp_when_waiting :
  assert property (@(posedge clk_i) data_obi.rvalid |-> (state_q == S_MEM_WAIT));

endmodule
