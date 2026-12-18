# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: a jalr through a register computed by the previous
# instruction. The old register value points at a jump to fail.
# Expected: TEST PASS. Cycle counts: docs/arch/core-pipeline.md section 5.6.
#
# The nops do not separate a producer from its consumer. They keep the other
# register values at least 3 instructions ahead of their use, so that the hazard
# under test stands alone. Only la and the store in RVTEST_PASS add a data
# hazard: each expands to auipc plus an instruction that uses its result.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   t0, 1f             # t0 = address of the first j fail
  nop
  nop

  # Test 2: the jump must use the new value of t0
  mv   t3, t0             # expected link value for test 3
  li   TESTNUM, 2
  addi t0, t0, 8          # producer: t0 = 2f (was 1f)
  jalr t1, 1(t0)          # consumer: jumps to 2f, t1 = 1f. The offset 1 makes bit 0 of
                          # the sum set, so a core that does not clear it jumps to 2f + 1
1:
  j    fail               # reached with the old t0, or if jalr does not jump
  j    fail
2:

  # Test 3: the link register holds the address after the jalr
  li   TESTNUM, 3
  bne  t1, t3, fail

  RVTEST_PASS

fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
