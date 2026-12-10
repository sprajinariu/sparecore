// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Combinational branch comparator: taken_o is 1 when the condition holds.
module rv_branch_cmp
  import rv32i_pkg::*;
(
    input  branch_op_e  op_i,
    input  logic [31:0] a_i,
    input  logic [31:0] b_i,
    output logic        taken_o
);

  always_comb begin
    taken_o = 1'b0;
    unique case (op_i)
      BR_EQ:   taken_o = (a_i == b_i);
      BR_NE:   taken_o = (a_i != b_i);
      BR_LT:   taken_o = ($signed(a_i) < $signed(b_i));
      BR_GE:   taken_o = ($signed(a_i) >= $signed(b_i));
      BR_LTU:  taken_o = (a_i < b_i);
      BR_GEU:  taken_o = (a_i >= b_i);
      default: taken_o = 1'b0;
    endcase
  end

endmodule
