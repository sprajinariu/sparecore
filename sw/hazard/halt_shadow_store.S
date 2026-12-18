# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: a store directly behind an illegal instruction. The core must
# stop on the illegal instruction and the store must never reach the data port.
# Expected: TEST FAIL trap with the address of the .word 0 and insn=00000000.
# This line alone does not prove that the store was held back: a pipeline could
# send the store and still report the halt first. The testbench's check for data
# accesses younger than the halting instruction shows a leaked store.
#
# The nops make the store's registers ready: nothing but the halt keeps it from
# memory. The illegal instruction is the all-zero word, as in sw/smoke/illegal.S
# (the assembler encodes unimp as c0001073, a CSR write).

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   t1, tohost
  li   t0, 1
  nop
  nop

  .word 0                 # illegal: the core stops here
  sw   t0, 0(t1)          # must not happen
1:
  j    1b

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
