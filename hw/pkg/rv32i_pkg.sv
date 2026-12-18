// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// RV32I opcodes and the decoded-instruction control bundle.
//
// The instructions, their formats and their encodings are explained in docs/arch/background/rv32i-isa.md: formats in
// section 3.2, the instruction list in section 4.1, immediates in section 4.2. In the comments below, pc is the address
// of the instruction, imm its immediate after sign extension, and x[r] register r.
//
// The first value of each enum is 0, and the decoder sets only the fields an instruction needs. So the first value
// doubles as the default: ALU_ADD, OPA_RS1, OPB_RS2, WB_ALU.
package rv32i_pkg;

  // Major opcodes, instruction bits [6:0]. One opcode covers a group of instructions; funct3 (bits [14:12]) and funct7
  // (bits [31:25]) select within it.
                                                   // F  instructions (F: format)
  localparam logic [6:0] OPC_LUI    = 7'b0110111;  // U  lui:   rd = imm (upper 20 bits)
  localparam logic [6:0] OPC_AUIPC  = 7'b0010111;  // U  auipc: rd = pc + imm
  localparam logic [6:0] OPC_JAL    = 7'b1101111;  // J  jal:   rd = pc + 4, jump to pc + imm
  localparam logic [6:0] OPC_JALR   = 7'b1100111;  // I  jalr:  rd = pc + 4, jump to rs1 + imm
  localparam logic [6:0] OPC_BRANCH = 7'b1100011;  // B  beq bne blt bge bltu bgeu
  localparam logic [6:0] OPC_LOAD   = 7'b0000011;  // I  lb lh lw lbu lhu
  localparam logic [6:0] OPC_STORE  = 7'b0100011;  // S  sb sh sw
  localparam logic [6:0] OPC_OP_IMM = 7'b0010011;  // I  addi slti sltiu xori ori andi slli srli srai
  localparam logic [6:0] OPC_OP     = 7'b0110011;  // R  add sub sll slt sltu xor srl sra or and
  localparam logic [6:0] OPC_FENCE  = 7'b0001111;  // I  fence (fence.i is illegal here)
  localparam logic [6:0] OPC_SYSTEM = 7'b1110011;  // I  ecall ebreak csr*: all illegal in this core until Phase 2

  // ALU operation on operands a and b (see op_a_sel_e, op_b_sel_e). ALU_ADD also computes every address: load and store
  // addresses, branch and jump targets.
  typedef enum logic [3:0] {
    ALU_ADD,   // a + b                         add addi; addresses, targets, lui, auipc
    ALU_SUB,   // a - b                         sub
    ALU_SLL,   // a << b[4:0], zeros in         sll slli
    ALU_SLT,   // 1 if a < b as signed, else 0  slt slti
    ALU_SLTU,  // 1 if a < b unsigned, else 0   sltu sltiu
    ALU_XOR,   // a ^ b                         xor xori
    ALU_SRL,   // a >> b[4:0], zeros in         srl srli
    ALU_SRA,   // a >> b[4:0], sign bit in      sra srai
    ALU_OR,    // a | b                         or ori
    ALU_AND    // a & b                         and andi
  } alu_op_e;

  // Branch condition on x[rs1] and x[rs2]; the branch is taken if it holds. The branch comparator evaluates it while
  // the ALU computes the target pc + imm.
  typedef enum logic [2:0] {
    BR_EQ,   // equal                       beq
    BR_NE,   // not equal                   bne
    BR_LT,   // less than, signed           blt
    BR_GE,   // greater or equal, signed    bge
    BR_LTU,  // less than, unsigned         bltu
    BR_GEU   // greater or equal, unsigned  bgeu
  } branch_op_e;

  // Size of a load or store. The address must be a multiple of the size; otherwise the core halts (misaligned access).
  typedef enum logic [1:0] {
    MEM_B,  // byte, 8 bits                    lb lbu sb
    MEM_H,  // halfword, 16 bits, address % 2  lh lhu sh
    MEM_W   // word, 32 bits, address % 4      lw sw
  } mem_size_e;

  // ALU operand a
  typedef enum logic [1:0] {
    OPA_RS1,  // x[rs1]  register-register and -immediate, loads, stores, jalr
    OPA_PC,   // pc      auipc, jal, branches (target pc + imm)
    OPA_ZERO  // 0       lui (0 + imm)
  } op_a_sel_e;

  // ALU operand b
  typedef enum logic {
    OPB_RS2,  // x[rs2]  register-register (add, sub, ...)
    OPB_IMM   // imm     everything else
  } op_b_sel_e;

  // Value written to rd
  typedef enum logic [1:0] {
    WB_ALU,  // ALU result                                    ALU instructions, lui, auipc
    WB_MEM,  // load data, sign- or zero-extended to 32 bits  loads
    WB_PC4   // pc + 4, the return address                    jal, jalr
  } wb_sel_e;

  // A decoded instruction: everything the later steps need to know about it. If illegal is 1, every other field is 0,
  // so the instruction can have no effect.
  typedef struct packed {
    // The instruction cannot execute in this core: unknown opcode or funct field, compressed encoding, SYSTEM (ecall,
    // ebreak, CSR) or fence.i
    logic        illegal;

    // Registers. A number is 0 if the instruction does not use that register; x0 as a source reads 0 anyway, so the
    // hazard checks treat 0 as "no register".
    logic [4:0]  rs1;           // first source
    logic [4:0]  rs2;           // second source; also the store data of sb sh sw
    logic [4:0]  rd;            // destination
    logic        rd_we;         // writes rd; also set if rd is x0, which ignores it
    logic [31:0] imm;           // immediate of the instruction's format, sign-extended to 32 bits; for slli srli srai
                                // the shift amount

    // Execute
    alu_op_e     alu_op;        // what the ALU computes
    op_a_sel_e   op_a_sel;      // where ALU operand a comes from
    op_b_sel_e   op_b_sel;      // where ALU operand b comes from
    wb_sel_e     wb_sel;        // which value rd gets

    // Memory access; the byte address is the ALU result x[rs1] + imm
    logic        is_load;       // lb lh lw lbu lhu
    logic        is_store;      // sb sh sw
    mem_size_e   mem_size;      // bytes accessed
    logic        mem_unsigned;  // lbu lhu: zero-extend the loaded value instead of sign-extending it

    // Branches and jumps; the target is the ALU result
    logic        is_branch;     // beq ... bgeu: jumps to pc + imm if branch_op holds
    branch_op_e  branch_op;     // condition for taking the branch
    logic        is_jal;        // jumps to pc + imm
    logic        is_jalr;       // jumps to x[rs1] + imm with bit 0 cleared

    // fence: orders memory accesses. Executes as a no-op, because this core has one data port, accesses memory in
    // program order and has no caches.
    logic        is_fence;
  } decoded_t;

  // A load or store of this size at an address with these low two bits is misaligned: a halfword must start at a
  // multiple of 2, a word at a multiple of 4. An unknown size counts as misaligned.
  function automatic logic is_misaligned(input mem_size_e size, input logic [1:0] offset);
    unique case (size)
      MEM_B:   return 1'b0;
      MEM_H:   return offset[0];
      MEM_W:   return offset != 2'b00;
      default: return 1'b1;
    endcase
  endfunction

endpackage
