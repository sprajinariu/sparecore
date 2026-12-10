// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Simple (multi-cycle, non-pipelined) RV32I core: docs/arch/core-simple.md.
//
// One instruction at a time. A state machine steps each instruction through
//   FETCH -> FETCH_WAIT -> EXEC [-> MEM -> MEM_WAIT] -> FETCH
// and stops in HALT on anything it cannot execute (core-simple.md section 5.1).
// The datapath blocks (decoder, register file, ALU, branch comparator,
// load/store alignment) are the shared ones in hw/ip/rv_common; only the
// sequencing in this file is specific to this core.
//
// The instruction register, the PC and the register file do not change from
// EXEC until the instruction retires, so the decoder outputs, the register
// values and the ALU result stay valid through MEM and MEM_WAIT. The data
// request itself comes from registers captured at the end of EXEC.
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

  // ------------------------------------------------------------ types
  typedef enum logic [2:0] {
    S_FETCH,       // instruction request at PC, held until granted
    S_FETCH_WAIT,  // waiting for the instruction word
    S_EXEC,        // decode, read registers, ALU; non-memory instructions retire here
    S_MEM,         // data request, held until granted
    S_MEM_WAIT,    // waiting for the data response; loads and stores retire here
    S_HALT         // stopped on an instruction that cannot execute; only reset leaves
  } state_e;

  // ------------------------------------------------------------ state registers
  state_e      state_q;
  logic [31:0] pc_q;  // address of the current instruction
  logic [31:0] insn_q;  // instruction register, captured on the fetch response
  logic [63:0] order_q;  // number of instructions retired so far

  // Data request, captured at the end of EXEC and held through MEM
  logic [31:0] mem_addr_q;  // byte address (rs1 + imm)
  logic        data_we_q;
  logic [ 3:0] data_be_q;
  logic [31:0] data_wdata_q;  // store data, already in its byte lanes

  // ------------------------------------------------------------ next-state values
  state_e      state_d;
  logic [31:0] pc_d;
  logic [31:0] insn_d;
  logic [63:0] order_d;
  logic [31:0] mem_addr_d;
  logic        data_we_d;
  logic [ 3:0] data_be_d;
  logic [31:0] data_wdata_d;

  // ------------------------------------------------------------ combinational
  // Operands, ALU and next PC
  logic [31:0] alu_a;
  logic [31:0] alu_b;
  logic [31:0] pc_plus4;
  logic        jump_taken;  // jal, jalr, or a branch whose condition holds
  logic [31:0] jump_target;  // ALU result, with bit 0 cleared for jalr
  logic [31:0] next_pc;  // address of the next instruction

  // Write-back
  logic [31:0] wb_data;  // value for rd, selected by dec.wb_sel
  logic        rf_we;

  // Retirement and halting
  logic        is_mem;  // load or store
  logic        target_misaligned;  // jump or taken branch to a non-multiple of 4
  logic        exec_trap;  // EXEC finds the instruction cannot execute
  logic        retire;  // the current instruction retires this cycle
  logic        halt;  // the current instruction stops the core this cycle

  // Retire-report memory fields
  logic [ 3:0] mem_mask;  // bytes accessed, relative to the byte address
  logic [31:0] mem_bytes;  // the same as a 32-bit bit mask

  // ------------------------------------------------------------ submodule signals
  decoded_t    dec;
  logic [31:0] rs1_rdata;
  logic [31:0] rs2_rdata;
  logic [31:0] alu_result;
  logic        branch_taken;
  logic [ 3:0] lsu_be;
  logic [31:0] lsu_wdata;
  logic        lsu_misaligned;
  logic [31:0] load_data;  // loaded value, sign- or zero-extended

  // ================================================================ datapath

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
      .wdata_i (wb_data)
  );

  // ALU operand selection (core-simple.md section 4, per-class table)
  always_comb begin
    alu_a = '0;
    unique case (dec.op_a_sel)
      OPA_RS1:  alu_a = rs1_rdata;
      OPA_PC:   alu_a = pc_q;
      OPA_ZERO: alu_a = '0;
      default:  alu_a = '0;
    endcase
  end

  assign alu_b = (dec.op_b_sel == OPB_IMM) ? dec.imm : rs2_rdata;

  rv_alu u_alu (
      .op_i    (dec.alu_op),
      .a_i     (alu_a),
      .b_i     (alu_b),
      .result_o(alu_result)
  );

  rv_branch_cmp u_branch_cmp (
      .op_i   (dec.branch_op),
      .a_i    (rs1_rdata),
      .b_i    (rs2_rdata),
      .taken_o(branch_taken)
  );

  // The ALU result is the load/store address; it stays valid until the
  // instruction retires, so the same instance also extracts the load data in
  // MEM_WAIT.
  rv_lsu_align u_lsu_align (
      .addr_i        (alu_result),
      .size_i        (dec.mem_size),
      .mem_unsigned_i(dec.mem_unsigned),
      .store_data_i  (rs2_rdata),
      .be_o          (lsu_be),
      .wdata_o       (lsu_wdata),
      .misaligned_o  (lsu_misaligned),
      .rdata_i       (data_obi.rdata),
      .load_data_o   (load_data)
  );

  // Next PC: the jump or branch target if taken, else PC + 4.
  assign pc_plus4    = pc_q + 32'd4;
  assign jump_taken  = dec.is_jal || dec.is_jalr || (dec.is_branch && branch_taken);
  assign jump_target = dec.is_jalr ? {alu_result[31:1], 1'b0} : alu_result;
  assign next_pc     = jump_taken ? jump_target : pc_plus4;

  // Write-back value for rd
  always_comb begin
    wb_data = '0;
    unique case (dec.wb_sel)
      WB_ALU:  wb_data = alu_result;
      WB_MEM:  wb_data = load_data;
      WB_PC4:  wb_data = pc_plus4;
      default: wb_data = '0;
    endcase
  end

  // ================================================================ control

  // Conditions that stop the core instead of executing the instruction.
  // Bit 0 of a target is always 0 here (branch and jal offsets are even, jalr
  // clears it), so bit 1 alone tells whether the target is a multiple of 4.
  assign is_mem            = dec.is_load || dec.is_store;
  assign target_misaligned = jump_taken && jump_target[1];
  assign exec_trap         = dec.illegal || (is_mem && lsu_misaligned) || target_misaligned;

  // An instruction retires in the cycle its results are written: in EXEC for
  // everything without a memory access, in MEM_WAIT when the data response
  // arrives for loads and stores (a store retires once memory acknowledged it).
  assign retire = ((state_q == S_EXEC) && !exec_trap && !is_mem) ||
                  ((state_q == S_MEM_WAIT) && data_obi.rvalid && !data_obi.err);

  assign halt = ((state_q == S_FETCH_WAIT) && instr_obi.rvalid && instr_obi.err) ||
                ((state_q == S_EXEC) && exec_trap) ||
                ((state_q == S_MEM_WAIT) && data_obi.rvalid && data_obi.err);

  // rd is written at the end of the retire cycle (rv_regfile ignores x0)
  assign rf_we = retire && dec.rd_we;

  // State machine and the registers it loads
  always_comb begin
    state_d      = state_q;
    pc_d         = pc_q;
    insn_d       = insn_q;
    order_d      = order_q;
    mem_addr_d   = mem_addr_q;
    data_we_d    = data_we_q;
    data_be_d    = data_be_q;
    data_wdata_d = data_wdata_q;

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

      // Execute. Loads and stores capture their request and go to MEM;
      // everything else writes rd (rf_we), updates the PC and retires.
      S_EXEC: begin
        if (exec_trap) begin
          state_d = S_HALT;
        end else if (is_mem) begin
          mem_addr_d   = alu_result;
          data_we_d    = dec.is_store;
          data_be_d    = lsu_be;
          data_wdata_d = lsu_wdata;
          state_d      = S_MEM;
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
            pc_d    = pc_plus4;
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

    if (retire) order_d = order_q + 64'd1;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q      <= S_FETCH;
      pc_q         <= BOOT_ADDR;
      insn_q       <= '0;
      order_q      <= '0;
      mem_addr_q   <= '0;
      data_we_q    <= 1'b0;
      data_be_q    <= '0;
      data_wdata_q <= '0;
    end else begin
      state_q      <= state_d;
      pc_q         <= pc_d;
      insn_q       <= insn_d;
      order_q      <= order_d;
      mem_addr_q   <= mem_addr_d;
      data_we_q    <= data_we_d;
      data_be_q    <= data_be_d;
      data_wdata_q <= data_wdata_d;
    end
  end

  // ================================================================ OBI ports

  // Instruction port: reads only (we = 0, be = 1111, wdata = 0).
  assign instr_obi.req   = (state_q == S_FETCH);
  assign instr_obi.addr  = pc_q;
  assign instr_obi.we    = 1'b0;
  assign instr_obi.be    = 4'b1111;
  assign instr_obi.wdata = '0;

  // Data port: word-aligned address, bytes selected by be.
  assign data_obi.req    = (state_q == S_MEM);
  assign data_obi.addr   = {mem_addr_q[31:2], 2'b00};
  assign data_obi.we     = data_we_q;
  assign data_obi.be     = data_be_q;
  assign data_obi.wdata  = data_wdata_q;

  // ================================================================ retire report

  // Bytes accessed, counted from the byte address (core-simple.md section 3)
  always_comb begin
    mem_mask = 4'b0000;
    unique case (dec.mem_size)
      MEM_B:   mem_mask = 4'b0001;
      MEM_H:   mem_mask = 4'b0011;
      MEM_W:   mem_mask = 4'b1111;
      default: mem_mask = 4'b0000;
    endcase
  end

  assign mem_bytes = {{8{mem_mask[3]}}, {8{mem_mask[2]}}, {8{mem_mask[1]}}, {8{mem_mask[0]}}};

  // One record per retired instruction, and one with trap = 1 when the core
  // stops. A halt record carries only the instruction's identity: no register
  // write and no memory access.
  always_comb begin
    rvfi_o = '0;
    if (retire) begin
      rvfi_o.valid     = 1'b1;
      rvfi_o.order     = order_q;
      rvfi_o.insn      = insn_q;
      rvfi_o.pc_rdata  = pc_q;
      rvfi_o.pc_wdata  = next_pc;
      rvfi_o.rs1_addr  = dec.rs1;
      rvfi_o.rs2_addr  = dec.rs2;
      rvfi_o.rs1_rdata = rs1_rdata;
      rvfi_o.rs2_rdata = rs2_rdata;
      rvfi_o.rd_addr   = dec.rd;
      rvfi_o.rd_wdata  = (dec.rd != 5'd0) ? wb_data : '0;
      if (is_mem) begin
        rvfi_o.mem_addr = mem_addr_q;
      end
      if (dec.is_load) begin
        rvfi_o.mem_rmask = mem_mask;
        rvfi_o.mem_rdata = (data_obi.rdata >> {mem_addr_q[1:0], 3'b000}) & mem_bytes;
      end
      if (dec.is_store) begin
        rvfi_o.mem_wmask = mem_mask;
        rvfi_o.mem_wdata = rs2_rdata & mem_bytes;
      end
    end else if (halt) begin
      rvfi_o.valid    = 1'b1;
      rvfi_o.trap     = 1'b1;
      rvfi_o.order    = order_q;
      // A failed fetch has no instruction word
      rvfi_o.insn     = (state_q == S_FETCH_WAIT) ? '0 : insn_q;
      rvfi_o.pc_rdata = pc_q;
    end
  end

  // ================================================================ assertions
  // OBI: this core has at most one request outstanding per port, so a response
  // can only arrive in the matching wait state. (No reset qualifier needed: a
  // subordinate gives no response while the core is in reset.)
  a_instr_resp_when_waiting :
  assert property (@(posedge clk_i) instr_obi.rvalid |-> (state_q == S_FETCH_WAIT));
  a_data_resp_when_waiting :
  assert property (@(posedge clk_i) data_obi.rvalid |-> (state_q == S_MEM_WAIT));

endmodule
