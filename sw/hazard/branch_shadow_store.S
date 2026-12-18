# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: stores in the shadow of a taken branch and of a jump. The two
# instructions after each are already in the pipeline when the target is known
# and must be flushed. If one is executed, it writes the failure code of the
# current test to tohost.
# Expected: TEST PASS. Cycle counts: docs/arch/core-pipeline.md section 5.6.
#
# The shadow stores find their registers ready: nothing but the flush keeps them
# from memory.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   t1, tohost
  li   TESTNUM, 2
  li   t0, (2 << 1) | 1   # failure code of test 2
  nop
  nop

  # Test 2: taken branch
  beq  x0, x0, 1f
  sw   t0, 0(t1)          # must not happen
  sw   t0, 0(t1)          # must not happen
1:

  # Test 3: jump
  li   TESTNUM, 3
  li   t0, (3 << 1) | 1   # failure code of test 3
  nop
  nop
  j    2f
  sw   t0, 0(t1)          # must not happen
  sw   t0, 0(t1)          # must not happen
2:

  RVTEST_PASS

fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
