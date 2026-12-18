# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: a producer, a store, then a consumer of the producer's result.
# When memory makes the store wait for its grant (MEM_LAT=random), the consumer
# is held in EX while the producer retires from WB, the stage the consumer
# takes its operand from; the operand must survive the wait.
# Expected: TEST PASS. Cycle counts (no wait at MEM_LAT=fixed):
# docs/arch/core-pipeline.md section 5.6.
#
# Seeds. Whether the operand has to survive a wait depends on the random
# latencies, so a run with one seed reaches some of the four tests and not others.
# With profile fwd, the seeds 1 to 3 reach three of them and the seeds 1 to 6
# reach all four (checked by counting the cycles in which the core keeps the
# operand). The CI runs MEM_LAT=random SEEDS=10, which leaves a margin. Do not
# lower it.
#
# Two more stores go in front of each sequence. While they wait, instruction
# fetch catches up and the three instructions close up behind them, so that they
# are in WB, MEM and EX in the same cycle. The latencies are random, so the
# sequence repeats, with an addi and a load as producer. The operand is rs1 of
# the consumer in tests 2 and 3, and rs2 in tests 4 and 5: the core keeps the two
# values separately.
#
# The nops do not separate a producer from its consumer. They keep the checks at
# least 3 instructions behind the value they compare, so that the hazard under
# test stands alone. Only la and the store in RVTEST_PASS add a data hazard:
# each expands to auipc plus an instruction that uses its result.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   a0, buf
  li   t0, 5

  # Test 2: the producer is an addi, the operand is rs1
  li   t3, 15
  li   TESTNUM, 2
  sw   t0, 0(a0)          # two stores ahead: while they wait, the next
  sw   t0, 0(a0)          # three instructions close up behind them
  addi t2, t2, 10         # producer: t2 = 10 (was 0)
  sw   t0, 0(a0)          # may wait for its grant and hold EX
  add  t4, t2, t0         # consumer: t4 = 15
  nop
  nop
  bne  t4, t3, fail

  # Test 3: the producer is a load, the operand is rs1
  li   t3, 115
  li   TESTNUM, 3
  sw   t0, 0(a0)          # two stores ahead: while they wait, the next
  sw   t0, 0(a0)          # three instructions close up behind them
  lw   t2, 4(a0)          # producer: t2 = 110 (was 10)
  sw   t0, 0(a0)          # may wait for its grant and hold EX
  add  t4, t2, t0         # consumer: t4 = 115
  nop
  nop
  bne  t4, t3, fail

  # Test 4: the producer is an addi, the operand is rs2
  li   t3, 125
  li   TESTNUM, 4
  sw   t0, 0(a0)          # two stores ahead: while they wait, the next
  sw   t0, 0(a0)          # three instructions close up behind them
  addi t2, t2, 10         # producer: t2 = 120 (was 110)
  sw   t0, 0(a0)          # may wait for its grant and hold EX
  add  t4, t0, t2         # consumer: t4 = 125
  nop
  nop
  bne  t4, t3, fail

  # Test 5: the producer is a load, the operand is rs2
  li   t3, 225
  li   TESTNUM, 5
  sw   t0, 0(a0)          # two stores ahead: while they wait, the next
  sw   t0, 0(a0)          # three instructions close up behind them
  lw   t2, 8(a0)          # producer: t2 = 220 (was 120)
  sw   t0, 0(a0)          # may wait for its grant and hold EX
  add  t4, t0, t2         # consumer: t4 = 225
  nop
  nop
  bne  t4, t3, fail

  RVTEST_PASS

fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
buf:
  .word 0                 # written by the stores
  .word 110
  .word 220
RVTEST_DATA_END
