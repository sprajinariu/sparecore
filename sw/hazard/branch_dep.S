# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: a branch that compares a register written by the previous
# instruction, first taken, then not taken. With the old register value each
# branch would go the other way.
# Expected: TEST PASS. Cycle counts: docs/arch/core-pipeline.md section 5.6.
#
# The nops do not separate a producer from its consumer. They keep the other
# register values at least 3 instructions ahead of their use, so that the hazard
# under test stands alone. Only the store in RVTEST_PASS adds a data hazard: it
# expands to auipc plus an instruction that uses its result.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  li   t0, 1
  li   t3, 4

  # Test 2: the branch must be taken
  li   t1, 3
  li   TESTNUM, 2
  nop
  add  t2, t0, t1         # producer: t2 = 4 (was 0)
  beq  t2, t3, 1f         # consumer: 4 = 4, taken
  j    fail
1:

  # Test 3: the branch must not be taken
  li   TESTNUM, 3
  add  t2, t2, t0         # producer: t2 = 5 (was 4)
  beq  t2, t3, fail       # consumer: 5 != 4, not taken

  RVTEST_PASS

fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
