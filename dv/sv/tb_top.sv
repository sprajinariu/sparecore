// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Program testbench: runs one program on the core and reports its result (docs/arch/background/test-flow.md). The core
// and the OBI memory model are connected port to port; the testbench drives clock and reset and watches the data port
// and the retire report. The parameter CFG_NAME selects the build profile and with it the core
// (docs/arch/core-pipeline.md section 6).
//
// Plusargs (test-flow.md section 3.1):
//   +HEX=<file>      memory image, required (loaded by obi_mem_model)
//   +TOHOST=<addr>   address of tohost, hex without 0x, required
//   +TRACE=<file>    write the retire trace to this file
//   +PIPE=<file>     write the pipe log to this file (pipeline profiles only)
//   +TIMEOUT=<n>     cycles after reset release before a timeout (1000000)
//   +MEM_LAT, +MEM_SEED  memory latency mode and seed (read by obi_mem_model)
//
// End of run, first of (test-flow.md sections 4 and 5):
//   - tohost: memory grants a write on the data port to the word of +TOHOST. The value is captured; the run ends at the
//     next retirement, which is the store itself, so the store is the last trace line.
//   - trap: the core reports a retirement with trap set (no trace line). The testbench then watches the core for
//     DRAIN_CYCLES more cycles before it prints the result (precise halt, see end_sim below).
//   - timeout: +TIMEOUT cycles pass.
// Then the line CYCLES <n> and exactly one result line (test-flow.md section 3.2), $finish on TEST PASS and $fatal on
// every failure. A core that does not halt precisely, retires out of program order, reports a wrong operand value, or
// breaks OBI rule 1 on a port (obi_req_check) ends the run with $fatal and neither line.
`timescale 1ns / 1ps
module tb_top
  import sparecore_pkg::*;
  import sparecore_cfg_pkg::*;
#(
    parameter string CFG_NAME = "fwd"  // simple, stall or fwd
);

  localparam int CLK_PERIOD = 10;  // ns
  localparam int RESET_CYCLES = 4;
  localparam longint TIMEOUT_DEFAULT = 1000000;
  localparam int DRAIN_CYCLES = 16;  // cycles watched after a halt record
  localparam cfg_t CFG = cfg_from_name(CFG_NAME);

  // -------------------------------------------------- clock, reset ---------------------------------------------------
  logic clk = 1'b0;
  always #(CLK_PERIOD / 2) clk = ~clk;

  // Reset is released through a register: the initial block sets drv_rst_n, the rising edge copies it to rst_n. Every
  // block then sees the release at the same edge, with no race between the initial block and the memory model, which
  // grants combinationally on req.
  logic drv_rst_n = 1'b0;
  logic rst_n = 1'b0;
  always_ff @(posedge clk) rst_n <= drv_rst_n;

  // -------------------------------------------------- core, memory ---------------------------------------------------
  obi_if instr_obi (
      .clk_i (clk),
      .rst_ni(rst_n)
  );
  obi_if data_obi (
      .clk_i (clk),
      .rst_ni(rst_n)
  );
  rvfi_t rvfi;

  // The core is gen_core.u_core in every profile.
  if (CFG.core == CORE_SIMPLE) begin : gen_core
    sparecore_core_simple #(
        .BOOT_ADDR(BOOT_ADDR)
    ) u_core (
        .clk_i    (clk),
        .rst_ni   (rst_n),
        .instr_obi(instr_obi),
        .data_obi (data_obi),
        .rvfi_o   (rvfi)
    );
  end else begin : gen_core
    sparecore_core_pipeline #(
        .BOOT_ADDR(BOOT_ADDR),
        .CFG      (CFG)
    ) u_core (
        .clk_i    (clk),
        .rst_ni   (rst_n),
        .instr_obi(instr_obi),
        .data_obi (data_obi),
        .rvfi_o   (rvfi)
    );
  end

  obi_mem_model #(
      .BASE(MEM_BASE),
      .SIZE(MEM_SIZE)
  ) u_mem (
      .clk_i    (clk),
      .rst_ni   (rst_n),
      .instr_obi(instr_obi),
      .data_obi (data_obi)
  );

  // OBI rule 1 on both ports, in every profile. The pipeline core checks its data port itself; the fetch unit has no
  // such assertion, only its own testbench checks its port, and the simple core checks neither.
  obi_req_check u_instr_check (
      .clk_i  (clk),
      .rst_ni (rst_n),
      .req_i  (instr_obi.req),
      .gnt_i  (instr_obi.gnt),
      .addr_i (instr_obi.addr),
      .we_i   (instr_obi.we),
      .be_i   (instr_obi.be),
      .wdata_i(instr_obi.wdata)
  );
  obi_req_check u_data_check (
      .clk_i  (clk),
      .rst_ni (rst_n),
      .req_i  (data_obi.req),
      .gnt_i  (data_obi.gnt),
      .addr_i (data_obi.addr),
      .we_i   (data_obi.we),
      .be_i   (data_obi.be),
      .wdata_i(data_obi.wdata)
  );

  // ------------------------------------------------------ state ------------------------------------------------------
  string       hex_file;
  string       trace_file;
  int          trace_fd = 0;
  string       pipe_file;
  int          pipe_fd = 0;
  logic [31:0] tohost_addr;
  longint      timeout;

  longint      cycle = 0;  // cycles since reset release, counting from 0
  logic [31:0] last_pc = '0;  // address of the last retired instruction
  bit          tohost_seen = 1'b0;
  logic [31:0] tohost_val = '0;
  longint      tohost_cycle = 0;
  bit          done = 1'b0;
  longint      end_cycles = 0;  // value of the CYCLES line, set when the end is seen

  // Program-order check: the next record must start where the one before ended
  logic [31:0] next_pc = BOOT_ADDR;
  logic [63:0] next_order = '0;

  // Operand check: the registers as the retire reports wrote them. Zero at reset, like the register file of the cores;
  // entry 0 is never written.
  logic [31:0] shadow_rf[32] = '{default: '0};

  // Precise-halt check
  longint      data_grants = 0;  // data requests granted
  longint      mem_retired = 0;  // loads and stores retired
  longint      leaked;  // granted, but neither retired nor of the halting instruction
  bit          halted = 1'b0;  // the halt record has been seen
  rvfi_t       halt_rec;
  longint      halt_cycle = 0;

  // ------------------------------------------------ load_mem, run_sim ------------------------------------------------
  initial begin
    if (!cfg_name_known(CFG_NAME)) begin
      $fatal(1, "tb_top: unknown CFG_NAME '%s': use simple, stall or fwd", CFG_NAME);
    end
    if (!$value$plusargs("HEX=%s", hex_file)) begin
      $fatal(1, "tb_top: +HEX=<file> is required (memory image from objcopy -O verilog)");
    end
    if (!$value$plusargs("TOHOST=%h", tohost_addr)) begin
      $fatal(1, "tb_top: +TOHOST=<addr> is required (address of tohost, hex without 0x)");
    end
    timeout = TIMEOUT_DEFAULT;
    void'($value$plusargs("TIMEOUT=%d", timeout));
    if ($value$plusargs("TRACE=%s", trace_file)) begin
      trace_fd = $fopen(trace_file, "w");
      if (trace_fd == 0) $fatal(1, "tb_top: cannot open +TRACE file '%s'", trace_file);
    end
    if ($value$plusargs("PIPE=%s", pipe_file)) begin
      if (CFG.core == CORE_SIMPLE) begin
        $fatal(1, "tb_top: +PIPE needs a pipeline core: the profile simple has no stages");
      end
      pipe_fd = $fopen(pipe_file, "w");
      if (pipe_fd == 0) $fatal(1, "tb_top: cannot open +PIPE file '%s'", pipe_file);
    end

    // The memory model loads +HEX itself, in its own initial block.
    $display("[load_mem] %s", hex_file);

    repeat (RESET_CYCLES) @(posedge clk);
    drv_rst_n = 1'b1;
    wait (rst_n);
    $display("[run_sim] reset released, pc=%08h", BOOT_ADDR);
  end

  // ------------------------------------------------------ trace ------------------------------------------------------
  // One line per retired instruction (test-flow.md section 3.3):
  //   <order> <pc> <insn> [x<rd>=<value>] [mem <r|w> <addr> <data>]
  function automatic string trace_line(input rvfi_t r);
    string s;
    s = $sformatf("%0d %08h %08h", r.order, r.pc_rdata, r.insn);
    if (r.rd_addr != 5'd0) s = {s, $sformatf(" x%0d=%08h", r.rd_addr, r.rd_wdata)};
    if (r.mem_wmask != 4'b0000) begin
      s = {s, $sformatf(" mem w %08h %08h", r.mem_addr, r.mem_wdata)};
    end else if (r.mem_rmask != 4'b0000) begin
      s = {s, $sformatf(" mem r %08h %08h", r.mem_addr, r.mem_rdata)};
    end
    return s;
  endfunction

  // ---------------------------------------------------- pipe log -----------------------------------------------------
  // One line per cycle (test-flow.md section 3.4):
  //   <cycle> <IF> <ID> <EX> <MEM> <WB>
  // Each stage is '-' or an entry <number>:<pc>[!]; IF can have several entries.
  function automatic string pipe_entry(input int number, input logic [31:0] pc, input logic ends);
    if (ends) return $sformatf("%0d:%08h!", number, pc);
    return $sformatf("%0d:%08h", number, pc);
  endfunction

  // Reads the stages through hierarchical references, so it exists only where there are stages. It samples at the
  // falling edge, in the middle of the cycle: all signals have settled, and the line of the last cycle is written
  // before end_sim, at the next rising edge, ends the run.
  if (CFG.core == CORE_PIPELINE) begin : gen_pipe_log
    // Every fetch request gets the next number, which identifies the instruction in all stages. The core numbers
    // instructions only from ID on (its sequence tags); number_of_tag translates.
    int          requests = 0;
    int          number_of_tag[int];
    int          number;  // of the instruction looked at
    logic [31:0] fetching [$];  // in the fetch unit and still wanted, oldest first
    logic        drop_if_id;  // IF and ID are emptied at the end of this cycle
    logic        drop_ex_mem;  // the same for EX and MEM
    string       s_if;
    string       s_id;
    string       s_ex;
    string       s_mem;
    string       s_wb;

    always @(negedge clk) begin
      if (rst_n && pipe_fd != 0 && !done && !halted) begin
        if (gen_core.u_core.u_fetch.req_new) requests = requests + 1;
        drop_if_id  = gen_core.u_core.id_flush;
        drop_ex_mem = gen_core.u_core.wb_data_err;

        // Oldest first: buffered, granted, on the bus. Requests of an abandoned path are no longer instructions on
        // their way to ID.
        fetching = {};
        for (int i = 0; i < int'(gen_core.u_core.u_fetch.buf_q.cnt); i++) begin
          fetching.push_back(gen_core.u_core.u_fetch.buf_q.entry[i].pc);
        end
        for (int i = 0; i < int'(gen_core.u_core.u_fetch.flight_q.cnt); i++) begin
          if (!gen_core.u_core.u_fetch.flight_q.entry[i].discard) begin
            fetching.push_back(gen_core.u_core.u_fetch.flight_q.entry[i].addr);
          end
        end
        if (gen_core.u_core.u_fetch.req_valid && !gen_core.u_core.u_fetch.req_cur.discard) begin
          fetching.push_back(gen_core.u_core.u_fetch.req_cur.addr);
        end

        // A flush takes all of them at once, so those left are the latest requests. The oldest is in ID if the fetch
        // unit presents it.
        s_if   = "";
        s_id   = "-";
        number = requests - fetching.size();
        foreach (fetching[i]) begin
          if (i == 0 && gen_core.u_core.id.valid) begin
            number_of_tag[gen_core.u_core.id_seq] = number;
            s_id = pipe_entry(number, gen_core.u_core.id.pc, drop_if_id);
          end else begin
            if (s_if != "") s_if = {s_if, ","};
            s_if = {s_if, pipe_entry(number, fetching[i], drop_if_id)};
          end
          number = number + 1;
        end
        if (s_if == "") s_if = "-";

        s_ex = "-";
        if (gen_core.u_core.ex_pipe.valid) begin
          s_ex = pipe_entry(number_of_tag[gen_core.u_core.ex_pipe.seq], gen_core.u_core.ex_pipe.pc,
                            drop_ex_mem);
        end
        s_mem = "-";
        if (gen_core.u_core.mem_pipe.valid) begin
          s_mem = pipe_entry(number_of_tag[gen_core.u_core.mem_pipe.seq], gen_core.u_core.mem_pipe.pc,
                             drop_ex_mem);
        end
        s_wb = "-";
        if (gen_core.u_core.wb_pipe.valid) begin
          s_wb = pipe_entry(number_of_tag[gen_core.u_core.wb_pipe.seq], gen_core.u_core.wb_pipe.pc,
                            rvfi.valid && rvfi.trap);
        end
        $fdisplay(pipe_fd, "%0d %s %s %s %s %s", cycle, s_if, s_id, s_ex, s_mem, s_wb);
      end
    end
  end

  // ----------------------------------------------------- report ------------------------------------------------------
  // Prints the result line, closes the trace and the pipe log, and ends the simulation with the matching exit status.
  task automatic report(input string result);
    done = 1'b1;
    $display("CYCLES %0d", end_cycles);
    $display("%s", result);
    if (trace_fd != 0) $fclose(trace_fd);
    if (pipe_fd != 0) $fclose(pipe_fd);
    if (result == "TEST PASS") $finish;
    else $fatal(1, "tb_top: run failed");
  endtask

  // Ends the simulation without a result line: the halt was not precise.
  task automatic halt_violation(input string detail);
    done = 1'b1;
    $fatal(1, "tb_top: data access younger than the halting instruction (%s)", detail);
  endtask

  // Ends the simulation without a result line: a retire report broke program order.
  task automatic order_violation(input string detail);
    done = 1'b1;
    $fatal(1, "tb_top: retired out of program order (%s)", detail);
  endtask

  // Ends the simulation without a result line: a retire report has a wrong operand.
  task automatic operand_violation(input string detail);
    done = 1'b1;
    $fatal(1, "tb_top: operand differs from the last value written (%s)", detail);
  endtask

  // ----------------------------------------------------- end_sim -----------------------------------------------------
  // Sampled at each rising edge after reset release: the values seen are those of the cycle that just ended, numbered
  // by cycle.
  //
  // Precise halt (test-flow.md section 5, rule 9). The result line of a halt would look right even if a younger store
  // had reached memory, so the data port is checked as well. At the halt record every granted access must belong to a
  // retired load or store, or to the halting instruction itself if the record comes from its error response. After the
  // record nothing more may be granted or reported.
  //
  // Program order (test-flow.md section 5, rule 10), on every retire report including the halt record: pc_rdata is the
  // pc_wdata of the report before (BOOT_ADDR for the first), and order counts up from 0. The core numbers `order`
  // itself, so only the pc chain shows a lost instruction.
  //
  // Operands (test-flow.md section 5, rule 11), on every retired instruction: the reported rs1 and rs2 values are those
  // last written to the registers, before the instruction's own rd is written. The operand fields of the halt record
  // are 0 by definition, so it is not checked.
  always @(posedge clk) begin
    if (rst_n && !done) begin
      if (!halted && rvfi.valid) begin
        if (rvfi.pc_rdata !== next_pc) begin
          order_violation($sformatf("order %0d: pc %08h, expected %08h", rvfi.order, rvfi.pc_rdata,
                                    next_pc));
        end else if (rvfi.order !== next_order) begin
          order_violation($sformatf("pc %08h: order %0d, expected %0d", rvfi.pc_rdata, rvfi.order,
                                    next_order));
        end
        next_pc    = rvfi.pc_wdata;
        next_order = next_order + 64'd1;

        if (!rvfi.trap) begin
          if (rvfi.rs1_rdata !== shadow_rf[rvfi.rs1_addr]) begin
            operand_violation($sformatf("pc %08h: rs1 x%0d=%08h, expected %08h", rvfi.pc_rdata,
                                        rvfi.rs1_addr, rvfi.rs1_rdata, shadow_rf[rvfi.rs1_addr]));
          end else if (rvfi.rs2_rdata !== shadow_rf[rvfi.rs2_addr]) begin
            operand_violation($sformatf("pc %08h: rs2 x%0d=%08h, expected %08h", rvfi.pc_rdata,
                                        rvfi.rs2_addr, rvfi.rs2_rdata, shadow_rf[rvfi.rs2_addr]));
          end
          if (rvfi.rd_addr != 5'd0) shadow_rf[rvfi.rd_addr] = rvfi.rd_wdata;
        end
      end

      if (data_obi.req && data_obi.gnt) data_grants = data_grants + 1;

      if (halted) begin
        if (data_obi.req && data_obi.gnt) begin
          halt_violation($sformatf("data grant %0d cycles after the halt record",
                                   cycle - halt_cycle));
        end else if (rvfi.valid) begin
          halt_violation($sformatf("retire report %0d cycles after the halt record",
                                   cycle - halt_cycle));
        end else if (cycle - halt_cycle == longint'(DRAIN_CYCLES)) begin
          $display("[end_sim] trap at cycle %0d", halt_cycle);
          end_cycles = halt_cycle + 1;
          report($sformatf("TEST FAIL trap pc=%08h insn=%08h", halt_rec.pc_rdata, halt_rec.insn));
        end
      end else if (rvfi.valid && rvfi.trap) begin
        // The halt record: the instruction did not retire, no trace line.
        halted     = 1'b1;
        halt_rec   = rvfi;
        halt_cycle = cycle;
        // The allowance of 1 for an error response assumes one data access in flight (core-pipeline.md section 3: at
        // most one outstanding). With two in flight, a younger access granted behind the failing one would use up the
        // allowance and go unnoticed.
        leaked     = data_grants - mem_retired - ((data_obi.rvalid && data_obi.err) ? 1 : 0);
        if (leaked != 0) begin
          halt_violation($sformatf("%0d granted, %0d retired at the halt record", data_grants,
                                   mem_retired));
        end
      end else if (rvfi.valid) begin
        if ((rvfi.mem_rmask | rvfi.mem_wmask) != 4'b0000) mem_retired = mem_retired + 1;
        if (trace_fd != 0) $fdisplay(trace_fd, "%s", trace_line(rvfi));
        last_pc = rvfi.pc_rdata;
        // A retirement after the tohost write was granted: the store itself.
        if (tohost_seen) begin
          end_cycles = cycle + 1;
          $display("[end_sim] tohost write %08h at cycle %0d", tohost_val, tohost_cycle);
          if (tohost_val == 32'd1) report("TEST PASS");
          else report($sformatf("TEST FAIL test %0d", tohost_val >> 1));
        end
      end

      // A write granted to the word of tohost (the core sends word-aligned addresses). Only the first one counts.
      if (!done && !halted && !tohost_seen && data_obi.req && data_obi.gnt && data_obi.we &&
          data_obi.addr[31:2] == tohost_addr[31:2]) begin
        tohost_seen  = 1'b1;
        tohost_val   = data_obi.wdata;
        tohost_cycle = cycle;
      end

      cycle = cycle + 1;
      if (!done && !halted && cycle >= timeout) begin
        $display("[end_sim] timeout at cycle %0d", cycle);
        end_cycles = cycle;
        report($sformatf("TEST FAIL timeout pc=%08h", last_pc));
      end
    end
  end

endmodule
