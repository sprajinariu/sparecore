// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Combinational load/store alignment for a word-wide bus with byte enables.
// Stores: moves data into the byte lanes of the address and sets be_o.
// Loads: selects the byte or halfword from its lane and sign- or zero-extends it.
// misaligned_o flags a halfword at an odd address or a word at a non-multiple of 4;
// be_o and wdata_o are 0 then, and load_data_o is don't-care.
module rv_lsu_align
  import rv32i_pkg::*;
(
    input  logic [31:0] addr_i,
    input  mem_size_e   size_i,
    input  logic        mem_unsigned_i,
    input  logic [31:0] store_data_i,
    output logic [ 3:0] be_o,
    output logic [31:0] wdata_o,
    output logic        misaligned_o,
    input  logic [31:0] rdata_i,
    output logic [31:0] load_data_o
);

  logic [ 1:0] offset;
  logic [31:0] rshifted;
  logic [ 3:0] be_raw;
  logic [31:0] wdata_raw;

  assign offset   = addr_i[1:0];
  // Load data moved down so the addressed byte is in bits [7:0]
  assign rshifted = rdata_i >> {offset, 3'b000};

  always_comb begin
    misaligned_o = 1'b0;
    be_raw       = 4'b0000;
    wdata_raw    = '0;
    load_data_o  = '0;
    unique case (size_i)
      MEM_B: begin
        be_raw      = 4'b0001 << offset;
        wdata_raw   = {24'b0, store_data_i[7:0]} << {offset, 3'b000};
        load_data_o = mem_unsigned_i ? {24'b0, rshifted[7:0]}
                                     : {{24{rshifted[7]}}, rshifted[7:0]};
      end
      MEM_H: begin
        misaligned_o = offset[0];
        be_raw       = offset[1] ? 4'b1100 : 4'b0011;
        wdata_raw    = {16'b0, store_data_i[15:0]} << {offset[1], 4'b0000};
        load_data_o  = mem_unsigned_i ? {16'b0, rshifted[15:0]}
                                      : {{16{rshifted[15]}}, rshifted[15:0]};
      end
      MEM_W: begin
        misaligned_o = |offset;
        be_raw       = 4'b1111;
        wdata_raw    = store_data_i;
        load_data_o  = rshifted;
      end
      default: begin
        misaligned_o = 1'b1;
      end
    endcase
  end

  assign be_o    = misaligned_o ? 4'b0000 : be_raw;
  assign wdata_o = misaligned_o ? '0 : wdata_raw;

endmodule
