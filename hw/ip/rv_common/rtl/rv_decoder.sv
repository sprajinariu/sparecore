// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Combinational RV32I decoder. An illegal instruction (including ECALL, EBREAK, FENCE.I, CSR and compressed encodings)
// yields illegal=1 and every other output 0. Register fields the instruction does not use are 0.
//
// Each opcode sets only what differs from 0. The zero values of the enums are meaningful defaults: ALU_ADD, OPA_RS1,
// OPB_RS2, WB_ALU.
module rv_decoder
  import rv32i_pkg::*;
(
    input  logic [31:0] insn_i,
    output decoded_t    dec_o
);

  logic [6:0] opcode;
  logic [2:0] funct3;
  logic [6:0] funct7;
  logic [4:0] rs1;
  logic [4:0] rs2;
  logic [4:0] rd;
  logic       illegal;

  // The immediate of each instruction format (rv32i-isa.md section 4.2)
  logic [31:0] imm_i;
  logic [31:0] imm_s;
  logic [31:0] imm_b;
  logic [31:0] imm_u;
  logic [31:0] imm_j;

  assign opcode = insn_i[6:0];
  assign funct3 = insn_i[14:12];
  assign funct7 = insn_i[31:25];
  assign rs1    = insn_i[19:15];
  assign rs2    = insn_i[24:20];
  assign rd     = insn_i[11:7];

  assign imm_i  = {{20{insn_i[31]}}, insn_i[31:20]};
  assign imm_s  = {{20{insn_i[31]}}, insn_i[31:25], insn_i[11:7]};
  assign imm_b  = {{19{insn_i[31]}}, insn_i[31], insn_i[7], insn_i[30:25], insn_i[11:8], 1'b0};
  assign imm_u  = {insn_i[31:12], 12'b0};
  assign imm_j  = {{11{insn_i[31]}}, insn_i[31], insn_i[19:12], insn_i[20], insn_i[30:21], 1'b0};

  always_comb begin
    dec_o   = '0;
    illegal = 1'b0;

    if (insn_i[1:0] != 2'b11) illegal = 1'b1;  // compressed encoding

    unique case (opcode)
      OPC_LUI: begin  // rd = imm
        dec_o.rd       = rd;
        dec_o.rd_we    = 1'b1;
        dec_o.imm      = imm_u;
        dec_o.op_a_sel = OPA_ZERO;
        dec_o.op_b_sel = OPB_IMM;
      end
      OPC_AUIPC: begin  // rd = pc + imm
        dec_o.rd       = rd;
        dec_o.rd_we    = 1'b1;
        dec_o.imm      = imm_u;
        dec_o.op_a_sel = OPA_PC;
        dec_o.op_b_sel = OPB_IMM;
      end
      OPC_JAL: begin  // rd = pc + 4, jump to pc + imm
        dec_o.rd       = rd;
        dec_o.rd_we    = 1'b1;
        dec_o.imm      = imm_j;
        dec_o.op_a_sel = OPA_PC;
        dec_o.op_b_sel = OPB_IMM;
        dec_o.wb_sel   = WB_PC4;
        dec_o.is_jal   = 1'b1;
      end
      OPC_JALR: begin  // rd = pc + 4, jump to rs1 + imm
        dec_o.rd       = rd;
        dec_o.rs1      = rs1;
        dec_o.rd_we    = 1'b1;
        dec_o.imm      = imm_i;
        dec_o.op_a_sel = OPA_RS1;
        dec_o.op_b_sel = OPB_IMM;
        dec_o.wb_sel   = WB_PC4;
        dec_o.is_jalr  = 1'b1;
        if (funct3 != 3'b000) illegal = 1'b1;
      end
      OPC_BRANCH: begin  // if (rs1 <op> rs2) jump to pc + imm
        dec_o.rs1       = rs1;
        dec_o.rs2       = rs2;
        dec_o.imm       = imm_b;
        dec_o.op_a_sel  = OPA_PC;
        dec_o.op_b_sel  = OPB_IMM;
        dec_o.is_branch = 1'b1;
        unique case (funct3)
          3'b000:  dec_o.branch_op = BR_EQ;
          3'b001:  dec_o.branch_op = BR_NE;
          3'b100:  dec_o.branch_op = BR_LT;
          3'b101:  dec_o.branch_op = BR_GE;
          3'b110:  dec_o.branch_op = BR_LTU;
          3'b111:  dec_o.branch_op = BR_GEU;
          default: illegal = 1'b1;
        endcase
      end
      OPC_LOAD: begin  // rd = mem[rs1 + imm]
        dec_o.rd       = rd;
        dec_o.rs1      = rs1;
        dec_o.rd_we    = 1'b1;
        dec_o.imm      = imm_i;
        dec_o.op_a_sel = OPA_RS1;
        dec_o.op_b_sel = OPB_IMM;
        dec_o.wb_sel   = WB_MEM;
        dec_o.is_load  = 1'b1;
        unique case (funct3)
          3'b000:  dec_o.mem_size = MEM_B;
          3'b001:  dec_o.mem_size = MEM_H;
          3'b010:  dec_o.mem_size = MEM_W;
          3'b100: begin
            dec_o.mem_size     = MEM_B;
            dec_o.mem_unsigned = 1'b1;
          end
          3'b101: begin
            dec_o.mem_size     = MEM_H;
            dec_o.mem_unsigned = 1'b1;
          end
          default: illegal = 1'b1;
        endcase
      end
      OPC_STORE: begin  // mem[rs1 + imm] = rs2
        dec_o.rs1      = rs1;
        dec_o.rs2      = rs2;
        dec_o.imm      = imm_s;
        dec_o.op_a_sel = OPA_RS1;
        dec_o.op_b_sel = OPB_IMM;
        dec_o.is_store = 1'b1;
        unique case (funct3)
          3'b000:  dec_o.mem_size = MEM_B;
          3'b001:  dec_o.mem_size = MEM_H;
          3'b010:  dec_o.mem_size = MEM_W;
          default: illegal = 1'b1;
        endcase
      end
      OPC_OP_IMM: begin  // rd = rs1 <op> imm
        dec_o.rd       = rd;
        dec_o.rs1      = rs1;
        dec_o.rd_we    = 1'b1;
        dec_o.imm      = imm_i;
        dec_o.op_a_sel = OPA_RS1;
        dec_o.op_b_sel = OPB_IMM;
        unique case (funct3)
          3'b000:  dec_o.alu_op = ALU_ADD;
          3'b010:  dec_o.alu_op = ALU_SLT;
          3'b011:  dec_o.alu_op = ALU_SLTU;
          3'b100:  dec_o.alu_op = ALU_XOR;
          3'b110:  dec_o.alu_op = ALU_OR;
          3'b111:  dec_o.alu_op = ALU_AND;
          3'b001: begin
            // Shift immediates: the immediate is the 5-bit shift amount
            dec_o.alu_op = ALU_SLL;
            dec_o.imm    = {27'b0, insn_i[24:20]};
            if (funct7 != 7'b0000000) illegal = 1'b1;
          end
          3'b101: begin
            dec_o.imm = {27'b0, insn_i[24:20]};
            if (funct7 == 7'b0000000) dec_o.alu_op = ALU_SRL;
            else if (funct7 == 7'b0100000) dec_o.alu_op = ALU_SRA;
            else illegal = 1'b1;
          end
          default: illegal = 1'b1;
        endcase
      end
      OPC_OP: begin  // rd = rs1 <op> rs2
        dec_o.rd       = rd;
        dec_o.rs1      = rs1;
        dec_o.rs2      = rs2;
        dec_o.rd_we    = 1'b1;
        dec_o.op_a_sel = OPA_RS1;
        dec_o.op_b_sel = OPB_RS2;
        // Only ADD/SUB and SRL/SRA use funct7 = 0100000
        if (funct7 != 7'b0000000 && !(funct7 == 7'b0100000 && (funct3 == 3'b000 || funct3 == 3'b101))) begin
          illegal = 1'b1;
        end
        unique case (funct3)
          3'b000:  dec_o.alu_op = funct7[5] ? ALU_SUB : ALU_ADD;
          3'b001:  dec_o.alu_op = ALU_SLL;
          3'b010:  dec_o.alu_op = ALU_SLT;
          3'b011:  dec_o.alu_op = ALU_SLTU;
          3'b100:  dec_o.alu_op = ALU_XOR;
          3'b101:  dec_o.alu_op = funct7[5] ? ALU_SRA : ALU_SRL;
          3'b110:  dec_o.alu_op = ALU_OR;
          3'b111:  dec_o.alu_op = ALU_AND;
          default: illegal = 1'b1;
        endcase
      end
      OPC_FENCE: begin
        // fm/pred/succ and the register fields are ignored; FENCE.I (funct3 != 0) is illegal
        dec_o.is_fence = 1'b1;
        if (funct3 != 3'b000) illegal = 1'b1;
      end
      default: illegal = 1'b1;  // includes SYSTEM (ECALL, EBREAK, CSR) and unknown opcodes
    endcase

    // Nothing of an illegal instruction may take effect
    if (illegal) begin
      dec_o         = '0;
      dec_o.illegal = 1'b1;
    end
  end

endmodule
