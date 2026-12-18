# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: load-use hazard. A loaded value is used by the next
# instruction, first as rs1, then as rs2.
# Expected: TEST PASS. Cycle counts: docs/arch/core-pipeline.md section 5.6.
#
# The nops do not separate a producer from its consumer. They keep the checks at
# least 3 instructions behind the value they compare, so that the hazard under
# test stands alone. Only la and the store in RVTEST_PASS add a data hazard:
# each expands to auipc plus an instruction that uses its result.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   a0, src
  li   t0, 5

  # Test 2: the loaded value is rs1 of the consumer
  li   t3, 105
  li   TESTNUM, 2
  lw   t2, 0(a0)          # producer: t2 = 100 (was 0)
  add  t4, t2, t0         # consumer: t4 = 105
  nop
  nop
  bne  t4, t3, fail

  # Test 3: the loaded value is rs2 of the consumer
  li   t3, 205
  li   TESTNUM, 3
  lw   t2, 4(a0)          # producer: t2 = 200 (was 100)
  add  t4, t0, t2         # consumer: t4 = 205
  nop
  nop
  bne  t4, t3, fail

  RVTEST_PASS

fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
src:
  .word 100
  .word 200
RVTEST_DATA_END
