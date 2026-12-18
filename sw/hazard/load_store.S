# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: a load followed directly by a store of the loaded value, as in
# a memory copy. The copy is read back and compared.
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

  # Test 2: the loaded value is the store data
  li   t3, 100
  li   TESTNUM, 2
  lw   t2, 0(a0)          # producer: t2 = 100 (was 0)
  sw   t2, 4(a0)          # consumer: dst = 100 (was 1)
  lw   t4, 4(a0)          # read back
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
dst:
  .word 1
RVTEST_DATA_END
