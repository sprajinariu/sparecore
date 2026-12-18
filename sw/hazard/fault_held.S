# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: a load through a pointer that was loaded just before. When
# memory answers the first load late (MEM_LAT=random), the second load is held
# in EX while its address operand is not valid yet. The address computed from it
# then means nothing, and a fault found in it must not stop the core: EX acts only
# in the cycle in which its instruction leaves (docs/arch/core-pipeline.md section
# 5.2, rule 2). Only the fwd profile holds a consumer in EX in this way.
# Expected: TEST PASS. Cycle counts (no wait at MEM_LAT=fixed):
# docs/arch/core-pipeline.md section 5.6.
#
# Each pointer is 2 less than a word address and the offset is 2, so the real
# address is aligned. While no response is there, the memory model drives rdata
# to 0, and the core computes the address 0 + 2, which is misaligned. A core that
# halts on it fetches nothing more, and the run ends in a timeout.
#
# The latencies are random, so the sequence repeats, with other values each time.
#
# The nops do not separate a producer from its consumer. They keep the checks at
# least 3 instructions behind the value they compare, so that the hazard under
# test stands alone. Only la and the store in RVTEST_PASS add a data hazard:
# each expands to auipc plus an instruction that uses its result.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   a0, ptrs

  # Test 2
  li   t3, 100
  li   TESTNUM, 2
  lw   t0, 0(a0)          # producer: t0 = address of val0 - 2
  lw   t1, 2(t0)          # consumer: t1 = 100; held in EX if t0 is late
  nop
  nop
  bne  t1, t3, fail

  # Test 3
  li   t3, 200
  li   TESTNUM, 3
  lw   t0, 4(a0)          # producer: t0 = address of val1 - 2
  lw   t1, 2(t0)          # consumer: t1 = 200; held in EX if t0 is late
  nop
  nop
  bne  t1, t3, fail

  # Test 4
  li   t3, 300
  li   TESTNUM, 4
  lw   t0, 8(a0)          # producer: t0 = address of val2 - 2
  lw   t1, 2(t0)          # consumer: t1 = 300; held in EX if t0 is late
  nop
  nop
  bne  t1, t3, fail

  # Test 5
  li   t3, 400
  li   TESTNUM, 5
  lw   t0, 12(a0)         # producer: t0 = address of val3 - 2
  lw   t1, 2(t0)          # consumer: t1 = 400; held in EX if t0 is late
  nop
  nop
  bne  t1, t3, fail

  RVTEST_PASS

fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
ptrs:
  .word val0 - 2
  .word val1 - 2
  .word val2 - 2
  .word val3 - 2
val0:
  .word 100
val1:
  .word 200
val2:
  .word 300
val3:
  .word 400
RVTEST_DATA_END
