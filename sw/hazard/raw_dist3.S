# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: data hazard at distance 3. The result of an add is used by
# the third instruction after it, first as rs1, then as rs2.
# Expected: TEST PASS. Cycle counts: docs/arch/core-pipeline.md section 5.6.
#
# The nops between producer and consumer set the distance under test. The others
# keep the checks at least 3 instructions behind the value they compare, so that
# the hazard under test stands alone. Only the store in RVTEST_PASS adds a data
# hazard: it expands to auipc plus an instruction that uses its result.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  li   t0, 5
  li   t1, 7

  # Test 2: the result is rs1 of the consumer
  li   t3, 17
  li   TESTNUM, 2
  add  t2, t0, t1         # producer: t2 = 12 (was 0)
  nop
  nop
  add  t4, t2, t0         # consumer: t4 = 17
  nop
  nop
  bne  t4, t3, fail

  # Test 3: the result is rs2 of the consumer
  li   t3, 19
  li   TESTNUM, 3
  add  t2, t1, t1         # producer: t2 = 14 (was 12)
  nop
  nop
  add  t4, t0, t2         # consumer: t4 = 19
  nop
  nop
  bne  t4, t3, fail

  RVTEST_PASS

fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
